import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:workout_tracker/db/database_helper.dart';
import 'package:workout_tracker/db/library_seed.dart';
import 'package:workout_tracker/db/repositories/exercise_repository.dart';
import 'package:workout_tracker/db/repositories/goal_repository.dart';
import 'package:workout_tracker/db/repositories/profile_repository.dart';
import 'package:workout_tracker/db/repositories/routine_repository.dart';
import 'package:workout_tracker/db/repositories/session_repository.dart';
import 'package:workout_tracker/db/schema.dart';
import 'package:workout_tracker/models/goal.dart';
import 'package:workout_tracker/models/set_type.dart';
import 'package:workout_tracker/models/user_profile.dart';

import 'fixtures/schema_v3.dart';
import 'fixtures/schema_v4.dart';
import 'fixtures/schema_v5.dart';
import 'schema_snapshot.dart';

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

/// A library asset with metadata (v4's format): details for a seed, a row
/// the v3 install already has and one it doesn't.
const _libraryV4 = '''
{"source":"test",
 "seeds":{"seed-back-squat":{"instructions":["Brace","Squat"],"images":["S/0.jpg","S/1.jpg"],
   "level":"beginner","mechanic":"compound","category":"strength"}},
 "exercises":[
   {"id":"fedb-Lunge","name":"Dumbbell Lunge","muscle":"Legs","equipment":"Dumbbell",
    "unilateral":true,"instructions":["Step"],"images":["L/0.jpg","L/1.jpg"],
    "level":"intermediate","mechanic":"compound","category":"strength"},
   {"id":"fedb-Dead_Bug","name":"Dead Bug","muscle":"Core","equipment":"Bodyweight",
    "unilateral":false,"instructions":["Reach"],"images":[],
    "level":"beginner","mechanic":"compound","category":"strength"}]}
''';

/// A v3 row in every table, with a value in every column (none left at its
/// default), keyed by table.
final _v3Rows = <String, Map<String, Object?>>{
  'exercises': {
    'id': '7d1c2a4e-0b7f-4c55-9a51-2f7d5c1e9b10',
    'name': 'Landmine Press',
    'muscle_group': 'Shoulders',
    'equipment_type': 'Barbell',
    'machine_photo_url': 'photos/landmine.jpg',
    'notes': 'Brace first',
    'is_unilateral': 1,
    'weaker_side': 'right',
    'instructions': '["Kneel","Press"]',
    'demo_images': '["L/0.jpg","L/1.jpg"]',
  },
  'routines': {'id': 'r', 'name': 'Push', 'created_at': 5000},
  'routine_exercises': {
    'id': 'i',
    'routine_id': 'r',
    'exercise_id': '7d1c2a4e-0b7f-4c55-9a51-2f7d5c1e9b10',
    'target_sets': 4,
    'target_reps': 8,
    'target_weight': 42.5,
    'order_in_routine': 2,
    'rest_seconds': 150,
  },
  'workout_sessions': {
    'id': 's',
    'date': 10000,
    'duration_seconds': 60,
    'routine_id': 'r',
    'finished_at': 70000,
  },
  'set_entries': {
    'id': 'e',
    'session_id': 's',
    'exercise_id': '7d1c2a4e-0b7f-4c55-9a51-2f7d5c1e9b10',
    'actual_reps': 7,
    'actual_weight': 42.5,
    'rpe': 8.5,
    'set_number': 3,
    'side': 'left',
  },
  'goals': {
    'id': 'g',
    'type': 'targetOneRepMax',
    'target_value': 100.0,
    'target_exercise_id': '7d1c2a4e-0b7f-4c55-9a51-2f7d5c1e9b10',
  },
  'user_profile': {'id': 1, 'height_cm': 181.0, 'weight_kg': 79.5},
  'users': {
    'id': 'u',
    'email': 'lifter@example.test',
    'display_name': 'Lifter',
    'password_hash': 'hash',
    'salt': 'salt',
    'created_at': 4000,
  },
};

/// Foreign keys that v1 declared without `ON DELETE RESTRICT`. SQLite can't
/// change a foreign key without rebuilding the table, which waits for the
/// v6 rebuild, so v1-origin installs keep these. With immediate (not
/// deferred) constraints, NO ACTION and RESTRICT both refuse to delete a
/// used exercise.
const _v1LegacyForeignKeys = {
  'routine_exercises': 'exercise_id -> exercises(id) on update NO ACTION on delete NO ACTION match NONE',
  'set_entries': 'exercise_id -> exercises(id) on update NO ACTION on delete NO ACTION match NONE',
};

Matcher _rejectedByCheck() => throwsA(isA<DatabaseException>()
    .having((e) => e.toString(), 'message', contains('CHECK constraint failed')));

