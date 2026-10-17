/// Progression (roadmap §4.7, P5b): what a routine exercise's next workout
/// should be, worked out from its last workouts. Pure: everything it needs
/// is passed in, nothing is stored, so editing history recomputes it
/// (§4.11).
///
/// Where the levels doc (§8) and the roadmap differ, the roadmap's §4.7 is
/// followed. Reasons are typed ([ProgressionReason]) and worded only in
/// widgets, so the copy can move to ARB files. Weights in every value here
/// are kilograms, the unit everything is stored in; steps and rounding are
/// worked out in the lifter's unit ([ProgressionSettings.unit]).
library;

import 'dart:math' as math;

import '../config/level_presets.dart';
import '../config/training_limits.dart';
import '../data/starter_programs.dart';
import '../models/exercise.dart';
import '../models/exercise_tracking.dart';
import '../models/experience_level.dart';
import '../models/feature.dart';
import '../models/routine_exercise.dart';
import '../models/set_entry.dart';
import '../utils/date_grouping.dart' show calendarDaysBetween;
import '../utils/units.dart';
import 'previous_performance.dart' show numberedAsOneCard;

/// What the lifter's settings say about progression: their level, unit,
/// weight steps, the answer to "Want weight suggestions on your own
/// routines?", and the two settings calibration depends on.
class ProgressionSettings {
  const ProgressionSettings({
    required this.level,
    this.unit = WeightUnit.kg,
    this.steps = const StepPrefs(),
    this.suggestOwnRoutines,
    this.autoApply = false,
    this.effortScale = EffortScale.rpe,
  });

  /// [level]'s presets: its `Feature.autoApplyProgression` and effort scale.
  factory ProgressionSettings.preset(
    ExperienceLevel level, {
    WeightUnit unit = WeightUnit.kg,
    StepPrefs steps = const StepPrefs(),
    bool? suggestOwnRoutines,
  }) =>
      ProgressionSettings(
        level: level,
        unit: unit,
        steps: steps,
        suggestOwnRoutines: suggestOwnRoutines,
        autoApply: LevelPresets.isOn(level, Feature.autoApplyProgression),
        effortScale: LevelPresets.defaultsFor(level).effortScale,
      );

  final ExperienceLevel level;

  /// The unit steps and rounding are worked out in.
  final WeightUnit unit;

  /// The lifter's dumbbell and machine steps (kg only).
  final StepPrefs steps;

  /// `TrainingProfile.suggestOwnRoutines`: null until asked. Only `true`
  /// gives an Intermediate or Advanced lifter suggestions on an item that
  /// names no rule (their own and imported routines).
  final bool? suggestOwnRoutines;

  /// `Feature.autoApplyProgression`: the draft is the suggestion, and a
  /// first workout calibrates.
  final bool autoApply;

  /// How sets are rated; calibration needs Easy / Good / Hard.
  final EffortScale effortScale;

  /// Whether a weighted exercise's first workout finds its weight set by
  /// set (§4.8): with auto-apply (on for Beginners) and the simple scale.
  bool get calibrates => autoApply && effortScale == EffortScale.simple;
}

/// What a suggestion does to the next workout.
enum ProgressionAction {
  /// Never done: the routine's own targets (calibrated set by set for a
  /// Beginner).
  start,

  /// More weight.
  increase,

  /// The same weight, more reps.
  addReps,

  /// Reps mode at the top of its reps: one more set.
  addSet,

  /// The same weight and reps again.
  hold,

  /// Last time had fewer working sets than the target: the same weight,
  /// counting as neither a hit nor a miss.
  incomplete,

  /// Less weight: after 3 misses in a row, or a set at RPE 10.
  deload,

  /// Less weight after a break of 3 weeks or more.
  returnFromBreak,

  /// Reps mode can go no further: try the harder version (the lifter
  /// swaps by hand).
  harderVariant,
}

/// One working set of a past workout. Both sides of a single-side set are
/// one group, and the weaker side decides: its reps and weight are the
/// lower of the two.
class WorkGroup {
  const WorkGroup({
    required this.setNumber,
    required this.reps,
    required this.weightKg,
    this.rpe,
    this.effort,
  });

  final int setNumber;
  final int reps;
  final double weightKg;

  /// The higher of the sides' RPE, when rated in RPE (or RIR).
  final double? rpe;

  /// The harder of the sides' rating, when rated Easy / Good / Hard.
  final Effort? effort;

  bool get isRated => rpe != null || effort != null;

  /// Rated Hard, or RPE 9.5 and up.
  bool get isHard => effort == Effort.hard || (rpe ?? 0) >= ProgressionService.hardRpe;

  @override
  String toString() => 'WorkGroup(#$setNumber $reps × $weightKg kg'
      '${rpe == null ? '' : ' @$rpe'}${effort == null ? '' : ' ${effort!.name}'})';
}

/// One past workout of an exercise, as progression reads it.
class ProgressionSession {
  ProgressionSession({
    required this.sessionId,
    required this.date,
    required List<WorkGroup> groups,
    this.assisted = false,
  }) : groups = List.unmodifiable(groups);

  final String sessionId;

  /// Its weights are assistance (`ExerciseTracking.assisted`, schema v6):
  /// help taken off the body, so less is heavier. The heaviest sets
  /// ([top]) are then those with the least help.
  final bool assisted;

  /// When its last set was logged; null when no set says.
  final DateTime? date;

  /// Its working sets ([SetType.countsTowardTarget]), in set-number order.
  /// A single-side set with only one side logged is half a set and isn't
  /// here.
  final List<WorkGroup> groups;

  /// The [sets] heaviest groups (the most reps first among equal weights;
  /// for [assisted] work the least help first): the sets the working
  /// weight and the hits are read from. Fewer when fewer were done.
  List<WorkGroup> top(int sets) {
    final sorted = [...groups]..sort((a, b) {
        final byWeight = assisted ? a.weightKg.compareTo(b.weightKg) : b.weightKg.compareTo(a.weightKg);
        if (byWeight != 0) return byWeight;
        final byReps = b.reps.compareTo(a.reps);
        return byReps != 0 ? byReps : a.setNumber.compareTo(b.setNumber);
      });
    return sorted.take(sets).toList();
  }

  /// [top] in set order: what a plan builds on, set by set.
  List<WorkGroup> topInOrder(int sets) =>
      top(sets)..sort((a, b) => a.setNumber.compareTo(b.setNumber));

  /// Whether it had at least [sets] working sets.
  bool isComplete(int sets) => groups.length >= sets;

  /// The working weight: the [sets]-th heaviest group, the most it managed
  /// for every target set (for [assisted] work the least help it managed
  /// on every one). With fewer groups, the lightest of them.
  double workingWeight(int sets) {
    final t = top(sets);
    return t.isEmpty ? 0 : t.last.weightKg;
  }

  /// Whether each of the [sets] heaviest groups had at least [reps] reps
  /// (never when it was [isComplete]'s short of sets).
  bool hitAt(int sets, int reps) => isComplete(sets) && top(sets).every((g) => g.reps >= reps);

  /// The last rated working set (by set number): "how it felt". Null when
  /// none was rated.
  WorkGroup? get lastRated {
    for (final g in groups.reversed) {
      if (g.isRated) return g;
    }
    return null;
  }

  /// Whether its working sets weren't all at one weight.
  bool get weightsVary => groups.any((g) => (g.weightKg - groups.first.weightKg).abs() > _eps);

  @override
  String toString() => 'ProgressionSession($sessionId, $date, $groups)';
}

