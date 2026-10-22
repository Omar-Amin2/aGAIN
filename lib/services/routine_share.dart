import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:clock/clock.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:uuid/uuid.dart';

import '../config/app_info.dart';
import '../config/rest_limits.dart';
import '../config/timed_sets.dart';
import '../models/exercise.dart';
import '../models/exercise_tracking.dart';
import '../models/experience_level.dart';
import '../models/program.dart';
import '../models/routine.dart';
import '../models/routine_exercise.dart';
import '../models/set_plan.dart';
import '../utils/units.dart';
import '../utils/validators.dart';
import 'import/exercise_matcher.dart';
import 'routine_sections.dart';
import '../l10n/l10n.dart';

/// Why shared text or a file isn't a routine this app can add.
class RoutineShareException implements Exception {
  const RoutineShareException(this.message, {this.tooNew = false, this.noRoutine = false});

  /// For the lifter, in English: the key of its Arabic. Shown as [text]:
  /// a `{0}` in it is the app's name.
  final String message;

  /// [message] in the app's language, with the app's name in its `{0}`.
  String get text => tr(message, [AppInfo.name]);

  /// Made by a newer version of the app.
  final bool tooNew;

  /// No routine in it at all (not a damaged one): for Ask your AI, the AI's
  /// questions pasted before its plan.
  final bool noRoutine;

  @override
  String toString() => 'RoutineShareException($message)';
}

/// One exercise of a shared routine: what it is (by our id, and by name
/// for a phone that doesn't have that id) and its targets.
class SharedExercise {
  const SharedExercise({
    required this.name,
    required this.muscleGroup,
    required this.equipment,
    required this.sets,
    required this.reps,
    this.exerciseId,
    this.repsMax,
    this.weightKg,
    this.restSeconds = RestLimits.fallback,
    this.setRestSeconds = const [],
    this.nextRestSeconds,
    this.warmupSets = 0,
    this.rpe,
    this.progression,
    this.supersetGroup,
    this.tracking = ExerciseTracking.weightReps,
    this.durationSeconds,
    this.distanceM,
    this.setPlan,
    this.trainingMaxKg,
  });

  /// Library ids (`seed-`, `fedb-`) are the same exercise on every phone; a
  /// custom exercise's id only on the sharer's.
  final String? exerciseId;
  final String name;
  final String muscleGroup;
  final String equipment;
  final int sets;
  final int reps;
  final int? repsMax;

  /// Only when the sharer included their weights.
  final double? weightKg;
  final int restSeconds;
  final List<int?> setRestSeconds;
  final int? nextRestSeconds;
  final int warmupSets;
  final double? rpe;
  final ProgressionRule? progression;
  final int? supersetGroup;

  /// How the exercise is logged on the sharer's phone, so one created on
  /// this phone logs the same way.
  final ExerciseTracking tracking;

  /// A timed or distance target (then [reps] is 0).
  final int? durationSeconds;
  final double? distanceM;

  /// Reps, AMRAP sets and percentages set by set (5/3/1, GZCLP).
  final SetPlan? setPlan;

  /// What [setPlan]'s percentages are of: the sharer's own number, so like
  /// [weightKg] it goes only when they include their weights.
  final double? trainingMaxKg;

  /// Whether version 1 of the format can't hold it: a timed or distance
  /// target, a set plan or a training max (schema v6).
  bool get needsVersion2 =>
      durationSeconds != null || distanceM != null || setPlan != null || trainingMaxKg != null;

