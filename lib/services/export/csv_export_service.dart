import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'package:clock/clock.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart';

import '../../db/repositories/body_measurement_repository.dart';
import '../../models/body_measurement.dart';
import '../../models/exercise_tracking.dart';
import '../../models/set_entry.dart';
import '../../utils/csv.dart';
import '../../utils/units.dart';
import 'workout_csv.dart';
import '../../l10n/l10n.dart';

/// Runs [computation] somewhere else and returns its result: `Isolate.run`
/// in the app; tests pass one that runs it in place (work on another
/// isolate never finishes under `testWidgets`' fake time).
typedef BackgroundRunner = Future<R> Function<R>(FutureOr<R> Function() computation);

/// A written export, ready to share.
class CsvExport {
  const CsvExport({required this.file, required this.workouts, required this.rows});

  final File file;
  final int workouts;

  /// Data rows, the header not counted.
  final int rows;
}

/// "Export workouts (CSV)": reads every finished workout (Recently deleted
/// left out) from the database, builds the file off the UI thread and
/// writes it to the temporary directory for the share sheet.
class CsvExportService {
  CsvExportService(
    this._db, {
    Future<Directory> Function()? directory,
    BackgroundRunner? runInBackground,
  })  : _directory = directory ?? _defaultDirectory,
        _run = runInBackground ?? Isolate.run;

  final Database _db;
  final Future<Directory> Function() _directory;
  final BackgroundRunner _run;

  /// Exports live in their own folder of the temporary directory, which
  /// each export (and "Erase all data") empties.
  static const folder = 'exports';

  static Future<Directory> _defaultDirectory() async =>
      Directory(p.join((await getTemporaryDirectory()).path, folder));

  /// The workouts an export holds, oldest first: finished, not in Recently
  /// deleted, and with at least one set. Each exercise card is in the order
  /// it was first logged, its sets by set number, left side before right.
  Future<List<ExportWorkout>> loadWorkouts() async {
    const live = 'finished_at IS NOT NULL AND deleted_at IS NULL';
    final sessions = await _db.query('workout_sessions', where: live, orderBy: 'date, rowid');
    if (sessions.isEmpty) return const [];
    final setRows = await _db.rawQuery(
      'SELECT * FROM set_entries WHERE session_id IN '
      '(SELECT id FROM workout_sessions WHERE $live) '
      'ORDER BY session_id, COALESCE(logged_at, 0), rowid',
    );
    final exercises = {
      for (final r in await _db.query('exercises',
          columns: ['id', 'name', 'muscle_group', 'equipment_type', 'tracking']))
        r['id'] as String: r,
    };
    final routines = {
      for (final r in await _db.query('routines', columns: ['id', 'name']))
        r['id'] as String: r['name'] as String,
    };

    // Cards in first-logged order: (exercise, occurrence) -> its sets.
    final cards = <String, Map<(String, int), List<SetEntry>>>{};
    for (final s in setRows.map(SetEntry.fromMap)) {
      cards
          .putIfAbsent(s.sessionId, () => {})
          .putIfAbsent((s.exerciseId, s.occurrence), () => [])
          .add(s);
    }

    return [
      for (final row in sessions)
        if (cards[row['id']] case final byCard?)
          ExportWorkout(
            id: row['id'] as String,
            name: row['name'] as String?,
            routineName: routines[row['routine_id']],
            start: DateTime.fromMillisecondsSinceEpoch(row['date'] as int),
            end: DateTime.fromMillisecondsSinceEpoch(row['finished_at'] as int),
            activeSeconds: row['duration_seconds'] as int,
            notes: row['notes'] as String?,
            exercises: [
              for (final MapEntry(key: (id, _), value: sets) in byCard.entries)
                ExportExercise(
                  id: id,
                  name: exercises[id]?['name'] as String? ?? tr('Exercise'),
                  muscleGroup: exercises[id]?['muscle_group'] as String? ?? '',
                  equipment: exercises[id]?['equipment_type'] as String? ?? '',
                  tracking: ExerciseTracking.fromDbName(exercises[id]?['tracking']) ??
                      ExerciseTracking.weightReps,
                  sets: sets..sort(_tableOrder),
                ),
            ],
          ),
    ];
  }

