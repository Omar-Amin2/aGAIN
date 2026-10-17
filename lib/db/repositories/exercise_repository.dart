import 'dart:convert';

import 'package:sqflite/sqflite.dart';

import '../../models/exercise.dart';
import '../../models/exercise_tracking.dart';
import '../../utils/units.dart';
import '../schema.dart';

/// Where an exercise is used. Any use blocks deleting it
/// ([ExerciseRepository.deleteCustom]); hiding it is always allowed.
class ExerciseReferences {
  const ExerciseReferences({this.workouts = 0, this.routines = 0, this.goals = 0});

  /// Workouts with a set of it, those in Recently deleted included (they can
  /// still be restored).
  final int workouts;
  final int routines;
  final int goals;

  bool get isUsed => workouts > 0 || routines > 0 || goals > 0;
}

/// Thrown when deleting an exercise that is still used somewhere.
class ExerciseInUseException implements Exception {
  const ExerciseInUseException(this.usage);
  final ExerciseReferences usage;

  @override
  String toString() => 'ExerciseInUseException(workouts: ${usage.workouts}, '
      'routines: ${usage.routines}, goals: ${usage.goals})';
}

/// Thrown when merging an exercise that the workout still open on this
/// phone uses: its screen holds the exercise, so it must finish first.
class ExerciseInWorkoutException implements Exception {
  const ExerciseInWorkoutException();

  @override
  String toString() => 'ExerciseInWorkoutException';
}

/// What [ExerciseRepository.mergeCustom] moved.
class ExerciseMergeResult {
  const ExerciseMergeResult({
    this.sets = 0,
    this.routineItems = 0,
    this.goals = 0,
    this.aliases = 0,
    this.photoToDelete,
  });

  final int sets;

  /// Routine items moved; one in a routine that had both is dropped and
  /// not counted.
  final int routineItems;
  final int goals;

  /// Aliases moved or learned (the name it was imported under).
  final int aliases;

  /// The merged exercise's photo, when it wasn't carried over: the caller
  /// deletes the file.
  final String? photoToDelete;
}

class ExerciseRepository {
  ExerciseRepository(this._db);
  final Database _db;

  static const table = 'exercises';

  Future<List<Exercise>> getAll() async {
    final rows = await _db.query(table, orderBy: 'name COLLATE NOCASE');
    return rows.map(Exercise.fromMap).toList();
  }

  /// Throws an [ArgumentError] for a blank name, which a v1-origin
  /// database's table can't refuse itself ([Schema.dartChecks]).
  Future<void> insert(Exercise exercise) async {
    final row = exercise.toMap();
    Schema.checkRow(table, row);
    await _db.insert(table, row);
  }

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

  /// The single-side setting alone ([LibraryStore.setUnilateral]): notes
  /// are another sheet's to write.
  Future<void> updateSides(String exerciseId, {required bool isUnilateral, Side? weakerSide}) => _db.update(
        table,
        {'is_unilateral': isUnilateral ? 1 : 0, 'weaker_side': weakerSide?.name},
        where: 'id = ?',
        whereArgs: [exerciseId],
      );

  Future<void> updatePhoto(String exerciseId, String? path) => _db.update(
        table,
        {'machine_photo_url': path},
        where: 'id = ?',
        whereArgs: [exerciseId],
      );

  /// Changes the name, muscle group and equipment of an exercise the
  /// lifter created, and its [tracking], [bodyweightFactor] and
  /// [primaryMuscles] (free-exercise-db names; empty clears them) when
  /// given. Library rows belong to the asset, so they are left alone. A
  /// blank name throws, as in [insert].
  Future<void> updateCustom(String exerciseId,
      {required String name,
      required String muscleGroup,
      required String equipmentType,
      ExerciseTracking? tracking,
      double? bodyweightFactor,
      List<String>? primaryMuscles}) async {
    if (bodyweightFactor != null && (bodyweightFactor < 0 || bodyweightFactor > 1)) {
      throw ArgumentError.value(bodyweightFactor, 'bodyweightFactor', 'must be from 0 to 1');
    }
    final row = <String, Object?>{
      'name': name,
      'muscle_group': muscleGroup,
      'equipment_type': equipmentType,
      'tracking': ?tracking?.dbName,
      'bodyweight_factor': ?bodyweightFactor,
      // As `Exercise.toMap` stores them: NULL for none.
      if (primaryMuscles != null)
        'primary_muscles': primaryMuscles.isEmpty ? null : jsonEncode(primaryMuscles),
    };
    Schema.checkRow(table, row);
    await _db.update(table, row, where: 'id = ? AND is_custom = 1', whereArgs: [exerciseId]);
  }

