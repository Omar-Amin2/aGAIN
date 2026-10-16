import 'dart:convert';

import 'package:intl/date_symbol_data_local.dart';

import '../../config/app_info.dart';
import '../../models/exercise.dart';
import '../../models/exercise_tracking.dart';
import '../../models/experience_level.dart';
import '../../models/set_type.dart';
import '../../utils/csv.dart';
import '../../utils/units.dart';
import 'imported_workout.dart';

/// Why a file isn't a workout export the import can read.
enum WorkoutCsvError {
  /// Nothing in it.
  empty,

  /// Not a Strong, Hevy or own export ([WorkoutCsvParser.notAnExport]).
  notAnExport,

  /// No date could be read ([WorkoutCsvException.badDate] is the first).
  badDate,
}

/// A file that isn't a workout export we can read. [kind] is for the
/// lifter, worded by the import screen in the app's language: the parser
/// runs in `Isolate.run`, where the language was never set. [message] is
/// the English, for logs.
class WorkoutCsvException implements Exception {
  const WorkoutCsvException(this.kind, {this.badDate});
  final WorkoutCsvError kind;

  /// The first date that couldn't be read, with [WorkoutCsvError.badDate].
  final String? badDate;

  /// No date could be read, most likely because the app wrote its months
  /// in a language the import doesn't know: the import offers the steps to
  /// export again in English.
  bool get datesNotEnglish => kind == WorkoutCsvError.badDate;

  String get message => switch (kind) {
        WorkoutCsvError.empty => 'The file is empty.',
        WorkoutCsvError.notAnExport => WorkoutCsvParser.notAnExport,
        WorkoutCsvError.badDate =>
          'Couldn\'t read the date "$badDate". Export the file again in English, then try again.',
      };

  @override
  String toString() => 'WorkoutCsvException: $message';
}

/// The exports the import reads, told by their header
/// ([WorkoutCsvParser.formatOf]).
enum WorkoutCsvFormat { strong, hevy, own }

/// Reads Strong, Hevy and our own CSV exports (`docs/plan/design/logging.md`
/// §11) into plain workouts. Pure and synchronous: the import runs it in
/// `Isolate.run`. Columns are found by their header, never by position.
///
/// `tool/data/csvref/workout-csv.ts` is the reference: the same formats,
/// set kinds, units, dates, durations and grouping, plus what that parser
/// leaves out (Strong 6's units in the header, AM/PM, our own format and
/// the Left/Right rows of our Strong-compatible export).
class WorkoutCsvParser {
  WorkoutCsvParser._();

  static const notAnExport = "This doesn't look like a Strong or Hevy export. In Strong or "
      'Hevy, export your workouts as a CSV file, then choose that file.';

  /// [bytes] as UTF-8 (a bad byte becomes U+FFFD rather than failing the
  /// file; a BOM is dropped), then [parse].
  static ParsedWorkoutCsv parseBytes(List<int> bytes) =>
      parse(utf8.decode(bytes, allowMalformed: true));

  /// Throws [WorkoutCsvException] for an empty file, one that isn't an
  /// export, or one whose dates can't be read at all.
  static ParsedWorkoutCsv parse(String text) {
    final records = Csv.decode(text);
    if (records.isEmpty) throw const WorkoutCsvException(WorkoutCsvError.empty);
    final header = _Header(records.first);
    final rows = records.sublist(1);
    final parsed = switch (formatOf(records.first)) {
      WorkoutCsvFormat.hevy => _parseHevy(header, rows),
      WorkoutCsvFormat.strong => _parseStrong(header, rows),
      WorkoutCsvFormat.own => _parseOwn(header, rows),
      null => throw const WorkoutCsvException(WorkoutCsvError.notAnExport),
    };
    final bad = parsed.skipped.firstBadDate;
    if (parsed.workouts.isEmpty && bad != null) {
      throw WorkoutCsvException(WorkoutCsvError.badDate, badDate: bad);
    }
    return parsed;
  }

  /// Which export [header] (a file's first row) starts: the same test
  /// [parse] reads it by, so a file another app hands over is told by it
  /// too (`OpenedFileKind`). Null for any other CSV.
  static WorkoutCsvFormat? formatOf(List<String> header) {
    final h = _Header(header);
    if (h.has('exercise_title') && h.has('start_time')) return WorkoutCsvFormat.hevy;
    if (h.has('exercise name') && h.has('date') && h.has('set order')) return WorkoutCsvFormat.strong;
    if (h.has('workout_id') && h.has('exercise_id')) return WorkoutCsvFormat.own;
    return null;
  }

