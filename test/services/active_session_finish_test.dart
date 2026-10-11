import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:workout_tracker/db/database_helper.dart';
import 'package:workout_tracker/db/repositories/exercise_repository.dart';
import 'package:workout_tracker/db/repositories/session_repository.dart';
import 'package:workout_tracker/models/exercise.dart';
import 'package:workout_tracker/models/routine.dart';
import 'package:workout_tracker/models/routine_exercise.dart';
import 'package:workout_tracker/models/set_entry.dart';
import 'package:workout_tracker/models/set_type.dart';
import 'package:workout_tracker/models/workout_session.dart';
import 'package:workout_tracker/services/previous_performance.dart';
import 'package:workout_tracker/services/routine_change_set.dart';
import 'package:workout_tracker/state/active_session_controller.dart';

/// What the controller hands the finish: the planned sets not logged (the
/// finish dialog) and its tables at the finish (the summary's change set),
/// plus starting a repeat of a past workout.
void main() {
  sqfliteFfiInit();

  late DatabaseHelper helper;
  late SessionRepository repo;
  late Map<String, Exercise> library;
  final routine = Routine(id: 'r1', name: 'Legs', createdAt: DateTime(2026));
  const squat = RoutineExercise(
      id: 'i1', routineId: 'r1', exerciseId: 'seed-back-squat', targetSets: 3, targetReps: 5,
      targetWeight: 100, orderInRoutine: 0, restSeconds: 150, warmupSets: 1);
  const lunge = RoutineExercise(
      id: 'i2', routineId: 'r1', exerciseId: 'seed-leg-press', targetSets: 2, targetReps: 10,
      targetWeight: 80, orderInRoutine: 1);

  setUp(() async {
    helper = await DatabaseHelper.open(factory: databaseFactoryFfi, path: inMemoryDatabasePath);
    repo = SessionRepository(helper.db);
    library = {for (final e in await ExerciseRepository(helper.db).getAll()) e.id: e};
    // The leg press done one side at a time.
    library['seed-leg-press'] = library['seed-leg-press']!.copyWith(isUnilateral: true);
    await helper.db.insert('routines', routine.toMap());
  });

  tearDown(() => helper.close());

  /// Logs [n] ([side]) of [e] and waits for it to be stored.
  Future<void> log(ActiveSessionController c, SessionExercise e, int n, [Side? side]) async {
    expect(await c.logRow(e, (setNumber: n, side: side))!.saved, isNull);
  }

  Future<ActiveSessionController> start() => ActiveSessionController.start(
        repo: repo,
        routine: routine,
        items: const [squat, lunge],
        library: library,
      );

  test('planned sets not logged: working rows of exercises with a target, a side pair once both are done',
      () async {
    final c = await start();
    final s = c.exercises.first;
    final p = c.exercises.last;
    expect(c.plannedSetsNotLogged, 5, reason: '3 squat + 2 leg press; the warm-up is not counted');

    await log(c, s, 1); // the warm-up
    await log(c, s, 2);
    expect(c.plannedSetsNotLogged, 4);

    await log(c, p, 1, Side.left);
    expect(c.plannedSetsNotLogged, 4, reason: 'one side is half a set');
    await log(c, p, 1, Side.right);
    expect(c.plannedSetsNotLogged, 3);

    // A row taken out no longer counts; one added does.
    c.removeSet(s, 4);
    expect(c.plannedSetsNotLogged, 2);
    c.addSet(s);
    expect(c.plannedSetsNotLogged, 3);
    // A freeform exercise added mid-workout plans nothing.
    c.addExercise(library['seed-bicep-curl']!);
    expect(c.plannedSetsNotLogged, 3);
    await c.idle;
  });

  test("the final plan: each exercise's rows, rest and routine item, as the lifter left them", () async {
    final c = await start();
    final s = c.exercises.first;
    c.addSet(s);
    await c.setSetType(s, 2, SetType.failure);
    c.setRest(s, 180);
    c.addExercise(library['seed-bicep-curl']!);
    final plan = c.finalPlan;
    expect(plan.exercises.map((e) => (e.exerciseId, e.itemId)),
        [('seed-back-squat', 'i1'), ('seed-leg-press', 'i2'), ('seed-bicep-curl', null)]);
    final squatRows = plan.forItem('i1')!;
    expect(squatRows.rows, [SetType.warmup, SetType.failure, SetType.normal, SetType.normal, SetType.normal]);
    expect((squatRows.workingRows, squatRows.warmupRows, squatRows.restSeconds), (4, 1, 180));
    expect(plan.forExercise('seed-bicep-curl')!.rows, hasLength(3), reason: 'the three stand-in rows');

    // What the summary makes of it.
    final changes = RoutineChangeSet.compute(
      routine: routine,
      items: const [squat, lunge],
      sets: [
        for (var n = 1; n <= 2; n++)
          SetEntry(
              id: 's$n', sessionId: c.session.id, exerciseId: 'seed-back-squat', actualReps: 5,
              actualWeight: 100, setNumber: n, setType: n == 1 ? SetType.warmup : SetType.failure),
      ],
      plan: plan,
      restFor: (_) => 90,
    );
    expect(changes.changes.map((ch) => (ch.kind, ch.from, ch.to)), [
      (RoutineChangeKind.setCount, 3, 4),
      (RoutineChangeKind.rest, 150, 180),
    ]);
    expect(changes.skipped.single.id, 'i2');
    await c.idle;
  });

  test('a repeat starts its exercises with no target, each repeating its sets last time', () async {
    final past = DateTime(2026, 9, 28, 18);
    final sets = [
      for (var n = 1; n <= 3; n++)
        SetEntry(
          id: 'p$n',
          sessionId: 'past',
          exerciseId: 'seed-back-squat',
          actualReps: 5,
          actualWeight: n == 1 ? 60 : 110,
          setNumber: n,
          setType: n == 1 ? SetType.warmup : (n == 3 ? SetType.drop : SetType.normal),
          loggedAt: past,
        ),
    ];
    final c = await ActiveSessionController.start(
      repo: repo,
      freeExercises: const ['seed-back-squat', 'seed-back-squat', 'gone'],
      title: 'Legs',
      library: library,
      previous: PreviousPerformance(routine: {'seed-back-squat': sets}),
    );
    expect(c.title, 'Legs');
    expect(c.isFreeform, isTrue);
    expect((await repo.getSession(c.session.id))!.name, 'Legs');
    // An id twice is the same exercise twice (P7): two cards, the second
    // with no last time of its own (the past workout had one card).
    expect([for (final e in c.exercises) e.occurrence], [0, 1]);
    final squat = c.exercises.first;
    expect(squat.plan, [SetType.warmup, SetType.normal, SetType.drop]);
    expect(squat.target, isNull);
    expect(c.exercises.last.previous, isNull);
    expect(c.exercises.last.plan, List.filled(SessionExercise.fallbackSets, SetType.normal));
    expect(c.plannedSetsNotLogged, 0, reason: 'nothing planned by a routine');
    final first = c.draftOf(squat);
    expect((first.reps, first.weightKg), (5, 60.0));
  });

  test('resuming a workout keeps its name as the title', () async {
    final session = WorkoutSession(id: 'open', date: DateTime(2026, 10, 1, 18), durationSeconds: 0, name: 'Legs');
    await repo.insertSession(session);
    final c = ActiveSessionController.resume(
      repo: repo,
      session: session,
      sets: const [
        SetEntry(id: 'a', sessionId: 'open', exerciseId: 'seed-back-squat', actualReps: 5, actualWeight: 100,
            setNumber: 1),
      ],
      library: library,
    );
    expect(c.title, 'Legs');
  });
}