  /// "Weight is per dumbbell": [loadCount] 2 counts each set's weight twice
  /// in volume (logging.md §17.3). The lifter's setting, on library and
  /// custom exercises alike; the library never writes it.
  Future<void> setLoadCount(String exerciseId, int loadCount) {
    if (!Exercise.loadCounts.contains(loadCount)) {
      throw ArgumentError.value(loadCount, 'loadCount', 'must be 1 or 2');
    }
    return _db.update(table, {'load_count': loadCount}, where: 'id = ?', whereArgs: [exerciseId]);
  }

  /// The unit this exercise's weights are entered in, or null to follow
  /// Settings (a machine stacked in pounds). Weights stay stored in kg.
  Future<void> setUnitOverride(String exerciseId, WeightUnit? unit) => _db.update(
        table,
        {'unit_override': unit?.name},
        where: 'id = ?',
        whereArgs: [exerciseId],
      );

  /// Hides an exercise from the library (`archived_at` = [at]) or, with
  /// null, shows it again. History keeps it either way.
  Future<void> setArchived(String exerciseId, DateTime? at) => _db.update(
        table,
        {'archived_at': at?.millisecondsSinceEpoch},
        where: 'id = ?',
        whereArgs: [exerciseId],
      );

  Future<ExerciseReferences> usage(String exerciseId) => _usage(_db, exerciseId);

  static Future<ExerciseReferences> _usage(DatabaseExecutor db, String id) async {
    Future<int> count(String sql) async =>
        Sqflite.firstIntValue(await db.rawQuery(sql, [id]))!;
    return ExerciseReferences(
      workouts: await count(
          'SELECT COUNT(DISTINCT session_id) FROM set_entries WHERE exercise_id = ?'),
      routines: await count(
          'SELECT COUNT(DISTINCT routine_id) FROM routine_exercises WHERE exercise_id = ?'),
      goals: await count('SELECT COUNT(*) FROM goals WHERE target_exercise_id = ?'),
    );
  }

  /// Merges the custom exercise [fromId] into [intoId] (any exercise) in
  /// one transaction (logging.md §13.1):
  /// - its sets move; in a workout that has both, each card keeps its sets
  ///   and their numbers, the cards of the two numbered again in the order
  ///   they were done (`set_entries.occurrence`: the same exercise twice is
  ///   two cards, P7), so none is folded into another;
  /// - its routine items move, in a routine that has both too: the item is
  ///   a second copy of [intoId] where it was, with its targets, rest and
  ///   superset (a routine can plan an exercise twice, P7);
  /// - its goals and import aliases move, and the name an import created
  ///   it under becomes an alias, so importing that file again matches;
  /// - its notes and photo go to [intoId] when that has none;
  /// - then it is deleted.
  ///
  /// Throws [ArgumentError] unless [fromId] is a custom exercise and
  /// [intoId] another exercise, and [ExerciseInWorkoutException] while an
  /// unfinished workout (or its routine) uses [fromId].
  Future<ExerciseMergeResult> mergeCustom(String fromId, String intoId) =>
      _db.transaction((txn) async {
        if (fromId == intoId) throw ArgumentError.value(intoId, 'intoId', 'is the same exercise');
        final fromRows =
            await txn.query(table, where: 'id = ? AND is_custom = 1', whereArgs: [fromId]);
        if (fromRows.isEmpty) {
          throw ArgumentError.value(fromId, 'fromId', 'only custom exercises can be merged');
        }
        final intoRows = await txn.query(table, where: 'id = ?', whereArgs: [intoId]);
        if (intoRows.isEmpty) throw ArgumentError.value(intoId, 'intoId', 'no such exercise');
        final from = Exercise.fromMap(fromRows.single);
        final into = Exercise.fromMap(intoRows.single);

        const open =
            'SELECT id FROM workout_sessions WHERE finished_at IS NULL AND deleted_at IS NULL';
        final inWorkout = Sqflite.firstIntValue(await txn.rawQuery(
            'SELECT (SELECT COUNT(*) FROM set_entries WHERE exercise_id = ? '
            'AND session_id IN ($open)) + '
            '(SELECT COUNT(*) FROM routine_exercises WHERE exercise_id = ? AND routine_id IN '
            '(SELECT routine_id FROM workout_sessions WHERE id IN ($open)))',
            [fromId, fromId]))!;
        if (inWorkout > 0) throw const ExerciseInWorkoutException();

        // Sets: in a workout with both, the two exercises' cards become
        // cards of one, numbered 0, 1, 2… in the order they were done.
        final shared = await txn.rawQuery(
            'SELECT DISTINCT session_id FROM set_entries WHERE exercise_id = ? '
            'AND session_id IN (SELECT session_id FROM set_entries WHERE exercise_id = ?)',
            [intoId, fromId]);
        for (final r in shared) {
          final rows = await txn.query('set_entries',
              columns: ['id', 'exercise_id', 'occurrence', 'logged_at'],
              where: 'session_id = ? AND exercise_id IN (?, ?)',
              whereArgs: [r['session_id'], intoId, fromId],
              orderBy: 'rowid');
          final cards = _cardsInOrder(rows);
          for (final row in rows) {
            final card = cards[(row['exercise_id'] as String, (row['occurrence'] as int?) ?? 0)]!;
            if (card == ((row['occurrence'] as int?) ?? 0) && row['exercise_id'] == intoId) continue;
            await txn.update('set_entries', {'occurrence': card}, where: 'id = ?', whereArgs: [row['id']]);
          }
        }
        final sets = await txn.update('set_entries', {'exercise_id': intoId},
            where: 'exercise_id = ?', whereArgs: [fromId]);

        // Routine items: each keeps its place, a second copy of the other
        // exercise where a routine has both (its card follows routine order).
        final routineItems = await txn.update('routine_exercises', {'exercise_id': intoId},
            where: 'exercise_id = ?', whereArgs: [fromId]);

        final goals = await txn.update('goals', {'target_exercise_id': intoId},
            where: 'target_exercise_id = ?', whereArgs: [fromId]);
        var aliases = await txn.update('exercise_aliases', {'exercise_id': intoId},
            where: 'exercise_id = ?', whereArgs: [fromId]);
        // An import that created it: its name now means the other exercise,
        // and Undo no longer looks for it.
        final batches =
            await txn.query('import_batches', where: 'created_exercise_ids IS NOT NULL');
        for (final b in batches) {
          final ids = _ids(b['created_exercise_ids']);
          if (!ids.remove(fromId)) continue;
          await txn.update('import_batches',
              {'created_exercise_ids': ids.isEmpty ? null : jsonEncode(ids)},
              where: 'id = ?', whereArgs: [b['id']]);
          await txn.insert('exercise_aliases',
              {'source': b['source'], 'external_name': from.name, 'exercise_id': intoId},
              conflictAlgorithm: ConflictAlgorithm.replace);
          aliases++;
        }

        final carryPhoto = into.machinePhotoUrl == null && from.machinePhotoUrl != null;
        final carried = {
          if (into.notes == null && from.notes != null) 'notes': from.notes,
          if (carryPhoto) 'machine_photo_url': from.machinePhotoUrl,
        };
        if (carried.isNotEmpty) {
          await txn.update(table, carried, where: 'id = ?', whereArgs: [intoId]);
        }
        await txn.delete(table, where: 'id = ?', whereArgs: [fromId]);
        return ExerciseMergeResult(
          sets: sets,
          routineItems: routineItems,
          goals: goals,
          aliases: aliases,
          photoToDelete: carryPhoto ? null : from.machinePhotoUrl,
        );
      });