  // ---- Strong ----

  static ParsedWorkoutCsv _parseStrong(_Header h, List<List<String>> rows) {
    final number = h.index('workout #');
    final date = h.index('date');
    final title = h.index('workout name');
    final duration = h.index('duration', 'workout duration');
    final exercise = h.index('exercise name');
    final setOrder = h.index('set order');
    final weight = h.index('weight');
    final weightUnit = h.index('weight unit');
    final reps = h.index('reps');
    final distance = h.index('distance');
    final distanceUnit = h.index('distance unit');
    final seconds = h.index('seconds');
    final notes = h.index('notes');
    final workoutNotes = h.index('workout notes');
    final rpe = h.index('rpe');
    // Strong 6 states units in the header: "Weight (kg)", "Distance (meters)".
    final headerWeightUnit = _weightUnit(h.unitOf('weight'));
    final headerDistanceUnit = _distanceUnit(h.unitOf('distance'));

    final b = _Builder(ImportSource.strong);
    final skipped = ParseSkips();
    for (final row in rows) {
      final dateText = _cell(row, date);
      final startedAt = parseStrongDate(dateText);
      if (startedAt == null) {
        skipped.badDates++;
        skipped.firstBadDate ??= dateText.isEmpty ? '(empty)' : dateText;
        continue;
      }
      final name = _cell(row, exercise);
      final workoutTitle = _cell(row, title);
      final note = _cell(row, notes);
      // "Workout #" groups when present; it is never the title.
      final group = number == -1 || _cell(row, number).isEmpty
          ? '$dateText\u0000$workoutTitle'
          : '#${_cell(row, number)}';
      ImportedWorkout workout() => b.workout(group, startedAt, workoutTitle, () {
            final seconds = parseDurationSeconds(_cell(row, duration));
            return (
              endedAt:
                  seconds == null || seconds == 0 ? null : startedAt.add(Duration(seconds: seconds)),
              durationSeconds: seconds,
              notes: _nonEmpty(_cell(row, workoutNotes)),
              workoutId: null,
            );
          });
      final order = _cell(row, setOrder);
      final type = strongSetType(order);
      if (type == null) {
        // Strong keeps an exercise's note on a "Note" row: it becomes the
        // exercise's note. Rest timers aren't kept.
        if (order.toLowerCase() == 'note' && name.isNotEmpty && note.isNotEmpty) {
          b.note(b.exercise(workout(), name), note);
        } else {
          skipped.notSets++;
        }
        continue;
      }
      final side = switch (note.toLowerCase()) {
        'left side' => Side.left,
        'right side' => Side.right,
        _ => null,
      };
      final set = ImportedSet(
        type: type,
        weight: positive(_cell(row, weight)),
        weightUnit: _weightUnit(_cell(row, weightUnit)) ?? headerWeightUnit,
        reps: _positiveInt(_cell(row, reps)),
        durationSeconds: _positiveInt(_cell(row, seconds)),
        distance: positive(_cell(row, distance)),
        distanceUnit: _distanceUnit(_cell(row, distanceUnit)) ?? headerDistanceUnit,
        rpe: positive(_cell(row, rpe)),
        side: side,
      );
      if (name.isEmpty || !set.hasData) {
        skipped.empty++;
        continue;
      }
      final e = b.exercise(workout(), name);
      final setNumber = b.addSet(e, set);
      // A set's own note (every one is kept, with its set's number); the
      // side markers aren't notes.
      if (side == null && note.isNotEmpty) b.note(e, note, setNumber: setNumber);
    }
    return b.result(
      format: number != -1 || headerWeightUnit != null ? 'Strong 6' : 'Strong',
      rows: rows.length,
      skipped: skipped,
    );
  }

  /// A digit is a working set; W, D and F are warm-up, drop and failure.
  /// "Rest Timer", "Note" and anything else aren't sets (null).
  static SetType? strongSetType(String setOrder) {
    final value = setOrder.trim().toUpperCase();
    if (RegExp(r'^\d+$').hasMatch(value)) return SetType.normal;
    return switch (value) {
      'W' => SetType.warmup,
      'D' => SetType.drop,
      'F' => SetType.failure,
      _ => null,
    };
  }

