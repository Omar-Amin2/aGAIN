// "Replace exercise" in the workout's controller (hevy-reference H10,
// roadmap §4.9): before set 1 the new exercise takes over the card (the
// item's targets, its rest plan and rows, filled in again for it); after
// sets the card keeps them and closes, and the new exercise goes in below
// with the working sets left. Both are kept in `session.order` and come back
// on a resume.
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:workout_tracker/db/database_helper.dart';
import 'package:workout_tracker/db/repositories/exercise_repository.dart';
import 'package:workout_tracker/models/exercise.dart';
import 'package:workout_tracker/models/experience_level.dart';
import 'package:workout_tracker/models/routine.dart';
import 'package:workout_tracker/models/routine_exercise.dart';
import 'package:workout_tracker/models/set_entry.dart';
import 'package:workout_tracker/models/set_type.dart';
import 'package:workout_tracker/models/workout_session.dart';
import 'package:workout_tracker/services/pr_service.dart';
import 'package:workout_tracker/services/previous_performance.dart';
import 'package:workout_tracker/services/progression_service.dart';
import 'package:workout_tracker/services/routine_change_set.dart';
import 'package:workout_tracker/services/session_planner.dart';
import 'package:workout_tracker/state/active_session_controller.dart';
import 'package:workout_tracker/state/rest_store.dart';
import 'package:workout_tracker/state/session_layout_store.dart';
import 'package:workout_tracker/state/training_defaults.dart';

import '../support/harness.dart' show FlakySessionRepository;

/// Lets the reads after a switch (last time, records, the plan) land.
Future<void> settle() => Future<void>.delayed(const Duration(milliseconds: 60));

