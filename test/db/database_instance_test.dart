// `DatabaseHelper.instance` opens the default database file through the
// global sqflite factory, so this test has its own file: it points that
// global at ffi and uses the real path, which no other test touches.

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:workout_tracker/db/database_helper.dart';
import 'package:workout_tracker/db/library_seed.dart';
import 'package:workout_tracker/db/schema.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized(); // The bundled library asset.
  sqfliteFfiInit();

  test('instance opens the app database once, shares it, and reopens after close', () async {
    SharedPreferences.setMockInitialValues({});
    databaseFactory = databaseFactoryFfi;
    final path = p.join(await databaseFactory.getDatabasesPath(), DatabaseHelper.fileName);
    await databaseFactory.deleteDatabase(path);
    addTearDown(() => databaseFactory.deleteDatabase(path));

    // Callers that arrive while it is opening get the same one.
    final [first, second] = await Future.wait([DatabaseHelper.instance, DatabaseHelper.instance]);
    expect(identical(first, second), isTrue);
    expect(identical(await DatabaseHelper.instance, first), isTrue);
    expect(first.db.path, path);
    expect(await first.db.getVersion(), Schema.version);
    final exercises = (await first.db.rawQuery('SELECT COUNT(*) AS n FROM exercises')).single['n'];
    expect(exercises, greaterThan(800), reason: 'seeded with the bundled library');
    expect(await first.db.rawQuery('SELECT id FROM exercises WHERE level IS NULL'), isEmpty,
        reason: 'with its metadata');
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getInt(LibrarySeed.versionKey), LibrarySeed.assetVersion);

    await first.close();
    final reopened = await DatabaseHelper.instance;
    expect(identical(reopened, first), isFalse, reason: 'a closed instance is not handed out');
    expect(reopened.db.isOpen, isTrue);
    await reopened.close();
  });

  test('instance re-applies the library when an older asset version was recorded', () async {
    SharedPreferences.setMockInitialValues({});
    databaseFactory = databaseFactoryFfi;
    final path = p.join(await databaseFactory.getDatabasesPath(), DatabaseHelper.fileName);
    await databaseFactory.deleteDatabase(path);
    addTearDown(() => databaseFactory.deleteDatabase(path));
    final created = await DatabaseHelper.instance;
    // An install whose library is behind the bundled asset.
    await created.db.update('exercises', {'level': null, 'notes': 'Belt on'},
        where: 'id = ?', whereArgs: ['seed-back-squat']);
    await created.close();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(LibrarySeed.versionKey, LibrarySeed.assetVersion - 1);

    final reopened = await DatabaseHelper.instance;
    addTearDown(reopened.close);
    final squat = (await reopened.db
            .query('exercises', where: 'id = ?', whereArgs: ['seed-back-squat']))
        .single;
    expect((squat['level'], squat['notes']), ('beginner', 'Belt on'));
    expect(prefs.getInt(LibrarySeed.versionKey), LibrarySeed.assetVersion);
  });
}