  // ---- Hevy ----

  static ParsedWorkoutCsv _parseHevy(_Header h, List<List<String>> rows) {
    final title = h.index('title');
    final start = h.index('start_time');
    final end = h.index('end_time');
    final description = h.index('description');
    final exercise = h.index('exercise_title');
    final superset = h.index('superset_id');
    final exerciseNotes = h.index('exercise_notes');
    final setType = h.index('set_type');
    final weightKg = h.index('weight_kg');
    final weightLbs = h.index('weight_lbs');
    final reps = h.index('reps');
    final distanceKm = h.index('distance_km');
    final distanceMiles = h.index('distance_miles');
    final duration = h.index('duration_seconds');
    final rpe = h.index('rpe');
    // The unit is in the column's name.
    final (weight, unit) = weightKg != -1
        ? (weightKg, WeightUnit.kg)
        : weightLbs != -1
            ? (weightLbs, WeightUnit.lb)
            : (-1, null);
    final (distance, distanceUnit) = distanceKm != -1
        ? (distanceKm, DistanceUnit.km)
        : distanceMiles != -1
            ? (distanceMiles, DistanceUnit.mi)
            : (-1, null);

    final b = _Builder(ImportSource.hevy);
    final skipped = ParseSkips();
    for (final row in rows) {
      final startText = _cell(row, start);
      final startedAt = parseHevyDate(startText);
      if (startedAt == null) {
        skipped.badDates++;
        skipped.firstBadDate ??= startText.isEmpty ? '(empty)' : startText;
        continue;
      }
      final name = _cell(row, exercise);
      final set = ImportedSet(
        type: hevySetType(_cell(row, setType)),
        weight: positive(_cell(row, weight)),
        weightUnit: unit,
        reps: _positiveInt(_cell(row, reps)),
        durationSeconds: _positiveInt(_cell(row, duration)),
        distance: positive(_cell(row, distance)),
        distanceUnit: distanceUnit,
        rpe: positive(_cell(row, rpe)),
      );
      if (name.isEmpty || !set.hasData) {
        skipped.empty++;
        continue;
      }
      final workoutTitle = _cell(row, title);
      final workout = b.workout('$startText\u0000$workoutTitle', startedAt, workoutTitle, () {
        final endedAt = parseHevyDate(_cell(row, end));
        return (
          endedAt: endedAt,
          durationSeconds: null,
          notes: _nonEmpty(_cell(row, description)),
          workoutId: null,
        );
      });
      final e = b.exercise(workout, name, supersetKey: _nonEmpty(_cell(row, superset)));
      b.addSet(e, set);
      // Hevy repeats the exercise's note on each of its rows.
      final note = _cell(row, exerciseNotes);
      if (note.isNotEmpty) b.note(e, note);
    }
    return b.result(format: 'Hevy', rows: rows.length, skipped: skipped);
  }

  /// Hevy's `normal`, `warmup`, `dropset` and `failure`; anything else is a
  /// working set.
  static SetType hevySetType(String value) => switch (value.trim().toLowerCase()) {
        'warmup' || 'warm_up' || 'warm-up' => SetType.warmup,
        'failure' => SetType.failure,
        'dropset' || 'drop' => SetType.drop,
        _ => SetType.normal,
      };

  // ---- Our own full format (`WorkoutCsv.fullHeader`) ----