  /// The card each (exercise, occurrence) of [rows] (one workout's sets of
  /// the two exercises a merge makes one, in the order they were written)
  /// becomes: 0, 1, 2… in the order the cards were done, by their first
  /// set's log time (write order where one has none), as History lists a
  /// workout's cards (`RoutineChangeSet.cardsInOrder`).
  static Map<(String, int), int> _cardsInOrder(List<Map<String, Object?>> rows) {
    final first = <(String, int), int?>{};
    final seen = <(String, int), int>{};
    for (final row in rows) {
      final card = (row['exercise_id'] as String, (row['occurrence'] as int?) ?? 0);
      seen.putIfAbsent(card, () => seen.length);
      final at = row['logged_at'] as int?;
      final was = first[card];
      if (!first.containsKey(card) || (at != null && (was == null || at < was))) first[card] = at;
    }
    final order = seen.keys.toList()
      ..sort((a, b) {
        final (ta, tb) = (first[a], first[b]);
        if (ta != null && tb != null && ta != tb) return ta.compareTo(tb);
        return seen[a]!.compareTo(seen[b]!);
      });
    return {for (final (i, card) in order.indexed) card: i};
  }

  /// A JSON list of ids (`import_batches.created_exercise_ids`); anything
  /// unreadable is an empty list.
  static List<String> _ids(Object? json) {
    try {
      return List<String>.from(jsonDecode(json as String) as List);
    } on Object {
      return [];
    }
  }

  /// Deletes an exercise the lifter created, if nothing uses it. Throws
  /// [ExerciseInUseException] when a workout (Recently deleted included),
  /// routine or goal still does; the check and the delete share a
  /// transaction. Returns whether a row was deleted (false for a library
  /// exercise or an unknown id).
  Future<bool> deleteCustom(String exerciseId) => _db.transaction((txn) async {
        final usage = await _usage(txn, exerciseId);
        if (usage.isUsed) throw ExerciseInUseException(usage);
        final n =
            await txn.delete(table, where: 'id = ? AND is_custom = 1', whereArgs: [exerciseId]);
        return n > 0;
      });
}
