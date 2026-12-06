import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:workout_tracker/services/cloud/fake_sync_remote.dart';
import 'package:workout_tracker/services/cloud/install_id_store.dart';
import 'package:workout_tracker/services/cloud/sync_engine.dart';
import 'package:workout_tracker/services/cloud/sync_models.dart';
import 'package:workout_tracker/services/cloud/sync_remote.dart';
import 'package:workout_tracker/services/cloud/sync_schema.dart';
import 'package:workout_tracker/services/cloud/sync_store.dart';

import 'sync_harness.dart';

void main() {
  late TestClock clock;
  late FakeSyncRemote remote;

  setUp(() {
    clock = TestClock();
    remote = fakeRemote(clock);
  });

  Future<Device> guest(String name) async {
    final d = Device(name, remote: remote, clock: clock);
    await d.install();
    return d;
  }

  void expectConverged(List<Device> devices) {
    final cloud = remoteSnapshot(remote);
    for (final d in devices) {
      expect(d.store.outbox, isEmpty, reason: '${d.name} still has changes to send');
      expect(d.store.parkedDocs, isEmpty, reason: '${d.name} still waits for parents');
      expect(d.store.snapshot(), cloud, reason: '${d.name} differs from the cloud');
    }
  }

  /// A history like a real one: routines, a custom exercise, a goal, a note on
  /// a library exercise, finished workouts with sets, a deleted set.
  Future<void> history(Device d, {int workouts = 3}) async {
    await d.store.put(SyncEntity.exercise, '${d.name}-cable-fly', {
      'name': 'Cable Fly',
      'muscleGroup': 'Chest',
      'equipmentType': 'Cable',
      'isCustom': true,
    });
    await d.store.put(SyncEntity.exercise, 'seed-squat', {'notes': 'knees out'});
    final r = await d.saveRoutine('Push', ['seed-bench', '${d.name}-cable-fly']);
    await d.store.put(SyncEntity.goal, '${d.name}-goal', {
      'type': 'targetOneRepMax',
      'targetValue': 140.0,
      'targetExerciseId': 'seed-bench',
    });
    for (var w = 0; w < workouts; w++) {
      final s = await d.startSession(routineId: r);
      for (var i = 0; i < 4; i++) {
        await d.logSet(s, setNumber: i + 1, reps: 5 + i);
        clock.advance(const Duration(minutes: 2));
      }
      await d.logSet(s, exerciseId: '${d.name}-cable-fly', setNumber: 1);
      await d.finishSession(s);
      clock.advance(const Duration(days: 2));
    }
    await d.store.remove(SyncEntity.set, d.sets.keys.first);
  }

  group('first sign-in and a second device (money.md §3.8)', () {
    test("a guest's history is uploaded whole, then a fresh install downloads it", () async {
      final a = await guest('A');
      await history(a);
      final attach = await a.signIn();
      expect(attach.enqueued, greaterThan(15));
      final up = await a.sync();
      expect(up.outcome, SyncOutcome.synced);
      expect(up.pending, 0);

      final b = await guest('B');
      await b.signIn();
      final down = await b.sync();
      expect(down.outcome, SyncOutcome.synced);
      expect(down.pushed, 0, reason: 'a fresh install has nothing of its own to send');
      expectConverged([a, b]);
      expect(b.sets, hasLength(a.sets.length));
      expect(b.store.record(SyncEntity.exercise, 'seed-squat')!.fields['notes'], 'knees out');
    });

    test('a large history downloads in pages and resumes after an interruption', () async {
      final a = Device('A', remote: remote, clock: clock, limits: const SyncLimits(pushBatchSize: 200));
      await a.install();
      await a.signIn();
      final s = await a.startSession();
      for (var i = 0; i < 1234; i++) {
        await a.logSet(s, setNumber: i + 1);
      }
      // A slow connection: a batch every 10 s, further apart than the 5 s
      // cursor overlap.
      remote.beforeCommit = (_) async => clock.advance(const Duration(seconds: 10));
      await a.sync();
      remote.beforeCommit = null;

      final b = Device('B', remote: remote, clock: clock, limits: const SyncLimits(pullPageSize: 100));
      await b.install();
      await b.signIn();
      var pages = 0;
      remote.beforeQuery = (c) async {
        if (c == 'sets' && ++pages == 6) remote.offline = true; // the train goes into a tunnel
      };
      final cut = await b.sync();
      expect(cut.outcome, SyncOutcome.offline);
      final partial = b.sets.length;
      expect(partial, inInclusiveRange(400, 600));
      remote.offline = false;
      remote.beforeQuery = null;
      final readsBefore = remote.reads;
      await b.sync();
      expect(b.sets, hasLength(1234));
      // It resumed from its cursor: what it re-reads is the cursor overlap
      // (at most the batch the cursor sat in), not the whole history.
      expect(remote.reads - readsBefore, lessThan(1234 - partial + 200 + 20));
      expectConverged([a, b]);
    });

    test('two phones with guest data merge into one account without duplicates', () async {
      final a = await guest('A');
      final b = await guest('B');
      await history(a, workouts: 2);
      await history(b, workouts: 2);
      // Both noted the same library exercise; B's note is the later one.
      await a.store.put(SyncEntity.exercise, 'seed-bench', {'notes': 'from A'});
      clock.advance(const Duration(seconds: 1));
      await b.store.put(SyncEntity.exercise, 'seed-bench', {'notes': 'from B'});
      final aSets = a.sets.length;
      final bSets = b.sets.length;
      await a.signIn();
      await b.signIn();
      await settle([a, b]);
      expectConverged([a, b]);
      expect(a.sets, hasLength(aSets + bSets));
      expect(a.store.record(SyncEntity.exercise, 'seed-bench')!.fields['notes'], 'from B');
      expect(a.store.records(SyncEntity.routine), hasLength(2));
    });

    test("'erase this phone and sign in' replaces local data with the account's", () async {
      final a = await guest('A');
      await history(a);
      await a.signIn();
      await a.sync();
      final b = await guest('B');
      final junk = await b.startSession();
      await b.logSet(junk);
      final attach = await b.signIn(mode: AttachMode.replaceLocal);
      expect(attach.erased, isTrue);
      expect(attach.enqueued, 0);
      await b.sync();
      expect(b.sessions, isNot(contains(junk)));
      expect(remote.doc(uid, 'sessions', junk), isNull, reason: 'erased data never reaches the account');
      expectConverged([a, b]);
    });

    test('sign out keeping the data, sign back in: nothing is lost or duplicated', () async {
      final a = await guest('A');
      await history(a);
      await a.signIn();
      await a.sync();
      await a.engine.detach();
      // Signed out: a new workout and a deletion, recorded as guest data.
      final s = await a.startSession();
      await a.logSet(s);
      final gone = a.sets.keys.first;
      await a.store.remove(SyncEntity.set, gone);
      await a.signIn();
      await a.sync();
      final b = await guest('B');
      await b.signIn();
      await b.sync();
      expectConverged([a, b]);
      expect(b.sessions, contains(s));
      expect(b.sets, isNot(contains(gone)), reason: 'a delete made while signed out is not undone');
    });
  });

  group('two devices, offline and online', () {
    test('both log into the same workout offline; every set is kept', () async {
      final a = await guest('A');
      final b = await guest('B');
      await a.signIn();
      await b.signIn();
      final s = await a.startSession();
      await a.logSet(s);
      await settle([a, b]);
      remote.offline = true;
      final fromA = [for (var i = 0; i < 3; i++) await a.logSet(s, setNumber: 2 + i)];
      final fromB = [for (var i = 0; i < 3; i++) await b.logSet(s, setNumber: 2 + i)];
      expect((await a.sync()).outcome, SyncOutcome.offline);
      expect((await b.sync()).outcome, SyncOutcome.offline);
      await settle([a, b]);
      expectConverged([a, b]);
      expect(a.sets.keys, containsAll([...fromA, ...fromB]));
    });

    test('a deletion reaches every device, its sets included, and a third device never sees them', () async {
      final a = await guest('A');
      final b = await guest('B');
      await history(a, workouts: 2);
      await a.signIn();
      await b.signIn();
      await settle([a, b]);
      final s = a.sessions.keys.first;
      final offlineSet = await b.logSet(s, setNumber: 9); // B, offline, logs into it
      await a.store.remove(SyncEntity.session, s);
      await a.sync();
      await settle([a, b]);
      expect(b.sessions, isNot(contains(s)));
      expect(b.sets.values.where((r) => r.fields['sessionId'] == s), isEmpty);
      expect(remote.doc(uid, 'sets', offlineSet)!['deleted'], isTrue);
      final c = await guest('C');
      await c.signIn();
      await c.sync();
      expect(c.sessions, isNot(contains(s)));
      expect(c.sets, isNot(contains(offlineSet)));
      expectConverged([a, b, c]);
    });

    test('a delete beats a concurrent edit, whichever arrives first', () async {
      for (final deleteFirst in [true, false]) {
        remote = fakeRemote(clock);
        final a = await guest('A');
        final b = await guest('B');
        await a.signIn();
        await b.signIn();
        final s = await a.startSession();
        final e = await a.logSet(s);
        await a.logSet(s, setNumber: 2);
        await settle([a, b]);
        await a.store.remove(SyncEntity.set, e);
        clock.advance(const Duration(seconds: 1));
        await b.editSet(e, reps: 20); // later than the delete, still loses
        if (deleteFirst) {
          await a.sync();
          await b.sync();
        } else {
          await b.sync();
          await a.sync();
        }
        await settle([a, b]);
        expect(a.sets, isNot(contains(e)), reason: 'deleteFirst: $deleteFirst');
        expect(b.sets, isNot(contains(e)), reason: 'deleteFirst: $deleteFirst');
        expectConverged([a, b]);
      }
    });
  });

  group('a phone whose clock is two days behind', () {
    Future<(Device, Device)> twoPhones() async {
      final a = await guest('A');
      final s = await guest('S');
      s.skew = const Duration(days: -2);
      await a.signIn();
      await s.signIn();
      return (a, s);
    }

    for (final pushOnly in [false, true]) {
      test('its edit of a set logged on a correct phone is kept${pushOnly ? ' (push only)' : ''}', () async {
        final (a, s) = await twoPhones();
        final e = await a.logSet(await a.startSession(), reps: 5);
        await a.sync();
        await s.sync();
        clock.advance(const Duration(minutes: 1));
        await s.editSet(e, reps: 42);
        final report = pushOnly ? await s.push() : await s.sync();
        expect(report.rejected, 0);
        expect(report.pushed, 1);
        expect(s.sets[e]!.fields['reps'], 42, reason: 'the edit stays on the phone');
        expect(remote.doc(uid, 'sets', e)!['reps'], 42, reason: 'and reaches the cloud');
        await settle([a, s]);
        expect(a.sets[e]!.fields['reps'], 42);
        expectConverged([a, s]);
      });
    }

    test('its delete beats a newer edit from a correct phone, in a few writes', () async {
      final (a, s) = await twoPhones();
      final e = await a.logSet(await a.startSession(), reps: 5);
      await a.sync();
      await s.sync();
      await s.store.remove(SyncEntity.set, e);
      clock.advance(const Duration(minutes: 1));
      await a.editSet(e, reps: 12);
      await a.sync();
      var commits = 0;
      remote.beforeCommit = (_) async {
        if (++commits > 10) throw StateError('the delete is going round in circles');
      };
      final report = await s.sync();
      remote.beforeCommit = null;
      expect(report.ok, isTrue);
      expect(commits, lessThanOrEqualTo(3));
      expect(remote.doc(uid, 'sets', e)!['deleted'], isTrue);
      await settle([a, s]);
      expect(a.sets, isNot(contains(e)), reason: 'deletes are final');
      expectConverged([a, s]);
    });

    test('a refusal that keeps re-queuing itself stops after a few tries and waits', () async {
      final (a, s) = await twoPhones();
      final e = await a.logSet(await a.startSession(), reps: 5);
      await a.sync();
      await s.sync();
      await s.store.remove(SyncEntity.set, e);
      // A cloud copy the rules could never have accepted (three days ahead):
      // each answer re-queues the delete, and each delete is refused.
      remote.seed(uid, 'sets', e, {
        ...remote.doc(uid, 'sets', e)!..remove('serverUpdatedAt'),
        'updatedAt': clock.ms + const Duration(days: 3).inMilliseconds,
      });
      remote.seedHead(uid, {...remote.headData(uid)!, 'lastWriteAt': remote.nowMicros});
      var commits = 0;
      remote.beforeCommit = (_) async {
        if (++commits > 20) throw StateError('no end to the run');
      };
      final report = await s.sync();
      remote.beforeCommit = null;
      expect(commits, lessThanOrEqualTo(2 * const SyncLimits().maxSendsPerRun + 1));
      expect(report.rejected, 1, reason: 'counted and kept, never dropped');
      expect(s.store.outbox.single.key, SyncKey(SyncEntity.set, e));
      expect(s.store.outbox.single.retryAt, isNotNull, reason: 'it waits out a backoff');
      expect(s.sets, isNot(contains(e)));
    });
  });

  group('sessions from before v7 (no writer)', () {
    test('a download that stops before the sets never lets the new phone prune them', () async {
      final a = await guest('A');
      final legacy = await a.startSession(legacy: true);
      for (var i = 1; i <= 5; i++) {
        await a.logSet(legacy, setNumber: i);
      }
      await a.finishSession(legacy);
      await a.signIn();
      await a.sync();
      expect(remote.doc(uid, 'sessions', legacy)![SyncSchema.writerField], 'install-A', reason: 'claimed at upload');
      expect(a.sessions[legacy]!.fields[SyncSchema.writerField], 'install-A');

      final b = await guest('B');
      await b.signIn();
      remote.beforeQuery = (collection) async {
        if (collection == 'sets') throw const SyncRemoteException(SyncErrorKind.network, 'signal lost');
      };
      expect((await b.sync()).outcome, SyncOutcome.offline);
      remote.beforeQuery = null;
      expect(b.sessions, contains(legacy));
      expect(b.sets, isEmpty);

      expect(await b.pruneEmptySessions(), isEmpty, reason: "A's workout is not B's to prune");
      await settle([a, b]);
      for (final d in [a, b]) {
        expect(d.sets.values.where((e) => e.fields['sessionId'] == legacy), hasLength(5), reason: d.name);
      }
      expectConverged([a, b]);
    });

    test('an empty one made here still waits and is pruned quietly', () async {
      final a = await guest('A');
      await a.signIn();
      final empty = await a.startSession(legacy: true);
      await a.sync();
      expect(remote.doc(uid, 'sessions', empty), isNull, reason: 'held back until it has a set');
      expect(await a.pruneEmptySessions(), [empty]);
      await a.sync();
      expect(remote.doc(uid, 'sessions', empty)?['deleted'], anyOf(isNull, isTrue), reason: 'never a live copy');
    });
  });

  group('device identity (critic E9)', () {
    test('a database restored onto a new phone takes that phone\'s id and keeps its queue', () async {
      final a = await guest('A');
      await a.signIn();
      final s = await a.startSession();
      await a.logSet(s);
      await a.sync();
      final unsent = await a.logSet(s, setNumber: 2); // backed up before it was uploaded
      // The new phone restores A's database (Auto Backup) but has its own id.
      final c = Device(
        'C',
        remote: remote,
        clock: clock,
        store: a.store.cloneDatabase(clock: clock.now),
      );
      expect(c.store.state.deviceId, 'install-A');
      final report = await c.sync();
      expect(report.deviceIdChanged, isTrue);
      expect(c.store.state.deviceId, 'install-C');
      expect(
        remote.doc(uid, 'sets', unsent)!['deviceId'],
        'install-C',
        reason: 'the queued change still went up',
      );
      expect(c.sessions[s]!.fields['writerDeviceId'], 'install-A', reason: 'the old phone stays the writer');
      expect((await c.sync()).deviceIdChanged, isFalse);
      // The old phone keeps its own id; both stay in sync.
      await a.sync();
      expect(a.store.state.deviceId, 'install-A');
      await settle([a, c]);
      expectConverged([a, c]);
    });

    test("a free phone restored from the backed-up one hasn't synced here: it reads the account afresh", () async {
      final a = await guest('A');
      await a.signIn();
      a.account = SyncAccount(uid: uid, consent: consent, liveSync: false);
      await a.logSet(await a.startSession());
      expect((await a.sync()).outcome, SyncOutcome.synced);
      expect(remote.headData(uid)!['backupDevice'], 'install-A');
      // The AI connector adds a routine, which A downloads.
      remote.seed(uid, 'routines', 'from-ai', {'name': 'Legs', 'createdAt': 1, 'items': const [],
          'updatedAt': clock.now().millisecondsSinceEpoch, 'deviceId': 'mcp', 'deleted': false});
      remote.seedHead(uid, {...remote.headData(uid)!, 'lastWriteAt': remote.nowMicros, 'lastWriteDevice': 'mcp'});
      expect((await a.sync()).outcome, SyncOutcome.synced);
      expect(a.store.state.cursors, isNotEmpty, reason: 'A has synced with the account');
      final c = Device('C', remote: remote, clock: clock, store: a.store.cloneDatabase(clock: clock.now));
      c.account = SyncAccount(uid: uid, consent: consent, liveSync: false);
      final report = await c.sync();
      expect(report.deviceIdChanged, isTrue);
      expect(report.outcome, SyncOutcome.otherPhoneBacksUp, reason: 'the account still backs up A');
      expect(report.backedUpHereBefore, isFalse, reason: 'a new phone: asked, not told the backup moved');
      expect(c.store.state.cursors, isEmpty, reason: 'the next download is a whole one, as after a restore');
      expect(c.store.state.lastPulledHeadMicros, isNull);
    });

    test('two phones restored from one backup get different ids', () async {
      final a = await guest('A');
      await a.signIn();
      await a.logSet(await a.startSession());
      await a.sync();
      final c = Device(
        'C',
        remote: remote,
        clock: clock,
        store: a.store.cloneDatabase(clock: clock.now),
      );
      final d = Device(
        'D',
        remote: remote,
        clock: clock,
        store: a.store.cloneDatabase(clock: clock.now),
      );
      await c.engine.prepare();
      await d.engine.prepare();
      expect({a.store.state.deviceId, c.store.state.deviceId, d.store.state.deviceId}, hasLength(3));
    });

    test('a missing install id is created once and kept outside the database', () async {
      final ids = MemoryInstallIdStore();
      final d = Device('N', remote: remote, clock: clock, installIds: ids);
      await d.install();
      expect(await d.engine.prepare(), isFalse);
      final id = await ids.read();
      expect(id, isNotNull);
      expect(id, hasLength(32));
      expect(d.store.state.deviceId, id);
      await d.engine.prepare();
      expect(await ids.read(), id);
    });
  });

  group('the no-backup install id store (critic E9)', () {
    late Directory root;

    setUp(() async => root = await Directory.systemTemp.createTemp('install_id_'));
    tearDown(() async => root.delete(recursive: true));

    /// One phone's no-backup folder.
    FileInstallIdStore folder(String name) => FileInstallIdStore(() async => Directory('${root.path}/$name'));

    test('a real restore: the database and prefs come back, the install id does not', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final a = Device('A', remote: remote, clock: clock, installIds: folder('phone-a'));
      await a.install();
      await a.signIn();
      final s = await a.startSession();
      await a.logSet(s);
      await a.sync();
      final idA = a.store.state.deviceId!;
      expect(await folder('phone-a').read(), idA);
      expect(
        prefs.getKeys().where((k) => prefs.get(k) == idA),
        isEmpty,
        reason: 'nothing backed up holds the id',
      );

      // Auto Backup restores the database (and prefs) onto a new phone. Its
      // no-backup folder starts empty, exactly as Android and iOS leave it.
      final c = Device(
        'C',
        remote: remote,
        clock: clock,
        store: a.store.cloneDatabase(clock: clock.now),
        installIds: folder('phone-c'),
      );
      expect(c.store.state.deviceId, idA, reason: 'the cloned database still names the old phone');
      final report = await c.sync();
      expect(report.deviceIdChanged, isTrue);
      final idC = c.store.state.deviceId!;
      expect(idC, isNot(idA));
      expect(await folder('phone-c').read(), idC);
      expect(c.sessions[s]!.fields[SyncSchema.writerField], idA, reason: 'the old phone stays the writer');
      expect((await c.sync()).deviceIdChanged, isFalse);
      expect(a.store.state.deviceId, idA);
    });

    test('keeps the id across launches and ignores a damaged file', () async {
      final ids = folder('phone');
      expect(await ids.read(), isNull);
      await ids.write('0123456789abcdef0123456789abcdef');
      expect(
        await FileInstallIdStore(() async => Directory('${root.path}/phone')).read(),
        '0123456789abcdef0123456789abcdef',
      );
      await File('${root.path}/phone/${FileInstallIdStore.defaultFileName}').writeAsString('not an id!');
      expect(await ids.read(), isNull, reason: 'a damaged id is made again, like a missing one');
    });

    test('Android keeps it in no_backup next to files; iOS in Caches', () async {
      Future<Directory> support() async => Directory('/data/user/0/app/files');
      Future<Directory> cache() async => Directory('/var/mobile/app/Library/Caches');
      expect(
        (await noBackupDirectoryFor(TargetPlatform.android, support: support, cache: cache))
            .path
            .replaceAll(r'\', '/'),
        '/data/user/0/app/no_backup',
      );
      expect(
        (await noBackupDirectoryFor(TargetPlatform.iOS, support: support, cache: cache)).path,
        '/var/mobile/app/Library/Caches',
      );
      expect(
        (await noBackupDirectoryFor(TargetPlatform.macOS, support: support, cache: cache)).path,
        '/data/user/0/app/files',
      );
    });
  });

  group('restore and import (critic E10)', () {
    Future<(Device, Device, Map<SyncEntity, Map<String, LocalRecord>>, Map<String, String>)> setup() async {
      final a = await guest('A');
      final b = await guest('B');
      await a.signIn();
      await b.signIn();
      final s1 = await a.startSession();
      final x = await a.logSet(s1);
      final y = await a.logSet(s1, setNumber: 2);
      final s2 = await a.startSession();
      final z = await a.logSet(s2);
      await settle([a, b]);
      final backup = {
        for (final e in [SyncEntity.session, SyncEntity.set]) e: a.store.records(e),
      };
      // After the backup: A deletes s2, logs w; B edits x.
      clock.advance(const Duration(minutes: 5));
      await a.store.remove(SyncEntity.session, s2);
      final w = await a.logSet(s1, setNumber: 3);
      await b.editSet(x, reps: 9);
      await settle([a, b]);
      return (a, b, backup, {'s1': s1, 's2': s2, 'x': x, 'y': y, 'z': z, 'w': w});
    }

    Future<void> replaceRestore(Device d, Map<SyncEntity, Map<String, LocalRecord>> backup) async {
      for (final id in d.sessions.keys.toList()) {
        await d.store.remove(SyncEntity.session, id);
      }
      for (final e in [SyncEntity.session, SyncEntity.set]) {
        for (final r in backup[e]!.values) {
          await d.store.put(e, r.id, r.fields, updatedAt: r.updatedAt);
        }
      }
    }

    test('a restore with tracking off, then adopt: nothing resurrected, nothing lost', () async {
      final (a, b, backup, ids) = await setup();
      final cloudTombstones = remoteSnapshot(remote)['tombstones'];

      await a.store.untracked(() => replaceRestore(a, backup));
      expect(a.store.outbox, isEmpty, reason: 'the restore itself queued nothing');
      expect(await a.engine.adoptLocalDataset(), greaterThan(0));
      await settle([a, b]);

      expect(remoteSnapshot(remote)['tombstones'], cloudTombstones, reason: 'the restore deleted nothing');
      for (final d in [a, b]) {
        expect(d.sessions, isNot(contains(ids['s2'])), reason: 'deleted after the backup: stays deleted');
        expect(d.sets, isNot(contains(ids['z'])));
        expect(d.sets, contains(ids['w']), reason: 'newer than the backup: kept from the cloud');
        expect(d.sets[ids['x']]!.fields['reps'], 9, reason: 'the newer edit wins over the restored copy');
        expect(d.sets, contains(ids['y']));
      }
      expectConverged([a, b]);
    });

    test('the same restore with the triggers on would delete the workouts everywhere', () async {
      final (a, b, backup, ids) = await setup();
      await replaceRestore(a, backup); // tracked: every delete becomes a tombstone
      await settle([a, b]);
      expect(b.sets, isNot(contains(ids['y'])), reason: 'why restore must run with tracking off');
    });
  });

  // The same runs on the reference store and on the app's v7 SQLite store
  // (its triggers, foreign keys and SqliteSyncStore).
  for (final kind in StoreKind.values) {
    group('no set loss under interleavings (${kind.name})', () {
      // More with: flutter test --dart-define=SYNC_FUZZ_SEEDS=2000 --dart-define=SYNC_FUZZ_STEPS=300
      // (and SYNC_FUZZ_SQLITE_SEEDS for the SQLite store).
      const seeds = int.fromEnvironment('SYNC_FUZZ_SEEDS', defaultValue: 40);
      const sqliteSeeds = int.fromEnvironment('SYNC_FUZZ_SQLITE_SEEDS', defaultValue: 40);
      const steps = int.fromEnvironment('SYNC_FUZZ_STEPS', defaultValue: 120);
      for (var seed = 1; seed <= (kind == StoreKind.memory ? seeds : sqliteSeeds); seed++) {
        test('seed $seed', () => _randomRun(seed, clock: TestClock(), steps: steps, kind: kind));
      }
    });
  }
}

