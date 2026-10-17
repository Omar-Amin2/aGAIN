import 'dart:math' as math;

import '../models/exercise.dart';
import '../models/routine_exercise.dart';
import '../models/set_entry.dart';
import '../models/set_type.dart';
import '../utils/units.dart';
import 'previous_performance.dart';
import '../l10n/l10n.dart';

/// Where a set's pre-filled values come from (`settings.prefillFrom`).
enum PrefillFrom {
  /// Last time's numbers, adjusted by today's changes (the default).
  lastTime,

  /// The routine's targets, whatever was done last time.
  routineTarget;

  static PrefillFrom fromName(Object? value) =>
      values.where((v) => v.name == value).firstOrNull ?? lastTime;
}

/// [from] as Settings names it.
String prefillFromLabel(PrefillFrom from) => switch (from) {
      PrefillFrom.lastTime => tr('Last time'),
      PrefillFrom.routineTarget => tr('Routine targets'),
    };

/// Which rule of [PrefillPolicy.seedFor] produced a draft.
enum PrefillSource {
  /// The lifter changed the draft; it is kept.
  userEdit,

  /// The same set last time.
  previous,

  /// The same set last time, moved by today's change on the set before it.
  previousPlusDelta,

  /// Today's earlier set of the same kind.
  today,

  /// The routine's target.
  target,

  /// A step of the warm-up ramp below the first working set.
  warmupRamp,

  /// The newest working set of this exercise in any workout.
  lastAnywhere,

  /// Nothing to go by.
  defaults,

  /// The second side of a single-side set: what the first side just did.
  otherSide,

  /// A working set of an applied progression plan, or a calibrating one
  /// (`SessionPlanner.seedFor`, which wraps [PrefillPolicy.seedFor]).
  suggested,
}

/// Today's logged set at the [ordinal]-th set of [setClass] on [side], or
/// null when that set isn't logged.
typedef TodayLookup = SetEntry? Function(SetClass setClass, int ordinal, Side? side);

/// The values a set row starts with.
class DraftSeed {
  const DraftSeed({
    required this.reps,
    required this.weightKg,
    required this.source,
    this.seconds = 0,
    this.metres = 0,
  });

  final int reps;

  /// Kilograms.
  final double weightKg;
  final PrefillSource source;

  /// A hold's or a run's time (logging.md §14); 0 when the row has none.
  final int seconds;

  /// A run's distance in meters; 0 when the row has none.
  final double metres;

  @override
  bool operator ==(Object other) =>
      other is DraftSeed &&
      other.reps == reps &&
      other.weightKg == weightKg &&
      other.source == source &&
      other.seconds == seconds &&
      other.metres == metres;

  @override
  int get hashCode => Object.hash(reps, weightKg, source, seconds, metres);

  @override
  String toString() => 'DraftSeed($reps × $weightKg kg'
      '${seconds > 0 ? ', $seconds s' : ''}${metres > 0 ? ', $metres m' : ''}, ${source.name})';
}

/// Decides what a set is pre-filled with, so an unchanged set is one tap.
/// Pure: everything it needs is passed in.
class PrefillPolicy {
  PrefillPolicy._();

  /// Reps and weight with nothing to go by.
  static const defaultReps = 10;
  static const defaultWeightKg = 0.0;

  /// The ramp spans 40% to 80% of the first working set's weight.
  static const rampLow = 0.4;
  static const rampHigh = 0.8;

  /// The share of the working weight for each of [count] warm-ups, lightest
  /// first: 40/60/80% for three, spread evenly from 40% to 80% otherwise,
  /// and 60% for a single warm-up.
  static List<double> warmupRamp(int count) {
    if (count <= 0) return const [];
    if (count == 1) return const [0.6];
    return [for (var i = 0; i < count; i++) rampLow + (rampHigh - rampLow) * i / (count - 1)];
  }

  /// Reps for a warm-up at [share] of the working weight: 10 when light,
  /// 5 in the middle, 3 near the top (40% × 10, 60% × 5, 80% × 3).
  static int warmupReps(double share) => share <= 0.45
      ? 10
      : share <= 0.65
      ? 5
      : 3;