/// SQL that SQLite 3.8 (Android 5) or 3.9 (Android 7, the oldest this
/// build installs on) can't run, with the version that added it. Every
/// statement a phone runs must avoid them.
final _newerThanOldAndroid = <String, RegExp>{
  'RENAME COLUMN (3.25)': RegExp(r'\bRENAME\s+COLUMN\b', caseSensitive: false),
  'DROP COLUMN (3.35)': RegExp(r'\bDROP\s+COLUMN\b', caseSensitive: false),
  'window functions (3.25)': RegExp(r'\bOVER\s*\(', caseSensitive: false),
  'UPSERT (3.24)':
      RegExp(r'\bON\s+CONFLICT\b|\bDO\s+(UPDATE|NOTHING)\b', caseSensitive: false),
  'RETURNING (3.35)': RegExp(r'\bRETURNING\b', caseSensitive: false),
  'JSON1': RegExp(r'\bjson\w*\s*\(|->', caseSensitive: false),
  'VACUUM INTO (3.27)': RegExp(r'\bVACUUM\s+INTO\b', caseSensitive: false),
  'iif (3.32)': RegExp(r'\biif\s*\(', caseSensitive: false),
  'generated columns (3.31)':
      RegExp(r'\bGENERATED\s+ALWAYS\b|\b(STORED|VIRTUAL)\b', caseSensitive: false),
  'STRICT tables (3.37)': RegExp(r'\bSTRICT\b', caseSensitive: false),
  'NULLS FIRST/LAST (3.30)': RegExp(r'\bNULLS\s+(FIRST|LAST)\b', caseSensitive: false),
  'aggregate FILTER (3.30)': RegExp(r'\bFILTER\s*\(', caseSensitive: false),
  // FROM outside any parentheses: a subquery's FROM is fine.
  'UPDATE ... FROM (3.33)': RegExp(r'^\s*UPDATE\b(?:[^()]|\([^()]*(?:\([^()]*\)[^()]*)*\))*\bFROM\b',
      caseSensitive: false),
};

/// The features in [sql] that old Android SQLite lacks.
List<String> _tooNew(String sql) => [
      for (final MapEntry(key: feature, value: pattern) in _newerThanOldAndroid.entries)
        if (pattern.hasMatch(sql)) feature,
    ];

/// The `CHECK (...)` clauses in a stored `CREATE TABLE`, whitespace
/// normalized.
Set<String> _checksIn(String createSql) {
  final checks = <String>{};
  for (final m in RegExp(r'CHECK\s*\(', caseSensitive: false).allMatches(createSql)) {
    var depth = 0;
    for (var i = m.end - 1; i < createSql.length; i++) {
      if (createSql[i] == '(') depth++;
      if (createSql[i] == ')' && --depth == 0) {
        checks.add(normalizeSql(createSql.substring(m.start, i + 1)));
        break;
      }
    }
  }
  return checks;
}

