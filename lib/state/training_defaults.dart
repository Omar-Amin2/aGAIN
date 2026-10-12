import '../config/level_presets.dart';
import '../config/timed_sets.dart';
import '../config/training_limits.dart';
import '../models/exercise.dart';
import '../models/exercise_tracking.dart';
import '../models/experience_level.dart';
import '../models/feature.dart';
import '../models/set_entry.dart';
import '../models/workout_session.dart';
import '../services/prefill_policy.dart';
import '../utils/units.dart';
import 'training_profile.dart';
import '../l10n/l10n.dart';

/// What an exercise added to a routine starts with (roadmap §4.4): its
/// working sets, reps (or rep range), target RPE and weight.
class NewItemDefaults {
  const NewItemDefaults({
    required this.sets,
    required this.reps,
    this.repsMax,
    this.targetRpe,
    required this.weightKg,
    this.durationSeconds,
    this.distanceM,
  });

  final int sets;

  /// Reps per set, or the bottom of the range when [repsMax] is set.
  final int reps;

  /// The top of the range; null for a fixed count.
  final int? repsMax;

  /// Planned effort (RPE); null for none.
  final double? targetRpe;

  /// Kilograms; null when there is nothing to start from (no history, and
  /// not a Beginner). The routine builder saves that as 0, which its KG
  /// cell shows and its dialog opens on, selected, for the lifter to type
  /// over (`target_weight` is NOT NULL; the P4/P5 merge's call).
  final double? weightKg;

  /// A hold's or a run's time target, for an exercise logged without reps
  /// (reps are then 0); null otherwise.
  final int? durationSeconds;

  /// A run's distance target in meters; null without one.
  final double? distanceM;

  /// "3 × 10", "3 × 8–12", "3 × 5–8 @ RPE 8", or "3 × 0:30" for a hold.
  String get label {
    if (reps == 0) {
      final time = durationSeconds == null ? '' : formatDuration(durationSeconds!);
      final distance = distanceM == null ? '' : '${formatNumber(distanceM! / 1000)} km';
      return '$sets × ${[distance, time].where((t) => t.isNotEmpty).join(' · ')}';
    }
    final count = repsMax == null ? '$reps' : '$reps–$repsMax';
    final rpe = targetRpe == null ? '' : tr(' @ RPE {0}', [formatNumber(targetRpe!)]);
    return '$sets × $count$rpe';
  }

  @override
  bool operator ==(Object other) =>
      other is NewItemDefaults &&
      other.sets == sets &&
      other.reps == reps &&
      other.repsMax == repsMax &&
      other.targetRpe == targetRpe &&
      other.weightKg == weightKg &&
      other.durationSeconds == durationSeconds &&
      other.distanceM == distanceM;

  @override
  int get hashCode => Object.hash(sets, reps, repsMax, targetRpe, weightKg, durationSeconds, distanceM);

  @override
  String toString() => 'NewItemDefaults($label, ${weightKg ?? 'no'} kg)';
}

