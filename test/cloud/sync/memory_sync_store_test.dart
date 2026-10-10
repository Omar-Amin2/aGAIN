import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/services/cloud/sync_models.dart';
import 'package:workout_tracker/services/cloud/sync_schema.dart';

import 'sync_harness.dart';

/// The store contract (sync_store.dart), run on both stores: the reference
/// one in memory and the app's v7 SQLite store with its triggers. The app
/// writes (`put`, `remove`) are what the repositories do; on SQLite the
/// triggers do the tracking, in memory `MemorySyncStore` does what they do.
void main() {
  for (final kind in StoreKind.values) {
    group(kind.name, () => _contract(kind));
  }
}

void _contract(StoreKind kind) {
  late TestClock clock;
  late TestDb db;

  setUp(() async {
    clock = TestClock();
    db = await openTestDb(kind, clock: clock.now);
    if (db is SqliteTestDb) addTearDown((db as SqliteTestDb).close);
    await db.seedLibrary(library);
  });

  Future<void> attach() => db.store.transaction((t) => t.setOwner(uid));

  Future<void> session(String id) => db.put(SyncEntity.session, id, {'date': clock.ms, 'durationSeconds': 0});
  Future<void> set(String id, String sessionId) => db.put(SyncEntity.set, id, {
    'sessionId': sessionId,
    'exerciseId': 'seed-bench',
    'reps': 5,
    'weightKg': 100.0,
    'setNumber': 1,
  });
  Map<String, Object?> setFields(String sessionId) => {
    'sessionId': sessionId,
    'exerciseId': 'seed-bench',
    'reps': 1,
    'weightKg': 1.0,
    'setNumber': 1,
  };
  Future<List<String>> outboxKeys() async => [for (final e in await db.outbox()) e.key.toString()];

  group('app writes (what the v7 triggers do)', () {
    test('a guest gets stamps and tombstones, but no outbox', () async {
      await session('s1');
      await set('e1', 's1');
      expect((await db.record(SyncEntity.set, 'e1'))!.updatedAt, greaterThan(0));
      await db.remove(SyncEntity.set, 'e1');
      expect((await db.tombstones()).keys, [const SyncKey(SyncEntity.set, 'e1')]);
      expect(await db.outbox(), isEmpty);
    });

    test('signed in, inserts, updates and deletes are queued', () async {
      await attach();
      await session('s1');
      await set('e1', 's1');
      expect(await outboxKeys(), ['session/s1', 'set/e1']);
      final first = (await db.outbox()).last.seq;
      await db.put(SyncEntity.set, 'e1', {'reps': 6});
      expect((await db.outbox()).last.seq, greaterThan(first), reason: 'a new change gets a new seq');
      await db.remove(SyncEntity.set, 'e1');
      expect((await db.outbox()).where((e) => e.id == 'e1'), hasLength(1));
      expect(await db.tombstones(), contains(const SyncKey(SyncEntity.set, 'e1')));
    });

    test('every stamp beats the one before, even with the device clock going back', () async {
      await session('s1');
      final a = (await db.record(SyncEntity.session, 's1'))!.updatedAt;
      clock.advance(const Duration(minutes: -10));
      await db.put(SyncEntity.session, 's1', {'durationSeconds': 60});
      expect((await db.record(SyncEntity.session, 's1'))!.updatedAt, greaterThan(a));
    });

    test("deleting a session gives each of its sets a tombstone (cascades fire the sets' triggers)", () async {
      await attach();
      await session('s1');
      await set('e1', 's1');
      await set('e2', 's1');
      await db.remove(SyncEntity.session, 's1');
      expect(await db.records(SyncEntity.set), isEmpty);
      expect(
        (await db.tombstones()).keys.map((k) => k.toString()),
        unorderedEquals(['session/s1', 'set/e1', 'set/e2']),
      );
      expect(await outboxKeys(), unorderedEquals(['session/s1', 'set/e1', 'set/e2']));
    });

    test('deleting a routine clears it from past sessions, which are stamped and queued', () async {
      await attach();
      await db.put(SyncEntity.routine, 'r1', {'name': 'Push', 'createdAt': 1, 'items': const []});
      await db.put(SyncEntity.session, 's1', {'date': 1, 'routineId': 'r1'});
      final before = (await db.record(SyncEntity.session, 's1'))!.updatedAt;
      await db.remove(SyncEntity.routine, 'r1');
      final s = (await db.record(SyncEntity.session, 's1'))!;
      expect(s.fields['routineId'], isNull);
      expect(s.updatedAt, greaterThan(before));
      expect(await outboxKeys(), containsAll(['routine/r1', 'session/s1']));
    });

    test('an exercise that sets still use cannot be deleted (RESTRICT)', () async {
      await session('s1');
      await set('e1', 's1');
      await expectLater(db.remove(SyncEntity.exercise, 'seed-bench'), throwsStateError);
      expect(await db.record(SyncEntity.exercise, 'seed-bench'), isNotNull);
    });

    test('foreign keys and required fields are enforced like SQLite', () async {
      await expectLater(set('e1', 'missing-session'), throwsStateError);
      await expectLater(db.put(SyncEntity.set, 'e2', {'sessionId': 'x'}), throwsStateError);
      expect(await db.records(SyncEntity.set), isEmpty);
    });

    test('untracked writes (restore, import) stamp, queue and tombstone nothing (critic E10)', () async {
      await attach();
      await session('s1');
      await set('e1', 's1');
      final outboxBefore = (await db.outbox()).length;
      await db.untracked(() async {
        await db.remove(SyncEntity.session, 's1');
        await db.put(SyncEntity.session, 's1', {'date': 1, 'durationSeconds': 0}, updatedAt: 777);
      });
      expect(await db.tombstones(), isEmpty);
      expect(await db.outbox(), hasLength(outboxBefore));
      expect((await db.record(SyncEntity.session, 's1'))!.updatedAt, 777);
    });

    test('an update that changes nothing records nothing (no version to beat a real edit)', () async {
      await attach();
      await session('s1');
      await set('e1', 's1');
      await db.store.transaction((t) => t.clearOutbox());
      final before = (await db.record(SyncEntity.set, 'e1'))!.updatedAt;
      clock.advance(const Duration(minutes: 1));
      await db.put(SyncEntity.set, 'e1', {'reps': 5, 'weightKg': 100.0, 'rpe': null});
      expect((await db.record(SyncEntity.set, 'e1'))!.updatedAt, before);
      expect(await db.outbox(), isEmpty);
      await db.put(SyncEntity.set, 'e1', {'reps': 6});
      expect((await db.record(SyncEntity.set, 'e1'))!.updatedAt, greaterThan(before));
      expect(await outboxKeys(), ['set/e1']);
    });

    test("a routine's items are part of it: one queued routine, stamped by each item", () async {
      await attach();
      await db.put(SyncEntity.routine, 'r1', {
        'name': 'Push',
        'createdAt': 1,
        'items': [
          {'id': 'i1', 'exerciseId': 'seed-bench', 'targetSets': 3, 'targetReps': 8, 'targetWeightKg': 60.0, 'order': 0},
          {'id': 'i2', 'exerciseId': 'seed-row', 'targetSets': 3, 'targetReps': 8, 'targetWeightKg': 50.0, 'order': 1},
        ],
      });
      expect(await outboxKeys(), ['routine/r1']);
      final before = (await db.record(SyncEntity.routine, 'r1'))!.updatedAt;
      await db.put(SyncEntity.routine, 'r1', {
        'items': [
          {'id': 'i2', 'exerciseId': 'seed-row', 'targetSets': 4, 'targetReps': 8, 'targetWeightKg': 50.0, 'order': 0},
        ],
      });
      final r = (await db.record(SyncEntity.routine, 'r1'))!;
      expect(r.updatedAt, greaterThan(before), reason: "an item's edit is the routine's");
      expect([for (final i in r.fields['items']! as List) (i as Map)['id']], ['i2']);
      expect(await outboxKeys(), ['routine/r1']);
      expect(await db.tombstones(), isEmpty, reason: 'items are not records of their own');
    });
  });

  group('engine transactions', () {
    test("the engine's own writes record nothing", () async {
      await attach();
      await db.store.transaction((t) async {
        await t.write(SyncEntity.session, 's1', {'date': 1}, updatedAt: 50);
        await t.write(SyncEntity.set, 'e1', setFields('s1'), updatedAt: 51);
      });
      expect(await db.outbox(), isEmpty);
      expect(await db.tombstones(), isEmpty);
      expect((await db.record(SyncEntity.set, 'e1'))!.updatedAt, 51);
    });

    test('foreign keys are checked at commit, so a set may arrive before its session', () async {
      await db.store.transaction((t) async {
        await t.write(SyncEntity.set, 'e1', setFields('s1'), updatedAt: 2);
        await t.write(SyncEntity.session, 's1', {'date': 1}, updatedAt: 1);
      });
      expect(await db.record(SyncEntity.set, 'e1'), isNotNull);
    });

    test('a failed transaction leaves nothing behind', () async {
      await expectLater(
        db.store.transaction((t) async {
          await t.write(SyncEntity.session, 's1', {'date': 1}, updatedAt: 1);
          await t.write(SyncEntity.set, 'e1', setFields('nowhere'), updatedAt: 2);
        }),
        throwsStateError,
      );
      expect(await db.record(SyncEntity.session, 's1'), isNull);
      // Tracking is back on for the app's next write.
      await session('s2');
      expect((await db.record(SyncEntity.session, 's2'))!.updatedAt, greaterThan(0));
    });

    test('a transaction object is dead once its transaction ends', () async {
      late Object leaked;
      await db.store.transaction((t) async => leaked = t);
      expect(() => (leaked as dynamic).state(), throwsStateError);
    });

    test('ack removes an entry only if no newer change replaced it', () async {
      await attach();
      await session('s1');
      final snapshot = await db.store.transaction((t) => t.outbox(limit: 10));
      await db.put(SyncEntity.session, 's1', {'durationSeconds': 5}); // while "uploading"
      await db.store.transaction((t) => t.ack(snapshot));
      final outbox = await db.outbox();
      expect(outbox.single.id, 's1');
      expect(outbox.single.seq, greaterThan(snapshot.single.seq));
    });

    test('a delete under a rule that blocks it keeps the row and records the tombstone', () async {
      await session('s1');
      await set('e1', 's1');
      final result = await db.store.transaction((t) => t.delete(SyncEntity.exercise, 'seed-bench', deletedAt: 9));
      expect(result.removed, isEmpty);
      expect(await db.record(SyncEntity.exercise, 'seed-bench'), isNotNull);
      expect((await db.tombstones())[const SyncKey(SyncEntity.exercise, 'seed-bench')], 9);
    });

    test('a delete reports what cascaded and what it detached', () async {
      await db.put(SyncEntity.routine, 'r1', {'name': 'Push', 'createdAt': 1, 'items': const []});
      await db.put(SyncEntity.session, 's1', {'date': 1, 'routineId': 'r1'});
      await set('e1', 's1');
      final routine = await db.store.transaction((t) => t.delete(SyncEntity.routine, 'r1', deletedAt: 10));
      expect(routine.detached, [const SyncKey(SyncEntity.session, 's1')]);
      expect((await db.record(SyncEntity.session, 's1'))!.fields['routineId'], isNull);
      final s = await db.store.transaction((t) => t.delete(SyncEntity.session, 's1', deletedAt: 11));
      expect(s.removed, [const SyncKey(SyncEntity.set, 'e1')]);
      expect(await db.tombstones(), {
        const SyncKey(SyncEntity.routine, 'r1'): 10,
        const SyncKey(SyncEntity.session, 's1'): 11,
        const SyncKey(SyncEntity.set, 'e1'): 11,
      });
      expect(await db.outbox(), isEmpty, reason: 'the engine queues what it pushes');
    });

    test('enqueueAll covers changed rows and tombstones, never untouched library rows', () async {
      await session('s1');
      await set('e1', 's1');
      await set('e2', 's1');
      await db.remove(SyncEntity.set, 'e2');
      await db.store.transaction(
        (t) => t.insertPlaceholder(SyncEntity.exercise, 'fedb-new', {
          'name': 'New',
          'muscleGroup': 'Back',
          'equipmentType': 'Cable',
        }),
      );
      final n = await db.store.transaction((t) => t.enqueueAll(nowMs: clock.ms));
      expect(n, 3);
      expect(await outboxKeys(), unorderedEquals(['session/s1', 'set/e1', 'set/e2']));
    });

    test('enqueueAll can be limited to the body data', () async {
      await session('s1');
      await db.put(SyncEntity.profile, 'profile', {'heightCm': 180.0, 'weightKg': 80.0});
      final n = await db.store.transaction((t) => t.enqueueAll(nowMs: clock.ms, only: {SyncEntity.profile}));
      expect(n, 1);
      expect(await outboxKeys(), ['profile/profile']);
    });

    test('erasing keeps the bundled library and clears everything synced', () async {
      await attach();
      await db.put(SyncEntity.exercise, 'seed-bench', {'notes': 'elbows in'});
      await session('s1');
      await set('e1', 's1');
      await db.store.transaction((t) => t.eraseSyncedData());
      expect(await db.records(SyncEntity.set), isEmpty);
      expect(await db.records(SyncEntity.session), isEmpty);
      final bench = (await db.record(SyncEntity.exercise, 'seed-bench'))!;
      expect(bench.fields['notes'], isNull);
      expect(bench.updatedAt, 0);
      expect(await db.outbox(), isEmpty);
      expect(await db.tombstones(), isEmpty);
      expect((await db.state()).ownerUid, uid, reason: 'the engine decides the account');
    });

    test('reads join the exercise names that documents carry', () async {
      await session('s1');
      await set('e1', 's1');
      final r = await db.store.transaction((t) => t.read(SyncEntity.set, 'e1'));
      expect(r!.fields['exerciseName'], 'Bench Press');
      expect(r.fields['muscleGroup'], 'Chest');
    });

    test('parked documents keep their newest version and first time', () async {
      ParkedDoc parkedSet(int updatedAt, {required int parkedAt}) => ParkedDoc(
        doc: RemoteDoc(
          collection: 'sets',
          id: 'e9',
          data: {'sessionId': 's9', 'reps': 5, 'weightKg': 100.5, 'side': null},
          updatedAt: updatedAt,
          deviceId: 'install-x',
          deleted: false,
          serverMicros: updatedAt * 1000,
        ),
        waitingFor: const SyncKey(SyncEntity.session, 's9'),
        parkedAt: parkedAt,
      );
      await db.store.transaction((t) async {
        await t.park(parkedSet(5, parkedAt: 100));
        await t.park(parkedSet(3, parkedAt: 50)); // an older copy: ignored
        await t.park(parkedSet(7, parkedAt: 200));
      });
      final parked = await db.parked();
      expect(parked.single.doc.updatedAt, 7);
      expect(parked.single.parkedAt, 100);
      expect(parked.single.doc.data['reps'], 5);
      expect(parked.single.doc.data['weightKg'], 100.5);
      expect(parked.single.waitingFor, const SyncKey(SyncEntity.session, 's9'));
      await db.store.transaction((t) => t.unpark(SyncEntity.set, 'e9'));
      expect(await db.parked(), isEmpty);
    });

    test('the bookkeeping round-trips: owner, clock, cursors, budget, health', () async {
      await db.store.transaction((t) async {
        await t.setDeviceId('install-x');
        await t.setOwner(uid);
        await t.observeClock(1000);
        await t.setCursor('sets', 42);
        await t.setLastPulledHead(77);
        await t.setWriteBudget(20261006, 12);
        await t.setLastHealthAt(500);
      });
      final s = await db.state();
      expect((s.deviceId, s.ownerUid, s.lastPulledHeadMicros), ('install-x', uid, 77));
      expect(s.cursors, {'sets': 42});
      expect((s.budgetDay, s.budgetUsed, s.lastHealthAt), (20261006, 12, 500));
      expect(s.hlc, greaterThanOrEqualTo(1000));
      final stamped = await db.store.transaction((t) => t.stamp(clock.ms, previous: clock.ms + 5));
      expect(stamped, clock.ms + 6);
      await db.store.transaction((t) => t.resetPullState());
      final reset = await db.state();
      expect(reset.cursors, isEmpty);
      expect(reset.lastPulledHeadMicros, isNull);
    });
  });
}
