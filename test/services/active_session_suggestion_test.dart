// Progression in the workout's controller (roadmap §4.7 "UI", §4.8): an
// applied plan is the draft (a Beginner's by itself, an Intermediate's after
// Use), Undo restores plain prefill, and a first workout calibrates from
// each set logged and its rating, a weight set by hand included (F227).
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:workout_tracker/db/database_helper.dart';
import 'package:workout_tracker/db/repositories/exercise_repository.dart';
import 'package:workout_tracker/db/repositories/session_repository.dart';
import 'package:workout_tracker/models/exercise.dart';
import 'package:workout_tracker/models/experience_level.dart';
import 'package:workout_tracker/models/routine.dart';
import 'package:workout_tracker/models/routine_exercise.dart';
import 'package:workout_tracker/models/set_entry.dart';
import 'package:workout_tracker/models/workout_session.dart';
import 'package:workout_tracker/services/prefill_policy.dart';
import 'package:workout_tracker/services/previous_performance.dart';
import 'package:workout_tracker/services/progression_service.dart';
import 'package:workout_tracker/services/routine_change_set.dart';
import 'package:workout_tracker/services/session_planner.dart';
import 'package:workout_tracker/state/active_session_controller.dart';

import '../support/harness.dart' show FlakySessionRepository, bundledLibrary;

