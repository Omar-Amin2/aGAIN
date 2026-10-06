import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:workout_tracker/db/database_helper.dart';
import 'package:workout_tracker/db/repositories/exercise_repository.dart';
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
}
