/// Whether this build writes sets and routine targets without reps: a
/// hold's time, a run's distance (schema v6, logging.md §14).
///
/// On since P8's tracking UI (p8b): the workout logs holds and runs by
/// their time and distance (the set table's TIME and KM columns, the
/// dock's time stepper and hold timer), History shows and corrects them,
/// the builder plans them, the importer stores them as sets (and a
/// re-import adds those an earlier version kept in a workout's notes), and
/// a shared routine with a timed target is added.
///
/// Off is how v6 shipped before p8b (`docs/plan/decisions.md`, P8 data,
/// review fixes): sets without reps went into the notes, routines planned
/// by reps only. A variable rather than a constant only so tests can still
/// run that way (reset it in a tearDown); nothing in the app assigns it.
abstract final class TimedSets {
  static bool enabled = true;

  /// A hold's time target with nothing else to go by (logging.md's
  /// defaults: "duration 30 s"): what a reps item switched to a hold is
  /// planned at once this is on (`ActiveSessionController.switchExercise`).
  static const defaultHoldSeconds = 30;

  /// A cardio target with nothing else to go by: 10 minutes. logging.md
  /// leaves a cardio draft empty, but a routine item needs a time or a
  /// distance (its metric CHECK), so this is what a reps item switched to
  /// cardio is planned at once this is on (`switchExercise`). The tracking
  /// UI chunk may choose another.
  static const defaultCardioSeconds = 600;
}
