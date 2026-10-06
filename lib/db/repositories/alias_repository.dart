import 'package:sqflite/sqflite.dart';

/// What another app calls one of our exercises (`exercise_aliases`).
class ExerciseAlias {
  const ExerciseAlias({
    required this.source,
    required this.externalName,
    required this.exerciseId,
  });

  /// `ImportSource.dbName`.
  final String source;
  final String externalName;
  final String exerciseId;

  Map<String, Object?> toMap() => {
        'source': source,
        'external_name': externalName,
        'exercise_id': exerciseId,
      };

  factory ExerciseAlias.fromMap(Map<String, Object?> m) => ExerciseAlias(
        source: m['source'] as String,
        externalName: m['external_name'] as String,
        exerciseId: m['exercise_id'] as String,
      );
}

/// Aliases learned when an import is reviewed. Names compare without case
/// (the column is `COLLATE NOCASE`), and deleting an exercise forgets its
/// aliases.
class AliasRepository {
  AliasRepository(this._db);
  final DatabaseExecutor _db;

  static const table = 'exercise_aliases';

  Future<List<ExerciseAlias>> getAll() async =>
      (await _db.query(table, orderBy: 'source, external_name')).map(ExerciseAlias.fromMap).toList();

  /// Lowercased external name → exercise id, for matching a file from
  /// [source]. [source]'s own aliases win; another app's fill in, since
  /// Strong and Hevy mostly name exercises alike.
  Future<Map<String, String>> lookupFor(String source) async {
    final result = <String, String>{};
    final rows = await _db.rawQuery(
        'SELECT * FROM $table ORDER BY CASE WHEN source = ? THEN 0 ELSE 1 END, source', [source]);
    for (final a in rows.map(ExerciseAlias.fromMap)) {
      result.putIfAbsent(a.externalName.trim().toLowerCase(), () => a.exerciseId);
    }
    return result;
  }

  /// What each name of [aliases] means now in its source, by lowercased
  /// name; names with no alias yet are left out.
  Future<Map<String, String>> find(Iterable<ExerciseAlias> aliases) async {
    final found = <String, String>{};
    for (final a in aliases) {
      final rows = await _db.query(table,
          columns: ['exercise_id'],
          where: 'source = ? AND external_name = ?',
          whereArgs: [a.source, a.externalName]);
      if (rows.isNotEmpty) found[a.externalName.toLowerCase()] = rows.first['exercise_id'] as String;
    }
    return found;
  }

  /// Saves each alias, replacing what that name meant before.
  Future<void> saveAll(Iterable<ExerciseAlias> aliases) async {
    final batch = _db.batch();
    for (final a in aliases) {
      batch.insert(table, a.toMap(), conflictAlgorithm: ConflictAlgorithm.replace);
    }
    await batch.commit(noResult: true);
  }
}