/// Why a suggestion is what it is: typed, with its numbers (kilograms), so
/// a widget words it ("Top of the range, so next is 62.5 kg × 8") and the
/// copy can move to ARB files.
sealed class ProgressionReason {
  const ProgressionReason();

  /// Never done, and not calibrating: "Pick a weight you could lift for
  /// 8–12 reps with about 2 left." [weighted] is false for bodyweight work.
  /// [reps] and [repsMax] are the item's own, as its rows show them ("8–12"
  /// under REPS, `RoutineExercise.targetRepsLabel`; F231): [repsMax] only
  /// with a range.
  const factory ProgressionReason.firstTime({required int reps, int? repsMax, required bool weighted}) =
      FirstTimeReason;

  /// Never done, calibrating (§4.8): "Finding your weight. Start with
  /// [startKg]." On a machine, a weight or pin "for 8–12 reps": [reps] and
  /// [repsMax] as for [ProgressionReason.firstTime].
  const factory ProgressionReason.calibrating({required double startKg, required int reps, int? repsMax}) =
      CalibratingReason;

  /// The first workout after calibrating: its last set is the baseline,
  /// [weightKg]. A step lighter when that set, [fromKg] × [reps], was rated
  /// Hard and short of [targetReps] (F238); the three are null otherwise.
  const factory ProgressionReason.calibrated({required double weightKg, double? fromKg, int? reps, int? targetReps}) =
      CalibratedReason;

  /// [days] since the exercise was last done, so Beginners and
  /// Intermediates ease in at [factor] (0.9 or 0.8) of [fromKg]. Advanced
  /// lifters get only the note ([ProgressionSuggestion.breakDays]).
  const factory ProgressionReason.longBreak({
    required int days,
    required double factor,
    required double fromKg,
    required double toKg,
  }) = LongBreakReason;

  /// Last time [done] of [target] working sets: hold, neither a hit nor a
  /// miss.
  const factory ProgressionReason.incomplete({
    required int done,
    required int target,
    required double weightKg,
  }) = IncompleteReason;

  /// Linear: every set hit its reps ([reps], set by set) at [fromKg].
  const factory ProgressionReason.hitTarget({
    required List<int> reps,
    required double fromKg,
    required double toKg,
  }) = HitTargetReason;

  /// Double: every set reached the top of the range, [reps], at [fromKg];
  /// reps go back to the bottom.
  const factory ProgressionReason.topOfRange({
    required int reps,
    required double fromKg,
    required double toKg,
  }) = TopOfRangeReason;

  /// A hit rated Hard: the same weight once more, then up.
  const factory ProgressionReason.hardHold({required double weightKg}) = HardHoldReason;

  /// Double, Intermediate and Advanced: the top of the range, but at RPE
  /// [rpe], above [limit] (the target RPE, or 9, plus 0.5).
  const factory ProgressionReason.tooHard({
    required double rpe,
    required double limit,
    required double weightKg,
  }) = TooHardReason;

  /// Double: in the range, so a rep more a set, [from] to [to].
  const factory ProgressionReason.addReps({
    required List<int> from,
    required List<int> to,
    required double weightKg,
  }) = AddRepsReason;

  /// [misses] workouts in a row (1 or 2) short of the reps at [weightKg]:
  /// try again.
  const factory ProgressionReason.missed({required int misses, required double weightKg}) =
      MissedReason;

  /// [misses] workouts in a row short of the reps: [fromKg] to [toKg]. The
  /// same two when the weight is already at its floor
  /// ([DeloadReason.floored]): it holds.
  const factory ProgressionReason.deload({
    required int misses,
    required double fromKg,
    required double toKg,
  }) = DeloadReason;

  /// RPE: the hardest of the top sets was [topRpe] against [targetRpe], so
  /// [steps] steps (2, 1, 0 or −1, before the cap), [fromKg] to [toKg].
  const factory ProgressionReason.effort({
    required double topRpe,
    required double targetRpe,
    required int steps,
    required double fromKg,
    required double toKg,
  }) = EffortReason;

  /// Reps mode: a rep more on the set with the fewest, [from] to [to].
  const factory ProgressionReason.moreReps({required List<int> from, required List<int> to}) =
      MoreRepsReason;

  /// Reps mode: every set at [reps], so a set more, [sets] in all.
  const factory ProgressionReason.addSet({required int sets, required int reps}) = AddSetReason;

  /// Reps mode at its most sets and reps: "Ready for the harder version"
  /// of it, [exerciseId] (`StarterPrograms.harderVariant`).
  const factory ProgressionReason.harderVariant({required String exerciseId, required int reps}) =
      HarderVariantReason;

  /// Reps mode at its most sets and reps, with no harder version to offer,
  /// at [weightKg] (added weight already held, or 0).
  const factory ProgressionReason.maxedOut({required int sets, required int reps, double weightKg}) =
      MaxedOutReason;

  /// Top set: [reason] is how the top set moved, as the RPE rule moves a
  /// lift ([EffortReason]), or by its reps with no RPE on it (double's);
  /// the back-off sets follow at [backOffKg] (null with none).
  const factory ProgressionReason.topSet({required ProgressionReason reason, double? backOffKg}) =
      TopSetReason;

  /// The values that make two reasons equal.
  List<Object?> get _props;

  @override
  bool operator ==(Object other) =>
      other is ProgressionReason && other.runtimeType == runtimeType && _same(other._props, _props);

  @override
  int get hashCode => Object.hash(runtimeType, Object.hashAll(_props.map(_hashOf)));

  @override
  String toString() => '$runtimeType(${_props.join(', ')})';

  static bool _same(List<Object?> a, List<Object?> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      final x = a[i], y = b[i];
      if (x is List && y is List) {
        if (!_same(x, y)) return false;
      } else if (x != y) {
        return false;
      }
    }
    return true;
  }

  static int _hashOf(Object? v) => v is List ? Object.hashAll(v) : v.hashCode;
}

final class FirstTimeReason extends ProgressionReason {
  const FirstTimeReason({required this.reps, this.repsMax, required this.weighted});
  final int reps;
  final int? repsMax;
  final bool weighted;
  @override
  List<Object?> get _props => [reps, repsMax, weighted];
}

final class CalibratingReason extends ProgressionReason {
  const CalibratingReason({required this.startKg, required this.reps, this.repsMax});
  final double startKg;
  final int reps;
  final int? repsMax;
  @override
  List<Object?> get _props => [startKg, reps, repsMax];
}

final class CalibratedReason extends ProgressionReason {
  const CalibratedReason({required this.weightKg, this.fromKg, this.reps, this.targetReps});
  final double weightKg;
  final double? fromKg;
  final int? reps;
  final int? targetReps;

  /// The last set was hard and short, so it starts a step lighter.
  bool get eased => fromKg != null;
  @override
  List<Object?> get _props => [weightKg, fromKg, reps, targetReps];
}

final class LongBreakReason extends ProgressionReason {
  const LongBreakReason({
    required this.days,
    required this.factor,
    required this.fromKg,
    required this.toKg,
  });
  final int days;
  final double factor;
  final double fromKg;
  final double toKg;

  /// Whole weeks, for "It's been 4 weeks."
  int get weeks => days ~/ 7;
  @override
  List<Object?> get _props => [days, factor, fromKg, toKg];
}

final class IncompleteReason extends ProgressionReason {
  const IncompleteReason({required this.done, required this.target, required this.weightKg});
  final int done;
  final int target;
  final double weightKg;
  @override
  List<Object?> get _props => [done, target, weightKg];
}

final class HitTargetReason extends ProgressionReason {
  const HitTargetReason({required this.reps, required this.fromKg, required this.toKg});
  final List<int> reps;
  final double fromKg;
  final double toKg;
  @override
  List<Object?> get _props => [reps, fromKg, toKg];
}

