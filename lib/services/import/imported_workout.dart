import '../../models/exercise.dart';
import '../../models/exercise_tracking.dart';
import '../../models/experience_level.dart';
import '../../models/set_type.dart';
import '../../utils/units.dart';
import '../../l10n/l10n.dart';

/// The app a workout history came from (`workout_sessions.import_source`,
/// `exercise_aliases.source`, `import_batches.source`). The column holds
/// [dbName]; a new importer adds a value here, with no table rebuild.
enum ImportSource {
  strong('strong', 'Strong'),
  hevy('hevy', 'Hevy'),

  /// Our own full CSV export (`CsvFormat.full`), read back.
  workoutTracker('workout_tracker', 'this app');

  const ImportSource(this.dbName, this._label);

  final String dbName;

  /// The name shown to the lifter: "Imported from Strong".
  final String _label;

  String get label => tr(_label);

  static ImportSource? fromDbName(Object? value) {
    for (final s in values) {
      if (s.dbName == value) return s;
    }
    return null;
  }
}

/// A distance as a file states it.
enum DistanceUnit {
  m,
  km,
  mi;

  double toMeters(double value) => switch (this) {
        m => value,
        km => value * 1000,
        mi => value * 1609.344,
      };
}

/// One set as the file has it, before anything is converted or checked
/// against what the database can hold. Numbers a file writes as 0 ("not
/// tracked", in both Strong and Hevy) are null.
class ImportedSet {
  /// A unit without its value is dropped.
  const ImportedSet({
    required this.type,
    this.weight,
    WeightUnit? weightUnit,
    this.reps,
    this.durationSeconds,
    this.distance,
    DistanceUnit? distanceUnit,
    this.rpe,
    this.side,
    this.effort,
    this.setNumber,
    this.loggedAt,
  })  : weightUnit = weight == null ? null : weightUnit,
        distanceUnit = distance == null ? null : distanceUnit;

  final SetType type;

  /// In [weightUnit], or in the unit the lifter names when the file doesn't
  /// say (Strong's classic export).
  final double? weight;
  final WeightUnit? weightUnit;
  final int? reps;
  final int? durationSeconds;

  /// In [distanceUnit]; when the file doesn't say, km for a kg file and mi
  /// for a lb one.
  final double? distance;
  final DistanceUnit? distanceUnit;
  final double? rpe;

  /// Strong rows noted "Left side" / "Right side" (our Strong-compatible
  /// export), and our own format's `side`.
  final Side? side;

  /// Our own format only.
  final Effort? effort;

  /// Our own format only; other files number sets in file order.
  final int? setNumber;

  /// Our own format only.
  final DateTime? loggedAt;

  bool get hasData =>
      weight != null || reps != null || durationSeconds != null || distance != null;

  /// Something a set row can hold besides a weight: reps, a time or a
  /// distance (the table's metric CHECK).
  bool get isMeasured => reps != null || durationSeconds != null || distance != null;

  Map<String, Object?> toJson() => {
        'type': type.dbName,
        if (weight != null) 'weight': weight,
        if (weightUnit != null) 'weightUnit': weightUnit!.name,
        if (reps != null) 'reps': reps,
        if (durationSeconds != null) 'durationSeconds': durationSeconds,
        if (distance != null) 'distance': distance,
        if (distanceUnit != null) 'distanceUnit': distanceUnit!.name,
        if (rpe != null) 'rpe': rpe,
        if (side != null) 'side': side!.name,
        if (effort != null) 'effort': effort!.name,
        if (setNumber != null) 'setNumber': setNumber,
        if (loggedAt != null) 'loggedAt': loggedAt!.toIso8601String(),
      };
}

/// One exercise of a workout: every row with its name, in file order.
class ImportedExercise {
  ImportedExercise({
    required this.name,
    this.notes,
    this.supersetKey,
    this.exerciseId,
    this.occurrence = 0,
    this.muscleGroup,
    this.equipment,
    this.tracking,
  });

  final String name;

  /// The other app's notes on this exercise in this workout: the
  /// exercise's own, then each set's with its number ("Set 3: belt on").
  String? notes;

  /// Exercises of one workout sharing a key were a superset (Hevy's
  /// `superset_id`, our `superset_group`).
  final String? supersetKey;

  /// Our own format: the exercise's id, muscle group and equipment, so a
  /// round trip keeps the same exercise.
  final String? exerciseId;
  final String? muscleGroup;
  final String? equipment;

  /// Our own format (v6 files): how the exercise is logged, for one the
  /// import creates. Other files' sets show it ([ImportService]).
  final ExerciseTracking? tracking;