void main() {
  sqfliteFfiInit();

  late Directory dir;
  setUp(() async => dir = await Directory.systemTemp.createTemp('wt_migration'));
  tearDown(() => dir.delete(recursive: true));

  /// A database file created at [version] by [statements], with [fill] run
  /// on it, then closed, as an older build would have left it.
  Future<String> legacyFile(String name, int version, List<String> statements,
      [Future<void> Function(Database db)? fill]) async {
    final path = p.join(dir.path, name);
    final db = await databaseFactoryFfi.openDatabase(path,
        options: OpenDatabaseOptions(
          version: version,
          onConfigure: (db) => db.execute('PRAGMA foreign_keys = ON'),
          onCreate: (db, _) async {
            for (final s in statements) {
              await db.execute(s);
            }
            await fill?.call(db);
          },
        ));
    await db.close();
    return path;
  }

  /// Opens [path] through the app's helper, which runs every migration.
  Future<DatabaseHelper> open(String path, {LibrarySeed library = LibrarySeed.empty}) async {
    final h = await DatabaseHelper.open(factory: databaseFactoryFfi, path: path, library: library);
    addTearDown(h.close);
    return h;
  }

  Future<DatabaseHelper> fresh() => open(p.join(dir.path, 'fresh.db'));
  Future<DatabaseHelper> fromV1([Future<void> Function(Database db)? fill]) async =>
      open(await legacyFile('v1.db', 1, _v1, fill));
  Future<DatabaseHelper> fromV3([Future<void> Function(Database db)? fill]) async =>
      open(await legacyFile('v3.db', 3, schemaV3, fill));
  Future<DatabaseHelper> fromV4([Future<void> Function(Database db)? fill]) async =>
      open(await legacyFile('v4.db', 4, schemaV4, fill));

  test('v1 database file upgrades to the latest version on open and keeps its data', () async {
    final h = await open(
      await legacyFile('v1.db', 1, _v1, (db) async {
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
        await db.insert('set_entries', {
          'id': 'e', 'session_id': 'done', 'exercise_id': 'x', 'actual_reps': 5,
          'actual_weight': 100, 'rpe': 8, 'set_number': 1,
        });
      }),
      library: LibrarySeed.parse(_library),
    );
    expect(await h.db.getVersion(), DatabaseHelper.schemaVersion);
    final exercises = {for (final e in await ExerciseRepository(h.db).getAll()) e.id: e};
    final squat = exercises['x']!;
    expect(squat.name, 'Squat');
    expect(squat.isUnilateral, isFalse);
    expect(squat.notes, isNull);
    expect(squat.instructions, ['Brace', 'Squat'], reason: 'seed gets how-to details');
    expect(squat.demoImages, hasLength(2));
    expect(squat.isCustom, isTrue, reason: 'not a seed- or fedb- id');
    final lunge = exercises['fedb-Lunge']!;
    expect(lunge.isUnilateral, isTrue, reason: 'library exercises are added');
    expect(lunge.isCustom, isFalse);
    final sessions = {for (final s in await SessionRepository(h.db).getSessions()) s.id: s};
    expect(sessions['done']!.isFinished, isTrue);
    expect(sessions['open']!.isFinished, isFalse, reason: '0-duration sessions stay resumable');
    expect(sessions['done']!.name, 'Legs');
    final item = (await RoutineRepository(h.db).getItems('r')).single;
    expect(item.restSeconds, 90, reason: 'existing rows get the default rest');
    expect(item.rest.overrides, isEmpty);
    expect(item.nextRestSeconds, isNull);
    expect(item.warmupSets, 0);
    final set = (await SessionRepository(h.db).getAllSets()).single;
    expect(set.setType, SetType.normal);
    expect(set.loggedAt, DateTime.fromMillisecondsSinceEpoch(1000));
  });

  test('fresh databases are created at the latest version', () async {
    final h = await fresh();
    expect(await h.db.getVersion(), DatabaseHelper.schemaVersion);
    final cols = (await h.db.rawQuery('PRAGMA table_info(exercises)')).map((r) => r['name']);
    expect(cols, containsAll(['notes', 'is_unilateral', 'weaker_side', 'instructions', 'demo_images']));
  });

  test('a v1 install gains the goals, user_profile and users tables, ready to use', () async {
    final h = await fromV1((db) => db.insert('exercises',
        {'id': 'x', 'name': 'Squat', 'muscle_group': 'Legs', 'equipment_type': 'Barbell'}));
    final tables = {
      for (final r in await h.db.rawQuery("SELECT name FROM sqlite_master WHERE type = 'table'"))
        r['name'],
    };
    expect(tables, containsAll(['goals', 'user_profile', 'users', 'programs']));

    final goals = GoalRepository(h.db);
    await goals.insert(const Goal(
        id: 'g', type: GoalType.targetOneRepMax, targetValue: 140, targetExerciseId: 'x'));
    expect((await goals.getAll()).single.targetValue, 140);
    await ProfileRepository(h.db).save(const UserProfile(heightCm: 180, weightKg: 80));
    expect((await ProfileRepository(h.db).get()).weightKg, 80);
    await expectLater(
      goals.insert(const Goal(id: 'g2', type: GoalType.targetOneRepMax, targetValue: 1)),
      _rejectedByCheck(),
      reason: 'the repaired table has the same CHECKs as a fresh one',
    );
  });

  group('parity with a fresh install', () {
    test('v3 → latest: columns (in cid order), foreign keys, indexes and stored SQL', () async {
      final migrated = await fromV3();
      final f = await fresh();
      expect(await describeSchema(migrated.db), await describeSchema(f.db));
      // Every CHECK, DEFAULT and REFERENCES clause too.
      expect(await storedSql(migrated.db), await storedSql(f.db));
    });

    test('v4 → latest: the same', () async {
      final migrated = await fromV4();
      final f = await fresh();
      expect(await describeSchema(migrated.db), await describeSchema(f.db));
      expect(await storedSql(migrated.db), await storedSql(f.db));
    });

    test('v1 → latest: the same, apart from the two foreign keys v1 never declared RESTRICT',
        () async {
      final migrated = await describeSchema((await fromV1()).db);
      final expected = await describeSchema((await fresh()).db);
      // Swap in what v1 declared: that must be the only difference.
      for (final MapEntry(key: table, value: legacy) in _v1LegacyForeignKeys.entries) {
        final fks = ((expected[table]! as Map)['foreignKeys'] as List<String>);
        final i = fks.indexOf(legacy.replaceFirst('on delete NO ACTION', 'on delete RESTRICT'));
        expect(i, isNonNegative, reason: '$table: fresh installs restrict deleting exercises');
        fks[i] = legacy;
        fks.sort();
      }
      expect(migrated, expected);
    });

    test('the registry at v3 is exactly the frozen v3 schema', () async {
      final frozen = await databaseFactoryFfi.openDatabase(inMemoryDatabasePath,
          options: OpenDatabaseOptions(
              singleInstance: false,
              version: 3,
              onCreate: (db, _) async {
                for (final s in schemaV3) {
                  await db.execute(s);
                }
              }));
      addTearDown(frozen.close);
      final generated = await databaseFactoryFfi.openDatabase(inMemoryDatabasePath,
          options: OpenDatabaseOptions(
              singleInstance: false,
              version: 3,
              onCreate: (db, _) async {
                for (final s in Schema.create(3)) {
                  await db.execute(s);
                }
              }));
      addTearDown(generated.close);
      expect(await storedSql(generated), await storedSql(frozen));
      expect(await describeSchema(generated), await describeSchema(frozen));
    });

    test("each migration's ADD COLUMNs are the registry's columns for that version", () {
      // Order across tables doesn't matter (v3 shipped in another order);
      // order within a table does, and the parity tests check it.
      List<String> alters(List<String> statements) => [
            for (final s in statements)
              if (s.startsWith('ALTER TABLE')) normalizeSql(s),
          ];
      for (var v = 2; v <= Schema.version; v++) {
        expect(alters(DatabaseHelper.migrations[v]!),
            unorderedEquals(Schema.addedColumns(v).map(normalizeSql)),
            reason: 'v$v');
      }
      expect(DatabaseHelper.migrations.keys, [2, 3, 4, 5]);
      expect(DatabaseHelper.schemaVersion, 5);
    });

    test('columns added after their table follow the ADD COLUMN rules', () {
      for (final t in Schema.tables) {
        for (final c in t.columns) {
          expect(c.since, lessThanOrEqualTo(Schema.version), reason: '${t.name}.${c.name}');
          if (c.since <= t.since) continue;
          final sql = c.sql.toUpperCase();
          final where = '${t.name}.${c.name}';
          // The constraint, not a CHECK's `x IS NOT NULL`.
          final notNull = RegExp(r'(?<!\bIS )\bNOT NULL\b').hasMatch(sql);
          expect(sql, isNot(contains('PRIMARY KEY')), reason: where);
          expect(sql, isNot(contains('UNIQUE')), reason: where);
          if (notNull) expect(sql, contains('DEFAULT'), reason: where);
          if (sql.contains('REFERENCES')) {
            expect(notNull, isFalse, reason: '$where must default to NULL');
          }
        }
      }
    });

    test('every statement a phone runs works on Android 5 SQLite', () {
      // The check itself, on statements that must and must not pass.
      for (final bad in [
        'ALTER TABLE t RENAME COLUMN a TO b',
        'SELECT row_number() OVER (ORDER BY a) FROM t',
        'INSERT INTO t VALUES (1) ON CONFLICT (id) DO UPDATE SET a = 1',
        'DELETE FROM t RETURNING id',
        "SELECT json_extract(a, '\$.x') FROM t",
        "SELECT a->'x' FROM t",
        'SELECT iif(a, 1, 2) FROM t',
        'CREATE TABLE t (a INTEGER) STRICT',
        'UPDATE t SET a = u.a FROM u WHERE u.id = t.id',
        'UPDATE t SET a = (SELECT max(b) FROM u) FROM u',
      ]) {
        expect(_tooNew(bad), isNotEmpty, reason: bad);
      }
      for (final ok in [
        'CREATE TABLE t (a TEXT REFERENCES u(id) ON DELETE RESTRICT)',
        'UPDATE t SET a = (SELECT COUNT(*) FROM t t2 WHERE (t2.b < t.b))',
      ]) {
        expect(_tooNew(ok), isEmpty, reason: ok);
      }

      final statements = [
        ...Schema.create(),
        for (final v in DatabaseHelper.migrations.keys) ...DatabaseHelper.migrations[v]!,
      ];
      for (final sql in statements) {
        expect(_tooNew(sql), isEmpty, reason: sql);
      }
    });

    test('schema v4 is frozen: fresh installs and the v3 → v4 upgrade stay as shipped',
        () async {
      Future<Database> build(List<String> statements) async {
        final db = await databaseFactoryFfi.openDatabase(inMemoryDatabasePath,
            options: OpenDatabaseOptions(
                singleInstance: false,
                version: 4,
                onCreate: (db, _) async {
                  for (final s in statements) {
                    await db.execute(s);
                  }
                }));
        addTearDown(db.close);
        return db;
      }

      final frozen = await build(schemaV4);
      final generated = await build(Schema.create(4));
      expect(await storedSql(generated), await storedSql(frozen));
      expect(await describeSchema(generated), await describeSchema(frozen));
      // Once v4 ships, a change here would reach new installs only.
      expect(DatabaseHelper.migrations[4]!.map(normalizeSql), migrationV4.map(normalizeSql));
    });

    test('schema v5 is frozen: fresh installs and the v4 → v5 upgrade stay as shipped',
        () async {
      Future<Database> build(List<String> statements) async {
        final db = await databaseFactoryFfi.openDatabase(inMemoryDatabasePath,
            options: OpenDatabaseOptions(
                singleInstance: false,
                version: 5,
                onCreate: (db, _) async {
                  for (final s in statements) {
                    await db.execute(s);
                  }
                }));
        addTearDown(db.close);
        return db;
      }

      final frozen = await build(schemaV5);
      final generated = await build(Schema.create(5));
      expect(await storedSql(generated), await storedSql(frozen));
      expect(await describeSchema(generated), await describeSchema(frozen));
      expect(DatabaseHelper.migrations[5]!.map(normalizeSql), migrationV5.map(normalizeSql));
    });
  });

  test('v1 → v4 lacks exactly the CHECKs v1 never had', () async {
    final migrated = await storedSql((await fromV1()).db);
    final expected = await storedSql((await fresh()).db);
    final missing = <String, Set<String>>{};
    for (final MapEntry(key: name, value: sql) in expected.entries) {
      expect(migrated, contains(name));
      final lacking = _checksIn(sql).difference(_checksIn(migrated[name]!));
      if (lacking.isNotEmpty) missing[name] = lacking;
      expect(_checksIn(migrated[name]!).difference(_checksIn(sql)), isEmpty,
          reason: '$name has no CHECK a fresh install lacks');
    }
    // Columns v1 created without CHECKs. Adding one needs a table rebuild:
    // v6 rebuilds routine_exercises and set_entries; the other three are on
    // the v6 plan too (decisions.md, P1). This list must only shrink.
    expect(missing, {
      'exercises': {'CHECK (length(trim(name)) > 0)'},
      'routines': {'CHECK (length(trim(name)) > 0)'},
      'workout_sessions': {'CHECK (duration_seconds >= 0)'},
      'routine_exercises': {
        'CHECK (target_sets > 0)',
        'CHECK (target_reps > 0)',
        'CHECK (target_weight >= 0)',
        'CHECK (order_in_routine >= 0)',
      },
      'set_entries': {
        'CHECK (actual_reps > 0)',
        'CHECK (actual_weight >= 0)',
        'CHECK (rpe IS NULL OR (rpe >= 1 AND rpe <= 10))',
        'CHECK (set_number > 0)',
      },
    });
  });

  test('a v3 database keeps the value of every column of every table', () async {
    final path = await legacyFile('v3.db', 3, schemaV3, (db) async {
      for (final MapEntry(key: table, value: row) in _v3Rows.entries) {
        await db.insert(table, row);
      }
      // The fixture really covers every v3 column.
      for (final table in _v3Rows.keys) {
        final columns = [
          for (final c in await db.rawQuery('PRAGMA table_info($table)')) c['name'] as String,
        ];
        expect(_v3Rows[table]!.keys, unorderedEquals(columns), reason: table);
      }
    });
    final h = await open(path);
    expect(await h.db.getVersion(), DatabaseHelper.schemaVersion);
    for (final MapEntry(key: table, value: row) in _v3Rows.entries) {
      final stored = await h.db.query(table);
      expect(stored, hasLength(1), reason: table);
      for (final MapEntry(:key, :value) in row.entries) {
        expect(stored.single[key], value, reason: '$table.$key');
      }
    }
    // And the app reads them back through the models.
    final item = (await RoutineRepository(h.db).getItems('r')).single;
    expect((item.targetSets, item.targetReps, item.targetWeight, item.restSeconds),
        (4, 8, 42.5, 150));
    final set = (await SessionRepository(h.db).getAllSets()).single;
    expect((set.actualReps, set.rpe, set.setNumber, set.side?.name), (7, 8.5, 3, 'left'));
  });

  test('backfills: position, is_custom, last_active_at, name and logged_at', () async {
    final h = await fromV3((db) async {
      for (final id in ['seed-bench-press', 'fedb-Lunge', '0f8fad5b-d9cb-469f-a165-70867728950e']) {
        await db.insert('exercises',
            {'id': id, 'name': id, 'muscle_group': 'Legs', 'equipment_type': 'Barbell'});
      }
      // Created out of id order, with a tie at 1000 broken by id (a v3 list
      // left ties to SQLite).
      for (final (id, created) in [('r-a', 2000), ('r-c', 1000), ('r-b', 1000), ('r-d', 3000)]) {
        await db.insert('routines', {'id': id, 'name': 'Routine $id', 'created_at': created});
      }
      await db.insert('workout_sessions', {
        'id': 'finished', 'date': 10000, 'duration_seconds': 60, 'routine_id': 'r-a',
        'finished_at': 70000,
      });
      await db.insert('workout_sessions', {'id': 'open', 'date': 20000, 'duration_seconds': 0});
      for (final (id, session) in [('e1', 'finished'), ('e2', 'finished'), ('e3', 'open')]) {
        await db.insert('set_entries', {
          'id': id, 'session_id': session, 'exercise_id': 'seed-bench-press',
          'actual_reps': 5, 'actual_weight': 60, 'set_number': 1,
        });
      }
    });
    final db = h.db;

    final positions = {
      for (final r in await db.query('routines')) r['id']: r['position'],
    };
    // Newest first, the order the list showed before v4.
    expect(positions, {'r-d': 0, 'r-a': 1, 'r-b': 2, 'r-c': 3});
    expect((await RoutineRepository(db).getAll()).map((r) => r.id), ['r-d', 'r-a', 'r-b', 'r-c']);

    final custom = {for (final r in await db.query('exercises')) r['id']: r['is_custom']};
    expect(custom, {
      'seed-bench-press': 0,
      'fedb-Lunge': 0,
      '0f8fad5b-d9cb-469f-a165-70867728950e': 1,
    });

    final sessions = {for (final r in await db.query('workout_sessions')) r['id']: r};
    expect(sessions['finished']!['last_active_at'], 70000, reason: 'finished_at');
    expect(sessions['open']!['last_active_at'], 20000, reason: 'no finish: the start');
    expect(sessions['finished']!['name'], 'Routine r-a');
    expect(sessions['open']!['name'], isNull, reason: 'freeform');
    expect(sessions['finished']!['paused_seconds'], 0);

    final logged = {for (final r in await db.query('set_entries')) r['id']: r['logged_at']};
    expect(logged, {'e1': 10000, 'e2': 10000, 'e3': 20000});
  });

  test("upgrading fills the library metadata and leaves the lifter's notes and side alone",
      () async {
    // As a v3 install has them, with the lifter's own setup on both.
    final v3Exercises = <String, Map<String, Object?>>{
      'seed-back-squat': {
        'id': 'seed-back-squat', 'name': 'Back Squat', 'muscle_group': 'Legs',
        'equipment_type': 'Barbell', 'machine_photo_url': 'photos/rack.jpg',
        'notes': 'Belt on', 'is_unilateral': 0, 'weaker_side': null,
        'instructions': '["Brace","Squat"]', 'demo_images': '["S/0.jpg","S/1.jpg"]',
      },
      'fedb-Lunge': {
        'id': 'fedb-Lunge', 'name': 'Dumbbell Lunge', 'muscle_group': 'Legs',
        'equipment_type': 'Dumbbell', 'machine_photo_url': null, 'notes': 'Short steps',
        'is_unilateral': 1, 'weaker_side': 'left', 'instructions': '["Step","Return"]',
        'demo_images': '["L/0.jpg","L/1.jpg"]',
      },
    };
    final h = await open(
      await legacyFile('v3.db', 3, schemaV3, (db) async {
        for (final row in v3Exercises.values) {
          await db.insert('exercises', row);
        }
      }),
      library: LibrarySeed.parse(_libraryV4),
    );
    final rows = {for (final r in await h.db.query('exercises')) r['id'] as String: r};
    const v4Defaults = {'is_custom': 0, 'archived_at': null, 'weight_step_kg': null};
    expect(rows['seed-back-squat'], {
      ...v3Exercises['seed-back-squat']!,
      ...v4Defaults,
      'level': 'beginner',
      'mechanic': 'compound',
      'category': 'strength',
    });
    expect(rows['fedb-Lunge'], {
      ...v3Exercises['fedb-Lunge']!,
      ...v4Defaults,
      'level': 'intermediate',
      'mechanic': 'compound',
      'category': 'strength',
    });
    expect(rows['fedb-Dead_Bug'], containsPair('level', 'beginner'),
        reason: 'a row the install lacked is added with its metadata');
  });

  /// The ways a database reaches the latest version, each with an exercise
  /// `x`, a routine `r` and a session `s` to hang rows off.
  Future<Map<String, Database>> everyOrigin() async {
    Future<void> parents(Database db) async {
      await db.insert('exercises',
          {'id': 'x', 'name': 'Squat', 'muscle_group': 'Legs', 'equipment_type': 'Barbell'});
      await db.insert('routines', {'id': 'r', 'name': 'Legs', 'created_at': 0});
      await db.insert('workout_sessions', {'id': 's', 'date': 0, 'duration_seconds': 0});
    }

    final f = await fresh();
    await parents(f.db);
    return {
      'fresh': f.db,
      'v1 → latest': (await fromV1(parents)).db,
      'v3 → latest': (await fromV3(parents)).db,
      'v4 → latest': (await fromV4(parents)).db,
    };
  }

  test('v4 CHECKs reject bad values on every install', () async {
    for (final MapEntry(key: origin, value: db) in (await everyOrigin()).entries) {
      final valid = <String, Map<String, Object?>>{
        'routine_exercises': {
          'routine_id': 'r', 'exercise_id': 'x', 'target_sets': 3, 'target_reps': 8,
          'target_weight': 60, 'order_in_routine': 0, 'target_reps_max': 12, 'target_rpe': 8,
          'progression': 'top_set', 'warmup_sets': 10, 'set_rest_seconds': '[null,180]',
          'next_rest_seconds': 900,
        },
        'set_entries': {
          'session_id': 's', 'exercise_id': 'x', 'actual_reps': 5, 'actual_weight': 60,
          'set_number': 1, 'set_type': 'failure', 'effort': 'hard', 'occurrence': 1,
          'logged_at': 1,
        },
        'routines': {'name': 'Push', 'created_at': 0, 'position': 0, 'program_day': 0},
        'exercises': {
          'name': 'Row', 'muscle_group': 'Back', 'equipment_type': 'Cable', 'level': 'expert',
          'mechanic': 'compound', 'is_custom': 1, 'weight_step_kg': 1.25,
        },
        'programs': {'template_id': 't', 'name': 'Starter', 'started_at': 10, 'archived_at': 10},
        'workout_sessions': {'date': 0, 'duration_seconds': 0, 'paused_seconds': 5},
      };
      var n = 0;
      Future<void> insert(String table, Map<String, Object?> change) =>
          db.insert(table, {'id': '$origin-${n++}', ...valid[table]!, ...change});

      for (final table in valid.keys) {
        await insert(table, const {}); // The valid rows are accepted.
      }
      final rejected = <(String, Map<String, Object?>)>[
        ('set_entries', {'set_type': 'bogus'}),
        ('set_entries', {'effort': 'meh'}),
        ('set_entries', {'occurrence': -1}),
        ('routine_exercises', {'progression': 'foo'}),
        ('routine_exercises', {'target_reps': 8, 'target_reps_max': 6}),
        ('routine_exercises', {'target_rpe': 4}),
        ('routine_exercises', {'next_rest_seconds': 901}),
        ('routine_exercises', {'warmup_sets': 11}),
        ('routines', {'position': -1}),
        ('routines', {'program_day': -1}),
        ('exercises', {'level': 'pro'}),
        ('exercises', {'mechanic': 'both'}),
        ('exercises', {'is_custom': 2}),
        ('exercises', {'weight_step_kg': 0}),
        ('programs', {'template_id': ''}),
        ('programs', {'name': '  '}),
        ('programs', {'archived_at': 9}),
        ('workout_sessions', {'paused_seconds': -1}),
      ];
      for (final (table, change) in rejected) {
        await expectLater(insert(table, change), _rejectedByCheck(),
            reason: '$origin: $table $change');
      }
    }
  });

  test('deleting a program keeps its routines, with program_id set to NULL', () async {
    for (final MapEntry(key: origin, value: db) in (await everyOrigin()).entries) {
      await db.insert('programs',
          {'id': 'p', 'template_id': 'b1', 'name': 'Starter', 'started_at': 0});
      await db.update('routines', {'program_id': 'p', 'program_day': 1},
          where: 'id = ?', whereArgs: ['r']);
      await db.delete('programs', where: 'id = ?', whereArgs: ['p']);
      final r = (await db.query('routines', where: 'id = ?', whereArgs: ['r'])).single;
      expect(r['program_id'], isNull, reason: origin);
      expect(r['name'], 'Legs', reason: origin);
    }
  });

  test('a v4 database keeps the value of every column of every table', () async {
    final path = await legacyFile('v4.db', 4, schemaV4, (db) async {
      for (final MapEntry(key: table, value: row) in _v4Rows.entries) {
        await db.insert(table, row);
      }
      // The fixture really covers every v4 column.
      for (final table in _v4Rows.keys) {
        final columns = [
          for (final c in await db.rawQuery('PRAGMA table_info($table)')) c['name'] as String,
        ];
        expect(_v4Rows[table]!.keys, unorderedEquals(columns), reason: table);
      }
    });
    final h = await open(path);
    expect(await h.db.getVersion(), DatabaseHelper.schemaVersion);
    for (final MapEntry(key: table, value: row) in _v4Rows.entries) {
      final stored = await h.db.query(table);
      expect(stored, hasLength(1), reason: table);
      for (final MapEntry(:key, :value) in row.entries) {
        expect(stored.single[key], value, reason: '$table.$key');
      }
    }
    // The v5 columns start empty: nothing was imported or grouped.
    final session = (await h.db.query('workout_sessions')).single;
    for (final c in ['import_source', 'import_key', 'import_batch', 'notes']) {
      expect(session[c], isNull, reason: c);
    }
    expect((await h.db.query('set_entries')).single['superset_group'], isNull);
    expect((await h.db.query('routine_exercises')).single['superset_group'], isNull);
    expect(await h.db.query('exercise_aliases'), isEmpty);
    expect(await h.db.query('import_batches'), isEmpty);
    expect(await h.db.rawQuery('PRAGMA foreign_key_check'), isEmpty);
  });

  test('v5: an import key is unique per source, and the CHECKs hold on every install', () async {
    for (final MapEntry(key: origin, value: db) in (await everyOrigin()).entries) {
      await db.insert('import_batches', {'id': 'b', 'source': 'strong', 'imported_at': 1});
      var n = 0;
      Future<void> session(Map<String, Object?> values) => db.insert(
          'workout_sessions', {'id': '$origin-${n++}', 'date': 0, 'duration_seconds': 0, ...values});

      final key = {'import_source': 'strong', 'import_key': 'strong:2024-01-15T07:05:12|Push'};
      await session({...key, 'import_batch': 'b', 'notes': 'Felt good'});
      await expectLater(session(key), throwsA(isA<DatabaseException>()
          .having((e) => e.toString(), 'message', contains('UNIQUE constraint failed'))),
          reason: '$origin: the same workout twice from one source');
      await session({...key, 'import_source': 'hevy'}); // another source's key
      for (var i = 0; i < 3; i++) {
        await session({'import_source': 'strong'}); // no key: never a duplicate
        await session(const {}); // logged here
      }

      final rejected = <(String, Map<String, Object?>)>[
        ('workout_sessions', {'import_key': 'k'}),
        ('workout_sessions', {'import_batch': 'b'}),
        ('workout_sessions', {'import_source': ''}),
        ('set_entries', {'superset_group': -1}),
        ('routine_exercises', {'superset_group': -1}),
        ('import_batches', {'source': ''}),
        ('exercise_aliases', {'external_name': '  '}),
        ('exercise_aliases', {'source': ''}),
      ];
      final valid = <String, Map<String, Object?>>{
        'workout_sessions': {'date': 0, 'duration_seconds': 0},
        'set_entries': {
          'session_id': 's', 'exercise_id': 'x', 'actual_reps': 5, 'actual_weight': 60,
          'set_number': 1, 'superset_group': 0,
        },
        'routine_exercises': {
          'routine_id': 'r', 'exercise_id': 'x', 'target_sets': 3, 'target_reps': 8,
          'target_weight': 60, 'order_in_routine': 0, 'superset_group': 2,
        },
        'import_batches': {'source': 'hevy', 'imported_at': 1},
        'exercise_aliases': {'source': 'hevy', 'external_name': 'Squat', 'exercise_id': 'x'},
      };
      Map<String, Object?> withId(String table, Map<String, Object?> row) =>
          table == 'exercise_aliases' ? row : {'id': '$origin-${n++}', ...row};
      for (final MapEntry(key: table, value: row) in valid.entries) {
        await db.insert(table, withId(table, row)); // The valid rows are accepted.
      }
      for (final (table, change) in rejected) {
        await expectLater(db.insert(table, withId(table, {...valid[table]!, ...change})),
            _rejectedByCheck(),
            reason: '$origin: $table $change');
      }
    }
  });

  test('v5: aliases ignore case, and go with their exercise', () async {
    for (final MapEntry(key: origin, value: db) in (await everyOrigin()).entries) {
      await db.insert('exercise_aliases',
          {'source': 'strong', 'external_name': 'Squat (Barbell)', 'exercise_id': 'x'});
      await expectLater(
        db.insert('exercise_aliases',
            {'source': 'strong', 'external_name': 'SQUAT (barbell)', 'exercise_id': 'x'}),
        throwsA(isA<DatabaseException>()),
        reason: '$origin: one alias per name, whatever its case',
      );
      final found = await db.query('exercise_aliases',
          where: 'source = ? AND external_name = ?', whereArgs: ['strong', 'squat (BARBELL)']);
      expect(found.single['exercise_id'], 'x', reason: origin);

      await db.delete('workout_sessions', where: 'id = ?', whereArgs: ['s']);
      await db.delete('exercises', where: 'id = ?', whereArgs: ['x']);
      expect(await db.query('exercise_aliases'), isEmpty, reason: '$origin: cascades');
    }
  });

  test("v5: deleting an import batch removes its workouts and their sets, and nothing else",
      () async {
    for (final MapEntry(key: origin, value: db) in (await everyOrigin()).entries) {
      await db.insert('import_batches', {'id': 'b', 'source': 'hevy', 'imported_at': 1});
      await db.insert('workout_sessions', {
        'id': 'imported', 'date': 0, 'duration_seconds': 0, 'import_source': 'hevy',
        'import_key': 'k', 'import_batch': 'b',
      });
      for (final session in ['imported', 's']) {
        await db.insert('set_entries', {
          'id': '$session-set', 'session_id': session, 'exercise_id': 'x', 'actual_reps': 5,
          'actual_weight': 60, 'set_number': 1,
        });
      }
      await db.delete('import_batches', where: 'id = ?', whereArgs: ['b']);
      expect([for (final r in await db.query('workout_sessions')) r['id']], ['s'],
          reason: origin);
      expect([for (final r in await db.query('set_entries')) r['id']], ['s-set'],
          reason: origin);
    }
  });
}

