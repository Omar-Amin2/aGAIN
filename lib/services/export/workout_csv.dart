import '../../models/exercise.dart';
import '../../models/exercise_tracking.dart';
import '../../models/set_entry.dart';
import '../../models/set_type.dart';
import '../../utils/csv.dart';
import '../../utils/units.dart';
import '../../l10n/l10n.dart';

/// The two CSV layouts "Export workouts" offers.
enum CsvFormat {
  /// Every detail we store, one row per set entry; our importer reads it
  /// back.
  full,

  /// Strong's column layout, which Strong, Hevy and most other trackers
  /// import.
  strong;

  String get label => switch (this) {
        full => tr('Full'),
        strong => tr('Strong-compatible'),
      };
}

/// One finished workout as the exporter sees it. Plain values only, so a
/// list of them can be handed to the export isolate.
class ExportWorkout {
  const ExportWorkout({
    required this.id,
    required this.start,
    required this.activeSeconds,
    required this.exercises,
    this.name,
    this.routineName,
    this.end,
    this.notes,
  });

  final String id;

  /// The title it was done under (`workout_sessions.name`); null for
  /// freeform workouts.
  final String? name;

  /// The routine it was started from, if that routine still exists.
  final String? routineName;
  final DateTime start;
  final DateTime? end;

  /// `duration_seconds`: the workout's length without pauses.
  final int activeSeconds;

  /// The workout's notes (`workout_sessions.notes`).
  final String? notes;
  final List<ExportExercise> exercises;
}

/// One exercise card of a workout, with its sets in table order.
class ExportExercise {
  const ExportExercise({
    required this.id,
    required this.name,
    required this.muscleGroup,
    required this.equipment,
    required this.sets,
    this.tracking = ExerciseTracking.weightReps,
  });

  final String id;
  final String name;
  final String muscleGroup;
  final String equipment;

  /// How the exercise is logged (`exercises.tracking`).
  final ExerciseTracking tracking;
  final List<SetEntry> sets;
}

/// Writes workouts as CSV. Pure and synchronous: `CsvExportService` runs it
/// off the UI thread.
class WorkoutCsv {
  WorkoutCsv._();

  /// Our own full format (`docs/plan/design/logging.md` §9.1, plus
  /// `occurrence` and `effort`). `tracking` is the exercise's
  /// (`weightReps`, `duration`...); `duration_seconds` and `distance_m`
  /// (meters) are a hold's or a cardio set's, empty when it has none
  /// (logging.md §14.5). Files from before v6 have those three empty.
  /// `occurrence` tells two cards of the same exercise in one workout apart
  /// (0 for the first). The importer reads it back (`WorkoutCsvParser`).
  static const fullHeader = [
    'workout_id',
    'workout_name',
    'start_time',
    'end_time',
    'active_seconds',
    'routine_name',
    'workout_notes',
    'exercise_id',
    'exercise_name',
    'muscle_group',
    'equipment',
    'occurrence',
    'tracking',
    'superset_group',
    'set_number',
    'set_type',
    'side',
    'reps',
    'weight_kg',
    'weight_lb',
    'duration_seconds',
    'distance_m',
    'rpe',
    'effort',
    'logged_at',
  ];

  /// Strong's classic export header, verbatim.
  static const strongHeader = [
    'Date',
    'Workout Name',
    'Duration',
    'Exercise Name',
    'Set Order',
    'Weight',
    'Reps',
    'Distance',
    'Seconds',
    'Notes',
    'Workout Notes',
    'RPE',
  ];

  /// What a workout with neither a title nor a routine is called.
  static const freeformName = 'Freeform workout';

  /// The file's bytes: UTF-8 with a BOM and CRLF line endings, so Excel
  /// opens Arabic names correctly. [unit] is the Strong format's weight
  /// unit (the full format has both).
  static List<int> encode(List<ExportWorkout> workouts, CsvFormat format,
          {WeightUnit unit = WeightUnit.kg}) =>
      Csv.encodeBytes(rows(workouts, format, unit: unit));

  /// The header, then one row per set entry (the full format) or per set
  /// side (Strong's), workouts in the order given.
  static List<List<Object?>> rows(List<ExportWorkout> workouts, CsvFormat format,
          {WeightUnit unit = WeightUnit.kg}) =>
      switch (format) {
        CsvFormat.full => [fullHeader, for (final w in workouts) ..._fullRows(w)],
        CsvFormat.strong => [strongHeader, for (final w in workouts) ..._strongRows(w, unit)],
      };

