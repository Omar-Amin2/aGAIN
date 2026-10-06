import 'package:sqflite/sqflite.dart';

import '../../models/import_batch.dart';
import '../../models/set_entry.dart';
import '../../models/workout_session.dart';

/// An earlier import, for the list with Undo.
class ImportBatchSummary {
  const ImportBatchSummary({
    required this.batch,
    required this.workouts,
    required this.sets,
    this.first,
    this.last,
  });

  final ImportBatch batch;

  /// What is still there: workouts the lifter deleted since don't count.
  final int workouts;
  final int sets;

  /// The oldest and newest workout's start.
  final DateTime? first;
  final DateTime? last;
}

/// What an Undo removed.
class ImportUndoResult {
  const ImportUndoResult(
      {this.workouts = 0, this.routines = 0, this.exercises = 0, this.aliases = 0});

  final int workouts;
  final int routines;
  final int exercises;

  /// Learned names forgotten or put back as they were.
  final int aliases;
}

/// One imported workout, ready to insert.
class ImportedSessionRows {
  const ImportedSessionRows(this.session, this.sets);
  final WorkoutSession session;
  final List<SetEntry> sets;
}

/// The importer's writes (`ImportService`): batches, their workouts, and
/// Undo. Every workout it writes carries an `import_key`, unique per source
/// (`idx_workout_sessions_import`), so the same workout is never written
/// twice.
class ImportRepository {
  ImportRepository(this._db);
  final Database _db;

  static const batches = 'import_batches';
  static const sessions = 'workout_sessions';
  static const sets = 'set_entries';

  /// SQLite's limit on `?`s is 999 on old Android.
  static const _maxArgs = 500;

  /// Which of [keys] from [source] are already on this phone, Recently
  /// deleted included (restoring one must not make a second copy).
  Future<Set<String>> existingKeys(String source, Iterable<String> keys) =>
      _existing(_db, 'import_key', keys, source: source);

  /// Which of [ids] are already workouts here (our own export, read back on
  /// the phone that wrote it).
  Future<Set<String>> existingSessionIds(Iterable<String> ids) => _existing(_db, 'id', ids);

  static Future<Set<String>> _existing(DatabaseExecutor db, String column, Iterable<String> values,
      {String? source}) async {
    final list = values.toSet().toList();
    final found = <String>{};
    for (var i = 0; i < list.length; i += _maxArgs) {
      final part = list.sublist(i, i + _maxArgs > list.length ? list.length : i + _maxArgs);
      final marks = List.filled(part.length, '?').join(', ');
      final rows = await db.rawQuery(
        'SELECT $column FROM $sessions WHERE '
        '${source == null ? '' : 'import_source = ? AND '}$column IN ($marks)',
        [?source, ...part],
      );
      found.addAll(rows.map((r) => r[column] as String));
    }
    return found;
  }

  Future<void> insertBatch(ImportBatch batch) => _db.insert(batches, batch.toMap());

  /// Records what the import created, for Undo.
  Future<void> updateBatch(ImportBatch batch) =>
      _db.update(batches, batch.toMap()..remove('id'), where: 'id = ?', whereArgs: [batch.id]);

  Future<ImportBatch?> getBatch(String id) async {
    final rows = await _db.query(batches, where: 'id = ?', whereArgs: [id]);
    return rows.isEmpty ? null : ImportBatch.fromMap(rows.single);
  }

  /// Writes [workouts] in one transaction and returns the ones written.
  /// A workout whose key (or id) is already here is left out, so two
  /// imports running into each other still can't duplicate one.
  Future<List<ImportedSessionRows>> insertWorkouts(List<ImportedSessionRows> workouts) {
    if (workouts.isEmpty) return Future.value(const []);
    final source = workouts.first.session.importSource!;
    return _db.transaction((txn) async {
      final takenKeys =
          await _existing(txn, 'import_key', workouts.map((w) => w.session.importKey!), source: source);
      final takenIds = await _existing(txn, 'id', workouts.map((w) => w.session.id));
      final written = <ImportedSessionRows>[];
      final batch = txn.batch();
      for (final w in workouts) {
        if (takenKeys.contains(w.session.importKey) || takenIds.contains(w.session.id)) continue;
        takenKeys.add(w.session.importKey!);
        takenIds.add(w.session.id);
        batch.insert(sessions, w.session.toMap());
        for (final s in w.sets) {
          batch.insert(sets, s.toMap());
        }
        written.add(w);
      }
      await batch.commit(noResult: true);
      return written;
    });
  }