  /// "1 warm-up + 3 × 8–12 at 60 kg, rest 2:00", "3 × 1:00, rest 1:30",
  /// "3 sets of 5 · 5 · 5+ at 85% of 100 kg, rest 3:00". In the app's
  /// language on screen; [english] for the message, which stays English as
  /// it travels to other phones (decisions.md, the routine share message).
  String describe(WeightUnit unit, {bool english = false}) {
    String say(String text, [List<Object> args = const []]) =>
        english ? text.replaceAllMapped(RegExp(r'\{(\d)\}'), (m) => '${args[int.parse(m[1]!)]}') : tr(text, args);
    String count(int n, String noun) => english ? '$n ${n == 1 ? noun : '${noun}s'}' : plural(n, noun);
    final range = repsMax != null && repsMax! > reps ? '$reps–$repsMax' : '$reps';
    final warmup = warmupSets > 0 ? '${count(warmupSets, 'warm-up')} + ' : '';
    final kg = weightKg ?? 0;
    final weight = kg > 0 ? say(' at {0} {1}', [formatNumber(unit.fromKg(kg)), unit.label]) : '';
    final rest = restSeconds == 0 ? say('no rest') : say('rest {0}', [formatDuration(restSeconds)]);
    final plan = setPlan;
    if (plan != null) {
      final top = plan.sets.map((s) => s.percent ?? 0).fold(0.0, (a, b) => a > b ? a : b);
      final tm = trainingMaxKg;
      final load = top <= 0
          ? weight
          : say(' at {0}%{1}',
              [formatNumber(top), tm == null ? '' : say(' of {0} {1}', [formatNumber(unit.fromKg(tm)), unit.label])]);
      // In Arabic, "5+" stays "5+" (F257); the message has no marks.
      final shown = english ? plan.repsSummary : plan.shownRepsSummary;
      return say('{0}{1} of {2}{3}, {4}', [warmup, count(plan.length, 'set'), shown, load, rest]);
    }
    final distance = switch (distanceM) {
      final m? => '${formatNumber(unit == WeightUnit.kg ? m / 1000 : m / 1609.344)} '
          '${unit == WeightUnit.kg ? 'km' : 'mi'}',
      null => null,
    };
    final time = switch (durationSeconds) { final t? => formatDuration(t), null => null };
    final what = reps > 0
        ? range
        : distance != null && time != null
            ? say('{0} in {1}', [distance, time])
            : distance ?? time ?? '';
    return say('{0}{1} × {2}{3}, {4}', [warmup, sets, what, weight, rest]);
  }
}

/// The program a shared routine is a day of (a program's ⋯ › Share, owner
/// 13 Oct): whoever adds the routines can make them a program of their own
/// with [name], day [day] (0-based) of it, for [daysPerWeek] days a week
/// when the sharer said.
class SharedProgramDay {
  const SharedProgramDay({required this.name, required this.day, this.daysPerWeek});

  final String name;
  final int day;
  final int? daysPerWeek;

  Map<String, Object?> toJson() => {
        'name': name,
        'day': day,
        if (daysPerWeek != null) 'days_per_week': daysPerWeek,
      };

  /// [json] when it is a program day this build can use, else null (the
  /// routine is still added, as a routine of its own).
  static SharedProgramDay? fromJson(Object? json) {
    if (json is! Map<String, Object?>) return null;
    final name = SharedRoutine._text(json['name']);
    final day = SharedRoutine._int(json['day']);
    if (name == null || day == null || day < 0 || day >= SharedRoutine.maxRoutines) return null;
    final perWeek = SharedRoutine._int(json['days_per_week']);
    return SharedProgramDay(
      name: name,
      day: day,
      daysPerWeek:
          perWeek != null && perWeek >= 1 && perWeek <= Program.maxDaysPerWeek ? perWeek : null,
    );
  }
}

/// A routine as one person sends it to another (or to their other phone):
/// the routine-share format.
///
/// - **File** (`Push Day.wtroutine`): UTF-8 JSON,
///   `{"format": "workout_tracker_routine", "version": 1, "name": "Push Day",
///   "weights": false, "exercises": [{"id": "fedb-…", "name": "Barbell Bench
///   Press", "muscle_group": "Chest", "equipment": "Barbell", "sets": 3,
///   "reps": 8, "reps_max": 12, "rest_seconds": 120, ...}]}`.
/// - **Text**, for chat apps: the routine as lines a person can read, then
///   `wtr1:`, the same JSON gzipped as base64url, and a closing `.` on one
///   line. Pasting the whole message (or just that line) adds the routine.
///
/// Like Hevy's shared routines, the sharer's weights stay out unless they
/// choose to include them: the recipient's own history fills them in.
class SharedRoutine {
  const SharedRoutine(
      {required this.name,
      required this.exercises,
      this.includesWeights = false,
      this.folder,
      this.program});

  final String name;
  final List<SharedExercise> exercises;
  final bool includesWeights;

  /// The folder it was shared with, the rest of it (a folder's ⋯ › Share):
  /// whoever adds it can file it in a folder of that name. Optional in
  /// either version (a build before folders reads past it).
  final String? folder;