final class TopOfRangeReason extends ProgressionReason {
  const TopOfRangeReason({required this.reps, required this.fromKg, required this.toKg});
  final int reps;
  final double fromKg;
  final double toKg;
  @override
  List<Object?> get _props => [reps, fromKg, toKg];
}

final class HardHoldReason extends ProgressionReason {
  const HardHoldReason({required this.weightKg});
  final double weightKg;
  @override
  List<Object?> get _props => [weightKg];
}

final class TooHardReason extends ProgressionReason {
  const TooHardReason({required this.rpe, required this.limit, required this.weightKg});
  final double rpe;
  final double limit;
  final double weightKg;
  @override
  List<Object?> get _props => [rpe, limit, weightKg];
}

final class AddRepsReason extends ProgressionReason {
  const AddRepsReason({required this.from, required this.to, required this.weightKg});
  final List<int> from;
  final List<int> to;
  final double weightKg;
  @override
  List<Object?> get _props => [from, to, weightKg];
}

final class MissedReason extends ProgressionReason {
  const MissedReason({required this.misses, required this.weightKg});
  final int misses;
  final double weightKg;
  @override
  List<Object?> get _props => [misses, weightKg];
}

final class DeloadReason extends ProgressionReason {
  const DeloadReason({required this.misses, required this.fromKg, required this.toKg});
  final int misses;
  final double fromKg;
  final double toKg;

  /// Already as light as it goes (the equipment's start weight): it holds.
  /// (A deload of assisted work adds help, so it always moves.)
  bool get floored => (toKg - fromKg).abs() <= _eps;
  @override
  List<Object?> get _props => [misses, fromKg, toKg];
}

final class EffortReason extends ProgressionReason {
  const EffortReason({
    required this.topRpe,
    required this.targetRpe,
    required this.steps,
    required this.fromKg,
    required this.toKg,
  });
  final double topRpe;
  final double targetRpe;
  final int steps;
  final double fromKg;
  final double toKg;
  @override
  List<Object?> get _props => [topRpe, targetRpe, steps, fromKg, toKg];
}

final class MoreRepsReason extends ProgressionReason {
  const MoreRepsReason({required this.from, required this.to});
  final List<int> from;
  final List<int> to;
  @override
  List<Object?> get _props => [from, to];
}

final class AddSetReason extends ProgressionReason {
  const AddSetReason({required this.sets, required this.reps});
  final int sets;
  final int reps;
  @override
  List<Object?> get _props => [sets, reps];
}

final class HarderVariantReason extends ProgressionReason {
  const HarderVariantReason({required this.exerciseId, required this.reps});
  final String exerciseId;
  final int reps;
  @override
  List<Object?> get _props => [exerciseId, reps];
}

final class MaxedOutReason extends ProgressionReason {
  const MaxedOutReason({required this.sets, required this.reps, this.weightKg = 0});
  final int sets;
  final int reps;

  /// The weight it is done with: 0 at bodyweight, else one already held
  /// (bodyweight equipment, a hold with a plate), so the tip isn't "hold a
  /// weight".
  final double weightKg;
  @override
  List<Object?> get _props => [sets, reps, weightKg];
}

final class TopSetReason extends ProgressionReason {
  const TopSetReason({required this.reason, this.backOffKg});
  final ProgressionReason reason;
  final double? backOffKg;
  @override
  List<Object?> get _props => [reason, backOffKg];
}

/// The next workout of one routine exercise: every working set at
/// [weightKg], set by set [reps]; under the top_set rule set 1 at
/// [weightKg] and the back-off sets after it at [backOffKg].
class ProgressionSuggestion {
  const ProgressionSuggestion({
    required this.rule,
    required this.applied,
    required this.action,
    required this.weightKg,
    required this.reps,
    required this.reason,
    this.fromKg,
    this.stepKg,
    this.capKg,
    this.breakDays,
    this.basis = const [],
    this.assisted = false,
    this.backOffKg,
  });

  /// The item's rule, resolved ([ProgressionService.resolveRule]).
  final ProgressionRule rule;

  /// The rule that decided: [rule], or double for an RPE rule with no RPE
  /// logged.
  final ProgressionRule applied;
  final ProgressionAction action;

  /// The weight of every working set, in kg (0 for bodyweight work); the
  /// top set's under the top_set rule ([backOffKg]).
  final double weightKg;

  /// Under the top_set rule, the weight of the back-off sets, set 2 on, in
  /// kg: their share of the top set ([ProgressionService.backOffShare] the
  /// first time). Null when every working set is at [weightKg] (any other
  /// rule, one set, reps mode, assisted work).
  final double? backOffKg;

  /// Working set [k]'s weight (1-based): [weightKg], or past the top set
  /// [backOffKg] when there is one.
  double weightOfSet(int k) => k > 1 ? backOffKg ?? weightKg : weightKg;

  /// Reps for each working set, set 1 first; its length is the sets.
  final List<int> reps;
  final ProgressionReason reason;

  /// The working weight it moves from; null for [ProgressionAction.start].
  final double? fromKg;

  /// One step of this exercise in the lifter's unit, stored in kg (2.5 kg,
  /// or 5 lb as 2.27 kg); null in reps mode.
  final double? stepKg;

  /// The most it may add, in kg: one step (linear and double), or
  /// `max(step, 5% of the weight)` for RPE, and never over 10 kg / 20 lb.
  /// Null when it adds no weight.
  final double? capKg;

  /// Days since the exercise was last done, when that was a break (21 or
  /// more). Beginners and Intermediates ease in ([LongBreakReason]);
  /// Advanced lifters get only the note.
  final int? breakDays;

  /// The workouts it read, newest first (the "Why?" sheet shows the last
  /// two).
  final List<ProgressionSession> basis;

  /// Its weights are assistance (`ExerciseTracking.assisted`): less is
  /// progress, so an [ProgressionAction.increase] takes help off and a
  /// deload adds it ([progresses]).
  final bool assisted;

  int get sets => reps.length;

  /// What it changes the weight by, in kg (0 for a start).
  double get deltaKg => fromKg == null ? 0 : weightKg - fromKg!;

  /// Whether it moves the weight up.
  bool get raisesWeight => deltaKg > _eps;

  /// Whether it makes the work harder by weight: more of it, or for
  /// [assisted] work less help.
  bool get progresses => assisted ? deltaKg < -_eps : raisesWeight;

  ProgressionSuggestion _withBreak(int days) => ProgressionSuggestion(
        rule: rule,
        applied: applied,
        action: action,
        weightKg: weightKg,
        reps: reps,
        reason: reason,
        fromKg: fromKg,
        stepKg: stepKg,
        capKg: capKg,
        breakDays: days,
        basis: basis,
        assisted: assisted,
        backOffKg: backOffKg,
      );

  @override
  String toString() => 'ProgressionSuggestion(${action.name} $reps × $weightKg kg'
      '${backOffKg == null ? '' : ', back-off $backOffKg kg'}${fromKg == null ? '' : ' from $fromKg'}, $reason)';
}

/// Works out [ProgressionSuggestion]s (roadmap §4.7).
abstract final class ProgressionService {
  /// The roadmap's numbers.
  static const breakDays = 21;
  static const longBreakDays = 42;
  static const breakFactor = 0.9;
  static const longBreakFactor = 0.8;
  static const deloadFactor = 0.9;
  static const missesToDeload = 3;

  /// RPE at or above which a set is Hard.
  static const hardRpe = 9.5;

  /// The RPE rule's target when the item has none.
  static const defaultTargetRpe = 8.0;

