import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:workout_tracker/db/database_helper.dart';
import 'package:workout_tracker/db/library_seed.dart';
import 'package:workout_tracker/db/repositories/exercise_repository.dart';
import 'package:workout_tracker/db/repositories/routine_repository.dart';
import 'package:workout_tracker/db/repositories/session_repository.dart';

/// Version-1 schema exactly as Phase 2 first shipped it (before notes,
/// single-side setup and per-exercise rest).
const _v1 = [
  """CREATE TABLE exercises (id TEXT PRIMARY KEY, name TEXT NOT NULL,
     muscle_group TEXT NOT NULL, equipment_type TEXT NOT NULL,
     machine_photo_url TEXT)""",
  """CREATE TABLE routines (id TEXT PRIMARY KEY, name TEXT NOT NULL,
     created_at INTEGER NOT NULL)""",
  """CREATE TABLE routine_exercises (id TEXT PRIMARY KEY,
     routine_id TEXT NOT NULL REFERENCES routines(id) ON DELETE CASCADE,
     exercise_id TEXT NOT NULL REFERENCES exercises(id),
     target_sets INTEGER NOT NULL, target_reps INTEGER NOT NULL,
     target_weight REAL NOT NULL, order_in_routine INTEGER NOT NULL)""",
  """CREATE TABLE workout_sessions (id TEXT PRIMARY KEY, date INTEGER NOT NULL,
     duration_seconds INTEGER NOT NULL DEFAULT 0,
     routine_id TEXT REFERENCES routines(id) ON DELETE SET NULL)""",
  """CREATE TABLE set_entries (id TEXT PRIMARY KEY,
     session_id TEXT NOT NULL REFERENCES workout_sessions(id) ON DELETE CASCADE,
     exercise_id TEXT NOT NULL REFERENCES exercises(id),
     actual_reps INTEGER NOT NULL, actual_weight REAL NOT NULL, rpe REAL,
     set_number INTEGER NOT NULL)""",
];

/// Minimal library asset: one new exercise plus details for a seed.
const _library = '''
{"source":"test","seeds":{"x":{"instructions":["Brace","Squat"],"images":["S/0.jpg","S/1.jpg"]}},
 "exercises":[{"id":"fedb-Lunge","name":"Dumbbell Lunge","muscle":"Legs","equipment":"Dumbbell",
   "unilateral":true,"instructions":["Step"],"images":["L/0.jpg","L/1.jpg"]}]}
''';

void main() {
  sqfliteFfiInit();

  test('v1 database file upgrades to the latest version on open and keeps its data', () async {
    final dir = await Directory.systemTemp.createTemp('wt_migration');
    final path = p.join(dir.path, 'v1.db');
    final old = await databaseFactoryFfi.openDatabase(path,
        options: OpenDatabaseOptions(
          version: 1,
          onCreate: (db, _) async {
            for (final s in _v1) {
              await db.execute(s);
            }
            await db.insert('exercises', {
              'id': 'x', 'name': 'Squat', 'muscle_group': 'Legs', 'equipment_type': 'Barbell',
            });
            await db.insert('routines', {'id': 'r', 'name': 'Legs', 'created_at': 0});
            await db.insert('routine_exercises', {
              'id': 'i', 'routine_id': 'r', 'exercise_id': 'x', 'target_sets': 3,
              'target_reps': 5, 'target_weight': 100, 'order_in_routine': 0,
            });
            await db.insert('workout_sessions',
                {'id': 'done', 'date': 1000, 'duration_seconds': 60, 'routine_id': 'r'});
            await db.insert('workout_sessions',
                {'id': 'open', 'date': 2000, 'duration_seconds': 0, 'routine_id': 'r'});
          },
        ));
    await old.close();

    // Opening through the helper runs every migration up to the latest.
    final h = await DatabaseHelper.open(
        factory: databaseFactoryFfi, path: path, library: LibrarySeed.parse(_library));
    expect(await h.db.getVersion(), DatabaseHelper.schemaVersion);
    final exercises = {for (final e in await ExerciseRepository(h.db).getAll()) e.id: e};
    final squat = exercises['x']!;
    expect(squat.name, 'Squat');
    expect(squat.isUnilateral, isFalse);
    expect(squat.notes, isNull);
    expect(squat.instructions, ['Brace', 'Squat'], reason: 'seed gets how-to details');
    expect(squat.demoImages, hasLength(2));
    final lunge = exercises['fedb-Lunge']!;
    expect(lunge.isUnilateral, isTrue, reason: 'library exercises are added');
    final sessions = {for (final s in await SessionRepository(h.db).getSessions()) s.id: s};
    expect(sessions['done']!.isFinished, isTrue);
    expect(sessions['open']!.isFinished, isFalse, reason: '0-duration sessions stay resumable');
    final item = (await RoutineRepository(h.db).getItems('r')).single;
    expect(item.restSeconds, 90, reason: 'existing rows get the default rest');
    await h.close();
    await dir.delete(recursive: true);
  });

  test('fresh databases are created at the latest version', () async {
    final h = await DatabaseHelper.open(factory: databaseFactoryFfi, path: inMemoryDatabasePath);
    expect(await h.db.getVersion(), DatabaseHelper.schemaVersion);
    final cols = (await h.db.rawQuery('PRAGMA table_info(exercises)')).map((r) => r['name']);
    expect(cols, containsAll(['notes', 'is_unilateral', 'weaker_side', 'instructions', 'demo_images']));
    await h.close();
  });
}