  /// The program it was shared as a day of; optional in either version. A
  /// program's days also carry its name as [folder], so a build before
  /// programs could be shared files them in a folder of that name.
  final SharedProgramDay? program;

  static const format = 'workout_tracker_routine';

  /// The newest version this build reads and writes. A routine version 1
  /// can hold is still written as 1, so older phones can add it; version 2
  /// (schema v6) adds timed and distance targets, set plans and training
  /// maxes, which an older build would quietly turn into reps.
  static const version = 2;
  static const extension = '.wtroutine';
  static const mimeType = 'application/json';
  static const textPrefix = 'wtr1:';

  /// Most exercises a shared routine may hold.
  static const maxExercises = 60;

  /// Most routines one message may hold (a folder's).
  static const maxRoutines = 100;

  /// [routine] and its [items], with the exercises from [library]
  /// (items whose exercise is missing are left out). Weights go only with
  /// [includeWeights].
  /// With [folder], it goes as one of that folder's routines.
  factory SharedRoutine.of(Routine routine, List<RoutineExercise> items,
      Map<String, Exercise> library,
      {bool includeWeights = false, String? folder, SharedProgramDay? program}) {
    final sorted = [...items]..sort((a, b) => a.orderInRoutine.compareTo(b.orderInRoutine));
    return SharedRoutine(
      name: routine.name,
      includesWeights: includeWeights,
      folder: folder ?? program?.name,
      program: program,
      exercises: [
        for (final i in sorted)
          if (library[i.exerciseId] case final e?)
            SharedExercise(
              exerciseId: e.id,
              name: e.name,
              muscleGroup: e.muscleGroup,
              equipment: e.equipmentType,
              sets: i.targetSets,
              reps: i.targetReps,
              repsMax: i.targetRepsMax,
              weightKg: includeWeights ? i.targetWeight : null,
              restSeconds: i.restSeconds,
              setRestSeconds: i.rest.overrides,
              nextRestSeconds: i.nextRestSeconds,
              warmupSets: i.warmupSets,
              rpe: i.targetRpe,
              progression: i.progression,
              supersetGroup: i.supersetGroup,
              tracking: e.tracking,
              durationSeconds: i.targetDurationSeconds,
              distanceM: i.targetDistanceM,
              setPlan: i.setPlan,
              trainingMaxKg: includeWeights ? i.trainingMaxKg : null,
            ),
      ],
    );
  }

  /// The version [toJson] writes: 1 unless an exercise needs 2.
  int get writtenVersion => exercises.any((e) => e.needsVersion2) ? 2 : 1;

  Map<String, Object?> toJson() => {
        'format': format,
        'version': writtenVersion,
        'name': name,
        'weights': includesWeights,
        if (folder != null) 'folder': folder,
        if (program != null) 'program': program!.toJson(),
        'exercises': [
          for (final e in exercises)
            {
              if (e.exerciseId != null) 'id': e.exerciseId,
              'name': e.name,
              'muscle_group': e.muscleGroup,
              'equipment': e.equipment,
              'sets': e.sets,
              'reps': e.reps,
              if (e.repsMax != null) 'reps_max': e.repsMax,
              if (e.weightKg != null) 'weight_kg': e.weightKg,
              'rest_seconds': e.restSeconds,
              if (e.setRestSeconds.any((s) => s != null)) 'set_rest_seconds': e.setRestSeconds,
              if (e.nextRestSeconds != null) 'next_rest_seconds': e.nextRestSeconds,
              if (e.warmupSets > 0) 'warmup_sets': e.warmupSets,
              if (e.rpe != null) 'rpe': e.rpe,
              if (e.progression != null) 'progression': e.progression!.dbName,
              if (e.supersetGroup != null) 'superset': e.supersetGroup,
              if (e.tracking != ExerciseTracking.weightReps) 'tracking': e.tracking.dbName,
              if (e.durationSeconds != null) 'duration_seconds': e.durationSeconds,
              if (e.distanceM != null) 'distance_m': e.distanceM,
              if (e.setPlan != null) 'set_plan': e.setPlan!.toJson(),
              if (e.trainingMaxKg != null) 'training_max_kg': e.trainingMaxKg,
            },
        ],
      };

  /// The file's bytes.
  List<int> encodeFile() => utf8.encode(const JsonEncoder.withIndent('  ').convert(toJson()));

