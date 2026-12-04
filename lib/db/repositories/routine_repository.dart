import 'package:clock/clock.dart';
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
  /// Returns how many routines it filed; unknown ids are ignored. Those in
  /// [leaving] (program days filed from their ⋯ › Move to… or dragged out)
  /// leave their program in the same write, the lifter's own from then on,
  /// and the days left in it close up (0, 1, 2…), so "Day 3 of" still
  /// reads right.
  Future<int> setFolder(Iterable<String> ids, String? folder,
      {List<String>? order, Set<String> leaving = const {}}) {
    if (folder != null && folder.replaceAll(' ', '').isEmpty) {
      throw ArgumentError.value(folder, 'folder', 'blank');
    }
    final list = ids.toList();
    return _db.transaction((txn) async {
      final left = await _programsOf(txn, leaving);
      var count = 0;
      for (final id in list) {
        count += await txn.update(
            routines,
            {
              'folder': folder,
              if (leaving.contains(id)) ...{'program_id': null, 'program_day': null},
            },
            where: 'id = ?',
            whereArgs: [id]);
      }
      if (order != null) await _reorder(txn, order);
      for (final programId in left) {
        await _orderDays(txn, programId, const []);
      }
      return count;
    });
  }

  /// Makes routine [id] a day of program [programId] (a routine's ⋯ › Move
  /// to…, or a drag onto the program's section), in one transaction: it
  /// goes before day [before] when that is one of the program's days, else
  /// after its last, and the program's days are numbered 0, 1, 2… again,
  /// as the rotation goes. A day of another program leaves that one, whose
  /// days close up. Its exercises, folder and place in the list stay (a
  /// program day shows with its program whatever its folder says), as the
  /// program editor's days do ([ProgramRepository.update]). Returns false,
  /// writing nothing, when the routine or the program is unknown.
  Future<bool> joinProgram(String id, String programId, {String? before}) =>
      _db.transaction((txn) async {
        final known = await txn.query(ProgramRepository.table,
            columns: ['id'], where: 'id = ?', whereArgs: [programId]);
        final row = await txn.query(routines, columns: ['program_id'], where: 'id = ?', whereArgs: [id]);
        if (known.isEmpty || row.isEmpty) return false;
        final from = row.single['program_id'] as String?;
        final days = [
          for (final r in await txn.query(routines,
              columns: ['id'],
              where: 'program_id = ? AND id != ?',
              whereArgs: [programId, id],
              orderBy: 'program_day, position, created_at, id'))
            r['id'] as String,
        ];
        final at = before == null ? -1 : days.indexOf(before);
        days.insert(at < 0 ? days.length : at, id);
        await txn.update(routines, {'program_id': programId}, where: 'id = ?', whereArgs: [id]);
        await _orderDays(txn, programId, days);
        if (from != null && from != programId) await _orderDays(txn, from, const []);
        return true;
      });

  /// The programs routines [ids] are days of.
  static Future<Set<String>> _programsOf(Transaction txn, Set<String> ids) async {
    if (ids.isEmpty) return const {};
    final rows = await txn.query(routines,
        columns: ['program_id'],
        where: 'program_id IS NOT NULL AND id IN (${List.filled(ids.length, '?').join(', ')})',
        whereArgs: [...ids]);
    return {for (final r in rows) r['program_id'] as String};
  }

  /// Puts routines [days] back where they were: in their programs at their
  /// days, or with no program (`programId` null) for one that joined a
  /// program, and in their folders, as [setFolder]'s [leaving] and
  /// [joinProgram] moved them (those moves' Undo, which lists every day of
  /// the programs they left or joined, as they were numbered); with
  /// [order] the list in that order too. One transaction.
  Future<void> rejoinPrograms(Map<String, ({String? programId, int? day, String? folder})> days,
      {List<String>? order}) {
    return _db.transaction((txn) async {
      for (final MapEntry(key: id, value: d) in days.entries) {
        await txn.update(routines, {'program_id': d.programId, 'program_day': d.day, 'folder': d.folder},
            where: 'id = ?', whereArgs: [id]);
      }
      if (order != null) await _reorder(txn, order);
    });
  }

  /// Puts program [programId]'s days in the order of [ids]: `program_day`
  /// 0, 1, 2… in one transaction, so the rotation follows the new order.
  /// Days not listed keep their relative order after them; ids of other
  /// routines (or of no routine) are ignored.
  Future<void> reorderProgramDays(String programId, List<String> ids) =>
      _db.transaction((txn) => _orderDays(txn, programId, ids));

  /// [reorderProgramDays] in [txn]; with no [ids], the days keep their
  /// order and only close up.
  static Future<void> _orderDays(Transaction txn, String programId, List<String> ids) async {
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

  /// Renames routine [id]; nothing else about it changes (its place, folder
  /// and program day stay). A blank name throws an [ArgumentError]
  /// ([Schema.dartChecks]). Returns whether there was such a routine.
  Future<bool> rename(String id, String name) async {
    Schema.checkRow(routines, {'name': name});
    return await _db.update(routines, {'name': name}, where: 'id = ?', whereArgs: [id]) > 0;
  }

  /// Deletes routines [ids] as [delete] does, in one transaction, and
  /// returns what went, for [restore] (Undo). A running program left with
  /// no day ends there too (roadmap §4.11), and says so in
  /// [RemovedRoutines.ended]. Unknown ids are ignored.
  Future<RemovedRoutines> deleteForUndo(Iterable<String> ids, {DateTime? at}) {
    final list = ids.toList();
    return _db.transaction((txn) => removeIn(txn, list, at: at));
  }

  /// What deleting routines [ids] would take, read in [db] without
  /// deleting anything: their rows, their exercises, the workouts that name
  /// them and the list's order, as [RemovedRoutines.each] has a routine for
  /// Recently deleted. For [removeIn], and for a routine another device
  /// deleted, just before sync applies the delete (`SqliteSyncStore`).
  static Future<RemovedRoutines> readIn(DatabaseExecutor db, List<String> ids) async {
    final order = [
      for (final r in await db.query(routines, columns: ['id'], orderBy: _order))
        r['id'] as String,
    ];
    final known = order.toSet();
    final gone = [for (final id in ids.toSet()) if (known.contains(id)) id];
    if (gone.isEmpty) return RemovedRoutines._(order: order);
    final marks = _marks(gone.length);
    return RemovedRoutines._(
      routines: [
        for (final r in await db.query(routines, where: 'id IN ($marks)', whereArgs: gone, orderBy: _order))
          Map<String, Object?>.of(r),
      ],
      items: [
        for (final r in await db.query(items,
            where: 'routine_id IN ($marks)', whereArgs: gone, orderBy: 'routine_id, order_in_routine'))
          Map<String, Object?>.of(r),
      ],
      sessions: {
        for (final r in await db.query('workout_sessions',
            columns: ['id', 'routine_id'], where: 'routine_id IN ($marks)', whereArgs: gone))
          r['id'] as String: r['routine_id'] as String,
      },
      order: order,
    );
  }

  /// Deletes routines [ids] in [txn], and with [program] (its row) that
  /// program too, after reading what goes ([RemovedRoutines]): the rows, the
  /// workouts that were of them, the list's order, and the days of
  /// [program] that stay. Those leave their folders too (owner, 4 Dec), so
  /// the next load files them in My workouts rather than make the deleted
  /// program again from a folder it came from (`ProgramRepository
  /// .fileLoose`); Undo names the folders again. A running program left
  /// with no day ends ([ProgramRepository.endEmptyIn]) at [at]. For
  /// [deleteForUndo] and `ProgramRepository.deleteForUndo`.
  static Future<RemovedRoutines> removeIn(Transaction txn, List<String> ids,
      {Map<String, Object?>? program, DateTime? at}) async {
    final read = await readIn(txn, ids);
    final order = read.order;
    final gone = [for (final r in read.routines) r['id'] as String];
    final routineRows = read.routines;
    final itemRows = read.items;
    final sessions = read.sessions;
    final programId = program?['id'] as String?;
    final kept = programId == null
        ? const <Map<String, Object?>>[]
        : [
            for (final r in await txn.query(routines,
                columns: ['id', 'program_day', 'folder'], where: 'program_id = ?', whereArgs: [programId]))
              if (!gone.contains(r['id'])) r,
          ];
    final keptDays = {for (final r in kept) r['id'] as String: r['program_day'] as int?};
    final keptFolders = {
      for (final r in kept)
        if (r['folder'] case final String folder) r['id'] as String: folder,
    };
    Future<Set<String>> running() async => {
          for (final r in await txn.query(ProgramRepository.table,
              columns: ['id'], where: 'archived_at IS NULL'))
            r['id'] as String,
        };
    final before = await running();
    for (final id in gone) {
      // Items cascade; workouts keep their data with routine_id NULL.
      await txn.delete(routines, where: 'id = ?', whereArgs: [id]);
    }
    if (programId != null) {
      for (final id in keptFolders.keys) {
        await txn.update(routines, {'folder': null}, where: 'id = ?', whereArgs: [id]);
      }
      // Its days left are in no program: ON DELETE SET NULL.
      await txn.delete(ProgramRepository.table, where: 'id = ?', whereArgs: [programId]);
    }
    await ProgramRepository.endEmptyIn(txn, at ?? clock.now());
    final after = await running();
    return RemovedRoutines._(
      routines: routineRows,
      items: itemRows,
      sessions: sessions,
      order: order,
      program: program == null ? null : Map.of(program),
      keptDays: keptDays,
      keptFolders: keptFolders,
      ended: [for (final id in before) if (!after.contains(id) && id != programId) id],
    );
  }

  /// Puts back what [deleteForUndo] or `ProgramRepository.deleteForUndo`
  /// took away, in one transaction: the program (as it was, running or
  /// ended), each routine with its name, folder and program day at its old
  /// place in the list (after the routine it came after, whatever moved
  /// since), its exercises with their targets and rest plans, the link
  /// from its workouts, the days the program kept (out of the program they
  /// were filed in meanwhile, if it never ran: [ProgramRepository.heldDay]),
  /// and a program its last day's delete ended. What is back already is
  /// left alone; an exercise
  /// deleted since takes its row with it; a program gone since leaves its
  /// day as the lifter's own. Only one program runs after it, the newest
  /// ([ProgramRepository.endAllButNewestIn]), and each program touched has
  /// its days numbered 0…n−1 again.
  Future<void> restore(RemovedRoutines removed) => _db.transaction((txn) async {
        Future<bool> exists(String table, Object? id) async =>
            (await txn.query(table, columns: ['id'], where: 'id = ?', whereArgs: [id], limit: 1))
                .isNotEmpty;
        final program = removed.program;
        if (program != null && !await exists(ProgramRepository.table, program['id'])) {
          await txn.insert(ProgramRepository.table, program);
        }
        final programs = {
          for (final r in await txn.query(ProgramRepository.table, columns: ['id']))
            r['id'] as String,
        };
        final back = <String>{};
        final touched = <String>{};
        for (final row in removed.routines) {
          final id = row['id'] as String;
          if (await exists(routines, id)) continue;
          final programId = row['program_id'] as String?;
          final known = programId != null && programs.contains(programId);
          await txn.insert(routines, {
            ...row,
            if (programId != null && !known) ...{'program_id': null, 'program_day': null},
          });
          if (known) touched.add(programId);
          back.add(id);
        }
        final itemRows = [for (final r in removed.items) if (back.contains(r['routine_id'])) r];
        final exerciseIds = {for (final r in itemRows) r['exercise_id'] as String}.toList();
        final exercises = exerciseIds.isEmpty
            ? const <String>{}
            : {
                for (final r in await txn.query('exercises',
                    columns: ['id'],
                    where: 'id IN (${_marks(exerciseIds.length)})',
                    whereArgs: exerciseIds))
                  r['id'] as String,
              };
        for (final row in itemRows) {
          if (exercises.contains(row['exercise_id'])) await txn.insert(items, row);
        }
        for (final MapEntry(key: session, value: routine) in removed.sessions.entries) {
          if (!back.contains(routine)) continue;
          await txn.update('workout_sessions', {'routine_id': routine},
              where: 'id = ? AND routine_id IS NULL', whereArgs: [session]);
        }
        final programId = program?['id'] as String?;
        if (programId != null && programs.contains(programId)) {
          for (final MapEntry(key: id, value: day) in removed.keptDays.entries) {
            final n = await txn.update(
                routines,
                {
                  'program_id': programId,
                  'program_day': day,
                  'folder': ?removed.keptFolders[id],
                },
                where: 'id = ? AND ${ProgramRepository.heldDay}',
                whereArgs: [id]);
            if (n > 0) touched.add(programId);
          }
        }
        for (final id in removed.ended) {
          await txn.update(ProgramRepository.table, {'archived_at': null},
              where: 'id = ?', whereArgs: [id]);
        }
        await ProgramRepository.endAllButNewestIn(txn);
        if (back.isNotEmpty) await _reorder(txn, await _orderWith(txn, back, removed.order));
        // After the order: two days on one number go in their list order.
        for (final id in touched) {
          await _renumberDays(txn, id);
        }
      });

  /// Puts back a routine kept in Recently deleted ([RemovedRoutines.each],
  /// F193), after its Undo is long gone: as a new routine, under new ids for
  /// it and its exercises ([newId]), so a delete another phone already
  /// synced stays final and only this copy travels. It goes in its folder
  /// if [folders] still has it, else at the end of My routines; it rejoins
  /// its program, at its day, only if the program is still here, and never
  /// starts or ends one. Its workouts name it again, and an exercise deleted
  /// since takes its row with it. Returns the new routines' ids.
  ///
  /// An Undo whose delete reached the account first (`RoutineStore.restore`)
  /// passes all of [deleteForUndo]'s: then a deleted program comes back too,
  /// as a new one ([newId]) with its days and the days it kept, and a
  /// program the delete ended runs again, as [restore] has them. Recently
  /// deleted's entries carry neither ([RemovedRoutines.each]).
  Future<List<String>> restoreCopy(RemovedRoutines removed, String Function() newId,
          {Set<String> folders = const {}}) =>
      _db.transaction((txn) async {
        final programs = {
          for (final r in await txn.query(ProgramRepository.table, columns: ['id'])) r['id'] as String,
        };
        // Its old id is final in the account, like the routines'.
        final program = removed.program;
        final copy = program == null ? null : newId();
        if (copy != null) {
          await txn.insert(ProgramRepository.table, {...program!, 'id': copy});
          programs.add(copy);
        }
        final exerciseIds = {for (final r in removed.items) r['exercise_id'] as String}.toList();
        final exercises = exerciseIds.isEmpty
            ? const <String>{}
            : {
                for (final r in await txn.query('exercises',
                    columns: ['id'], where: 'id IN (${_marks(exerciseIds.length)})', whereArgs: exerciseIds))
                  r['id'] as String,
              };
        final last = Sqflite.firstIntValue(await txn.rawQuery('SELECT MAX(position) FROM $routines')) ?? -1;
        final made = <String>[];
        final touched = <String>{};
        for (final row in removed.routines) {
          final id = newId();
          final was = row['program_id'] as String?;
          final programId = copy != null && was == program!['id'] ? copy : was;
          final known = programId != null && programs.contains(programId);
          final folder = row['folder'] as String?;
          await txn.insert(routines, {
            ...row,
            'id': id,
            'position': last + 1 + made.length,
            'program_id': known ? programId : null,
            'program_day': known ? row['program_day'] : null,
            'folder': folder != null && folders.contains(folder) ? folder : null,
          });
          for (final item in removed.items) {
            if (item['routine_id'] != row['id'] || !exercises.contains(item['exercise_id'])) continue;
            await txn.insert(items, {...item, 'id': newId(), 'routine_id': id});
          }
          for (final MapEntry(key: session, value: routine) in removed.sessions.entries) {
            if (routine != row['id']) continue;
            await txn.update('workout_sessions', {'routine_id': id},
                where: 'id = ? AND routine_id IS NULL', whereArgs: [session]);
          }
          if (known) touched.add(programId);
          made.add(id);
        }
        if (copy != null) {
          for (final MapEntry(key: id, value: day) in removed.keptDays.entries) {
            final n = await txn.update(
                routines,
                {
                  'program_id': copy,
                  'program_day': day,
                  'folder': ?removed.keptFolders[id],
                },
                where: 'id = ? AND ${ProgramRepository.heldDay}',
                whereArgs: [id]);
            if (n > 0) touched.add(copy);
          }
        }
        for (final id in removed.ended) {
          await txn.update(ProgramRepository.table, {'archived_at': null}, where: 'id = ?', whereArgs: [id]);
        }
        if (copy != null || removed.ended.isNotEmpty) await ProgramRepository.endAllButNewestIn(txn);
        // Two days on one number go in their list order.
        for (final id in touched) {
          await _renumberDays(txn, id);
        }
        return made;
      });

  /// The list's order now with [back] where [before] had them: each after
  /// the routine it came after then (the nearest one still here), or first.
  static Future<List<String>> _orderWith(
      Transaction txn, Set<String> back, List<String> before) async {
    final now = [
      for (final r in await txn.query(routines, columns: ['id'], orderBy: _order))
        if (!back.contains(r['id'])) r['id'] as String,
    ];
    for (final (k, id) in before.indexed) {
      if (!back.contains(id)) continue;
      var at = 0;
      for (var j = k - 1; j >= 0; j--) {
        final i = now.indexOf(before[j]);
        if (i >= 0) {
          at = i + 1;
          break;
        }
      }
      now.insert(at, id);
    }
    return now;
  }

  /// Numbers program [programId]'s days 0, 1, 2… in their order.
  static Future<void> _renumberDays(Transaction txn, String programId) async {
    final days = await txn.query(routines,
        columns: ['id'],
        where: 'program_id = ?',
        whereArgs: [programId],
        orderBy: 'program_day, position, created_at, id');
    for (final (day, r) in days.indexed) {
      await txn.update(routines, {'program_day': day}, where: 'id = ?', whereArgs: [r['id']]);
    }
  }

  static String _marks(int n) => List.filled(n, '?').join(', ');
}

