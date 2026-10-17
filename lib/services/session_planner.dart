/// The workout's side of progression (roadmap §4.7 "UI", §4.8): which
/// suggestion each routine exercise has, whether its drafts follow it, and
/// a Beginner's first workout finding its weight set by set. Pure, but for
/// [SessionPlanner.load], which reads the history.
///
/// [SessionPlanner.seedFor] wraps `PrefillPolicy.seedFor`: a working set of
/// an exercise whose plan is applied starts at the suggestion
/// ([PrefillSource.suggested]), moved by today's change on the set before
/// it as last time's numbers would be; everything else is prefill as
/// before.
library;

import 'dart:math' as math;

import 'package:clock/clock.dart';

import '../db/repositories/session_repository.dart';
import '../models/exercise.dart';
import '../models/experience_level.dart';
import '../models/feature.dart';
import '../models/routine_exercise.dart';
import '../models/set_entry.dart';
import '../models/set_type.dart';
import '../state/routine_store.dart';
import '../state/training_profile.dart';
import '../utils/units.dart';
import 'prefill_policy.dart';
import 'previous_performance.dart';
import 'progression_service.dart';
import 'training_max_raise.dart';

/// A first workout finding its weight (§4.8): after each working set logged
/// the next sets start at [weightKg]. A value the lifter sets by hand doesn't
/// stop it (owner, F227): the row keeps it, and once logged it is what the
/// next rating steps from.
class Calibration {
  const Calibration({this.weightKg});

  /// What the next working sets start at, set by the newest working set
  /// logged; null until one is rated (the routine's start weight until
  /// then).
  final double? weightKg;

  @override
  bool operator ==(Object other) => other is Calibration && other.weightKg == weightKg;

  @override
  int get hashCode => weightKg.hashCode;

  @override
  String toString() => 'Calibration(${weightKg ?? '-'} kg)';
}

/// What the planner decided for one routine exercise of a workout: its
/// [suggestion], and whether its drafts follow it ([applied]). Immutable:
/// Use, Undo, a rating and an edit each give a new plan.
class ExercisePlan {
  const ExercisePlan({
    required this.item,
    required this.suggestion,
    this.applied = false,
    this.calibration,
  });

  /// The routine exercise it is for.
  final RoutineExercise item;
  final ProgressionSuggestion suggestion;

  /// Whether the working sets' drafts are the suggestion: by itself with
  /// `Feature.autoApplyProgression` (Beginners: "the draft is the plan",
  /// with Undo), after the chip's Use otherwise.
  final bool applied;

  /// Set for a first workout that calibrates; null otherwise.
  final Calibration? calibration;

  /// Whether ratings move the drafts (§4.8): the whole first workout.
  bool get calibrating => calibration != null;

  /// The chip's Use: the drafts follow the suggestion.
  ExercisePlan use() => _copy(applied: true);

  /// Undo: the drafts go back to last time's numbers (plain prefill).
  ExercisePlan undo() => _copy(applied: false);

  /// [set] (logged in this workout) was rated [effort]. While calibrating
  /// and for a working set of this exercise, the next sets start at
  /// [SessionPlanner.calibrate]'s weight; otherwise nothing changes.
  ExercisePlan rated(
    SetEntry set,
    Effort effort, {
    required Exercise exercise,
    required ProgressionSettings settings,
  }) {
    if (!calibrating || set.exerciseId != item.exerciseId || !set.setType.countsTowardTarget) {
      return this;
    }
    final next = SessionPlanner.calibrate(
      set: set,
      effort: effort,
      item: item,
      exercise: exercise,
      settings: settings,
    );
    return _copy(calibration: Calibration(weightKg: next));
  }

  /// [set], the newest working set of this workout, wasn't rated, but one
  /// before it was: while calibrating the next sets start at what [set]
  /// lifted, so a weight the lifter set by hand leads from there (F227).
  ExercisePlan held(SetEntry set) =>
      calibrating && set.exerciseId == item.exerciseId && set.setType.countsTowardTarget
          ? _copy(calibration: Calibration(weightKg: set.actualWeight))
          : this;

