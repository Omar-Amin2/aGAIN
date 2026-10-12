import '../l10n/l10n.dart';
/// How a set of an exercise is logged (`exercises.tracking`, schema v6;
/// docs/plan/design/logging.md §2.6 and §14). The stored names are the
/// column's CHECK vocabulary.
///
/// | Tracking   | Reps | Weight            | Time | Distance | Load volume |
/// |------------|------|-------------------|------|----------|-------------|
/// | weightReps | yes  | the load          | no   | no       | yes         |
/// | bodyweight | yes  | added (optional)  | no   | no       | yes         |
/// | assisted   | yes  | assistance        | no   | no       | yes         |
/// | duration   | no   | added (optional)  | yes  | no       | no          |
/// | cardio     | no   | no                | yes  | yes      | no          |
///
/// A set stores what its tracking uses: `actual_reps` (0 for a hold or a
/// distance), `actual_weight`, `duration_seconds` and `distance_m`. A set
/// row needs reps, a time or a distance above 0 (the table's metric CHECK).
enum ExerciseTracking {
  /// Weight × reps: a barbell, dumbbell, machine or cable lift.
  weightReps,

  /// Reps of the lifter's own body, with optional added weight (a belt
  /// for dips): a pull-up, a push-up.
  bodyweight,

  /// Reps with help taken off the body weight: a band or machine
  /// assisted pull-up.
  assisted,

  /// A hold or a stretch, logged as a time, with optional added weight.
  duration,

  /// A distance and a time: a run, a row, a ride.
  cardio;

  /// The longest time and distance the app stores for one set or target:
  /// a day and 1,000 km. More is taken for a typo (in an imported file, or
  /// a shared routine edited by hand). The logging screen's own limits
  /// (logging.md §14.4) are tighter.
  static const maxDurationSeconds = 24 * 3600;
  static const maxDistanceM = 1000000.0;

  /// The value stored in the database.
  String get dbName => name;

  /// Null for anything else (a row from a newer build). Readers fall back
  /// to [weightReps], the column's default.
  static ExerciseTracking? fromDbName(Object? value) {
    for (final t in values) {
      if (t.name == value) return t;
    }
    return null;
  }

  String get label => switch (this) {
        weightReps => tr('Weight and reps'),
        bodyweight => tr('Bodyweight reps'),
        assisted => tr('Assisted reps'),
        duration => tr('Time'),
        cardio => tr('Distance and time'),
      };

  /// A set counts repetitions.
  bool get usesReps => this == weightReps || this == bodyweight || this == assisted;

  /// A set has a weight field: the load, added weight or the assistance.
  bool get usesWeight => this != cardio;

  /// The weight field starts collapsed ("+ Add weight"): most sets have
  /// none.
  bool get weightIsOptional => this == bodyweight || this == duration;

  /// What the weight field means, for its label; null without one.
  String? get weightLabel => switch (this) {
        weightReps => tr('Weight'),
        bodyweight || duration => tr('Added'),
        assisted => tr('Assistance'),
        cardio => null,
      };

  /// A set records how long it took (a hold, a run).
  bool get usesDuration => this == duration || this == cardio;

  /// A set records a distance.
  bool get usesDistance => this == cardio;

  /// The lifter's body weight is part of the load (`bodyweight_factor`
  /// applies, logging.md §17).
  bool get usesBodyweight => this == bodyweight || this == assisted;

  /// Its sets add to training volume (load × reps); a hold or a run adds
  /// none (logging.md §14.5).
  bool get countsForVolume => usesReps;

  /// Its working sets count as hard sets for weekly per-muscle totals:
  /// holds do, cardio doesn't (logging.md §14.5, §19).
  bool get countsAsHardSet => this != cardio;
}
