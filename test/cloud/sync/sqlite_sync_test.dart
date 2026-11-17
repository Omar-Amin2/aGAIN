// The app's v7 database end to end: the change-tracking triggers, the
// SQLite sync store and the engine on one database per phone, written by the
// app's own repositories and by DataEraser, DemoSeeder, the library refresh
// and BackupService, as `main` wires them. (memory_sync_store_test runs the
// store contract on both stores; sync_convergence_test the randomized runs.)

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:workout_tracker/db/demo_seeder.dart';
import 'package:workout_tracker/db/library_seed.dart';
import 'package:workout_tracker/db/repositories/body_measurement_repository.dart';
import 'package:workout_tracker/db/repositories/exercise_repository.dart';
import 'package:workout_tracker/db/repositories/goal_repository.dart';
import 'package:workout_tracker/db/repositories/profile_repository.dart';
import 'package:workout_tracker/db/repositories/routine_repository.dart';
import 'package:workout_tracker/db/repositories/session_repository.dart';
import 'package:workout_tracker/db/sync_triggers.dart';
import 'package:workout_tracker/models/body_measurement.dart';
import 'package:workout_tracker/models/checkin.dart';
import 'package:workout_tracker/db/repositories/checkin_repository.dart';
import 'package:workout_tracker/models/exercise.dart';
import 'package:workout_tracker/models/goal.dart';
import 'package:workout_tracker/models/routine.dart';
import 'package:workout_tracker/models/routine_exercise.dart';
import 'package:workout_tracker/models/set_entry.dart';
import 'package:workout_tracker/models/user_profile.dart';
import 'package:workout_tracker/models/workout_session.dart';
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

  Future<Device> phone(String name, {Duration skew = Duration.zero}) async {
    final db = await SqliteTestDb.open(clock: () => clock.now().add(skew));
    addTearDown(db.close);
    final d = Device(name, remote: remote, clock: clock, skew: skew, db: db);
    await d.install();
    return d;
  }

  SqliteTestDb sql(Device d) => d.db as SqliteTestDb;

  /// The phone's database, its triggers' clock set to the phone's now (the
  /// repositories write straight to it).
  Future<Database> database(Device d) async {
    await sql(d).tick();
    return sql(d).db;
  }

  Future<Map<String, Object?>> row(Device d, String table, Object id) async =>
      (await sql(d).db.query(table, where: 'id = ?', whereArgs: [id])).single;

  Future<List<String>> outbox(Device d) async => [for (final e in await d.db.outbox()) e.key.toString()];

  group('the triggers, under the app repositories', () {
    test('a routine save queues the routine once; its items are part of it', () async {
      final a = await phone('A');
      await a.signIn();
      final routines = RoutineRepository(await database(a));
      final push = Routine(id: 'r1', name: 'Push', createdAt: clock.now());
      RoutineExercise item(String id, String exercise, int order, {int reps = 8}) => RoutineExercise(
        id: id,
        routineId: 'r1',
        exerciseId: exercise,
        targetSets: 3,
        targetReps: reps,
        targetWeight: 60,
        orderInRoutine: order,
        restSeconds: 90,
      );
      await routines.save(push, [item('i1', 'seed-bench', 0), item('i2', 'seed-row', 1)]);
      expect(await outbox(a), ['routine/r1']);
      final first = (await row(a, 'routines', 'r1'))['updated_at'] as int;
      expect(first, greaterThan(0));

      clock.advance(const Duration(minutes: 1));
      await routines.save(push, [item('i2', 'seed-row', 0, reps: 10)]);
      expect((await row(a, 'routines', 'r1'))['updated_at'], greaterThan(first),
          reason: 'editing and removing an item changes the routine');
      expect(await outbox(a), ['routine/r1']);
      expect(await a.db.tombstones(), isEmpty, reason: 'items are no records of their own');
      final doc = (await a.db.record(SyncEntity.routine, 'r1'))!;
      expect([for (final i in doc.fields['items']! as List) ((i as Map)['id'], i['targetReps'])], [('i2', 10)]);
    });

    test('an item moved to another routine changes both', () async {
      final a = await phone('A');
      await a.signIn();
      final routines = RoutineRepository(await database(a));
      await routines.save(Routine(id: 'r1', name: 'Push', createdAt: clock.now()), [
        const RoutineExercise(id: 'i1', routineId: 'r1', exerciseId: 'seed-bench', targetSets: 3, targetReps: 8, targetWeight: 60, orderInRoutine: 0),
      ]);
      await routines.save(Routine(id: 'r2', name: 'Pull', createdAt: clock.now()), const []);
      await a.db.store.transaction((t) => t.clearOutbox());
      final before = [(await row(a, 'routines', 'r1'))['updated_at'] as int, (await row(a, 'routines', 'r2'))['updated_at'] as int];
      await (await database(a)).update('routine_exercises', {'routine_id': 'r2'}, where: 'id = ?', whereArgs: ['i1']);
      expect((await row(a, 'routines', 'r1'))['updated_at'], greaterThan(before[0]));
      expect((await row(a, 'routines', 'r2'))['updated_at'], greaterThan(before[1]));
      expect(await outbox(a), unorderedEquals(['routine/r1', 'routine/r2']));
    });

    test('a heartbeat stamps nothing; a real change does', () async {
      final a = await phone('A');
      await a.signIn();
      final sessions = SessionRepository(await database(a));
      await sessions.insertSession(WorkoutSession(id: 's1', date: clock.now(), durationSeconds: 0));
      await a.db.store.transaction((t) => t.clearOutbox());
      final stamped = (await row(a, 'workout_sessions', 's1'))['updated_at'];
      clock.advance(const Duration(minutes: 1));
      await sessions.touchSession('s1', clock.now());
      expect((await row(a, 'workout_sessions', 's1'))['updated_at'], stamped,
          reason: 'last_active_at stays on the phone');
      expect(await outbox(a), isEmpty);
      await sql(a).tick();
      await sessions.finishSession('s1', 60, clock.now());
      expect((await row(a, 'workout_sessions', 's1'))['updated_at'], greaterThan(stamped as int));
      expect(await outbox(a), ['session/s1']);
    });

    test('a profile save is one queued record and never a tombstone', () async {
      final a = await phone('A');
      await a.signIn();
      final profile = ProfileRepository(await database(a));
      await profile.save(const UserProfile(heightCm: 180, weightKg: 80));
      final first = (await row(a, 'user_profile', 1))['updated_at'] as int;
      await profile.save(const UserProfile(heightCm: 181, weightKg: 80));
      expect((await row(a, 'user_profile', 1))['updated_at'], greaterThan(first));
      expect((await outbox(a)).where((k) => k.startsWith('profile/')), ['profile/profile']);
      expect(await outbox(a), isNot(contains(startsWith('measurement/'))),
          reason: 'weigh-ins are logged in Measures (BodyStore), not by the profile');
      expect(await a.db.tombstones(), isEmpty);
    });

    test('a custom exercise is tracked from its insert; a library one once the lifter changes it', () async {
      final a = await phone('A');
      await a.signIn();
      final exercises = ExerciseRepository(await database(a));
      await exercises.insert(const Exercise(
          id: 'u-fly', name: 'Cable Fly', muscleGroup: 'Chest', equipmentType: 'Cable', isCustom: true));
      await (await database(a)).insert('exercises',
          {'id': 'fedb-New', 'name': 'New', 'muscle_group': 'Back', 'equipment_type': 'Cable'});
      expect(await outbox(a), ['exercise/u-fly']);
      expect((await row(a, 'exercises', 'fedb-New'))['updated_at'], 0);
      await exercises.updateDetails(const Exercise(
          id: 'fedb-New', name: 'New', muscleGroup: 'Back', equipmentType: 'Cable', notes: 'slow'));
      expect(await outbox(a), ['exercise/u-fly', 'exercise/fedb-New']);
    });

    test('the stamp is the hybrid clock: never more than 12 h ahead, always past the version it replaces',
        () async {
      final a = await phone('A');
      // A value pulled from a phone two days ahead (the pull clamps it; the
      // trigger must cap its own ticks anyway).
      final ahead = clock.ms + const Duration(days: 2).inMilliseconds;
      await a.db.store.transaction((t) => t.observeClock(ahead));
      final s = await a.startSession(id: 's1');
      expect((await row(a, 'workout_sessions', s))['updated_at'], clock.ms + SyncTriggers.ceilingMs);
      expect((await a.db.state()).hlc, ahead, reason: 'the clock never goes back');
      // The device clock goes back an hour: the edit still beats the version it edits.
      clock.advance(const Duration(hours: -1));
      await a.finishSession(s);
      expect((await row(a, 'workout_sessions', s))['updated_at'],
          clock.ms + const Duration(hours: 1).inMilliseconds + SyncTriggers.ceilingMs + 1);
      // A delete is stamped past the version it deletes too.
      await a.db.remove(SyncEntity.session, s);
      expect((await a.db.tombstones())[SyncKey(SyncEntity.session, s)],
          clock.ms + const Duration(hours: 1).inMilliseconds + SyncTriggers.ceilingMs + 2);
    });
  });

  group('the store', () {
    test('a pulled workout update keeps its sets (UPDATE, never REPLACE)', () async {
      final a = await phone('A');
      final b = await phone('B');
      await a.signIn();
      await b.signIn();
      final s = await a.startSession();
      final sets = [for (var i = 1; i <= 3; i++) await a.logSet(s, setNumber: i)];
      await settle([a, b]);
      clock.advance(const Duration(minutes: 30));
      await a.finishSession(s);
      await settle([a, b]);
      expect((await b.allSessions())[s]!.fields['finishedAt'], isNotNull);
      expect((await b.allSets()).keys, unorderedEquals(sets));
    });

    test('a damaged JSON value is uploaded as empty rather than stopping every upload', () async {
      final a = await phone('A');
      await a.signIn();
      await RoutineRepository(await database(a)).save(Routine(id: 'r1', name: 'Push', createdAt: clock.now()), [
        const RoutineExercise(id: 'i1', routineId: 'r1', exerciseId: 'seed-bench', targetSets: 3, targetReps: 8, targetWeight: 60, orderInRoutine: 0),
      ]);
      await sql(a).db.rawUpdate("UPDATE routine_exercises SET set_rest_seconds = '[90,' WHERE id = 'i1'");
      final report = await a.sync();
      expect(report.ok, isTrue);
      expect(report.pushed, 1);
      final items = remote.doc(uid, 'routines', 'r1')!['items'] as List;
      expect((items.single as Map)['setRestSeconds'], isNull);
    });

    test('a pulled row that breaks a CHECK a v1 install lacks is refused on every install', () async {
      final a = await phone('A');
      await expectLater(
        a.db.store.transaction((t) => t.write(SyncEntity.routine, 'r1', {'name': '  ', 'createdAt': 1}, updatedAt: 5)),
        throwsArgumentError,
      );
      expect(await a.db.record(SyncEntity.routine, 'r1'), isNull);
      // Through the engine: skipped and counted, the rest of the page kept.
      await a.signIn();
      remote.seed(uid, 'routines', 'bad', {'name': ' ', 'createdAt': 1, 'items': const [], 'updatedAt': 5, 'deviceId': 'x', 'deleted': false});
      remote.seed(uid, 'routines', 'good', {'name': 'Legs', 'createdAt': 1, 'items': const [], 'updatedAt': 5, 'deviceId': 'x', 'deleted': false});
      remote.seedHead(uid, {'lastWriteAt': remote.nowMicros});
      final report = await a.pull();
      expect(report.malformed, 1);
      expect((await a.db.records(SyncEntity.routine)).keys, ['good']);
    });

    for (final aFirst in [true, false]) {
      test('one file imported on two phones before they synced: every phone keeps the smaller id '
          '(${aFirst ? 'smaller' : 'larger'} uploaded first)', () async {
        final a = await phone('A');
        final b = await phone('B');
        final c = await phone('C');
        Future<void> import(Device d, String id) async {
          final sessions = SessionRepository(await database(d));
          final start = DateTime.utc(2026, 9, 1, 18);
          await sessions.insertSession(WorkoutSession(
            id: id,
            date: start,
            durationSeconds: 3600,
            finishedAt: start.add(const Duration(hours: 1)),
            name: 'Push',
            importSource: 'strong',
            importKey: 'strong:2026-09-01T18:00:00|Push',
          ));
          await sessions.insertSet(SetEntry(
              id: '$id-set', sessionId: id, exerciseId: 'seed-bench', actualReps: 5, actualWeight: 100, setNumber: 1));
        }

        await import(a, 'aaa');
        await import(b, 'bbb');
        await a.signIn();
        await b.signIn();
        await c.signIn();
        for (final d in aFirst ? [a, b] : [b, a]) {
          await d.sync();
        }
        await settle([a, b, c]);
        for (final d in [a, b, c]) {
          expect((await d.allSessions()).keys, ['aaa'], reason: d.name);
          expect((await d.allSets()).keys, ['aaa-set'], reason: d.name);
          expect(await d.db.parked(), isEmpty, reason: d.name);
          expect(await d.db.outbox(), isEmpty, reason: d.name);
        }
        expect(remote.doc(uid, 'sessions', 'bbb')!['deleted'], isTrue);
        expect(remote.doc(uid, 'sets', 'bbb-set')!['deleted'], isTrue);
        expect(remote.doc(uid, 'sessions', 'aaa')!['deleted'], isFalse);
      });
    }

    test("a stand-in for another phone's newer library exercise is completed by the library", () async {
      final a = await phone('A');
      await a.db.store.transaction((t) => t.insertPlaceholder(SyncEntity.exercise, 'fedb-Lunge', {
            'name': 'Lunge (from the other phone)',
            'muscleGroup': 'Legs',
            'equipmentType': 'Other',
            'isCustom': false,
          }));
      SharedPreferences.setMockInitialValues({});
      final library = LibrarySeed.parse('''
{"source":"test","seeds":{},
 "exercises":[{"id":"fedb-Lunge","name":"Dumbbell Lunge","muscle":"Legs","equipment":"Dumbbell",
   "unilateral":true,"instructions":["Step"],"images":["L/0.jpg"],"level":"beginner","mechanic":"compound",
   "category":"strength","tracking":"weightReps","bwFactor":0,"primary":["quadriceps"],"secondary":[]}]}
''');
      await a.signIn();
      await library.refresh(await database(a), await SharedPreferences.getInstance());
      final lunge = await row(a, 'exercises', 'fedb-Lunge');
      expect((lunge['name'], lunge['equipment_type'], lunge['instructions']),
          ('Dumbbell Lunge', 'Dumbbell', '["Step"]'));
      expect(lunge['level'], 'beginner');
      expect(lunge['updated_at'], 0, reason: 'the library is nobody\'s change');
      expect(await a.db.outbox(), isEmpty, reason: 'a refresh queues nothing');
    });
  });

  group('end to end on the app repositories', () {
    test('what one phone logs reaches the other, and its edits and deletes come back', () async {
      final a = await phone('A');
      final b = await phone('B');
      await a.signIn();
      await b.signIn();
      final adb = await database(a);
      const item = RoutineExercise(
          id: 'i1', routineId: 'r1', exerciseId: 'seed-bench', targetSets: 3, targetReps: 8, targetWeight: 60, orderInRoutine: 0);
      final push = Routine(id: 'r1', name: 'Push', createdAt: clock.now());
      await RoutineRepository(adb).save(push, [item]);
      final sessions = SessionRepository(adb);
      await sessions.insertSession(WorkoutSession(id: 's1', date: clock.now(), durationSeconds: 0, routineId: 'r1', name: 'Push'));
      await sessions.insertSet(SetEntry(
          id: 'e1', sessionId: 's1', exerciseId: 'seed-bench', actualReps: 8, actualWeight: 60, setNumber: 1, loggedAt: clock.now()));
      await sessions.finishSession('s1', 1800, clock.now());
      await GoalRepository(adb).insert(
          const Goal(id: 'g1', type: GoalType.targetOneRepMax, targetValue: 140, targetExerciseId: 'seed-bench'));
      await settle([a, b]);

      final bdb = await database(b);
      expect((await RoutineRepository(bdb).getItems('r1')).single.id, 'i1', reason: 'items keep their ids');
      expect((await SessionRepository(bdb).getSession('s1'))!.isFinished, isTrue);
      expect([for (final e in await SessionRepository(bdb).getAllSets()) e.id], ['e1']);
      expect([for (final g in await GoalRepository(bdb).getAll()) g.id], ['g1']);

      clock.advance(const Duration(minutes: 5));
      await RoutineRepository(await database(b)).save(push, [item.copyWith(targetReps: 10)]);
      await SessionRepository(await database(b)).deleteSession('s1');
      await settle([a, b]);
      expect((await RoutineRepository(adb).getItems('r1')).single.targetReps, 10);
      expect(await SessionRepository(adb).getAllSets(), isEmpty, reason: 'the sets went with their workout');
      expect(remote.doc(uid, 'sets', 'e1')!['deleted'], isTrue);
      for (final d in [a, b]) {
        expect(await d.db.outbox(), isEmpty);
        expect(await d.db.snapshot(), remoteSnapshot(remote), reason: d.name);
      }
    });

    test('body data goes up only with its consent, and withdrawing it erases every measurement', () async {
      final a = await phone('A');
      await a.signIn();
      final adb = await database(a);
      await ProfileRepository(adb).save(const UserProfile(heightCm: 180, weightKg: 81.5));
      await BodyMeasurementRepository(adb)
          .insert(BodyMeasurement(id: 'weigh-in', kind: MeasurementKind.weight, value: 81.5, measuredAt: clock.now()));
      await BodyMeasurementRepository(adb)
          .insert(BodyMeasurement(id: 'waist', kind: MeasurementKind.waist, value: 84, measuredAt: clock.now()));
      await a.sync();
      expect(remote.docs(uid, 'measurements'), isEmpty, reason: 'no body-data consent yet');
      expect(remote.doc(uid, 'meta', 'profile'), isNull);

      a.account = SyncAccount(uid: uid, consent: bodyConsent);
      expect(await a.engine.enqueueBodyData(), 3, reason: 'the profile, its weigh-in and the waist');
      await a.sync();
      expect(remote.docs(uid, 'measurements'), hasLength(2));
      expect(remote.doc(uid, 'meta', 'profile')!['weightKg'], 81.5);

      final b = await phone('B');
      b.account = SyncAccount(uid: uid, consent: bodyConsent);
      await b.signIn();
      await b.sync();
      expect(await BodyMeasurementRepository(await database(b)).latest(MeasurementKind.waist), isNotNull);
      expect((await ProfileRepository(await database(b)).get()).heightCm, 180);

      a.account = SyncAccount(uid: uid, consent: bodyOffConsent);
      await a.engine.purgeBodyData(uid);
      expect(remote.docs(uid, 'measurements'), isEmpty);
      expect(remote.doc(uid, 'meta', 'profile'), isNull);
      expect(await a.db.outbox(), isEmpty);
      expect(await (await database(a)).query('body_measurements'), hasLength(2), reason: 'the phone keeps its copy');
    });
  });

  group('check-ins and the body-data consent (SQLite)', () {
    test("purgeBodyData clears a stored check-in's weight and InBody values and queues it; note and photos stay",
        () async {
      final a = await phone('A');
      await a.signIn();
      a.account = SyncAccount(uid: uid, consent: bodyConsent);
      final adb = await database(a);
      await CheckinRepository(adb).insert(Checkin(
        id: 'ck',
        linkId: 'coach_alice',
        submittedAt: clock.now(),
        weightKg: 80.5,
        inbody: const {MeasurementKind.bodyFat: 18.5},
        note: 'good week',
        photoIds: const ['p1'],
      ));
      await CheckinRepository(adb).insert(Checkin(
          id: 'plain', linkId: 'coach_alice', submittedAt: clock.now(), note: 'only a note', photoIds: const ['p2']));
      await a.sync();
      expect(remote.doc(uid, 'checkins', 'ck')!['weightKg'], 80.5);
      expect(await a.db.outbox(), isEmpty);

      clock.advance(const Duration(hours: 1));
      a.account = SyncAccount(uid: uid, consent: bodyOffConsent);
      await a.engine.purgeBodyData(uid);
      final row = (await adb.query('checkins', where: 'id = ?', whereArgs: ['ck'])).single;
      expect((row['weight_kg'], row['inbody']), (null, null));
      expect((row['note'], row['photo_ids']), ('good week', '["p1"]'));
      expect([for (final e in await a.db.outbox()) e.id], ['ck'], reason: 'the plain one had nothing to clear');

      await a.sync();
      final doc = remote.doc(uid, 'checkins', 'ck')!;
      expect((doc['weightKg'], doc['inbody'], doc['note']), (null, null, 'good week'));
      expect(await a.db.outbox(), isEmpty);
    });
  });

  group('writes with tracking off (critic E10)', () {
    /// The app's eraser and backup on [d]'s database, registered with its
    /// engine as `main` does.
    Future<(DataEraser, BackupService)> wire(Device d) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final db = sql(d).db;
      final dir = Directory.systemTemp.createTempSync('wt_sqlite_sync');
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

    test('Erase all data deletes nothing in the account and keeps the install', () async {
      final a = await phone('A');
      await a.signIn();
      final s = await a.startSession();
      final kept = await a.logSet(s);
      await a.finishSession(s);
      await settle([a]);
      await a.db.remove(SyncEntity.set, kept); // not uploaded yet
      final before = await a.db.state();
      final cloud = remoteSnapshot(remote);
      final (eraser, _) = await wire(a);

      await eraser.eraseAll();

      final after = await a.db.state();
      expect(await a.db.tombstones(), isEmpty, reason: 'no erased row became a delete');
      expect(await a.db.outbox(), isEmpty);
      expect(after.ownerUid, isNull);
      expect(after.deviceId, before.deviceId, reason: 'still the same install');
      expect(after.hlc, greaterThanOrEqualTo(before.hlc), reason: 'the clock never goes back');
      expect(await a.allSessions(), isEmpty);
      expect(remoteSnapshot(remote), cloud, reason: 'the erase sent nothing');

      await a.signIn();
      await settle([a]);
      expect((await a.allSets()).keys, [kept], reason: 'the account comes back as it was');
      expect(remoteSnapshot(remote), cloud);
    });

    test('a replace-restore deletes nothing and its workouts reach the account', () async {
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

      final (_, fromC) = await wire(c);
      final file = await fromC.createBackup();
      final (_, onA) = await wire(a);
      await onA.restore(await onA.inspect(await file.file.readAsBytes()));

      expect(await a.db.tombstones(), isEmpty, reason: 'the replaced workout is no delete');
      expect(await outbox(a), containsAll(['session/$theirs', 'set/$theirSet']), reason: 'adopted');
      final restored = await row(a, 'workout_sessions', theirs);
      expect(restored['updated_at'], (await row(c, 'workout_sessions', theirs))['updated_at'],
          reason: 'a restored row keeps its version');
      expect(restored['device_id'], isNull, reason: "the writer is a phone's, not part of a backup");

      await settle([a, b]);
      expect((await b.allSets()).keys, contains(theirSet));
      expect((await a.allSessions()).keys, containsAll([mine, theirs]), reason: 'the account copy comes back');
      expect(remoteSnapshot(remote)['tombstones'], isEmpty);
    });

    test('the demo seeder queues nothing, and its history uploads at sign-in with its own dates', () async {
      final a = await phone('A');
      await a.signIn();
      await DemoSeeder(await database(a)).seedIfEmpty(now: clock.now());
      expect(await a.db.outbox(), isEmpty);
      expect(await a.db.tombstones(), isEmpty, reason: 'its Recently deleted workout is a soft delete');
      final db = sql(a).db;
      for (final s in await db.query('workout_sessions')) {
        final when = [s['date'], s['finished_at'], s['deleted_at']].whereType<int>().reduce((x, y) => x > y ? x : y);
        expect(s['updated_at'], when, reason: 'a workout is stamped by its own dates');
      }
      for (final e in await db.query('set_entries')) {
        expect(e['updated_at'], e['logged_at']);
      }
      final queued = await a.engine.adoptLocalDataset();
      expect(queued, greaterThan(100));
      await settle([a]);
      expect(remote.docs(uid, 'sessions'), hasLength((await db.query('workout_sessions')).length));
      expect(remote.docs(uid, 'sets'), hasLength((await db.query('set_entries')).length));
    });
  });
}
