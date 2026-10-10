import 'package:sqflite/sqflite.dart';

import '../../models/routine.dart';
import '../../models/routine_exercise.dart';
import '../schema.dart';
import 'program_repository.dart';

class RoutineRepository {
  RoutineRepository(this._db);
  final Database _db;

  /// The programs on the same database: their days are routines.
  ProgramRepository get programs => ProgramRepository(_db);

  static const routines = 'routines';
  static const items = 'routine_exercises';

  /// Program days first, then the lifter's own routines in their list
  /// order: newest first until they are reordered. The running program's
  /// days come before an ended one's, ended ones newest first, each program
  /// by day. A routine whose program was deleted keeps its `program_day`
  /// (`ON DELETE SET NULL` clears only `program_id`), so the day counts only
  /// while there is a program.
  static const _order = 'program_id IS NULL, '
      '(SELECT p.archived_at IS NOT NULL FROM programs p WHERE p.id = $routines.program_id), '
      '(SELECT -p.started_at FROM programs p WHERE p.id = $routines.program_id), '
      'program_id, '
      'CASE WHEN program_id IS NOT NULL THEN program_day END, position, created_at DESC, id';

  Future<List<Routine>> getAll() async {
    final rows = await _db.query(routines, orderBy: _order);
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

  /// Creates or updates a routine and its full exercise list atomically.
  ///
  /// Items keep their ids: an item whose id the routine already has is
  /// updated in place, a new id is inserted, and items missing from
  /// [exercises] are deleted. Anything that refers to an item by id (a
  /// workout's write-back, sync) keeps working across edits.
  ///
  /// An existing routine only gets its name updated, so editing can't move
  /// it in the list or detach it from its program. A new routine goes to the
  /// top of the list (position 0, the others move down one), where the
  /// newest routine has always been.
  ///
  /// Uses UPDATE-then-INSERT rather than `INSERT OR REPLACE`: REPLACE deletes
  /// the parent row first, which would cascade into sessions' routine_id.
  /// A blank name throws an [ArgumentError] ([Schema.dartChecks]).
  Future<void> save(Routine routine, List<RoutineExercise> exercises) {
    assert(exercises.every((e) => e.routineId == routine.id),
        'Every item must belong to the routine being saved');
    return _db.transaction((txn) async {
      Schema.checkRow(routines, {'name': routine.name});
      final updated = await txn.update(
        routines,
        {'name': routine.name},
        where: 'id = ?',
        whereArgs: [routine.id],
      );
      if (updated == 0) {
        await txn.rawUpdate('UPDATE $routines SET position = position + 1');
        await txn.insert(routines, {...routine.toMap(), 'position': 0});
      }

      final existing = {
        for (final r in await txn.query(items,
            columns: ['id'], where: 'routine_id = ?', whereArgs: [routine.id]))
          r['id'] as String,
      };
      final kept = {for (final e in exercises) e.id};
      final batch = txn.batch();
      for (final id in existing.difference(kept)) {
        batch.delete(items, where: 'id = ?', whereArgs: [id]);
      }
      for (final e in exercises) {
        if (existing.contains(e.id)) {
          batch.update(items, e.toMap()..remove('id'), where: 'id = ?', whereArgs: [e.id]);
        } else {
          batch.insert(items, e.toMap());
        }
      }
      await batch.commit(noResult: true);
    });
  }

  /// Puts the routines in the order of [ids] (positions 0, 1, 2...). Any
  /// routine not listed keeps its relative order after them; unknown ids
  /// are ignored.
  Future<void> reorder(List<String> ids) => _db.transaction((txn) => _reorder(txn, ids));

  static Future<void> _reorder(Transaction txn, List<String> ids) async {
    final current = [
      for (final r in await txn.query(routines, columns: ['id'], orderBy: _order))
        r['id'] as String,
    ];
    final known = current.toSet();
    final ordered = <String>{
      for (final id in ids)
        if (known.contains(id)) id,
      ...current,
    };
    final batch = txn.batch();
    var position = 0;
    for (final id in ordered) {
      batch.update(routines, {'position': position++}, where: 'id = ?', whereArgs: [id]);
    }
    await batch.commit(noResult: true);
  }

  /// Files routines [ids] in [folder] (hevy-reference H15; null is "My
  /// routines"), and with [order] puts the list in that order as [reorder]
  /// does, in one transaction: a routine dropped into a folder lands where
  /// it was dropped, or nothing changes. A blank [folder] throws an
  /// [ArgumentError] before anything is written (the column's CHECK).
  /// Returns how many routines it filed; unknown ids are ignored.
  Future<int> setFolder(Iterable<String> ids, String? folder, {List<String>? order}) {
    if (folder != null && folder.replaceAll(' ', '').isEmpty) {
      throw ArgumentError.value(folder, 'folder', 'blank');
    }
    final list = ids.toList();
    return _db.transaction((txn) async {
      var count = 0;
      for (final id in list) {
        count += await txn.update(routines, {'folder': folder}, where: 'id = ?', whereArgs: [id]);
      }
      if (order != null) await _reorder(txn, order);
      return count;
    });
  }

  /// Puts program [programId]'s days in the order of [ids]: `program_day`
  /// 0, 1, 2… in one transaction, so the rotation follows the new order.
  /// Days not listed keep their relative order after them; ids of other
  /// routines (or of no routine) are ignored.
  Future<void> reorderProgramDays(String programId, List<String> ids) {
    return _db.transaction((txn) async {
      final current = [
        for (final r in await txn.query(routines,
            columns: ['id'],
            where: 'program_id = ?',
            whereArgs: [programId],
            orderBy: 'program_day, position, created_at, id'))
          r['id'] as String,
      ];
      final known = current.toSet();
      final ordered = <String>{
        for (final id in ids)
          if (known.contains(id)) id,
        ...current,
      };
      final batch = txn.batch();
      var day = 0;
      for (final id in ordered) {
        batch.update(routines, {'program_day': day++}, where: 'id = ?', whereArgs: [id]);
      }
      await batch.commit(noResult: true);
    });
  }

  /// Updates existing items in place, keyed by item id, in one transaction.
  /// Each item stays in its routine; ids that no longer exist are skipped.
  /// Returns how many items were updated.
  Future<int> updateItems(Map<String, RoutineExercise> updates) {
    return _db.transaction((txn) async {
      var count = 0;
      for (final entry in updates.entries) {
        final values = entry.value.toMap()
          ..remove('id')
          ..remove('routine_id');
        count += await txn.update(items, values, where: 'id = ?', whereArgs: [entry.key]);
      }
      return count;
    });
  }

  /// Deletes the routine; its items cascade, past sessions keep their data
  /// with routine_id set to NULL.
  Future<void> delete(String routineId) =>
      _db.delete(routines, where: 'id = ?', whereArgs: [routineId]);
}
