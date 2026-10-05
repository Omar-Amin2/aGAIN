import 'package:sqflite/sqflite.dart';

import '../../models/routine.dart';
import '../../models/routine_exercise.dart';

class RoutineRepository {
  RoutineRepository(this._db);
  final Database _db;

  static const routines = 'routines';
  static const items = 'routine_exercises';

  Future<List<Routine>> getAll() async {
    final rows = await _db.query(routines, orderBy: 'created_at DESC');
    return rows.map(Routine.fromMap).toList();
  }

  /// All routine items, grouped by routine id and sorted by order.
  /// (One flat read instead of a JOIN — mirrors a Firestore sub-collection
  /// or an embedded array per routine document.)
  Future<Map<String, List<RoutineExercise>>> getAllItemsByRoutine() async {
    final rows = await _db.query(items, orderBy: 'order_in_routine');
    final map = <String, List<RoutineExercise>>{};
    for (final r in rows.map(RoutineExercise.fromMap)) {
      map.putIfAbsent(r.routineId, () => []).add(r);
    }
    return map;
  }

  Future<List<RoutineExercise>> getItems(String routineId) async {
    final rows = await _db.query(
      items,
      where: 'routine_id = ?',
      whereArgs: [routineId],
      orderBy: 'order_in_routine',
    );
    return rows.map(RoutineExercise.fromMap).toList();
  }

  /// Creates or replaces a routine and its full exercise list atomically.
  ///
  /// Uses UPDATE-then-INSERT rather than `INSERT OR REPLACE`: REPLACE deletes
  /// the parent row first, which would cascade into sessions' routine_id.
  Future<void> save(Routine routine, List<RoutineExercise> exercises) {
    return _db.transaction((txn) async {
      final updated = await txn.update(
        routines,
        {'name': routine.name},
        where: 'id = ?',
        whereArgs: [routine.id],
      );
      if (updated == 0) await txn.insert(routines, routine.toMap());

      await txn.delete(items, where: 'routine_id = ?', whereArgs: [routine.id]);
      final batch = txn.batch();
      for (final e in exercises) {
        batch.insert(items, e.toMap());
      }
      await batch.commit(noResult: true);
    });
  }

  /// Deletes the routine; its items cascade, past sessions keep their data
  /// with routine_id set to NULL.
  Future<void> delete(String routineId) =>
      _db.delete(routines, where: 'id = ?', whereArgs: [routineId]);
}