/// Runs one seed with [inspect] called before the checks, for a throwaway
/// test that prints what a failing seed did.
Future<void> debugRun(
  int seed,
  int steps,
  void Function(List<Device>, FakeSyncRemote) inspect, {
  StoreKind kind = StoreKind.memory,
}) => _randomRun(seed, clock: TestClock(), steps: steps, inspect: inspect, kind: kind);

/// Three devices with different clocks take random actions (log, edit,
/// delete, finish, routines, library notes, sign out and in, full, partial
/// and concurrent syncs, offline calls, lost acknowledgements, quota errors,
/// edits while an upload is in flight). Afterwards every device and the
/// cloud agree, nothing waits, every set that was logged and not deleted
/// (itself or with its session) is everywhere, and nothing deleted came back.
Future<void> _randomRun(
  int seed, {
  required TestClock clock,
  required int steps,
  required StoreKind kind,
  void Function(List<Device>, FakeSyncRemote)? inspect,
}) async {
  final rnd = Random(seed);
  final remote = fakeRemote(clock);
  final devices = <Device>[];
  // One phone a few minutes slow, one hours fast (inside the server's
  // window), one two days behind.
  const skews = {
    'A': Duration.zero,
    'B': Duration(minutes: -3),
    'C': Duration(hours: 5),
    'D': Duration(days: -2),
  };
  for (final name in skews.keys) {
    final db = await openTestDb(kind, clock: () => clock.now().add(skews[name]!));
    if (db is SqliteTestDb) addTearDown(db.close);
    final d = Device(
      name,
      remote: remote,
      clock: clock,
      skew: skews[name]!,
      limits: const SyncLimits(pushBatchSize: 7, pullPageSize: 5),
      db: db,
    );
    await d.install();
    if (name == 'A') {
      await d.db.seedLibrary({
        'fedb-Extra': {'name': 'Extra', 'muscleGroup': 'Arms', 'equipmentType': 'Cable'},
      });
    }
    await d.signIn();
    devices.add(d);
  }
  final logged = <String, String>{}; // set id → session id
  final deletedSets = <String>{};
  final deletedSessions = <String>{};
  final startedOn = <String, String>{}; // session id → the phone that started it

  /// A phone prunes only workouts it started (money.md §3.4), even right
  /// after a download that stopped between the sessions and their sets.
  Future<bool> prune(Device d) async {
    final ids = await d.pruneEmptySessions();
    for (final id in ids) {
      expect(startedOn[id], d.name, reason: 'seed $seed: ${d.name} pruned a workout started on ${startedOn[id]}');
    }
    deletedSessions.addAll(ids);
    return ids.isNotEmpty;
  }

  T pick<T>(Iterable<T> items) => items.elementAt(rnd.nextInt(items.length));

  Future<void> act(Device d, {bool localOnly = false}) async {
    final roll = rnd.nextInt(100);
    final allSessions = await d.allSessions();
    final sessions = allSessions.keys.toList();
    final sets = (await d.allSets()).keys.toList();
    Future<List<String>> routineIds() async => (await d.db.records(SyncEntity.routine)).keys.toList();
    if (roll < 8 || sessions.isEmpty) {
      final routines = await routineIds();
      final id = await d.startSession(
        routineId: routines.isNotEmpty && rnd.nextBool() ? pick(routines) : null,
        legacy: rnd.nextInt(6) == 0, // no writer, like a session from before v7
      );
      startedOn[id] = d.name;
    } else if (roll < 40) {
      final s = pick(sessions);
      final ex = d.name == 'A' && rnd.nextInt(5) == 0 ? 'fedb-Extra' : pick(library.keys);
      final id = await d.logSet(s, exerciseId: ex, reps: 1 + rnd.nextInt(12), setNumber: 1 + rnd.nextInt(5));
      logged[id] = s;
    } else if (roll < 52 && sets.isNotEmpty) {
      await d.editSet(pick(sets), reps: 1 + rnd.nextInt(12), weightKg: 20.0 + rnd.nextInt(100));
    } else if (roll < 58 && sets.isNotEmpty) {
      final id = pick(sets);
      deletedSets.add(id);
      await d.db.remove(SyncEntity.set, id);
    } else if (roll < 61) {
      final id = pick(sessions);
      deletedSessions.add(id);
      await d.db.remove(SyncEntity.session, id);
    } else if (roll < 66) {
      final open = sessions.where((s) => allSessions[s]!.fields['finishedAt'] == null);
      if (open.isNotEmpty) await d.finishSession(pick(open));
    } else if (roll < 72) {
      final routines = await routineIds();
      final id = routines.isNotEmpty && rnd.nextBool() ? pick(routines) : null;
      await d.saveRoutine('R${rnd.nextInt(9)}', [
        for (var i = 0; i <= rnd.nextInt(3); i++) pick(library.keys),
      ], id: id);
    } else if (roll < 74) {
      final routines = await routineIds();
      if (routines.isNotEmpty) await d.db.remove(SyncEntity.routine, pick(routines));
    } else if (roll < 76) {
      await d.db.put(SyncEntity.exercise, 'seed-row', {'notes': 'note ${rnd.nextInt(99)} by ${d.name}'});
    } else if (roll < 78 && !localOnly) {
      // Sign out keeping the data, or back in (everything is queued again).
      if ((await d.db.state()).ownerUid == null) {
        await d.signIn();
      } else {
        await d.engine.detach();
      }
    } else if (roll < 80 && !localOnly) {
      // The app starts again and prunes its own empty workouts, maybe right
      // after a download that stopped half-way.
      await prune(d);
    } else if (localOnly) {
      if (sessions.isNotEmpty) {
        final s = pick(sessions);
        logged[await d.logSet(s, reps: 1 + rnd.nextInt(12))] = s;
      }
    } else {
      await syncSomehow(d, devices, rnd, remote, (d) => act(d, localOnly: true));
    }
  }

  for (var i = 0; i < steps; i++) {
    clock.advance(Duration(milliseconds: rnd.nextInt(4) == 0 ? 0 : rnd.nextInt(3000)));
    await act(pick(devices));
  }

  remote.offline = false;
  remote.beforeCommit = null;
  for (final d in devices) {
    if ((await d.db.state()).ownerUid == null) await d.signIn();
  }
  // Everyone syncs until quiet. Between rounds the app prunes its own empty
  // sessions, as on its next launch (money.md §3.4: only this device's);
  // a remote delete can empty a session during the settle.
  var pruned = true;
  while (pruned) {
    await settle(devices);
    pruned = false;
    for (final d in devices) {
      if (await prune(d)) pruned = true;
    }
  }
  inspect?.call(devices, remote);

  final cloud = remoteSnapshot(remote);
  final alive = {
    for (final MapEntry(key: id, value: s) in logged.entries)
      if (!deletedSets.contains(id) && !deletedSessions.contains(s)) id,
  };
  for (final d in devices) {
    final outbox = await d.db.outbox();
    expect(outbox, isEmpty, reason: 'seed $seed: ${d.name} has unsent changes $outbox');
    expect(await d.db.parked(), isEmpty, reason: 'seed $seed: ${d.name} has parked documents');
    final snapshot = await d.db.snapshot();
    expect(snapshot, cloud, reason: 'seed $seed: ${d.name} differs from the cloud:\n${_diff(snapshot, cloud)}');
    expect((await d.allSets()).keys.toSet(), alive, reason: 'seed $seed: ${d.name} lost or resurrected a set');
  }
}