  /// [kg] rounded to the nearest [unit] step (2.5 kg or 5 lb), never below 0.
  static double snap(double kg, WeightUnit unit) {
    final steps = (unit.fromKg(math.max(0, kg)) / unit.step).round();
    return unit.toKg(steps * unit.step);
  }

  /// The draft for [slot], by the first rule that applies:
  ///
  /// 1. A draft the lifter changed ([edited]) is kept.
  /// 2. With [PrefillFrom.routineTarget] and a [target]: the target (the
  ///    ramp for a warm-up). A working set of a target with a set plan
  ///    (P8's 5/3/1 and GZCLP) takes its plan's reps and load this way
  ///    whichever [prefillFrom]: the plan says each set, and last time was
  ///    another week of it. With routine targets, a working set past a
  ///    training-max plan (a joker or back-off set after 5/3/1's three) on
  ///    an item with no weight of its own skips to rule 4, today's set
  ///    before it, rather than 0 kg (F256).
  /// 3. The same slot last time ([previous]), plus Δ: today's change on the
  ///    set before it (same kind and side) against last time's. Δ is 0
  ///    when either is missing; a moved weight is snapped to [unit]'s step.
  /// 4. Today's earlier set of the same kind and side. (Not for warm-ups:
  ///    the next ramp step beats repeating the last warm-up.) After a plan's
  ///    AMRAP set, its reps at most the plan's: a "5+" done for 12 was a
  ///    one-off, not the next set's target (F256).
  /// 5. The [target]; warm-ups take the 40–80% ramp of the first working
  ///    set, never below [floorKg] (the empty bar).
  /// 6. [lastAnywhere]: the newest working set of the exercise anywhere.
  /// 7. [fallback], the lifter's level's start for an exercise with nothing
  ///    to go by (`TrainingDefaults.freeformDraft`); without one,
  ///    [defaultReps] at [defaultWeightKg].
  /// 8. The second side of a single-side set copies what the first side
  ///    did today. It stands in for rules 2–7 there, since the lifter has
  ///    just shown the weight for this set.
  ///
  /// [today] is the exercise's sets logged so far in this workout.
  /// [todayAt] finds today's set at a slot; by default the [entryAt] of
  /// [today]. The set table passes its own when rows can be logged out of
  /// order, so "today's set before it" is the row before it, not the
  /// previous one logged.
  /// [plannedWarmups] is how many warm-ups the plan has (the ramp's length).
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
    double floorKg = 0,
    DraftSeed? fallback,
  }) {
    // 1. The lifter's own numbers.
    if (edited != null) {
      return DraftSeed(
        reps: edited.reps,
        weightKg: edited.weightKg,
        seconds: edited.seconds,
        metres: edited.metres,
        source: PrefillSource.userEdit,
      );
    }

    // 8. The other side of a set started today.
    if (slot.side != null) {
      final firstSide = today
          .where((s) => s.setNumber == slot.setNumber && s.side != null && s.side != slot.side)
          .firstOrNull;
      if (firstSide != null) return _copy(firstSide, PrefillSource.otherSide);
    }

    final at = todayAt ?? (c, o, side) => entryAt(today, c, o, side: side);
    final warmup = slot.setClass == SetClass.warmup;
    DraftSeed ramp() => _ramp(
      slot: slot,
      todayAt: at,
      previous: previous,
      lastAnywhere: lastAnywhere,
      target: target,
      plannedWarmups: plannedWarmups,
      unit: unit,
      prefillFrom: prefillFrom,
      floorKg: floorKg,
      fallback: fallback,
    );

    // 2. Targets over history, when the lifter asked for that, or when the
    // set plan says this set's load (a share of the training max). A plan
    // set without one (GZCLP) says only its reps: the weight comes by the
    // rules below, the reps from the plan.
    final planned = target != null && slot.setClass == SetClass.work ? plannedFor(target, slot.ordinal, unit) : null;
    if (planned != null && planned.fromMax) return _target(target!, slot, unit);
    if (planned != null) {
      final byRules = seedFor(
        slot: slot,
        today: today,
        todayAt: todayAt,
        previous: previous,
        lastAnywhere: lastAnywhere,
        target: target!.copyWith(setPlan: () => null),
        plannedWarmups: plannedWarmups,
        unit: unit,
        prefillFrom: prefillFrom,
        floorKg: floorKg,
        fallback: fallback,
      );
      return DraftSeed(
        reps: planned.reps,
        weightKg: byRules.weightKg,
        seconds: byRules.seconds,
        metres: byRules.metres,
        source: byRules.source,
      );
    }
    // Past a training-max plan, an item without its own weight has no
    // target to give; still not history, as the lifter asked (F256).
    final noTarget = prefillFrom == PrefillFrom.routineTarget &&
        slot.setClass == SetClass.work &&
        target != null &&
        target.targetWeight == 0 &&
        (target.setPlan?.usesTrainingMax ?? false);
    if (prefillFrom == PrefillFrom.routineTarget && target != null && !noTarget) {
      if (warmup) return ramp();
      if (slot.setClass == SetClass.work) return _target(target, slot, unit);
    }

    // 3. Last time's set, moved by today's change.
    final prev = noTarget ? null : previous?.slot(slot.setClass, slot.ordinal, side: slot.side);
    if (prev != null) {
      final todayBefore = at(slot.setClass, slot.ordinal - 1, slot.side);
      final prevBefore = previous!.slot(slot.setClass, slot.ordinal - 1, side: slot.side);
      final delta = todayBefore == null || prevBefore == null
          ? 0.0
          : todayBefore.actualWeight - prevBefore.actualWeight;
      if (delta == 0) return _copy(prev, PrefillSource.previous);
      return DraftSeed(
        reps: prev.actualReps,
        weightKg: snap(prev.actualWeight + delta, unit),
        seconds: prev.durationSeconds ?? 0,
        metres: prev.distanceM ?? 0,
        source: PrefillSource.previousPlusDelta,
      );
    }

    // 4. More sets than last time: carry on from today's, at no more than
    // the reps an AMRAP set asked for (F256).
    if (!warmup) {
      final earlier = _earlierToday(today, slot);
      final asked = earlier == null || target == null || slot.setClass != SetClass.work
          ? null
          : plannedFor(target, _ordinalOf(today, earlier), unit);
      if (earlier != null && asked != null && asked.amrap) {
        return DraftSeed(
          reps: math.min(earlier.actualReps, asked.reps),
          weightKg: earlier.actualWeight,
          seconds: earlier.durationSeconds ?? 0,
          metres: earlier.distanceM ?? 0,
          source: PrefillSource.today,
        );
      }
      if (earlier != null) return _copy(earlier, PrefillSource.today);
    }

    // 5. The plan.
    if (warmup) return ramp();
    if (target != null && slot.setClass == SetClass.work) return _target(target, slot, unit);

    // 6. The last value anywhere, then 7. defaults.
    return _fallback(lastAnywhere, fallback);
  }

  /// The ramp step for warm-up [slot], from the first working set: today's
  /// if it is logged, else its own seed.
  static DraftSeed _ramp({
    required SetSlot slot,
    required TodayLookup todayAt,
    required PreviousSession? previous,
    required SetEntry? lastAnywhere,
    required RoutineExercise? target,
    required int plannedWarmups,
    required WeightUnit unit,
    required PrefillFrom prefillFrom,
    required double floorKg,
    required DraftSeed? fallback,
  }) {
    final count = math.max(plannedWarmups, slot.ordinal);
    final loggedWork = todayAt(SetClass.work, 1, slot.side);
    final DraftSeed workSeed;
    if (loggedWork != null) {
      workSeed = _copy(loggedWork, PrefillSource.today);
    } else {
      // The first working set, which comes after the warm-ups.
      final work = SetSlot(setNumber: count + 1, type: SetType.normal, ordinal: 1, side: slot.side);
      workSeed = seedFor(
        slot: work,
        previous: previous,
        lastAnywhere: lastAnywhere,
        target: target,
        unit: unit,
        prefillFrom: prefillFrom,
        fallback: fallback,
      );
    }
    final workKg = workSeed.weightKg;
    final share = warmupRamp(count)[slot.ordinal - 1];
    final floor = workKg >= floorKg ? floorKg : 0.0;
    // A hold or a run warms up at the working set's time and distance: the
    // ramp is a weight's.
    return DraftSeed(
      reps: warmupReps(share),
      weightKg: math.max(floor, snap(workKg * share, unit)),
      seconds: workSeed.seconds,
      metres: workSeed.metres,
      source: PrefillSource.warmupRamp,
    );
  }

  /// Today's nearest earlier set of [slot]'s kind, on its side if there is
  /// one there.
  static SetEntry? _earlierToday(List<SetEntry> today, SetSlot slot) {
    final earlier =
        today
            .where((s) => s.setType.setClass == slot.setClass && s.setNumber < slot.setNumber)
            .toList()
          ..sort((a, b) => a.setNumber.compareTo(b.setNumber));
    if (earlier.isEmpty) return null;
    final sameSide = earlier.where((s) => s.side == slot.side);
    return sameSide.isNotEmpty ? sameSide.last : earlier.last;
  }

  /// [e]'s place among [today]'s sets of its kind, as [entryAt] counts
  /// them: the two sides of a set count once.
  static int _ordinalOf(List<SetEntry> today, SetEntry e) => {
        for (final s in today)
          if (s.setType.setClass == e.setType.setClass && s.setNumber <= e.setNumber) s.setNumber,
      }.length;

  static DraftSeed _copy(SetEntry e, PrefillSource source) => DraftSeed(
        reps: e.actualReps,
        weightKg: e.actualWeight,
        seconds: e.durationSeconds ?? 0,
        metres: e.distanceM ?? 0,
        source: source,
      );

  /// [t]'s target for [slot]: its set plan's set ([plannedFor]) when it
  /// has one there, else its one target.
  static DraftSeed _target(RoutineExercise t, SetSlot slot, WeightUnit unit) {
    final planned = slot.setClass == SetClass.work ? plannedFor(t, slot.ordinal, unit) : null;
    return DraftSeed(
      reps: planned?.reps ?? t.targetReps,
      weightKg: planned?.weightKg ?? t.targetWeight,
      seconds: t.targetDurationSeconds ?? 0,
      metres: t.targetDistanceM ?? 0,
      source: PrefillSource.target,
    );
  }

  /// Working set [k] of [t]'s set plan as the workout does it: the plan's
  /// reps, and its percentage of the training max snapped to [unit]'s step
  /// (5/3/1's 85% of 100 kg is 85 kg; of 225 lb, 190 lb), or the item's
  /// own weight when the set names none (GZCLP). Null past the plan, or
  /// without one.
  ///
  /// [fromMax] tells a load from the training max from the item's own.
  static ({int reps, double weightKg, bool amrap, bool fromMax})? plannedFor(
      RoutineExercise t, int k, WeightUnit unit) {
    final set = t.setPlan?.forSet(k);
    if (set == null) return null;
    final fromMax = set.weightKg(t.trainingMaxKg);
    return (
      reps: set.reps,
      weightKg: fromMax == null ? t.targetWeight : snap(fromMax, unit),
      amrap: set.amrap,
      fromMax: fromMax != null,
    );
  }

  static DraftSeed _fallback(SetEntry? lastAnywhere, DraftSeed? fallback) => lastAnywhere != null
      ? _copy(lastAnywhere, PrefillSource.lastAnywhere)
      : fallback == null
          ? const DraftSeed(
              reps: defaultReps,
              weightKg: defaultWeightKg,
              source: PrefillSource.defaults,
            )
          : DraftSeed(
              reps: fallback.reps,
              weightKg: fallback.weightKg,
              seconds: fallback.seconds,
              metres: fallback.metres,
              source: PrefillSource.defaults,
            );
}
