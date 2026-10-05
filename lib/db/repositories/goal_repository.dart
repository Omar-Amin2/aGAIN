import 'package:sqflite/sqflite.dart';

import '../../models/goal.dart';

class GoalRepository {
  GoalRepository(this._db);
  final Database _db;

  static const table = 'goals';

  Future<List<Goal>> getAll() async {
    final rows = await _db.query(table, orderBy: 'rowid');
    return rows.map(Goal.fromMap).toList();
  }

  Future<void> insert(Goal goal) => _db.insert(table, goal.toMap());

  Future<void> delete(String id) =>
      _db.delete(table, where: 'id = ?', whereArgs: [id]);
}