  /// `Push Day.wtroutine`, without characters file systems refuse.
  String get fileName {
    final safe = name.replaceAll(RegExp(r'[\\/:*?"<>|\u0000-\u001f]'), ' ').trim();
    return '${safe.isEmpty ? 'routine' : safe}$extension';
  }

  /// The message for a chat app: readable lines, then the [textPrefix]
  /// line that adds it.
  String encodeText(WeightUnit unit) {
    final lines = [
      name,
      for (final (i, e) in exercises.indexed) '${i + 1}. ${e.name}: ${e.describe(unit, english: true)}',
      '',
      'To add it in ${AppInfo.name}: Settings › Backup & data › Add a shared routine, then paste '
          'this message.',
      '$textPrefix$_payload.',
    ];
    return lines.join('\n');
  }

  /// A folder's routines as one message (folder ⋯ › Share): a line
  /// naming the folder, then each routine as [encodeText] writes it, with
  /// its own [textPrefix] line, so pasting the message adds them all
  /// ([decodeAll]).
  static String encodeFolderText(String folder, List<SharedRoutine> routines, WeightUnit unit) {
    final lines = [
      '$folder: ${routines.length} ${routines.length == 1 ? 'routine' : 'routines'}',
      for (final r in routines) ...[
        '',
        r.name,
        for (final (i, e) in r.exercises.indexed) '${i + 1}. ${e.name}: ${e.describe(unit, english: true)}',
        '$textPrefix${r._payload}.',
      ],
      '',
      'To add them in ${AppInfo.name}: Settings › Backup & data › Add a shared routine, then paste '
          'this message.',
    ];
    return lines.join('\n');
  }

  /// A program's days as one message (a program's ⋯ › Share), written as
  /// [encodeFolderText] writes a folder's: each day keeps its own
  /// [textPrefix] line, carrying the program it is a day of.
  static String encodeProgramText(String program, List<SharedRoutine> days, WeightUnit unit) {
    final lines = [
      '$program: a program of ${days.length} ${days.length == 1 ? 'day' : 'days'}',
      for (final r in days) ...[
        '',
        r.name,
        for (final (i, e) in r.exercises.indexed) '${i + 1}. ${e.name}: ${e.describe(unit, english: true)}',
        '$textPrefix${r._payload}.',
      ],
      '',
      'To add it in ${AppInfo.name}: Settings › Backup & data › Add a shared routine, then paste '
          'this message.',
    ];
    return lines.join('\n');
  }

  /// Every routine in [input]: one per [textPrefix] line of a message (a
  /// folder's holds several), else every routine its JSON holds
  /// ([_fromJsonText]: a file's, or a chat AI's answer). Throws as [decode]
  /// does; a message with one routine cut short fails whole, so nothing is
  /// added from half of it.
  static List<SharedRoutine> decodeAll(String input) {
    final text = input.trim();
    final starts = [for (final m in textPrefix.allMatches(text)) m.start];
    if (starts.isEmpty) return _fromJsonText(text);
    if (starts.length > maxRoutines) throw _tooMany;
    return [for (final at in starts) decode(text.substring(at))];
  }

  static const _tooMany = RoutineShareException('This message holds more routines than can be '
      'added at once. Ask for fewer.');

  /// The JSON, gzipped, as unpadded base64url.
  String get _payload =>
      base64Url.encode(gzip.encode(utf8.encode(jsonEncode(toJson())))).replaceAll('=', '');

  /// Reads a shared routine from pasted text (a message with a [textPrefix]
  /// line, or the JSON itself) or a file's contents. Throws a
  /// [RoutineShareException] the lifter can read.
  static SharedRoutine decode(String input) {
    final text = input.trim();
    final at = text.indexOf(textPrefix);
    Object? json;
    if (at >= 0) {
      // Base64url up to the closing '.', which base64url never holds. Chat
      // apps may wrap the line, or add text after it.
      final rest = text.substring(at + textPrefix.length);
      final end = rest.indexOf('.');
      final m = RegExp(r'^[A-Za-z0-9_\-\s]+').firstMatch(end < 0 ? rest : rest.substring(0, end));
      final payload = (m?.group(0) ?? '').replaceAll(RegExp(r'\s'), '');
      try {
        final padded = payload.padRight((payload.length + 3) ~/ 4 * 4, '=');
        json = jsonDecode(utf8.decode(gzip.decode(base64Url.decode(padded))));
      } on Object {
        throw const RoutineShareException('The shared routine is cut short or changed. '
            'Ask for it again, or copy the whole message.');
      }
    } else {
      return _fromJsonText(text).first;
    }
    return fromJson(json);
  }