  /// No set of this workout is rated any more (the rating was cleared, or
  /// its set undone): while calibrating, the next sets go back to the
  /// routine's start weight.
  ExercisePlan unrated() => calibrating && calibration!.weightKg != null
      ? _copy(calibration: const Calibration())
      : this;

  ExercisePlan _copy({bool? applied, Calibration? calibration}) => ExercisePlan(
        item: item,
        suggestion: suggestion,
        applied: applied ?? this.applied,
        calibration: calibration ?? this.calibration,
      );

  @override
  String toString() => 'ExercisePlan(${item.exerciseId}, $suggestion'
      '${applied ? ', applied' : ''}${calibration == null ? '' : ', $calibration'})';
}

/// Builds each workout's [ExercisePlan]s and the drafts that follow them.
abstract final class SessionPlanner {
  /// The `sessionId` of the made-up "last time" an applied plan prefills
  /// from ([seedFor]).
  static const plannedSessionId = 'planned';

  /// The plans of [items] (a routine's exercises, by item id), from
  /// [history] (`SessionRepository.recentSetsFor` per exercise) as of
  /// [now]. Items whose rule is none, and exercises missing from
  /// [library], have no plan. A freeform workout has no items, so no plans.
  ///
  /// With [ProgressionSettings.autoApply] every plan starts applied, and a
  /// first workout of a weighted exercise calibrates
  /// ([ProgressionSettings.calibrates]).
  ///
  /// An item goes by its own card's history when the routine has its
  /// exercise more than once (the same exercise twice, P7): the second
  /// Bench Press item progresses on the second Bench Press card's sets
  /// ([RoutineExercise.occurrences], `SetEntry.occurrence`). With the
  /// exercise once, every card of it counts, as an imported workout's two
  /// cards did before ([numberedAsOneCard]).
  static Map<String, ExercisePlan> plan({
    required Iterable<RoutineExercise> items,
    required Map<String, Exercise> library,
    required Map<String, List<SetEntry>> history,
    required ProgressionSettings settings,
    required DateTime now,
  }) {
    final plans = <String, ExercisePlan>{};
    final occurrences = RoutineExercise.occurrences(items);
    // Per routine: the exercise page plans the items of every routine.
    final copies = <(String, String), int>{};
    for (final item in items) {
      copies.update((item.routineId, item.exerciseId), (n) => n + 1, ifAbsent: () => 1);
    }
    for (final item in items) {
      final exercise = library[item.exerciseId];
      if (exercise == null) continue;
      final all = history[item.exerciseId] ?? const <SetEntry>[];
      final card = occurrences[item.id] ?? 0;
      final suggestion = ProgressionService.suggest(
        item: item,
        exercise: exercise,
        history: (copies[(item.routineId, item.exerciseId)] ?? 1) > 1
            ? [for (final s in all) if (s.occurrence == card) s]
            : all,
        settings: settings,
        now: now,
      );
      if (suggestion == null) continue;
      plans[item.id] = ExercisePlan(
        item: item,
        suggestion: suggestion,
        applied: settings.autoApply,
        calibration: suggestion.reason is CalibratingReason ? const Calibration() : null,
      );
    }
    return plans;
  }