  static ParsedWorkoutCsv _parseOwn(_Header h, List<List<String>> rows) {
    final workoutId = h.index('workout_id');
    final name = h.index('workout_name');
    final start = h.index('start_time');
    final end = h.index('end_time');
    final active = h.index('active_seconds');
    final notes = h.index('workout_notes');
    final exerciseId = h.index('exercise_id');
    final exerciseName = h.index('exercise_name');
    final muscle = h.index('muscle_group');
    final equipment = h.index('equipment');
    final superset = h.index('superset_group');
    final tracking = h.index('tracking');
    final occurrence = h.index('occurrence');
    final setNumber = h.index('set_number');
    final setType = h.index('set_type');
    final side = h.index('side');
    final reps = h.index('reps');
    final weightKg = h.index('weight_kg');
    final duration = h.index('duration_seconds');
    final distance = h.index('distance_m');
    final rpe = h.index('rpe');
    final effort = h.index('effort');
    final loggedAt = h.index('logged_at');

    final b = _Builder(ImportSource.workoutTracker);
    final skipped = ParseSkips();
    // A file from before the `occurrence` column: a set number (and side)
    // seen again in the same exercise starts its next card.
    final cards = <String, ({int occurrence, Set<String> seen})>{};
    for (final row in rows) {
      final startText = _cell(row, start);
      final startedAt = _parseIso(startText);
      final id = _cell(row, workoutId);
      if (startedAt == null) {
        skipped.badDates++;
        skipped.firstBadDate ??= startText.isEmpty ? '(empty)' : startText;
        continue;
      }
      final set = ImportedSet(
        type: SetType.fromDbName(_cell(row, setType)),
        weight: positive(_cell(row, weightKg)),
        weightUnit: WeightUnit.kg,
        reps: _positiveInt(_cell(row, reps)),
        durationSeconds: _positiveInt(_cell(row, duration)),
        distance: positive(_cell(row, distance)),
        distanceUnit: DistanceUnit.m,
        rpe: positive(_cell(row, rpe)),
        side: Side.values.asNameMap()[_cell(row, side)],
        effort: Effort.fromName(_cell(row, effort)),
        setNumber: _positiveInt(_cell(row, setNumber)),
        loggedAt: _parseIso(_cell(row, loggedAt)),
      );
      final exercise = _cell(row, exerciseName);
      if (id.isEmpty || exercise.isEmpty || !set.hasData) {
        skipped.empty++;
        continue;
      }
      final workoutName = _cell(row, name);
      final workout = b.workout(id, startedAt, workoutName, () {
        final endedAt = _parseIso(_cell(row, end));
        return (
          endedAt: endedAt,
          durationSeconds: _positiveInt(_cell(row, active)) ?? 0,
          notes: _nonEmpty(_cell(row, notes)),
          workoutId: id,
        );
      }, key: '${ImportSource.workoutTracker.dbName}:$id');
      final exerciseKey = _nonEmpty(_cell(row, exerciseId));
      final int card;
      if (occurrence != -1) {
        card = int.tryParse(_cell(row, occurrence)) ?? 0;
      } else {
        final k = '$id\u0000${exerciseKey ?? exercise}';
        final mark = '${set.setNumber}|${set.side?.name}';
        var c = cards[k] ?? (occurrence: 0, seen: <String>{});
        if (c.seen.contains(mark)) c = (occurrence: c.occurrence + 1, seen: <String>{});
        c.seen.add(mark);
        cards[k] = c;
        card = c.occurrence;
      }
      b.addSet(
          b.exercise(workout, exercise,
              supersetKey: _nonEmpty(_cell(row, superset)),
              exerciseId: exerciseKey,
              occurrence: card < 0 ? 0 : card,
              muscleGroup: _nonEmpty(_cell(row, muscle)),
              equipment: _nonEmpty(_cell(row, equipment)),
              tracking: ExerciseTracking.fromDbName(_cell(row, tracking))),
          set);
    }
    return b.result(format: AppInfo.name, rows: rows.length, skipped: skipped);
  }

  // ---- Values ----

  /// "62,5" (a semicolon file's decimal comma) reads as 62.5; empty or
  /// unreadable is null.
  static double? parseNumber(String value) {
    final v = value.trim();
    if (v.isEmpty) return null;
    final parsed = double.tryParse(v.contains('.') ? v : v.replaceFirst(',', '.'));
    return parsed != null && parsed.isFinite ? parsed : null;
  }

  /// Strong and Hevy both write 0 for "not tracked", so 0 reads as null.
  static double? positive(String value) {
    final n = parseNumber(value);
    return n != null && n > 0 ? n : null;
  }

  /// A count (reps, seconds, a set number): rounded, and null below 1, so
  /// "0.3" reps is "not tracked" rather than a set of 0 reps.
  static int? _positiveInt(String value) {
    final n = positive(value)?.round();
    return n != null && n >= 1 ? n : null;
  }

  /// "1h 5m", "45m", "30s", "1h 5m 10s" or a plain number of seconds.
  static int? parseDurationSeconds(String value) {
    final v = value.trim();
    if (v.isEmpty) return null;
    if (RegExp(r'^\d+(\.\d+)?$').hasMatch(v)) return double.parse(v).round();
    final hours = RegExp(r'(\d+)\s*h').firstMatch(v);
    final minutes = RegExp(r'(\d+)\s*m(?!s)').firstMatch(v);
    final seconds = RegExp(r'(\d+)\s*s').firstMatch(v);
    if (hours == null && minutes == null && seconds == null) return null;
    int part(RegExpMatch? m) => m == null ? 0 : int.parse(m[1]!);
    return part(hours) * 3600 + part(minutes) * 60 + part(seconds);
  }