/// What a delete took away, row by row, so Undo ([RoutineRepository.restore])
/// puts it back as it was (owner feedback: "an undo for removing
/// anything"): each routine with its name, folder, program day and place
/// in the list; its exercises with their targets, rest plans and rules; the
/// workouts that were of it; and a program deleted with them, or ended
/// because its last day went. Workouts are never deleted: a deleted
/// routine's lose only their link to it, which a restore puts back.
class RemovedRoutines {
  const RemovedRoutines._({
    this.routines = const [],
    this.items = const [],
    this.sessions = const {},
    this.order = const [],
    this.program,
    this.keptDays = const {},
    this.keptFolders = const {},
    this.ended = const [],
  });

  /// The routines' rows as they were, in list order.
  final List<Map<String, Object?>> routines;

  /// Their exercises' rows.
  final List<Map<String, Object?>> items;

  /// Workout id → the routine it was a workout of.
  final Map<String, String> sessions;

  /// Every routine's id in list order, before the delete.
  final List<String> order;

  /// A deleted program's row.
  final Map<String, Object?>? program;

  /// The days a deleted program left as the lifter's own (its routines
  /// kept): routine id → its `program_day`.
  final Map<String, int?> keptDays;

  /// The folders those days named, which the delete cleared so they go to
  /// My workouts ([removeIn]): routine id → folder. Undo names them again.
  final Map<String, String> keptFolders;