  /// [plan] with the history read from [repo]: each exercise's last
  /// [ProgressionService.historySessions] finished workouts. Also what the
  /// summary's "Next time" list runs once the workout is saved.
  ///
  /// The workouts of [deloadDays] ([deloadDaysIn]) are no history for an
  /// item on another day: a deload's fewer sets would read as a workout
  /// left short, so after Hypertrophy PPL's deload each W1 accessory would
  /// hold at "2 of 3 sets" instead of going on from W3. An item on a deload
  /// day reads them all.
  static Future<Map<String, ExercisePlan>> load(
    SessionRepository repo, {
    required List<RoutineExercise> items,
    required Map<String, Exercise> library,
    required ProgressionSettings settings,
    Set<String> deloadDays = const {},
    DateTime? now,
  }) async {
    final at = now ?? clock.now();
    Future<Map<String, ExercisePlan>> planned(List<RoutineExercise> items, Set<String> skip) async {
      final ids = {for (final i in items) i.exerciseId};
      final history = ids.isEmpty
          ? const <String, List<SetEntry>>{}
          : await repo.recentSetsFor(ids, maxSessions: ProgressionService.historySessions, skipRoutines: skip);
      return plan(
        items: items,
        library: library,
        history: history,
        settings: settings,
        now: at,
      );
    }

    // Split by routine, so each routine's items are planned together.
    final onDeload = [for (final i in items) if (deloadDays.contains(i.routineId)) i];
    return {
      ...await planned([for (final i in items) if (!deloadDays.contains(i.routineId)) i], deloadDays),
      if (onDeload.isNotEmpty) ...await planned(onDeload, const {}),
    };
  }

  /// [load]'s `deloadDays`: every routine of [store] that is a deload day
  /// ([TrainingMaxRaise.deloadDays]).
  static Set<String> deloadDaysIn(RoutineStore store) =>
      {for (final r in TrainingMaxRaise.deloadDays(store.routines, store.itemsFor)) r.id};

  /// `PrefillPolicy.seedFor`, with [plan]:
  /// - **Calibrating**, after a rating: every working set not logged nor
  ///   edited starts at the calibrated weight, for the plan's reps (the
  ///   second side of a single-side set still copies the first). One whose
  ///   reps alone were set by hand (not [editedWeight]) keeps them, at the
  ///   calibrated weight (F228).
  /// - **Applied**: working sets start at the suggestion, set by set, as if
  ///   it were last time ([PrefillSource.suggested]), so today's change on
  ///   the set before carries over. Warm-ups ramp to the suggested weight
  ///   and drops are last time's. A set past the plan copies today's set
  ///   before it. Calibration's weight takes the suggestion's place for the
  ///   warm-ups' ramp.
  /// - Otherwise (no plan, not applied, undone): prefill as without one.
  ///
  /// The other arguments are `PrefillPolicy.seedFor`'s.
  static DraftSeed seedFor({
    required SetSlot slot,
    List<SetEntry> today = const [],
    TodayLookup? todayAt,
    PreviousSession? previous,
    SetEntry? lastAnywhere,
    RoutineExercise? target,
    int plannedWarmups = 0,
    WeightUnit unit = WeightUnit.kg,
    PrefillFrom prefillFrom = PrefillFrom.lastTime,
    DraftSeed? edited,
    bool editedWeight = true,
    double floorKg = 0,
    DraftSeed? fallback,
    ExercisePlan? plan,
  }) {
    DraftSeed seed(PreviousSession? previous, RoutineExercise? target, PrefillFrom prefillFrom) =>
        PrefillPolicy.seedFor(
          slot: slot,
          today: today,
          todayAt: todayAt,
          previous: previous,
          lastAnywhere: lastAnywhere,
          target: target,
          plannedWarmups: plannedWarmups,
          unit: unit,
          prefillFrom: prefillFrom,
          edited: edited,
          floorKg: floorKg,
          fallback: fallback,
        );

    final work = slot.setClass == SetClass.work;
    final calibrated = plan != null && plan.calibrating ? plan.calibration!.weightKg : null;
    if (calibrated != null && work) {
      final base = seed(previous, target, prefillFrom);
      // A row set by hand keeps all its values, its weight too (F227);
      // calibration goes on from the newest working set logged. Reps set
      // alone (lowered to what was done, F228) leave the weight to it.
      if (base.source == PrefillSource.userEdit && !editedWeight) {
        return DraftSeed(
            reps: base.reps, weightKg: calibrated, seconds: base.seconds, metres: base.metres, source: base.source);
      }
      if (base.source == PrefillSource.userEdit || base.source == PrefillSource.otherSide) {
        return base;
      }
      // The plan's reps at the new weight: a set short of them, or past
      // them, doesn't move the target the weight is being found for.
      final planned = plan!.suggestion.reps;
      final reps = slot.ordinal >= 1 && slot.ordinal <= planned.length ? planned[slot.ordinal - 1] : base.reps;
      return DraftSeed(
          reps: reps, weightKg: calibrated, seconds: base.seconds, metres: base.metres, source: PrefillSource.suggested);
    }
    if (plan == null || !plan.applied) return seed(previous, target, prefillFrom);

    final s = plan.suggestion;
    final weightKg = plan.calibration?.weightKg ?? s.weightKg;
    final planned = seed(
      _asLastTime(previous, s, plan.item.exerciseId, weightKg,
          backOffKg: plan.calibration?.weightKg == null ? s.backOffKg : null),
      (target ?? plan.item)
          .copyWith(targetWeight: weightKg, targetReps: s.reps.first, targetSets: s.sets),
      // Every planned working set is in the made-up last time, so the
      // routine's targets never stand in for it.
      work ? PrefillFrom.lastTime : prefillFrom,
    );
    if (work && _fromPlan.contains(planned.source)) {
      return DraftSeed(
          reps: planned.reps,
          weightKg: planned.weightKg,
          seconds: planned.seconds,
          metres: planned.metres,
          source: PrefillSource.suggested);
    }
    return planned;
  }

