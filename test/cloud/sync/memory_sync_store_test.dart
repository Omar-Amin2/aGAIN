import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/services/cloud/memory_sync_store.dart';
import 'package:workout_tracker/services/cloud/sync_schema.dart';

import 'sync_harness.dart';

/// The store contract the v7 SQLite store must meet (sync_store.dart), shown
/// on the reference implementation.
void main() {
  late TestClock clock;
  late MemorySyncStore store;

  setUp(() async {
    clock = TestClock();
    store = MemorySyncStore(clock: clock.now);
    await store.seedLibrary(library);
  });

  Future<void> attach() => store.transaction((t) => t.setOwner(uid));

  Future<void> session(String id) => store.put(SyncEntity.session, id, {'date': clock.ms, 'durationSeconds': 0});
  Future<void> set(String id, String sessionId) => store.put(SyncEntity.set, id, {
    'sessionId': sessionId,
    'exerciseId': 'seed-bench',
    'reps': 5,
    'weightKg': 100.0,
    'setNumber': 1,
  });

  group('app writes (what the v7 triggers do)', () {
    test('a guest gets stamps and tombstones, but no outbox', () async {
      await session('s1');
      await set('e1', 's1');
      expect(store.record(SyncEntity.set, 'e1')!.updatedAt, greaterThan(0));
      await store.remove(SyncEntity.set, 'e1');
      expect(store.tombstones.keys, [const SyncKey(SyncEntity.set, 'e1')]);
      expect(store.outbox, isEmpty);
    });

    test('signed in, inserts, updates and deletes are queued', () async {
      await attach();
      await session('s1');
      await set('e1', 's1');
      expect(store.outbox.map((e) => e.key.toString()), ['session/s1', 'set/e1']);
      final first = store.outbox.last.seq;
      await store.put(SyncEntity.set, 'e1', {'reps': 6});
      expect(store.outbox.last.seq, greaterThan(first), reason: 'a new change gets a new seq');
      await store.remove(SyncEntity.set, 'e1');
      expect(store.outbox.where((e) => e.id == 'e1'), hasLength(1));
      expect(store.tombstones, contains(const SyncKey(SyncEntity.set, 'e1')));
    });

    test('every stamp beats the one before, even with the device clock going back', () async {
      await session('s1');
      final a = store.record(SyncEntity.session, 's1')!.updatedAt;
      clock.advance(const Duration(minutes: -10));
      await store.put(SyncEntity.session, 's1', {'durationSeconds': 60});
      expect(store.record(SyncEntity.session, 's1')!.updatedAt, greaterThan(a));
    });

    test("deleting a session gives each of its sets a tombstone (cascades fire the sets' triggers)", () async {
      await attach();
      await session('s1');
      await set('e1', 's1');
      await set('e2', 's1');
      await store.remove(SyncEntity.session, 's1');
      expect(store.records(SyncEntity.set), isEmpty);
      expect(
        store.tombstones.keys.map((k) => k.toString()),
        unorderedEquals(['session/s1', 'set/e1', 'set/e2']),
      );
      expect(store.outbox.map((e) => e.key.toString()), unorderedEquals(['session/s1', 'set/e1', 'set/e2']));
    });

    test('deleting a routine clears it from past sessions, which are stamped and queued', () async {
      await attach();
      await store.put(SyncEntity.routine, 'r1', {'name': 'Push', 'createdAt': 1, 'items': const []});
      await store.put(SyncEntity.session, 's1', {'date': 1, 'routineId': 'r1'});
      final before = store.record(SyncEntity.session, 's1')!.updatedAt;
      await store.remove(SyncEntity.routine, 'r1');
      final s = store.record(SyncEntity.session, 's1')!;
      expect(s.fields['routineId'], isNull);
      expect(s.updatedAt, greaterThan(before));
      expect(store.outbox.map((e) => e.key.toString()), containsAll(['routine/r1', 'session/s1']));
    });

    test('an exercise that sets still use cannot be deleted (RESTRICT)', () async {
      await session('s1');
      await set('e1', 's1');
      expect(() => store.remove(SyncEntity.exercise, 'seed-bench'), throwsStateError);
      expect(store.record(SyncEntity.exercise, 'seed-bench'), isNotNull);
    });

    test('foreign keys and required fields are enforced like SQLite', () async {
      expect(() => set('e1', 'missing-session'), throwsStateError);
      expect(() => store.put(SyncEntity.set, 'e2', {'sessionId': 'x'}), throwsStateError);
      expect(store.records(SyncEntity.set), isEmpty);
    });

    test('untracked writes (restore, import) stamp, queue and tombstone nothing (critic E10)', () async {
      await attach();
      await session('s1');
      await set('e1', 's1');
      final outboxBefore = store.outbox.length;
      await store.untracked(() async {
        await store.remove(SyncEntity.session, 's1');
        await store.put(SyncEntity.session, 's1', {'date': 1, 'durationSeconds': 0}, updatedAt: 777);
      });
      expect(store.tombstones, isEmpty);
      expect(store.outbox, hasLength(outboxBefore));
      expect(store.record(SyncEntity.session, 's1')!.updatedAt, 777);
    });
  });

  group('engine transactions', () {
    test("the engine's own writes record nothing", () async {
      await attach();
      await store.transaction((t) async {
        await t.write(SyncEntity.session, 's1', {'date': 1}, updatedAt: 50);
        await t.write(SyncEntity.set, 'e1', {
          'sessionId': 's1',
          'exerciseId': 'seed-bench',
          'reps': 1,
          'weightKg': 1.0,
          'setNumber': 1,
        }, updatedAt: 51);
      });
      expect(store.outbox, isEmpty);
      expect(store.tombstones, isEmpty);
      expect(store.record(SyncEntity.set, 'e1')!.updatedAt, 51);
    });

    test('foreign keys are checked at commit, so a set may arrive before its session', () async {
      await store.transaction((t) async {
        await t.write(SyncEntity.set, 'e1', {
          'sessionId': 's1',
          'exerciseId': 'seed-bench',
          'reps': 1,
          'weightKg': 1.0,
          'setNumber': 1,
        }, updatedAt: 2);
        await t.write(SyncEntity.session, 's1', {'date': 1}, updatedAt: 1);
      });
      expect(store.record(SyncEntity.set, 'e1'), isNotNull);
    });

    test('a failed transaction leaves nothing behind', () async {
      await expectLater(
        store.transaction((t) async {
          await t.write(SyncEntity.session, 's1', {'date': 1}, updatedAt: 1);
          await t.write(SyncEntity.set, 'e1', {
            'sessionId': 'nowhere',
            'exerciseId': 'seed-bench',
            'reps': 1,
            'weightKg': 1.0,
            'setNumber': 1,
          }, updatedAt: 2);
        }),
        throwsStateError,
      );
      expect(store.record(SyncEntity.session, 's1'), isNull);
    });

    test('a transaction object is dead once its transaction ends', () async {
      late Object leaked;
      await store.transaction((t) async => leaked = t);
      expect(() => (leaked as dynamic).state(), throwsStateError);
    });

    test('ack removes an entry only if no newer change replaced it', () async {
      await attach();
      await session('s1');
      final snapshot = await store.transaction((t) => t.outbox(limit: 10));
      await store.put(SyncEntity.session, 's1', {'durationSeconds': 5}); // while "uploading"
      await store.transaction((t) => t.ack(snapshot));
      expect(store.outbox.single.id, 's1');
      expect(store.outbox.single.seq, greaterThan(snapshot.single.seq));
    });

    test('a delete under a rule that blocks it keeps the row and records the tombstone', () async {
      await session('s1');
      await set('e1', 's1');
      final result = await store.transaction((t) => t.delete(SyncEntity.exercise, 'seed-bench', deletedAt: 9));
      expect(result.removed, isEmpty);
      expect(store.record(SyncEntity.exercise, 'seed-bench'), isNotNull);
      expect(store.tombstones[const SyncKey(SyncEntity.exercise, 'seed-bench')], 9);
    });

    test('enqueueAll covers changed rows and tombstones, never untouched library rows', () async {
      await session('s1');
      await set('e1', 's1');
      await set('e2', 's1');
      await store.remove(SyncEntity.set, 'e2');
      await store.transaction((t) => t.insertPlaceholder(SyncEntity.exercise, 'fedb-new', {
        'name': 'New',
        'muscleGroup': 'Back',
        'equipmentType': 'Cable',
      }));
      final n = await store.transaction((t) => t.enqueueAll(nowMs: clock.ms));
      expect(n, 3);
      expect(store.outbox.map((e) => e.key.toString()), unorderedEquals(['session/s1', 'set/e1', 'set/e2']));
    });

    test('erasing keeps the bundled library and clears everything synced', () async {
      await attach();
      await store.put(SyncEntity.exercise, 'seed-bench', {'notes': 'elbows in'});
      await session('s1');
      await set('e1', 's1');
      await store.transaction((t) => t.eraseSyncedData());
      expect(store.records(SyncEntity.set), isEmpty);
      expect(store.records(SyncEntity.session), isEmpty);
      expect(store.record(SyncEntity.exercise, 'seed-bench')!.fields['notes'], isNull);
      expect(store.record(SyncEntity.exercise, 'seed-bench')!.updatedAt, 0);
      expect(store.outbox, isEmpty);
      expect(store.tombstones, isEmpty);
    });

    test('reads join the exercise names that documents carry', () async {
      await session('s1');
      await set('e1', 's1');
      final r = await store.transaction((t) => t.read(SyncEntity.set, 'e1'));
      expect(r!.fields['exerciseName'], 'Bench Press');
      expect(r.fields['muscleGroup'], 'Chest');
    });
  });
}