  static final _strongDate =
      RegExp(r'^(\d{4})-(\d{2})-(\d{2})[ T](\d{1,2}):(\d{2})(?::(\d{2}))?');

  /// Strong's `2024-01-15 07:05:12` (seconds optional), local time.
  static DateTime? parseStrongDate(String value) {
    final m = _strongDate.firstMatch(value.trim());
    if (m == null) return null;
    return _local(int.parse(m[1]!), int.parse(m[2]!), int.parse(m[3]!), int.parse(m[4]!),
        int.parse(m[5]!), int.parse(m[6] ?? '0'));
  }

  static const _months = [
    'jan', 'feb', 'mar', 'apr', 'may', 'jun', 'jul', 'aug', 'sep', 'oct', 'nov', 'dec', //
  ];

  /// The languages Hevy's months may come in besides English. Hevy writes
  /// them in the language it runs in; no real export of each has been seen
  /// (logging.md §11.8 makes one a release gate), so only what the platform
  /// locale data says is read, never guessed spellings.
  static const hevyLanguages = ['de', 'es', 'fr', 'it', 'pt', 'nl', 'pl', 'ru', 'tr', 'sv', 'ar'];

  /// Every month name and abbreviation of [hevyLanguages] (intl's locale
  /// data: as written in a date and standing alone), lowercased with its
  /// dot dropped, to its month. A token two languages give different months
  /// (`listopad` is October in Croatian, November in Polish) is left out:
  /// a wrong month would import silently, worse than the error.
  static final Map<String, int> foreignMonths = () {
    final symbols = dateTimeSymbolMap();
    final found = <String, Set<int>>{};
    for (final language in hevyLanguages) {
      final s = symbols[language];
      if (s == null) continue;
      for (final names in [s.MONTHS, s.SHORTMONTHS, s.STANDALONEMONTHS, s.STANDALONESHORTMONTHS]) {
        for (final (i, name) in names.indexed) {
          found.putIfAbsent(_monthToken(name), () => {}).add(i + 1);
        }
      }
    }
    return {
      for (final MapEntry(:key, :value) in found.entries)
        if (value.length == 1 && key.isNotEmpty) key: value.single,
    };
  }();

  static String _monthToken(String name) => name.toLowerCase().replaceAll('.', '').trim();

  /// The month [token] names: English by its first three letters (`Sept`,
  /// `September`), else a whole name or abbreviation of [foreignMonths]
  /// (`juin` and `juil.` both start with "jui"). 0 when none.
  static int _month(String token) {
    final t = _monthToken(token);
    final english = t.length >= 3 ? _months.indexOf(t.substring(0, 3)) + 1 : 0;
    return english > 0 ? english : foreignMonths[t] ?? 0;
  }

  static final _hevyDate = RegExp(
      r'^(\d{1,2})\.?\s+([\p{L}\p{M}]+)\.?\s+(\d{4})(?:\s*г\.)?,?\s+(\d{1,2}):(\d{2})(?::(\d{2}))?'
      r'(?:\s*([AaPp])\.?\s?[Mm]\.?)?$',
      unicode: true);

  /// Arabic-Indic and Eastern Arabic-Indic digits as ASCII, and the narrow
  /// and no-break spaces locale formats use as plain ones.
  static String _plainDigits(String v) => v.replaceAllMapped(
      RegExp('[\u0660-\u0669\u06F0-\u06F9\u00A0\u202F]'),
      (m) => switch (m[0]!.codeUnitAt(0)) {
            final c when c >= 0x0660 && c <= 0x0669 => '${c - 0x0660}',
            final c when c >= 0x06F0 && c <= 0x06F9 => '${c - 0x06F0}',
            _ => ' ',
          });