  /// The routines in [text] without a [textPrefix] line: JSON as a file
  /// holds it, or as a chat AI writes it ("Ask your AI", owner 12 Oct): in
  /// a ```json block or among other words; one routine, a list of them, or
  /// `{"format", "version", "folder", "routines": [...]}`, whose routines
  /// take the outer format, version, folder and weights.
  static List<SharedRoutine> _fromJsonText(String text) {
    final values = _jsonValues(text);
    if (values.isEmpty) {
      throw text.startsWith('{') || text.startsWith('[')
          ? const RoutineShareException('This file isn\'t a shared routine.')
          : const RoutineShareException('No shared routine here. Paste the whole message, '
              'or choose the .wtroutine file.', noRoutine: true);
    }
    final routines = <Map<String, Object?>>[];
    void collect(Object? v, Map<String, Object?> outer) {
      if (v is List) {
        for (final each in v) {
          collect(each, outer);
        }
      } else if (v is Map<String, Object?>) {
        if (v['routines'] case final List list) {
          final inner = {
            for (final k in const ['format', 'version', 'folder', 'weights'])
              if (v.containsKey(k)) k: v[k],
          };
          for (final each in list) {
            collect(each, {...outer, ...inner});
          }
        } else {
          routines.add({...outer, ...v});
        }
      }
    }

    for (final v in values) {
      collect(v, const {});
    }
    if (routines.isEmpty) throw const RoutineShareException('This isn\'t a shared routine.');
    if (routines.length > maxRoutines) throw _tooMany;
    return [for (final r in routines) fromJson(r)];
  }

  /// Every JSON object or list in [text]: the whole of it when it is JSON,
  /// else each code block that is, else each balanced `{…}` or `[…]` among
  /// other words that parses.
  static List<Object?> _jsonValues(String text) {
    Object? parse(String s) {
      try {
        final v = jsonDecode(s);
        return v is Map || v is List ? v : null;
      } on FormatException {
        return null;
      }
    }

    if (parse(text) case final whole?) return [whole];
    final blocks = [
      for (final m in RegExp(r'```[A-Za-z]*[ \t]*\n?([\s\S]*?)```').allMatches(text))
        ?parse(m.group(1)!.trim()),
    ];
    if (blocks.isNotEmpty) return blocks;
    final found = <Object?>[];
    for (var i = 0; i < text.length; i++) {
      if (text[i] != '{' && text[i] != '[') continue;
      final end = _closing(text, i);
      if (end == null) continue;
      if (parse(text.substring(i, end + 1)) case final v?) {
        found.add(v);
        i = end;
      }
    }
    return found;
  }

  /// Where the bracket at [start] closes, past any brackets inside JSON
  /// strings; null when it never does.
  static int? _closing(String text, int start) {
    var depth = 0;
    var inString = false;
    var escaped = false;
    for (var i = start; i < text.length; i++) {
      final c = text[i];
      if (inString) {
        if (escaped) {
          escaped = false;
        } else if (c == '\\') {
          escaped = true;
        } else if (c == '"') {
          inString = false;
        }
      } else if (c == '"') {
        inString = true;
      } else if (c == '{' || c == '[') {
        depth++;
      } else if ((c == '}' || c == ']') && --depth == 0) {
        return i;
      }
    }
    return null;
  }