/// The level's defaults (`LevelPresets.defaults`) applied to one exercise:
/// pure functions, so the routine builder, onboarding and the workout
/// screen all start new exercises the same way.
///
/// The routine builder calls [newItem] when exercises are added, with
/// [lastTopSet] over `HistoryStore`, through `newRoutineItem`
/// (`state/routine_item_draft.dart`, P4's one new-item function). The
/// workout calls [freeformDraft] for an exercise with nothing to go by
/// (`ActiveSessionController.start`'s `freshDraft`, from the launcher).
abstract final class TrainingDefaults {
  /// The targets of [exercise] when it is added to a routine at [level]:
  ///
  /// | | Beginner | Intermediate | Advanced |
  /// |---|---|---|---|
  /// | Big lift | 3 × 10 | 3 × 6–10 | 3 × 5–8 @ RPE 8 |
  /// | Other | 3 × 10 | 3 × 8–12 | 3 × 8–12 |
  /// | Weight | [lastTopSet], else the start weight | [lastTopSet], else none | same |
  ///
  /// Without [advancedTargets] (`Feature.builderAdvanced` off, whatever the
  /// level) a range is its bottom as a fixed count and there is no target
  /// RPE: 3 × 6 and 3 × 8 for an Intermediate, 3 × 5 and 3 × 8 for an
  /// Advanced lifter ([LevelDefaults.newItemReps]). Null takes [level]'s
  /// preset for the flag; the builder passes the lifter's own.
  ///
  /// "Big lift" is [Exercise.isBigLift], as for rest. [lastTopSet] is the
  /// heaviest working set of the exercise's last workout ([topSet]); the
  /// start weight is its equipment's ([TrainingLimits.startWeightFor] in
  /// [unit], so 45 lb in pounds), and none for an exercise whose v6
  /// tracking has no load to start at (bodyweight reps, a hold, cardio).
  ///
  /// An exercise logged without reps (a hold, cardio: v6's tracking) aims
  /// at a time instead, 0 reps (the row's metric CHECK takes the time):
  /// [lastTopSet]'s time and distance, else [TimedSets.defaultHoldSeconds]
  /// for a hold and one set of [TimedSets.defaultCardioSeconds] for cardio.
  /// No target RPE and no rep range for those.
  static NewItemDefaults newItem({
    required ExperienceLevel level,
    required Exercise exercise,
    bool? advancedTargets,
    SetEntry? lastTopSet,
    WeightUnit unit = WeightUnit.kg,
  }) {
    final d = LevelPresets.defaultsFor(level);
    if (!exercise.tracking.usesReps) {
      final hold = exercise.tracking == ExerciseTracking.duration;
      final lastTime = lastTopSet?.durationSeconds;
      final lastDistance = lastTopSet?.distanceM;
      return NewItemDefaults(
        sets: hold ? d.newItemSets : 1,
        reps: 0,
        weightKg: hold && (lastTopSet?.actualWeight ?? 0) > 0
            ? lastTopSet!.actualWeight
            : d.newItemAtStartWeight
                ? 0
                : null,
        durationSeconds: lastTime != null && lastTime > 0
            ? lastTime
            : lastDistance != null && lastDistance > 0
                ? null
                : hold
                    ? TimedSets.defaultHoldSeconds
                    : TimedSets.defaultCardioSeconds,
        distanceM: hold || lastDistance == null || lastDistance <= 0 ? null : lastDistance,
      );
    }
    final big = exercise.isBigLift;
    final advanced = advancedTargets ?? LevelPresets.isOn(level, Feature.builderAdvanced);
    final reps = d.newItemReps(bigLift: big, advancedTargets: advanced);
    final double? weight = lastTopSet != null
        ? lastTopSet.actualWeight
        : d.newItemAtStartWeight
            ? TrainingLimits.startWeightFor(exercise, unit)
            : null;
    return NewItemDefaults(
      sets: d.newItemSets,
      reps: reps.reps,
      repsMax: reps.max,
      targetRpe: d.newItemTargetRpe(bigLift: big, advancedTargets: advanced),
      weightKg: weight,
    );
  }

  /// The first set of [exercise] in a workout when there is nothing to go
  /// by (no target, no history): `PrefillPolicy.seedFor`'s last rule.
  /// [LevelDefaults.freeformReps] reps (10, or 8 for Advanced) at the
  /// equipment's start weight for a Beginner (as a new routine item gets;
  /// none for bodyweight work, holds and cardio,
  /// [TrainingLimits.startWeightFor]), at 0 otherwise, as before levels.
  static DraftSeed freeformDraft({
    required ExperienceLevel level,
    required Exercise exercise,
    WeightUnit unit = WeightUnit.kg,
  }) {
    final d = LevelPresets.defaultsFor(level);
    // A hold or a run with nothing to go by: logging.md's defaults (a 30 s
    // hold), and 10 minutes for cardio, which logs as it shows.
    if (!exercise.tracking.usesReps) {
      final hold = exercise.tracking == ExerciseTracking.duration;
      return DraftSeed(
        reps: 0,
        weightKg: 0,
        seconds: hold ? TimedSets.defaultHoldSeconds : TimedSets.defaultCardioSeconds,
        source: PrefillSource.defaults,
      );
    }
    return DraftSeed(
      reps: d.freeformReps,
      weightKg: d.newItemAtStartWeight
          ? TrainingLimits.startWeightFor(exercise, unit)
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
  /// [TrainingDefaults.newItem] at the lifter's level, shaped by their own
  /// [Feature.builderAdvanced] (an override included).
  NewItemDefaults newItemFor(Exercise exercise,
          {SetEntry? lastTopSet, WeightUnit unit = WeightUnit.kg}) =>
      TrainingDefaults.newItem(
          level: effectiveLevel,
          exercise: exercise,
          advancedTargets: isOn(Feature.builderAdvanced),
          lastTopSet: lastTopSet,
          unit: unit);

  /// [TrainingDefaults.freeformDraft] at the lifter's level.
  DraftSeed freeformDraftFor(Exercise exercise, {WeightUnit unit = WeightUnit.kg}) =>
      TrainingDefaults.freeformDraft(level: effectiveLevel, exercise: exercise, unit: unit);
}