/// One of the ways a device talks to the cloud, some of them failing.
Future<void> syncSomehow(
  Device d,
  List<Device> devices,
  Random rnd,
  FakeSyncRemote remote,
  Future<void> Function(Device d) act,
) async {
  switch (rnd.nextInt(8)) {
    case 0:
      await d.push();
    case 1:
      await d.pull();
    case 2:
      remote.offline = true; // this device has no signal
      await d.sync();
      remote.offline = false;
    case 3:
      final kind = rnd.nextInt(4) == 0 ? SyncErrorKind.quota : SyncErrorKind.network;
      remote.failNextCommit(kind, afterApplying: rnd.nextBool());
      await d.sync();
    case 4:
      var once = true;
      remote.beforeCommit = (_) async {
        if (!once) return;
        once = false;
        await act(d); // the user keeps logging while the upload is in flight
      };
      await d.sync();
      remote.beforeCommit = null;
    case 5:
      final other = devices[rnd.nextInt(devices.length)];
      await Future.wait([d.sync(), if (other != d) other.sync()]);
    case 6 when rnd.nextBool():
      // The signal drops in the middle of a download.
      final lostAt = SyncSchema.collections[rnd.nextInt(SyncSchema.collections.length)];
      remote.beforeQuery = (collection) async {
        if (collection == lostAt) throw const SyncRemoteException(SyncErrorKind.network, 'signal lost');
      };
      await d.sync();
      remote.beforeQuery = null;
    default:
      await d.sync();
  }
}

/// What differs between two snapshots, for failure messages.
String _diff(Map<String, Object?> local, Map<String, Object?> cloud) {
  final out = StringBuffer();
  for (final key in {...local.keys, ...cloud.keys}) {
    final l = local[key];
    final c = cloud[key];
    if (l is Map && c is Map) {
      for (final id in {...l.keys, ...c.keys}) {
        if (!syncValueEquals(l[id], c[id])) {
          out.writeln('  $key/$id\n    here:  ${l[id]}\n    cloud: ${c[id]}');
        }
      }
    } else if (l is Set && c is Set) {
      final onlyHere = l.difference(c);
      final onlyCloud = c.difference(l);
      if (onlyHere.isNotEmpty) out.writeln('  $key only here: $onlyHere');
      if (onlyCloud.isNotEmpty) out.writeln('  $key only in the cloud: $onlyCloud');
    }
  }
  return out.toString();
}
