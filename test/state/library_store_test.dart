import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:workout_tracker/db/database_helper.dart';
import 'package:workout_tracker/db/repositories/exercise_repository.dart';
import 'package:workout_tracker/models/exercise.dart';
import 'package:workout_tracker/services/photo_service.dart';
import 'package:workout_tracker/state/library_store.dart';

void main() {
  sqfliteFfiInit();

  test("an exercise the lifter creates is stored as custom, the library's are not", () async {
    final helper =
        await DatabaseHelper.open(factory: databaseFactoryFfi, path: inMemoryDatabasePath);
    addTearDown(helper.close);
    final store = LibraryStore(ExerciseRepository(helper.db), PhotoService.forTesting());
    await store.load();
    expect(store.all.where((e) => e.isCustom), isEmpty);

    final created =
        await store.addCustom(name: ' Cable Fly ', muscleGroup: 'Chest', equipmentType: 'Cable');
    expect(created.isCustom, isTrue);
    final stored = await helper.db.query('exercises', where: 'id = ?', whereArgs: [created.id]);
    expect(stored.single['is_custom'], 1);
    expect(stored.single['name'], 'Cable Fly');
  });

  test("setUnilateral writes the side setting alone: a note saved meanwhile stays, off clears the weaker side (F210)",
      () async {
    final helper = await DatabaseHelper.open(factory: databaseFactoryFfi, path: inMemoryDatabasePath);
    addTearDown(helper.close);
    final store = LibraryStore(ExerciseRepository(helper.db), PhotoService.forTesting());
    await store.load();
    final e = await store.addCustom(name: 'Cable Row', muscleGroup: 'Back', equipmentType: 'Cable');
    await store.setDetails(e.id, notes: 'Pin 7', isUnilateral: true, weakerSide: Side.right);

    await store.setUnilateral(e.id, false);
    Future<Map<String, Object?>> row() async =>
        (await helper.db.query('exercises', where: 'id = ?', whereArgs: [e.id])).single;
    expect((await row())['is_unilateral'], 0);
    expect((await row())['weaker_side'], isNull);
    expect((await row())['notes'], 'Pin 7');
    expect(store.find(e.id)!.notes, 'Pin 7');

    // Undo puts the weaker side back; on alone keeps the one there.
    await store.setUnilateral(e.id, true, weakerSide: Side.right);
    expect((store.find(e.id)!.isUnilateral, store.find(e.id)!.weakerSide), (true, Side.right));
    expect((await row())['weaker_side'], 'right');
  });
}