  /// The sources of a working set's draft that come from the plan.
  static const _fromPlan = {
    PrefillSource.previous,
    PrefillSource.previousPlusDelta,
    PrefillSource.target,
  };

  /// "Last time" for an applied plan: [previous]'s warm-ups and drops, and
  /// the suggestion's working sets (at [weightKg]; under the top_set rule
  /// those after the first at [backOffKg]) in place of its own.
  static PreviousSession _asLastTime(
      PreviousSession? previous, ProgressionSuggestion s, String exerciseId, double weightKg, {double? backOffKg}) {
    final kept = [
      for (final e in previous?.sets ?? const <SetEntry>[])
        // One card's sets: its warm-ups and drops, then the plan's sets.
        if (e.setType.setClass != SetClass.work) e,
    ];
    final after = kept.fold<int>(0, (n, e) => math.max(n, e.setNumber));
    return PreviousSession(
      sessionId: plannedSessionId,
      fromRoutine: previous?.fromRoutine ?? false,
      sets: [
        ...kept,
        for (final (i, reps) in s.reps.indexed)
          SetEntry(
            id: '$plannedSessionId-${i + 1}',
            sessionId: plannedSessionId,
            exerciseId: exerciseId,
            actualReps: reps,
            actualWeight: i > 0 ? backOffKg ?? weightKg : weightKg,
            setNumber: after + i + 1,
          ),
      ],
    );
  }

  /// Calibration's next weight (§4.8) after [set] was rated [effort]:
  /// **Easy** one step more; **Good** the same; **Hard** the same, or one
  /// step less only when the set fell short of [item]'s reps (never below
  /// the bar, or one step: `ProgressionService.calibrationEase`, which a
  /// last set like that starts next time at too).
  static double calibrate({
    required SetEntry set,
    required Effort effort,
    required RoutineExercise item,
    required Exercise exercise,
    required ProgressionSettings settings,
  }) =>
      switch (effort) {
        Effort.easy => ProgressionService.stepUp(set.actualWeight, exercise, settings),
        Effort.good => set.actualWeight,
        Effort.hard => set.actualReps < item.targetReps
            ? ProgressionService.calibrationEase(set.actualWeight, exercise, settings)
            : set.actualWeight,
      };
}

/// The lifter's [ProgressionSettings] from [TrainingProfile].
extension TrainingProfileProgression on TrainingProfile {
  /// Their level, steps, answer to suggestions on their own routines,
  /// `Feature.autoApplyProgression` and effort scale, in [unit].
  ProgressionSettings progressionSettings(WeightUnit unit) => ProgressionSettings(
        level: effectiveLevel,
        unit: unit,
        steps: steps,
        suggestOwnRoutines: suggestOwnRoutines,
        autoApply: isOn(Feature.autoApplyProgression),
        effortScale: effortScale,
      );
}