  /// Running programs the delete ended, as it left them no day.
  final List<String> ended;

  /// The routines' names, in list order.
  List<String> get routineNames => [for (final r in routines) r['name'] as String];

  /// The deleted program's name, if one went.
  String? get programName => program?['name'] as String?;

  /// How many workouts named a deleted routine (they stay, unlinked).
  int get workouts => sessions.length;

  /// Each routine that went, on its own: its row, its exercises and its
  /// workouts, for Recently deleted (F193). The program, the days it kept
  /// and the programs ended are Undo's alone.
  List<RemovedRoutines> get each => [
        for (final r in routines)
          RemovedRoutines._(
            routines: [r],
            items: [for (final i in items) if (i['routine_id'] == r['id']) i],
            sessions: {
              for (final MapEntry(:key, :value) in sessions.entries)
                if (value == r['id']) key: value,
            },
            order: order,
          ),
      ];

  /// As kept on this phone between launches (Recently deleted): the rows
  /// as the database had them.
  Map<String, Object?> toJson() => {
        'routines': routines,
        'items': items,
        'sessions': sessions,
        'order': order,
        'program': program,
        'kept_days': keptDays,
        if (keptFolders.isNotEmpty) 'kept_folders': keptFolders,
        'ended': ended,
      };

  /// What [toJson] wrote.
  factory RemovedRoutines.fromJson(Map<String, Object?> json) {
    List<Map<String, Object?>> rows(Object? v) =>
        [for (final r in (v as List? ?? const [])) Map<String, Object?>.of(r as Map<String, Object?>)];
    return RemovedRoutines._(
      routines: rows(json['routines']),
      items: rows(json['items']),
      sessions: (json['sessions'] as Map<String, Object?>? ?? const {}).cast<String, String>(),
      order: (json['order'] as List? ?? const []).cast<String>(),
      program: json['program'] as Map<String, Object?>?,
      keptDays: (json['kept_days'] as Map<String, Object?>? ?? const {}).cast<String, int?>(),
      keptFolders: (json['kept_folders'] as Map<String, Object?>? ?? const {}).cast<String, String>(),
      ended: (json['ended'] as List? ?? const []).cast<String>(),
    );
  }
}