/// A v4 row in every table, with a value in every column (none left at its
/// default), keyed by table.
final _v4Rows = <String, Map<String, Object?>>{
  'exercises': {
    ..._v3Rows['exercises']!,
    'level': 'expert',
    'mechanic': 'compound',
    'category': 'strength',
    'is_custom': 1,
    'archived_at': 9000,
    'weight_step_kg': 1.25,
  },
  'programs': {
    'id': 'p', 'template_id': 'starter-ppl', 'name': 'PPL', 'started_at': 4500,
    'archived_at': 4600,
  },
  'routines': {..._v3Rows['routines']!, 'position': 3, 'program_id': 'p', 'program_day': 1},
  'routine_exercises': {
    ..._v3Rows['routine_exercises']!,
    'target_reps_max': 12,
    'target_rpe': 8.5,
    'progression': 'double',
    'warmup_sets': 2,
    'set_rest_seconds': '[null,180,120,null]',
    'next_rest_seconds': 0,
  },
  'workout_sessions': {
    ..._v3Rows['workout_sessions']!,
    'name': 'Push',
    'paused_at': 30000,
    'paused_seconds': 12,
    'last_active_at': 70000,
    'deleted_at': 80000,
  },
  'set_entries': {
    ..._v3Rows['set_entries']!,
    'set_type': 'failure',
    'effort': 'hard',
    'logged_at': 15000,
    'occurrence': 1,
  },
  'goals': _v3Rows['goals']!,
  'user_profile': _v3Rows['user_profile']!,
  'users': _v3Rows['users']!,
};
