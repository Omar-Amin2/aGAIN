import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:workout_tracker/db/repositories/alias_repository.dart';
import 'package:workout_tracker/db/repositories/exercise_repository.dart';
import 'package:workout_tracker/models/import_batch.dart';
import 'package:workout_tracker/services/photo_service.dart';
import 'package:workout_tracker/state/library_store.dart';

import '../support/harness.dart';

void main() {
  late Database db;
  late LibraryStore library;
  late Directory docs;

  setUp(() async {
    db = (await openTestDatabase()).db;
    docs = await Directory.systemTemp.createTemp('wt_merge');
    addTearDown(() => docs.delete(recursive: true));
    library = LibraryStore(ExerciseRepository(db), PhotoService.forTesting(docs));
  });

  File photo(String name) => File(p.join(docs.path, PhotoService.folder, name));

  /// "Bench (mine)", a custom duplicate of the library's Bench Press, used
  /// everywhere: alongside Bench Press in one workout and one routine, on
  /// its own in another workout (and one in Recently deleted), a routine, a
  /// goal, an alias, and the import that created it.
  Future<void> seed() async {
    await db.insert('exercises', {
      'id': 'mine', 'name': 'Bench (mine)', 'muscle_group': 'Chest', 'equipment_type': 'Barbell',
      'is_custom': 1, 'notes': 'Arch, feet down',
      'machine_photo_url': p.join(PhotoService.folder, 'mine.jpg'),
    });
    photo('mine.jpg')
      ..createSync(recursive: true)
      ..writeAsBytesSync([1, 2, 3]);
    Future<void> session(String id, {int? deletedAt}) => db.insert('workout_sessions',
        {'id': id, 'date': 1000, 'finished_at': 2000, 'deleted_at': deletedAt});
    Future<void> set(String id, String session, String exercise, int n, {String? side}) =>
        db.insert('set_entries', {
          'id': id, 'session_id': session, 'exercise_id': exercise, 'actual_reps': 5,
          'actual_weight': 80, 'set_number': n, 'side': side,
        });
    await session('both');
    await set('b1', 'both', 'seed-bench-press', 1);
    await set('b2', 'both', 'seed-bench-press', 2);
    await set('m1l', 'both', 'mine', 1, side: 'left');
    await set('m1r', 'both', 'mine', 1, side: 'right');
    await set('m2', 'both', 'mine', 2);
    await session('alone');
    for (var n = 1; n <= 3; n++) {
      await set('a$n', 'alone', 'mine', n);
    }
    await session('binned', deletedAt: 3000);
    await set('d1', 'binned', 'mine', 1);

    await db.insert('routines', {'id': 'push', 'name': 'Push', 'created_at': 1});
    await db.insert('routines', {'id': 'chest', 'name': 'Chest', 'created_at': 2});
    Future<void> item(String id, String routine, String exercise, int order) =>
        db.insert('routine_exercises', {
          'id': id, 'routine_id': routine, 'exercise_id': exercise, 'target_sets': 3,
          'target_reps': 5, 'target_weight': 80, 'order_in_routine': order,
        });
    await item('p0', 'push', 'seed-bench-press', 0);
    await item('p1', 'push', 'mine', 1);
    await item('p2', 'push', 'seed-overhead-press', 2);
    await item('c0', 'chest', 'mine', 0);

    await db.insert('goals', {
      'id': 'g', 'type': 'targetOneRepMax', 'target_value': 120, 'target_exercise_id': 'mine',
    });
    await db.insert('exercise_aliases',
        {'source': 'hevy', 'external_name': 'Bench Press (Mine)', 'exercise_id': 'mine'});
    await db.insert('import_batches', ImportBatch(
      id: 'batch', source: 'strong', importedAt: DateTime(2026),
      createdExerciseIds: const ['mine', 'other'],
    ).toMap());
    await library.load();
  }

  Future<List<String>> setsOf(String session, String exercise) async => [
        for (final r in await db.query('set_entries',
            where: 'session_id = ? AND exercise_id = ?',
            whereArgs: [session, exercise],
            orderBy: 'set_number, side'))
          '${r['id']}#${r['set_number']}',
      ];

  test('merge moves history, routines, goals and aliases, then deletes the duplicate', () async {
    await seed();
    final result = await library.mergeCustom('mine', 'seed-bench-press');

    expect(result.sets, 7, reason: '3 in the shared workout, 3 alone, 1 in Recently deleted');
    // Numbered after the other exercise's in the workout that had both;
    // the left and right of one set stay a pair.
    expect(await setsOf('both', 'seed-bench-press'),
        ['b1#1', 'b2#2', 'm1l#3', 'm1r#3', 'm2#4']);
    expect(await setsOf('alone', 'seed-bench-press'), ['a1#1', 'a2#2', 'a3#3']);
    expect(await setsOf('binned', 'seed-bench-press'), ['d1#1']);
    expect(await db.query('set_entries', where: "exercise_id = 'mine'"), isEmpty);

    // One slot per routine: dropped where both were, the order closed up.
    final push = await db.query('routine_exercises',
        where: "routine_id = 'push'", orderBy: 'order_in_routine');
    expect([for (final r in push) '${r['id']}@${r['order_in_routine']}'], ['p0@0', 'p2@1']);
    final chest = await db.query('routine_exercises', where: "routine_id = 'chest'");
    expect(chest.single['exercise_id'], 'seed-bench-press');
    expect(result.routineItems, 1);

    expect((await db.query('goals')).single['target_exercise_id'], 'seed-bench-press');
    expect(result.goals, 1);
    // The alias moved, and the name it was imported under now matches.
    final aliases = AliasRepository(db);
    expect(await aliases.lookupFor('hevy'),
        {'bench press (mine)': 'seed-bench-press', 'bench (mine)': 'seed-bench-press'});
    expect(result.aliases, 2);
    final batch = ImportBatch.fromMap((await db.query('import_batches')).single);
    expect(batch.createdExerciseIds, ['other'], reason: 'Undo no longer looks for it');

    // Notes and photo carried over to an exercise that had none.
    final kept = library.find('seed-bench-press')!;
    expect(kept.notes, 'Arch, feet down');
    expect(kept.machinePhotoUrl, p.join(PhotoService.folder, 'mine.jpg'));
    expect(photo('mine.jpg').existsSync(), isTrue);
    expect(library.find('mine'), isNull);
    expect(await db.query('exercises', where: "id = 'mine'"), isEmpty);
    expect(await db.rawQuery('PRAGMA foreign_key_check'), isEmpty);
  });

  test('the duplicate\'s notes and photo give way to the kept exercise\'s own', () async {
    await seed();
    await db.update('exercises',
        {'notes': 'Mine already', 'machine_photo_url': p.join(PhotoService.folder, 'bench.jpg')},
        where: "id = 'seed-bench-press'");
    await library.load();
    final result = await library.mergeCustom('mine', 'seed-bench-press');
    expect(result.photoToDelete, p.join(PhotoService.folder, 'mine.jpg'));
    expect(photo('mine.jpg').existsSync(), isFalse, reason: 'its file went with it');
    expect(library.find('seed-bench-press')!.notes, 'Mine already');
  });

  test('only a custom exercise merges, into another one that exists', () async {
    await seed();
    final repo = ExerciseRepository(db);
    await expectLater(repo.mergeCustom('seed-bench-press', 'mine'), throwsArgumentError);
    await expectLater(repo.mergeCustom('mine', 'mine'), throwsArgumentError);
    await expectLater(repo.mergeCustom('mine', 'nowhere'), throwsArgumentError);
    expect(await setsOf('alone', 'mine'), hasLength(3), reason: 'nothing moved');
  });

  test('a workout still open that uses it blocks the merge until it is finished', () async {
    await seed();
    final repo = ExerciseRepository(db);
    // Its sets in the open workout.
    await db.update('workout_sessions', {'finished_at': null}, where: "id = 'alone'");
    await expectLater(repo.mergeCustom('mine', 'seed-bench-press'),
        throwsA(isA<ExerciseInWorkoutException>()));
    // Or only its routine, before anything is logged.
    await db.update('workout_sessions', {'finished_at': 2000}, where: "id = 'alone'");
    await db.insert('workout_sessions', {'id': 'open', 'date': 5000, 'routine_id': 'chest'});
    await expectLater(repo.mergeCustom('mine', 'seed-bench-press'),
        throwsA(isA<ExerciseInWorkoutException>()));
    expect(await db.query('exercises', where: "id = 'mine'"), hasLength(1));

    await db.update('workout_sessions', {'finished_at': 6000}, where: "id = 'open'");
    await repo.mergeCustom('mine', 'seed-bench-press');
    expect(await db.query('exercises', where: "id = 'mine'"), isEmpty);
  });

  test('storage outside the database hears of the merge', () async {
    await seed();
    final favourites = {'mine', 'seed-back-squat'};
    library.addMergeListener((from, into) async {
      if (favourites.remove(from)) favourites.add(into);
    });
    library.addMergeListener((_, _) async => throw StateError('box closed'));
    await library.mergeCustom('mine', 'seed-bench-press');
    expect(favourites, {'seed-back-squat', 'seed-bench-press'});
    expect(library.find('mine'), isNull, reason: 'a failing listener doesn\'t undo the merge');
  });

  test('a custom exercise merges into another custom one', () async {
    await seed();
    final other = await library.addCustom(name: 'Bench', muscleGroup: 'Chest', equipmentType: 'Barbell');
    await library.mergeCustom('mine', other.id);
    expect(await setsOf('alone', other.id), hasLength(3));
    expect(library.find(other.id)!.notes, 'Arch, feet down');
  });
}