void main() {
  sqfliteFfiInit();

  late DatabaseHelper helper;
  late FlakySessionRepository repo;
  late Map<String, Exercise> library;
  late SessionLayoutStore layouts;
  late RestStore rests;
  final routine = Routine(id: 'r1', name: 'Legs', createdAt: DateTime(2026));

  /// Leg Press 3 × 10–12 at 160 kg, rest 2:30 with set 2 at 3:00.
  const press = RoutineExercise(
    id: 'i-press',
    routineId: 'r1',
    exerciseId: 'seed-leg-press',
    targetSets: 3,
    targetReps: 10,
    targetRepsMax: 12,
    targetWeight: 160,
    orderInRoutine: 0,
    restSeconds: 150,
    setRestOverrides: [null, 180],
    progression: ProgressionRule.doubleProgression,
  );

  /// Bench Press 3 × 5 at 80 kg.
  const bench = RoutineExercise(
    id: 'i-bench',
    routineId: 'r1',
    exerciseId: 'seed-bench-press',
    targetSets: 3,
    targetReps: 5,
    targetWeight: 80,
    orderInRoutine: 1,
    restSeconds: 120,
  );

  const items = [press, bench];

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    layouts = SessionLayoutStore(prefs);
    rests = RestStore(prefs);
    helper = await DatabaseHelper.open(factory: databaseFactoryFfi, path: inMemoryDatabasePath);
    repo = FlakySessionRepository(helper.db);
    library = {for (final e in await ExerciseRepository(helper.db).getAll()) e.id: e};
    await helper.db.insert('routines', routine.toMap());
  });

  tearDown(() async {
    // The reads a switch starts land before the database goes.
    await settle();
    await helper.close();
  });

  var workouts = 0;

  /// A finished workout three days ago: [exercise] at [kg] × each of [reps].
  Future<void> finished(String exercise, double kg, List<int> reps) async {
    final date = DateTime.now().subtract(const Duration(days: 3));
    final id = 'past-${workouts++}';
    await repo.insertSession(WorkoutSession(
      id: id,
      date: date,
      durationSeconds: 3600,
      finishedAt: date.add(const Duration(hours: 1)),
    ));
    for (final (i, r) in reps.indexed) {
      await repo.insertSet(SetEntry(
        id: '$id-$i',
        sessionId: id,
        exerciseId: exercise,
        actualReps: r,
        actualWeight: kg,
        setNumber: i + 1,
        loggedAt: date.add(Duration(minutes: i * 3)),
      ));
    }
  }

  PreviousLookup lookup() => (ids) => PreviousPerformance.load(repo, exerciseIds: ids, routineId: routine.id);
  PrLookup lookupRecords() => (ids) => PrBaseline.load(repo, exerciseIds: ids);
  PlanLookup lookupPlans(ProgressionSettings settings) =>
      (items) => SessionPlanner.load(repo, items: items, library: library, settings: settings);

  Future<ActiveSessionController> start({
    ExperienceLevel level = ExperienceLevel.intermediate,
    List<RoutineExercise> routineItems = items,
  }) {
    final settings = ProgressionSettings.preset(level);
    return ActiveSessionController.start(
      repo: repo,
      routine: routine,
      items: routineItems,
      library: library,
      lookupPrevious: lookup(),
      lookupRecords: lookupRecords(),
      lookupPlans: lookupPlans(settings),
      progression: settings,
      freshDraft: (e, unit) => TrainingDefaults.freeformDraft(level: level, exercise: e, unit: unit),
      layouts: layouts,
      rests: rests,
    );
  }

  /// The workout as `resumeWorkout` rebuilds it after the app was closed.
  Future<ActiveSessionController> reopen(ActiveSessionController c,
      {ExperienceLevel level = ExperienceLevel.intermediate}) async {
    await c.idle;
    final id = c.session.id;
    final sets = [for (final s in await repo.getAllSets()) if (s.sessionId == id) s];
    final layout = layouts.load(id);
    final ids = {
      for (final i in items) i.exerciseId,
      for (final s in sets) s.exerciseId,
      ...?layout?.exercises.map((e) => e.exerciseId),
    };
    final settings = ProgressionSettings.preset(level);
    return ActiveSessionController.resume(
      repo: repo,
      session: (await repo.getSession(id))!,
      sets: sets,
      routine: routine,
      items: items,
      library: library,
      previous: await lookup()(ids),
      lookupPrevious: lookup(),
      records: await lookupRecords()(ids),
      lookupRecords: lookupRecords(),
      lookupPlans: lookupPlans(settings),
      progression: settings,
      freshDraft: (e, unit) => TrainingDefaults.freeformDraft(level: level, exercise: e, unit: unit),
      layout: layout,
      layouts: layouts,
      restPlan: rests.loadSessionPlan(id),
      rests: rests,
    );
  }

  SetRowKey row(int n) => (setNumber: n, side: null);
  List<String> order(ActiveSessionController c) => [for (final e in c.exercises) e.exercise.id];
  List<(int, double)> rows(ActiveSessionController c, SessionExercise e) => [
        for (final r in e.rowKeys(unilateral: false))
          if (e.entryFor(r) case final s?) (s.actualReps, s.actualWeight) else (c.rowValues(e, r).reps, c.rowValues(e, r).weightKg),
      ];

  group('before set 1: in place', () {
    test('keeps the item, its targets, rest plan and rows; the rows fill in for the new exercise', () async {
      await finished('seed-back-squat', 120, [8, 8, 7]);
      final c = await start();
      final lp = c.exercises.first;
      c
        ..addSet(lp)
        ..setRest(lp, 140)
        ..updateDraft(lp, weight: 170);
      await c.setSetType(lp, 1, SetType.warmup);
      expect(lp.plan, [SetType.warmup, SetType.normal, SetType.normal, SetType.normal]);

      final preview = c.switchPreviewOf(lp);
      expect((preview.inPlace, preview.logged, preview.moving), (true, 0, 0));
      expect(c.switchExercise(lp, library['seed-back-squat']!), isNull);
      final sq = c.exercises.first;
      expect(order(c), ['seed-back-squat', 'seed-bench-press'], reason: 'in its place');
      expect(sq, isNot(same(lp)));
      expect(sq.itemId, press.id, reason: "the item's own card still");
      expect(sq.replaces, isNull);
      expect((sq.target!.targetSets, sq.target!.targetReps, sq.target!.targetRepsMax), (3, 10, 12),
          reason: "the item's targets");
      expect(sq.target!.progression, ProgressionRule.doubleProgression, reason: 'and its rule');
      expect(sq.plan, [SetType.warmup, SetType.normal, SetType.normal, SetType.normal], reason: 'the rows');
      expect(sq.restSeconds, 140, reason: "this workout's rest edit");
      expect(sq.rest.overrideFor(2), 180, reason: "the routine's per-set rest");
      expect(sq.editOf(row(1)), isNull, reason: 'a weight typed for the leg press goes');
      expect(c.focusedExercise, same(sq));

      // Last time's squats fill the rows in once read, at the squat's own
      // weight, and its target follows.
      await settle();
      expect(sq.previousReady, isTrue);
      expect(sq.target!.targetWeight, 120, reason: 'its newest working set, not the leg press\'s 160');
      expect(c.rowValues(sq, row(2)).weightKg, 120);
      expect(sq.progression?.item.exerciseId, 'seed-back-squat', reason: 'its own plan');

      // Kept with the workout.
      final layout = layouts.load(c.session.id)!;
      expect(layout.exercises.first.exerciseId, 'seed-back-squat');
      expect(layout.exercises.first.itemId, press.id);
      expect(c.finalPlan.exercises.first.itemId, press.id);
    });

    test('a never-done exercise starts at the level\'s start weight; a Beginner\'s calibrates', () async {
      final c = await start(level: ExperienceLevel.beginner);
      final lp = c.exercises.first;
      expect(c.switchExercise(lp, library['seed-chest-press-machine']!), isNull);
      final cp = c.exercises.first;
      await settle();
      expect(cp.target!.targetWeight, 10, reason: "a machine's start weight, not the leg press's 160");
      expect(rows(c, cp), [(10, 10.0), (10, 10.0), (10, 10.0)]);
      expect(cp.progression?.calibrating, isTrue, reason: 'finding its weight, as a first time does');
    });

    test('switched back, the card is the item\'s own again', () async {
      final c = await start();
      expect(c.switchExercise(c.exercises.first, library['seed-back-squat']!), isNull);
      expect(c.switchExercise(c.exercises.first, library['seed-leg-press']!), isNull);
      final lp = c.exercises.first;
      expect(lp.target!.toMap(), press.toMap());
      expect(c.finalPlan.exercises.first.exerciseId, press.exerciseId);
    });

    test('an exercise already in the workout is refused, and so is a switch while a set saves', () async {
      final c = await start();
      final lp = c.exercises.first;
      expect(c.switchExercise(lp, library['seed-bench-press']!), 'Barbell Bench Press is already in this workout.');
      expect(order(c), ['seed-leg-press', 'seed-bench-press']);

      repo.insertGate = Completer<void>();
      final logged = c.logRow(lp, row(1))!;
      expect(c.switchExercise(lp, library['seed-back-squat']!), isNotNull);
      repo.insertGate!.complete();
      expect(await logged.saved, isNull);
      expect(c.switchExercise(lp, library['seed-back-squat']!), isNull, reason: 'once it is in');
    });

    test('comes back on a resume, its sets on its card', () async {
      await finished('seed-back-squat', 120, [8, 8, 7]);
      final c = await start();
      expect(c.switchExercise(c.exercises.first, library['seed-back-squat']!), isNull);
      await settle();
      expect(await c.logRow(c.exercises.first, row(1))!.saved, isNull);

      final back = await reopen(c);
      expect(order(back), ['seed-back-squat', 'seed-bench-press']);
      final sq = back.exercises.first;
      expect(sq.itemId, press.id);
      expect(sq.sets, hasLength(1));
      expect(sq.target!.targetWeight, 120);
      expect(sq.rest.overrideFor(2), 180);
      await settle();
      expect(sq.progression?.item.exerciseId, 'seed-back-squat');
    });
  });

  group('after sets: the card closes, the new exercise goes below', () {
    test('the logged sets stay; the sets left move, with the item\'s reps and the rest plan', () async {
      final c = await start();
      final lp = c.exercises.first;
      expect(await c.logRow(lp, row(1))!.saved, isNull);
      c.setRest(lp, 200);

      final preview = c.switchPreviewOf(lp);
      expect((preview.inPlace, preview.logged, preview.moving), (false, 1, 2));
      expect(c.switchExercise(lp, library['seed-back-squat']!), isNull);
      expect(order(c), ['seed-leg-press', 'seed-back-squat', 'seed-bench-press']);
      expect(lp.sets, hasLength(1), reason: 'the leg press keeps its set');
      expect(lp.rowCount, 1, reason: 'and nothing is left to do on it');
      expect(lp.switchedTo, 'seed-back-squat');
      expect(c.workoutComplete, isFalse);

      final sq = c.exercises[1];
      expect(sq.replaces, press.id);
      expect(sq.itemId, isNull, reason: "the leg press's card is still the item's");
      expect(sq.plan, [SetType.normal, SetType.normal], reason: 'the two sets left');
      expect((sq.target!.targetSets, sq.target!.targetReps, sq.target!.warmupSets), (2, 10, 0));
      expect(sq.restSeconds, 200, reason: "the leg press's rest, edits and all");
      expect(c.focusedExercise, same(sq));
      expect(c.plannedSetsNotLogged, 2 + 3);

      final plan = c.finalPlan;
      expect(plan.standInsFor(press.id).single.exerciseId, 'seed-back-squat');
      expect(plan.exercisesFor(press.id), ['seed-leg-press', 'seed-back-squat']);
      expect(layouts.load(c.session.id)!.exercises[1].replaces, press.id);
    });

    test('a card that handed its sets on is not replaced again: the one that took over is', () async {
      final c = await start();
      final lp = c.exercises.first;
      expect(await c.logRow(lp, row(1))!.saved, isNull);
      expect(c.switchExercise(lp, library['seed-lat-pulldown']!), isNull);
      final pulldown = c.exercises[1];
      expect(await c.logRow(pulldown, row(1))!.saved, isNull);
      final before = c.plannedSetsNotLogged;

      expect(c.switchExercise(lp, library['seed-back-squat']!),
          'Leg Press was already replaced by Lat Pulldown. Replace Lat Pulldown instead.');
      expect(order(c), ['seed-leg-press', 'seed-lat-pulldown', 'seed-bench-press'], reason: 'no third card');
      expect((lp.rowCount, lp.switchedTo), (1, 'seed-lat-pulldown'));
      expect(c.plannedSetsNotLogged, before, reason: 'no set added');
      // The one that took over switches as any card does.
      expect(c.switchExercise(pulldown, library['seed-back-squat']!), isNull);
      expect(order(c), ['seed-leg-press', 'seed-lat-pulldown', 'seed-back-squat', 'seed-bench-press']);
    });

    test('a row skipped between logged sets goes too, the later set moving up', () async {
      final c = await start();
      final lp = c.exercises.first;
      expect(await c.logRow(lp, row(1))!.saved, isNull);
      expect(await c.logRow(lp, row(3))!.saved, isNull);
      expect(c.switchPreviewOf(lp).moving, 1);
      expect(c.switchExercise(lp, library['seed-back-squat']!), isNull);
      await c.idle;
      expect(lp.rowCount, 2);
      expect([for (final s in lp.sets) s.setNumber]..sort(), [1, 2]);
      expect([for (final s in await repo.getAllSets()) s.setNumber]..sort(), [1, 2], reason: 'in the database too');
      expect(c.exercises[1].plan, [SetType.normal]);
    });

    test('with every set done the new exercise still gets one', () async {
      final c = await start();
      final lp = c.exercises.first;
      for (var n = 1; n <= 3; n++) {
        expect(await c.logRow(lp, row(n))!.saved, isNull);
      }
      expect(c.switchExercise(lp, library['seed-back-squat']!), isNull);
      expect(c.exercises[1].plan, [SetType.normal]);
    });

    test('an exercise added mid-workout switches with no item', () async {
      final c = await start();
      c.addExercise(library['seed-bicep-curl']!);
      final curl = c.exercises.last;
      expect(await c.logRow(curl, row(1))!.saved, isNull);
      expect(c.switchExercise(curl, library['seed-tricep-pushdown']!), isNull);
      final pushdown = c.exercises.last;
      expect((pushdown.target, pushdown.replaces), (null, null));
      expect(pushdown.plan, [SetType.normal, SetType.normal]);
    });

    test('both cards come back on a resume, the first one closed', () async {
      final c = await start();
      final lp = c.exercises.first;
      expect(await c.logRow(lp, row(1))!.saved, isNull);
      expect(c.switchExercise(lp, library['seed-back-squat']!), isNull);
      await settle();
      expect(await c.logRow(c.exercises[1], row(1))!.saved, isNull);

      final back = await reopen(c);
      expect(order(back), ['seed-leg-press', 'seed-back-squat', 'seed-bench-press']);
      final (lpBack, sqBack) = (back.exercises[0], back.exercises[1]);
      expect((lpBack.sets.length, lpBack.rowCount, lpBack.switchedTo), (1, 1, 'seed-back-squat'));
      expect((sqBack.replaces, sqBack.sets.length, sqBack.plan.length), (press.id, 1, 2));
      expect(sqBack.target!.targetSets, 2);
      expect(back.focusedExercise, same(sqBack), reason: 'its second set is next');
    });
  });

  group('the routine at the finish', () {
    Future<RoutineChangeSet> changes(ActiveSessionController c) async {
      await c.idle;
      return RoutineChangeSet.compute(
        routine: routine,
        items: items,
        sets: [for (final s in await repo.getAllSets()) if (s.sessionId == c.session.id) s],
        plan: c.finalPlan,
        restFor: (_) => 90,
      );
    }

    test('in place: "Replace", ticked, at today\'s numbers on the new exercise', () async {
      final c = await start();
      expect(c.switchExercise(c.exercises.first, library['seed-back-squat']!), isNull);
      final sq = c.exercises.first;
      for (var n = 1; n <= 3; n++) {
        c.focusRow(sq, row(n));
        c.updateDraft(sq, reps: 10, weight: 90);
        expect(await c.logRow(sq, row(n))!.saved, isNull);
      }
      final set = await changes(c);
      final replace = set.changes.singleWhere((ch) => ch.kind == RoutineChangeKind.replace);
      expect((replace.exerciseId, replace.replacedBy, replace.toReps, replace.toWeightKg),
          ('seed-leg-press', 'seed-back-squat', 10, 90.0));
      expect(set.defaultSelection, contains(replace.id));
      expect(set.changes.map((ch) => ch.kind), isNot(contains(RoutineChangeKind.target)),
          reason: "the leg press's weight says nothing about the squat's");
      expect(set.changes.map((ch) => ch.kind), isNot(contains(RoutineChangeKind.added)));
      final after = set.apply(items, set.defaultSelection);
      expect((after.first.id, after.first.exerciseId, after.first.targetWeight), (press.id, 'seed-back-squat', 90.0));
      expect(after.first.targetRepsMax, 12, reason: 'a range keeps its reps and its top');
    });

    test('after sets: no set taken out, the replacement not an addition', () async {
      final c = await start();
      final lp = c.exercises.first;
      expect(await c.logRow(lp, row(1))!.saved, isNull);
      expect(c.switchExercise(lp, library['seed-back-squat']!), isNull);
      final sq = c.exercises[1];
      for (var n = 1; n <= 2; n++) {
        expect(await c.logRow(sq, row(n))!.saved, isNull);
      }
      final set = await changes(c);
      expect(set.changes.map((ch) => ch.kind), [RoutineChangeKind.replace],
          reason: 'the item still has three sets, and the squat stands in for it');
      expect(set.skipped.map((i) => i.id), [bench.id]);
    });
  });
}
