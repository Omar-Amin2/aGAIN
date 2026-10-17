import '../models/exercise.dart';
import '../models/exercise_tracking.dart';
import '../models/set_entry.dart';
import 'units.dart';
import '../l10n/l10n.dart';

/// Two weights this close are the same weight (`PrService.epsilonKg`).
const _epsilonKg = 0.01;

/// A stopwatch reading: "0:45", "24:13", "1:05:12". A hold's or a run's
/// time in the set table, and the workout's own clock.
String formatClock(int seconds) {
  final h = seconds ~/ 3600;
  final m = (seconds % 3600) ~/ 60;
  final s = (seconds % 60).toString().padLeft(2, '0');
  return h > 0 ? '$h:${m.toString().padLeft(2, '0')}:$s' : '$m:$s';
}

/// The distance unit that goes with [unit] (logging.md §14.5): km with kg,
/// mi with lb.
String distanceUnitLabel(WeightUnit unit) => unit == WeightUnit.lb ? 'mi' : 'km';

/// [meters] in [distanceUnitLabel]'s unit.
double distanceIn(double meters, WeightUnit unit) =>
    unit == WeightUnit.lb ? meters / metersPerMile : meters / 1000;

/// A distance typed in [distanceUnitLabel]'s unit, in meters.
double metersFrom(double value, WeightUnit unit) =>
    unit == WeightUnit.lb ? value * metersPerMile : value * 1000;

/// A distance as the set table's KM column shows it, without the unit:
/// "5", "5.25", "0.8".
String formatDistanceValue(double meters, WeightUnit unit) => formatPlateWeight(distanceIn(meters, unit));

/// A run's pace, "5:06 /km" (or "/mi"); null without both a time and a
/// distance.
String? formatPace(int seconds, double meters, WeightUnit unit) {
  if (seconds <= 0 || meters <= 0) return null;
  final per = (seconds / distanceIn(meters, unit)).round();
  return '${formatClock(per)} /${distanceUnitLabel(unit)}';
}

/// One set as its exercise is logged: "100 kg × 5", "12 reps", "+10 kg ×
/// 8" (added to the body), "−20 kg × 8" (assistance), "1:30" (a hold),
/// "5.25 km · 25:00" (a run). A set logged before its exercise's tracking
/// changed shows what it holds (logging.md §14.6).
String setSummary(SetEntry s, Exercise e, WeightUnit unit) {
  final w = s.actualWeight;
  final weighted = w > _epsilonKg;
  final time = s.durationSeconds;
  final distance = s.distanceM;
  final reps = s.actualReps > 0
      ? switch (e.tracking) {
          ExerciseTracking.weightReps => '${unit.format(w)} × ${s.actualReps}',
          ExerciseTracking.assisted =>
            weighted ? '−${unit.format(w)} × ${s.actualReps}' : plural(s.actualReps, 'rep'),
          ExerciseTracking.bodyweight || ExerciseTracking.duration || ExerciseTracking.cardio =>
            weighted ? '+${unit.format(w)} × ${s.actualReps}' : plural(s.actualReps, 'rep'),
        }
      : null;
  return [
    ?reps,
    if (distance != null && distance > 0) formatDistance(distance, unit),
    if (time != null && time > 0) formatDuration(time),
    if (reps == null && weighted && e.tracking.usesWeight) '+${unit.format(w)}',
  ].join(' · ');
}

/// A weight as a screen reader says it, [number] as shown without its unit:
/// "100 kilograms", "220.5 pounds".
String spokenWeight(String number, WeightUnit unit) =>
    unit == WeightUnit.kg ? tr('{0} kilograms', [number]) : tr('{0} pounds', [number]);

/// A distance as a screen reader says it: "5.25 kilometers", "3.1 miles".
String spokenDistance(double meters, WeightUnit unit) {
  final d = formatDistanceValue(meters, unit);
  return unit == WeightUnit.lb ? tr('{0} miles', [d]) : tr('{0} kilometers', [d]);
}

/// A rep range ("8–12") as a screen reader hears it after the reps: ",
/// range 8 to 12".
String spokenRange(String range) {
  final parts = range.split('–');
  return parts.length == 2 ? tr(', range {0} to {1}', [parts[0], parts[1]]) : tr(', range {0}', [range]);
}

/// A run's pace ([formatPace], "5:06 /km") as a screen reader hears it
/// after the time: ", pace 5:06 per km".
String spokenPace(String pace) {
  final at = pace.indexOf(' /');
  return at < 0 ? tr(', pace {0}', [pace]) : tr(', pace {0} per {1}', [pace.substring(0, at), pace.substring(at + 2)]);
}
/// The weight unit a screen reader says after a number, "kilograms" or
/// "pounds", in the app's language (F270): every spoken weight's.
String spokenWeightUnit(WeightUnit unit) => unit == WeightUnit.kg ? tr('kilograms') : tr('pounds');

/// The distance unit a screen reader says: "kilometers" with kg, "miles"
/// with lb ([distanceUnitLabel]).
String spokenDistanceUnit(WeightUnit unit) => unit == WeightUnit.lb ? tr('miles') : tr('kilometers');

/// [setSummary] as a screen reader says it: "100 kilograms for 5 reps",
/// "12 reps", "held 1 minute 30 seconds", "5.25 kilometers in 25 minutes".
String spokenSetSummary(SetEntry s, Exercise e, WeightUnit unit) {
  final w = s.actualWeight;
  final weighted = w > _epsilonKg;
  final load = spokenWeight(unit.format(w, withUnit: false), unit);
  final time = s.durationSeconds;
  final distance = s.distanceM;
  final reps = s.actualReps > 0
      ? switch (e.tracking) {
          ExerciseTracking.weightReps => tr('{0} for {1}', [load, plural(s.actualReps, 'rep')]),
          ExerciseTracking.assisted =>
            weighted ? tr('{0}, {1} of assistance', [plural(s.actualReps, 'rep'), load]) : plural(s.actualReps, 'rep'),
          _ => weighted ? tr('{0} with {1} added', [plural(s.actualReps, 'rep'), load]) : plural(s.actualReps, 'rep'),
        }
      : null;
  return [
    ?reps,
    if (distance != null && distance > 0) spokenDistance(distance, unit),
    if (time != null && time > 0)
      reps == null && distance == null ? tr('held {0}', [spokenTime(time)]) : spokenTime(time),
    if (reps == null && weighted && e.tracking.usesWeight) tr('with {0} added', [load]),
  ].join(listComma);
}

/// "1 minute 30 seconds", "45 seconds", "1 hour 2 minutes".
String spokenTime(int seconds) {
  final h = seconds ~/ 3600;
  final m = (seconds % 3600) ~/ 60;
  final s = seconds % 60;
  return [
    if (h > 0) plural(h, 'hour'),
    if (m > 0) plural(m, 'minute'),
    if (s > 0 || seconds == 0) plural(s, 'second'),
  ].join(' ');
}
