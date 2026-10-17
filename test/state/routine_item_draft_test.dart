import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/db/repositories/exercise_repository.dart';
import 'package:workout_tracker/db/seed_data.dart';
import 'package:workout_tracker/models/exercise.dart';
import 'package:workout_tracker/models/exercise_tracking.dart';
import 'package:workout_tracker/models/experience_level.dart';
import 'package:workout_tracker/models/rest_plan.dart';
import 'package:workout_tracker/models/routine.dart';
import 'package:workout_tracker/models/routine_exercise.dart';
import 'package:workout_tracker/models/set_entry.dart';
import 'package:workout_tracker/models/set_plan.dart';
import 'package:workout_tracker/state/routine_item_draft.dart';
import 'package:workout_tracker/utils/units.dart';
import 'package:workout_tracker/widgets/routine_builder/routine_rest.dart';

import '../support/harness.dart';

/// The routine builder's editing model (roadmap §3.8, hevy-reference H16):
/// rows, the shared target, the rest plan kept at full length, and what it
/// saves as.
void main() {
  const item = RoutineExercise(
    id: 'item-1',
    routineId: 'routine-1',
    exerciseId: 'seed-bench-press',
    targetSets: 4,
    targetReps: 8,
    targetRepsMax: 12,
    targetWeight: 41.25,
    orderInRoutine: 2,
    restSeconds: 120,
    targetRpe: 8.5,
    progression: ProgressionRule.doubleProgression,
    warmupSets: 2,
    setRestOverrides: [null, null, 180],
    nextRestSeconds: 0,
    supersetGroup: 1,
  );

  RoutineExercise save(RoutineItemDraft d, {int order = 2}) =>
      d.toItem(routineId: 'routine-1', order: order, newId: () => 'new-id');

  test('it starts from the item, and saving it untouched gives the item back', () {
    final d = RoutineItemDraft(item);
    expect([d.sets, d.warmupSets, d.reps, d.repsMax, d.weightKg], [4, 2, 8, 12, 41.25]);
    expect(d.repsLabel, '8–12');
    expect(d.rest, item.rest);
    expect(save(d).toMap(), item.toMap());
  });

  test('rows: a set added, made a warm-up, back, removed; with the limits and their messages', () {
    final d = RoutineItemDraft(item);
    var notified = 0;
    d.addListener(() => notified++);

    expect(d.addSet(), isTrue);
    expect(d.toWarmup(4), isNull);
    expect([d.sets, d.warmupSets], [4, 3]);
    expect(d.toWorking(0), isNull);
    expect([d.sets, d.warmupSets], [5, 2]);
    expect(d.removeSet(0), isNull);
    d.removeWarmup(1);
    expect([d.sets, d.warmupSets], [4, 1]);
    expect(notified, 5);

    // The last working set stays.
    final one = RoutineItemDraft(item.copyWith(targetSets: 1));
    expect(one.removeSet(0), RoutineItemDraft.lastSetMessage);
    expect(one.toWarmup(0), RoutineItemDraft.lastSetMessage);
    expect(one.sets, 1);
    // No more than the column's 10 warm-ups.
    final ten = RoutineItemDraft(item.copyWith(warmupSets: RoutineExercise.maxWarmupSets));
    expect(ten.toWarmup(0), 'At most 10 warm-up sets.');
    expect(ten.warmupSets, 10);
    // No more than the old Sets field took.
    final full = RoutineItemDraft(item.copyWith(targetSets: RoutineItemDraft.maxSets));
    expect(full.addSet(), isFalse);
  });

  test('a removed row comes back with its identity on Undo', () {
    final d = RoutineItemDraft(item);
    final tokens = d.workTokens;
    final before = d.rows;
    d.removeSet(1);
    expect(d.workTokens, [tokens[0], tokens[2], tokens[3]], reason: 'the row swiped is the one gone');
    d.restoreRows(before);
    expect(d.workTokens, tokens);
  });

  test('a fixed count, a range, and reps past the top of a range', () {
    final d = RoutineItemDraft(item);
    d.setReps(10);
    expect([d.reps, d.repsMax], [10, 12], reason: 'a new bottom keeps the top');
    d.setReps(15);
    expect([d.reps, d.repsMax], [15, null], reason: 'past the top: a fixed count (the CHECK)');
    d.setRange(8, 12);
    d.setReps(12);
    expect([d.reps, d.repsMax, d.repsLabel], [12, null, '12'],
        reason: 'at the top: a fixed count, not 12–12 (new reps on it at the finish would break the CHECK)');
    d.setRange(8, 12);
    expect(d.repsLabel, '8–12');
    d.setRange(8, null);
    expect([d.reps, d.repsMax, d.hasRange], [8, null, false]);
    // A stored top no higher than the bottom is no range to keep.
    final flat = RoutineItemDraft(item.copyWith(targetRepsMax: () => 8));
    expect(flat.repsLabel, '8');
    flat.setReps(6);
    expect(flat.repsMax, isNull);
  });

  test('rest: box 1 keeps every per-set value, box k writes only k, and an override equal to '
      'box 1 stays the box\'s own', () {
    final d = RoutineItemDraft(item.copyWith(setRestOverrides: const []));
    d.setDefaultRest(90);
    d.setSetRest(3, 90);
    expect(d.rest.overrides, [null, null, 90]);
    expect(d.rest.customCount(4), 1, reason: 'equal to box 1, still custom');
    d.setDefaultRest(150);
    expect(d.rest.afterWorkingSet(2), 150, reason: 'a ghost follows box 1');
    expect(d.rest.afterWorkingSet(3), 90, reason: 'a box of its own doesn\'t');
    d.setNextRest(null);
    expect(d.rest.nextSeconds, isNull);
    d.setSetRest(3, null);
    expect(d.rest.overrideFor(3), isNull);
  });

  test('the per-set rest keeps its full length while the sets go down, and saving drops what is '
      'past the last set', () {
    final d = RoutineItemDraft(item);
    d.removeSet(3);
    d.removeSet(2);
    expect(d.rest.overrides, [null, null, 180], reason: 'kept in the draft');
    expect(d.rest.customCount(d.sets), 0, reason: 'hidden');
    d.addSet();
    d.addSet();
    expect(d.rest.overrideFor(3), 180, reason: '4 → 2 → 4 brings it back');
    d.removeSet(3);
    d.removeSet(2);
    final saved = save(d);
    expect(saved.setRestOverrides, isEmpty);
    expect(saved.toMap()['set_rest_seconds'], isNull);
    expect(saved.nextRestSeconds, 0, reason: '→ Next is its own column');
  });

  test('saving keeps what the builder doesn\'t edit; a new item gets an id and the routine', () {
    final d = RoutineItemDraft(item);
    d.setWeight(45);
    final saved = save(d, order: 0);
    expect(saved.id, 'item-1');
    expect(saved.orderInRoutine, 0);
    expect(saved.targetWeight, 45);
    expect([saved.targetRpe, saved.progression, saved.supersetGroup],
        [8.5, ProgressionRule.doubleProgression, 1]);

    final fresh = RoutineItemDraft(
        newRoutineItem(seedExercises.first, restSeconds: 120, level: ExperienceLevel.intermediate, advancedTargets: true),
        isNew: true);
    final added = fresh.toItem(routineId: 'routine-9', order: 3, newId: () => 'new-id');
    expect([added.id, added.routineId, added.orderInRoutine], ['new-id', 'routine-9', 3]);
  });

  test('new items: the level\'s targets (TrainingDefaults), no warm-ups, the rest given (clamped)',
      () {
    // The bench is a big lift (a barbell compound), the curl isn't.
    final bench = seedExercises.firstWhere((e) => e.id == 'seed-bench-press');
    final curl = seedExercises.firstWhere((e) => e.id == 'seed-bicep-curl');
    List<Object?> targets(RoutineExercise i) =>
        [i.targetSets, i.targetReps, i.targetRepsMax, i.targetRpe, i.targetWeight, i.warmupSets];

    final beginner = newRoutineItem(bench, restSeconds: 120, level: ExperienceLevel.beginner, advancedTargets: false);
    expect(beginner.exerciseId, bench.id);
    expect(targets(beginner), [3, 10, null, null, 20.0, 0], reason: "3 × 10 at the bar's 20 kg");
    expect(newRoutineItem(curl, restSeconds: 90, level: ExperienceLevel.beginner, advancedTargets: false).targetWeight, 5,
        reason: 'a dumbbell starts at 5 kg');
    expect(
        newRoutineItem(bench, restSeconds: 90, level: ExperienceLevel.beginner, advancedTargets: false, unit: WeightUnit.lb)
            .targetWeight,
        closeTo(20.41, 0.01),
        reason: '45 lb, stored in kg');

    expect(targets(newRoutineItem(bench, restSeconds: 120, level: ExperienceLevel.intermediate, advancedTargets: true)),
        [3, 6, 10, null, 0.0, 0],
        reason: 'no history: 0 for the lifter to type over');
    expect(targets(newRoutineItem(curl, restSeconds: 90, level: ExperienceLevel.intermediate, advancedTargets: true)),
        [3, 8, 12, null, 0.0, 0]);
    expect(targets(newRoutineItem(bench, restSeconds: 180, level: ExperienceLevel.advanced, advancedTargets: true)),
        [3, 5, 8, 8.0, 0.0, 0],
        reason: '5–8 @ RPE 8 for a big lift');

    // The flag, not the level, decides the shape: without Advanced targets
    // the builder can't set or clear a range, so a range starts as its
    // bottom, with no target RPE.
    expect(targets(newRoutineItem(bench, restSeconds: 120, level: ExperienceLevel.intermediate,
            advancedTargets: false)),
        [3, 6, null, null, 0.0, 0]);
    expect(targets(newRoutineItem(curl, restSeconds: 90, level: ExperienceLevel.intermediate,
            advancedTargets: false)),
        [3, 8, null, null, 0.0, 0]);
    expect(targets(newRoutineItem(bench, restSeconds: 180, level: ExperienceLevel.advanced,
            advancedTargets: false)),
        [3, 5, null, null, 0.0, 0],
        reason: 'no hidden target RPE either');
    expect(targets(newRoutineItem(bench, restSeconds: 90, level: ExperienceLevel.beginner,
            advancedTargets: true)),
        [3, 10, null, null, 20.0, 0],
        reason: "a Beginner with the flag on still starts at the level's 3 × 10");

    // The last top set's weight at every level.
    const top = SetEntry(
        id: 's', sessionId: 'w', exerciseId: 'seed-bench-press', actualReps: 5, actualWeight: 82.5,
        setNumber: 2);
    for (final level in ExperienceLevel.values) {
      expect(newRoutineItem(bench,
              restSeconds: 120, level: level, advancedTargets: level != ExperienceLevel.beginner, lastTopSet: top).targetWeight, 82.5);
    }

    final fresh = newRoutineItem(bench, restSeconds: 120, level: ExperienceLevel.intermediate, advancedTargets: true);
    expect([fresh.restSeconds, fresh.progression], [120, null], reason: 'NULL resolves by level');
    expect(newRoutineItem(bench, restSeconds: 5000, level: ExperienceLevel.beginner, advancedTargets: false).restSeconds, 900);
  });

  test('the rule and the target RPE: Auto is none of its own, RPE in half steps from 5 to 10, both saved', () {
    final d = RoutineItemDraft(item);
    var notified = 0;
    d.addListener(() => notified++);
    expect((d.rule, d.targetRpe), (ProgressionRule.doubleProgression, 8.5));

    d.setRule(ProgressionRule.rpe);
    d.setTargetRpe(7.3);
    expect((d.rule, d.targetRpe), (ProgressionRule.rpe, 7.5), reason: 'the nearest half step');
    expect((save(d).progression, save(d).targetRpe), (ProgressionRule.rpe, 7.5));
    expect((d.target.progression, d.target.targetRpe), (ProgressionRule.rpe, 7.5), reason: 'the ramp\'s item too');
    d.setTargetRpe(11);
    expect(d.targetRpe, 10, reason: "the column's CHECK");
    d.setTargetRpe(3);
    expect(d.targetRpe, 5);

    d
      ..setRule(null)
      ..setTargetRpe(null);
    final none = save(d);
    expect((none.progression, none.targetRpe), (null, null));
    expect(none.toMap()['progression'], isNull, reason: 'Auto: the level decides when it runs');
    expect(notified, 6);
    d
      ..setRule(null)
      ..setTargetRpe(null);
    expect(notified, 6, reason: 'no change, no notice');
  });

  // The merge of main into p8: P4's draft builds on the item it opened
  // (base.copyWith), so schema v6's columns survive it, the set plan's
  // stored text included when this build reads it only in part or not at
  // all (RoutineExercise's Expando).
  test("a v6 item's time, distance, set plan and training max survive the draft, edited or not",
      () {
    final readable = SetPlan(const [
      PlannedSet(reps: 5, percent: 65),
      PlannedSet(reps: 5, percent: 75),
      PlannedSet(reps: 5, percent: 85, amrap: true),
    ]);
    final v6 = item.copyWith(
      targetDurationSeconds: () => 40,
      targetDistanceM: () => 20,
      setPlan: () => readable,
      trainingMaxKg: () => 100,
    );
    // A newer build's key, and a plan this build refuses (a 250% set).
    const newerPlan = '[{"reps":3,"pct":90,"amrap":true,"tempo":"31X1"}]';
    const unreadable = '[{"reps":1,"pct":250}]';
    for (final text in [null, newerPlan, unreadable]) {
      final stored = RoutineExercise.fromMap({...v6.toMap(), 'set_plan': ?text});
      expect(stored.toMap()['set_plan'], text ?? readable.encode(), reason: 'as read');
      final untouched = save(RoutineItemDraft(stored));
      expect(untouched.toMap(), stored.toMap(), reason: '$text: saved unchanged');

      // An edit that doesn't touch the plan keeps it as stored.
      final edited = RoutineItemDraft(stored)..setWeight(70);
      final after = save(edited).toMap();
      expect(after, {...stored.toMap(), 'target_weight': 70.0}, reason: '$text: only what the card edits');
      expect([after['target_duration_seconds'], after['target_distance_m'], after['training_max_kg']],
          [40, 20.0, 100.0]);
      expect(after['set_plan'], text ?? readable.encode());
    }
  });

  test('p8d: a set plan is edited set by set: a set added repeats the last, AMRAP and percent are its own', () {
    final plan = SetPlan(const [
      PlannedSet(reps: 5, percent: 65),
      PlannedSet(reps: 5, percent: 75),
      PlannedSet(reps: 5, percent: 85, amrap: true),
    ]);
    final draft = RoutineItemDraft(item.copyWith(targetSets: 3, targetReps: 5, setPlan: () => plan, trainingMaxKg: () => 100));
    expect(draft.plan, plan);
    draft
      ..setPlannedSet(0, const PlannedSet(reps: 3, percent: 70))
      ..addSet();
    expect(draft.plan!.sets.last, const PlannedSet(reps: 5, percent: 85, amrap: true));
    expect(draft.removeSet(1), isNull);
    final saved = save(draft);
    expect(saved.targetSets, 3);
    expect(saved.targetReps, 3, reason: "the plan's first set stands for it");
    expect(saved.setPlan!.repsSummary, '3 · 5+ · 5+');
    expect(saved.trainingMaxKg, 100);

    final back = RoutineItemDraft(saved)..clearPlan();
    final plain = save(back);
    expect((plain.setPlan, plain.trainingMaxKg, plain.targetReps), (null, null, 3));

    final started = RoutineItemDraft(item.copyWith(targetSets: 2, targetReps: 8))..startPlan();
    expect(save(started).setPlan!.repsSummary, '8 · 8');
  });

  // The merge of main into p8: P5a's new-item targets on P4's builder go
  // into schema v6's routine_exercises, whose rebuild added a metric CHECK
  // (reps, a time or a distance above 0) and `target_reps >= 0`.
  test('every bundled exercise, at every level and either shape, saves as a row v6 accepts',
      () async {
    final helper = await openTestDatabase(library: bundledLibrary);
    final db = helper.db;
    final exercises = await ExerciseRepository(db).getAll();
    expect(exercises, hasLength(greaterThan(800)));
    await db.insert('routines', Routine(id: 'r', name: 'All', createdAt: DateTime(2026)).toMap());
    var n = 0;
    final batch = db.batch();
    for (final e in exercises) {
      for (final level in ExperienceLevel.values) {
        for (final advanced in [false, true]) {
          for (final unit in WeightUnit.values) {
            final item = RoutineItemDraft(
                    newRoutineItem(e,
                        restSeconds: 90, level: level, advancedTargets: advanced, unit: unit),
                    isNew: true)
                .toItem(routineId: 'r', order: n, newId: () => 'i${n++}');
            final row = item.toMap();
            if (e.tracking.usesReps) {
              expect(item.targetReps, greaterThan(0), reason: '${e.id} ${level.name}');
              expect([row['target_duration_seconds'], row['target_distance_m']], [null, null],
                  reason: 'reps, no time');
            } else {
              // A hold or a run aims at its time (p8b): 0 reps.
              expect(item.targetReps, 0, reason: '${e.id} ${level.name}');
              expect(row['target_duration_seconds'], greaterThan(0), reason: '${e.id} ${level.name}');
            }
            expect([row['set_plan'], row['training_max_kg']], [null, null],
                reason: 'no set plan or training max from the builder');
            batch.insert('routine_exercises', row);
          }
        }
      }
    }
    // One CHECK refused would throw here.
    await batch.commit(noResult: true);
    expect((await db.rawQuery('SELECT COUNT(*) AS n FROM routine_exercises')).single['n'], n);
  });

  test('an edit that changes nothing doesn\'t notify', () {
    final d = RoutineItemDraft(item);
    var notified = 0;
    d.addListener(() => notified++);
    d
      ..setWeight(41.25)
      ..setReps(8)
      ..setRange(8, 12)
      ..setDefaultRest(120)
      ..setSetRest(3, 180)
      ..setNextRest(0);
    expect(notified, 0);
    d.setSetRest(2, null);
    expect(notified, 0, reason: 'already empty');
  });

  test('a Beginner\'s card has custom rest when it rests other than the routine, or has per-set '
      'values or a → Next', () {
    RoutineItemDraft draft(RestPlan plan) => RoutineItemDraft(item.copyWith(
          restSeconds: plan.defaultSeconds,
          setRestOverrides: plan.overrides,
          nextRestSeconds: () => plan.nextSeconds,
        ));
    expect(draft(const RestPlan(defaultSeconds: 90)).hasCustomRest(90), isFalse);
    expect(draft(const RestPlan(defaultSeconds: 120)).hasCustomRest(90), isTrue);
    expect(draft(const RestPlan(defaultSeconds: 90, overrides: [null, 120])).hasCustomRest(90), isTrue);
    expect(draft(const RestPlan(defaultSeconds: 90, nextSeconds: 0)).hasCustomRest(90), isTrue);
    // Past the last set: nothing the workout would rest.
    expect(draft(const RestPlan(defaultSeconds: 90, overrides: [null, null, null, 120])).hasCustomRest(90),
        isFalse);
  });

  test('the routine\'s rest starts at the time most exercises share (design/rest.md §5.2)', () {
    expect(routineRestOf([], settingsDefault: 90), isNull);
    expect(routineRestOf([120, 90, 120], settingsDefault: 90), 120);
    expect(routineRestOf([120, 90], settingsDefault: 90), 90, reason: 'a tie: Settings\' if it is there');
    expect(routineRestOf([180, 120, 120, 180, 60], settingsDefault: 90), 180,
        reason: 'otherwise the first exercise\'s of the tied');
  });

  test("Replace exercise keeps the item's rows, rest and rule, at the new exercise's weight, planned as it "
      'is logged', () {
    const dumbbell = Exercise(id: 'db', name: 'Dumbbell Bench Press', muscleGroup: 'Chest', equipmentType: 'Dumbbell');
    const plank = Exercise(
        id: 'plank', name: 'Plank', muscleGroup: 'Core', equipmentType: 'Body', tracking: ExerciseTracking.duration);
    const run = Exercise(
        id: 'run', name: 'Run', muscleGroup: 'Cardio', equipmentType: 'None', tracking: ExerciseTracking.cardio);
    final planned = item.copyWith(
        setPlan: () => SetPlan(const [PlannedSet(reps: 5, percent: 65)]), trainingMaxKg: () => 120);
    final fresh = item.copyWith(targetWeight: 30, targetReps: 10, targetRepsMax: () => null);

    final swapped = replacedRoutineItem(planned, dumbbell, fresh: fresh);
    expect(swapped.id, item.id);
    expect(swapped.exerciseId, 'db');
    expect(swapped.targetWeight, 30, reason: "the new exercise's own, never the barbell's");
    expect(swapped.trainingMaxKg, isNull, reason: "a barbell's max says nothing about the dumbbell's");
    expect([swapped.targetSets, swapped.warmupSets, swapped.targetReps, swapped.targetRepsMax], [4, 2, 8, 12]);
    expect(swapped.setPlan, planned.setPlan, reason: "the plan's reps stay");
    expect([swapped.restSeconds, swapped.setRestOverrides, swapped.nextRestSeconds], [120, [null, null, 180], 0]);
    expect([swapped.supersetGroup, swapped.progression, swapped.targetRpe], [1, ProgressionRule.doubleProgression, 8.5]);

    // A reps item to a hold: the hold's own time.
    final hold = replacedRoutineItem(planned, plank,
        fresh: fresh.copyWith(targetReps: 0, targetWeight: 0, targetDurationSeconds: () => 45));
    expect([hold.targetReps, hold.targetRepsMax, hold.targetDurationSeconds, hold.setPlan], [0, null, 45, null]);
    expect(hold.targetSets, 4);

    // A timed item keeps its time; to a run, and back to reps.
    final timed = item.copyWith(targetReps: 0, targetRepsMax: () => null, targetDurationSeconds: () => 60);
    final ran = replacedRoutineItem(timed, run,
        fresh: fresh.copyWith(targetReps: 0, targetDurationSeconds: () => 600, targetDistanceM: () => 5000));
    expect([ran.targetDurationSeconds, ran.targetDistanceM], [60, null]);
    final back = replacedRoutineItem(timed, dumbbell, fresh: fresh);
    expect([back.targetReps, back.targetDurationSeconds, back.targetDistanceM], [10, null, null]);
  });

  test('Apply to all asks in the lifter\'s words', () {
    expect(applyAllTitle(90, 5), 'Apply 1:30 to 5 exercises?');
    expect(applyAllTitle(60, 1), 'Apply 1:00 to 1 exercise?');
    expect(appNextLabel(null), 'Use app setting (Same as sets)');
    expect(appNextLabel(0), 'Use app setting (Off)');
    expect(appNextLabel(150), 'Use app setting (2:30)');
  });
}
