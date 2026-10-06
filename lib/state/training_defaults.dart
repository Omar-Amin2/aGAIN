import '../config/level_presets.dart';
import '../config/training_limits.dart';
import '../models/exercise.dart';
import '../models/experience_level.dart';
import '../models/set_entry.dart';
import '../models/workout_session.dart';
import '../services/prefill_policy.dart';
import '../utils/units.dart';
import 'training_profile.dart';

/// What an exercise added to a routine starts with (roadmap §4.4): its
/// working sets, reps (or rep range), target RPE and weight.
class NewItemDefaults {
  const NewItemDefaults({
    required this.sets,
    required this.reps,
    this.repsMax,
    this.targetRpe,
    required this.weightKg,
  });

  final int sets;

  /// Reps per set, or the bottom of the range when [repsMax] is set.
  final int reps;

  /// The top of the range; null for a fixed count.
  final int? repsMax;

  /// Planned effort (RPE); null for none.
  final double? targetRpe;

  /// Kilograms; null leaves the weight empty, with [weightHint] as its
  /// hint, for the lifter to fill in.
  final double? weightKg;

  /// What an empty weight field shows greyed out.
  static const weightHint = '0';

  /// "3 × 10", "3 × 8–12" or "3 × 5–8 @ RPE 8".
  String get label {
    final count = repsMax == null ? '$reps' : '$reps–$repsMax';
    final rpe = targetRpe == null ? '' : ' @ RPE ${formatNumber(targetRpe!)}';
    return '$sets × $count$rpe';
  }

  @override
  bool operator ==(Object other) =>
      other is NewItemDefaults &&
      other.sets == sets &&
      other.reps == reps &&
      other.repsMax == repsMax &&
      other.targetRpe == targetRpe &&
      other.weightKg == weightKg;

  @override
  int get hashCode => Object.hash(sets, reps, repsMax, targetRpe, weightKg);

  @override
  String toString() => 'NewItemDefaults($label, ${weightKg ?? 'empty'} kg)';
}

/// The level's defaults (`LevelPresets.defaults`) applied to one exercise:
/// pure functions, so the routine builder, onboarding and the workout
/// screen all start new exercises the same way.
///
/// The routine builder (rebuilt in P4) is to call [newItem] when exercises
/// are added, with [lastTopSet] over `HistoryStore`; until the P4/P5 merge
/// wires it, it keeps its own 3 × 10 at 0. The workout calls
/// [freeformDraft] for an exercise with nothing to go by
/// (`ActiveSessionController.start`'s `freshDraft`).
abstract final class TrainingDefaults {
  /// The targets of [exercise] when it is added to a routine at [level]:
  ///
  /// | | Beginner | Intermediate | Advanced |
  /// |---|---|---|---|
  /// | Big lift | 3 × 10 | 3 × 6–10 | 3 × 5–8 @ RPE 8 |
  /// | Other | 3 × 10 | 3 × 8–12 | 3 × 8–12 |
  /// | Weight | [lastTopSet], else the start weight | [lastTopSet], else empty | same |
  ///
  /// "Big lift" is [Exercise.isBigLift], as for rest. [lastTopSet] is the
  /// heaviest working set of the exercise's last workout ([topSet]); the
  /// start weight is its equipment's ([TrainingLimits.startWeightKg] in
  /// [unit], so 45 lb in pounds).
  static NewItemDefaults newItem({
    required ExperienceLevel level,
    required Exercise exercise,
    SetEntry? lastTopSet,
    WeightUnit unit = WeightUnit.kg,
  }) {
    final d = LevelPresets.defaultsFor(level);
    final big = exercise.isBigLift;
    final reps = big ? d.compoundReps : d.otherReps;
    final double? weight = lastTopSet != null
        ? lastTopSet.actualWeight
        : d.newItemAtStartWeight
            ? TrainingLimits.startWeightKg(exercise.equipmentType, unit)
            : null;
    return NewItemDefaults(
      sets: d.newItemSets,
      reps: reps.reps,
      repsMax: reps.max,
      targetRpe: big ? d.compoundTargetRpe : null,
      weightKg: weight,
    );
  }

  /// The first set of [exercise] in a workout when there is nothing to go
  /// by (no target, no history): `PrefillPolicy.seedFor`'s last rule.
  /// [LevelDefaults.freeformReps] reps (10, or 8 for Advanced) at the
  /// equipment's start weight for a Beginner (as a new routine item gets),
  /// at 0 otherwise, as before levels.
  static DraftSeed freeformDraft({
    required ExperienceLevel level,
    required Exercise exercise,
    WeightUnit unit = WeightUnit.kg,
  }) {
    final d = LevelPresets.defaultsFor(level);
    return DraftSeed(
      reps: d.freeformReps,
      weightKg: d.newItemAtStartWeight
          ? TrainingLimits.startWeightKg(exercise.equipmentType, unit)
          : PrefillPolicy.defaultWeightKg,
      source: PrefillSource.defaults,
    );
  }

  /// [exerciseId]'s [topSet] in the newest of [sessions] (finished
  /// workouts, `HistoryStore.sessions`) that has one, for [newItem]'s
  /// `lastTopSet`; null when it was never done. Deleted workouts don't
  /// count.
  static SetEntry? lastTopSet({
    required Iterable<WorkoutSession> sessions,
    required Map<String, List<SetEntry>> setsBySession,
    required String exerciseId,
  }) {
    WorkoutSession? newest;
    SetEntry? top;
    for (final s in sessions) {
      if (s.isDeleted || (newest != null && !s.date.isAfter(newest.date))) continue;
      final sets = setsBySession[s.id] ?? const <SetEntry>[];
      final best = topSet(sets.where((e) => e.exerciseId == exerciseId));
      if (best == null) continue;
      newest = s;
      top = best;
    }
    return top;
  }

  /// The top set of one workout's [sets] of an exercise: the heaviest set
  /// that counts toward the target (warm-ups and drop sets left out), the
  /// one with more reps on a tie, the first logged on a tie of both. Null
  /// when none counts.
  static SetEntry? topSet(Iterable<SetEntry> sets) {
    SetEntry? best;
    for (final s in sets) {
      if (!s.setType.countsTowardTarget) continue;
      if (best == null ||
          s.actualWeight > best.actualWeight ||
          (s.actualWeight == best.actualWeight && s.actualReps > best.actualReps)) {
        best = s;
      }
    }
    return best;
  }
}

/// [TrainingDefaults] at the lifter's level ([TrainingProfile.effectiveLevel]).
extension TrainingProfileDefaults on TrainingProfile {
  /// [TrainingDefaults.newItem] at the lifter's level.
  NewItemDefaults newItemFor(Exercise exercise,
          {SetEntry? lastTopSet, WeightUnit unit = WeightUnit.kg}) =>
      TrainingDefaults.newItem(
          level: effectiveLevel, exercise: exercise, lastTopSet: lastTopSet, unit: unit);

  /// [TrainingDefaults.freeformDraft] at the lifter's level.
  DraftSeed freeformDraftFor(Exercise exercise, {WeightUnit unit = WeightUnit.kg}) =>
      TrainingDefaults.freeformDraft(level: effectiveLevel, exercise: exercise, unit: unit);
}
