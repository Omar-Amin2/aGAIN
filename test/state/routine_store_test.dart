import 'package:clock/clock.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite/sqflite.dart';
import 'package:workout_tracker/db/repositories/program_repository.dart';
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
    // The list's own order (routines.position) of routines in no program,
    // which the folders keep until they go: not filed in programs
    // (file_loose_test.dart has that).
    store = RoutineStore(repo, fileLoose: false);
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

    final fresh = RoutineStore(repo, fileLoose: false);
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

  test("a copy stays in the original's folder, and out of a program the store doesn't know", () async {
    await repo.save(Routine(id: 'f', name: 'Arms', createdAt: DateTime(2026), folder: 'Summer'),
        [item('f', 'f-1')]);
    await store.load();
    expect(store.find('f')!.folder, 'Summer', reason: 'read from routines.folder');
    final copy = await store.duplicate(store.find('f')!);
    expect(copy.folder, 'Summer');
    expect(store.find(copy.id)!.folder, 'Summer');

    final day = Routine(id: 'day', name: 'Day', createdAt: DateTime(2026), folder: 'Summer');
    // A known program's day is copied into it (file_loose_test.dart).
    final dayCopy = await store.duplicate(day.copyWith(programId: () => 'p', programDay: () => 0));
    expect((store.find(dayCopy.id)!.programId, dayCopy.folder), (null, 'Summer'));
  });

  test('a copy that cannot be moved next to the original is still saved, at the top', () async {
    repo.failReorder = true;
    final copy = await store.duplicate(store.find('c')!);
    expect(store.routines.map((r) => r.id), [copy.id, 'a', 'b', 'c']);
    expect(store.itemsFor(copy.id), hasLength(1));
  });

  // F193: a deleted routine stays 30 days, as a deleted workout does, and
  // comes back as a new routine.
  group('Recently deleted', () {
    late RoutineStore kept;
    late Database db;

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      db = (await openTestDatabase()).db;
      kept = RoutineStore(RoutineRepository(db), prefs: await SharedPreferences.getInstance());
      for (final id in ['c', 'b', 'a']) {
        await kept.save(Routine(id: id, name: id.toUpperCase(), createdAt: DateTime(2026)),
            [item(id, '$id-1'), item(id, '$id-2', order: 1, sets: 4)]);
      }
      await db.insert('workout_sessions', {'id': 'w', 'date': 1, 'routine_id': 'a'});
    });

    Future<String?> linked() async =>
        (await db.query('workout_sessions', where: 'id = ?', whereArgs: ['w'])).single['routine_id'] as String?;

    test('a deleted routine is kept, read back at the next launch; Undo takes it out', () async {
      final removed = await kept.delete('a');
      expect(kept.recentlyDeleted.map((d) => (d.name, d.exerciseCount)), [('A', 2)]);
      final launch = RoutineStore(RoutineRepository(db), prefs: await SharedPreferences.getInstance());
      await launch.load();
      expect(launch.recentlyDeleted.map((d) => d.id), ['a']);

      await kept.restore(removed);
      expect(kept.recentlyDeleted, isEmpty, reason: 'back by Undo');
      expect(kept.find('a'), isNotNull);
    });

    test("Restore makes it again under new ids, last in its folder's program, with its targets and its workouts",
        () async {
      await kept.moveToFolder(['a'], 'Summer');
      await kept.delete('a');
      final (back, workouts) = await kept.restoreDeleted(kept.recentlyDeleted.single, folders: {'Summer'});
      expect(back!.id, isNot('a'), reason: 'a delete another phone has stays final');
      expect((back.name, back.folder), ('A', 'Summer'));
      expect(back.programId, ProgramRepository.holdingId('Summer'));
      expect(kept.routinesIn(back.programId!).last.id, back.id);
      final items = kept.itemsFor(back.id);
      expect(items.map((i) => i.targetSets), [3, 4]);
      expect(items.map((i) => i.id).toSet().intersection({'a-1', 'a-2'}), isEmpty);
      expect(items.first.setRestOverrides, [null, 180]);
      expect(await linked(), back.id);
      expect(workouts, ['w']);
      expect(kept.recentlyDeleted, isEmpty);
    });

    test('a folder gone since leaves it in My routines; a program still here takes its day back', () async {
      await kept.moveToFolder(['a'], 'Summer');
      final program = await kept.createProgram('P', ['b', 'c']);
      await kept.delete('a');
      await kept.delete('b');
      final (a, _) = await kept.restoreDeleted(kept.recentlyDeleted.singleWhere((d) => d.id == 'a'));
      expect(a!.folder, isNull);
      final (b, _) = await kept.restoreDeleted(kept.recentlyDeleted.single);
      expect(kept.routinesIn(program.id).map((r) => r.id), [b!.id, 'c']);
      expect(kept.activeProgram?.id, program.id, reason: 'it runs as it did');
    });

    test("a program deleted with its routines leaves them there; they go after 30 days", () async {
      final program = await kept.createProgram('P', ['b', 'c']);
      await kept.deleteProgram(program.id, withRoutines: true);
      expect(kept.recentlyDeleted.map((d) => d.name).toSet(), {'B', 'C'});
      final (b, _) = await kept.restoreDeleted(kept.recentlyDeleted.firstWhere((d) => d.id == 'b'));
      expect(b!.programId, ProgramRepository.holdingId(null), reason: 'its program is gone: in My workouts');

      await withClock(Clock.fixed(DateTime.now().add(const Duration(days: 31))), () async {
        final later = RoutineStore(RoutineRepository(db), prefs: await SharedPreferences.getInstance());
        await later.load();
        expect(later.recentlyDeleted, isEmpty);
      });
    });
  });
}
