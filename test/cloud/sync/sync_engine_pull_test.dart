import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/services/cloud/fake_sync_remote.dart';
import 'package:workout_tracker/services/cloud/sync_models.dart';
import 'package:workout_tracker/services/cloud/sync_schema.dart';

import 'sync_harness.dart';

void main() {
  late TestClock clock;
  late FakeSyncRemote remote;
  late Device a;
  late Device b;

  Future<Device> device(String name) async {
    final d = Device(name, remote: remote, clock: clock);
    await d.install();
    await d.signIn();
    return d;
  }

  /// Another device's write, straight onto the server.
  void serverWrite(
    String collection,
    String id,
    Map<String, Object?> fields, {
    required int updatedAt,
    bool deleted = false,
    String device = 'install-X',
  }) {
    remote.seed(uid, collection, id, {
      if (!deleted) ...fields,
      'updatedAt': updatedAt,
      'deviceId': device,
      'deleted': deleted,
    });
    remote.seedHead(uid, {...?remote.headData(uid), 'lastWriteAt': remote.nowMicros, 'lastWriteDevice': device});
  }

  Map<String, Object?> setDoc(String sessionId, {int reps = 5, String exerciseId = 'seed-bench'}) => {
    'sessionId': sessionId,
    'exerciseId': exerciseId,
    'exerciseName': 'Bench Press',
    'muscleGroup': 'Chest',
    'reps': reps,
    'weightKg': 100.0,
    'setNumber': 1,
  };

  setUp(() async {
    clock = TestClock();
    remote = fakeRemote(clock);
    a = await device('A');
    b = await device('B');
  });

  group('when to pull (critic E7)', () {
    test("a push-only run never hides another device's earlier write", () async {
      final sa = await a.startSession();
      await a.logSet(sa);
      await a.sync();
      await b.sync(); // both up to date

      // 1. B writes at T1.
      final sb = await b.startSession();
      final fromB = await b.logSet(sb);
      await b.sync();
      // 2. A runs a push-only at T2, so the head's last writer is A.
      clock.advance(const Duration(seconds: 2));
      await a.logSet(sa, setNumber: 2);
      await a.push();
      expect(remote.headData(uid)!['lastWriteDevice'], 'install-A');
      // 3. A's next sync must still pull B's T1 change.
      final report = await a.sync();
      expect(report.pullSkipped, isFalse);
      expect(a.sets, contains(fromB));
    });

    test('an unchanged head skips the pull: one read, no queries', () async {
      await a.logSet(await a.startSession());
      await a.sync();
      await a.sync(); // reads its own echo once
      final reads = remote.reads;
      final queries = remote.queries;
      final report = await a.sync();
      expect(report.pullSkipped, isTrue);
      expect(remote.reads - reads, 1);
      expect(remote.queries, queries);
    });

    test('a pull stopped by a broken database is done again, from where it stopped', () async {
      for (var i = 0; i < 3; i++) {
        serverWrite('sessions', 's$i', {'date': i, 'durationSeconds': 0}, updatedAt: clock.ms);
      }
      remote.beforeQuery = (collection) async {
        if (collection == 'sessions') a.store.failAllTransactions = StateError('disk I/O error');
      };
      final failed = await a.pull();
      expect(failed.outcome, SyncOutcome.failed);
      expect(failed.malformed, 0, reason: 'nothing is skipped when the database itself fails');
      expect(a.store.state.cursors['sessions'], isNull, reason: 'the cursor did not move');
      expect(a.store.state.lastPulledHeadMicros, isNull, reason: 'the head is recorded only after a complete pull');

      remote.beforeQuery = null;
      a.store.failAllTransactions = null;
      final ok = await a.pull();
      expect(ok.outcome, SyncOutcome.synced);
      expect(a.sessions.keys, containsAll(['s0', 's1', 's2']));
    });
  });

  group('documents the database refuses', () {
    test('only the refused document is skipped; the rest of its page lands', () async {
      a.store.check = (entity, fields) => entity != SyncEntity.set || (fields['reps'] as int) > 0;
      serverWrite('sessions', 's1', {'date': 1, 'durationSeconds': 0}, updatedAt: clock.ms);
      serverWrite('sets', 'good-1', setDoc('s1'), updatedAt: clock.ms);
      serverWrite('sets', 'bad', setDoc('s1', reps: 0), updatedAt: clock.ms); // a CHECK violation
      serverWrite('sets', 'good-2', setDoc('s1'), updatedAt: clock.ms);
      final report = await a.sync();
      expect(report.outcome, SyncOutcome.synced);
      expect(report.malformed, 1);
      expect(a.sets.keys, unorderedEquals(['good-1', 'good-2']));
      final again = await a.sync();
      expect(again.malformed, 0, reason: 'the cursor moved past it, so it is not retried forever');
    });
  });

  group('last writer wins', () {
    test('a newer remote edit replaces the local copy; an older one never does', () async {
      final s = await a.startSession();
      final e = await a.logSet(s, reps: 5);
      await a.sync();
      await b.sync();
      clock.advance(const Duration(seconds: 1));
      await b.editSet(e, reps: 7);
      await b.sync();
      await a.sync();
      expect(a.sets[e]!.fields['reps'], 7);

      // Now A edits later than B's next edit is stamped, but B pushes first.
      final bStamp = clock.ms;
      clock.advance(const Duration(seconds: 5));
      await a.editSet(e, reps: 9); // newer
      serverWrite('sets', e, setDoc(s, reps: 3), updatedAt: bStamp); // older, arrives first
      final report = await a.sync();
      expect(a.sets[e]!.fields['reps'], 9, reason: 'the older remote edit lost');
      expect(report.pending, 0);
      expect(remote.doc(uid, 'sets', e)!['reps'], 9, reason: 'and the newer local one went up');
    });

    test('a tie goes to the copy the server kept, on every device', () async {
      final s = await a.startSession();
      final e = await a.logSet(s, reps: 5);
      await a.sync();
      await b.sync();
      // Both edit and stamp the same clock value.
      await a.store.untracked(() => a.store.put(SyncEntity.set, e, {'reps': 6}, updatedAt: clock.ms + 50));
      await b.store.untracked(() => b.store.put(SyncEntity.set, e, {'reps': 8}, updatedAt: clock.ms + 50));
      await a.engine.enqueue([SyncKey(SyncEntity.set, e)]);
      await b.engine.enqueue([SyncKey(SyncEntity.set, e)]);
      await a.push();
      await b.push(); // equal is allowed: the server keeps B's
      await settle([a, b]);
      expect(remote.doc(uid, 'sets', e)!['reps'], 8);
      expect(a.sets[e]!.fields['reps'], 8);
      expect(b.sets[e]!.fields['reps'], 8);
    });

    test('pulling a session update keeps its sets (no REPLACE cascade)', () async {
      final s = await a.startSession();
      await a.logSet(s);
      await a.logSet(s, setNumber: 2);
      await a.sync();
      await b.sync();
      await b.finishSession(s);
      await b.sync();
      await a.sync();
      expect(a.sessions[s]!.fields['finishedAt'], isNotNull);
      expect(a.sets.values.where((r) => r.fields['sessionId'] == s), hasLength(2));
    });

    test('a library exercise keeps its bundled name; only what the user changed syncs', () async {
      await a.store.put(SyncEntity.exercise, 'seed-bench', {'notes': 'elbows in'});
      await a.sync();
      serverWrite('exercises', 'seed-row', {
        'name': 'Old Row Name',
        'muscleGroup': 'Back',
        'equipmentType': 'Barbell',
        'isCustom': false,
        'notes': 'pull to hip',
      }, updatedAt: clock.ms);
      await b.sync();
      expect(b.store.record(SyncEntity.exercise, 'seed-bench')!.fields['notes'], 'elbows in');
      final row = b.store.record(SyncEntity.exercise, 'seed-row')!;
      expect(row.fields['name'], 'Barbell Row');
      expect(row.fields['notes'], 'pull to hip');
    });

    test('a document from an older app version leaves fields it lacks alone', () async {
      final s = await a.startSession();
      final e = await a.logSet(s);
      await a.store.put(SyncEntity.set, e, {'rpe': 8.0});
      await a.sync();
      final doc = setDoc(s, reps: 6)..remove('rpe');
      serverWrite('sets', e, doc, updatedAt: clock.ms + 100);
      await a.sync();
      expect(a.sets[e]!.fields['reps'], 6);
      expect(a.sets[e]!.fields['rpe'], 8.0);
    });
  });

  group('replays are harmless', () {
    test('applying everything twice changes nothing and queues nothing', () async {
      final s = await b.startSession();
      for (var i = 0; i < 5; i++) {
        await b.logSet(s, setNumber: i + 1);
      }
      await b.saveRoutine('Legs', ['seed-squat']);
      await b.sync();
      await a.sync();
      final before = a.store.snapshot();
      await a.store.transaction((t) => t.resetPullState());
      final again = await a.sync();
      expect(again.pulled, 0);
      expect(again.pushed, 0);
      expect(a.store.snapshot(), before);
      expect(a.store.outbox, isEmpty);
    });

    test("our own documents coming back don't count as changes", () async {
      await a.logSet(await a.startSession());
      await a.sync();
      final echo = await a.sync();
      expect(echo.pullSkipped, isFalse);
      expect(echo.pulled, 0);
      expect(echo.changed, isEmpty);
    });
  });

  group('missing and deleted parents', () {
    test("a set that arrives before its session waits, then lands (the cursor isn't held)", () async {
      serverWrite('sets', 'early', setDoc('late-session'), updatedAt: clock.ms);
      final first = await a.sync();
      expect(first.parked, 1);
      expect(a.sets, isEmpty);
      expect(a.store.state.cursors['sets'], isNotNull, reason: 'the cursor moved on');

      serverWrite('sessions', 'late-session', {'date': clock.ms, 'durationSeconds': 0}, updatedAt: clock.ms);
      final second = await a.sync();
      expect(second.parked, 0);
      expect(a.sets, contains('early'));
    });

    test('a parked record that gets deleted is dropped', () async {
      serverWrite('sets', 'early', setDoc('never'), updatedAt: clock.ms);
      await a.sync();
      serverWrite('sets', 'early', const {}, updatedAt: clock.ms + 1, deleted: true);
      final report = await a.sync();
      expect(report.parked, 0);
      expect(a.store.tombstones, contains(const SyncKey(SyncEntity.set, 'early')));
    });

    test("a set for a session deleted here goes too, and its tombstone goes up", () async {
      final s = await a.startSession();
      await a.logSet(s);
      await a.sync();
      await a.store.remove(SyncEntity.session, s);
      serverWrite('sets', 'late-set', setDoc(s), updatedAt: clock.ms); // logged elsewhere, offline
      await a.sync();
      expect(a.sets, isEmpty);
      expect(remote.doc(uid, 'sets', 'late-set')!['deleted'], isTrue);
      expect(remote.doc(uid, 'sessions', s)!['deleted'], isTrue);
    });

    test('an exercise from a newer library gets a placeholder that is never uploaded', () async {
      serverWrite('sessions', 's1', {'date': 1, 'durationSeconds': 0}, updatedAt: clock.ms);
      serverWrite('sets', 'e1', {
        ...setDoc('s1', exerciseId: 'fedb-Zercher_Squat'),
        'exerciseName': 'Zercher Squat',
        'muscleGroup': 'Legs',
      }, updatedAt: clock.ms);
      await a.sync();
      final ph = a.store.record(SyncEntity.exercise, 'fedb-Zercher_Squat')!;
      expect(ph.fields['name'], 'Zercher Squat');
      expect(ph.fields['muscleGroup'], 'Legs');
      expect(ph.fields['isCustom'], isFalse);
      expect(ph.updatedAt, 0);
      expect(a.sets, contains('e1'));
      await a.sync();
      expect(remote.doc(uid, 'exercises', 'fedb-Zercher_Squat'), isNull);
    });

    test("a routine's items keep their ids and get placeholders too", () async {
      serverWrite('routines', 'r1', {
        'name': 'New',
        'createdAt': 1,
        'items': [
          {'id': 'i1', 'exerciseId': 'fedb-Jefferson_Curl', 'exerciseName': 'Jefferson Curl', 'targetSets': 3,
            'targetReps': 8, 'targetWeightKg': 20.0, 'order': 0},
        ],
      }, updatedAt: clock.ms);
      await a.sync();
      final items = a.store.record(SyncEntity.routine, 'r1')!.fields['items'] as List;
      expect((items.single as Map)['id'], 'i1');
      expect(a.store.record(SyncEntity.exercise, 'fedb-Jefferson_Curl')!.fields['name'], 'Jefferson Curl');
    });

    test('a routine deleted elsewhere is cleared from sessions here, and the cleared copy goes up', () async {
      final r = await b.saveRoutine('Push', ['seed-bench']);
      await b.sync();
      await a.sync();
      final s = await a.startSession(routineId: r);
      await a.logSet(s);
      await a.push(); // B never pulls this session before deleting the routine
      await b.store.remove(SyncEntity.routine, r);
      await b.push();
      await a.sync();
      expect(a.sessions[s]!.fields['routineId'], isNull);
      expect(remote.doc(uid, 'sessions', s)!['routineId'], isNull);
      await b.sync();
      expect(b.sessions[s]!.fields['routineId'], isNull);
    });

    test("a document missing required fields is skipped and counted", () async {
      serverWrite('sessions', 's1', {'date': 1}, updatedAt: clock.ms);
      serverWrite('sets', 'bad', {'sessionId': 's1', 'exerciseId': 'seed-bench'}, updatedAt: clock.ms);
      final report = await a.sync();
      expect(report.outcome, SyncOutcome.synced);
      expect(report.malformed, 1);
      expect(a.sessions, contains('s1'));
    });
  });

  group('sessions', () {
    test('finishedAt, once set, is never cleared, and the cloud gets it back', () async {
      final s = await a.startSession();
      await a.logSet(s);
      await a.finishSession(s);
      await a.sync();
      final finishedAt = a.sessions[s]!.fields['finishedAt'];
      // Another device that missed the finish writes the session later.
      serverWrite('sessions', s, {'date': 1, 'durationSeconds': 900, 'finishedAt': null}, updatedAt: clock.ms + 10);
      await a.sync();
      expect(a.sessions[s]!.fields['finishedAt'], finishedAt);
      expect(a.sessions[s]!.fields['durationSeconds'], 900, reason: 'the rest of the newer copy applies');
      expect(remote.doc(uid, 'sessions', s)!['finishedAt'], finishedAt);
    });

    test('a workout in progress here, continued on another device, is reported', () async {
      final s = await a.startSession();
      await a.logSet(s);
      await a.sync();
      await b.sync();
      clock.advance(const Duration(seconds: 1));
      await b.store.put(SyncEntity.session, s, {'writerDeviceId': 'install-B'}); // "Continue here"
      await b.logSet(s, setNumber: 2);
      await b.sync();
      final report = await a.sync();
      expect(report.sessionsTakenOver, {s});
      expect(report.changed, containsAll([SyncEntity.session, SyncEntity.set]));
    });

    test('a workout in progress here, deleted on another device, is reported and its sets go', () async {
      final s = await a.startSession();
      await a.logSet(s);
      await a.sync();
      await b.sync();
      await b.store.remove(SyncEntity.session, s);
      await b.sync();
      await a.logSet(s, setNumber: 2); // logged before A hears about it
      final report = await a.sync();
      expect(report.openSessionsDeleted, {s});
      expect(a.sets, isEmpty);
      final tombs = remote.docs(uid, 'sets').values.where((d) => d['deleted'] == true);
      expect(tombs, hasLength(2), reason: "A's unseen set is deleted in the cloud as well");
    });
  });

  test('downloads report progress and ignore documents sync does not apply', () async {
    serverWrite('meta', 'device_install-X', {'lastSyncAt': 1, 'pendingCount': 0}, updatedAt: clock.ms);
    for (var i = 0; i < 3; i++) {
      serverWrite('sessions', 's$i', {'date': i, 'durationSeconds': 0}, updatedAt: clock.ms);
    }
    final progress = <SyncProgress>[];
    final report = await a.sync(onProgress: progress.add);
    expect(report.outcome, SyncOutcome.synced);
    expect(progress.where((p) => p.phase == SyncPhase.downloading).map((p) => p.collection), contains('sessions'));
    expect(a.sessions, hasLength(3));
    expect(report.changed, {SyncEntity.session});
  });

  test('a pulled clock value far in the future is capped, and a local edit still beats it', () async {
    final s = await a.startSession();
    final e = await a.logSet(s);
    await a.sync();
    final future = clock.ms + const Duration(hours: 20).inMilliseconds; // a device 20 h ahead
    serverWrite('sets', e, setDoc(s, reps: 4), updatedAt: future);
    await a.sync();
    expect(a.store.state.hlc, lessThanOrEqualTo(clock.ms + HybridClock.ceiling.inMilliseconds));
    await a.editSet(e, reps: 11);
    expect(a.sets[e]!.updatedAt, greaterThan(future));
    await a.sync();
    expect(remote.doc(uid, 'sets', e)!['reps'], 11);
  });
}