  /// Reads one routine's JSON. A routine without "format" or "version" (a
  /// chat AI may leave them out) reads as this version's; another format is
  /// refused.
  static SharedRoutine fromJson(Object? json) {
    if (json is! Map<String, Object?> ||
        !(json['format'] == format || (json['format'] == null && json['exercises'] is List))) {
      throw const RoutineShareException('This isn\'t a shared routine.');
    }
    final v = json['version'] ?? version;
    if (v is! int || v < 1) throw const RoutineShareException('This shared routine is damaged.');
    if (v > version) {
      throw const RoutineShareException(
          'This routine was shared from a newer version of {0}. Update the app, '
          'then add it.',
          tooNew: true);
    }
    final name = _text(json['name']);
    final list = json['exercises'];
    if (name == null || list is! List || list.isEmpty || list.length > maxExercises) {
      throw const RoutineShareException('This shared routine is damaged.');
    }
    final weights = json['weights'] == true;
    final folder = json['folder'];
    return SharedRoutine(
      name: name,
      includesWeights: weights,
      // A name a folder may have here, else none (the routine is still added).
      folder: folder is String && FolderNames.problem(folder, const []) == null
          ? FolderNames.clean(folder)
          : null,
      program: SharedProgramDay.fromJson(json['program']),
      exercises: [for (final e in list) _exercise(e, weights)],
    );
  }

  /// A trimmed, non-empty name of at most 80 characters.
  static String? _text(Object? v) {
    if (v is! String) return null;
    final t = v.trim();
    if (t.isEmpty) return null;
    return t.length > 80 ? t.substring(0, 80).trim() : t;
  }

  /// A whole number, also one a chat AI wrote as text ("8").
  static int? _int(Object? v) => switch (v) {
        num n when n == n.roundToDouble() => n.toInt(),
        String s => int.tryParse(s.trim()),
        _ => null,
      };

  /// "8-12", "8–12" or "8 to 12" as reps written as text: (8, 12).
  static (int, int)? _range(Object? v) {
    if (v is! String) return null;
    final m = RegExp(r'^\s*(\d+)\s*(?:-|–|—|to)\s*(\d+)\s*$').firstMatch(v);
    return m == null ? null : (int.parse(m.group(1)!), int.parse(m.group(2)!));
  }

  /// Reads one exercise. Its name and set count are required; every other
  /// value is brought into the range a routine allows or dropped, so a
  /// file edited by hand can't put a row the database refuses.
  static SharedExercise _exercise(Object? e, bool weights) {
    if (e is! Map<String, Object?>) {
      throw const RoutineShareException('This shared routine is damaged.');
    }
    final name = _text(e['name']);
    final sets = _int(e['sets']);
    final seconds = _int(e['duration_seconds']);
    final duration = seconds != null && seconds > 0
        ? math.min(seconds, ExerciseTracking.maxDurationSeconds)
        : null;
    final meters = e['distance_m'];
    final distance = meters is num && meters.isFinite && meters > 0
        ? math.min(meters.toDouble(), ExerciseTracking.maxDistanceM)
        : null;
    final range = _range(e['reps']);
    // No reps at all is a timed or distance target's 0 (a chat AI may leave
    // them out there).
    final reps = _int(e['reps']) ??
        range?.$1 ??
        (e['reps'] == null && (duration != null || distance != null) ? 0 : null);
    if (name == null || sets == null || reps == null) {
      throw const RoutineShareException('This shared routine is damaged.');
    }
    // 0 reps only for a timed or distance target (the item's metric CHECK).
    final r = reps <= 0 && (duration != null || distance != null)
        ? 0
        : reps.clamp(1, Validators.maxCount);
    // Until the builder and the workout screen take such a target
    // ([TimedSets]), it is refused as a newer version is: turning it into
    // reps would plan a 45 s plank as 1 rep.
    if (r == 0 && !TimedSets.enabled) {
      throw const RoutineShareException(
          'This routine has timed or distance targets, which this version of {0} '
          "can't plan yet. Update the app, then add it.",
          tooNew: true);
    }
    final repsMax = _int(e['reps_max']) ?? range?.$2;
    final tm = e['training_max_kg'];
    final weight = e['weight_kg'];
    final rpe = e['rpe'];
    final rest = _int(e['rest_seconds']);
    final next = _int(e['next_rest_seconds']);
    final overrides = e['set_rest_seconds'];
    final superset = _int(e['superset']);
    final id = e['id'];
    return SharedExercise(
      exerciseId: id is String && id.isNotEmpty ? id : null,
      name: name,
      muscleGroup: _text(e['muscle_group']) ?? '',
      equipment: _text(e['equipment']) ?? '',
      sets: sets.clamp(1, 50),
      reps: r,
      repsMax: repsMax != null && repsMax > r ? repsMax.clamp(r, Validators.maxCount) : null,
      weightKg: weights && weight is num && weight >= 0 && weight <= Validators.maxWeight
          ? weight.toDouble()
          : null,
      restSeconds: rest == null ? RestLimits.fallback : RestLimits.clamp(rest),
      setRestSeconds: overrides is List
          ? [
              for (final s in overrides.take(50))
                if (_int(s) case final v?) RestLimits.clamp(v) else null,
            ]
          : const [],
      nextRestSeconds: next == null ? null : RestLimits.clamp(next),
      warmupSets: (_int(e['warmup_sets']) ?? 0).clamp(0, 10),
      rpe: rpe is num && rpe >= 5 && rpe <= 10 ? rpe.toDouble() : null,
      progression: ProgressionRule.fromStored(e['progression']),
      supersetGroup: superset != null && superset >= 0 ? superset : null,
      tracking: ExerciseTracking.fromDbName(e['tracking']) ?? ExerciseTracking.weightReps,
      durationSeconds: duration,
      distanceM: distance,
      setPlan: SetPlan.fromJson(e['set_plan']),
      trainingMaxKg: weights && tm is num && tm > 0 && tm <= Validators.maxWeight
          ? tm.toDouble()
          : null,
    );
  }
}