  /// Our own format: which card of [exerciseId] in the workout (0 for the
  /// first), when a workout has the same exercise twice.
  final int occurrence;

  final sets = <ImportedSet>[];

  Map<String, Object?> toJson() => {
        'name': name,
        if (notes != null) 'notes': notes,
        if (supersetKey != null) 'supersetKey': supersetKey,
        if (exerciseId != null) 'exerciseId': exerciseId,
        if (occurrence != 0) 'occurrence': occurrence,
        if (muscleGroup != null) 'muscleGroup': muscleGroup,
        if (equipment != null) 'equipment': equipment,
        if (tracking != null) 'tracking': tracking!.dbName,
        'sets': [for (final s in sets) s.toJson()],
      };
}

/// One workout of the file.
class ImportedWorkout {
  ImportedWorkout({
    required this.key,
    required this.name,
    required this.startedAt,
    this.endedAt,
    this.durationSeconds,
    this.notes,
    this.workoutId,
  });

  /// Its identity in the source (`workout_sessions.import_key`):
  /// `strong:2024-01-15T07:05:12|Push Day`, from the file's own local time
  /// and title, so the same file gives the same keys on any phone.
  final String key;

  /// The title; null when the file has none.
  final String? name;

  /// Local time, as the file wrote it.
  final DateTime startedAt;
  final DateTime? endedAt;

  /// The workout's length when the file states it (Strong, ours); Hevy's
  /// is [endedAt] − [startedAt].
  final int? durationSeconds;
  final String? notes;

  /// Our own format: the workout's id, kept so a round trip keeps it.
  final String? workoutId;

  final exercises = <ImportedExercise>[];

  int get setCount => exercises.fold(0, (n, e) => n + e.sets.length);

  Map<String, Object?> toJson() => {
        'key': key,
        'name': name,
        'startedAt': startedAt.toIso8601String(),
        if (endedAt != null) 'endedAt': endedAt!.toIso8601String(),
        if (durationSeconds != null) 'durationSeconds': durationSeconds,
        if (notes != null) 'notes': notes,
        if (workoutId != null) 'workoutId': workoutId,
        'exercises': [for (final e in exercises) e.toJson()],
      };
}

/// Rows the parser left out, by reason.
class ParseSkips {
  /// Strong's "Rest Timer" rows (and "Note" rows with no text), which
  /// aren't sets. A Note row's text becomes its exercise's note.
  int notSets = 0;

  /// Rows with no exercise name, or no weight, reps, time or distance.
  int empty = 0;

  /// Rows whose date couldn't be read; [firstBadDate] is the first.
  int badDates = 0;
  String? firstBadDate;

  int get total => notSets + empty + badDates;

  Map<String, Object?> toJson() => {
        'notSets': notSets,
        'empty': empty,
        'badDates': badDates,
        if (firstBadDate != null) 'firstBadDate': firstBadDate,
      };
}

/// A Strong, Hevy or our own CSV export, read into plain workouts,
/// oldest first. Plain values only, so it can come back from an isolate.
class ParsedWorkoutCsv {
  ParsedWorkoutCsv({
    required this.source,
    required this.format,
    required this.workouts,
    required this.rows,
    required this.skipped,
  });

  final ImportSource source;

  /// Which layout it was, for the lifter and error reports: "Strong",
  /// "Strong 6", "Hevy"...
  final String format;
  final List<ImportedWorkout> workouts;

  /// Data rows in the file (the header not counted).
  final int rows;
  final ParseSkips skipped;

  int get setCount => workouts.fold(0, (n, w) => n + w.setCount);

  /// Whether some weight (or distance) has no unit, so the lifter is asked.
  bool get needsWeightUnit => workouts.any((w) => w.exercises.any((e) => e.sets.any(
      (s) => (s.weight != null && s.weightUnit == null) ||
          (s.distance != null && s.distanceUnit == null))));

  /// A set with a weight and reps whose unit is unknown, to show when
  /// asking ("Bench Press (Barbell): 225 × 5"); null when there is none.
  ({String exercise, ImportedSet set})? get unitSample {
    for (final w in workouts) {
      for (final e in w.exercises) {
        for (final s in e.sets) {
          if (s.weight != null && s.reps != null && s.weightUnit == null) {
            return (exercise: e.name, set: s);
          }
        }
      }
    }
    return null;
  }

  Map<String, Object?> toJson() => {
        'source': source.dbName,
        'format': format,
        'rows': rows,
        'skipped': skipped.toJson(),
        'workouts': [for (final w in workouts) w.toJson()],
      };
}
