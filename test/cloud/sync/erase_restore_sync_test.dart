// "Erase all data" and a backup restore, wired to the sync engine as
// `AppStorage.register(sync: engine)` does once P9 runs one. The phone's
// SQLite database (what the eraser and the backup see) and the engine's
// reference store (`MemorySyncStore`, the contract v7's SQLite store
// follows) are two objects here; v7 makes them one database, and the
// steps under test are the same calls.

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:workout_tracker/db/library_seed.dart';
import 'package:workout_tracker/services/app_storage.dart';
import 'package:workout_tracker/services/backup/backup_service.dart';
import 'package:workout_tracker/services/cloud/fake_sync_remote.dart';
import 'package:workout_tracker/services/cloud/sync_models.dart';
import 'package:workout_tracker/services/cloud/sync_schema.dart';
import 'package:workout_tracker/services/data_eraser.dart';
import 'package:workout_tracker/services/export/csv_export_service.dart';
import 'package:workout_tracker/services/photo_service.dart';
import 'package:workout_tracker/services/routine_share.dart';
import 'package:workout_tracker/services/temporary_files.dart';

import '../../support/harness.dart';
import 'sync_harness.dart';

void main() {
  late TestClock clock;
  late FakeSyncRemote remote;

  setUp(() {
    clock = TestClock();
    remote = fakeRemote(clock);
  });

  Future<Device> phone(String name) async {
    final d = Device(name, remote: remote, clock: clock);
    await d.install();
    return d;
  }

  /// The app's eraser and backup for [d], registered as `main` does.
  /// [beforeSync] adds restore steps that run before sync's own (the
  /// restore's writes into the engine's store, as v7's restore makes them).
  Future<(DataEraser, BackupService)> wire(Device d, {void Function(BackupService)? beforeSync}) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final db = (await openTestDatabase()).db;
    final dir = Directory.systemTemp.createTempSync('wt_sync_hooks');
    addTearDown(() => dir.deleteSync(recursive: true));
    Future<Directory> sub(String name) async => Directory(p.join(dir.path, name));
    final photos = PhotoService.forTesting(dir);
    final backup = BackupService.standard(
      db: db,
      prefs: prefs,
      machinePhotos: () async => photos.directory,
      shareDirectory: () => sub('share'),
      safetyDirectory: () => sub('backups'),
      runInBackground: runInPlace,
    );
    beforeSync?.call(backup);
    final eraser = DataEraser(db: db, prefs: prefs, photos: photos, loadLibrary: () async => LibrarySeed.empty);
    AppStorage.register(
      eraser: eraser,
      backup: backup,
      exports: CsvExportService(db, directory: () => sub('exports')),
      routineFiles: RoutineShareFiles(directory: () => sub('routines')),
      temporaryFiles: TemporaryFiles(directory: () => sub('temporary')),
      favorites: await openTestFavorites(),
      progressPhotos: await openTestProgressPhotos(dir),
      routineSections: await openTestRoutineSections(),
      sync: d.engine,
    );
    return (eraser, backup);
  }

  /// A backup file of the phone's database, read back for a restore.
  Future<BackupPreview> backupFile(BackupService backup) async {
    final file = await backup.createBackup();
    return backup.inspect(await file.file.readAsBytes());
  }

  /// What a replace-restore writes into the engine's store: the backup's
  /// workouts instead of the phone's, with tracking off.
  Future<void> restoreInto(Device d, Map<SyncEntity, Map<String, LocalRecord>> records) =>
      d.store.untracked(() async {
        for (final id in d.sessions.keys.toList()) {
          await d.store.remove(SyncEntity.session, id);
        }
        for (final MapEntry(key: e, value: rows) in records.entries) {
          for (final r in rows.values) {
            await d.store.put(e, r.id, r.fields, updatedAt: r.updatedAt);
          }
        }
      });

  group('Erase all data', () {
    test('sync stops first and forgets this phone; the account keeps everything', () async {
      final a = await phone('A');
      await a.signIn();
      final s = await a.startSession();
      final kept = await a.logSet(s);
      final unsentDelete = await a.logSet(s, setNumber: 2);
      await a.finishSession(s);
      await a.saveRoutine('Push', ['seed-bench']);
      await settle([a]);
      // Not uploaded yet: a delete and a new set.
      await a.store.remove(SyncEntity.set, unsentDelete);
      await a.logSet(s, setNumber: 3);
      expect(a.store.outbox, isNotEmpty);
      expect(a.store.tombstones, isNotEmpty);
      final (eraser, _) = await wire(a);
      expect(eraser.stepNames.first, AppStorage.syncStep, reason: 'before the database');
      final cloud = remoteSnapshot(remote);

      await eraser.eraseAll();

      expect(a.store.state.ownerUid, isNull, reason: 'the engine let go of the account');
      expect(a.store.outbox, isEmpty, reason: 'nothing left to send');
      expect(a.store.tombstones, isEmpty, reason: 'no erased record becomes a delete');
      expect(a.store.state.cursors, isEmpty);
      expect(a.store.state.lastPulledHeadMicros, isNull);
      expect(a.sessions, isEmpty);
      expect(a.sets, isEmpty);
      expect(a.store.records(SyncEntity.routine), isEmpty);
      expect(a.store.records(SyncEntity.exercise).keys.toSet(), library.keys.toSet(),
          reason: 'the bundled library');
      expect(a.store.state.deviceId, 'install-A', reason: 'still the same install');
      expect(remoteSnapshot(remote), cloud, reason: 'the erase sent nothing');

      // Signing in again downloads the account as it was, and deletes
      // nothing in it: the changes that hadn't gone up went with the phone.
      await a.signIn();
      await settle([a]);
      expect(a.sets.keys.toSet(), {kept, unsentDelete});
      expect(a.store.records(SyncEntity.routine), hasLength(1));
      expect(remoteSnapshot(remote), cloud);
    });

    test('why the step must erase the tombstones too: a plain sign-out and a tracked erase '
        'would delete the workouts in the account at the next sign-in', () async {
      final a = await phone('A');
      await a.signIn();
      final s = await a.startSession();
      final x = await a.logSet(s);
      await a.finishSession(s);
      await settle([a]);
      await a.engine.detach();
      for (final id in a.sessions.keys.toList()) {
        await a.store.remove(SyncEntity.session, id); // tracked, like DELETEs under v7's triggers
      }
      await a.signIn();
      await settle([a]);
      expect(remote.docs(uid, 'sets')[x]?['deleted'], isTrue);
    });
  });

  group('restore', () {
    test("a backup from another phone: the engine doesn't take its rows for uploaded ones", () async {
      final a = await phone('A');
      final b = await phone('B');
      final c = await phone('C'); // a guest phone, never signed in
      await a.signIn();
      await b.signIn();
      final mine = await a.startSession();
      await a.logSet(mine);
      await a.finishSession(mine);
      await settle([a, b]);
      final theirs = await c.startSession();
      final theirSet = await c.logSet(theirs);
      await c.finishSession(theirs);
      final fromC = {for (final e in [SyncEntity.session, SyncEntity.set]) e: c.store.records(e)};

      final (_, backup) = await wire(a, beforeSync: (backup) {
        backup.addStep('restore', () async {
          await restoreInto(a, fromC);
          expect(a.store.outbox, isEmpty, reason: 'the restore itself queues nothing');
        });
      });
      await backup.restore(await backupFile(backup));

      expect(a.store.outbox.map((e) => e.key), containsAll([
        SyncKey(SyncEntity.session, theirs),
        SyncKey(SyncEntity.set, theirSet),
      ]), reason: 'every restored record is queued');
      expect(a.store.state.cursors, isEmpty, reason: 'the whole account is read again');
      expect(a.store.state.lastPulledHeadMicros, isNull);

      await settle([a, b]);
      expect(b.sets, contains(theirSet), reason: 'the restored workout reached the account');
      // The restore deleted nothing in the account, and records only one
      // side has are kept: the account's own workout comes back here too.
      expect(a.sessions.keys, containsAll([mine, theirs]));
      expect(b.sessions.keys, containsAll([mine, theirs]));
      expect(remoteSnapshot(remote)['tombstones'], isEmpty);
    });

    test("an old backup of this phone: the account's newer edit wins, and a merge adopts too",
        () async {
      final a = await phone('A');
      final b = await phone('B');
      await a.signIn();
      await b.signIn();
      final s = await a.startSession();
      final x = await a.logSet(s);
      await a.finishSession(s);
      await settle([a, b]);
      final old = {for (final e in [SyncEntity.session, SyncEntity.set]) e: a.store.records(e)};
      clock.advance(const Duration(minutes: 5));
      await b.editSet(x, reps: 9);
      await settle([a, b]);

      var restores = 0;
      final (_, backup) = await wire(a, beforeSync: (backup) {
        backup.addStep('restore', () async {
          restores++;
          await restoreInto(a, old);
        });
      });
      await backup.merge(await backupFile(backup));
      expect(restores, 1);
      expect(a.sets[x]!.fields['reps'], 5, reason: 'the restored copy, for now');
      expect(a.store.state.lastPulledHeadMicros, isNull, reason: 'a merge adopts the result as well');

      await settle([a, b]);
      for (final d in [a, b]) {
        expect(d.sets[x]!.fields['reps'], 9, reason: '${d.name}: the newer edit beats the restored copy');
      }
      expect(remoteSnapshot(remote)['tombstones'], isEmpty);
    });
  });

  test('Recently deleted travels as deletedAt; only deleting for good is a tombstone', () async {
    final a = await phone('A');
    final b = await phone('B');
    await a.signIn();
    await b.signIn();
    final s = await a.startSession();
    final x = await a.logSet(s);
    await a.finishSession(s);
    await settle([a, b]);

    // Deleted: in Recently deleted on every phone, and restorable there.
    await a.store.put(SyncEntity.session, s, {'deletedAt': clock.ms});
    await settle([a, b]);
    expect(b.sessions[s]!.fields['deletedAt'], isNotNull);
    expect(b.sets, contains(x));
    expect(remoteSnapshot(remote)['tombstones'], isEmpty);

    clock.advance(const Duration(minutes: 1));
    await b.store.put(SyncEntity.session, s, {'deletedAt': null});
    await settle([a, b]);
    expect(a.sessions[s]!.fields['deletedAt'], isNull, reason: 'restored on the other phone');

    // Deleted for good (or purged after 30 days): gone everywhere, sets too.
    await a.store.remove(SyncEntity.session, s);
    await settle([a, b]);
    expect(b.sessions, isNot(contains(s)));
    expect(b.sets, isNot(contains(x)));
    expect(remoteSnapshot(remote)['tombstones'], containsAll(['session/$s', 'set/$x']));
  });
}
