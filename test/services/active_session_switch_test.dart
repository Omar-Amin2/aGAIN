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
import 'package:workout_tracker/models/exercise_tracking.dart';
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
import 'package:workout_tracker/utils/units.dart';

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

  /// [planned] passes the items' plans and last time as `workout_launcher`
  /// does (`SessionPlanner.load`, finished workouts only): a Beginner's
  /// applied by themselves.
  Future<ActiveSessionController> start({
    ExperienceLevel level = ExperienceLevel.intermediate,
    List<RoutineExercise> routineItems = items,
    bool planned = false,
  }) async {
    final settings = ProgressionSettings.preset(level);
    return ActiveSessionController.start(
      repo: repo,
      routine: routine,
      items: routineItems,
      library: library,
      previous: planned ? await lookup()({for (final i in routineItems) i.exerciseId}) : PreviousPerformance.empty,
      lookupPrevious: lookup(),
      lookupRecords: lookupRecords(),
      lookupPlans: lookupPlans(settings),
      plans: planned
          ? await SessionPlanner.load(repo, items: routineItems, library: library, settings: settings)
          : const {},
      progression: settings,
      freshDraft: (e, unit) => TrainingDefaults.freeformDraft(level: level, exercise: e, unit: unit),
      layouts: layouts,
      rests: rests,
    );
  }

  /// The workout as `resumeWorkout` rebuilds it after the app was closed.
  Future<ActiveSessionController> reopen(ActiveSessionController c,
      {ExperienceLevel level = ExperienceLevel.intermediate,
      List<RoutineExercise> routineItems = items,
      bool planned = false}) async {
    await c.idle;
    final id = c.session.id;
    final sets = [for (final s in await repo.getAllSets()) if (s.sessionId == id) s];
    final layout = layouts.load(id);
    final ids = {
      for (final i in routineItems) i.exerciseId,
      for (final s in sets) s.exerciseId,
      ...?layout?.exercises.map((e) => e.exerciseId),
    };
    final settings = ProgressionSettings.preset(level);
    return ActiveSessionController.resume(
      repo: repo,
      session: (await repo.getSession(id))!,
      sets: sets,
      routine: routine,
      items: routineItems,
      library: library,
      previous: await lookup()(ids),
      lookupPrevious: lookup(),
      records: await lookupRecords()(ids),
      lookupRecords: lookupRecords(),
      lookupPlans: lookupPlans(settings),
      plans: planned
          ? await SessionPlanner.load(repo, items: routineItems, library: library, settings: settings)
          : const {},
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

    // The merge of main into p5b: P7's resume focus (the exercise logged
    // last once no row is left) with P5b's switch, so what a lock-screen
    // Complete set kept across the kill logs is the set the countdown named.
    test("after a kill the lock screen's next set is the one that took over's; with all done, the one logged last",
        () async {
      final c = await start();
      final lp = c.exercises.first;
      expect(await c.logRow(lp, row(1))!.saved, isNull);
      expect(c.switchExercise(lp, library['seed-back-squat']!), isNull);
      await settle();
      expect(c.nextUpLabel(WeightUnit.kg), startsWith('Back Squat · Set 1 · 10 × '));

      final back = await reopen(c);
      final sqBack = back.exercises[1];
      expect(back.focusedExercise, same(sqBack), reason: 'the closed Leg Press card has nothing to do');
      expect(back.nextUpLabel(WeightUnit.kg), c.nextUpLabel(WeightUnit.kg), reason: 'what the countdown named');
      expect(back.nextUpLoggable, isTrue);
      final logged = back.logNext(back.focusedExercise!)!;
      expect(await logged.saved, isNull);
      expect(logged.entry!.exerciseId, 'seed-back-squat');

      // Bench first, then the leg press set, the switch and both squat
      // sets: nothing left, and the focus is where the lifter was.
      final d = await start();
      final bench = d.exercises.last;
      for (var n = 1; n <= 3; n++) {
        expect(await d.logRow(bench, row(n))!.saved, isNull);
      }
      expect(await d.logRow(d.exercises.first, row(1))!.saved, isNull);
      expect(d.switchExercise(d.exercises.first, library['seed-back-squat']!), isNull);
      await settle();
      for (var n = 1; n <= 2; n++) {
        expect(await d.logRow(d.exercises[1], row(n))!.saved, isNull);
      }
      final done = await reopen(d);
      expect(done.workoutComplete, isTrue);
      expect(done.focusedExercise, same(done.exercises[1]), reason: 'the squat, logged last; not the closed card');
    });
  });

  // The merge of main into p5b, review fixes: a workout reopened after the
  // app was killed is rebuilt with the plans it started with
  // (`workout_launcher` passes them), and keeps what the lifter chose about
  // them (`PlanChoice`, with the tables), so the rows show, and a
  // lock-screen Complete set kept across the kill logs, what the countdown
  // named.
  group('reopened after a kill, with the plans', () {
    const beginner = ExperienceLevel.beginner;

    test("a card Replace exercise closed gets no rows back from a Beginner's applied plan", () async {
      // Top of the range last time: +5 kg, applied by itself.
      await finished('seed-leg-press', 160, [12, 12, 12]);
      final c = await start(level: beginner, planned: true);
      final lp = c.exercises.first;
      expect((lp.progression!.applied, lp.progression!.suggestion.sets), (true, 3));
      expect(await c.logRow(lp, row(1))!.saved, isNull);
      expect(c.switchExercise(lp, library['seed-back-squat']!), isNull);
      await settle();
      final named = c.nextUpLabel(WeightUnit.kg);
      expect(named, startsWith('Back Squat · Set 1 · '));

      final back = await reopen(c, level: beginner, planned: true);
      final (lpBack, sqBack) = (back.exercises[0], back.exercises[1]);
      expect((lpBack.switchedTo, lpBack.rowCount, lpBack.sets.length), ('seed-back-squat', 1, 1),
          reason: 'its one set, no rows to do');
      expect(lpBack.hasPendingRow(unilateral: false), isFalse);
      expect(back.focusedExercise, same(sqBack));
      await back.plansSettled;
      expect(back.nextUpLabel(WeightUnit.kg), named, reason: 'what the countdown named');
      final logged = back.logNext(back.focusedExercise!)!;
      expect(await logged.saved, isNull);
      expect(logged.entry!.exerciseId, 'seed-back-squat', reason: 'not on the leg press it replaced');
      expect(back.plannedSetsNotLogged, 1 + 3, reason: "the squat's last set and the bench's three");
      // Undo on the closed card adds nothing either.
      back.undoSuggestion(lpBack);
      back.applySuggestion(lpBack);
      expect(lpBack.rowCount, 1);
    });

    test('a calibrating card switched in earns no medals once reopened either (F266)', () async {
      final c = await start(level: beginner, planned: true);
      expect(c.switchExercise(c.exercises.first, library['seed-chest-press-machine']!), isNull);
      final cp = c.exercises.first;
      await settle();
      expect(cp.progression?.calibrating, isTrue);
      expect(await c.logRow(cp, row(1))!.saved, isNull);
      expect(await c.rateLastSet(cp, null, effort: Effort.easy), isNull);
      expect(await c.logRow(cp, row(2))!.saved, isNull);
      expect(cp.prEntryIds, isEmpty, reason: 'the steps it finds are no records');

      final back = await reopen(c, level: beginner, planned: true);
      await back.plansSettled;
      final cpBack = back.exercises.first;
      expect(cpBack.progression?.calibrating, isTrue);
      expect(cpBack.prEntryIds, isEmpty, reason: 'no medal on its sets');
      expect(cpBack.prHits, isEmpty);
    });

    test("a Beginner's Undo and an Intermediate's Use are kept, with the sets logged before them", () async {
      await finished('seed-leg-press', 160, [12, 12, 12]);
      // A Beginner's Undo before set 1: last time's numbers.
      final b = await start(level: beginner, planned: true);
      expect(b.nextUpLabel(WeightUnit.kg), 'Leg Press · Set 1 · 10 × 165 kg', reason: 'the suggestion, applied');
      b.undoSuggestion(b.exercises.first);
      final undone = b.nextUpLabel(WeightUnit.kg);
      expect(undone, 'Leg Press · Set 1 · 12 × 160 kg', reason: "last time's numbers");
      expect(layouts.load(b.session.id)!.exercises.first.choice,
          const PlanChoice(applied: false, logsBefore: 0));
      final bBack = await reopen(b, level: beginner, planned: true);
      expect(bBack.exercises.first.progression!.applied, isFalse);
      expect(bBack.nextUpLabel(WeightUnit.kg), undone, reason: 'not 165 again');
      final logged = bBack.logNext(bBack.focusedExercise!)!;
      expect(await logged.saved, isNull);
      expect((logged.entry!.actualReps, logged.entry!.actualWeight), (12, 160.0));

      // An Intermediate's set 1 at last time's, then Use: the sets left at
      // the suggestion, set 1's numbers not carried.
      final i = await start(planned: true);
      final lp = i.exercises.first;
      expect(await i.logRow(lp, row(1))!.saved, isNull);
      i.applySuggestion(lp);
      final used = rows(i, lp);
      expect(used, [(12, 160.0), (10, 165.0), (10, 165.0)]);
      expect(layouts.load(i.session.id)!.exercises.first.choice,
          const PlanChoice(applied: true, logsBefore: 1));
      final iBack = await reopen(i, planned: true);
      final lpBack = iBack.exercises.first;
      expect(lpBack.progression!.applied, isTrue);
      expect(rows(iBack, lpBack), used);
      expect(iBack.nextUpLabel(WeightUnit.kg), 'Leg Press · Set 2 · 10 × 165 kg');
      expect(iBack.suggestionOf(lpBack)!.plan.applied, isTrue, reason: 'the chip offers Undo, not Use');
    });

    test('a plan row the lifter took out stays out; a calibration reopened goes on from its sets', () async {
      // Reps mode at its top on Pushups: "one more set", applied.
      await ExerciseRepository(helper.db).insert(const Exercise(
        id: 'my-push-up',
        name: 'Push-up',
        muscleGroup: 'Chest',
        equipmentType: 'Bodyweight',
        tracking: ExerciseTracking.bodyweight,
        isCustom: true,
      ));
      library = {for (final e in await ExerciseRepository(helper.db).getAll()) e.id: e};
      const push = RoutineExercise(
        id: 'i-push',
        routineId: 'r1',
        exerciseId: 'my-push-up',
        targetSets: 3,
        targetReps: 20,
        targetWeight: 0,
        orderInRoutine: 0,
        restSeconds: 60,
        progression: ProgressionRule.linear,
      );
      // A chest press never done: a Beginner's calibrates.
      const chest = RoutineExercise(
        id: 'i-chest',
        routineId: 'r1',
        exerciseId: 'seed-chest-press-machine',
        targetSets: 3,
        targetReps: 10,
        targetWeight: 40,
        orderInRoutine: 1,
        restSeconds: 60,
        progression: ProgressionRule.doubleProgression,
      );
      const two = [push, chest];
      await finished('my-push-up', 0, [20, 20, 20]);
      final c = await start(level: beginner, routineItems: two, planned: true);
      final (pu, cp) = (c.exercises[0], c.exercises[1]);
      expect(pu.rowCount, 4, reason: 'the plan added a set');
      expect(await c.removeSet(pu, 4)!.saved, isNull);
      expect(pu.rowCount, 3);
      // Set 1 of the chest press rated Easy, then set 2's weight set by hand.
      expect(await c.logRow(cp, row(1))!.saved, isNull);
      expect(await c.rateLastSet(cp, null, effort: Effort.easy), isNull);
      final found = cp.progression!.calibration!.weightKg;
      expect(found, greaterThan(40));
      c
        ..focusRow(cp, row(2))
        ..updateDraft(cp, weight: 60);
      expect(cp.progression!.calibrating, isTrue, reason: 'a weight set by hand no longer stops it (F227)');
      final third = c.rowValues(cp, row(3));
      await c.idle;
      // As a build before F227 kept a stop: it calibrates again all the same.
      final saved = layouts.load(c.session.id)!.toJson();
      ((saved['exercises']! as List)[1] as Map<String, Object?>)['plan'] =
          PlanChoice(calibrationStopped: true, calibrationKg: found).toJson();
      await layouts.save(c.session.id, SessionPlan.fromJson(saved)!);

      final back = await reopen(c, level: beginner, routineItems: two, planned: true);
      final (puBack, cpBack) = (back.exercises[0], back.exercises[1]);
      expect(puBack.rowCount, 3, reason: 'not the 4th row again');
      expect(cpBack.progression!.calibration, Calibration(weightKg: found));
      expect(cpBack.progression!.calibrating, isTrue, reason: 'ratings move it again');
      expect((back.rowValues(cpBack, row(3)).reps, back.rowValues(cpBack, row(3)).weightKg),
          (third.reps, third.weightKg), reason: 'the typed 60 on set 2 is not kept; the rest is as it was');
      // Set 1 rated Good now: the next sets hold at its 40.
      expect(await back.rateEntry(cpBack, cpBack.sets.single.id, effort: Effort.good), isNull);
      expect(back.rowValues(cpBack, row(3)).weightKg, 40);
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