  /// The double rule's RPE gate for Intermediate and Advanced lifters, when
  /// the item has no target RPE (plus [gateMargin]).
  static const doubleGateRpe = 9.0;
  static const gateMargin = 0.5;

  /// Reps mode's top when the item has no range.
  static const repsModeCap = 20;

  /// Reps mode adds sets up to this many.
  static const maxSets = 4;

  /// The RPE rule's cap: this share of the working weight (or one step).
  static const rpeCapShare = 0.05;

  /// The top_set rule's back-off sets, as a share of the top set, when
  /// last time doesn't say (none yet, or they weren't lighter): 90%, the
  /// usual 10% drop after a top set.
  static const backOffShare = 0.9;

  /// No suggestion adds more than this, in [unit]: 10 kg or 20 lb.
  static double maxIncrease(WeightUnit unit) => unit == WeightUnit.kg ? 10 : 20;

  /// How long [ProgressionService] looks back, in workouts of the exercise
  /// (`SessionRepository.recentSetsFor`'s `maxSessions`).
  static const historySessions = 6;

  /// The rule [item] follows (§4.7):
  /// 1. An explicit rule wins (an unknown stored value already reads as
  ///    [ProgressionRule.none], `ProgressionRule.fromStored`), `top_set`
  ///    too (Pro's periodized blocks: chosen in the builder with Pro, and
  ///    an item that has it keeps moving by it when Pro ends).
  /// 2. NULL takes the level's default (§4.4): a Beginner's barbell or EZ
  ///    bar lift is linear and anything else double; Intermediate and
  ///    Advanced lifters get double only once they said yes to suggestions
  ///    on their own routines ([suggestOwnRoutines]), none until then.
  static ProgressionRule resolveRule({
    required RoutineExercise item,
    required Exercise exercise,
    required ExperienceLevel level,
    bool? suggestOwnRoutines,
  }) {
    final explicit = item.progression;
    if (explicit != null) return explicit;
    return switch (level) {
      ExperienceLevel.beginner =>
        exercise.equipmentType == 'Barbell' || exercise.equipmentType == 'EZ bar'
            ? ProgressionRule.linear
            : ProgressionRule.doubleProgression,
      _ => suggestOwnRoutines == true ? ProgressionRule.doubleProgression : ProgressionRule.none,
    };
  }

  /// The next workout of [item] ([exercise]) from [history], its sets in
  /// finished workouts as `SessionRepository.recentSetsFor` returns them
  /// (newest workout first, each in logged order), as of [now]. Null when
  /// its rule is none.
  ///
  /// In order (§4.7): no history starts (calibrating for a Beginner); a
  /// break of 21 or 42 days eases in at 90% or 80% (Advanced: the note
  /// only); the first workout after calibrating holds at its last set;
  /// fewer working sets than the target hold; then reps mode, linear,
  /// double, RPE or top set.
  ///
  /// Schema v6's tracking (logging.md §2.6) decides how it moves: weight ×
  /// reps by weight ([TrainingLimits.movesByWeight], [TrainingLimits.stepFor]);
  /// assisted work by taking help off ([ProgressionSession.assisted]: every
  /// step up is a step of help less, down to none, every step down one
  /// more, and the equipment's start weight is no floor); holds, cardio and
  /// bodyweight work at bodyweight by reps ([_Evaluation._repsMode]), never
  /// by a weight step; bodyweight work with added weight on it (a belt on a
  /// dip) by its own step, else the fine step ([_Evaluation._addedWeight]).
  /// Also null for an item planned by time or distance (0 reps: a
  /// hold or a run's v6 target, which nothing here moves yet) and for one
  /// with a set plan (P8's 5/3/1 or GZCLP, `RoutineExercise.setPlan`): its
  /// sets follow the plan, not one weight × reps.
  static ProgressionSuggestion? suggest({
    required RoutineExercise item,
    required Exercise exercise,
    required List<SetEntry> history,
    required ProgressionSettings settings,
    required DateTime now,
  }) {
    final rule = resolveRule(
      item: item,
      exercise: exercise,
      level: settings.level,
      suggestOwnRoutines: settings.suggestOwnRoutines,
    );
    if (rule == ProgressionRule.none || !movesItem(item)) return null;
    final assisted = exercise.tracking == ExerciseTracking.assisted;
    return _Evaluation(item, exercise, rule, sessionsFrom(history, assisted: assisted), settings, now).run();
  }

  /// Whether any rule moves [item] at all: one planned by reps, without a
  /// set plan. An item planned by time or distance (0 reps) or by a set plan
  /// gets no suggestion ([suggest]), so the builder doesn't offer it a rule
  /// either.
  static bool movesItem(RoutineExercise item) => item.targetReps > 0 && item.setPlan == null;

  /// [newestFirst] (one exercise's sets, `recentSetsFor`'s order) as
  /// workouts, newest first. Workouts with no working set of it (only
  /// warm-ups, say) are left out. An imported workout's second card of the
  /// exercise is numbered after its first ([numberedAsOneCard]). [assisted]
  /// reads the weights as assistance ([ProgressionSession.assisted]).
  static List<ProgressionSession> sessionsFrom(Iterable<SetEntry> newestFirst, {bool assisted = false}) {
    final bySession = <String, List<SetEntry>>{};
    for (final s in numberedAsOneCard(newestFirst)) {
      bySession.putIfAbsent(s.sessionId, () => []).add(s);
    }
    return [
      for (final MapEntry(key: id, value: sets) in bySession.entries) ?_session(id, sets, assisted),
    ];
  }

  /// How many workouts in a row, newest first, missed [reps] on one of the
  /// [sets] heaviest sets: the count that deloads at 3 (and LevelAdvisor's
  /// "miss streak"). Workouts short of sets are skipped (neutral); a hit
  /// ends the count. A miss counts at the newest working weight or above,
  /// but not at a weight a deload has since come down from, so the misses
  /// before a deload never deload again after it.
  ///
  /// [deloadTo] is where the rule's deload takes a weight (kg in and out):
  /// an older workout whose deload lands at or below the newest weight is
  /// one the newest came down from. Without it, a tenth or more heavier is
  /// (linear's deload); a rule that deloads by a step (double: 60 to 55 on
  /// a machine, under a tenth) passes its own.
  ///
  /// Assisted work ([ProgressionSession.assisted]) the other way round: a
  /// miss with less help counts, one with more ends it, and a deload adds
  /// help (without [deloadTo], a tenth or more less help came down).
  static int missStreak(
    List<ProgressionSession> sessions, {
    required int sets,
    required int reps,
    double Function(double kg)? deloadTo,
  }) {
    final assisted = sessions.firstOrNull?.assisted ?? false;
    double? w;
    var misses = 0;
    for (final s in sessions) {
      if (!s.isComplete(sets)) continue;
      final ws = s.workingWeight(sets);
      w ??= ws;
      if (s.hitAt(sets, reps)) break;
      final same = (ws - w).abs() <= _eps;
      if (!same) {
        if (assisted ? ws > w : ws < w) break;
        final bool cameDown;
        if (assisted) {
          cameDown = deloadTo == null ? ws <= w * deloadFactor + _eps : w >= deloadTo(ws) - _eps;
        } else {
          cameDown = deloadTo == null ? ws >= w / deloadFactor - _eps : w <= deloadTo(ws) + _eps;
        }
        if (cameDown) break;
      }
      misses++;
    }
    return misses;
  }

  /// [kg] of [exercise] one step harder, on a weight the equipment takes,
  /// in [settings]' unit (kg in and out): a step more, or for assisted work
  /// a step of help less, down to none.
  static double stepUp(double kg, Exercise exercise, ProgressionSettings settings) =>
      _Weights(exercise, settings.unit, settings.steps).harder(kg);

