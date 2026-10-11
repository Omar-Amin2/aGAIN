// The merge of main into p5b: P5b's "Replace exercise" (the workout's
// switch and the finish's replace) on P8's schema v6. A hold (the abs
// group's Plank) stays out of the like-for-like list while the workout logs
// reps only (`TimedSets` off), a switch plans the new exercise the way it is
// logged, and the routine row a replace writes meets v6's CHECKs and keeps
// the item's set plan, while its time, distance and training max (the old
// exercise's, like its weight) go.
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:workout_tracker/config/timed_sets.dart';
import 'package:workout_tracker/db/database_helper.dart';
import 'package:workout_tracker/db/repositories/exercise_repository.dart';
import 'package:workout_tracker/db/repositories/routine_repository.dart';
import 'package:workout_tracker/db/repositories/session_repository.dart';
import 'package:workout_tracker/models/exercise.dart';
import 'package:workout_tracker/models/experience_level.dart';
import 'package:workout_tracker/models/routine.dart';
import 'package:workout_tracker/models/routine_exercise.dart';
import 'package:workout_tracker/models/set_entry.dart';
import 'package:workout_tracker/models/set_plan.dart';
import 'package:workout_tracker/models/set_type.dart';
import 'package:workout_tracker/services/prefill_policy.dart';
import 'package:workout_tracker/services/routine_change_set.dart';
import 'package:workout_tracker/state/active_session_controller.dart';
import 'package:workout_tracker/state/routine_store.dart';
import 'package:workout_tracker/state/session_layout_store.dart';
import 'package:workout_tracker/state/training_defaults.dart';
import 'package:workout_tracker/utils/units.dart';

import '../support/harness.dart';