  /// Hevy's `22 Dec 2025, 08:00` (local time; months full or short, with
  /// an optional AM/PM): in English, or in a language of [hevyLanguages]
  /// (`22 déc. 2025`, `22. Dez. 2025`, `22 дек. 2025 г.`). Anything else is
  /// tried as Strong's format.
  static DateTime? parseHevyDate(String value) {
    final v = _plainDigits(value).trim();
    final m = _hevyDate.firstMatch(v);
    if (m == null) return parseStrongDate(v);
    final month = _month(m[2]!);
    if (month == 0) return null;
    var hour = int.parse(m[4]!);
    final meridiem = m[7]?.toLowerCase();
    if (meridiem != null) {
      if (hour < 1 || hour > 12) return null;
      hour = hour % 12 + (meridiem == 'p' ? 12 : 0);
    }
    return _local(int.parse(m[3]!), month, int.parse(m[1]!), hour, int.parse(m[5]!),
        int.parse(m[6] ?? '0'));
  }

  /// A local time, or null for an impossible one (13th month, 25:00).
  static DateTime? _local(int y, int mo, int d, int h, int mi, int s) {
    if (mo < 1 || mo > 12 || d < 1 || h > 23 || mi > 59 || s > 59) return null;
    final t = DateTime(y, mo, d, h, mi, s);
    return t.month == mo && t.day == d ? t : null;
  }

  /// Our ISO 8601 with offset, as local time.
  static DateTime? _parseIso(String value) =>
      value.trim().isEmpty ? null : DateTime.tryParse(value.trim())?.toLocal();

  static WeightUnit? _weightUnit(String? value) => switch (value?.trim().toLowerCase()) {
        'kg' || 'kgs' => WeightUnit.kg,
        'lb' || 'lbs' => WeightUnit.lb,
        _ => null,
      };

  static DistanceUnit? _distanceUnit(String? value) => switch (value?.trim().toLowerCase()) {
        'm' || 'meters' || 'metres' => DistanceUnit.m,
        'km' || 'kms' => DistanceUnit.km,
        'mi' || 'miles' => DistanceUnit.mi,
        _ => null,
      };

  static String _cell(List<String> row, int index) =>
      index < 0 || index >= row.length ? '' : row[index].trim();

  static String? _nonEmpty(String value) => value.isEmpty ? null : value;

  /// `2024-01-15T07:05:12`: a local time without an offset, for keys.
  static String localIso(DateTime t) {
    String two(int n) => n.toString().padLeft(2, '0');
    return '${t.year.toString().padLeft(4, '0')}-${two(t.month)}-${two(t.day)}'
        'T${two(t.hour)}:${two(t.minute)}:${two(t.second)}';
  }
}

/// The header row: lowercased, trimmed names, with a unit in parentheses
/// split off (`Weight (kg)` is `weight`, unit `kg`). Names match exactly,
/// so `Workout #` is never taken for the workout name.
class _Header {
  _Header(List<String> cells) {
    for (var i = 0; i < cells.length; i++) {
      var name = cells[i].trim().toLowerCase();
      final unit = _unit.firstMatch(name);
      if (unit != null) {
        _units[name.substring(0, unit.start).trim()] = unit[1]!;
        name = name.substring(0, unit.start).trim();
      }
      _columns.putIfAbsent(name, () => i);
    }
  }

  static final _unit = RegExp(
      r'\s*\((kg|kgs|lb|lbs|meters|metres|m|km|mi|miles|sec|secs|seconds|s)\)\s*$');

  final _columns = <String, int>{};
  final _units = <String, String>{};

  bool has(String name) => _columns.containsKey(name);

  /// The first of [names] the header has, or -1.
  int index(String name, [String? alternative]) =>
      _columns[name] ?? (alternative == null ? -1 : _columns[alternative] ?? -1);

  String? unitOf(String name) => _units[name];
}

typedef _WorkoutDetails = ({
  DateTime? endedAt,
  int? durationSeconds,
  String? notes,
  String? workoutId,
});

/// Groups rows into workouts (by a per-workout key) and those into
/// exercises (by name), in file order.
class _Builder {
  _Builder(this.source);

  final ImportSource source;
  final _workouts = <String, ImportedWorkout>{};
  final _keys = <String, int>{};