  /// [kg] of [exercise] one step easier: a step less, never below [floorKg]
  /// (by default the equipment's start weight, or [kg] when it is already
  /// lighter); for assisted work a step more help, with no floor.
  static double stepDown(double kg, Exercise exercise, ProgressionSettings settings,
      {double? floorKg}) {
    final weights = _Weights(exercise, settings.unit, settings.steps);
    return weights.easier(kg, floor: floorKg == null ? null : weights.show(floorKg));
  }

  /// Calibration's step down (§4.8): [kg] of [exercise] a step easier, never
  /// below the bar or one step ([lightestKg]), nor [kg] when it is lighter
  /// still. In the workout after a set rated Hard and short of the reps
  /// (`SessionPlanner.calibrate`), and so next time after such a last set
  /// ([calibratedStart]): one rule, one floor.
  static double calibrationEase(double kg, Exercise exercise, ProgressionSettings settings) =>
      stepDown(kg, exercise, settings, floorKg: math.min(kg, lightestKg(exercise, settings)));

  /// Where the workout after a first one that calibrated starts (§4.8): the
  /// last set's weight, [kg], or [calibrationEase]'s when it was rated
  /// [effort] Hard and its [reps] fell short of [item]'s (F238). The weight
  /// it found is what the next set would have had, not one it just failed.
  static double calibratedStart(
    double kg, {
    required Effort? effort,
    required int reps,
    required RoutineExercise item,
    required Exercise exercise,
    required ProgressionSettings settings,
  }) =>
      effort == Effort.hard && reps < item.targetReps ? calibrationEase(kg, exercise, settings) : kg;

  /// The lightest [exercise] can be loaded with weight on it, in kg: the
  /// bar for a barbell or EZ bar, otherwise one step.
  static double lightestKg(Exercise exercise, ProgressionSettings settings) {
    final weights = _Weights(exercise, settings.unit, settings.steps);
    final onBar = exercise.equipmentType == 'Barbell' || exercise.equipmentType == 'EZ bar';
    return weights.store(onBar ? weights.start : weights.step);
  }

  static ProgressionSession? _session(String id, List<SetEntry> sets, bool assisted) {
    DateTime? date;
    final byNumber = <int, List<SetEntry>>{};
    for (final s in sets) {
      final at = s.loggedAt;
      if (at != null && (date == null || at.isAfter(date))) date = at;
      if (s.setType.countsTowardTarget) byNumber.putIfAbsent(s.setNumber, () => []).add(s);
    }
    final numbers = byNumber.keys.toList()..sort();
    final groups = [
      for (final n in numbers) ?_group(n, byNumber[n]!, assisted: assisted),
    ];
    if (groups.isEmpty) return null;
    return ProgressionSession(sessionId: id, date: date, groups: groups, assisted: assisted);
  }

  /// The entries of one set number as a group; null for one side of a
  /// single-side set alone. The weaker side decides: the lower weight, or
  /// for [assisted] work the more help.
  static WorkGroup? _group(int setNumber, List<SetEntry> entries, {bool assisted = false}) {
    final sides = {for (final e in entries) e.side};
    if (!sides.contains(null) && sides.length < 2) return null;
    double? rpe;
    Effort? effort;
    for (final e in entries) {
      if (e.rpe case final r? when rpe == null || r > rpe) rpe = r;
      if (e.effort case final f? when effort == null || f.index > effort.index) effort = f;
    }
    return WorkGroup(
      setNumber: setNumber,
      reps: entries.map((e) => e.actualReps).reduce(math.min),
      weightKg: entries.map((e) => e.actualWeight).reduce(assisted ? math.max : math.min),
      rpe: rpe,
      effort: effort,
    );
  }
}

/// Weights in kilograms below 1 g apart are the same weight.
const _eps = 1e-6;

/// Steps and rounding for one exercise, worked out in the lifter's unit and
/// returned in kg.
class _Weights {
  _Weights(Exercise exercise, this.unit, StepPrefs prefs)
      : _equipmentStep = TrainingLimits.stepFor(exercise, unit, prefs: prefs),
        // What it starts at with nothing to go by (schema v6's tracking:
        // nothing for bodyweight work, a hold or cardio, the help it starts
        // with for assisted work).
        start = TrainingLimits.movesByWeight(exercise)
            ? TrainingLimits.startWeight(exercise.equipmentType, unit)
            : 0,
        assisted = exercise.tracking == ExerciseTracking.assisted,
        _ownStep = (exercise.weightStepKg ?? 0) > 0,
        _onBar = exercise.stepEquipment == 'Barbell' || exercise.stepEquipment == 'EZ bar';

  final WeightUnit unit;
  final double? _equipmentStep;

  /// The equipment's start weight, in [unit]: no deload or break goes
  /// below it (unless the weight already is), on a weight the equipment
  /// takes ([_floor]). For [assisted] work it is the help it starts with,
  /// and no floor: a deload adds help.
  final double start;

  /// The weight is assistance (`ExerciseTracking.assisted`): less is
  /// progress, so [harder] takes help off and [easier] adds it (manual
  /// steps, "For later chunks" of the merge of main into p8).
  final bool assisted;

  /// The exercise has its own step (`Exercise.weightStepKg`): its weights
  /// move by that from wherever they are.
  final bool _ownStep;
  final bool _onBar;

  /// Whether the equipment has a step (it isn't bodyweight, band or other).
  bool get hasStep => _equipmentStep != null;

  /// One step in [unit]: the equipment's (`TrainingLimits.stepFor`), or the
  /// fine step for weighted work on equipment without one.
  double get step => _equipmentStep ?? TrainingLimits.fineStep(unit);

  /// What a moved weight lands on, in [unit]: any multiple of the fine
  /// step on a bar (2.5 kg or 5 lb, the smallest pair of plates), a
  /// multiple of the step on a dumbbell rack, a stack or a kettlebell
  /// shelf; null (exactly a step away) for an exercise's own step.
  double? get _grid => _ownStep
      ? null
      : _onBar
          ? TrainingLimits.fineStep(unit)
          : step;

  double show(double kg) => (unit.fromKg(kg) * 1e6).round() / 1e6;
  double store(double value) => unit.toKg(value);

  double get stepKg => store(step);

  /// The RPE rule's cap in [unit]: `max(step, 5% of the weight)`, the 5% to
  /// the nearest step.
  double rpeCap(double kg) =>
      math.max(step, (show(kg) * ProgressionService.rpeCapShare / step).round() * step);

  /// [steps] steps harder than [kg]: [up], or for [assisted] work that
  /// much help less ([_lessHelp]).
  double harder(double kg, {int steps = 1, double? cap}) =>
      assisted ? _lessHelp(kg, steps: steps, cap: cap) : up(kg, steps: steps, cap: cap);

  /// A step easier than [kg]: [down], or for [assisted] work a step more
  /// help (no floor: the start weight is the help it began with).
  double easier(double kg, {double? floor}) => assisted ? _moreHelp(kg) : down(kg, floor: floor);

  /// [kg] of help less [steps] steps, no more than [cap] (in [unit]) nor
  /// 10 kg / 20 lb, on the nearest weight the equipment takes at or above
  /// that, and never below none.
  double _lessHelp(double kg, {int steps = 1, double? cap}) {
    final w = show(kg);
    final limit = math.min(cap ?? double.infinity, ProgressionService.maxIncrease(unit));
    final target = math.max(0.0, w - math.min(steps * step, limit));
    final grid = _grid;
    if (grid == null) return store(target);
    var snapped = (target / grid).round() * grid;
    if (snapped < target - _eps) snapped += grid;
    return store(snapped < w - _eps ? snapped : target);
  }