/// How one shared exercise lands on this phone.
class PlannedExercise {
  const PlannedExercise({
    required this.shared,
    this.exercise,
    required this.create,
    this.closest,
    this.suggestions = const [],
    this.picked = false,
  });

  final SharedExercise shared;

  /// The exercise it is, when this phone has it.
  final Exercise? exercise;

  /// Otherwise the custom exercise to create.
  final NewExerciseSpec create;

  /// The matcher's guess when it wasn't sure ([MatchStatus.check]): never
  /// used on its own, only named ("Closest: …") for the lifter to pick.
  final Exercise? closest;

  /// The exercises on this phone closest to it, best first (shown ones
  /// only): what the lifter can pick instead of a new one (F70).
  final List<Exercise> suggestions;

  /// Whether [exercise] is the lifter's pick ([RoutineShareImport.use]),
  /// not a sure match.
  final bool picked;

  bool get isNew => exercise == null;

  /// New, or picked by the lifter: an exercise they can choose for.
  bool get choosable => isNew || picked;
}

/// Adding a shared routine: each exercise is found on this phone or
/// created.
class RoutineShareImport {
  RoutineShareImport._(this.routine, this.exercises);

  /// Resolves [routine]'s exercises against [library] (every exercise on
  /// this phone, hidden ones too): our id first (the same library exercise
  /// on any phone, or the sharer's own custom one on their other phone),
  /// then the import's matcher, accepting only matches it would make
  /// without asking. Anything else becomes a custom exercise with the
  /// sharer's name; merging it into the right one later keeps its history.
  /// [aliases] (lowercased name → exercise id) are the names the lifter
  /// matched by hand before ([aliasSource], the workout importer's
  /// `exercise_aliases`, with Strong's and Hevy's filling in): one is used
  /// as their pick again, with no review (F70).
  factory RoutineShareImport.plan(SharedRoutine routine, List<Exercise> library,
      {Map<String, String> aliases = const {}}) {
    final byId = {for (final e in library) e.id: e};
    final matcher = ExerciseMatcher(library, aliases: aliases);
    return RoutineShareImport._(routine, [
      for (final s in routine.exercises) _plan(s, byId, matcher),
    ]);
  }

  /// `exercise_aliases.source` of the names picked for shared and pasted
  /// routines' exercises: remembered as a reviewed workout import's are.
  static const aliasSource = 'routine_share';

  static PlannedExercise _plan(
      SharedExercise s, Map<String, Exercise> byId, ExerciseMatcher matcher) {
    final match = matcher.match(s.name, muscleGroup: s.muscleGroup, equipment: s.equipment);
    final spec = NewExerciseSpec(
      name: s.name,
      muscleGroup:
          MuscleGroups.all.contains(s.muscleGroup) ? s.muscleGroup : match.suggestion.muscleGroup,
      equipment:
          EquipmentTypes.all.contains(s.equipment) ? s.equipment : match.suggestion.equipment,
      tracking: s.tracking,
    );
    final known = s.exerciseId == null ? null : byId[s.exerciseId];
    if (known != null) return PlannedExercise(shared: s, exercise: known, create: spec);
    final found = match.status == MatchStatus.matched ? match.exercise : null;
    return PlannedExercise(
      shared: s,
      exercise: found,
      create: spec,
      closest: match.status == MatchStatus.check ? match.exercise : null,
      suggestions: [
        for (final e in {?match.exercise, ...match.candidates})
          if (!e.isArchived) e,
      ],
      // A name the lifter matched before: their pick again, which they can
      // still change.
      picked: found != null && match.reason == MatchReason.alias,
    );
  }

