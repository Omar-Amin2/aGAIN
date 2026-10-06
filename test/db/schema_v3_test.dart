import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:workout_tracker/db/database_helper.dart';
import 'package:workout_tracker/db/repositories/routine_repository.dart';
import 'package:workout_tracker/db/repositories/session_repository.dart';

import 'fixtures/schema_v3.dart';
import 'schema_snapshot.dart';

void main() {
  sqfliteFfiInit();

  test('a v3 install opens on the current schema with its data and the fresh-install shape',
      () async {
    final dir = await Directory.systemTemp.createTemp('wt_schema_v3');
    addTearDown(() => dir.delete(recursive: true));
    final path = p.join(dir.path, 'v3.db');
    final v3 = await databaseFactoryFfi.openDatabase(path,
        options: OpenDatabaseOptions(
          version: 3,
          onConfigure: (db) => db.execute('PRAGMA foreign_keys = ON'),
          onCreate: (db, _) async {
            for (final s in schemaV3) {
              await db.execute(s);
            }
            await db.insert('exercises', {
              'id': 'x', 'name': 'Squat', 'muscle_group': 'Legs', 'equipment_type': 'Barbell',
            });
            await db.insert('routines', {'id': 'r', 'name': 'Legs', 'created_at': 0});
            await db.insert('routine_exercises', {
              'id': 'i', 'routine_id': 'r', 'exercise_id': 'x', 'target_sets': 3,
              'target_reps': 5, 'target_weight': 100, 'order_in_routine': 0, 'rest_seconds': 150,
            });
            await db.insert('workout_sessions', {
              'id': 's', 'date': 1000, 'duration_seconds': 60, 'routine_id': 'r',
              'finished_at': 61000,
            });
            await db.insert('set_entries', {
              'id': 'e', 'session_id': 's', 'exercise_id': 'x', 'actual_reps': 5,
              'actual_weight': 100, 'rpe': 8, 'set_number': 1,
            });
          },
        ));
    await v3.close();

    final migrated = await DatabaseHelper.open(factory: databaseFactoryFfi, path: path);
    addTearDown(migrated.close);
    expect(await migrated.db.getVersion(), DatabaseHelper.schemaVersion);

    final item = (await RoutineRepository(migrated.db).getItems('r')).single;
    expect(item.restSeconds, 150);
    final sessions = SessionRepository(migrated.db);
    expect((await sessions.getSessions()).single.isFinished, isTrue);
    final set = (await sessions.getAllSets()).single;
    expect((set.actualReps, set.actualWeight, set.rpe), (5, 100.0, 8.0));

    final fresh =
        await DatabaseHelper.open(factory: databaseFactoryFfi, path: inMemoryDatabasePath);
    addTearDown(fresh.close);
    expect(await describeSchema(migrated.db), await describeSchema(fresh.db));
  });
}