void main() {
  late DatabaseHelper helper;
  late Map<String, Exercise> library;
  final routine = Routine(id: 'r1', name: 'Core', createdAt: DateTime(2026));

  /// Plank planned by its time (a v6 target: 0 reps, 45 s), from a backup
  /// or a newer build.
  const timedPlank = RoutineExercise(
    id: 'i-plank',
    routineId: 'r1',
    exerciseId: 'fedb-Plank',
    targetSets: 3,
    targetReps: 0,
    targetWeight: 0,
    orderInRoutine: 0,
    restSeconds: 60,
    targetDurationSeconds: 45,
  );

  /// Cable Crunch 3 × 12–15 at 25 kg.
  const crunch = RoutineExercise(
    id: 'i-crunch',
    routineId: 'r1',
    exerciseId: 'seed-cable-crunch',
    targetSets: 3,
    targetReps: 12,
    targetRepsMax: 15,
    targetWeight: 25,
    orderInRoutine: 1,
    restSeconds: 60,
    progression: ProgressionRule.doubleProgression,
  );

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    helper = await openTestDatabase(library: bundledLibrary);
    library = {for (final e in await ExerciseRepository(helper.db).getAll()) e.id: e};
    await helper.db.insert('routines', routine.toMap());
  });

  // These tests were written with timed sets off, as v6 shipped before
  // p8b; those about time turn it on.
  setUp(() => TimedSets.enabled = false);
  tearDown(() => TimedSets.enabled = true);

  DraftSeed fresh(Exercise e, WeightUnit unit) =>
      TrainingDefaults.freeformDraft(level: ExperienceLevel.beginner, exercise: e, unit: unit);

  /// [items] saved into the v6 database: throws if a CHECK refuses one.
  Future<List<RoutineExercise>> saved(List<RoutineExercise> items) async {
    final repo = RoutineRepository(helper.db);
    await repo.save(routine, items);
    return repo.getItems(routine.id);
  }

  group('the like-for-like list', () {
    test('a hold or cardio is left out while the workout logs reps only; in once it logs time', () {
      final plank = library['fedb-Plank']!;
      expect(ActiveSessionController.fitsSwapList(plank), isFalse);
      expect(ActiveSessionController.fitsSwapList(library['fedb-Crunches']!), isTrue);
      expect(ActiveSessionController.fitsSwapList(library['fedb-Dead_Bug']!), isTrue, reason: 'bodyweight reps');
      expect(ActiveSessionController.fitsSwapList(library['seed-cable-crunch']!), isTrue);
      TimedSets.enabled = true;
      expect(ActiveSessionController.fitsSwapList(plank), isTrue);
    });
  });

  group("a switched card's targets follow how the new exercise is logged", () {
    test('a reps item onto a hold keeps its reps while the workout logs reps; by time once it logs time',
        () async {
      final plank = library['fedb-Plank']!;
      final reps = ActiveSessionController.switchedTarget(crunch, plank, freshDraft: fresh, unit: WeightUnit.kg);
      expect((reps.targetReps, reps.targetRepsMax, reps.targetDurationSeconds), (12, 15, null));

      TimedSets.enabled = true;
      final timed = ActiveSessionController.switchedTarget(crunch, plank, freshDraft: fresh, unit: WeightUnit.kg);
      expect((timed.targetReps, timed.targetRepsMax, timed.targetDurationSeconds, timed.targetDistanceM),
          (0, null, TimedSets.defaultHoldSeconds, null));
      expect(timed.id, crunch.id, reason: "the item's own id: the tables and the finish go by it");
      // Both rows are v6 rows.
      await saved([reps.copyWith(id: 'a', orderInRoutine: 0), timed.copyWith(id: 'b', orderInRoutine: 1)]);
    });

    test("an item planned by time onto a reps exercise gets the level's reps and no time, as a v6 row",
        () async {
      final crunches = library['fedb-Crunches']!;
      final t = ActiveSessionController.switchedTarget(timedPlank, crunches, freshDraft: fresh, unit: WeightUnit.kg);
      expect((t.targetReps, t.targetDurationSeconds, t.targetDistanceM, t.targetSets), (10, null, null, 3));
      expect(t.exerciseId, 'fedb-Crunches');
      final rows = await saved([t]);
      expect(rows.single.targetReps, 10);
      // Switched back to its own exercise, the card is the item's again.
      expect(ActiveSessionController.switchedTarget(timedPlank, library['fedb-Plank']!,
              freshDraft: fresh, unit: WeightUnit.kg)
          .toMap(), timedPlank.toMap());
    });

    test('cardio once the workout logs time: a reps item gets a time, a timed one keeps its own', () async {
      final treadmill = library['fedb-Running_Treadmill']!;
      final rowing = library['fedb-Rowing_Stationary']!;
      expect(treadmill.tracking.usesReps, isFalse, reason: 'the library files it as cardio');
      // While the workout logs reps only, a reps item stays reps.
      final off = ActiveSessionController.switchedTarget(crunch, treadmill, freshDraft: fresh, unit: WeightUnit.kg);
      expect((off.targetReps, off.targetDurationSeconds), (12, null));

      TimedSets.enabled = true;
      expect(ActiveSessionController.fitsSwapList(treadmill), isTrue);
      final fromReps = ActiveSessionController.switchedTarget(crunch, treadmill, freshDraft: fresh, unit: WeightUnit.kg);
      expect((fromReps.targetReps, fromReps.targetRepsMax, fromReps.targetDurationSeconds, fromReps.targetDistanceM),
          (0, null, TimedSets.defaultCardioSeconds, null), reason: 'not "3 × 12" on a treadmill');

      // A run planned by its distance stays a run of that distance; by its
      // time, that time.
      final run = const RoutineExercise(
        id: 'i-run',
        routineId: 'r1',
        exerciseId: 'fedb-Running_Treadmill',
        targetSets: 1,
        targetReps: 0,
        targetWeight: 0,
        orderInRoutine: 2,
        restSeconds: 60,
        targetDistanceM: 5000,
      );
      final byDistance = ActiveSessionController.switchedTarget(run, rowing, freshDraft: fresh, unit: WeightUnit.kg);
      expect((byDistance.targetReps, byDistance.targetDurationSeconds, byDistance.targetDistanceM), (0, null, 5000.0));
      final byTime = ActiveSessionController.switchedTarget(
          run.copyWith(targetDistanceM: () => null, targetDurationSeconds: () => 1500), rowing,
          freshDraft: fresh, unit: WeightUnit.kg);
      expect((byTime.targetReps, byTime.targetDurationSeconds, byTime.targetDistanceM), (0, 1500, null));
      // A hold goes no distance: a run switched to the Plank is held for
      // its time, or the hold's default.
      final held = ActiveSessionController.switchedTarget(run, library['fedb-Plank']!, freshDraft: fresh, unit: WeightUnit.kg);
      expect((held.targetReps, held.targetDurationSeconds, held.targetDistanceM), (0, TimedSets.defaultHoldSeconds, null));
      // A hold's own time onto cardio is kept.
      final plankToRow = ActiveSessionController.switchedTarget(timedPlank, rowing, freshDraft: fresh, unit: WeightUnit.kg);
      expect((plankToRow.targetReps, plankToRow.targetDurationSeconds), (0, 45));
      await saved([
        for (final (i, t) in [fromReps, byDistance, byTime, held, plankToRow].indexed)
          t.copyWith(id: 'c$i', orderInRoutine: i),
      ]);
    });

    test('in the workout: the switched card can be logged, and its sets are v6 rows', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final repo = SessionRepository(helper.db);
      final c = await ActiveSessionController.start(
        repo: repo,
        routine: routine,
        items: const [timedPlank],
        library: library,
        freshDraft: fresh,
        layouts: SessionLayoutStore(prefs),
      );
      final plank = c.exercises.single;
      expect(c.nextUpLabel(WeightUnit.kg), 'Plank · Set 1 · 0:45');
      expect(c.nextUpLoggable, isTrue, reason: 'a hold planned by time logs its time (any TimedSets: p8b)');
      expect(c.switchExercise(plank, library['fedb-Crunches']!), isNull);
      final crunches = c.exercises.single;
      expect(c.nextUpLabel(WeightUnit.kg), 'Crunches · Set 1 · 10 reps', reason: 'bodyweight reps, as the table shows them');
      expect(c.nextUpLoggable, isTrue, reason: 'Complete set is offered on the lock screen again');
      final outcome = c.logNext(crunches)!;
      expect(await outcome.saved, isNull);
      final stored = await repo.getSetsForSession(c.session.id);
      expect((stored.single.exerciseId, stored.single.actualReps, stored.single.durationSeconds),
          ('fedb-Crunches', 10, null));
      c.dispose();
    });
  });

  group("the finish's replace on a v6 item", () {
    SetEntry set(String exercise, int n, int reps, double kg, {int? seconds}) => SetEntry(
          id: '$exercise-$n',
          sessionId: 'w',
          exerciseId: exercise,
          actualReps: reps,
          actualWeight: kg,
          setNumber: n,
          durationSeconds: seconds,
        );

    RoutineChangeSet changes(RoutineExercise item, List<SetEntry> sets, String to) => RoutineChangeSet.compute(
          routine: routine,
          items: [item],
          sets: sets,
          plan: SessionPlan([
            PlannedExercise(
                exerciseId: to, itemId: item.id, rows: const [SetType.normal, SetType.normal, SetType.normal],
                restSeconds: item.restSeconds),
          ]),
          restFor: (_) => 90,
        );

    test('a hold planned by time replaced by crunches: reps, no time, a row v6 takes', () async {
      final cs = changes(timedPlank, [for (var n = 1; n <= 3; n++) set('fedb-Crunches', n, 15, 0)], 'fedb-Crunches');
      final replace = cs.changes.singleWhere((c) => c.kind == RoutineChangeKind.replace);
      expect((replace.toReps, replace.toDurationSeconds, replace.toDistanceM), (15, null, null));
      final after = cs.apply([timedPlank], cs.defaultSelection).single;
      expect((after.exerciseId, after.targetReps, after.targetDurationSeconds), ('fedb-Crunches', 15, null));
      final rows = await saved([after]);
      expect(rows.single.toMap(), after.toMap());
    });

    test("a 5/3/1 item keeps its set plan, on a training max from today's sets on the new exercise", () async {
      final plan = SetPlan(const [
        PlannedSet(reps: 5, percent: 65),
        PlannedSet(reps: 5, percent: 75),
        PlannedSet(reps: 5, percent: 85, amrap: true),
      ]);
      final bench = const RoutineExercise(
        id: 'i-bench',
        routineId: 'r1',
        exerciseId: 'seed-bench-press',
        targetSets: 3,
        targetReps: 5,
        targetWeight: 80,
        orderInRoutine: 0,
        restSeconds: 180,
        progression: ProgressionRule.linear,
      ).copyWith(setPlan: () => plan, trainingMaxKg: () => 100);
      final stored = (await saved([bench])).single;
      final cs = changes(stored, [for (var n = 1; n <= 3; n++) set('fedb-Dumbbell_Bench_Press', n, 5, 30)],
          'fedb-Dumbbell_Bench_Press');
      final after = cs.apply([stored], cs.defaultSelection).single;
      expect((after.exerciseId, after.targetReps, after.targetWeight), ('fedb-Dumbbell_Bench_Press', 5, 30.0));
      expect(after.setPlan, plan, reason: "the slot's sets, reps and AMRAP");
      expect(after.toMap()['set_plan'], stored.toMap()['set_plan'], reason: 'its stored text as it was');
      expect(after.trainingMaxKg, closeTo(30 * 100 / 85, 0.01),
          reason: "100 kg was the barbell's; today's heaviest set, 30 kg, is the plan's 85%");
      expect(after.setPlan!.sets.last.weightKg(after.trainingMaxKg), closeTo(30, 0.01));
      expect((after.progression, after.restSeconds), (ProgressionRule.linear, 180));
      await saved([after]);

      // Replaced by a bodyweight move (no weight done): no training max to
      // be of, so the plan keeps its sets, reps and AMRAP at the item's
      // weight, and no set is left without a load.
      final dips = changes(stored, [for (var n = 1; n <= 3; n++) set('fedb-Parallel_Bar_Dip', n, 8, 0)],
          'fedb-Parallel_Bar_Dip');
      final bw = dips.apply([stored], dips.defaultSelection).single;
      expect((bw.exerciseId, bw.trainingMaxKg, bw.setPlan!.usesTrainingMax), ('fedb-Parallel_Bar_Dip', null, false));
      expect(bw.setPlan!.sets.map((s) => (s.reps, s.amrap)), [(5, false), (5, false), (5, true)]);
      expect((await saved([bw])).single.setPlan, bw.setPlan);

      // A plan without percentages keeps its stored text and no training max.
      final plain = stored.copyWith(
          setPlan: () => SetPlan(const [PlannedSet(reps: 5), PlannedSet(reps: 5), PlannedSet(reps: 5, amrap: true)]),
          trainingMaxKg: () => null);
      final noTm = changes(plain, [for (var n = 1; n <= 3; n++) set('fedb-Dumbbell_Bench_Press', n, 5, 30)],
          'fedb-Dumbbell_Bench_Press');
      final kept = noTm.apply([plain], noTm.defaultSelection).single;
      expect((kept.trainingMaxKg, kept.setPlan), (null, plain.setPlan));
    });

    test('new reps on an item whose top equals its reps (12–12, no range) clear the top: a row v6 takes',
        () async {
      // The builder used to save 12/12 when the bottom of 8–12 was set to 12.
      final flat = crunch.copyWith(targetReps: 12, targetRepsMax: () => 12);
      expect(flat.hasRange, isFalse);
      // Replaced by an exercise done for 15.
      final cs = changes(flat, [for (var n = 1; n <= 3; n++) set('fedb-Crunches', n, 15, 0)], 'fedb-Crunches');
      final after = cs.apply([flat], cs.defaultSelection).single;
      expect((after.targetReps, after.targetRepsMax), (15, null));
      await saved([after]);
      // Its own exercise done for 15: the target change (unticked) does the same.
      final own = changes(flat, [for (var n = 1; n <= 3; n++) set('seed-cable-crunch', n, 15, 25)], 'seed-cable-crunch');
      final target = own.changes.singleWhere((c) => c.kind == RoutineChangeKind.target);
      final moved = own.apply([flat], {target.id}).single;
      expect((moved.targetReps, moved.targetRepsMax), (15, null));
      await saved([moved]);
      // A real range keeps its top: only the weight moves.
      final ranged = changes(crunch, [for (var n = 1; n <= 3; n++) set('fedb-Crunches', n, 15, 0)], 'fedb-Crunches');
      final r = ranged.apply([crunch], ranged.defaultSelection).single;
      expect((r.targetReps, r.targetRepsMax), (12, 15));
    });

    test('a hold done without reps is planned by its time once the workout logs time, else not offered',
        () async {
      final sets = [for (var n = 1; n <= 3; n++) set('fedb-Plank', n, 0, 0, seconds: 40)];
      final off = changes(crunch, sets, 'fedb-Plank');
      expect(off.changes.where((c) => c.kind == RoutineChangeKind.replace), isEmpty,
          reason: '0 reps would break the metric CHECK');

      TimedSets.enabled = true;
      final on = changes(crunch, sets, 'fedb-Plank');
      final replace = on.changes.singleWhere((c) => c.kind == RoutineChangeKind.replace);
      expect((replace.toReps, replace.toDurationSeconds), (0, 40));
      final after = on.apply([crunch], on.defaultSelection).single;
      expect((after.targetReps, after.targetRepsMax, after.targetDurationSeconds), (0, null, 40));
      await saved([after]);
    });
  });

  test('the change set saved through RoutineStore writes the replace as a v6 row', () async {
    final store = RoutineStore(RoutineRepository(helper.db));
    await store.load();
    await store.save(routine, const [timedPlank]);
    final cs = RoutineChangeSet.compute(
      routine: routine,
      items: store.itemsFor(routine.id),
      sets: [
        for (var n = 1; n <= 3; n++)
          SetEntry(
              id: 's$n', sessionId: 'w', exerciseId: 'fedb-Dead_Bug', actualReps: 12, actualWeight: 0, setNumber: n),
      ],
      plan: const SessionPlan([
        PlannedExercise(
            exerciseId: 'fedb-Dead_Bug',
            itemId: 'i-plank',
            rows: [SetType.normal, SetType.normal, SetType.normal],
            restSeconds: 60),
      ]),
      restFor: (_) => 90,
    );
    expect(await cs.save(store, cs.defaultSelection), isNull);
    final item = store.itemsFor(routine.id).single;
    expect((item.id, item.exerciseId, item.targetReps, item.targetDurationSeconds), ('i-plank', 'fedb-Dead_Bug', 12, null));
  });
}