  /// Files every workout of [batchId] titled [name] under [routineId]:
  /// `UPDATE workout_sessions SET routine_id=? WHERE import_batch=? AND
  /// name=?` (roadmap, P7). Returns how many it moved.
  Future<int> linkRoutine(String batchId, String name, String routineId) => _db.rawUpdate(
        'UPDATE $sessions SET routine_id = ? WHERE import_batch = ? AND name = ?',
        [routineId, batchId, name],
      );

  /// Earlier imports, newest first, with what is left of each.
  Future<List<ImportBatchSummary>> summaries() async {
    final rows = await _db.query(batches, orderBy: 'imported_at DESC, id');
    final counts = {
      for (final r in await _db.rawQuery(
          'SELECT import_batch, COUNT(*) AS n, MIN(date) AS first, MAX(date) AS last, '
          'SUM((SELECT COUNT(*) FROM $sets e WHERE e.session_id = w.id)) AS sets '
          'FROM $sessions w WHERE import_batch IS NOT NULL GROUP BY import_batch'))
        r['import_batch'] as String: r,
    };
    DateTime? date(Object? ms) => ms == null ? null : DateTime.fromMillisecondsSinceEpoch(ms as int);
    return [
      for (final b in rows.map(ImportBatch.fromMap))
        ImportBatchSummary(
          batch: b,
          workouts: counts[b.id]?['n'] as int? ?? 0,
          sets: counts[b.id]?['sets'] as int? ?? 0,
          first: date(counts[b.id]?['first']),
          last: date(counts[b.id]?['last']),
        ),
    ];
  }

  /// Undoes an import in one transaction: its workouts go (their sets
  /// cascade), then the routines it created unless a workout logged here
  /// since uses one, then the aliases it saved go back to what they were,
  /// then the custom exercises it created unless something still uses one
  /// (or [keepExercise] says an open workout has it on its list, before its
  /// first set), then the batch. Nothing the lifter made is touched.
  Future<ImportUndoResult> undo(String batchId, {bool Function(String exerciseId)? keepExercise}) =>
      _db.transaction((txn) async {
        final rows = await txn.query(batches, where: 'id = ?', whereArgs: [batchId]);
        if (rows.isEmpty) return const ImportUndoResult();
        final batch = ImportBatch.fromMap(rows.single);
        final workouts =
            await txn.delete(sessions, where: 'import_batch = ?', whereArgs: [batchId]);

        var routines = 0;
        for (final id in batch.createdRoutineIds) {
          final used = Sqflite.firstIntValue(await txn
              .rawQuery('SELECT COUNT(*) FROM $sessions WHERE routine_id = ?', [id]))!;
          if (used > 0) continue;
          routines += await txn.delete('routines', where: 'id = ?', whereArgs: [id]);
        }

        // The names it taught go back to what they meant before, unless
        // something changed them since (a later import, a merge): a wrong
        // match is the likeliest reason to undo, and the next import of
        // the file should ask again.
        var aliases = 0;
        for (final a in batch.learnedAliases) {
          const where = 'source = ? AND external_name = ?';
          final args = [a.source, a.externalName];
          final now = await txn.query('exercise_aliases',
              columns: ['exercise_id'], where: where, whereArgs: args);
          if (now.isEmpty || now.single['exercise_id'] != a.exerciseId) continue;
          final previous = a.previousExerciseId;
          final previousExists = previous != null &&
              (await txn.query('exercises', columns: ['id'], where: 'id = ?', whereArgs: [previous]))
                  .isNotEmpty;
          aliases += previousExists
              ? await txn.update('exercise_aliases', {'exercise_id': previous},
                  where: where, whereArgs: args)
              : await txn.delete('exercise_aliases', where: where, whereArgs: args);
        }

        var exercises = 0;
        for (final id in batch.createdExerciseIds) {
          Future<int> count(String sql) async => Sqflite.firstIntValue(await txn.rawQuery(sql, [id]))!;
          final used = await count('SELECT COUNT(*) FROM $sets WHERE exercise_id = ?') +
              await count('SELECT COUNT(*) FROM routine_exercises WHERE exercise_id = ?') +
              await count('SELECT COUNT(*) FROM goals WHERE target_exercise_id = ?');
          if (used > 0 || (keepExercise?.call(id) ?? false)) continue;
          exercises +=
              await txn.delete('exercises', where: 'id = ? AND is_custom = 1', whereArgs: [id]);
        }

        await txn.delete(batches, where: 'id = ?', whereArgs: [batchId]);
        return ImportUndoResult(
            workouts: workouts, routines: routines, exercises: exercises, aliases: aliases);
      });

}
