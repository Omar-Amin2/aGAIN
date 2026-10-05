import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:workout_tracker/db/database_helper.dart';
import 'package:workout_tracker/db/repositories/exercise_repository.dart';
import 'package:workout_tracker/db/repositories/goal_repository.dart';
import 'package:workout_tracker/db/repositories/profile_repository.dart';
import 'package:workout_tracker/db/repositories/routine_repository.dart';
import 'package:workout_tracker/db/repositories/session_repository.dart';
import 'package:workout_tracker/models/exercise.dart';
import 'package:workout_tracker/models/goal.dart';
import 'package:workout_tracker/models/routine.dart';
import 'package:workout_tracker/models/routine_exercise.dart';
import 'package:workout_tracker/models/set_entry.dart';
import 'package:workout_tracker/models/user_profile.dart';
import 'package:workout_tracker/models/workout_session.dart';

void main() {
  sqfliteFfiInit();

  late DatabaseHelper helper;
  late Database db;

  setUp(() async {
    helper = await DatabaseHelper.open(
        factory: databaseFactoryFfi, path: inMemoryDatabasePath);
    db = helper.db;
  });

  tearDown(() => helper.close());

  final routine = Routine(id: 'r1', name: 'Push', createdAt: DateTime(2026, 9, 1));
  RoutineExercise item(String id, String exerciseId, int order,
          {String routineId = 'r1', double weight = 60}) =>
      RoutineExercise(
        id: id,
        routineId: routineId,
        exerciseId: exerciseId,
        targetSets: 3,
        targetReps: 10,
        targetWeight: weight,
        orderInRoutine: order,
      );
  SetEntry set(String id, {String session = 's1', int reps = 8, double weight = 60}) =>
      SetEntry(
        id: id,
        sessionId: session,
        exerciseId: 'seed-bench-press',
        actualReps: reps,
        actualWeight: weight,
        setNumber: 1,
      );

  test('seeds the exercise library on create', () async {
    final all = await ExerciseRepository(db).getAll();
    expect(all.length, 10);
    expect(all.map((e) => e.muscleGroup).toSet().length, 6);
  });

  test('foreign keys are enforced', () async {
    final pragma = await db.rawQuery('PRAGMA foreign_keys');
    expect(pragma.first.values.first, 1);

    // Routine item pointing at a routine that doesn't exist.
    await expectLater(
      db.insert('routine_exercises', item('x', 'seed-bench-press', 0, routineId: 'nope').toMap()),
      throwsA(isA<DatabaseException>()),
    );
    // Set pointing at a session that doesn't exist.
    await expectLater(
      db.insert('set_entries', set('x', session: 'nope').toMap()),
      throwsA(isA<DatabaseException>()),
    );
  });

  test('CHECK constraints reject negative weight/reps and bad RPE', () async {
    final repo = SessionRepository(db);
    await repo.insertSession(WorkoutSession(id: 's1', date: DateTime.now(), durationSeconds: 0));
    await expectLater(repo.insertSet(set('a', weight: -5)), throwsA(isA<DatabaseException>()));
    await expectLater(repo.insertSet(set('b', reps: -1)), throwsA(isA<DatabaseException>()));
    await expectLater(
      db.insert('set_entries', {...set('c').toMap(), 'rpe': 11}),
      throwsA(isA<DatabaseException>()),
    );
    await expectLater(
      RoutineRepository(db).save(routine, [item('i1', 'seed-bench-press', 0, weight: -1)]),
      throwsA(isA<DatabaseException>()),
    );
    // Failed transaction leaves nothing behind.
    expect(await RoutineRepository(db).getAll(), isEmpty);
  });

  test('routine save, edit and delete', () async {
    final routines = RoutineRepository(db);
    final sessions = SessionRepository(db);

    await routines.save(routine, [
      item('i1', 'seed-bench-press', 0),
      item('i2', 'seed-overhead-press', 1),
    ]);
    expect((await routines.getItems('r1')).map((i) => i.exerciseId),
        ['seed-bench-press', 'seed-overhead-press']);

    // A session logged against the routine.
    await sessions.insertSession(
        WorkoutSession(id: 's1', date: DateTime.now(), durationSeconds: 60, routineId: 'r1'));
    await sessions.insertSet(set('set1'));

    // Editing replaces items but must not detach the session.
    await routines.save(Routine(id: 'r1', name: 'Push A', createdAt: routine.createdAt),
        [item('i3', 'seed-tricep-pushdown', 0)]);
    expect((await routines.getAll()).single.name, 'Push A');
    expect((await routines.getItems('r1')).single.exerciseId, 'seed-tricep-pushdown');
    expect((await sessions.getSessions()).single.routineId, 'r1');

    // Delete: items cascade, the session survives as history with a null routine.
    await routines.delete('r1');
    expect(await routines.getItems('r1'), isEmpty);
    final s = (await sessions.getSessions()).single;
    expect(s.routineId, isNull);
    expect(await sessions.getAllSets(), hasLength(1));
  });

  test('deleting a session cascades to its sets; empty sessions are pruned', () async {
    final repo = SessionRepository(db);
    await repo.insertSession(WorkoutSession(id: 's1', date: DateTime.now(), durationSeconds: 0));
    await repo.insertSession(WorkoutSession(id: 's2', date: DateTime.now(), durationSeconds: 0));
    await repo.insertSet(set('a'));

    expect(await repo.pruneEmptySessions(), 1);
    expect((await repo.getSessions()).map((s) => s.id), ['s1']);

    await repo.deleteSession('s1');
    expect(await repo.getAllSets(), isEmpty);
  });

  test('exercises referenced by history cannot be deleted', () async {
    final repo = SessionRepository(db);
    await repo.insertSession(WorkoutSession(id: 's1', date: DateTime.now(), durationSeconds: 0));
    await repo.insertSet(set('a'));
    await expectLater(
      db.delete('exercises', where: 'id = ?', whereArgs: ['seed-bench-press']),
      throwsA(isA<DatabaseException>()),
    );
  });

  test('1RM goals require an exercise', () async {
    final goals = GoalRepository(db);
    await expectLater(
      goals.insert(const Goal(id: 'g1', type: GoalType.targetOneRepMax, targetValue: 100)),
      throwsA(isA<DatabaseException>()),
    );
    await goals.insert(const Goal(
        id: 'g2',
        type: GoalType.targetOneRepMax,
        targetValue: 100,
        targetExerciseId: 'seed-back-squat'));
    await goals.insert(const Goal(id: 'g3', type: GoalType.weeklySessionCount, targetValue: 3));
    expect((await goals.getAll()).map((g) => g.id), ['g2', 'g3']);
  });

  test('user profile is a single row', () async {
    final repo = ProfileRepository(db);
    expect((await repo.get()).heightCm, isNull);
    await repo.save(const UserProfile(heightCm: 180, weightKg: 80));
    await repo.save(const UserProfile(heightCm: 181, weightKg: 79));
    final rows = await db.query('user_profile');
    expect(rows, hasLength(1));
    expect((await repo.get()).heightCm, 181);
  });

  test('exercise notes and single-side setup persist; bad side rejected', () async {
    final repo = ExerciseRepository(db);
    final squat = (await repo.getAll()).firstWhere((e) => e.id == 'seed-back-squat');
    await repo.updateDetails(squat.withDetails(
        notes: 'Stuck? Slow reps', isUnilateral: true, weakerSide: Side.left));
    final back = (await repo.getAll()).firstWhere((e) => e.id == 'seed-back-squat');
    expect(back.notes, 'Stuck? Slow reps');
    expect(back.isUnilateral, isTrue);
    expect(back.weakerSide, Side.left);
    await expectLater(
      db.update('exercises', {'weaker_side': 'middle'},
          where: 'id = ?', whereArgs: ['seed-back-squat']),
      throwsA(isA<DatabaseException>()),
    );
  });

  test('routine exercises keep their own rest time', () async {
    final routines = RoutineRepository(db);
    await routines.save(routine, [
      RoutineExercise(
          id: 'a', routineId: 'r1', exerciseId: 'seed-back-squat', targetSets: 3,
          targetReps: 5, targetWeight: 100, orderInRoutine: 0, restSeconds: 180),
      item('b', 'seed-bicep-curl', 1),
    ]);
    final items = await routines.getItems('r1');
    expect(items.map((i) => i.restSeconds), [180, 90]);
    await expectLater(
      routines.save(routine, [
        RoutineExercise(
            id: 'c', routineId: 'r1', exerciseId: 'seed-back-squat', targetSets: 3,
            targetReps: 5, targetWeight: 100, orderInRoutine: 0, restSeconds: -5),
      ]),
      throwsA(isA<DatabaseException>()),
    );
  });
}
