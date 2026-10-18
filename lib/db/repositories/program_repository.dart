import 'package:clock/clock.dart';
import 'package:sqflite/sqflite.dart';

import '../../models/program.dart';
import '../../models/routine.dart';
import '../../models/routine_exercise.dart';
import '../schema.dart';
import 'routine_repository.dart';

/// One day of a program as it is enrolled: the routine and its items.
typedef ProgramDay = (Routine routine, List<RoutineExercise> items);

/// The programs the lifter enrolled in (`programs`). A program's days are
/// ordinary routines that point at it (`routines.program_id`,
/// `program_day`), so editing one is editing a routine.
///
/// At most one program runs at a time (`archived_at IS NULL`). The schema
/// can't say so (no partial unique index over a nullable column is worth a
/// table rebuild), so [enroll] keeps it true, and [endAllButNewest] puts it
/// right when rows arrive another way (a merged backup, another device).
class ProgramRepository {
  ProgramRepository(this._db);
  final Database _db;

  static const table = 'programs';

  /// The program running now, or null.
  Future<Program?> active() async {
    final rows = await _db.query(table,
        where: 'archived_at IS NULL', orderBy: 'started_at DESC, id', limit: 1);
    return rows.isEmpty ? null : Program.fromMap(rows.single);
  }

  /// Every program, the newest first.
  Future<List<Program>> getAll() async {
    final rows = await _db.query(table, orderBy: 'started_at DESC, id');
    return rows.map(Program.fromMap).toList();
  }

  /// Starts [program] with [days] as its routines, in one transaction:
  ///
  /// 1. the program running now (if any) ends at [Program.startedAt];
  /// 2. [program] is inserted, running;
  /// 3. each day's routine is inserted with `program_id` and `program_day`
  ///    0, 1, 2… in the order given, at the top of the routine list
  ///    (positions 0…n−1, the lifter's own routines move down), created a
  ///    millisecond apart so they keep their order in any newest-first
  ///    list;
  /// 4. each day's items.
  ///
  /// Anything that fails (a missing exercise, a CHECK) rolls all of it
  /// back: the old program keeps running and no routine is half there. The
  /// routines' own `programId`, `programDay`, `createdAt` and `position`
  /// are replaced; items must belong to their day's routine. A blank day
  /// name throws an [ArgumentError] before anything is written
  /// ([Schema.dartChecks], as `RoutineRepository.save`).
  Future<void> enroll(Program program, List<ProgramDay> days) {
    assert(program.isActive, 'A program starts running');
    assert(
        days.every((d) => d.$2.every((i) => i.routineId == d.$1.id)),
        "Every item must belong to its day's routine");
    final at = program.startedAt.millisecondsSinceEpoch;
    return _db.transaction((txn) async {
      for (final (routine, _) in days) {
        Schema.checkRow(RoutineRepository.routines, {'name': routine.name});
      }
      // MAX: an old program "started" later than this one (a clock that
      // moved) still ends no earlier than it began (the CHECK).
      await txn.rawUpdate(
          'UPDATE $table SET archived_at = MAX(started_at, ?) WHERE archived_at IS NULL', [at]);
      await txn.insert(table, program.toMap());
      if (days.isNotEmpty) {
        await txn.rawUpdate(
            'UPDATE ${RoutineRepository.routines} SET position = position + ?', [days.length]);
      }
      final batch = txn.batch();
      for (var day = 0; day < days.length; day++) {
        final (routine, items) = days[day];
        batch.insert(RoutineRepository.routines, {
          ...routine.toMap(),
          'program_id': program.id,
          'program_day': day,
          'position': day,
          'created_at': at + day,
        });
        for (final item in items) {
          batch.insert(RoutineRepository.items, item.toMap());
        }
      }
      await batch.commit(noResult: true);
    });
  }