  ImportedWorkout workout(String group, DateTime startedAt, String title,
      _WorkoutDetails Function() details, {String? key}) {
    final existing = _workouts[group];
    if (existing != null) return existing;
    // Two Strong workouts can share a minute and a title but not a number:
    // they stay apart, and the second key gets a suffix.
    var k = key ?? '${source.dbName}:${WorkoutCsvParser.localIso(startedAt)}|$title';
    final seen = _keys[k] = (_keys[k] ?? 0) + 1;
    if (seen > 1) k = '$k|$seen';
    final d = details();
    return _workouts[group] = ImportedWorkout(
      key: k,
      name: title.isEmpty ? null : title,
      startedAt: startedAt,
      endedAt: d.endedAt,
      durationSeconds: d.durationSeconds,
      notes: d.notes,
      workoutId: d.workoutId,
    );
  }

  /// The exercise card of [workout] for [name] (our own format: for
  /// [exerciseId] and [occurrence]), made on first use.
  ImportedExercise exercise(ImportedWorkout workout, String name,
      {String? supersetKey,
      String? exerciseId,
      int occurrence = 0,
      String? muscleGroup,
      String? equipment,
      ExerciseTracking? tracking}) {
    for (final e in workout.exercises) {
      if (exerciseId != null
          ? e.exerciseId == exerciseId && e.occurrence == occurrence
          : e.name == name) {
        return e;
      }
    }
    final e = ImportedExercise(
      name: name,
      supersetKey: supersetKey,
      exerciseId: exerciseId,
      occurrence: occurrence,
      muscleGroup: muscleGroup,
      equipment: equipment,
      tracking: tracking,
    );
    workout.exercises.add(e);
    return e;
  }

  /// The last set number given in each exercise, and that set's side.
  final _numbers = <ImportedExercise, (int, Side?)>{};

  /// Adds [set] to [e] and returns the number the import gives it: the
  /// file's own (our format), or the next in file order, the two sides of
  /// a single-side set sharing one.
  int addSet(ImportedExercise e, ImportedSet set) {
    e.sets.add(set);
    final (last, lastSide) = _numbers[e] ?? (0, null);
    final n = set.setNumber ??
        (set.side == Side.right && lastSide == Side.left ? last : last + 1);
    _numbers[e] = (n, set.side);
    _allNumbers.putIfAbsent(e, () => {}).add(n);
    return n;
  }

  final _allNumbers = <ImportedExercise, Set<int>>{};

  /// Every note on each exercise, in file order: (text, set number), the
  /// number null for a note on the whole exercise.
  final _notes = <ImportedExercise, List<(String, int?)>>{};

  void note(ImportedExercise e, String text, {int? setNumber}) =>
      _notes.putIfAbsent(e, () => []).add((text.trim(), setNumber));

  /// [notes] as one line: each distinct text once, a set's note with its
  /// set's number ("Set 1: paused · Sets 2, 3: belt on"), unless it is on
  /// every one of the exercise's [sets] (an app that repeats the
  /// exercise's note on each row).
  static String? _noteLine(List<(String, int?)> notes, Set<int> sets) {
    // Null: on the whole exercise.
    final on = <String, List<int>?>{};
    for (final (text, set) in notes) {
      if (text.isEmpty) continue;
      if (!on.containsKey(text)) {
        on[text] = set == null ? null : [set];
      } else if (set == null) {
        on[text] = null;
      } else if (on[text] case final list? when !list.contains(set)) {
        list.add(set);
      }
    }
    if (on.isEmpty) return null;
    return [
      for (final MapEntry(key: text, value: numbers) in on.entries)
        switch (numbers) {
          null => text,
          _ when sets.length > 1 && numbers.toSet().containsAll(sets) => text,
          [final one] => 'Set $one: $text',
          _ => 'Sets ${numbers.join(', ')}: $text',
        },
    ].join(' · ');
  }

  /// Workouts with at least one set, oldest first (file order on a tie).
  ParsedWorkoutCsv result({required String format, required int rows, required ParseSkips skipped}) {
    for (final MapEntry(key: e, value: notes) in _notes.entries) {
      e.notes = _noteLine(notes, _allNumbers[e] ?? const {});
    }
    final list = [
      for (final w in _workouts.values)
        if (w.exercises.any((e) => e.sets.isNotEmpty)) w,
    ];
    final order = {for (var i = 0; i < list.length; i++) list[i]: i};
    list.sort((a, b) {
      final byStart = a.startedAt.compareTo(b.startedAt);
      return byStart != 0 ? byStart : order[a]!.compareTo(order[b]!);
    });
    return ParsedWorkoutCsv(
      source: source,
      format: format,
      workouts: list,
      rows: rows,
      skipped: skipped,
    );
  }
}