void main() {
  sqfliteFfiInit();

  late DatabaseHelper helper;
  late FlakySessionRepository repo;
  late Map<String, Exercise> library;
  final routine = Routine(id: 'r1', name: 'Legs', createdAt: DateTime(2026));

  /// Back Squat 3 × 5 at 100 kg (a Beginner's barbell lift: linear, 5 kg
  /// a step).
  const squat = RoutineExercise(
    id: 'i-squat',
    routineId: 'r1',
    exerciseId: 'seed-back-squat',
    targetSets: 3,
    targetReps: 5,
    targetWeight: 100,
    orderInRoutine: 0,
  );

  /// Leg Press 3 × 10 at 40 kg (a machine: 5 kg a step).
  const legPress = RoutineExercise(
    id: 'i-press',
    routineId: 'r1',
    exerciseId: 'seed-leg-press',
    targetSets: 3,
    targetReps: 10,
    targetRepsMax: 12,
    targetWeight: 40,
    orderInRoutine: 1,
    progression: ProgressionRule.doubleProgression,
  );

  setUp(() async {
    helper = await DatabaseHelper.open(factory: databaseFactoryFfi, path: inMemoryDatabasePath);
    repo = FlakySessionRepository(helper.db);
    library = {for (final e in await ExerciseRepository(helper.db).getAll()) e.id: e};
    await helper.db.insert('routines', routine.toMap());
  });

  tearDown(() => helper.close());

  /// A finished workout [daysAgo] days ago: [exercise] at [kg] × each of
  /// [reps].
  Future<void> finished(String exercise, double kg, List<int> reps, {int daysAgo = 3, Effort? effort}) async {
    final date = DateTime.now().subtract(Duration(days: daysAgo));
    final id = 'w-$exercise-$daysAgo';
    await repo.insertSession(WorkoutSession(
      id: id,
      date: date,
      durationSeconds: 3600,
      routineId: routine.id,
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
        effort: effort,
        loggedAt: date.add(Duration(minutes: i)),
      ));
    }
  }

  /// A workout of [items] at [level], its plans read as the launcher reads
  /// them.
  Future<ActiveSessionController> start(List<RoutineExercise> items,
      {ExperienceLevel level = ExperienceLevel.beginner, bool? suggestOwnRoutines}) async {
    final settings = ProgressionSettings.preset(level, suggestOwnRoutines: suggestOwnRoutines);
    final ids = {for (final i in items) i.exerciseId};
    return ActiveSessionController.start(
      repo: repo,
      routine: routine,
      items: items,
      library: library,
      previous: await PreviousPerformance.load(repo, exerciseIds: ids, routineId: routine.id),
      plans: await SessionPlanner.load(repo, items: items, library: library, settings: settings),
      progression: settings,
    );
  }

  /// What each row of [e] shows: (reps, kg), set 1 first.
  List<(int, double)> rows(ActiveSessionController c, SessionExercise e) => [
        for (final r in e.rowKeys(unilateral: false))
          if (e.entryFor(r) case final logged?)
            (logged.actualReps, logged.actualWeight)
          else
            switch (c.rowValues(e, r)) { final d => (d.reps, d.weightKg) },
      ];

  Future<SetEntry> log(ActiveSessionController c, SessionExercise e) async {
    final outcome = c.logNext(e)!;
    expect(await outcome.saved, isNull);
    return outcome.entry!;
  }

  group("a Beginner's plan is the draft, with Undo", () {
    test('the rows start at the increase; Undo restores last time; Use brings it back', () async {
      await finished('seed-back-squat', 100, [5, 5, 5]);
      final c = await start([squat]);
      final e = c.exercises.single;
      expect(e.progression!.applied, isTrue, reason: 'auto-apply');
      expect(rows(c, e), [(5, 105.0), (5, 105.0), (5, 105.0)], reason: 'linear, lower body: +5 kg');
      expect(e.draftSource, PrefillSource.suggested);
      final state = c.suggestionOf(e)!;
      expect(state.canToggle, isTrue);
      expect(state.suggestion.action, ProgressionAction.increase);

      // A value set by hand, then Undo: every row still to do is last time's.
      c.updateDraft(e, weight: 110, row: (setNumber: 2, side: null));
      expect(rows(c, e)[1], (5, 110.0));
      c.undoSuggestion(e);
      expect(e.progression!.applied, isFalse);
      expect(rows(c, e), [(5, 100.0), (5, 100.0), (5, 100.0)]);
      expect(e.draftSource, PrefillSource.previous);
      expect(c.suggestionOf(e)!.canToggle, isTrue, reason: 'Use can bring it back');

      c.applySuggestion(e);
      expect(rows(c, e), [(5, 105.0), (5, 105.0), (5, 105.0)]);
      expect(e.draftSource, PrefillSource.suggested);
    });

    test('Undo offers itself while a working row is still to do, and moves every one of them', () async {
      await finished('seed-back-squat', 100, [5, 5, 5]);
      final c = await start([squat]);
      final e = c.exercises.single;
      await log(c, e);
      await log(c, e);
      expect(rows(c, e), [(5, 105.0), (5, 105.0), (5, 105.0)]);
      final state = c.suggestionOf(e)!;
      expect(state.canToggle, isTrue, reason: "Undo puts set 3 back at last time's 100");
      expect(state.workDone, isFalse);
      c.undoSuggestion(e);
      expect(rows(c, e), [(5, 105.0), (5, 105.0), (5, 100.0)],
          reason: "the sets logged under the plan don't carry its 105 to set 3");
      c.applySuggestion(e);
      expect(rows(c, e).last, (5, 105.0));
      await log(c, e);
      expect(c.suggestionOf(e)!.workDone, isTrue);
      expect(c.suggestionOf(e)!.canToggle, isFalse, reason: 'nothing left to change');
      expect(c.suggestionOf(e)!.lastWorkKg, 105);
    });

    test("Undo after a set at the suggestion: every row still to do is last time's, and stays so", () async {
      await finished('seed-back-squat', 100, [5, 5, 5]);
      final c = await start([squat]);
      final e = c.exercises.single;
      await log(c, e);
      c.undoSuggestion(e);
      expect(rows(c, e), [(5, 105.0), (5, 100.0), (5, 100.0)],
          reason: "set 2 isn't moved by set 1's 105, logged under the plan");
      await log(c, e);
      expect(rows(c, e).last, (5, 100.0), reason: 'set 2 at 100, logged after Undo, carries');
    });
  });

  group("Use after a set (an Intermediate): every row still to do is the suggestion's", () {
    final linearSquat = squat.copyWith(progression: () => ProgressionRule.linear);

    test("the summary is told which suggestions were taken with Use, for its offer (F234)", () async {
      await finished('seed-back-squat', 100, [5, 5, 5]);
      await finished('seed-leg-press', 40, [12, 12, 12]);
      final c = await start([linearSquat, legPress], level: ExperienceLevel.intermediate);
      final [sq, lp] = c.exercises;
      expect(lp.progression!.suggestion.action, ProgressionAction.increase);
      c.applySuggestion(sq);
      await log(c, sq);
      expect([for (final e in c.finalPlan.exercises) e.suggestionUsed], [true, null], reason: 'leg press not done');
      await log(c, lp);
      expect([for (final e in c.finalPlan.exercises) e.suggestionUsed], [true, false]);
    });

    test("set 1's 100 under last time's numbers doesn't take set 2 back down", () async {
      await finished('seed-back-squat', 100, [5, 5, 5]);
      final c = await start([linearSquat], level: ExperienceLevel.intermediate);
      final e = c.exercises.single;
      expect(rows(c, e), [(5, 100.0), (5, 100.0), (5, 100.0)], reason: 'last time, until Use');
      await log(c, e);
      expect(c.suggestionOf(e)!.canToggle, isTrue);
      c.applySuggestion(e);
      expect(rows(c, e), [(5, 100.0), (5, 105.0), (5, 105.0)]);
      await log(c, e);
      expect(rows(c, e).last, (5, 105.0), reason: 'set 2 at the suggestion, logged after Use');
      // A change the lifter makes after Use still carries, as prefill does.
      c.undoSuggestion(e);
      c.applySuggestion(e);
      c.updateDraft(e, weight: 107.5);
      expect(rows(c, e).last, (5, 107.5));
    });

    test('a change on a set logged after Use carries to the next', () async {
      await finished('seed-back-squat', 100, [5, 5, 5, 5]);
      final c = await start([linearSquat.copyWith(targetSets: 4)], level: ExperienceLevel.intermediate);
      final e = c.exercises.single;
      await log(c, e);
      c.applySuggestion(e);
      c.updateDraft(e, weight: 102.5);
      await log(c, e);
      expect(rows(c, e).skip(2), [(5, 102.5), (5, 105.0)],
          reason: "set 2's 102.5 against the plan's 105 moves set 3 only, as last time's would");
    });
  });

  group("reps mode's one more set (§4.7 step 7) is a row of the workout", () {
    late SessionRepository repo2;
    late Map<String, Exercise> library2;

    /// Days before today of the next workout [pushUps] writes: oldest first.
    var day = 9;

    /// B3's Incline Push-Up, 3 × 6–15, double (reps mode: bodyweight).
    const incline = RoutineExercise(
      id: 'i-incline',
      routineId: 'r1',
      exerciseId: 'fedb-Incline_Push-Up',
      targetSets: 3,
      targetReps: 6,
      targetRepsMax: 15,
      targetWeight: 0,
      orderInRoutine: 0,
      progression: ProgressionRule.doubleProgression,
    );

    setUp(() async {
      // The bundled library's push-up (the core seed has no bodyweight move).
      await ExerciseRepository(helper.db)
          .insert(bundledLibrary.exercises.singleWhere((e) => e.id == incline.exerciseId));
      repo2 = SessionRepository(helper.db);
      library2 = {for (final e in await ExerciseRepository(helper.db).getAll()) e.id: e};
      day = 9;
    });


    /// A finished workout of the push-up at each of [reps], [day] days ago.
    Future<void> pushUps(List<int> reps) async {
      final date = DateTime.now().subtract(Duration(days: day--));
      final id = 'p-$day';
      await repo2.insertSession(WorkoutSession(
          id: id, date: date, durationSeconds: 60, routineId: routine.id, finishedAt: date));
      for (final (i, r) in reps.indexed) {
        await repo2.insertSet(SetEntry(
          id: '$id-$i',
          sessionId: id,
          exerciseId: incline.exerciseId,
          actualReps: r,
          actualWeight: 0,
          setNumber: i + 1,
          loggedAt: date.add(Duration(minutes: i)),
        ));
      }
    }

    Future<ActiveSessionController> workout({ExperienceLevel level = ExperienceLevel.beginner}) async {
      final settings = ProgressionSettings.preset(level, suggestOwnRoutines: true);
      return ActiveSessionController.start(
        repo: repo2,
        routine: routine,
        items: const [incline],
        library: library2,
        previous: await PreviousPerformance.load(repo2, exerciseIds: {incline.exerciseId}, routineId: routine.id),
        plans: await SessionPlanner.load(repo2, items: const [incline], library: library2, settings: settings),
        progression: settings,
      );
    }

    test('from 3 × 15 to the harder version: the 4th row, Undo, the finish, the next workouts', () async {
      await pushUps([15, 15, 15]);
      final c = await workout();
      final e = c.exercises.single;
      expect(e.progression!.suggestion.action, ProgressionAction.addSet);
      expect(rows(c, e), [(15, 0.0), (15, 0.0), (15, 0.0), (6, 0.0)],
          reason: 'the draft is the plan: a 4th set, aiming at the bottom of the range');
      expect(c.plannedSetsNotLogged, 4);
      expect(e.plannedSets, 4, reason: 'the card counts to 4: "0/4"');
      expect(c.finalPlan.exercises.single.workingRows, 3, reason: "the plan's row isn't the lifter's change yet");
      expect(c.suggestionOf(e)!.canToggle, isTrue);

      c.undoSuggestion(e);
      expect(rows(c, e), [(15, 0.0), (15, 0.0), (15, 0.0)], reason: 'Undo takes the row out');
      expect(e.plannedSets, 3);
      expect(c.suggestionOf(e)!.canToggle, isTrue, reason: 'Use puts it back');
      c.applySuggestion(e);
      expect(rows(c, e), hasLength(4));

      for (var i = 0; i < 4; i++) {
        await log(c, e);
      }
      expect(c.plannedSetsNotLogged, 0);
      expect(e.targetMet, isTrue);
      expect(c.finalPlan.exercises.single.workingRows, 4);
      final changes = RoutineChangeSet.compute(
        routine: routine,
        items: const [incline],
        sets: [...e.sets],
        plan: c.finalPlan,
        restFor: (_) => 60,
      );
      final count = changes.changes.singleWhere((x) => x.kind == RoutineChangeKind.setCount);
      expect((count.from, count.to, count.explicit), (3, 4, true), reason: 'offered, ticked, at the finish');
      await repo2.finishSession(c.session.id, 600, DateTime.now().subtract(Duration(days: day--)));

      // The routine still says 3 (the change set not applied): the 4th set
      // is read from the workout.
      final next = await workout();
      final n = next.exercises.single;
      expect(n.progression!.suggestion.reason,
          const ProgressionReason.moreReps(from: [15, 15, 15, 6], to: [15, 15, 15, 7]));
      expect(rows(next, n), [(15, 0.0), (15, 0.0), (15, 0.0), (7, 0.0)]);

      // All four at 15.
      for (var i = 0; i < 3; i++) {
        await log(next, n);
      }
      next.updateDraft(n, reps: 15);
      await log(next, n);
      await repo2.finishSession(next.session.id, 600, DateTime.now());
      final last = await workout();
      final l = last.exercises.single;
      expect(l.progression!.suggestion.reason,
          const ProgressionReason.harderVariant(exerciseId: 'fedb-Pushups', reps: 15));
      expect(rows(last, l), hasLength(4), reason: 'the 4 sets again, until the lifter swaps');
    });

    test("an Intermediate's Use adds the row and Undo takes it out; a row taken out by hand stays out", () async {
      await pushUps([15, 15, 15]);
      final c = await workout(level: ExperienceLevel.intermediate);
      final e = c.exercises.single;
      expect(rows(c, e), hasLength(3), reason: 'last time, until Use');
      expect(c.suggestionOf(e)!.canToggle, isTrue);
      c.applySuggestion(e);
      expect(rows(c, e).last, (6, 0.0));
      c.undoSuggestion(e);
      expect(rows(c, e), hasLength(3));
      c.applySuggestion(e);
      expect(await c.removeSet(e, 4)!.saved, isNull);
      expect(rows(c, e), hasLength(3));
      await log(c, e);
      expect(rows(c, e), hasLength(3), reason: 'not put back on a reseed');
    });

    test('a workout reopened adds the row again from the plan', () async {
      await pushUps([15, 15, 15]);
      final first = await workout();
      await log(first, first.exercises.single);
      final settings = ProgressionSettings.preset(ExperienceLevel.beginner);
      final c = ActiveSessionController.resume(
        repo: repo2,
        session: first.session,
        sets: [...first.exercises.single.sets],
        routine: routine,
        items: const [incline],
        library: library2,
        previous: await PreviousPerformance.load(repo2, exerciseIds: {incline.exerciseId}, routineId: routine.id),
        plans: await SessionPlanner.load(repo2, items: const [incline], library: library2, settings: settings),
        progression: settings,
        layout: first.finalPlan,
      );
      expect(rows(c, c.exercises.single), [(15, 0.0), (15, 0.0), (15, 0.0), (6, 0.0)]);
    });
  });

  group("a Beginner's hold", () {
    test('a hold that is last time again offers no Undo', () async {
      await finished('seed-back-squat', 100, [5, 5, 5], effort: Effort.hard);
      final c = await start([squat]);
      final e = c.exercises.single;
      final state = c.suggestionOf(e)!;
      expect(state.suggestion.reason, const ProgressionReason.hardHold(weightKg: 100));
      expect(state.canToggle, isFalse);
      expect(rows(c, e), [(5, 100.0), (5, 100.0), (5, 100.0)]);
    });

    test('a hold for the full reps changes the short set, so it has Undo', () async {
      await finished('seed-back-squat', 100, [5, 5, 4]);
      final c = await start([squat]);
      final e = c.exercises.single;
      final state = c.suggestionOf(e)!;
      expect(state.suggestion.action, ProgressionAction.hold);
      expect(rows(c, e), [(5, 100.0), (5, 100.0), (5, 100.0)], reason: 'all 5 reps again');
      expect(state.canToggle, isTrue);
      c.undoSuggestion(e);
      expect(rows(c, e).last, (4, 100.0), reason: "last time's set 3");
    });
  });

  test("an Intermediate's suggestion waits for Use", () async {
    await finished('seed-leg-press', 40, [12, 12, 12]);
    final c = await start([legPress], level: ExperienceLevel.intermediate);
    final e = c.exercises.single;
    expect(e.progression!.applied, isFalse);
    expect(rows(c, e), [(12, 40.0), (12, 40.0), (12, 40.0)], reason: 'last time, until Use');
    final state = c.suggestionOf(e)!;
    expect(state.canToggle, isTrue);
    expect(state.suggestion.weightKg, 45);
    expect(state.suggestion.reps, [10, 10, 10]);

    c.applySuggestion(e);
    expect(rows(c, e), [(10, 45.0), (10, 45.0), (10, 45.0)], reason: 'the top of the range: +5 kg, back to 10');
    c.undoSuggestion(e);
    expect(rows(c, e), [(12, 40.0), (12, 40.0), (12, 40.0)]);
  });

  test('none for an Intermediate\'s own routine until they opt in', () async {
    await finished('seed-back-squat', 100, [5, 5, 5]);
    expect((await start([squat], level: ExperienceLevel.intermediate)).exercises.single.progression, isNull);
    final opted = await start([squat], level: ExperienceLevel.intermediate, suggestOwnRoutines: true);
    expect(opted.exercises.single.progression, isNotNull);
  });

  group('calibration (§4.8): a first workout finds its weight', () {
    test('Easy one step up, Good the same, Hard the same, or a step off when short of the reps',
        () async {
      final c = await start([legPress]);
      final e = c.exercises.single;
      expect(e.progression!.calibrating, isTrue);
      expect(rows(c, e), [(10, 40.0), (10, 40.0), (10, 40.0)], reason: "the routine's start weight");

      final first = await log(c, e);
      expect(await c.rateLastSet(e, null, effort: Effort.easy), isNull);
      expect(rows(c, e).skip(1), [(10, 45.0), (10, 45.0)]);
      expect(e.progression!.calibration!.weightKg, 45);

      final second = await log(c, e);
      expect(second.actualWeight, 45);
      await c.rateLastSet(e, null, effort: Effort.good);
      expect(rows(c, e).last, (10, 45.0), reason: 'Good holds');

      await c.rateLastSet(e, null, effort: Effort.hard);
      expect(rows(c, e).last, (10, 45.0), reason: 'Hard at the reps holds');

      // Short of 10 and Hard: a step off, still aiming for 10.
      await c.correctSet(e, second.id, reps: 8);
      await c.rateLastSet(e, null, effort: Effort.hard);
      expect(rows(c, e).last, (10, 40.0));

      // Cleared: set 2, unrated after set 1's Easy, holds at its 45.
      await c.rateLastSet(e, null);
      expect(rows(c, e).last, (10, 45.0));
      // With none rated, plain prefill: today's set 2 (45) carries.
      await c.rateEntry(e, first.id);
      expect(e.progression!.calibration, const Calibration());
      expect(rows(c, e).last, (10, 45.0));
    });

    test('a weight set by hand leads it: the next sets go from what was lifted (F227)', () async {
      final c = await start([legPress]);
      final e = c.exercises.single;
      await log(c, e);
      await c.rateLastSet(e, null, effort: Effort.easy);
      expect(c.draftOf(e).weightKg, 45);

      c.updateDraft(e, weight: 50);
      expect(e.progression!.calibrating, isTrue, reason: 'an edit no longer stops it');
      expect(c.suggestionOf(e)!.nextSetKg, 50, reason: '"Next set" says what the dock shows');
      expect(rows(c, e).skip(1), [(10, 50.0), (10, 45.0)], reason: 'set 3 at the weight found until set 2 is logged');
      await c.rateLastSet(e, null, effort: Effort.hard);
      expect(c.draftOf(e).weightKg, 50, reason: "the lifter's own weight stays");
      expect(rows(c, e).last, (10, 40.0), reason: "set 1's Hard at all 10 reps holds its 40");

      await log(c, e);
      expect(rows(c, e).last, (10, 50.0), reason: 'set 2 unrated: set 3 holds at its 50');
      await c.rateLastSet(e, null, effort: Effort.easy);
      expect(rows(c, e).last, (10, 55.0), reason: "Easy steps up from the lifter's 50");
    });

    test('reps set by hand too: a short set rated Hard steps down', () async {
      final c = await start([legPress]);
      final e = c.exercises.single;
      c.updateDraft(e, reps: 8);
      expect(e.progression!.calibrating, isTrue);
      c.ratePending(e, c.currentRowOf(e), effort: Effort.hard);
      final first = await log(c, e);
      expect((first.actualReps, first.actualWeight), (8, 40.0));
      expect(rows(c, e).skip(1), [(10, 35.0), (10, 35.0)], reason: 'Hard and short of 10: a step off');
    });

    test('a hand-set set 2 logged from the lock screen carries to set 3', () async {
      final c = await start([legPress]);
      final e = c.exercises.single;
      await log(c, e);
      await c.rateLastSet(e, null, effort: Effort.easy);
      c.updateDraft(e, weight: 50);
      // The lock screen's Complete set logs the draft and rates nothing.
      expect(await c.logNext(e)!.saved, isNull);
      expect(e.sets.last.actualWeight, 50);
      expect(rows(c, e).last, (10, 50.0), reason: "not back to set 1's 45");
      expect(await c.logNext(e)!.saved, isNull);
      expect(e.sets.map((s) => s.actualWeight), [40, 50, 50]);
    });

    test("the next set's reps set by hand stay; its weight moves with the rating as the untouched sets' (F228)",
        () async {
      final c = await start([legPress]);
      final e = c.exercises.single;
      await log(c, e);
      c.updateDraft(e, reps: 12);
      await c.rateLastSet(e, null, effort: Effort.easy);
      expect(e.progression!.calibrating, isTrue);
      expect(rows(c, e).skip(1), [(12, 45.0), (10, 45.0)], reason: 'only its reps were set by hand');
      expect(c.draftOf(e).weightKg, 45, reason: 'the dock too');
    });

    test("a later row's reps set by hand keep following the ratings for its weight; a weight set by hand stays (F228)",
        () async {
      final c = await start([legPress.copyWith(targetSets: 4)]);
      final e = c.exercises.single;
      c.updateDraft(e, reps: 12, row: (setNumber: 3, side: null));
      c.updateDraft(e, weight: 45, row: (setNumber: 4, side: null));
      c.updateDraft(e, reps: 11, row: (setNumber: 4, side: null));
      // Set 1 short of its 10, then rated Hard: a step off.
      c.updateDraft(e, reps: 8);
      await log(c, e);
      expect(rows(c, e).skip(1), [(10, 40.0), (12, 40.0), (11, 45.0)]);
      expect(await c.rateLastSet(e, null, effort: Effort.hard), isNull);
      expect(rows(c, e).skip(1), [(10, 35.0), (12, 35.0), (11, 45.0)],
          reason: 'set 3 keeps its 12 reps at the weight found; set 4 keeps the 45 set on it');
    });

    test('a warm-up set by hand leaves it going', () async {
      final c = await start([legPress.copyWith(warmupSets: 1)]);
      final e = c.exercises.single;
      c.updateDraft(e, weight: 20, row: (setNumber: 1, side: null));
      expect(e.progression!.calibrating, isTrue);
    });

    test('undoing the rated set takes its rating back', () async {
      final c = await start([legPress]);
      final e = c.exercises.single;
      await log(c, e);
      await c.rateLastSet(e, null, effort: Effort.easy);
      await log(c, e);
      await c.rateLastSet(e, null, effort: Effort.easy);
      expect(rows(c, e).last, (10, 50.0));
      expect(await c.undoLastLog()!.saved, isNull);
      expect(rows(c, e).skip(1), [(10, 45.0), (10, 45.0)], reason: "set 1's Easy is the newest rating");
    });

    test('a rating that fails to save takes its step back', () async {
      final c = await start([legPress]);
      final e = c.exercises.single;
      await log(c, e);
      repo.failUpdate = true;
      final saving = c.rateLastSet(e, null, effort: Effort.easy);
      expect(rows(c, e).last, (10, 45.0), reason: 'shown at once');
      expect(await saving, isNotNull);
      expect(rows(c, e).last, (10, 40.0));
    });

    test('RPE ratings, and an Intermediate, never calibrate', () async {
      final rpe = ProgressionSettings.preset(ExperienceLevel.intermediate);
      final c = await ActiveSessionController.start(
        repo: repo,
        routine: routine,
        items: const [legPress],
        library: library,
        plans: await SessionPlanner.load(repo, items: const [legPress], library: library, settings: rpe),
        progression: rpe,
      );
      final e = c.exercises.single;
      expect(e.progression!.calibration, isNull);
      expect(e.progression!.suggestion.reason, const ProgressionReason.firstTime(reps: 10, repsMax: 12, weighted: true));
      await log(c, e);
      await c.rateLastSet(e, 6);
      expect(rows(c, e).last, (10, 40.0));
    });
  });

  test('a resumed workout keeps its plans, so the sets still to do follow them', () async {
    await finished('seed-back-squat', 100, [5, 5, 5]);
    await finished('seed-leg-press', 40, [12, 12, 12]);
    final first = await start([squat, legPress]);
    await log(first, first.exercises.first);
    final settings = ProgressionSettings.preset(ExperienceLevel.beginner);
    final plans = await SessionPlanner.load(repo, items: const [squat, legPress], library: library, settings: settings);
    final c = ActiveSessionController.resume(
      repo: repo,
      session: first.session,
      sets: [...first.exercises.first.sets],
      routine: routine,
      items: const [squat, legPress],
      library: library,
      previous: await PreviousPerformance.load(repo,
          exerciseIds: {'seed-back-squat', 'seed-leg-press'}, routineId: routine.id),
      plans: plans,
      progression: settings,
    );
    expect(c.exercises.first.progression?.applied, isTrue);
    expect(rows(c, c.exercises.first), [(5, 105.0), (5, 105.0), (5, 105.0)],
        reason: 'set 3 too, not last time\'s 100');
    expect(c.exercises.last.progression?.applied, isTrue);
    expect(rows(c, c.exercises.last), [(10, 45.0), (10, 45.0), (10, 45.0)]);
  });
}
