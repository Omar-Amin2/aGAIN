import 'package:clock/clock.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:workout_tracker/db/database_helper.dart';
import 'package:workout_tracker/db/repositories/body_measurement_repository.dart';
import 'package:workout_tracker/db/repositories/exercise_repository.dart';
import 'package:workout_tracker/db/repositories/goal_repository.dart';
import 'package:workout_tracker/db/repositories/profile_repository.dart';
import 'package:workout_tracker/db/repositories/routine_repository.dart';
import 'package:workout_tracker/db/repositories/session_repository.dart';
import 'package:workout_tracker/models/body_measurement.dart';
import 'package:workout_tracker/models/exercise.dart';
import 'package:workout_tracker/models/exercise_tracking.dart';
import 'package:workout_tracker/models/experience_level.dart';
import 'package:workout_tracker/models/goal.dart';
import 'package:workout_tracker/models/program.dart';
import 'package:workout_tracker/models/routine.dart';
import 'package:workout_tracker/models/routine_exercise.dart';
import 'package:workout_tracker/models/set_entry.dart';
import 'package:workout_tracker/models/set_plan.dart';
import 'package:workout_tracker/models/set_type.dart';
import 'package:workout_tracker/models/user_profile.dart';
import 'package:workout_tracker/models/workout_session.dart';
import 'package:workout_tracker/utils/units.dart';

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
    final started = DateTime.now().subtract(const Duration(hours: 2));
    await repo.insertSession(WorkoutSession(id: 's1', date: started, durationSeconds: 0));
    await repo.insertSession(WorkoutSession(id: 's2', date: started, durationSeconds: 0));
    await repo.insertSet(set('a'));

    expect(await repo.pruneEmptySessions(), 1);
    expect((await repo.getSessions()).map((s) => s.id), ['s1']);

    await repo.deleteSession('s1');
    expect(await repo.getAllSets(), isEmpty);
  });

  test('the prune keeps an open session awaiting its lock-screen set; a finished one is never pruned', () async {
    final repo = SessionRepository(db);
    final started = DateTime.now().subtract(const Duration(hours: 2));
    await repo.insertSession(WorkoutSession(id: 'open', date: started, durationSeconds: 0));
    await repo.insertSession(WorkoutSession(id: 'done', date: started, durationSeconds: 0, finishedAt: started));
    await repo.insertSession(WorkoutSession(id: 'other', date: started, durationSeconds: 0));

    expect(await repo.pruneEmptySessions(keep: {'open'}), 1);
    expect((await repo.getSessions()).map((s) => s.id).toSet(), {'open', 'done'});
    expect(await repo.pruneEmptySessions(), 1, reason: 'with nothing waiting, it goes too');
    expect((await repo.getSessions()).map((s) => s.id), ['done'], reason: 'history, even without its sets (P9)');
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

  /// An item with every optional column set (v4 to v6).
  RoutineExercise fullItem(String id, {int order = 0}) => RoutineExercise(
        id: id,
        routineId: 'r1',
        exerciseId: 'seed-back-squat',
        targetSets: 4,
        targetReps: 6,
        targetWeight: 100,
        orderInRoutine: order,
        restSeconds: 150,
        targetRepsMax: 8,
        targetRpe: 8.5,
        progression: ProgressionRule.doubleProgression,
        warmupSets: 2,
        // Index 0 (set 1 is restSeconds) and index 3 (after the last set,
        // which is nextRestSeconds) are dropped on write.
        setRestOverrides: const [60, 180, 210, 240],
        nextRestSeconds: 120,
        supersetGroup: 1,
        targetDurationSeconds: 30,
        targetDistanceM: 400,
        setPlan: SetPlan(const [
          PlannedSet(reps: 6, percent: 70),
          PlannedSet(reps: 6, percent: 75),
          PlannedSet(reps: 6, percent: 80),
          PlannedSet(reps: 6, percent: 82.5, amrap: true),
        ]),
        trainingMaxKg: 120,
      );

  Future<Map<String, Object?>> row(String table, String id) async =>
      (await db.query(table, where: 'id = ?', whereArgs: [id])).single;

  group('RoutineRepository.save keeps item ids', () {
    test('updates kept items in place, inserts new ids and deletes removed ones', () async {
      final routines = RoutineRepository(db);
      await routines.save(routine, [
        item('i1', 'seed-bench-press', 0),
        item('i2', 'seed-overhead-press', 1),
      ]);
      final rowid = (await db.query('routine_exercises',
              columns: ['rowid'], where: 'id = ?', whereArgs: ['i1']))
          .single['rowid'];

      final i1 = (await routines.getItems('r1')).first;
      await routines.save(routine, [
        item('i3', 'seed-tricep-pushdown', 0),
        i1.copyWith(orderInRoutine: 1, targetSets: 5),
      ]);
      final items = await routines.getItems('r1');
      expect(items.map((i) => i.id), ['i3', 'i1']);
      expect(items.last.targetSets, 5);
      expect(
          (await db.query('routine_exercises',
                  columns: ['rowid'], where: 'id = ?', whereArgs: ['i1']))
              .single['rowid'],
          rowid,
          reason: 'updated, not deleted and re-inserted');
    });

    test('every column survives loading, editing and saving an item', () async {
      final routines = RoutineRepository(db);
      await routines.save(routine, [fullItem('a')]);
      final stored = await row('routine_exercises', 'a');
      expect(stored, fullItem('a').toMap());
      expect(stored['set_rest_seconds'], '[null,180,210]', reason: 'normalized for 4 sets');

      final loaded = (await routines.getItems('r1')).single;
      await routines.save(routine, [loaded.copyWith(targetWeight: 102.5)]);
      expect(await row('routine_exercises', 'a'), {...stored, 'target_weight': 102.5});
    });

    test("a set plan this build can't read survives an edit through save and updateItems",
        () async {
      final routines = RoutineRepository(db);
      await routines.save(routine, [item('a', 'seed-back-squat', 0)]);
      // From a newer build (a restored backup, later sync): 21 sets, more
      // than this build's SetPlan reads.
      final newer = '[${List.filled(21, '{"reps":3,"pct":90}').join(',')}]';
      await db.update('routine_exercises', {'set_plan': newer}, where: "id = 'a'");
      final loaded = (await routines.getItems('r1')).single;
      expect(loaded.setPlan, isNull, reason: 'read as no plan');
      await routines.save(routine, [loaded.copyWith(targetWeight: 110)]);
      expect((await row('routine_exercises', 'a'))['set_plan'], newer);
      await routines.updateItems({'a': (await routines.getItems('r1')).single.copyWith(targetSets: 4)});
      expect((await row('routine_exercises', 'a'))['set_plan'], newer);
    });

    test("an item id from another routine is refused and nothing changes", () async {
      final routines = RoutineRepository(db);
      await routines.save(routine, [item('i1', 'seed-bench-press', 0)]);
      final other = Routine(id: 'r2', name: 'Pull', createdAt: DateTime(2026, 9, 2));
      await expectLater(
        routines.save(other, [item('i1', 'seed-lat-pulldown', 0, routineId: 'r2')]),
        throwsA(isA<DatabaseException>()),
      );
      expect((await routines.getAll()).map((r) => r.id), ['r1']);
      expect((await routines.getItems('r1')).single.exerciseId, 'seed-bench-press');
    });
  });

  group('routine order', () {
    Routine named(String id, int day) =>
        Routine(id: id, name: 'Routine $id', createdAt: DateTime(2026, 9, day));

    test('new routines go to the top, newest first as before v4; editing one keeps its place',
        () async {
      final routines = RoutineRepository(db);
      for (final (id, day) in [('c', 1), ('b', 2), ('a', 3)]) {
        await routines.save(named(id, day), const []);
      }
      expect((await routines.getAll()).map((r) => (r.id, r.position)),
          [('a', 0), ('b', 1), ('c', 2)]);
      await routines.save(named('b', 2).copyWith(name: 'Renamed', position: 9), const []);
      final all = await routines.getAll();
      expect(all.map((r) => (r.id, r.position)), [('a', 0), ('b', 1), ('c', 2)]);
      expect(all[1].name, 'Renamed');
    });

    test('reorder persists, keeps unlisted routines after the listed ones', () async {
      final routines = RoutineRepository(db);
      for (final id in ['a', 'b', 'c', 'd']) {
        await routines.save(named(id, 1), const []);
      }
      expect((await routines.getAll()).map((r) => r.id), ['d', 'c', 'b', 'a']);
      await routines.reorder(['c', 'a', 'nope', 'c']);
      expect((await RoutineRepository(db).getAll()).map((r) => (r.id, r.position)),
          [('c', 0), ('a', 1), ('d', 2), ('b', 3)]);
      await routines.save(named('e', 1), const []);
      expect((await routines.getAll()).map((r) => (r.id, r.position)),
          [('e', 0), ('c', 1), ('a', 2), ('d', 3), ('b', 4)],
          reason: 'a new routine goes on top and the order below it stays');
    });

    test("a deleted program's days become the lifter's own and reorder like them", () async {
      final routines = RoutineRepository(db);
      await db.insert('programs',
          Program(id: 'p', templateId: 'b1', name: 'Starter', startedAt: DateTime(2026)).toMap());
      for (final id in ['day1', 'day0', 'own']) {
        await routines.save(named(id, 1), const []);
      }
      await db.update('routines', {'program_id': 'p', 'program_day': 1},
          where: 'id = ?', whereArgs: ['day1']);
      await db.update('routines', {'program_id': 'p', 'program_day': 0},
          where: 'id = ?', whereArgs: ['day0']);
      await db.delete('programs', where: 'id = ?', whereArgs: ['p']);
      // program_day stays behind; the list must not go by it any more.
      expect((await db.query('routines', where: 'program_day IS NOT NULL')), hasLength(2));

      await routines.reorder(['day1', 'own', 'day0']);
      expect((await routines.getAll()).map((r) => r.id), ['day1', 'own', 'day0']);
      await routines.reorder(['day0', 'day1', 'own']);
      expect((await routines.getAll()).map((r) => r.id), ['day0', 'day1', 'own']);
    });

    test("program days come first, by program and day, then the lifter's own", () async {
      final routines = RoutineRepository(db);
      await db.insert('programs',
          Program(id: 'p', templateId: 'b1', name: 'Starter', startedAt: DateTime(2026)).toMap());
      for (final id in ['mine', 'day1', 'day0']) {
        await routines.save(named(id, 1), const []);
      }
      await db.update('routines', {'program_id': 'p', 'program_day': 1},
          where: 'id = ?', whereArgs: ['day1']);
      await db.update('routines', {'program_id': 'p', 'program_day': 0},
          where: 'id = ?', whereArgs: ['day0']);
      final all = await routines.getAll();
      expect(all.map((r) => r.id), ['day0', 'day1', 'mine']);
      expect((all.first.programId, all.first.programDay), ('p', 0));
    });
  });

  test('updateItems changes matching items in their routine and skips missing ids', () async {
    final routines = RoutineRepository(db);
    await routines.save(routine, [fullItem('a'), item('b', 'seed-bench-press', 1)]);
    final a = (await routines.getItems('r1')).first;
    final count = await routines.updateItems({
      'a': a.copyWith(targetWeight: 105, setRestOverrides: const [], routineId: 'elsewhere'),
      'gone': a.copyWith(id: 'gone'),
    });
    expect(count, 1);
    final updated = (await routines.getItems('r1')).first;
    expect(updated.id, 'a');
    expect(updated.targetWeight, 105);
    expect(updated.setRestOverrides, isEmpty);
    expect(updated.targetRpe, 8.5, reason: 'the other columns stay');
    expect(await row('routine_exercises', 'a'), containsPair('routine_id', 'r1'));
  });

  group('SessionRepository', () {
    late SessionRepository repo;
    setUp(() => repo = SessionRepository(db));

    test('insertSet stamps logged_at and moves last_active_at forward in one go', () async {
      final start = DateTime(2026, 9, 1, 18);
      await repo.insertSession(WorkoutSession(id: 's1', date: start, durationSeconds: 0));
      expect((await row('workout_sessions', 's1'))['last_active_at'],
          start.millisecondsSinceEpoch,
          reason: 'a new session is active from its start');

      final at = start.add(const Duration(minutes: 3));
      await withClock(Clock.fixed(at), () => repo.insertSet(set('a')));
      expect((await row('set_entries', 'a'))['logged_at'], at.millisecondsSinceEpoch);
      expect((await row('workout_sessions', 's1'))['last_active_at'], at.millisecondsSinceEpoch);

      // A set logged at an earlier moment never makes the workout look idle.
      await repo.insertSet(SetEntry.fromMap(
          {...set('b').toMap(), 'logged_at': start.millisecondsSinceEpoch}));
      expect((await row('workout_sessions', 's1'))['last_active_at'], at.millisecondsSinceEpoch);

      // A rejected set leaves the session alone.
      await expectLater(
        withClock(Clock.fixed(at.add(const Duration(hours: 1))),
            () => repo.insertSet(set('c', reps: 0))),
        throwsA(isA<DatabaseException>()),
      );
      expect((await row('workout_sessions', 's1'))['last_active_at'], at.millisecondsSinceEpoch);

      final end = at.add(const Duration(minutes: 40));
      await repo.finishSession('s1', 2580, end);
      expect((await row('workout_sessions', 's1'))['last_active_at'], end.millisecondsSinceEpoch);
    });

    test('updateSet writes set type and effort along with the numbers', () async {
      await repo.insertSession(WorkoutSession(id: 's1', date: DateTime(2026), durationSeconds: 0));
      await repo.insertSet(set('a'));
      final logged = (await repo.getAllSets()).single;
      await repo.updateSet(logged.copyWith(
          actualReps: 6, setType: SetType.failure, effort: () => Effort.hard));
      final back = (await repo.getAllSets()).single;
      expect((back.actualReps, back.setType, back.effort, back.rpe),
          (6, SetType.failure, Effort.hard, null));
      expect(back.loggedAt, logged.loggedAt);
    });

    test('updateSet writes a time and a distance, and a hold with 0 reps', () async {
      await repo.insertSession(WorkoutSession(id: 's1', date: DateTime(2026), durationSeconds: 0));
      await repo.insertSet(set('a'));
      final logged = (await repo.getAllSets()).single;
      await repo.updateSet(logged.copyWith(
          actualReps: 0, durationSeconds: () => 75, distanceM: () => 250.5));
      final back = (await repo.getAllSets()).single;
      expect((back.actualReps, back.durationSeconds, back.distanceM), (0, 75, 250.5));
      await repo.updateSet(back.copyWith(actualReps: 8, durationSeconds: () => 0, distanceM: () => 0));
      final zeroed = (await repo.getAllSets()).single;
      expect((zeroed.actualReps, zeroed.durationSeconds, zeroed.distanceM), (8, null, null),
          reason: 'a time or distance of 0 is stored as NULL, as toMap writes it');
      await expectLater(
          repo.updateSet(back.copyWith(durationSeconds: () => null, distanceM: () => null)),
          throwsA(isA<DatabaseException>()),
          reason: 'no reps, time or distance: the metric CHECK');
    });

    test('restoreSets puts deleted entries back as they were, after the renumbering', () async {
      final start = DateTime(2026, 9, 1, 18);
      await repo.insertSession(WorkoutSession(id: 's1', date: start, durationSeconds: 0));
      SetEntry at(String id, int n) => set(id).copyWith(
          setNumber: n, loggedAt: () => start.add(Duration(minutes: n)));
      await repo.insertSet(at('a', 1));
      await repo.insertSet(at('b', 2).copyWith(rpe: () => 8, setType: SetType.failure));
      await repo.insertSet(at('c', 3));
      final active = (await row('workout_sessions', 's1'))['last_active_at'];

      // Undo of a delete: set 2 goes, set 3 moves up, then both go back.
      final b = (await repo.getAllSets()).firstWhere((s) => s.id == 'b');
      await repo.deleteSets(['b'], [at('c', 2)]);
      expect([for (final s in await repo.getAllSets()) (s.id, s.setNumber)], [('a', 1), ('c', 2)]);
      await repo.restoreSets([b], [at('c', 3)]);

      final back = await repo.getAllSets();
      expect([for (final s in back) (s.id, s.setNumber)], [('a', 1), ('b', 2), ('c', 3)]);
      final restored = back.firstWhere((s) => s.id == 'b');
      expect((restored.rpe, restored.setType, restored.loggedAt), (8, SetType.failure, b.loggedAt));
      expect((await row('workout_sessions', 's1'))['last_active_at'], active,
          reason: 'putting a set back is not activity');
    });

    test('recentSetsFor: finished, non-deleted workouts, newest first, sets in order', () async {
      Future<void> workout(String id, int day,
          {bool finished = true, bool deleted = false, List<String> exercises = const [
            'seed-bench-press',
          ]}) async {
        final date = DateTime(2026, 9, day, 18);
        await repo.insertSession(WorkoutSession(
          id: id,
          date: date,
          durationSeconds: finished ? 3600 : 0,
          finishedAt: finished ? date.add(const Duration(hours: 1)) : null,
          deletedAt: deleted ? date : null,
        ));
        for (final exerciseId in exercises) {
          // Logged out of set-number order: set 2 first, then set 1.
          for (final n in [2, 1]) {
            await repo.insertSet(SetEntry(
              id: '$id-$exerciseId-$n',
              sessionId: id,
              exerciseId: exerciseId,
              actualReps: n,
              actualWeight: day.toDouble(),
              setNumber: n,
              loggedAt: date.add(Duration(minutes: 3 - n)),
            ));
          }
        }
      }

      for (var day = 1; day <= 8; day++) {
        await workout('w$day', day);
      }
      await workout('open', 9, finished: false);
      await workout('binned', 10, deleted: true);
      await workout('squat', 11, exercises: ['seed-back-squat']);

      final recent = await repo.recentSetsFor({'seed-bench-press', 'seed-back-squat', 'seed-leg-press'});
      expect(recent.keys, unorderedEquals(['seed-bench-press', 'seed-back-squat']),
          reason: 'no history, no entry');
      final bench = recent['seed-bench-press']!;
      expect(bench.map((s) => s.sessionId).toSet().toList(), ['w8', 'w7', 'w6', 'w5', 'w4', 'w3']);
      expect(bench.take(2).map((s) => s.setNumber), [2, 1], reason: 'the order they were logged');
      expect(recent['seed-back-squat']!.map((s) => s.sessionId).toSet(), {'squat'});

      final two = await repo.recentSetsFor({'seed-bench-press'}, maxSessions: 2);
      expect(two['seed-bench-press']!.map((s) => s.id),
          ['w8-seed-bench-press-2', 'w8-seed-bench-press-1', 'w7-seed-bench-press-2', 'w7-seed-bench-press-1']);
      expect(await repo.recentSetsFor(const {}), isEmpty);
    });

    test('recentSetsFor reads through idx_set_entries_exercise_logged', () async {
      Future<String> plan(String sql, List<Object?> args) async => [
            for (final r in await db.rawQuery('EXPLAIN QUERY PLAN $sql', args)) r['detail'],
          ].join('; ');
      final sets = await plan(SessionRepository.recentSetsSql(2), ['seed-bench-press', 'a', 'b']);
      expect(sets, contains('USING INDEX idx_set_entries_exercise_logged (exercise_id=?)'),
          reason: sets);
      final workouts = await plan(SessionRepository.recentSessionsSql, ['seed-bench-press', 6]);
      // Either exercise index serves the lookup; a scan of every set would not.
      expect(workouts, contains('set_entries USING INDEX idx_set_entries_exercise'),
          reason: workouts);
      expect(workouts, isNot(contains('SCAN set_entries')), reason: workouts);
      final routine =
          await plan(SessionRepository.recentRoutineSessionsSql, ['seed-bench-press', 'r1', 1]);
      expect(routine, contains('set_entries USING INDEX idx_set_entries_exercise'), reason: routine);
      expect(routine, isNot(contains('SCAN set_entries')), reason: routine);
    });

    test('getSetsForSession reads one workout through idx_set_entries_session, in set order', () async {
      final plan = [
        for (final r in await db.rawQuery(
            'EXPLAIN QUERY PLAN SELECT * FROM set_entries WHERE session_id = ? ORDER BY set_number', ['s']))
          r['detail'],
      ].join('; ');
      expect(plan, contains('USING INDEX idx_set_entries_session (session_id=?)'), reason: plan);

      await repo.insertSession(WorkoutSession(id: 'one', date: DateTime(2026, 9, 1), durationSeconds: 0));
      await repo.insertSession(WorkoutSession(id: 'two', date: DateTime(2026, 9, 2), durationSeconds: 0));
      for (final (id, session, n) in [('b', 'one', 2), ('x', 'two', 1), ('a', 'one', 1)]) {
        await repo.insertSet(SetEntry(
            id: id, sessionId: session, exerciseId: 'seed-bench-press', actualReps: 5,
            actualWeight: 60, setNumber: n));
      }
      expect((await repo.getSetsForSession('one')).map((s) => s.id), ['a', 'b']);
      expect(await repo.getSetsForSession('none'), isEmpty);
    });

    test('recentSetsFor with a routine reads only that routine\'s workouts', () async {
      Future<void> workout(String id, int day, String? routineId) async {
        final date = DateTime(2026, 9, day, 18);
        await repo.insertSession(WorkoutSession(
          id: id,
          date: date,
          durationSeconds: 3600,
          routineId: routineId,
          finishedAt: date.add(const Duration(hours: 1)),
        ));
        await repo.insertSet(SetEntry(
            id: '$id-1',
            sessionId: id,
            exerciseId: 'seed-bench-press',
            actualReps: 5,
            actualWeight: day.toDouble(),
            setNumber: 1));
      }

      for (final id in ['heavy', 'light']) {
        await db.insert('routines', Routine(id: id, name: id, createdAt: DateTime(2026)).toMap());
      }
      await workout('h1', 1, 'heavy');
      await workout('h2', 2, 'heavy');
      await workout('l3', 3, 'light');
      await workout('f4', 4, null);

      final heavy = await repo.recentSetsFor({'seed-bench-press'}, routineId: 'heavy');
      expect(heavy['seed-bench-press']!.map((s) => s.sessionId), ['h2', 'h1']);
      final one = await repo.recentSetsFor({'seed-bench-press'}, routineId: 'heavy', maxSessions: 1);
      expect(one['seed-bench-press']!.map((s) => s.sessionId), ['h2']);
      expect(await repo.recentSetsFor({'seed-bench-press'}, routineId: 'none'), isEmpty);
      final any = await repo.recentSetsFor({'seed-bench-press'}, maxSessions: 1);
      expect(any['seed-bench-press']!.map((s) => s.sessionId), ['f4']);
    });

    test('updateTiming moves a workout, its end and its sets together', () async {
      final start = DateTime(2026, 9, 1, 18);
      await repo.insertSession(WorkoutSession(id: 's1', date: start, durationSeconds: 0));
      await withClock(Clock.fixed(start.add(const Duration(minutes: 5))),
          () => repo.insertSet(set('a')));
      await repo.finishSession('s1', 3000, start.add(const Duration(minutes: 50)));
      await repo.insertSession(
          WorkoutSession(id: 'open', date: start, durationSeconds: 0));

      final moved = start.subtract(const Duration(days: 1));
      await repo.updateTiming('s1', start: moved, durationSeconds: 3600);
      final s = (await repo.getSessions()).firstWhere((s) => s.id == 's1');
      expect(s.date, moved);
      expect(s.durationSeconds, 3600);
      expect(s.finishedAt, moved.add(const Duration(hours: 1)));
      expect(s.lastActiveAt, moved.add(const Duration(minutes: 50)));
      expect((await repo.getAllSets()).single.loggedAt, moved.add(const Duration(minutes: 5)));

      await repo.updateTiming('s1', durationSeconds: 1800);
      expect((await repo.getSessions()).firstWhere((s) => s.id == 's1').finishedAt,
          moved.add(const Duration(minutes: 30)), reason: 'the start stays');

      await repo.updateTiming('open', durationSeconds: 60);
      expect((await repo.getSessions()).firstWhere((s) => s.id == 'open').finishedAt, isNull,
          reason: 'an unfinished workout stays unfinished');
      await repo.updateTiming('missing', start: moved);
      expect(() => repo.updateTiming('s1', durationSeconds: -1), throwsArgumentError);
    });
  });

  test('every v4 field round-trips through the database', () async {
    final exercise = Exercise(
      id: 'custom-1',
      name: 'Landmine Press',
      muscleGroup: MuscleGroups.shoulders,
      equipmentType: 'Barbell',
      level: 'intermediate',
      mechanic: 'compound',
      category: 'strength',
      isCustom: true,
      archivedAt: DateTime(2026, 9, 3),
      weightStepKg: 1.25,
    );
    await ExerciseRepository(db).insert(exercise);
    final ex = (await ExerciseRepository(db).getAll()).firstWhere((e) => e.id == 'custom-1');
    expect(ex.toMap(), exercise.toMap());

    final program = Program(
        id: 'p', templateId: 'b1', name: 'Starter', startedAt: DateTime(2026, 9),
        archivedAt: DateTime(2026, 10));
    await db.insert('programs', program.toMap());
    expect(Program.fromMap(await row('programs', 'p')).toMap(), program.toMap());

    final r = routine.copyWith(programId: () => 'p', programDay: () => 2);
    await RoutineRepository(db).save(r, [fullItem('a')]);
    final back = (await RoutineRepository(db).getAll()).single;
    expect((back.programId, back.programDay, back.position), ('p', 2, 0));
    final it = (await RoutineRepository(db).getItems('r1')).single;
    expect(it.toMap(), fullItem('a').toMap());
    expect(it.rest.afterWorkingSet(2), 180);

    final session = WorkoutSession(
      id: 's1',
      date: DateTime(2026, 9, 1, 18),
      durationSeconds: 0,
      routineId: 'r1',
      name: 'Push',
      pausedAt: DateTime(2026, 9, 1, 18, 30),
      pausedSeconds: 90,
      lastActiveAt: DateTime(2026, 9, 1, 18, 29),
      deletedAt: DateTime(2026, 9, 2),
    );
    final sessions = SessionRepository(db);
    await sessions.insertSession(session);
    // Deleted (it has a deleted_at), so it reads back from Recently deleted.
    expect((await sessions.getDeletedSessions()).single.toMap(), session.toMap());

    final entry = SetEntry(
      id: 'e1',
      sessionId: 's1',
      exerciseId: 'custom-1',
      actualReps: 8,
      actualWeight: 40,
      setNumber: 1,
      setType: SetType.warmup,
      effort: Effort.easy,
      loggedAt: DateTime(2026, 9, 1, 18, 5),
      occurrence: 1,
    );
    await sessions.insertSet(entry);
    expect((await sessions.getAllSets()).single.toMap(), entry.toMap());
  });

  test('every v6 field round-trips through the database', () async {
    final hold = Exercise(
      id: 'custom-hold',
      name: 'Weighted Plank',
      muscleGroup: MuscleGroups.core,
      equipmentType: 'Bodyweight',
      isCustom: true,
      tracking: ExerciseTracking.duration,
      bodyweightFactor: 0.7,
      loadCount: 2,
      primaryMuscles: const ['abdominals'],
      secondaryMuscles: const ['lower back', 'shoulders'],
      unitOverride: WeightUnit.lb,
    );
    final exercises = ExerciseRepository(db);
    await exercises.insert(hold);
    final ex = (await exercises.getAll()).firstWhere((e) => e.id == hold.id);
    expect(ex.toMap(), hold.toMap());
    expect((await row('exercises', hold.id))['primary_muscles'], '["abdominals"]');

    await RoutineRepository(db).save(routine, [fullItem('a')]);
    final it = (await RoutineRepository(db).getItems('r1')).single;
    expect(it.toMap(), fullItem('a').toMap());
    expect((it.setPlan!.forSet(4)!.repsLabel, it.trainingMaxKg), ('6+', 120.0));

    final sessions = SessionRepository(db);
    await sessions.insertSession(WorkoutSession(id: 's1', date: DateTime(2026, 9, 1), durationSeconds: 0));
    final entry = SetEntry(
      id: 'e1',
      sessionId: 's1',
      exerciseId: hold.id,
      actualReps: 0,
      actualWeight: 10,
      setNumber: 1,
      durationSeconds: 60,
      distanceM: 12.5,
      loggedAt: DateTime(2026, 9, 1, 18, 5),
    );
    await sessions.insertSet(entry);
    expect((await sessions.getAllSets()).single.toMap(), entry.toMap());
  });

  test('ExerciseRepository writes the lifter\'s load count and unit, and a custom tracking', () async {
    final exercises = ExerciseRepository(db);
    await exercises.setLoadCount('seed-bicep-curl', 2);
    await exercises.setUnitOverride('seed-chest-press-machine', WeightUnit.lb);
    final byId = {for (final e in await exercises.getAll()) e.id: e};
    expect(byId['seed-bicep-curl']!.loadCount, 2, reason: 'library rows too');
    expect(byId['seed-chest-press-machine']!.unitOverride, WeightUnit.lb);
    await exercises.setUnitOverride('seed-chest-press-machine', null);
    expect((await row('exercises', 'seed-chest-press-machine'))['unit_override'], isNull);
    expect(() => exercises.setLoadCount('seed-bicep-curl', 3), throwsArgumentError);

    await exercises.insert(const Exercise(id: 'mine', name: 'Hang', muscleGroup: MuscleGroups.back,
        equipmentType: 'Bodyweight', isCustom: true));
    await exercises.updateCustom('mine', name: 'Dead Hang', muscleGroup: MuscleGroups.back,
        equipmentType: 'Bodyweight', tracking: ExerciseTracking.duration, bodyweightFactor: 1);
    expect(((await row('exercises', 'mine'))['tracking'], (await row('exercises', 'mine'))['bodyweight_factor']),
        ('duration', 1.0));
    await exercises.updateCustom('mine', name: 'Dead Hang', muscleGroup: MuscleGroups.back,
        equipmentType: 'Bodyweight');
    expect((await row('exercises', 'mine'))['tracking'], 'duration', reason: 'not given: kept');
    await exercises.updateCustom('seed-back-squat', name: 'Squat', muscleGroup: MuscleGroups.legs,
        equipmentType: 'Barbell', tracking: ExerciseTracking.cardio);
    expect((await row('exercises', 'seed-back-squat'))['tracking'], 'weightReps',
        reason: 'library rows belong to the asset');
    expect(
        () => exercises.updateCustom('mine', name: 'Dead Hang', muscleGroup: MuscleGroups.back,
            equipmentType: 'Bodyweight', bodyweightFactor: 1.5),
        throwsArgumentError);
  });

  test("every enum value the models write is one the schema's CHECKs accept", () async {
    final sessions = SessionRepository(db);
    await sessions.insertSession(WorkoutSession(id: 's1', date: DateTime(2026), durationSeconds: 0));
    var n = 0;
    for (final type in SetType.values) {
      for (final effort in [null, ...Effort.values]) {
        await sessions.insertSet(SetEntry(
          id: 'e${n++}', sessionId: 's1', exerciseId: 'seed-bench-press', actualReps: 5,
          actualWeight: 60, setNumber: n, setType: type, effort: effort));
      }
    }
    await RoutineRepository(db).save(routine, [
      for (final (i, rule) in [null, ...ProgressionRule.values].indexed)
        item('i$i', 'seed-bench-press', i).copyWith(progression: () => rule),
    ]);
    expect(await RoutineRepository(db).getItems('r1'), hasLength(ProgressionRule.values.length + 1));
    // The library's vocabularies, which `LibrarySeed.parse` filters by.
    for (final level in [null, ...Exercise.levels]) {
      for (final mechanic in [null, ...Exercise.mechanics]) {
        await ExerciseRepository(db).insert(Exercise(
            id: 'x-$level-$mechanic', name: 'Row', muscleGroup: MuscleGroups.back,
            equipmentType: 'Cable', level: level, mechanic: mechanic));
      }
    }
    // v6: tracking, load count, unit and measurement kinds.
    for (final tracking in ExerciseTracking.values) {
      for (final load in Exercise.loadCounts) {
        for (final unit in [null, ...WeightUnit.values]) {
          await ExerciseRepository(db).insert(Exercise(
              id: 't-${tracking.name}-$load-$unit', name: 'Row', muscleGroup: MuscleGroups.back,
              equipmentType: 'Cable', tracking: tracking, loadCount: load, unitOverride: unit,
              bodyweightFactor: 1));
        }
      }
    }
    final body = BodyMeasurementRepository(db);
    for (final kind in MeasurementKind.values) {
      await body.insert(BodyMeasurement(
          id: kind.name, kind: kind, value: 50, measuredAt: DateTime(2026)));
    }
    expect(await body.list(), hasLength(MeasurementKind.values.length));
  });

  test('a malformed set_rest_seconds reads as no overrides and never throws', () async {
    final routines = RoutineRepository(db);
    await routines.save(routine, [item('i1', 'seed-bench-press', 0)]);
    for (final raw in ['[1,', 'abc', '["x",2000]', '{"a":1}', '[null,180.5,-5]']) {
      await db.update('routine_exercises', {'set_rest_seconds': raw},
          where: 'id = ?', whereArgs: ['i1']);
      final it = (await routines.getItems('r1')).single;
      expect(it.setRestOverrides, isEmpty, reason: raw);
      expect(it.rest.afterWorkingSet(2), it.restSeconds, reason: raw);
    }
  });
}
