import 'dart:convert';

/// An alias an import saved (`exercise_aliases`), with what the name meant
/// before, so Undo can put it back.
class LearnedAlias {
  const LearnedAlias({
    required this.source,
    required this.externalName,
    required this.exerciseId,
    this.previousExerciseId,
  });

  final String source;
  final String externalName;
  final String exerciseId;

  /// The exercise the name pointed at before the import; null when it was
  /// new.
  final String? previousExerciseId;

  Map<String, Object?> toJson() => {
        'source': source,
        'name': externalName,
        'exercise_id': exerciseId,
        'previous': previousExerciseId,
      };

  static LearnedAlias? fromJson(Object? json) {
    if (json is! Map<String, Object?>) return null;
    final (source, name, id, previous) =
        (json['source'], json['name'], json['exercise_id'], json['previous']);
    if (source is! String || name is! String || id is! String) return null;
    return LearnedAlias(
      source: source,
      externalName: name,
      exerciseId: id,
      previousExerciseId: previous is String ? previous : null,
    );
  }
}

/// What a re-import changed in workouts imported before (the timed and
/// distance sets an earlier version kept in their notes, logging.md §11):
/// the sets it added, the time or distance it gave stored sets, and each
/// workout's notes before. Undo takes it back exactly
/// (`ImportRepository.undo`).
class ImportUpdateLog {
  const ImportUpdateLog({
    this.addedSetIds = const [],
    this.filled = const [],
    this.notesBefore = const {},
  });

  final List<String> addedSetIds;

  /// Stored sets that gained a time and/or a distance (both were empty).
  final List<({String setId, bool duration, bool distance})> filled;

  /// Each changed workout's notes before the run, by workout id.
  final Map<String, String?> notesBefore;

  bool get isEmpty => addedSetIds.isEmpty && filled.isEmpty;

  /// The marker that tells this entry from an alias in the column's list.
  static const _kind = 'update_log';

  Map<String, Object?> toJson() => {
        'kind': _kind,
        'added': addedSetIds,
        'filled': [
          for (final f in filled) {'id': f.setId, 'duration': f.duration, 'distance': f.distance},
        ],
        'notes': notesBefore,
      };

  static ImportUpdateLog? fromJson(Object? json) {
    if (json is! Map<String, Object?> || json['kind'] != _kind) return null;
    try {
      return ImportUpdateLog(
        addedSetIds: List<String>.from(json['added'] as List? ?? const []),
        filled: [
          for (final f in json['filled'] as List? ?? const [])
            if (f case {'id': final String id, 'duration': final bool duration, 'distance': final bool distance})
              (setId: id, duration: duration, distance: distance),
        ],
        notesBefore: Map<String, String?>.from(json['notes'] as Map? ?? const {}),
      );
    } on Object {
      return null;
    }
  }
}

/// One run of the Strong/Hevy importer (`import_batches`). Its workouts
/// carry its id (`workout_sessions.import_batch`), so Undo can remove the
/// run as a whole, together with the custom exercises and routines it
/// created.
class ImportBatch {
  const ImportBatch({
    required this.id,
    required this.source,
    required this.importedAt,
    this.fileName,
    this.createdExerciseIds = const [],
    this.createdRoutineIds = const [],
    this.learnedAliases = const [],
    this.updateLog,
  });

  final String id;

  /// `ImportSource.dbName`.
  final String source;
  final DateTime importedAt;

  /// The file's name, as the picker gave it.
  final String? fileName;

  /// Custom exercises the import created for names nothing matched.
  final List<String> createdExerciseIds;

  /// Routines it created from frequent workout titles.
  final List<String> createdRoutineIds;

  /// The aliases it saved; Undo takes back the ones nothing changed since.
  final List<LearnedAlias> learnedAliases;

  /// What it changed in workouts imported before; null when nothing.
  /// Kept in the `learned_aliases` list as one more entry (a map with its
  /// own `kind`, which an alias reader skips), so it needed no migration
  /// once v6 was on testers' phones (`docs/plan/decisions.md`, p8b).
  final ImportUpdateLog? updateLog;

  ImportBatch copyWith({
    List<String>? createdExerciseIds,
    List<String>? createdRoutineIds,
    List<LearnedAlias>? learnedAliases,
    ImportUpdateLog? updateLog,
  }) =>
      ImportBatch(
        id: id,
        source: source,
        importedAt: importedAt,
        fileName: fileName,
        createdExerciseIds: createdExerciseIds ?? this.createdExerciseIds,
        createdRoutineIds: createdRoutineIds ?? this.createdRoutineIds,
        learnedAliases: learnedAliases ?? this.learnedAliases,
        updateLog: updateLog ?? this.updateLog,
      );

  Map<String, Object?> toMap() => {
        'id': id,
        'source': source,
        'imported_at': importedAt.millisecondsSinceEpoch,
        'file_name': fileName,
        'created_exercise_ids': createdExerciseIds.isEmpty ? null : jsonEncode(createdExerciseIds),
        'created_routine_ids': createdRoutineIds.isEmpty ? null : jsonEncode(createdRoutineIds),
        'learned_aliases': learnedAliases.isEmpty && (updateLog?.isEmpty ?? true)
            ? null
            : jsonEncode([
                for (final a in learnedAliases) a.toJson(),
                if (updateLog case final log? when !log.isEmpty) log.toJson(),
              ]),
      };

  factory ImportBatch.fromMap(Map<String, Object?> m) => ImportBatch(
        id: m['id'] as String,
        source: m['source'] as String,
        importedAt: DateTime.fromMillisecondsSinceEpoch(m['imported_at'] as int),
        fileName: m['file_name'] as String?,
        createdExerciseIds: _ids(m['created_exercise_ids']),
        createdRoutineIds: _ids(m['created_routine_ids']),
        learnedAliases: _aliases(m['learned_aliases']),
        updateLog: _updateLog(m['learned_aliases']),
      );

  static ImportUpdateLog? _updateLog(Object? json) {
    if (json is! String) return null;
    try {
      for (final e in jsonDecode(json) as List) {
        if (ImportUpdateLog.fromJson(e) case final log?) return log;
      }
    } on Object {
      return null;
    }
    return null;
  }

  static List<LearnedAlias> _aliases(Object? json) {
    if (json is! String) return const [];
    try {
      return [
        for (final a in jsonDecode(json) as List) ?LearnedAlias.fromJson(a),
      ];
    } on Object {
      return const [];
    }
  }

  /// A list written by [toMap]; anything unreadable is no list at all.
  static List<String> _ids(Object? json) {
    if (json is! String) return const [];
    try {
      return List<String>.from(jsonDecode(json) as List);
    } on Object {
      return const [];
    }
  }
}