  /// [kg] of help plus [steps] steps, on the nearest weight the equipment
  /// takes at or below that.
  double _moreHelp(double kg, {int steps = 1}) {
    final w = show(kg);
    final target = w + steps * step;
    final grid = _grid;
    if (grid == null) return store(target);
    var snapped = (target / grid).round() * grid;
    if (snapped > target + _eps) snapped -= grid;
    return store(snapped > w + _eps ? snapped : target);
  }

  /// [kg] plus [steps] steps, no more than [cap] (in [unit]) nor 10 kg /
  /// 20 lb, on the nearest weight the equipment takes at or below that.
  double up(double kg, {int steps = 1, double? cap}) {
    final w = show(kg);
    final limit = math.min(cap ?? double.infinity, ProgressionService.maxIncrease(unit));
    final target = w + math.min(steps * step, limit);
    final grid = _grid;
    if (grid == null) return store(target);
    var snapped = (target / grid).round() * grid;
    if (snapped > target + _eps) snapped -= grid;
    return store(snapped > w + _eps ? snapped : target);
  }

  /// The least a deload, a step down or a break takes [w] (in [unit]) to:
  /// the start weight, on the heaviest weight the equipment takes at or
  /// below it (a 2 kg dumbbell rack has 4 kg, not the 5 kg start), or [w]
  /// itself when it is no heavier than the start.
  double _floor(double w) {
    if (w <= start + _eps) return w;
    final grid = _grid;
    if (grid == null) return start;
    final onGrid = (start / grid + 1e-9).floor() * grid;
    return onGrid > _eps ? onGrid : start;
  }

  /// [kg] less one step, on the nearest weight at or above that, and never
  /// below [floor] (in [unit]; by default [_floor]'s).
  double down(double kg, {double? floor}) {
    final w = show(kg);
    final target = w - step;
    final grid = _grid;
    var next = target;
    if (grid != null) {
      var snapped = (target / grid).round() * grid;
      if (snapped < target - _eps) snapped += grid;
      if (snapped < w - _eps) next = snapped;
    }
    return store(math.max(next, math.max(0, floor ?? _floor(w))));
  }

  /// The deload: 90% of [kg] rounded down, at least one step less, never
  /// below the start weight ([_floor]). For [assisted] work a step more
  /// help.
  double deload(double kg) {
    if (assisted) return _moreHelp(kg);
    final w = show(kg);
    final target =
        math.min(_roundDown(w, w * ProgressionService.deloadFactor), _roundDown(w, w - step));
    return store(math.max(target, _floor(w)));
  }

  /// [factor] of [kg] rounded down, never below the start weight
  /// ([_floor]). For [assisted] work, easing in is more help: a step for
  /// 90%, two for 80%.
  double scaled(double kg, double factor) {
    if (assisted) return _moreHelp(kg, steps: factor < ProgressionService.breakFactor - _eps ? 2 : 1);
    final w = show(kg);
    return store(math.max(_roundDown(w, w * factor), _floor(w)));
  }

  /// [share] of [kg] (the top_set rule's back-off sets), on the nearest
  /// weight the equipment takes (without a grid, a whole number of steps
  /// below [kg]), never above [kg] nor below the start weight ([_floor]).
  double backOff(double kg, double share) {
    final w = show(kg);
    final grid = _grid;
    final target = grid == null
        ? w - (w * (1 - share) / step).round() * step
        : (w * share / grid).round() * grid;
    return store(math.min(w, math.max(target, _floor(w))));
  }

  /// [value] (below [w]) rounded down onto the grid, or without one to a
  /// whole number of steps below [w]; never below 0.
  double _roundDown(double w, double value) {
    final grid = _grid;
    final down = grid == null
        ? w - ((w - value) / step - 1e-9).ceil() * step
        : (value / grid + 1e-9).floor() * grid;
    return math.max(0, down);
  }
}

/// One [ProgressionService.suggest]: the item, its workouts and the
/// lifter's settings.
class _Evaluation {
  _Evaluation(this.item, this.exercise, this.rule, this.sessions, this.settings, this.now)
      : weights = _Weights(exercise, settings.unit, settings.steps);

  final RoutineExercise item;
  final Exercise exercise;
  final ProgressionRule rule;
  final List<ProgressionSession> sessions;
  final ProgressionSettings settings;
  final DateTime now;
  final _Weights weights;

  /// S and r.
  int get sets => item.targetSets;
  int get reps => item.targetReps;

  /// R for [applied]: the top of the range, or for double without one r + 2.
  int topReps(ProgressionRule applied) =>
      item.targetRepsMax ?? (applied == ProgressionRule.doubleProgression ? reps + 2 : reps);

  List<int> get _atReps => List.filled(sets, reps);

  /// Assisted work: its weight is help ([_Weights.assisted]).
  bool get _assisted => weights.assisted;

  /// Whether the weight moves at all (schema v6's tracking): weight × reps
  /// and assisted work ([TrainingLimits.movesByWeight]), and bodyweight work
  /// with added weight ([_addedWeight]); but not on bodyweight equipment
  /// (P5b's rule, whatever the tracking says), nor a hold or cardio.
  bool get _movesByWeight =>
      _assisted ||
      (!exercise.isBodyweight && (TrainingLimits.movesByWeight(exercise) || _addedWeight));

  /// Bodyweight work (a dip, a pull-up) whose logged weight is what the
  /// lifter adds to it (a belt, a vest): reps mode while there is none, so
  /// bodyweight work never gets a kg step of its own; with some on (or a
  /// target weight), it moves by the exercise's own step, else the fine
  /// step (levels doc §8.2: "reps mode; 2.5 if w > 0", P5b's rule before
  /// v6). A held weight is the lifter's choice of load.
  bool get _addedWeight => exercise.tracking == ExerciseTracking.bodyweight;

  /// [next] is easier than [w]: less weight, or more help.
  bool _eased(double next, double w) => _assisted ? next > w + _eps : next < w - _eps;

  /// [next] is harder than [w]: more weight, or less help.
  bool _harder(double next, double w) => _assisted ? next < w - _eps : next > w + _eps;

  ProgressionSuggestion run() {
    if (sessions.isEmpty) return _start();
    final newest = sessions.first;
    // The top set's weight decides under top_set: its back-off sets are
    // lighter on purpose (the S-th heaviest would be one of them).
    final w = newest.workingWeight(rule == ProgressionRule.topSet ? 1 : sets);
    // Reps mode: no weight that moves, or none on it (assisted work with
    // no help left has nothing to take off).
    final repsMode = !_movesByWeight || (_assisted ? w <= _eps : w <= _eps && item.targetWeight <= _eps);
    // A top set's weights vary on purpose: that is no calibration.
    final calibrated = settings.calibrates &&
        !repsMode &&
        sessions.length == 1 &&
        newest.weightsVary &&
        rule != ProgressionRule.topSet;
    // Calibrated: from its last set, a step lighter when that was hard and
    // short ([ProgressionService.calibratedStart]).
    final lastSet = newest.groups.last;
    final from = calibrated
        ? ProgressionService.calibratedStart(lastSet.weightKg,
            effort: lastSet.effort, reps: lastSet.reps, item: item, exercise: exercise, settings: settings)
        : w;
    final eased = calibrated && _eased(from, lastSet.weightKg);

    final days = newest.date == null ? null : calendarDaysBetween(newest.date!, now);
    final onBreak = days != null && days >= ProgressionService.breakDays;
    if (onBreak && settings.level != ExperienceLevel.advanced) {
      return _break(days, from, repsMode: repsMode);
    }
    final suggestion = calibrated
        ? _make(
            eased ? ProgressionAction.deload : ProgressionAction.hold,
            from,
            _atReps,
            eased
                ? CalibratedReason(weightKg: from, fromKg: lastSet.weightKg, reps: lastSet.reps, targetReps: reps)
                : CalibratedReason(weightKg: from),
            fromKg: lastSet.weightKg)
        : !newest.isComplete(sets)
            ? _incomplete(newest, w, repsMode: repsMode)
            : repsMode
                ? _repsMode(newest, w)
                : switch (rule) {
                    ProgressionRule.linear => _linear(newest, w),
                    ProgressionRule.rpe => _rpe(newest, w),
                    ProgressionRule.topSet => _topSet(newest, w),
                    _ => _double(newest, w),
                  };
    return onBreak ? suggestion._withBreak(days) : suggestion;
  }

