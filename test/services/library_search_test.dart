import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:workout_tracker/db/database_helper.dart';
import 'package:workout_tracker/db/repositories/exercise_repository.dart';
import 'package:workout_tracker/models/exercise.dart';
import 'package:workout_tracker/services/photo_service.dart';
import 'package:workout_tracker/state/library_store.dart';

void main() {
  sqfliteFfiInit();

  test('search matches words regardless of hyphens, order and plurals', () async {
    final h = await DatabaseHelper.open(factory: databaseFactoryFfi, path: inMemoryDatabasePath);
    final repo = ExerciseRepository(h.db);
    await repo.insert(const Exercise(
        id: 'x', name: 'One-Arm Dumbbell Row', muscleGroup: 'Back', equipmentType: 'Dumbbell'));
    final store = LibraryStore(repo, PhotoService.forTesting());
    await store.load();

    List<String> names(String q, [String? g]) =>
        store.search(query: q, muscleGroup: g).map((e) => e.name).toList();

    expect(names('one arm dumbbell row'), ['One-Arm Dumbbell Row']);
    expect(names('row one arm'), ['One-Arm Dumbbell Row']);
    expect(names('dumb row'), ['One-Arm Dumbbell Row'], reason: 'word prefixes match');
    expect(names('one arm row', 'Legs'), isEmpty);
    expect(names('squat'), ['Back Squat']);
    expect(names('cable'), containsAll(['Seated Cable Row', 'Tricep Pushdown']));
    await h.close();
  });
}
