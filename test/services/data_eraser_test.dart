import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:workout_tracker/db/database_helper.dart';
import 'package:workout_tracker/db/library_seed.dart';
import 'package:workout_tracker/db/schema.dart';
import 'package:workout_tracker/services/data_eraser.dart';
import 'package:workout_tracker/services/photo_service.dart';

import '../support/harness.dart';

/// A two-exercise library, so the erase has something to re-seed.
final _library = LibrarySeed.parse('''
{"exercises": [
  {"id": "fedb-Plank", "name": "Plank", "muscle": "Core", "equipment": "Bodyweight",
   "unilateral": false, "instructions": ["Hold"], "images": ["Plank/0.jpg"],
   "level": "beginner", "mechanic": "isolation", "category": "strength"},
  {"id": "fedb-Lunge", "name": "Dumbbell Lunges", "muscle": "Legs", "equipment": "Dumbbell",
   "unilateral": true, "instructions": [], "images": [], "level": "beginner"}
],
"seeds": {"seed-back-squat": {"instructions": ["Squat"], "images": [], "level": "beginner",
  "mechanic": "compound", "category": "strength"}}}
''');

void main() {
  late DatabaseHelper helper;
  late Database db;
  late SharedPreferences prefs;
  late Directory docs;
  late PhotoService photos;

  setUp(() async {
    helper = await openTestDatabase(library: _library);
    db = helper.db;
    SharedPreferences.setMockInitialValues({
      'profile.displayName': 'Mona',
      'settings.unit': 'lb',
      'settings.weekStart': DateTime.sunday,
      'training.level': 'beginner',
      'training.onboardedAt': 1,
      'training.flag.restControls': true,
      'training.daysPerWeek': 4,
      'training.dumbbellStepKg': 2.0,
      'training.levelUp.snoozedUntil': 5,
      LibrarySeed.versionKey: LibrarySeed.assetVersion,
    });
    prefs = await SharedPreferences.getInstance();
    docs = await Directory.systemTemp.createTemp('wt_erase');
    addTearDown(() => docs.delete(recursive: true));
    photos = PhotoService.forTesting(docs);
  });

  /// One row in every table, plus edits to library rows.
  Future<void> fill() async {
    await db.insert('programs', {'id': 'p', 'template_id': 't', 'name': 'Starter', 'started_at': 1});
    await db.insert('routines', {'id': 'r', 'name': 'Legs', 'created_at': 1, 'program_id': 'p'});
    await db.insert('exercises', {
      'id': 'mine', 'name': 'Landmine Press', 'muscle_group': 'Shoulders',
      'equipment_type': 'Barbell', 'is_custom': 1,
      'machine_photo_url': p.join(PhotoService.folder, 'mine.jpg'),
    });
    await db.insert('routine_exercises', {
      'id': 'i', 'routine_id': 'r', 'exercise_id': 'mine', 'target_sets': 3, 'target_reps': 5,
      'target_weight': 40, 'order_in_routine': 0,
    });
    await db.insert('workout_sessions', {'id': 's', 'date': 1, 'finished_at': 2, 'routine_id': 'r'});
    await db.insert('workout_sessions', {'id': 'binned', 'date': 1, 'finished_at': 2, 'deleted_at': 3});
    for (final s in ['s', 'binned']) {
      await db.insert('set_entries', {
        'id': '$s-1', 'session_id': s, 'exercise_id': 'mine', 'actual_reps': 5,
        'actual_weight': 40, 'set_number': 1,
      });
    }
    await db.insert('goals', {
      'id': 'g', 'type': 'targetOneRepMax', 'target_value': 100, 'target_exercise_id': 'mine',
    });
    await db.insert('import_batches', {'id': 'b', 'source': 'strong', 'imported_at': 1});
    await db.insert('workout_sessions', {
      'id': 'imported', 'date': 1, 'finished_at': 2, 'import_source': 'strong',
      'import_key': 'strong:x', 'import_batch': 'b', 'notes': 'From Strong',
    });
    await db.insert('set_entries', {
      'id': 'imported-1', 'session_id': 'imported', 'exercise_id': 'mine', 'actual_reps': 5,
      'actual_weight': 40, 'set_number': 1, 'superset_group': 0,
    });
    await db.insert('exercise_aliases',
        {'source': 'strong', 'external_name': 'Landmine Press (Barbell)', 'exercise_id': 'mine'});
    await db.insert('user_profile', {'id': 1, 'height_cm': 180, 'weight_kg': 80});
    await db.insert('body_measurements', {'id': 'bm', 'measured_at': 1, 'kind': 'weight', 'value': 80});
    await db.insert('checkins', {'id': 'ck', 'link_id': 'c_u', 'submitted_at': 3000, 'weight_kg': 80, 'note': 'ok'});
    // Sync's bookkeeping (v7): signed in, a change waiting, a delete, a
    // cursor and a parked document.
    await db.update('sync_state', {'device_id': 'install-a', 'owner_uid': 'u1', 'hlc': 5000,
      'last_pulled_head': 7, 'budget_day': 20261006, 'budget_used': 3});
    await db.insert('sync_outbox', {'entity': 'set', 'entity_id': 's-1', 'queued_at': 1});
    await db.insert('sync_tombstones', {'entity': 'set', 'entity_id': 'gone', 'deleted_at': 2});
    await db.insert('sync_cursors', {'collection': 'sets', 'server_micros': 9});
    await db.insert('sync_parked', {'entity': 'set', 'entity_id': 'p1', 'doc': '{}',
      'doc_updated_at': 1, 'waiting_entity': 'session', 'waiting_id': 'x', 'parked_at': 1});
    // The lifter's edits to library rows, and a hidden library exercise.
    await db.update('exercises', {'notes': 'Elbows in', 'machine_photo_url': 'x.jpg',
      'is_unilateral': 1, 'weaker_side': 'left', 'weight_step_kg': 1.25},
        where: 'id = ?', whereArgs: ['seed-bench-press']);
    await db.update('exercises', {'archived_at': 5, 'is_unilateral': 0},
        where: 'id = ?', whereArgs: ['fedb-Lunge']);

    final dir = Directory(p.join(docs.path, PhotoService.folder))..createSync();
    File(p.join(dir.path, 'mine.jpg')).writeAsStringSync('jpeg');
  }

  Future<List<Map<String, Object?>>> rows(Database d, String table) =>
      d.query(table, orderBy: 'rowid');

  test('erase clears every table, photo and preference, leaving a fresh install', () async {
    await fill();
    final ran = <String>[];
    final eraser = DataEraser(
        db: db, prefs: prefs, photos: photos, loadLibrary: () async => _library)
      ..addStep('favorites box', () async => ran.add('favorites'))
      ..addStep('sync', () async => ran.add('sync stopped'), beforeDatabase: true)
      ..addStep('progress photos', () async => ran.add('progress photos'));

    for (final t in Schema.tables) {
      expect(await rows(db, t.name), isNotEmpty, reason: 'fill() covers ${t.name}');
    }
    final hlc = (await rows(db, DataEraser.syncStateTable)).single['hlc'];
    await eraser.eraseAll();

    expect(ran, ['sync stopped', 'favorites', 'progress photos']);
    for (final t in Schema.tables) {
      if (t.name == 'exercises' || t.name == DataEraser.syncStateTable) continue;
      expect(await rows(db, t.name), isEmpty, reason: t.name);
    }
    // With the triggers off, no erased row became a delete to upload, and
    // the install keeps its id and clock; the account is the sync step's.
    final state = (await rows(db, DataEraser.syncStateTable)).single;
    expect((state['device_id'], state['hlc'], state['applying_remote']), ('install-a', hlc, 0));
    expect(state['last_pulled_head'], isNull, reason: 'the next pull starts over');
    // Exactly what a fresh install with the same library has.
    // A file: a second in-memory open would hand back this same database.
    final fresh = await DatabaseHelper.open(
        factory: databaseFactoryFfiNoIsolate,
        path: p.join(docs.path, 'fresh.db'),
        library: _library);
    addTearDown(fresh.close);
    expect(identical(fresh.db, db), isFalse);
    expect(await rows(db, 'exercises'), await rows(fresh.db, 'exercises'));
    expect((await rows(db, 'exercises')).where((r) => r['is_custom'] == 1), isEmpty);
    expect(Directory(p.join(docs.path, PhotoService.folder)).existsSync(), isFalse);
    expect(prefs.getKeys(), {LibrarySeed.versionKey},
        reason: 'only the library version, so the next launch does not apply it again');
    expect(prefs.getInt(LibrarySeed.versionKey), LibrarySeed.assetVersion);
    expect(await db.rawQuery('PRAGMA foreign_key_check'), isEmpty);
  });

  test('with no library, the core seeds come back and no preference is left', () async {
    await fill();
    await DataEraser(db: db, prefs: prefs, photos: photos, loadLibrary: () async => LibrarySeed.empty)
        .eraseAll();
    final ids = [for (final r in await rows(db, 'exercises')) r['id']];
    expect(ids, hasLength(10));
    expect(ids.every((id) => (id as String).startsWith('seed-')), isTrue);
    expect(prefs.getKeys(), isEmpty);
  });

  test('preferences under a kept prefix survive; every other key goes', () async {
    await prefs.setString('account.uid', 'u1');
    await prefs.setInt('consent.version', 1);
    await prefs.setInt('upsell.launches', 3);
    final eraser = DataEraser(db: db, prefs: prefs, photos: photos, loadLibrary: () async => _library)
      ..keepPreferences('account.')
      ..keepPreferences('consent.');
    expect(eraser.keepsPreference('account.uid'), isTrue);
    expect(eraser.keepsPreference('accounts'), isFalse);
    await eraser.eraseAll();
    expect(prefs.getKeys(), {'account.uid', 'consent.version', LibrarySeed.versionKey});
  });

  test('a table outside the registry is emptied too', () async {
    await db.execute('CREATE TABLE some_cache (id INTEGER PRIMARY KEY, entity TEXT)');
    await db.insert('some_cache', {'entity': 'session'});
    await DataEraser(db: db, prefs: prefs, photos: photos, loadLibrary: () async => _library)
        .eraseAll();
    expect(await db.query('some_cache'), isEmpty);
  });

  test('signed in, nothing the erase deletes becomes a tombstone or an upload', () async {
    await db.update('sync_state', {'owner_uid': 'u1'});
    // Tracked app writes, as the repositories make them.
    await db.insert('workout_sessions', {'id': 's', 'date': 1});
    await db.insert('set_entries', {'id': 'e', 'session_id': 's', 'exercise_id': 'seed-back-squat',
      'actual_reps': 5, 'actual_weight': 100, 'set_number': 1});
    expect(await rows(db, 'sync_outbox'), hasLength(2));
    await DataEraser(db: db, prefs: prefs, photos: photos, loadLibrary: () async => _library)
        .eraseAll();
    expect(await rows(db, 'sync_tombstones'), isEmpty);
    expect(await rows(db, 'sync_outbox'), isEmpty);
    expect({for (final r in await rows(db, 'exercises')) r['updated_at']}, {0},
        reason: 'the re-seeded library is nobody\'s change');
  });

  test('a failed step after the database is reported, and the others still run', () async {
    await fill();
    final ran = <String>[];
    final eraser = DataEraser(
        db: db, prefs: prefs, photos: photos, loadLibrary: () async => _library)
      ..addStep('favorites box', () async => throw const FileSystemException('locked'))
      ..addStep('progress photos', () async => ran.add('progress photos'));
    await expectLater(
        eraser.eraseAll(),
        throwsA(isA<EraseIncompleteException>()
            .having((e) => e.failedSteps, 'failedSteps', ['favorites box'])));
    expect(ran, ['progress photos']);
    expect(await rows(db, 'workout_sessions'), isEmpty);
    expect(prefs.containsKey('profile.displayName'), isFalse);
  });

  test('a failed step before the database stops the erase: nothing is lost', () async {
    await fill();
    final eraser = DataEraser(
        db: db, prefs: prefs, photos: photos, loadLibrary: () async => _library)
      ..addStep('sync', () async => throw StateError('offline'), beforeDatabase: true);
    await expectLater(eraser.eraseAll(), throwsStateError);
    expect(await rows(db, 'workout_sessions'), hasLength(3));
    expect(await rows(db, 'exercise_aliases'), hasLength(1));
    expect(prefs.getString('profile.displayName'), 'Mona');
    expect(File(p.join(docs.path, PhotoService.folder, 'mine.jpg')).existsSync(), isTrue);
  });
}