  ProgressionSuggestion _make(
    ProgressionAction action,
    double weightKg,
    List<int> plan,
    ProgressionReason reason, {
    double? fromKg,
    ProgressionRule? applied,
    double? capKg,
    bool weighted = true,
  }) =>
      ProgressionSuggestion(
        rule: rule,
        applied: applied ?? rule,
        action: action,
        weightKg: weightKg,
        reps: List.unmodifiable(plan),
        reason: reason,
        fromKg: fromKg,
        stepKg: weighted ? weights.stepKg : null,
        capKg: capKg,
        basis: sessions,
        assisted: _assisted,
        backOffKg: weighted ? _backOffFor(weightKg, plan.length) : null,
      );

  /// The back-off sets' weight after a top set at [kg], with [count]
  /// working sets: top_set's, by weight and with a set after the top one;
  /// null otherwise (assisted work's sets stay alike).
  double? _backOffFor(double kg, int count) =>
      rule == ProgressionRule.topSet && count > 1 && !_assisted && kg > _eps
          ? weights.backOff(kg, _backOffShare)
          : null;

  /// The back-off sets' share of the top set: last time's, to the nearest
  /// 2.5% (50 to 97.5%), when they were a step or more lighter than it;
  /// else [ProgressionService.backOffShare]. What the lifter set them at
  /// carries on as the top set moves.
  late final double _backOffShare = () {
    final newest = sessions.firstOrNull;
    if (newest == null || newest.groups.length < 2) return ProgressionService.backOffShare;
    final top = _topOnly(newest).groups.single;
    final rest = [for (final g in newest.groups) if (g.setNumber != top.setNumber) g.weightKg].reduce(math.max);
    if (top.weightKg <= _eps || rest > top.weightKg - weights.stepKg + _eps) return ProgressionService.backOffShare;
    return ((rest / top.weightKg * 40).round() / 40).clamp(0.5, 0.975).toDouble();
  }();

  /// 2. Never done: the routine's targets. Calibration starts at the
  /// routine's weight, or with none yet (an Intermediate program's items,
  /// or one added at Intermediate: "empty, hint 0") at the equipment's
  /// start weight, as a Beginner's new item would (§4.4).
  ProgressionSuggestion _start() {
    // The reps its rows show, not R: one number on the card (F231).
    final repsMax = item.hasRange ? item.targetRepsMax : null;
    // Bodyweight work is weighted only with a weight planned on it: an own
    // step alone doesn't make a dip a weighted one.
    final weighted =
        _movesByWeight && ((weights.hasStep && !_addedWeight) || item.targetWeight > _eps);
    final startKg = item.targetWeight > _eps ? item.targetWeight : weights.store(weights.start);
    final calibrates = settings.calibrates && weighted && startKg > _eps;
    return _make(
      ProgressionAction.start,
      calibrates ? startKg : item.targetWeight,
      _atReps,
      calibrates
          ? CalibratingReason(startKg: startKg, reps: reps, repsMax: repsMax)
          : FirstTimeReason(reps: reps, repsMax: repsMax, weighted: weighted),
      weighted: weighted,
    );
  }

  /// 3. A break: 90% (or 80%) of the weight, at the bottom of the reps.
  ProgressionSuggestion _break(int days, double w, {required bool repsMode}) {
    final factor =
        days >= ProgressionService.longBreakDays ? ProgressionService.longBreakFactor : ProgressionService.breakFactor;
    final next = repsMode ? w : weights.scaled(w, factor);
    return _make(
      ProgressionAction.returnFromBreak,
      next,
      _atReps,
      LongBreakReason(days: days, factor: factor, fromKg: w, toKg: next),
      fromKg: w,
      weighted: !repsMode,
    )._withBreak(days);
  }

  /// Fewer working sets than the target: hold, finishing the sets.
  ProgressionSuggestion _incomplete(ProgressionSession newest, double w, {required bool repsMode}) {
    final top = topReps(rule);
    final done = newest.topInOrder(sets).map((g) => g.reps);
    return _make(
      ProgressionAction.incomplete,
      w,
      [
        for (final n in done) repsMode ? n : n.clamp(reps, top),
        for (var i = newest.groups.length; i < sets; i++) reps,
      ],
      IncompleteReason(done: newest.groups.length, target: sets, weightKg: w),
      fromKg: w,
      weighted: !repsMode,
    );
  }

  /// 4. Linear: a hit adds a step (a Hard one holds once first); 3 misses
  /// in a row deload.
  ProgressionSuggestion _linear(ProgressionSession newest, double w) {
    if (newest.hitAt(sets, reps)) {
      if (_holdsHard(newest, reps, w)) {
        return _make(ProgressionAction.hold, w, _atReps, HardHoldReason(weightKg: w), fromKg: w);
      }
      final next = weights.harder(w);
      return _make(
        ProgressionAction.increase,
        next,
        _atReps,
        HitTargetReason(reps: _repsOf(newest), fromKg: w, toKg: next),
        fromKg: w,
        capKg: weights.stepKg,
      );
    }
    final misses = ProgressionService.missStreak(sessions, sets: sets, reps: reps, deloadTo: weights.deload);
    if (misses >= ProgressionService.missesToDeload) {
      final next = weights.deload(w);
      return _make(
        _eased(next, w) ? ProgressionAction.deload : ProgressionAction.hold,
        next,
        _atReps,
        DeloadReason(misses: misses, fromKg: w, toKg: next),
        fromKg: w,
      );
    }
    return _make(ProgressionAction.hold, w, _atReps, MissedReason(misses: misses, weightKg: w), fromKg: w);
  }

  /// 5. Double: the top of the range on every set adds a step and goes back
  /// to the bottom (if the effort allows); in the range adds a rep a set; 3
  /// misses of the bottom in a row take a step off.
  ProgressionSuggestion _double(ProgressionSession newest, double w,
      {ProgressionRule applied = ProgressionRule.doubleProgression}) {
    final top = topReps(applied);
    final last = _repsOf(newest);
    if (newest.hitAt(sets, top)) {
      final held = _doubleGate(newest, top, w);
      if (held != null) {
        return _make(ProgressionAction.hold, w, [for (final n in last) n.clamp(reps, top)], held,
            fromKg: w, applied: applied);
      }
      final next = weights.harder(w);
      return _make(
        ProgressionAction.increase,
        next,
        _atReps,
        TopOfRangeReason(reps: top, fromKg: w, toKg: next),
        fromKg: w,
        applied: applied,
        capKg: weights.stepKg,
      );
    }
    if (newest.hitAt(sets, reps)) {
      final to = [for (final n in last) math.min(top, n + 1)];
      return _make(ProgressionAction.addReps, w, to, AddRepsReason(from: last, to: to, weightKg: w),
          fromKg: w, applied: applied);
    }
    // Double's deload is one step, often under a tenth (60 to 55 on a
    // stack): the misses before it end at the weight it came down from.
    final misses = ProgressionService.missStreak(sessions,
        sets: sets, reps: reps, deloadTo: (kg) => weights.easier(kg));
    if (misses >= ProgressionService.missesToDeload) {
      final next = weights.easier(w);
      return _make(
        _eased(next, w) ? ProgressionAction.deload : ProgressionAction.hold,
        next,
        _atReps,
        DeloadReason(misses: misses, fromKg: w, toKg: next),
        fromKg: w,
        applied: applied,
      );
    }
    return _make(ProgressionAction.hold, w, [for (final n in last) n.clamp(reps, top)],
        MissedReason(misses: misses, weightKg: w),
        fromKg: w, applied: applied);
  }