  /// Adds [days] to running program [programId] after its last day
  /// (`program_day` on from the highest it has), under its days in the
  /// routine list, in one transaction. A day already there (its id: a
  /// block's next week another phone wrote and sync brought) is left as it
  /// is, its items too. A blank day name throws an [ArgumentError] first.
  Future<void> addDays(String programId, List<ProgramDay> days, {DateTime? at}) {
    assert(
        days.every((d) => d.$2.every((i) => i.routineId == d.$1.id)),
        "Every item must belong to its day's routine");
    final created = (at ?? clock.now()).millisecondsSinceEpoch;
    return _db.transaction((txn) async {
      for (final (routine, _) in days) {
        Schema.checkRow(RoutineRepository.routines, {'name': routine.name});
      }
      final last = (await txn.rawQuery(
        'SELECT MAX(program_day) AS day, MAX(position) AS position FROM ${RoutineRepository.routines} '
        'WHERE program_id = ?',
        [programId],
      )).first;
      final firstDay = ((last['day'] as int?) ?? -1) + 1;
      final firstPosition = ((last['position'] as int?) ?? -1) + 1;
      await txn.rawUpdate(
          'UPDATE ${RoutineRepository.routines} SET position = position + ? WHERE position >= ?',
          [days.length, firstPosition]);
      final batch = txn.batch();
      for (var i = 0; i < days.length; i++) {
        final (routine, items) = days[i];
        batch.insert(
          RoutineRepository.routines,
          {
            ...routine.toMap(),
            'program_id': programId,
            'program_day': firstDay + i,
            'position': firstPosition + i,
            'created_at': created + i,
          },
          conflictAlgorithm: ConflictAlgorithm.ignore,
        );
        for (final item in items) {
          batch.insert(RoutineRepository.items, item.toMap(), conflictAlgorithm: ConflictAlgorithm.ignore);
        }
      }
      await batch.commit(noResult: true);
    });
  }

  /// Ends program [id] at [at] (now by default). Its routines keep
  /// `program_id`, so they still read as that program's days.
  Future<void> end(String id, {DateTime? at}) => _db.rawUpdate(
        'UPDATE $table SET archived_at = MAX(started_at, ?) WHERE id = ? AND archived_at IS NULL',
        [(at ?? clock.now()).millisecondsSinceEpoch, id],
      );

  /// Ends every running program with no routine left (the lifter deleted
  /// all its days), at [at]. Returns how many ended.
  Future<int> endEmpty({DateTime? at}) => endEmptyIn(_db, at ?? clock.now());

  /// [endEmpty] on [db], a transaction's or the database.
  static Future<int> endEmptyIn(DatabaseExecutor db, DateTime at) => db.rawUpdate(
        'UPDATE $table SET archived_at = MAX(started_at, ?) '
        'WHERE archived_at IS NULL AND NOT EXISTS '
        '(SELECT 1 FROM ${RoutineRepository.routines} r WHERE r.program_id = $table.id)',
        [at.millisecondsSinceEpoch],
      );

  /// Ends every running program but the newest (by `started_at`, then id,
  /// as [active] picks it), at the newest's start, as [enroll] would have.
  /// A merged backup adds the programs this phone lacks as they were, so
  /// one that ran on the backup's phone arrives running next to this
  /// phone's own. Returns how many ended; with one running or none, it
  /// writes nothing.
  Future<int> endAllButNewest() => endAllButNewestIn(_db);

  /// [endAllButNewest] on [db], a transaction's or the database.
  static Future<int> endAllButNewestIn(DatabaseExecutor db) async {
    final running = await db.query(table,
        columns: ['id', 'started_at'], where: 'archived_at IS NULL', orderBy: 'started_at DESC, id');
    if (running.length < 2) return 0;
    final newest = running.first;
    return db.rawUpdate(
      'UPDATE $table SET archived_at = MAX(started_at, ?) WHERE archived_at IS NULL AND id != ?',
      [newest['started_at'], newest['id']],
    );
  }

  /// Deletes program [id]. Its routines stay as the lifter's own:
  /// `program_id` is set to NULL by the foreign key (`ON DELETE SET NULL`).
  Future<void> delete(String id) => _db.delete(table, where: 'id = ?', whereArgs: [id]);

  /// Starts the lifter's own [program] (the program editor) with routines
  /// [dayIds] as its days, day 0 first, in one transaction: the program
  /// running now ends at [Program.startedAt], [program] is inserted
  /// running, and each routine joins it (`program_id`, `program_day`
  /// 0…n−1) keeping its exercises, folder and place in the list. A day of
  /// another program moves here, and a running program left with no day
  /// ends. Unknown ids are skipped; with none of them left, it ends at
  /// once rather than run with no day.
  ///
  /// A blank name throws an [ArgumentError] before anything is written.
  Future<void> create(Program program, List<String> dayIds) {
    assert(program.isActive, 'A program starts running');
    _checkName(program.name);
    return _db.transaction((txn) async {
      await txn.rawUpdate(
          'UPDATE $table SET archived_at = MAX(started_at, ?) WHERE archived_at IS NULL',
          [program.startedAt.millisecondsSinceEpoch]);
      await txn.insert(table, program.toMap());
      await _setDays(txn, program.id, dayIds);
      // None of [dayIds] left (deleted meanwhile): it doesn't run empty.
      await endEmptyIn(txn, program.startedAt);
    });
  }