  static Iterable<List<Object?>> _fullRows(ExportWorkout w) sync* {
    for (final e in w.exercises) {
      for (final s in e.sets) {
        yield [
          w.id,
          w.name,
          isoLocal(w.start),
          w.end == null ? null : isoLocal(w.end!),
          w.activeSeconds,
          w.routineName,
          w.notes,
          e.id,
          e.name,
          e.muscleGroup,
          e.equipment,
          s.occurrence,
          e.tracking.dbName,
          s.supersetGroup,
          s.setNumber,
          s.setType.dbName,
          s.side?.name,
          s.actualReps,
          decimal(s.actualWeight, 3),
          decimal(WeightUnit.lb.fromKg(s.actualWeight), 2),
          s.durationSeconds,
          s.distanceM == null ? null : decimal(s.distanceM!, 2),
          s.rpe == null ? null : decimal(s.rpe!, 1),
          s.effort?.name,
          s.loggedAt == null ? null : isoLocal(s.loggedAt!),
        ];
      }
    }
  }

  /// Strong writes 0 for what isn't tracked and leaves Notes and RPE empty.
  /// Set Order is the working-set ordinal, or W, D or F. A single-side set
  /// becomes two rows with the same Set Order, noted "Left side" and "Right
  /// side". Distance is in km for a kg file and miles for a lb one, as
  /// Strong's importer (and ours) reads a file without units; Seconds is
  /// the set's time.
  static Iterable<List<Object?>> _strongRows(ExportWorkout w, WeightUnit unit) sync* {
    final date = strongDate(w.start);
    final title = w.name ?? w.routineName ?? freeformName;
    final duration = strongDuration(w.activeSeconds);
    for (final e in w.exercises) {
      var working = 0;
      int? lastSetNumber;
      for (final s in e.sets) {
        // Both sides of a set share its number, and its ordinal.
        if (s.setType == SetType.normal && s.setNumber != lastSetNumber) working++;
        lastSetNumber = s.setNumber;
        yield [
          date,
          title,
          duration,
          e.name,
          s.setType.badge ?? '$working',
          decimal(unit.fromKg(s.actualWeight), 2),
          s.actualReps,
          s.distanceM == null ? 0 : decimal(strongDistance(s.distanceM!, unit), 3),
          s.durationSeconds ?? 0,
          switch (s.side) {
            Side.left => 'Left side',
            Side.right => 'Right side',
            null => null,
          },
          w.notes,
          s.rpe == null ? null : decimal(s.rpe!, 1),
        ];
      }
    }
  }

  /// [meters] in the distance unit that goes with [unit]: km with kg,
  /// miles with lb (logging.md §14.5).
  static double strongDistance(double meters, WeightUnit unit) =>
      unit == WeightUnit.kg ? meters / 1000 : meters / metersPerMile;

  static const metersPerMile = 1609.344;

  /// [v] with at most [places] decimals and no trailing zeros, always with
  /// a `.`: 100 → "100", 102.50 → "102.5".
  static String decimal(double v, int places) {
    var t = v.toStringAsFixed(places);
    if (t.contains('.')) t = t.replaceFirst(RegExp(r'\.?0+$'), '');
    return t == '-0' ? '0' : t;
  }

  /// ISO 8601 local time with its UTC offset, e.g.
  /// `2026-10-06T18:02:11+03:00`. (`toIso8601String` leaves the offset out
  /// for local times.)
  static String isoLocal(DateTime t) {
    final l = t.toLocal();
    final offset = l.timeZoneOffset;
    final minutes = offset.inMinutes.abs();
    return '${_date(l)}T${_time(l)}${offset.isNegative ? '-' : '+'}'
        '${_two(minutes ~/ 60)}:${_two(minutes % 60)}';
  }

  /// Strong's `2024-01-15 07:05:12`, local time.
  static String strongDate(DateTime t) {
    final l = t.toLocal();
    return '${_date(l)} ${_time(l)}';
  }

  /// Strong's `1h 5m`, `1h` or `45m`, to the nearest minute.
  static String strongDuration(int seconds) {
    final minutes = (seconds / 60).round();
    final h = minutes ~/ 60, m = minutes % 60;
    if (h == 0) return '${m}m';
    return m == 0 ? '${h}h' : tr('{0}h {1}m', [h, m]);
  }

  static String _two(int n) => n.toString().padLeft(2, '0');

  static String _date(DateTime l) =>
      '${l.year.toString().padLeft(4, '0')}-${_two(l.month)}-${_two(l.day)}';

  static String _time(DateTime l) => '${_two(l.hour)}:${_two(l.minute)}:${_two(l.second)}';
}