  /// Why the top of the range doesn't add weight yet, or null when it does.
  /// A Beginner goes by reps alone, with the one-workout Hard hold.
  /// Intermediate and Advanced lifters need the last rated set's RPE at
  /// most the target (or 9) plus 0.5; rated Easy / Good / Hard instead,
  /// the Hard hold applies; not rated, it passes.
  ProgressionReason? _doubleGate(ProgressionSession newest, int top, double w) {
    final rpe = newest.lastRated?.rpe;
    if (settings.level != ExperienceLevel.beginner && rpe != null) {
      final limit = (item.targetRpe ?? ProgressionService.doubleGateRpe) + ProgressionService.gateMargin;
      return rpe <= limit + _eps ? null : TooHardReason(rpe: rpe, limit: limit, weightKg: w);
    }
    return _holdsHard(newest, top, w) ? HardHoldReason(weightKg: w) : null;
  }

  /// 6. RPE: the hardest of the top sets against the target moves the
  /// weight 2, 1, 0 or −1 steps, capped. With no RPE logged, double.
  ProgressionSuggestion _rpe(ProgressionSession newest, double w) {
    final topGroups = newest.top(sets);
    if (!topGroups.any((g) => g.rpe != null)) {
      return _double(newest, w);
    }
    final target = item.targetRpe ?? ProgressionService.defaultTargetRpe;
    // A set short of the reps was as hard as it gets.
    final hardest = topGroups.map((g) => g.reps < reps ? 10.0 : g.rpe ?? 0).reduce(math.max);
    final steps = hardest <= target - 1 + _eps
        ? 2
        : hardest <= target + ProgressionService.gateMargin + _eps
            ? 1
            : hardest < 10 - _eps
                ? 0
                : -1;
    final cap = weights.rpeCap(w);
    final next = steps > 0
        ? weights.harder(w, steps: steps, cap: cap)
        : steps < 0
            ? weights.easier(w)
            : w;
    final top = topReps(ProgressionRule.rpe);
    return _make(
      _harder(next, w)
          ? ProgressionAction.increase
          : _eased(next, w)
              ? ProgressionAction.deload
              : ProgressionAction.hold,
      next,
      [for (final n in _repsOf(newest)) n.clamp(reps, top)],
      EffortReason(topRpe: hardest, targetRpe: target, steps: steps, fromKg: w, toKg: next),
      fromKg: w,
      capKg: steps > 0
          ? weights.store(math.min(cap, ProgressionService.maxIncrease(settings.unit)))
          : null,
    );
  }

  /// 7. Top set (Pro's periodized blocks): set 1 is the top set and moves by
  /// itself, as the RPE rule moves a lift (by its reps, as double, with no
  /// RPE on it), so hard back-off sets never hold it back; the back-off sets
  /// after it follow at their share of it ([_backOffShare]), at last
  /// time's reps within the range.
  ProgressionSuggestion _topSet(ProgressionSession newest, double w) {
    // Each workout as its top set alone, so its RPE, its reps and the
    // misses are the top set's, never a back-off set's.
    final tops = [for (final s in sessions) _topOnly(s)];
    final one = _Evaluation(item.copyWith(targetSets: 1), exercise, ProgressionRule.rpe, tops, settings, now);
    final top = one._rpe(tops.first, w);
    final first = tops.first.groups.single;
    final backOff = [
      for (final g in newest.groups)
        if (g.setNumber != first.setNumber) g.reps.clamp(reps, topReps(rule)),
    ].take(sets - 1).toList();
    final plan = [top.reps.first, ...backOff, for (var i = backOff.length + 1; i < sets; i++) reps];
    return _make(
      top.action,
      top.weightKg,
      plan,
      TopSetReason(reason: top.reason, backOffKg: _backOffFor(top.weightKg, plan.length)),
      fromKg: w,
      applied: top.applied == ProgressionRule.rpe ? rule : top.applied,
      capKg: top.capKg,
    );
  }

  /// [s] as its top set alone: its heaviest working set (the least help for
  /// assisted work), the first of equals.
  static ProgressionSession _topOnly(ProgressionSession s) {
    final heaviest = s.top(1).first.weightKg;
    final first = s.groups.firstWhere((g) => (g.weightKg - heaviest).abs() <= _eps);
    return ProgressionSession(sessionId: s.sessionId, date: s.date, groups: [first], assisted: s.assisted);
  }

  /// 8. Reps mode (bodyweight, or no weight at all): a rep more on the set
  /// with the fewest up to the top (R, or 20 without a range), then a set
  /// more up to 4, then the harder version's tip.
  ///
  /// The sets are those last time had, up to 4, when that was more than
  /// the routine's: the set the ladder added is done in the workout (its
  /// plan has a row more than the routine), so the next workout builds on
  /// it whether or not the routine's count was raised at the finish.
  ProgressionSuggestion _repsMode(ProgressionSession newest, double w) {
    final top = topReps(rule);
    final cap = top > reps ? top : ProgressionService.repsModeCap;
    final done = math.max(sets, math.min(ProgressionService.maxSets, newest.groups.length));
    final last = [for (final g in newest.topInOrder(done)) g.reps];
    if (last.any((n) => n < cap)) {
      final lowest = last.indexOf(last.reduce(math.min));
      final to = [...last]..[lowest] = math.min(cap, last[lowest] + 1);
      return _make(ProgressionAction.addReps, w, to, MoreRepsReason(from: last, to: to),
          fromKg: w, weighted: false);
    }
    if (done < ProgressionService.maxSets) {
      return _make(ProgressionAction.addSet, w, [...last, reps], AddSetReason(sets: done + 1, reps: cap),
          fromKg: w, weighted: false);
    }
    final variant = StarterPrograms.harderVariant[exercise.id];
    return variant == null
        ? _make(ProgressionAction.hold, w, last, MaxedOutReason(sets: done, reps: cap, weightKg: w),
            fromKg: w, weighted: false)
        : _make(ProgressionAction.harderVariant, w, last,
            HarderVariantReason(exerciseId: variant, reps: cap),
            fromKg: w, weighted: false);
  }

  /// Whether a hit of [n] reps rated Hard holds: only once, so not when the
  /// workout before it (short ones skipped) already hit [n] at this weight
  /// or more.
  /// "Or more" is harder: for assisted work, as much help or less.
  bool _holdsHard(ProgressionSession newest, int n, double w) {
    if (!(newest.lastRated?.isHard ?? false)) return false;
    final before = sessions.skip(1).where((s) => s.isComplete(sets)).firstOrNull;
    return before == null || !before.hitAt(sets, n) || _eased(before.workingWeight(sets), w);
  }

  /// The reps of [s]'s top sets, set by set.
  List<int> _repsOf(ProgressionSession s) => [for (final g in s.topInOrder(sets)) g.reps];
}