  /// Saves the program editor's [program]: its name and template (the days
  /// a week of the lifter's own), and routines [dayIds] as its days in that
  /// order. Its days not listed go back to the lifter's own (no program, no
  /// day), at their places in the list, exercises and workouts unchanged;
  /// a day of another program moves here. One transaction; a running
  /// program left with no day ends at [at]. A blank name throws an
  /// [ArgumentError] before anything is written.
  Future<void> update(Program program, List<String> dayIds, {DateTime? at}) {
    _checkName(program.name);
    return _db.transaction((txn) async {
      await txn.update(table, {'name': program.name, 'template_id': program.templateId},
          where: 'id = ?', whereArgs: [program.id]);
      await _setDays(txn, program.id, dayIds);
      await endEmptyIn(txn, at ?? clock.now());
    });
  }

  /// Renames program [id]. A blank name throws an [ArgumentError].
  Future<void> rename(String id, String name) {
    _checkName(name);
    return _db.update(table, {'name': name}, where: 'id = ?', whereArgs: [id]);
  }

  /// Runs ended program [id] again (its ⋯ › Start again, End program's
  /// Undo), in one transaction: the program running now ends at [at], and
  /// [id] runs, its days and history as they are. One with no day left
  /// stays ended.
  Future<void> resume(String id, {DateTime? at}) => _db.transaction((txn) async {
        final days = await txn.query(RoutineRepository.routines,
            columns: ['id'], where: 'program_id = ?', whereArgs: [id], limit: 1);
        if (days.isEmpty) return;
        await txn.rawUpdate(
            'UPDATE $table SET archived_at = MAX(started_at, ?) '
            'WHERE archived_at IS NULL AND id != ?',
            [(at ?? clock.now()).millisecondsSinceEpoch, id]);
        await txn.update(table, {'archived_at': null}, where: 'id = ?', whereArgs: [id]);
      });

  /// Deletes program [id], and with [withRoutines] its days too, in one
  /// transaction, and returns what went for `RoutineRepository.restore`
  /// (Undo). Without [withRoutines] its days stay as the lifter's own
  /// (`ON DELETE SET NULL`), where they are in the list. Either way no
  /// workout is deleted: those of a deleted day only lose their link to it.
  /// Nothing to delete gives an empty [RemovedRoutines].
  Future<RemovedRoutines> deleteForUndo(String id, {bool withRoutines = false, DateTime? at}) =>
      _db.transaction((txn) async {
        final rows = await txn.query(table, where: 'id = ?', whereArgs: [id]);
        final days = withRoutines
            ? [
                for (final r in await txn.query(RoutineRepository.routines,
                    columns: ['id'], where: 'program_id = ?', whereArgs: [id]))
                  r['id'] as String,
              ]
            : const <String>[];
        return RoutineRepository.removeIn(txn, days,
            program: rows.isEmpty ? null : rows.single, at: at);
      });

  /// Makes routines [dayIds] program [programId]'s days, day 0 first; its
  /// days not listed leave it.
  static Future<void> _setDays(Transaction txn, String programId, List<String> dayIds) async {
    final listed = dayIds.toSet();
    final current = await txn.query(RoutineRepository.routines,
        columns: ['id'], where: 'program_id = ?', whereArgs: [programId]);
    for (final r in current) {
      if (listed.contains(r['id'])) continue;
      await txn.update(RoutineRepository.routines, {'program_id': null, 'program_day': null},
          where: 'id = ?', whereArgs: [r['id']]);
    }
    var day = 0;
    for (final id in listed) {
      final n = await txn.update(
          RoutineRepository.routines, {'program_id': programId, 'program_day': day},
          where: 'id = ?', whereArgs: [id]);
      if (n > 0) day++;
    }
  }

  static void _checkName(String name) {
    if (name.replaceAll(' ', '').isEmpty) throw ArgumentError.value(name, 'name', 'blank');
  }
}
