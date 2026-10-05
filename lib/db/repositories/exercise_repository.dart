import 'package:sqflite/sqflite.dart';

import '../../models/exercise.dart';

class ExerciseRepository {
  ExerciseRepository(this._db);
  final Database _db;

  static const table = 'exercises';

  Future<List<Exercise>> getAll() async {
    final rows = await _db.query(table, orderBy: 'name COLLATE NOCASE');
    return rows.map(Exercise.fromMap).toList();
  }

  Future<void> insert(Exercise exercise) => _db.insert(table, exercise.toMap());

  Future<void> updateDetails(Exercise e) => _db.update(
        table,
        {
          'notes': e.notes,
          'is_unilateral': e.isUnilateral ? 1 : 0,
          'weaker_side': e.weakerSide?.name,
        },
        where: 'id = ?',
        whereArgs: [e.id],
      );

  Future<void> updatePhoto(String exerciseId, String? path) => _db.update(
        table,
        {'machine_photo_url': path},
        where: 'id = ?',
        whereArgs: [exerciseId],
      );
}
