import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/db/repositories/routine_repository.dart';
import 'package:workout_tracker/models/routine.dart';
import 'package:workout_tracker/models/routine_exercise.dart';
import 'package:workout_tracker/state/routine_store.dart';

import '../support/harness.dart';

/// A repository whose reorder can be told to fail.
class _FlakyRoutines extends RoutineRepository {
  _FlakyRoutines(super.db);
  bool failReorder = false;

  @override
  Future<void> reorder(List<String> ids) async {
    if (failReorder) throw StateError('reorder failed (test)');
    return super.reorder(ids);
  }
}

RoutineExercise item(String routineId, String id, {int order = 0, int sets = 3}) => RoutineExercise(
      id: id,
      routineId: routineId,
      exerciseId: 'seed-back-squat',
      targetSets: sets,
      targetReps: 5,
      targetWeight: 100,
      orderInRoutine: order,
      restSeconds: 150,
      targetRepsMax: 8,
      setRestOverrides: const [null, 180],
    );

void main() {
  late _FlakyRoutines repo;
  late RoutineStore store;

  setUp(() async {
    final db = await openTestDatabase();
    repo = _FlakyRoutines(db.db);
    store = RoutineStore(repo);
    // Saved last first: a new routine goes to the top.
    for (final id in ['c', 'b', 'a']) {
      await store.save(Routine(id: id, name: id.toUpperCase(), createdAt: DateTime(2026)),
          [item(id, '$id-1')]);
    }
    expect(store.routines.map((r) => r.id), ['a', 'b', 'c']);
  });

  test('reorder writes routines.position and survives a reload', () async {
    await store.reorder(['c', 'a', 'b']);
    expect(store.routines.map((r) => r.id), ['c', 'a', 'b']);
    expect(store.routines.map((r) => r.position), [0, 1, 2]);

    final fresh = RoutineStore(repo);
    await fresh.load();
    expect(fresh.routines.map((r) => r.id), ['c', 'a', 'b']);
  });

  test('reorder shows the new order before it is saved', () async {
    final seen = <List<String>>[];
    store.addListener(() => seen.add([for (final r in store.routines) r.id]));
    final saving = store.reorder(['b', 'c', 'a']);
    expect(seen.first, ['b', 'c', 'a'], reason: 'at once, so a dragged card stays put');
    await saving;
  });

  test('a failed reorder goes back to the saved order and rethrows', () async {
    repo.failReorder = true;
    await expectLater(store.reorder(['c', 'b', 'a']), throwsStateError);
    expect(store.routines.map((r) => r.id), ['a', 'b', 'c']);
  });

  test('duplicate copies the routine and its targets right after it', () async {
    await store.save(Routine(id: 'b', name: 'B', createdAt: DateTime(2026)),
        [item('b', 'b-1'), item('b', 'b-2', order: 1, sets: 5)]);
    final original = store.find('b')!;

    final copy = await store.duplicate(original, now: DateTime(2026, 10, 6));
    expect(copy.name, 'B (copy)');
    expect(copy.id, isNot('b'));
    expect(copy.programId, isNull);
    expect(store.routines.map((r) => r.id), ['a', 'b', copy.id, 'c']);

    final items = store.itemsFor(copy.id);
    expect(items.map((i) => i.targetSets), [3, 5]);
    expect(items.every((i) => i.routineId == copy.id), isTrue);
    expect(items.map((i) => i.id).toSet().intersection({'b-1', 'b-2'}), isEmpty,
        reason: 'new item ids: the original keeps its own');
    expect(items.first.targetRepsMax, 8);
    expect(items.first.restSeconds, 150);
    expect(items.first.setRestOverrides, [null, 180]);
    expect(store.itemsFor('b'), hasLength(2), reason: 'the original is untouched');
  });

  test("a copy stays in the original's folder; a program day's copy is the lifter's own", () async {
    await repo.save(Routine(id: 'f', name: 'Arms', createdAt: DateTime(2026), folder: 'Summer'),
        [item('f', 'f-1')]);
    await store.load();
    expect(store.find('f')!.folder, 'Summer', reason: 'read from routines.folder');
    final copy = await store.duplicate(store.find('f')!);
    expect(copy.folder, 'Summer');
    expect(store.find(copy.id)!.folder, 'Summer');

    final day = Routine(id: 'day', name: 'Day', createdAt: DateTime(2026), folder: 'Summer');
    final dayCopy = await store.duplicate(day.copyWith(programId: () => 'p', programDay: () => 0));
    expect((dayCopy.programId, dayCopy.folder), (null, null));
  });

  test('a copy that cannot be moved next to the original is still saved, at the top', () async {
    repo.failReorder = true;
    final copy = await store.duplicate(store.find('c')!);
    expect(store.routines.map((r) => r.id), [copy.id, 'a', 'b', 'c']);
    expect(store.itemsFor(copy.id), hasLength(1));
  });
}
