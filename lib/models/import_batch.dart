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

  ImportBatch copyWith({
    List<String>? createdExerciseIds,
    List<String>? createdRoutineIds,
    List<LearnedAlias>? learnedAliases,
  }) =>
      ImportBatch(
        id: id,
        source: source,
        importedAt: importedAt,
        fileName: fileName,
        createdExerciseIds: createdExerciseIds ?? this.createdExerciseIds,
        createdRoutineIds: createdRoutineIds ?? this.createdRoutineIds,
        learnedAliases: learnedAliases ?? this.learnedAliases,
      );

  Map<String, Object?> toMap() => {
        'id': id,
        'source': source,
        'imported_at': importedAt.millisecondsSinceEpoch,
        'file_name': fileName,
        'created_exercise_ids': createdExerciseIds.isEmpty ? null : jsonEncode(createdExerciseIds),
        'created_routine_ids': createdRoutineIds.isEmpty ? null : jsonEncode(createdRoutineIds),
        'learned_aliases': learnedAliases.isEmpty
            ? null
            : jsonEncode([for (final a in learnedAliases) a.toJson()]),
      };

  factory ImportBatch.fromMap(Map<String, Object?> m) => ImportBatch(
        id: m['id'] as String,
        source: m['source'] as String,
        importedAt: DateTime.fromMillisecondsSinceEpoch(m['imported_at'] as int),
        fileName: m['file_name'] as String?,
        createdExerciseIds: _ids(m['created_exercise_ids']),
        createdRoutineIds: _ids(m['created_routine_ids']),
        learnedAliases: _aliases(m['learned_aliases']),
      );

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
