import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:workout_tracker/db/database_helper.dart';
import 'package:workout_tracker/db/repositories/exercise_repository.dart';
import 'package:workout_tracker/models/exercise.dart';
import 'package:workout_tracker/models/routine.dart';
import 'package:workout_tracker/models/routine_exercise.dart';
import 'package:workout_tracker/models/set_entry.dart';
import 'package:workout_tracker/models/set_type.dart';
import 'package:workout_tracker/models/workout_session.dart';
import 'package:workout_tracker/services/prefill_policy.dart';
import 'package:workout_tracker/services/previous_performance.dart';
import 'package:workout_tracker/services/routine_change_set.dart';
import 'package:workout_tracker/state/active_session_controller.dart';
import 'package:workout_tracker/state/session_layout_store.dart';

import '../support/harness.dart' show FlakySessionRepository;

/// The card's ⋮ menu in the controller (H10, H11): reorder, remove an
/// exercise with its sets, warm-up rows, an exercise added below another,
/// and the tables kept in prefs so a workout reopened comes back as it was
/// left.
void main() {
  sqfliteFfiInit();

  late DatabaseHelper helper;
  late FlakySessionRepository repo;
  late Map<String, Exercise> library;
  late SessionLayoutStore layouts;
  final routine = Routine(id: 'r1', name: 'Legs', createdAt: DateTime(2026));
  const squat = RoutineExercise(
      id: 'i1', routineId: 'r1', exerciseId: 'seed-back-squat', targetSets: 3, targetReps: 5,
      targetWeight: 100, orderInRoutine: 0, restSeconds: 150);
  const press = RoutineExercise(
      id: 'i2', routineId: 'r1', exerciseId: 'seed-leg-press', targetSets: 2, targetReps: 10,
      targetWeight: 160, orderInRoutine: 1, restSeconds: 90);
  const curl = RoutineExercise(
      id: 'i3', routineId: 'r1', exerciseId: 'seed-bicep-curl', targetSets: 2, targetReps: 12,
      targetWeight: 12, orderInRoutine: 2, restSeconds: 60);

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    layouts = SessionLayoutStore(await SharedPreferences.getInstance());
    helper = await DatabaseHelper.open(factory: databaseFactoryFfi, path: inMemoryDatabasePath);
    repo = FlakySessionRepository(helper.db);
    library = {for (final e in await ExerciseRepository(helper.db).getAll()) e.id: e};
    await helper.db.insert('routines', routine.toMap());
  });

  tearDown(() => helper.close());

  Future<ActiveSessionController> start({List<RoutineExercise> items = const [squat, press, curl]}) =>
      ActiveSessionController.start(
        repo: repo,
        routine: routine,
        items: items,
        library: library,
        layouts: layouts,
      );

  /// The workout as `resumeWorkout` rebuilds it after the app was closed:
  /// from the database and the tables kept in prefs.
  Future<ActiveSessionController> reopen(ActiveSessionController c) async {
    await c.idle;
    final id = c.session.id;
    return ActiveSessionController.resume(
      repo: repo,
      session: (await repo.getSession(id))!,
      sets: [for (final s in await repo.getAllSets()) if (s.sessionId == id) s],
      routine: routine,
      items: const [squat, press, curl],
      library: library,
      layout: layouts.load(id),
      layouts: layouts,
    );
  }

  List<String> order(ActiveSessionController c) => [for (final e in c.exercises) e.exercise.id];

  SetRowKey row(int n) => (setNumber: n, side: null);

  test('a reordered workout keeps its order, and a closed app brings it back', () async {
    final c = await start();
    c.moveExercise(2, 0);
    expect(order(c), ['seed-bicep-curl', 'seed-back-squat', 'seed-leg-press']);
    expect(c.finalPlan.exercises.map((e) => e.exerciseId), order(c), reason: 'the summary gets it');
    expect(await c.logRow(c.exercises.first, row(1))!.saved, isNull);

    final back = await reopen(c);
    expect(order(back), ['seed-bicep-curl', 'seed-back-squat', 'seed-leg-press']);
    expect(back.exercises.first.sets, hasLength(1));
  });

  test('rows, rest and exercises added or removed come back as they were left', () async {
    final c = await start();
    final sq = c.exercises.first;
    c
      ..addSet(sq)
      ..setRest(sq, 200);
    await c.setSetType(sq, 1, SetType.warmup);
    expect(await c.removeExercise(c.exercises[1]), isNull, reason: 'the leg press, nothing logged');
    c.addExercise(library['seed-bench-press']!, after: sq);
    expect(order(c), ['seed-back-squat', 'seed-bench-press', 'seed-bicep-curl']);

    final back = await reopen(c);
    expect(order(back), ['seed-back-squat', 'seed-bench-press', 'seed-bicep-curl'],
        reason: 'the bench press has no sets yet; the leg press stays out');
    final squatBack = back.exercises.first;
    expect(squatBack.plan, [SetType.warmup, SetType.normal, SetType.normal, SetType.normal]);
    expect(squatBack.restSeconds, 200);
    expect(back.exercises[1].target, isNull);
  });

  test('finishing or discarding forgets the tables', () async {
    final c = await start();
    c.moveExercise(0, 2);
    await c.idle;
    expect(layouts.load(c.session.id), isNotNull);
    expect(await c.logRow(c.exercises.first, row(1))!.saved, isNull);
    expect(await c.finish(), isTrue);
    await Future<void>.delayed(Duration.zero);
    expect(layouts.load(c.session.id), isNull);

    final d = await start();
    d.addSet(d.exercises.first);
    await d.idle;
    await d.discard();
    await Future<void>.delayed(Duration.zero);
    expect(layouts.load(d.session.id), isNull);
  });

  test('Remove exercise deletes its sets; a failed delete puts it back', () async {
    final c = await start();
    final sq = c.exercises.first;
    expect(await c.logRow(sq, row(1))!.saved, isNull);
    expect(await c.logRow(sq, row(2))!.saved, isNull);

    repo.failDeleteSets = true;
    expect(await c.removeExercise(sq), isNotNull);
    expect(order(c).first, 'seed-back-squat', reason: 'back in its place');
    expect(await repo.getAllSets(), hasLength(2));

    repo.failDeleteSets = false;
    expect(await c.removeExercise(sq), isNull);
    expect(order(c), ['seed-leg-press', 'seed-bicep-curl']);
    expect(await repo.getAllSets(), isEmpty);
    expect(c.lastLogged, isNull);
    expect(c.focusedExercise!.exercise.id, 'seed-leg-press');
  });

  group('Undo of Remove exercise (UX round 1)', () {
    test('puts it back exactly: its place, its table, its sets with their ids and log order; '
        'nothing is deleted until its Undo has gone (UX round 1 review)', () async {
      final c = await start();
      final sq = c.exercises.first;
      final pr = c.exercises[1];
      expect(await c.logRow(sq, row(1))!.saved, isNull);
      expect(await c.logRow(pr, row(1))!.saved, isNull);
      expect(await c.logRow(sq, row(2))!.saved, isNull);
      c.updateDraft(sq, reps: 3, row: row(3));
      final stored = [for (final s in await repo.getAllSets()) s.toMap()];
      final plan = sq.plan.toList();

      final removed = c.takeOutExercise(sq)!;
      expect(removed.index, 0);
      expect(removed.loggedSets, 2);
      await c.idle;
      expect(order(c), ['seed-leg-press', 'seed-bicep-curl']);
      expect(await repo.getAllSets(), hasLength(3), reason: 'its sets wait for the Undo to go');
      expect(c.lastLogged!.entry.exerciseId, 'seed-leg-press');
      expect(c.totalSets, 1, reason: 'out of the workout meanwhile');

      expect(await c.restoreExercise(removed), isNull);
      expect(order(c), ['seed-back-squat', 'seed-leg-press', 'seed-bicep-curl'], reason: 'its place');
      expect(identical(c.exercises.first, sq), isTrue);
      expect(sq.plan, plan);
      expect(sq.editOf(row(3)), (reps: 3, weightKg: 100.0, seconds: 0, metres: 0.0), reason: 'a value set on a row stays');
      expect([for (final s in await repo.getAllSets()) s.toMap()], unorderedEquals(stored),
          reason: 'every set as it was, never deleted, never written again');
      expect(c.lastLogged!.entry.id, sq.sets.last.id, reason: 'logged last, as before');
      expect(await c.restoreExercise(removed), isNull, reason: 'a second Undo changes nothing');
      expect(order(c), hasLength(3));
      expect(await c.commitRemoval(removed), isNull, reason: 'put back: nothing to delete');
      expect(await repo.getAllSets(), hasLength(3));
    });

    test('its Undo gone, the sets are deleted; a failed delete puts it back by itself', () async {
      final c = await start();
      final sq = c.exercises.first;
      expect(await c.logRow(sq, row(1))!.saved, isNull);

      repo.failDeleteSets = true;
      final failed = c.takeOutExercise(sq)!;
      expect(await c.commitRemoval(failed), contains("Couldn't remove Back Squat"));
      expect(order(c).first, 'seed-back-squat', reason: 'back, as the database has it');
      expect(await c.restoreExercise(failed), isNull);
      expect(order(c), hasLength(3), reason: 'not twice');

      repo.failDeleteSets = false;
      final removed = c.takeOutExercise(sq)!;
      expect(await c.commitRemoval(removed), isNull);
      expect(await repo.getAllSets(), isEmpty);
      expect(await c.commitRemoval(removed), isNull, reason: 'once');
      expect(await c.restoreExercise(removed), isNull, reason: 'gone for good: Undo does nothing');
      expect(order(c), ['seed-leg-press', 'seed-bicep-curl']);
    });

    test('one added again since stays beside it: the same exercise twice, each on its own card (P7)',
        () async {
      final c = await start();
      final sq = c.exercises.first;
      expect(await c.logRow(sq, row(1))!.saved, isNull);
      final removed = c.takeOutExercise(sq)!;
      final added = c.addExercise(library['seed-back-squat']!);
      expect(added.occurrence, 1, reason: 'the card taken out keeps its own while its Undo is up');
      expect(order(c), ['seed-leg-press', 'seed-bicep-curl', 'seed-back-squat']);
      expect(await c.logRow(added, row(1))!.saved, isNull);
      expect(await c.restoreExercise(removed), isNull);
      expect(order(c), ['seed-back-squat', 'seed-leg-press', 'seed-bicep-curl', 'seed-back-squat']);
      expect(identical(c.exercises.first, sq), isTrue, reason: 'with its logged set');
      expect([for (final e in c.exercises) if (e.exercise.id == 'seed-back-squat') (e.occurrence, e.sets.length)],
          [(0, 1), (1, 1)]);
    });

    test('the finish saves none of its sets, its Undo still up', () async {
      final c = await start();
      final sq = c.exercises.first;
      final pr = c.exercises[1];
      expect(await c.logRow(sq, row(1))!.saved, isNull);
      expect(await c.logRow(pr, row(1))!.saved, isNull);
      c.takeOutExercise(sq);
      expect(await c.finish(), isTrue);
      expect((await repo.getAllSets()).map((s) => s.exerciseId), ['seed-leg-press']);
    });

    test('the focus comes back with it while it has a row to do', () async {
      final c = await start();
      final pr = c.exercises[1];
      c.focusRow(pr, row(1));
      final removed = c.takeOutExercise(pr)!;
      expect(c.focusedExercise!.exercise.id, isNot('seed-leg-press'));
      await c.restoreExercise(removed);
      expect(identical(c.focusedExercise, pr), isTrue);
    });
  });

  test('Add warm-up sets puts the 40 / 60 / 80% ramp at the top, then is spent', () async {
    final c = await start();
    final sq = c.exercises.first;
    c.focusRow(sq, row(2));
    c.updateDraft(sq, reps: 4);
    expect(c.canAddWarmups(sq), isTrue);

    c.addWarmups(sq);
    expect(sq.plan, [SetType.warmup, SetType.warmup, SetType.warmup, ...List.filled(3, SetType.normal)]);
    expect([for (var n = 1; n <= 3; n++) c.rowValues(sq, row(n)).weightKg], [40.0, 60.0, 80.0]);
    expect(c.rowValues(sq, row(1)).source, PrefillSource.warmupRamp);
    expect(c.currentRowOf(sq), row(1), reason: 'the first warm-up is up');
    expect(sq.editOf(row(5)), (reps: 4, weightKg: 100.0, seconds: 0, metres: 0.0), reason: 'values set on a row move with it');
    expect(c.canAddWarmups(sq), isFalse);

    // Not once sets are logged: the ramp comes first.
    final pr = c.exercises[1];
    expect(await c.logRow(pr, row(1))!.saved, isNull);
    expect(c.canAddWarmups(pr), isFalse);
  });

  test('an order change is offered to the routine, and applied keeps every id', () async {
    final c = await start();
    for (final e in c.exercises) {
      expect(await c.logRow(e, row(1))!.saved, isNull);
    }
    c.moveExercise(2, 0);
    c.addExercise(library['seed-bench-press']!, after: c.exercises.first);
    expect(await c.logRow(c.exercises[1], row(1))!.saved, isNull);
    final sets = await repo.getAllSets();
    final changes = RoutineChangeSet.compute(
      routine: routine,
      items: const [squat, press, curl],
      sets: sets,
      plan: c.finalPlan,
      restFor: (_) => 90,
      newId: () => 'new',
    );
    final reorder = changes.changes.where((ch) => ch.kind == RoutineChangeKind.order).single;
    expect(reorder.explicit, isTrue);
    expect(reorder.order, ['seed-bicep-curl', 'seed-bench-press', 'seed-back-squat', 'seed-leg-press']);
    expect(changes.defaultSelection, contains(reorder.id));

    final applied = changes.apply(const [squat, press, curl], changes.defaultSelection)
      ..sort((a, b) => a.orderInRoutine.compareTo(b.orderInRoutine));
    expect([for (final i in applied) (i.id, i.orderInRoutine)],
        [('i3', 0), ('new', 1), ('i1', 2), ('i2', 3)]);

    // Unticked, the routine keeps its order and the bench press goes last.
    final kept = changes.apply(const [squat, press, curl], changes.defaultSelection..remove(reorder.id))
      ..sort((a, b) => a.orderInRoutine.compareTo(b.orderInRoutine));
    expect([for (final i in kept) i.id], ['i1', 'i2', 'i3', 'new']);
  });

  test('the same order, with an added exercise at the end, is no order change', () async {
    final c = await start();
    c.addExercise(library['seed-bench-press']!);
    for (final e in c.exercises) {
      expect(await c.logRow(e, row(1))!.saved, isNull);
    }
    final changes = RoutineChangeSet.compute(
      routine: routine,
      items: const [squat, press, curl],
      sets: await repo.getAllSets(),
      plan: c.finalPlan,
      restFor: (_) => 90,
    );
    expect(changes.changes.map((ch) => ch.kind), isNot(contains(RoutineChangeKind.order)));
  });

  test('switching to routine targets mid-workout re-fills the rows not logged', () async {
    final c = await ActiveSessionController.start(
      repo: repo,
      routine: routine,
      items: const [squat],
      library: library,
      previous: await _lastTimeAt(repo, 120),
    );
    final sq = c.exercises.single;
    expect(c.rowValues(sq, row(1)).weightKg, 120, reason: 'last time');
    c.prefillFrom = PrefillFrom.routineTarget;
    expect(c.rowValues(sq, row(1)).weightKg, 100, reason: 'the target');
    expect(c.draftOf(sq).weightKg, 100, reason: 'the dock too');
  });
}

/// "Last time" for the squat: one finished workout at [kg] × 5.
Future<PreviousPerformance> _lastTimeAt(FlakySessionRepository repo, double kg) async {
  final date = DateTime(2026, 9, 1, 18);
  await repo.insertSession(WorkoutSession(
    id: 'past',
    date: date,
    durationSeconds: 3600,
    routineId: 'r1',
    finishedAt: date.add(const Duration(hours: 1)),
  ));
  await repo.insertSet(SetEntry(
    id: 'past-1',
    sessionId: 'past',
    exerciseId: 'seed-back-squat',
    actualReps: 5,
    actualWeight: kg,
    setNumber: 1,
    loggedAt: date,
  ));
  return PreviousPerformance.load(repo, exerciseIds: {'seed-back-squat'}, routineId: 'r1');
}