  final SharedRoutine routine;
  final List<PlannedExercise> exercises;

  /// Uses [picked], an exercise on this phone, for every exercise of this
  /// routine shared as [name] that would be new (F70): the lifter's choice,
  /// never a guess applied for them (decisions.md, "never a guess"). Null
  /// makes them new again.
  void use(String name, Exercise? picked) {
    final key = name.toLowerCase();
    for (final (i, e) in exercises.indexed) {
      if (!e.choosable || e.create.name.toLowerCase() != key) continue;
      exercises[i] = PlannedExercise(
        shared: e.shared,
        exercise: picked,
        create: e.create,
        closest: e.closest,
        suggestions: e.suggestions,
        picked: picked != null,
      );
    }
  }

  /// New exercises to create: one per name, however often it is used.
  int get newExercises =>
      {for (final e in exercises) if (e.isNew) e.create.name.toLowerCase()}.length;

  /// The routine and its items, with [createCustom] called once per new
  /// exercise name (it returns the exercise it made). Items get new ids;
  /// the routine is new, named as shared.
  Future<(Routine, List<RoutineExercise>)> build(
      Future<Exercise> Function(NewExerciseSpec spec) createCustom) async {
    const uuid = Uuid();
    final created = <String, Exercise>{};
    final made = Routine(id: uuid.v4(), name: routine.name, createdAt: clock.now());
    final items = <RoutineExercise>[];
    for (final (i, planned) in exercises.indexed) {
      final exercise = planned.exercise ??
          (created[planned.create.name.toLowerCase()] ??= await createCustom(planned.create));
      final s = planned.shared;
      items.add(RoutineExercise(
        id: uuid.v4(),
        routineId: made.id,
        exerciseId: exercise.id,
        targetSets: s.sets,
        targetReps: s.reps,
        targetRepsMax: s.repsMax,
        targetWeight: s.weightKg ?? 0,
        orderInRoutine: i,
        restSeconds: s.restSeconds,
        setRestOverrides: s.setRestSeconds,
        nextRestSeconds: s.nextRestSeconds,
        warmupSets: s.warmupSets,
        targetRpe: s.rpe,
        progression: s.progression,
        supersetGroup: s.supersetGroup,
        targetDurationSeconds: s.durationSeconds,
        targetDistanceM: s.distanceM,
        setPlan: s.setPlan,
        trainingMaxKg: s.trainingMaxKg,
      ));
    }
    return (made, items);
  }
}

/// Writes a shared routine's file for the share sheet, in its own folder of
/// the temporary directory (emptied by each share and by "Erase all
/// data").
class RoutineShareFiles {
  const RoutineShareFiles({Future<Directory> Function()? directory}) : _directory = directory;

  final Future<Directory> Function()? _directory;

  static const folder = 'shared_routines';

  Future<Directory> _dir() async =>
      _directory?.call() ??
      Directory(p.join((await getTemporaryDirectory()).path, folder));

  Future<File> write(SharedRoutine routine) async => (await writeAll([routine])).single;

  /// Each of [routines] as its own file, for one share (a folder's), named
  /// apart: "Push.wtroutine", "Push (2).wtroutine".
  Future<List<File>> writeAll(List<SharedRoutine> routines) async {
    final dir = await _dir();
    await clear();
    await dir.create(recursive: true);
    final used = <String>{};
    final files = <File>[];
    for (final routine in routines) {
      var name = routine.fileName;
      for (var n = 2; !used.add(name.toLowerCase()); n++) {
        name = '${p.basenameWithoutExtension(routine.fileName)} ($n)${SharedRoutine.extension}';
      }
      final file = File(p.join(dir.path, name));
      await file.writeAsBytes(routine.encodeFile(), flush: true);
      files.add(file);
    }
    return files;
  }

  Future<void> clear() async {
    final dir = await _dir();
    if (await dir.exists()) await dir.delete(recursive: true);
  }
}
