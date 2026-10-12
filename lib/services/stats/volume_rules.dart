import 'dart:math' as math;

import '../../models/bodyweight_timeline.dart';
import '../../models/exercise.dart';
import '../../models/exercise_tracking.dart';
import '../../models/set_entry.dart';
import '../../models/set_type.dart';
import '../../l10n/l10n.dart';

/// How much a set adds to training volume (logging.md §17), now that an
/// exercise knows how it is logged (schema v6's `tracking`,
/// `bodyweight_factor` and `load_count`):
///
/// | Tracking   | Load one rep moves                                   |
/// |------------|------------------------------------------------------|
/// | weightReps | the weight logged                                    |
/// | bodyweight | the body weight × the factor, plus any added weight  |
/// | assisted   | the body weight × the factor, less the assistance    |
/// | duration   | none: a hold adds no load volume                     |
/// | cardio     | none                                                 |
///
/// Volume is load × reps × `load_count` (2 for a weight logged per
/// dumbbell), and 0 for a warm-up ([SetType.countsForVolume]). The body
/// weight is the lifter's on the day of the workout ([bodyweight], the
/// Measures timeline). With no body weight known, or with Settings' "Count
/// body weight in volume" off ([countBodyweight]), a bodyweight set counts
/// only its added weight and an assisted set counts nothing, as if the
/// factor were 0.
///
/// Volume is worked out when it is read, so correcting a weigh-in or a set
/// changes every total that used it. Records stay on the weight logged
/// (`PrRecords`), per dumbbell, as the workout measures them.
class VolumeRules {
  const VolumeRules({
    Map<String, Exercise> exercises = const {},
    this.bodyweight,
    this.countBodyweight = true,
  }) : _exercises = exercises;

  /// Without exercises: every set counts as logged, reps × weight (what
  /// volume was before v6).
  static const plain = VolumeRules();

  final Map<String, Exercise> _exercises;

  /// The lifter's body weight by day (`BodyStore.weightTimeline`); null when
  /// none is known.
  final BodyweightTimeline? bodyweight;

  /// Settings' `settings.bodyweightInVolume` (on by default).
  final bool countBodyweight;

  /// The load one rep of [s] moves, in kg, for exercise [e] and a body
  /// weight of [bwKg] (logging.md §17); null when the tracking moves no
  /// load (a hold, cardio) or an assisted set has no body weight to take
  /// the assistance from.
  static double? effectiveLoadKg(SetEntry s, Exercise e, double? bwKg) => switch (e.tracking) {
        ExerciseTracking.weightReps => s.actualWeight,
        ExerciseTracking.bodyweight =>
          (bwKg != null && e.bodyweightFactor > 0 ? bwKg * e.bodyweightFactor : 0.0) + s.actualWeight,
        ExerciseTracking.assisted => (bwKg == null || e.bodyweightFactor == 0)
            ? null
            : math.max(0.0, bwKg * e.bodyweightFactor - s.actualWeight),
        ExerciseTracking.duration || ExerciseTracking.cardio => null,
      };

  /// What [s] adds to volume, in kg, for exercise [e] and a body weight of
  /// [bwKg]: 0 for a warm-up.
  static double volumeKg(SetEntry s, Exercise e, double? bwKg) => !s.setType.countsForVolume
      ? 0
      : (effectiveLoadKg(s, e, bwKg) ?? 0) * s.actualReps * e.loadCount;

  /// The body weight these rules count on [day]'s workout; null when none
  /// is known or it isn't counted.
  double? bodyweightOn(DateTime? day) =>
      countBodyweight && day != null ? bodyweight?.at(day) : null;

  /// What [s], done in a workout on [on], adds to volume, in kg. A set of
  /// an exercise these rules don't know counts as logged (reps × weight),
  /// as before v6. Without [on] no body weight is counted.
  double setVolumeKg(SetEntry s, {DateTime? on}) {
    final e = _exercises[s.exerciseId];
    if (e == null) return s.countedVolume;
    return volumeKg(s, e, e.tracking.usesBodyweight ? bodyweightOn(on) : null);
  }

  /// [sets], all done in a workout on [on], added up ([setVolumeKg]).
  double totalKg(Iterable<SetEntry> sets, {DateTime? on}) =>
      sets.fold(0.0, (sum, s) => sum + setVolumeKg(s, on: on));

  /// "Counts 65% of your body weight plus added weight": what a bodyweight
  /// or assisted exercise's sets count (§17.2), for its details; null for
  /// any other tracking.
  static String? bodyweightRule(Exercise e) {
    final share = '${(e.bodyweightFactor * 100).round()}%';
    return switch (e.tracking) {
      ExerciseTracking.bodyweight => e.bodyweightFactor > 0
          ? tr('Counts {0} of your body weight plus added weight', [share])
          : tr('Counts only added weight: your body weight isn\'t the load here'),
      ExerciseTracking.assisted => e.bodyweightFactor > 0
          ? tr('Counts {0} of your body weight minus the assistance', [share])
          : tr('Counts no volume: your body weight isn\'t the load here'),
      _ => null,
    };
  }
}