  static int _tableOrder(SetEntry a, SetEntry b) {
    final byNumber = a.setNumber.compareTo(b.setNumber);
    if (byNumber != 0) return byNumber;
    return (a.side?.index ?? -1).compareTo(b.side?.index ?? -1);
  }

  /// Writes every finished workout as [format] to
  /// `exports/workout_tracker[_strong]_<date>.csv`, replacing earlier
  /// exports. [unit] is the Strong format's weight unit.
  Future<CsvExport> export(CsvFormat format, {required WeightUnit unit}) async {
    final workouts = await loadWorkouts();
    final bytes = await _encodeInBackground(_run, workouts, format, unit);
    final dir = await _directory();
    await clear(dir);
    await dir.create(recursive: true);
    final file = File(p.join(dir.path, fileName(format, clock.now())));
    await file.writeAsBytes(bytes, flush: true);
    // One row per set entry in both formats (a side is its own entry).
    final rows = workouts.fold(0, (n, w) => n + w.exercises.fold(0, (m, e) => m + e.sets.length));
    return CsvExport(file: file, workouts: workouts.length, rows: rows);
  }

  /// Static, so the closure sent to the isolate holds only plain values.
  static Future<List<int>> _encodeInBackground(
          BackgroundRunner run, List<ExportWorkout> workouts, CsvFormat format, WeightUnit unit) =>
      run(() => WorkoutCsv.encode(workouts, format, unit: unit));

  /// `workout_tracker_2026-10-06.csv`, or `workout_tracker_strong_…` for
  /// the Strong format.
  static String fileName(CsvFormat format, DateTime day) {
    String two(int n) => n.toString().padLeft(2, '0');
    final date = '${day.year}-${two(day.month)}-${two(day.day)}';
    return format == CsvFormat.strong
        ? 'workout_tracker_strong_$date.csv'
        : 'workout_tracker_$date.csv';
  }

  /// Writes every body measurement, oldest first, to
  /// `exports/workout_tracker_measurements_<date>.csv`, replacing earlier
  /// exports: the day and time, the kind (its stored name and its English
  /// name), the value in its stored unit (kg, cm, %, kcal, or none), the
  /// InBody scan it was logged in, and the note. Returns the file and its
  /// row count ([CsvExport.workouts] is 0). What Pro made stays the
  /// lifter's to export (`EarlyAccess.intro`).
  Future<CsvExport> exportMeasurements() async {
    final rows = await _db.query(BodyMeasurementRepository.table, orderBy: 'measured_at, rowid');
    final records = <List<Object?>>[
      ['Date', 'Kind', 'Measurement', 'Value', 'Unit', 'Scan', 'Note'],
      for (final r in rows)
        if (MeasurementKind.fromDbName(r['kind']) case final kind?)
          [
            _isoMinute(DateTime.fromMillisecondsSinceEpoch(r['measured_at'] as int)),
            kind.dbName,
            kind.label,
            r['value'],
            kind.unit.name == 'none' ? '' : kind.unit.name,
            r['scan_id'],
            r['note'],
          ],
    ];
    final dir = await _directory();
    await clear(dir);
    await dir.create(recursive: true);
    final file = File(p.join(dir.path, measurementsFileName(clock.now())));
    await file.writeAsBytes(Csv.encodeBytes(records), flush: true);
    return CsvExport(file: file, workouts: 0, rows: records.length - 1);
  }

  static String _isoMinute(DateTime d) => d.toIso8601String().substring(0, 16).replaceFirst('T', ' ');

  /// `workout_tracker_measurements_2026-10-18.csv`.
  static String measurementsFileName(DateTime day) =>
      fileName(CsvFormat.full, day).replaceFirst('workout_tracker_', 'workout_tracker_measurements_');

  /// Deletes the exports folder ([dir], or this service's) and what's in it.
  Future<void> clear([Directory? dir]) async {
    final d = dir ?? await _directory();
    if (await d.exists()) await d.delete(recursive: true);
  }
}
