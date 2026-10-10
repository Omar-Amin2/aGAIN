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

  /// Ends program [id] at [at] (now by default). Its routines keep
  /// `program_id`, so they still read as that program's days.
  Future<void> end(String id, {DateTime? at}) => _db.rawUpdate(
        'UPDATE $table SET archived_at = MAX(started_at, ?) WHERE id = ? AND archived_at IS NULL',
        [(at ?? clock.now()).millisecondsSinceEpoch, id],
      );

  /// Ends every running program with no routine left (the lifter deleted
  /// all its days), at [at]. Returns how many ended.
  Future<int> endEmpty({DateTime? at}) => _db.rawUpdate(
        'UPDATE $table SET archived_at = MAX(started_at, ?) '
        'WHERE archived_at IS NULL AND NOT EXISTS '
        '(SELECT 1 FROM ${RoutineRepository.routines} r WHERE r.program_id = $table.id)',
        [(at ?? clock.now()).millisecondsSinceEpoch],
      );

  /// Ends every running program but the newest (by `started_at`, then id,
  /// as [active] picks it), at the newest's start, as [enroll] would have.
  /// A merged backup adds the programs this phone lacks as they were, so
  /// one that ran on the backup's phone arrives running next to this
  /// phone's own. Returns how many ended; with one running or none, it
  /// writes nothing.
  Future<int> endAllButNewest() async {
    final running = await _db.query(table,
        columns: ['id', 'started_at'], where: 'archived_at IS NULL', orderBy: 'started_at DESC, id');
    if (running.length < 2) return 0;
    final newest = running.first;
    return _db.rawUpdate(
      'UPDATE $table SET archived_at = MAX(started_at, ?) WHERE archived_at IS NULL AND id != ?',
      [newest['started_at'], newest['id']],
    );
  }

  /// Deletes program [id]. Its routines stay as the lifter's own:
  /// `program_id` is set to NULL by the foreign key (`ON DELETE SET NULL`).
  Future<void> delete(String id) => _db.delete(table, where: 'id = ?', whereArgs: [id]);
}
