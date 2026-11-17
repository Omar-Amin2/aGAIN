import 'dart:io';
import 'dart:math';

import 'package:clock/clock.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:workout_tracker/db/database_helper.dart';
import 'package:workout_tracker/db/library_seed.dart';
import 'package:workout_tracker/db/repositories/exercise_repository.dart';
import 'package:workout_tracker/db/repositories/goal_repository.dart';
import 'package:workout_tracker/db/repositories/profile_repository.dart';
import 'package:workout_tracker/db/repositories/routine_repository.dart';
import 'package:workout_tracker/db/repositories/session_repository.dart';
import 'package:workout_tracker/db/schema.dart';
import 'package:workout_tracker/db/sync_triggers.dart';
import 'package:workout_tracker/models/exercise.dart';
import 'package:workout_tracker/models/goal.dart';
import 'package:workout_tracker/models/routine.dart';
import 'package:workout_tracker/models/set_type.dart';
import 'package:workout_tracker/models/user_profile.dart';
import 'package:workout_tracker/models/workout_session.dart';

import 'fixtures/schema_v3.dart';
import 'fixtures/schema_v4.dart';
import 'fixtures/schema_v5.dart';
import 'fixtures/schema_v6.dart';
import 'fixtures/schema_v7.dart';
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

/// The foreign key v1 declared on `routine_exercises.exercise_id` and
/// `set_entries.exercise_id` (no `ON DELETE`), and what v6's rebuild of
/// those tables gives every install.
const _v1ExerciseKey = 'exercise_id -> exercises(id) on update NO ACTION on delete NO ACTION match NONE';
const _restrictedExerciseKey =
    'exercise_id -> exercises(id) on update NO ACTION on delete RESTRICT match NONE';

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
  Future<DatabaseHelper> fromV5([Future<void> Function(Database db)? fill]) async =>
      open(await legacyFile('v5.db', 5, schemaV5, fill));

  /// Rows written into [path] with foreign keys off, as on a phone that
  /// once ran without them: what a rebuild must leave out, not abort on.
  Future<void> writeUnchecked(String path, Future<void> Function(Database db) write) async {
    final db = await databaseFactoryFfi.openDatabase(path,
        options: OpenDatabaseOptions(singleInstance: false));
    await write(db);
    await db.close();
  }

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

  test('a v1 install gains the goals and user_profile tables, ready to use', () async {
    final h = await fromV1((db) => db.insert('exercises',
        {'id': 'x', 'name': 'Squat', 'muscle_group': 'Legs', 'equipment_type': 'Barbell'}));
    final tables = {
      for (final r in await h.db.rawQuery("SELECT name FROM sqlite_master WHERE type = 'table'"))
        r['name'],
    };
    expect(tables, containsAll(['goals', 'user_profile', 'programs']));
    expect(tables, isNot(contains('users')), reason: "v4's repair made it; v7 dropped it");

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

    test('v5 → latest: the same, the two rebuilt tables included', () async {
      final migrated = await fromV5();
      final f = await fresh();
      expect(await describeSchema(migrated.db), await describeSchema(f.db));
      expect(await storedSql(migrated.db), await storedSql(f.db));
      expect(migrated.upgradeReport, isA<UpgradeReport>()
          .having((r) => (r.from, r.to, r.isClean), 'from, to, clean', (5, Schema.version, true)));
      expect(f.upgradeReport, isNull, reason: 'created, not upgraded');
    });

    test("v1 → latest: the same; the rebuild gave v1's two exercise foreign keys RESTRICT",
        () async {
      final v1 = await legacyFile('v1.db', 1, _v1);
      final before = await databaseFactoryFfi.openDatabase(v1,
          options: OpenDatabaseOptions(singleInstance: false));
      for (final table in ['routine_exercises', 'set_entries']) {
        expect([
          for (final f in await before.rawQuery('PRAGMA foreign_key_list($table)'))
            '${f['from']} -> ${f['table']}(${f['to']}) on update ${f['on_update']} '
                'on delete ${f['on_delete']} match ${f['match']}',
        ], contains(_v1ExerciseKey), reason: table);
      }
      await before.close();

      final migrated = await describeSchema((await open(v1)).db);
      expect(migrated, await describeSchema((await fresh()).db));
      for (final table in ['routine_exercises', 'set_entries']) {
        expect((migrated[table]! as Map)['foreignKeys'], contains(_restrictedExerciseKey),
            reason: table);
      }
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
              if (RegExp(r'^ALTER TABLE \w+ ADD COLUMN ').hasMatch(s)) normalizeSql(s),
          ];
      for (var v = 2; v <= Schema.version; v++) {
        expect(alters(DatabaseHelper.migrations[v]!),
            unorderedEquals(Schema.addedColumns(v).map(normalizeSql)),
            reason: 'v$v');
      }
      expect(DatabaseHelper.migrations.keys, [2, 3, 4, 5, 6, 7, 8, 9]);
      expect(DatabaseHelper.schemaVersion, 9);
      // v8's one new column comes with its table's rebuild.
      expect(Schema.addedColumns(8), isEmpty);
      // v9 adds one new table, whose columns come with it.
      expect(Schema.addedColumns(9), isEmpty);
      // v7 adds the sync version to every synced table and the workout's
      // writer, and drops the old accounts.
      expect(Schema.addedColumns(7).map(normalizeSql), [
        for (final t in ['exercises', 'programs', 'routines', 'workout_sessions'])
          'ALTER TABLE $t ADD COLUMN updated_at INTEGER NOT NULL DEFAULT 0',
        'ALTER TABLE workout_sessions ADD COLUMN device_id TEXT',
        for (final t in ['set_entries', 'goals', 'user_profile', 'body_measurements'])
          'ALTER TABLE $t ADD COLUMN updated_at INTEGER NOT NULL DEFAULT 0',
      ]);
      expect(Schema.droppedTables(7), ['DROP TABLE IF EXISTS users']);
      expect(Schema.rebuiltAt(7), isEmpty);
      // The tables v6 rebuilds get their new columns from the rebuild.
      expect(Schema.addedColumns(6).where((s) => !s.startsWith('ALTER TABLE exercises ')), isEmpty);
      expect(Schema.rebuiltAt(6).map((t) => t.name), ['routine_exercises', 'set_entries']);
    });

    test('a rebuild changes only what SQLite cannot change in place, and only on leaf tables',
        () {
      final referenced = {
        for (final t in Schema.tables)
          for (final c in t.columns)
            if (Schema.references.firstMatch(c.sql) case final m?) m[1]!,
      };
      for (final t in Schema.tables) {
        for (final v in t.rebuilds) {
          expect(v, greaterThan(t.since), reason: '${t.name} is created at v${t.since}');
          expect(v, lessThanOrEqualTo(Schema.version), reason: t.name);
        }
        if (t.rebuilds.isNotEmpty) {
          // Dropping a referenced table inside the upgrade transaction would
          // cascade into (or be refused by) its children.
          expect(referenced, isNot(contains(t.name)), reason: '${t.name} is referenced');
        }
        for (final c in t.columns) {
          for (final v in c.sqlBefore.keys) {
            expect(t.rebuilds, contains(v), reason: '${t.name}.${c.name} changes at v$v');
          }
        }
        for (final check in t.checks) {
          if (check.since > t.since) {
            expect(t.rebuilds, contains(check.since), reason: '${t.name}: ${check.sql}');
          }
        }
      }
      // The parents keep their tables: Dart holds the rules v1 never gave them.
      expect(referenced, containsAll(['exercises', 'routines', 'workout_sessions']));
      for (final c in Schema.dartChecks) {
        final column = Schema.tables
            .firstWhere((t) => t.name == c.table)
            .columns
            .firstWhere((col) => col.name == c.column);
        expect(column.sql, contains(c.check), reason: 'fresh installs have ${c.table}.${c.check}');
      }
    });

    test('the rebuild copies the columns the registry lists, with their rowids', () {
      final sql = Schema.rebuilds(6).map(normalizeSql).toList();
      final copy = sql.firstWhere((s) => s.startsWith('INSERT OR IGNORE INTO set_entries__v6'));
      final v5 = [for (final c in Schema.tables.firstWhere((t) => t.name == 'set_entries').columnsAt(5)) c.name];
      expect(copy, startsWith('INSERT OR IGNORE INTO set_entries__v6 (rowid, ${v5.join(', ')}) '
          'SELECT rowid, ${v5.join(', ')} FROM set_entries WHERE '));
      expect(copy, endsWith(' ORDER BY rowid'));
      expect(sql.sublist(sql.indexOf(copy) + 1, sql.indexOf(copy) + 3),
          ['DROP TABLE set_entries', 'ALTER TABLE set_entries__v6 RENAME TO set_entries']);
    });

    test('columns added after their table follow the ADD COLUMN rules', () {
      for (final t in Schema.tables) {
        for (final c in t.columns) {
          expect(c.since, lessThanOrEqualTo(Schema.version), reason: '${t.name}.${c.name}');
          // Added by a rebuild, the column is created with its table.
          if (c.since <= t.since || t.rebuilds.contains(c.since)) continue;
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
        ...DatabaseHelper.schema,
        for (final v in DatabaseHelper.migrations.keys) ...DatabaseHelper.migrations[v]!,
        for (final c in Schema.dartChecks) c.repairSql,
        // Sync (v7): the triggers are in the schema and migrations above.
        SyncTracking.pauseSql,
        SyncTracking.resumeSql,
        SyncTracking.resetSql,
      ];
      expect(statements.where((s) => s.startsWith('CREATE TRIGGER')), isNotEmpty);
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
      // Statement for statement: the rebuild's changed columns and table
      // CHECKs keep their v5 SQL there.
      expect(Schema.create(5).map(normalizeSql), schemaV5.map(normalizeSql));
    });

    test('schema v6 is frozen: fresh installs and the v5 → v6 upgrade stay as shipped',
        () async {
      Future<Database> build(List<String> statements) async {
        final db = await databaseFactoryFfi.openDatabase(inMemoryDatabasePath,
            options: OpenDatabaseOptions(
                singleInstance: false,
                version: 6,
                onCreate: (db, _) async {
                  for (final s in statements) {
                    await db.execute(s);
                  }
                }));
        addTearDown(db.close);
        return db;
      }

      final frozen = await build(schemaV6);
      final generated = await build(Schema.create(6));
      expect(await storedSql(generated), await storedSql(frozen));
      expect(await describeSchema(generated), await describeSchema(frozen));
      expect(Schema.create(6).map(normalizeSql), schemaV6.map(normalizeSql));
      expect(DatabaseHelper.migrations[6]!.map(normalizeSql), migrationV6.map(normalizeSql));
    });
  });

  test('v1 → latest lacks exactly the CHECKs Dart enforces (Schema.dartChecks)', () async {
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
    // v6 rebuilt routine_exercises and set_entries, which closed their gaps.
    // The three parents can't be rebuilt in the upgrade transaction, so
    // Dart holds these (decisions.md, P1 and P8). This list must only shrink.
    expect(missing, {
      'exercises': {'CHECK (length(trim(name)) > 0)'},
      'routines': {'CHECK (length(trim(name)) > 0)'},
      'workout_sessions': {'CHECK (duration_seconds >= 0)'},
    });
    expect(missing, {
      for (final c in Schema.dartChecks) c.table: {c.check},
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
      if (table == 'users') continue; // dropped by v7, its names kept first (legacy_auth_migration_test)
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
    final v4Defaults = {
      'is_custom': 0, 'archived_at': null, 'weight_step_kg': null,
      // v6's, until the library brings muscles and tracking.
      'tracking': 'weightReps', 'bodyweight_factor': 0.0, 'load_count': 1,
      'primary_muscles': null, 'secondary_muscles': null, 'unit_override': null,
      // v7: the lifter's notes make each a change to upload.
      'updated_at': greaterThan(0),
    };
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

  test('with the bundled asset, a v3 or v5 phone ends up with the library a fresh install has',
      () async {
    // What the app does on launch (DatabaseHelper.instance): open, which
    // upgrades and, from before v4, applies the library; then refresh,
    // which applies an asset newer than the one the prefs record.
    final asset = LibrarySeed.parse(File(LibrarySeed.asset).readAsStringSync());
    Future<Map<String, Map<String, Object?>>> launch(String path, {int? appliedAsset}) async {
      SharedPreferences.setMockInitialValues({LibrarySeed.versionKey: ?appliedAsset});
      final h = await open(path, library: asset);
      final upgrade = h.upgradeReport;
      await asset.refresh(h.db, await SharedPreferences.getInstance(),
          alreadyApplied: upgrade == null || upgrade.from < 4);
      return {
        for (final r in await h.db.query('exercises', where: 'is_custom = 0'))
          r['id'] as String: {
            for (final c in ['level', 'mechanic', 'category', 'tracking', 'bodyweight_factor',
              'load_count', 'primary_muscles', 'secondary_muscles', 'unit_override'])
              c: r[c],
          },
      };
    }

    final fresh = await launch(p.join(dir.path, 'fresh.db'));
    expect(fresh, hasLength(greaterThan(800)));
    expect(fresh['fedb-Pushups'], containsPair('bodyweight_factor', 0.65));
    expect(fresh['seed-bicep-curl'], containsPair('primary_muscles', '["biceps"]'));
    expect(fresh['fedb-Plank'], containsPair('tracking', 'duration'));

    // The library rows each older build had, with only its columns: a v3
    // phone's without metadata, a v5 phone's with v4's (asset 1 applied).
    // Not the app's own (`again-`): they came with asset 3.
    final rows = await (await open(p.join(dir.path, 'source.db'), library: asset))
        .db
        .query('exercises', where: "is_custom = 0 AND id NOT LIKE 'again-%'");
    Future<void> Function(Database) libraryOf() => (db) async {
          final columns = {
            for (final c in await db.rawQuery('PRAGMA table_info(exercises)')) c['name'] as String,
          };
          final batch = db.batch();
          for (final r in rows) {
            batch.insert('exercises', {
              for (final MapEntry(:key, :value) in r.entries)
                if (columns.contains(key)) key: value,
            });
          }
          await batch.commit(noResult: true);
        };
    final v3 = await launch(await legacyFile('v3-library.db', 3, schemaV3, libraryOf()));
    final v5 = await launch(await legacyFile('v5-library.db', 5, schemaV5, libraryOf()),
        appliedAsset: 1);
    for (final (origin, library) in [('v3', v3), ('v5', v5)]) {
      expect(library.keys.toSet(), fresh.keys.toSet(), reason: origin);
      for (final MapEntry(key: id, value: columns) in fresh.entries) {
        expect(library[id], columns, reason: '$origin: $id');
      }
    }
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
      'v5 → latest': (await fromV5(parents)).db,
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
      if (table == 'users') continue; // dropped by v7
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

  group('v6', () {
    test('a v5 database keeps the value of every column of every table, and its row order',
        () async {
      final path = await legacyFile('v5.db', 5, schemaV5, (db) async {
        for (final MapEntry(key: table, value: row) in _v5Rows.entries) {
          await db.insert(table, row);
        }
        for (final table in _v5Rows.keys) {
          final columns = [
            for (final c in await db.rawQuery('PRAGMA table_info($table)')) c['name'] as String,
          ];
          expect(_v5Rows[table]!.keys, unorderedEquals(columns), reason: table);
        }
      });
      final h = await open(path);
      expect(await h.db.getVersion(), DatabaseHelper.schemaVersion);
      expect(h.upgradeReport!.isClean, isTrue);
      for (final MapEntry(key: table, value: row) in _v5Rows.entries) {
        if (table == 'users') continue; // dropped by v7
        final stored = await h.db.query(table);
        expect(stored, hasLength(1), reason: table);
        for (final MapEntry(:key, :value) in row.entries) {
          expect(stored.single[key], value, reason: '$table.$key');
        }
      }
      // The v6 columns start at their defaults.
      final exercise = (await h.db.query('exercises')).single;
      expect(
        [for (final c in ['tracking', 'bodyweight_factor', 'load_count', 'primary_muscles',
            'secondary_muscles', 'unit_override']) exercise[c]],
        ['weightReps', 0.0, 1, null, null, null],
      );
      final set = (await h.db.query('set_entries')).single;
      expect((set['duration_seconds'], set['distance_m']), (null, null));
      final item = (await h.db.query('routine_exercises')).single;
      expect([for (final c in ['target_duration_seconds', 'target_distance_m', 'set_plan',
          'training_max_kg']) item[c]], [null, null, null, null]);
      expect(await h.db.rawQuery('PRAGMA foreign_key_check'), isEmpty);
      // And the app reads them back through the models.
      expect((await RoutineRepository(h.db).getItems('r')).single.supersetGroup, 1);
      expect((await SessionRepository(h.db).getAllSets()).single.actualReps, 7);
    });

    test('the rebuild keeps every set and routine item, in order, and no cascade fires',
        () async {
      // A phone with history: sets logged across workouts out of id order,
      // some deleted since (gaps in rowid), and routines with their items.
      final random = Random(6);
      String id() => List.generate(12, (_) => random.nextInt(36).toRadixString(36)).join();
      final before = <String, List<Map<String, Object?>>>{};
      final path = await legacyFile('v5.db', 5, schemaV5, (db) async {
        await db.insert('exercises',
            {'id': 'x', 'name': 'Squat', 'muscle_group': 'Legs', 'equipment_type': 'Barbell'});
        await db.insert('exercises',
            {'id': 'y', 'name': 'Row', 'muscle_group': 'Back', 'equipment_type': 'Cable'});
        final sessions = [for (var i = 0; i < 60; i++) id()];
        final routines = [for (var i = 0; i < 30; i++) id()];
        for (final (i, r) in routines.indexed) {
          await db.insert('routines', {'id': r, 'name': 'Routine $i', 'created_at': i});
        }
        for (final (i, s) in sessions.indexed) {
          await db.insert('workout_sessions', {
            'id': s, 'date': i * 1000, 'duration_seconds': 60, 'finished_at': i * 1000 + 60000,
            'routine_id': routines[i % routines.length],
          });
        }
        final batch = db.batch();
        for (var i = 0; i < 3000; i++) {
          batch.insert('set_entries', {
            'id': id(), 'session_id': sessions[random.nextInt(sessions.length)],
            'exercise_id': random.nextBool() ? 'x' : 'y', 'actual_reps': 1 + random.nextInt(20),
            'actual_weight': random.nextInt(400) / 2, 'set_number': 1 + random.nextInt(8),
            'rpe': random.nextBool() ? null : 6 + random.nextInt(9) / 2,
            'side': random.nextInt(4) == 0 ? 'left' : null, 'logged_at': i,
            'set_type': SetType.values[random.nextInt(SetType.values.length)].name,
            'occurrence': random.nextInt(2), 'superset_group': random.nextInt(3) == 0 ? 1 : null,
          });
        }
        for (var i = 0; i < 400; i++) {
          batch.insert('routine_exercises', {
            'id': id(), 'routine_id': routines[random.nextInt(routines.length)],
            'exercise_id': random.nextBool() ? 'x' : 'y', 'target_sets': 1 + random.nextInt(5),
            'target_reps': 1 + random.nextInt(15), 'target_weight': random.nextInt(200) / 2,
            'order_in_routine': i, 'rest_seconds': 15 * random.nextInt(61),
            'set_rest_seconds': random.nextBool() ? '[null,120]' : null,
          });
        }
        await batch.commit(noResult: true);
        await db.rawDelete('DELETE FROM set_entries WHERE rowid % 7 = 3');
        await db.rawDelete('DELETE FROM routine_exercises WHERE rowid % 9 = 4');
        for (final t in Schema.tables.where((t) => t.since <= 5)) {
          before[t.name] = await db.rawQuery('SELECT rowid AS rowid_, * FROM ${t.name} ORDER BY rowid');
        }
      });
      expect(before['set_entries'], hasLength(greaterThan(2500)));

      final h = await open(path);
      expect(h.upgradeReport!.skippedRows, isEmpty);
      for (final MapEntry(key: table, value: rows) in before.entries) {
        final after = await h.db.rawQuery('SELECT rowid AS rowid_, * FROM $table ORDER BY rowid');
        expect(after, hasLength(rows.length), reason: table);
        for (final (i, row) in rows.indexed) {
          for (final MapEntry(:key, :value) in row.entries) {
            expect(after[i][key], value, reason: '$table row $i ($key): same rowid, same values');
          }
        }
      }
    });

    test('rows a rebuilt table refuses are left out and counted; the rest keep their order',
        () async {
      final v1 = await legacyFile('v1.db', 1, _v1, (db) async {
        await db.insert('exercises',
            {'id': 'x', 'name': 'Squat', 'muscle_group': 'Legs', 'equipment_type': 'Barbell'});
        await db.insert('routines', {'id': 'r', 'name': 'Legs', 'created_at': 0});
        await db.insert('workout_sessions', {'id': 's', 'date': 0, 'duration_seconds': 60});
        Map<String, Object?> set(String id, [Map<String, Object?> change = const {}]) => {
              'id': id, 'session_id': 's', 'exercise_id': 'x', 'actual_reps': 5,
              'actual_weight': 100, 'rpe': 8, 'set_number': 1, ...change,
            };
        Map<String, Object?> item(String id, [Map<String, Object?> change = const {}]) => {
              'id': id, 'routine_id': 'r', 'exercise_id': 'x', 'target_sets': 3,
              'target_reps': 5, 'target_weight': 100, 'order_in_routine': 0, ...change,
            };
        // v1 had no CHECKs on these columns.
        for (final row in [
          set('ok-1'),
          set('no-reps', {'actual_reps': 0}),
          set('negative-reps', {'actual_reps': -2}),
          set('ok-2', {'rpe': null}),
          set('negative-weight', {'actual_weight': -1}),
          set('rpe-11', {'rpe': 11}),
          set('set-0', {'set_number': 0}),
          set('ok-3', {'actual_weight': 0}),
        ]) {
          await db.insert('set_entries', row);
        }
        for (final row in [
          item('ok-1'),
          item('no-sets', {'target_sets': 0}),
          item('no-reps', {'target_reps': 0}),
          item('ok-2', {'order_in_routine': 1}),
          item('negative-weight', {'target_weight': -5}),
          item('negative-order', {'order_in_routine': -1}),
        ]) {
          await db.insert('routine_exercises', row);
        }
      });
      // And two that point nowhere.
      await writeUnchecked(v1, (db) async {
        await db.insert('set_entries', {
          'id': 'orphan', 'session_id': 'gone', 'exercise_id': 'x', 'actual_reps': 5,
          'actual_weight': 100, 'set_number': 1,
        });
        await db.insert('routine_exercises', {
          'id': 'orphan', 'routine_id': 'r', 'exercise_id': 'gone', 'target_sets': 3,
          'target_reps': 5, 'target_weight': 100, 'order_in_routine': 2,
        });
      });

      final h = await open(v1);
      expect(h.upgradeReport!.skippedRows, {'set_entries': 6, 'routine_exercises': 5});
      expect([for (final r in await h.db.query('set_entries', orderBy: 'rowid')) r['id']],
          ['ok-1', 'ok-2', 'ok-3']);
      expect([for (final r in await h.db.query('routine_exercises', orderBy: 'rowid')) r['id']],
          ['ok-1', 'ok-2']);
      expect(await h.db.rawQuery('PRAGMA foreign_key_check'), isEmpty);
      expect((await h.db.query('workout_sessions')).single['id'], 's', reason: 'parents stay');
    });

    test('why the parents keep their tables: in the upgrade transaction a DROP cascades',
        () async {
      final h = await fresh();
      await h.db.insert('workout_sessions', {'id': 's', 'date': 0});
      await h.db.insert('set_entries', {
        'id': 'e', 'session_id': 's', 'exercise_id': 'seed-back-squat', 'actual_reps': 5,
        'actual_weight': 100, 'set_number': 1,
      });
      // sqflite runs onUpgrade in a transaction, like this one.
      await expectLater(h.db.transaction((txn) async {
        await txn.execute('PRAGMA foreign_keys = OFF');
        expect((await txn.rawQuery('PRAGMA foreign_keys')).single.values.single, 1,
            reason: 'switching foreign keys off inside a transaction does nothing');
        await expectLater(txn.execute('DROP TABLE exercises'), throwsA(isA<DatabaseException>()),
            reason: 'RESTRICT refuses to drop a parent in use');
        await txn.execute('CREATE TABLE workout_sessions__copy AS SELECT * FROM workout_sessions');
        await txn.execute('DROP TABLE workout_sessions');
        expect(await txn.query('set_entries'), isEmpty,
            reason: "and CASCADE lets the DROP's implicit DELETE take the sets with it");
        throw StateError('roll back');
      }), throwsStateError);
      expect(await h.db.query('set_entries'), hasLength(1));
    });

    test('foreign keys and cascades work after the rebuild on every install', () async {
      for (final MapEntry(key: origin, value: db) in (await everyOrigin()).entries) {
        expect((await db.rawQuery('PRAGMA foreign_keys')).single.values.single, 1, reason: origin);
        await db.insert('workout_sessions', {'id': 's2', 'date': 0, 'duration_seconds': 0});
        for (final (id, session) in [('a', 's'), ('b', 's'), ('c', 's2')]) {
          await db.insert('set_entries', {
            'id': id, 'session_id': session, 'exercise_id': 'x', 'actual_reps': 5,
            'actual_weight': 60, 'set_number': 1,
          });
        }
        await db.insert('routines', {'id': 'r2', 'name': 'Push', 'created_at': 1});
        for (final (id, routine) in [('i1', 'r'), ('i2', 'r2')]) {
          await db.insert('routine_exercises', {
            'id': id, 'routine_id': routine, 'exercise_id': 'x', 'target_sets': 3,
            'target_reps': 5, 'target_weight': 60, 'order_in_routine': 0,
          });
        }
        await expectLater(db.delete('exercises', where: "id = 'x'"),
            throwsA(isA<DatabaseException>()), reason: '$origin: an exercise in use stays');
        await db.delete('workout_sessions', where: "id = 's'");
        expect([for (final r in await db.query('set_entries')) r['id']], ['c'],
            reason: '$origin: a workout takes its sets with it');
        await db.delete('routines', where: "id = 'r'");
        expect([for (final r in await db.query('routine_exercises')) r['id']], ['i2'],
            reason: '$origin: a routine takes its items with it');
        await db.delete('workout_sessions', where: "id = 's2'");
        await db.delete('routines', where: "id = 'r2'");
        await db.delete('exercises', where: "id = 'x'");
        expect(await db.query('exercises', where: "id = 'x'"), isEmpty,
            reason: '$origin: unused, it can go');
      }
    });

    test('the new CHECKs reject bad values on every install', () async {
      for (final MapEntry(key: origin, value: db) in (await everyOrigin()).entries) {
        var n = 0;
        Future<void> insert(String table, Map<String, Object?> row) =>
            db.insert(table, {'id': '$origin-${n++}', ...row});
        const set = {'session_id': 's', 'exercise_id': 'x', 'actual_weight': 0, 'set_number': 1};
        const item = {
          'routine_id': 'r', 'exercise_id': 'x', 'target_sets': 3, 'target_weight': 0,
          'order_in_routine': 0,
        };
        const exercise = {'name': 'Plank', 'muscle_group': 'Core', 'equipment_type': 'Bodyweight'};
        const measurement = {'measured_at': 1, 'kind': 'weight', 'value': 82.5};

        // Accepted: a hold, a run, reps; timed and distance targets; every
        // exercise field; each kind of measurement at its limits.
        for (final (table, row) in <(String, Map<String, Object?>)>[
          ('set_entries', {...set, 'actual_reps': 0, 'duration_seconds': 45}),
          ('set_entries', {...set, 'actual_reps': 0, 'distance_m': 5000.0, 'duration_seconds': 1500}),
          ('set_entries', {...set, 'actual_reps': 8, 'actual_weight': 60}),
          ('routine_exercises', {...item, 'target_reps': 0, 'target_duration_seconds': 60}),
          ('routine_exercises', {
            ...item, 'target_reps': 0, 'target_distance_m': 5000.0,
            'set_plan': '[{"reps":5,"amrap":true}]', 'training_max_kg': 100.0,
          }),
          ('exercises', {
            ...exercise, 'tracking': 'duration', 'bodyweight_factor': 0.65, 'load_count': 2,
            'primary_muscles': '["abdominals"]', 'secondary_muscles': '[]', 'unit_override': 'lb',
          }),
          for (final t in ['weightReps', 'bodyweight', 'assisted', 'duration', 'cardio'])
            ('exercises', {...exercise, 'tracking': t}),
          ('exercises', {...exercise, 'bodyweight_factor': 1, 'unit_override': 'kg'}),
          ('body_measurements', measurement),
          ('body_measurements', {...measurement, 'kind': 'bodyFat', 'value': 75}),
          ('body_measurements', {...measurement, 'kind': 'waist', 'value': 999.9, 'note': 'Tape'}),
        ]) {
          await insert(table, row);
        }
        final rejected = <(String, Map<String, Object?>)>[
          ('set_entries', {...set, 'actual_reps': -1}),
          ('set_entries', {...set, 'actual_reps': 0}),
          ('set_entries', {...set, 'actual_reps': 0, 'duration_seconds': 0, 'distance_m': 0}),
          ('set_entries', {...set, 'actual_reps': 5, 'duration_seconds': -1}),
          ('set_entries', {...set, 'actual_reps': 5, 'distance_m': -0.5}),
          // Not timed is NULL, never 0 (logging.md §2.3).
          ('set_entries', {...set, 'actual_reps': 0, 'distance_m': 5000.0, 'duration_seconds': 0}),
          ('set_entries', {...set, 'actual_reps': 5, 'distance_m': 0}),
          ('routine_exercises', {...item, 'target_reps': -1}),
          ('routine_exercises', {...item, 'target_reps': 0}),
          ('routine_exercises', {...item, 'target_reps': 5, 'target_duration_seconds': -5}),
          ('routine_exercises', {...item, 'target_reps': 5, 'target_distance_m': -1}),
          ('routine_exercises', {...item, 'target_reps': 5, 'target_duration_seconds': 0}),
          ('routine_exercises', {...item, 'target_reps': 0, 'target_distance_m': 0,
            'target_duration_seconds': 60}),
          ('routine_exercises', {...item, 'target_reps': 5, 'training_max_kg': 0}),
          ('exercises', {...exercise, 'tracking': 'timed'}),
          ('exercises', {...exercise, 'bodyweight_factor': 1.5}),
          ('exercises', {...exercise, 'bodyweight_factor': -0.1}),
          ('exercises', {...exercise, 'load_count': 3}),
          ('exercises', {...exercise, 'load_count': 0}),
          ('exercises', {...exercise, 'unit_override': 'st'}),
          ('body_measurements', {...measurement, 'kind': 'mood'}),
          ('body_measurements', {...measurement, 'value': 0}),
          ('body_measurements', {...measurement, 'value': 1000}),
          ('body_measurements', {...measurement, 'kind': 'bodyFat', 'value': 80}),
        ];
        for (final (table, row) in rejected) {
          await expectLater(insert(table, row), _rejectedByCheck(), reason: '$origin: $table $row');
        }
      }
    });

    test('the profile weight becomes the first weight measurement', () async {
      final at = DateTime(2026, 10, 9, 8, 30);
      Future<List<Map<String, Object?>>> measurementsAfter(Map<String, Object?>? profile) async {
        final path = await legacyFile('v5-${profile?['weight_kg']}-${profile?['height_cm']}.db', 5,
            schemaV5, (db) async {
          if (profile != null) await db.insert('user_profile', {'id': 1, ...profile});
        });
        final h = await withClock(Clock.fixed(at), () => open(path));
        expect((await h.db.query('user_profile')).firstOrNull?['weight_kg'], profile?['weight_kg'],
            reason: 'the Settings body profile stays as it was');
        return h.db.query('body_measurements');
      }

      final copied = (await measurementsAfter({'height_cm': 181.0, 'weight_kg': 79.5})).single;
      expect(copied['id'], matches(RegExp(r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$')));
      expect({...copied}..remove('id')..remove('updated_at'), {
        'measured_at': at.millisecondsSinceEpoch,
        'kind': 'weight',
        'value': 79.5,
        'note': null,
        'scan_id': null,
      });
      expect(await measurementsAfter(null), isEmpty, reason: 'no profile');
      expect(await measurementsAfter({'height_cm': 181.0}), isEmpty, reason: 'no weight');
      // The profile allows any weight above 0; a measurement stays under
      // 1000. The upgrade leaves it out rather than fail.
      expect(await measurementsAfter({'weight_kg': 1200.0}), isEmpty);
    });

    test('the parents v1 created without CHECKs: rows repaired, writes refused', () async {
      final h = await fromV1((db) async {
        await db.insert('exercises',
            {'id': 'blank', 'name': '   ', 'muscle_group': 'Legs', 'equipment_type': 'Barbell'});
        await db.insert('exercises',
            {'id': 'tab', 'name': '\t', 'muscle_group': 'Legs', 'equipment_type': 'Barbell'});
        await db.insert('routines', {'id': 'r', 'name': '', 'created_at': 0});
        await db.insert('workout_sessions', {'id': 's', 'date': 0, 'duration_seconds': -30});
        await db.insert('workout_sessions', {'id': 'ok', 'date': 0, 'duration_seconds': 30});
      });
      expect(h.upgradeReport!.repairedRows,
          {'exercises': 1, 'routines': 1, 'workout_sessions': 1});
      final names = {for (final r in await h.db.query('exercises')) r['id']: r['name']};
      expect((names['blank'], names['tab']), ('Unnamed exercise', '\t'),
          reason: "SQLite's trim strips spaces only, as the CHECK does");
      expect((await h.db.query('routines')).single['name'], 'Unnamed routine');
      final durations = {
        for (final r in await h.db.query('workout_sessions')) r['id']: r['duration_seconds'],
      };
      expect(durations, {'s': 0, 'ok': 30});

      // From now on the repositories refuse what a fresh install's CHECKs
      // would, on this install and on a fresh one.
      for (final db in [h.db, (await fresh()).db]) {
        final exercises = ExerciseRepository(db);
        await expectLater(
            exercises.insert(const Exercise(
                id: 'e', name: '  ', muscleGroup: 'Legs', equipmentType: 'Barbell', isCustom: true)),
            throwsArgumentError);
        await exercises.insert(const Exercise(
            id: 'e', name: 'Squat', muscleGroup: 'Legs', equipmentType: 'Barbell', isCustom: true));
        await expectLater(
            exercises.updateCustom('e', name: ' ', muscleGroup: 'Legs', equipmentType: 'Barbell'),
            throwsArgumentError);
        await expectLater(
            RoutineRepository(db).save(Routine(id: 'r9', name: ' ', createdAt: DateTime(2026)), []),
            throwsArgumentError);
        expect(await db.query('routines', where: "id = 'r9'"), isEmpty);
        final sessions = SessionRepository(db);
        await expectLater(
            sessions.insertSession(WorkoutSession(id: 's9', date: DateTime(2026), durationSeconds: -1)),
            throwsArgumentError);
        await sessions.insertSession(WorkoutSession(id: 's9', date: DateTime(2026), durationSeconds: 0));
        await expectLater(sessions.finishSession('s9', -5, DateTime(2026)), throwsArgumentError);
        expect((await db.query('exercises', where: "id = 'e'")).single['name'], 'Squat');
      }
      // The rule as Dart sees it matches SQLite's.
      expect(Schema.violation('exercises', {'name': ' \t '}), isNull);
      expect(Schema.violation('exercises', {'name': '  '})?.column, 'name');
      expect(Schema.violation('workout_sessions', {'duration_seconds': -1})?.column,
          'duration_seconds');
      expect(Schema.violation('workout_sessions', {'date': 1}), isNull);
    });
  });

  group('v7', () {
    Future<DatabaseHelper> fromV6([Future<void> Function(Database db)? fill, SharedPreferences? prefs]) async {
      final h = await DatabaseHelper.open(
          factory: databaseFactoryFfi, path: await legacyFile('v6.db', 6, schemaV6, fill), prefs: prefs);
      addTearDown(h.close);
      return h;
    }

    test('v6 → latest: columns, foreign keys, indexes, stored SQL and the triggers', () async {
      final migrated = await fromV6();
      final f = await fresh();
      expect(await describeSchema(migrated.db), await describeSchema(f.db));
      expect(await storedSql(migrated.db), await storedSql(f.db));
      final triggers = await migrated.db.rawQuery("SELECT name FROM sqlite_master WHERE type = 'trigger'");
      expect(triggers.map((r) => r['name']),
          unorderedEquals(SyncTriggers.create(Schema.version).map(SyncTriggers.nameOf)));
      expect(migrated.upgradeReport, isA<UpgradeReport>()
          .having((r) => (r.from, r.to, r.isClean), 'from, to, clean', (6, Schema.version, true)));
    });

    test('schema v7 is frozen: fresh installs and the v6 → v7 upgrade stay as shipped', () async {
      final generated = [...Schema.create(7), SyncTriggers.stateRow, ...SyncTriggers.create(7)];
      Future<Database> build(List<String> statements) async {
        final db = await databaseFactoryFfi.openDatabase(inMemoryDatabasePath,
            options: OpenDatabaseOptions(
                singleInstance: false,
                version: 7,
                onCreate: (db, _) async {
                  for (final s in statements) {
                    await db.execute(s);
                  }
                }));
        addTearDown(db.close);
        return db;
      }

      final frozen = await build(schemaV7);
      final built = await build(generated);
      expect(await storedSql(built), await storedSql(frozen));
      expect(await describeSchema(built), await describeSchema(frozen));
      expect(generated.map(normalizeSql), schemaV7.map(normalizeSql));
      expect(DatabaseHelper.migrations[7]!.map(normalizeSql), migrationV7.map(normalizeSql));
    });

    test('a v6 phone keeps every value; each row gets its version, and nothing is queued or deleted',
        () async {
      final before = DateTime.now().millisecondsSinceEpoch;
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final h = await fromV6((db) async {
        for (final MapEntry(key: table, value: row) in _v6Rows.entries) {
          await db.insert(table, row);
        }
        // The fixture really covers every v6 column.
        for (final table in _v6Rows.keys) {
          final columns = [
            for (final c in await db.rawQuery('PRAGMA table_info($table)')) c['name'] as String,
          ];
          expect(_v6Rows[table]!.keys, unorderedEquals(columns), reason: table);
        }
        // A library row nobody touched, one the lifter noted, a set from
        // before logged_at, an open workout and one in Recently deleted.
        await db.insert('exercises', {'id': 'fedb-Plain', 'name': 'Plain', 'muscle_group': 'Back', 'equipment_type': 'Cable'});
        await db.insert('exercises', {'id': 'fedb-Noted', 'name': 'Noted', 'muscle_group': 'Back', 'equipment_type': 'Cable', 'notes': 'slow'});
        await db.insert('workout_sessions', {'id': 'open', 'date': 20000});
        await db.insert('workout_sessions', {'id': 'binned', 'date': 30000, 'finished_at': 31000, 'deleted_at': 99000});
        await db.insert('set_entries', {'id': 'old', 'session_id': 'open', 'exercise_id': 'fedb-Plain',
          'actual_reps': 5, 'actual_weight': 50, 'set_number': 1});
      }, prefs);
      final after = DateTime.now().millisecondsSinceEpoch;
      final db = h.db;
      expect(await db.getVersion(), Schema.version);
      for (final MapEntry(key: table, value: row) in _v6Rows.entries) {
        if (table == 'users') continue;
        final stored = (await db.query(table, where: table == 'exercise_aliases' ? null : 'id = ?',
            whereArgs: table == 'exercise_aliases' ? null : [row['id']])).single;
        for (final MapEntry(:key, :value) in row.entries) {
          expect(stored[key], value, reason: '$table.$key');
        }
      }
      Future<Object?> version(String table, Object id) async =>
          (await db.query(table, columns: ['updated_at'], where: 'id = ?', whereArgs: [id])).single['updated_at'];
      final now = inInclusiveRange(before, after);
      // The latest moment each row is known to have changed.
      expect(await version('routines', 'r'), 5000, reason: 'created');
      expect(await version('programs', 'p'), 4600, reason: 'archived after it started');
      expect(await version('workout_sessions', 's'), 80000, reason: 'deleted after it finished');
      expect(await version('workout_sessions', 'open'), 20000, reason: 'started');
      expect(await version('workout_sessions', 'binned'), 99000);
      expect(await version('set_entries', 'e'), 15000, reason: 'logged');
      expect(await version('set_entries', 'old'), 20000, reason: "no log time: its workout's start");
      // Where nothing tells, the upgrade time; the library only where the lifter changed it.
      expect(await version('exercises', '7d1c2a4e-0b7f-4c55-9a51-2f7d5c1e9b10'), now, reason: 'custom');
      expect(await version('exercises', 'fedb-Noted'), now);
      expect(await version('exercises', 'fedb-Plain'), 0, reason: 'nobody changed it: never uploaded');
      expect(await version('goals', 'g'), now);
      expect(await version('user_profile', 1), now);
      expect(await version('body_measurements', 'm'), now);
      // Nobody writes a workout yet, and the old accounts are gone.
      expect((await db.query('workout_sessions', columns: ['device_id'])).map((r) => r['device_id']).toSet(), {null});
      expect(await db.rawQuery("SELECT name FROM sqlite_master WHERE name = 'users'"), isEmpty);
      expect(prefs.getString(DatabaseHelper.legacyAccountsKey), '[{"id":"u","name":"Lifter"}]');
      // The backfills fired no trigger: nothing queued or deleted, clock at 0.
      expect(await db.query('sync_state'), [
        {
          'id': 1, 'device_id': null, 'owner_uid': null, 'applying_remote': 0, 'hlc': 0,
          'last_pulled_head': null, 'budget_day': null, 'budget_used': 0, 'last_health_at': null,
        },
      ]);
      for (final t in ['sync_outbox', 'sync_tombstones', 'sync_cursors', 'sync_parked']) {
        expect(await db.query(t), isEmpty, reason: t);
      }
      expect(await db.rawQuery('PRAGMA foreign_key_check'), isEmpty);

      // From here the app's writes are tracked.
      await db.update('set_entries', {'actual_reps': 6}, where: 'id = ?', whereArgs: ['e']);
      expect(await version('set_entries', 'e'), greaterThanOrEqualTo(after), reason: 'stamped now');
      await db.delete('set_entries', where: 'id = ?', whereArgs: ['e']);
      expect((await db.query('sync_tombstones')).single['entity_id'], 'e');
      expect(await db.query('sync_outbox'), isEmpty, reason: 'a guest queues nothing');
    });
  });

  // InBody scans (decisions, 18 Oct): body_measurements rebuilt for the
  // scan's kinds, a BMR above 1000 and scan_id; every trigger made again.
  group('v8', () {
    Future<DatabaseHelper> fromV7([Future<void> Function(Database db)? fill]) async {
      final h = await DatabaseHelper.open(
          factory: databaseFactoryFfi, path: await legacyFile('v7.db', 7, schemaV7, fill));
      addTearDown(h.close);
      return h;
    }

    test('v7 → latest: columns, indexes, stored SQL and the triggers', () async {
      final migrated = await fromV7();
      final f = await fresh();
      expect(await describeSchema(migrated.db), await describeSchema(f.db));
      expect(await storedSql(migrated.db), await storedSql(f.db));
      final triggers = await migrated.db.rawQuery("SELECT name FROM sqlite_master WHERE type = 'trigger'");
      expect(triggers.map((r) => r['name']),
          unorderedEquals(SyncTriggers.create(Schema.version).map(SyncTriggers.nameOf)));
      expect(migrated.upgradeReport, isA<UpgradeReport>()
          .having((r) => (r.from, r.to, r.isClean), 'from, to, clean', (7, Schema.version, true)));
    });

    test('a v7 phone keeps its measurements and their versions; measurements are pulled again',
        () async {
      final h = await fromV7((db) async {
        await db.rawUpdate("UPDATE sync_state SET owner_uid = 'u', hlc = 500, last_pulled_head = 777 WHERE id = 1");
        await db.rawUpdate('UPDATE sync_state SET applying_remote = 1 WHERE id = 1');
        await db.insert('body_measurements',
            {'id': 'm', 'measured_at': 1000, 'kind': 'bodyFat', 'value': 18.5, 'note': 'am', 'updated_at': 123});
        await db.insert('sync_cursors', {'collection': 'measurements', 'server_micros': 999});
        await db.insert('sync_cursors', {'collection': 'routines', 'server_micros': 555});
        await db.rawUpdate('UPDATE sync_state SET applying_remote = 0 WHERE id = 1');
      });
      final db = h.db;
      expect(await db.query('body_measurements'), [
        {'id': 'm', 'measured_at': 1000, 'kind': 'bodyFat', 'value': 18.5, 'note': 'am', 'scan_id': null, 'updated_at': 123},
      ]);
      expect(await db.query('sync_cursors'), [
        {'collection': 'routines', 'server_micros': 555},
      ]);
      final state = (await db.query('sync_state')).single;
      expect((state['owner_uid'], state['hlc'], state['last_pulled_head']), ('u', 500, null));
      for (final t in ['sync_outbox', 'sync_tombstones']) {
        expect(await db.query(t), isEmpty, reason: '$t: the rebuild is nobody\'s change');
      }

      // The scan's kinds go in, BMR above 1000 only, and scan_id is synced.
      await db.insert('body_measurements',
          {'id': 'b', 'measured_at': 2000, 'kind': 'bmr', 'value': 1650.0, 'scan_id': 's'});
      await db.insert('body_measurements',
          {'id': 'k', 'measured_at': 2000, 'kind': 'skeletalMuscle', 'value': 32.4, 'scan_id': 's'});
      await expectLater(
          db.insert('body_measurements', {'id': 'x', 'measured_at': 2000, 'kind': 'weight', 'value': 1500.0}),
          throwsA(isA<DatabaseException>()));
      await expectLater(
          db.insert('body_measurements', {'id': 'y', 'measured_at': 2000, 'kind': 'bmr', 'value': 10000.0}),
          throwsA(isA<DatabaseException>()));
      expect((await db.query('sync_outbox')).map((r) => r['entity_id']), ['b', 'k']);
      await db.delete('sync_outbox');
      await db.update('body_measurements', {'scan_id': 't'}, where: 'id = ?', whereArgs: ['m']);
      expect((await db.query('sync_outbox')).map((r) => r['entity_id']), ['m'], reason: 'scan_id is tracked');
    });
  });

  // Check-ins (coach-4): a new synced table; every trigger made again.
  group('v9', () {
    /// A v8 database as that version made it: the registry's v8 tables and
    /// triggers (both are versioned, so the v8 DDL is stable).
    Future<DatabaseHelper> fromV8([Future<void> Function(Database db)? fill]) async {
      final h = await DatabaseHelper.open(
          factory: databaseFactoryFfi,
          path: await legacyFile('v8.db', 8,
              [...Schema.create(8), SyncTriggers.stateRow, ...SyncTriggers.create(8)], fill));
      addTearDown(h.close);
      return h;
    }

    Future<List<Object?>> triggerNames(Database db) async =>
        (await db.rawQuery("SELECT name FROM sqlite_master WHERE type = 'trigger'")).map((r) => r['name']).toList();

    test('a v8 database migrates to v9 with an empty checkins table and its triggers', () async {
      final v8Triggers = SyncTriggers.create(8).map(SyncTriggers.nameOf).toSet();
      final migrated = await fromV8((db) async {
        expect(await triggerNames(db), unorderedEquals(v8Triggers));
        expect(await db.rawQuery("SELECT 1 FROM sqlite_master WHERE name = 'checkins'"), isEmpty);
      });
      final f = await fresh();
      expect(await describeSchema(migrated.db), await describeSchema(f.db));
      expect(await storedSql(migrated.db), await storedSql(f.db));
      expect(await migrated.db.query('checkins'), isEmpty);
      // Trigger parity with a fresh v9: the same names, and the same SQL.
      final names = SyncTriggers.create(Schema.version).map(SyncTriggers.nameOf);
      expect(await triggerNames(migrated.db), unorderedEquals(names));
      expect(names.toSet().difference(v8Triggers), {'sync_checkins_insert', 'sync_checkins_update', 'sync_checkins_delete'});
      Future<Map<Object?, Object?>> triggerSql(Database db) async => {
            for (final r in await db.rawQuery("SELECT name, sql FROM sqlite_master WHERE type = 'trigger'"))
              r['name']: normalizeSql(r['sql'] as String),
          };
      expect(await triggerSql(migrated.db), await triggerSql(f.db));
      expect(migrated.upgradeReport, isA<UpgradeReport>()
          .having((r) => (r.from, r.to, r.isClean), 'from, to, clean', (8, Schema.version, true)));
    });

    test('fresh v9 matches the snapshot', () async {
      final f = await fresh();
      expect((await storedSql(f.db))['checkins'], normalizeSql('''
        CREATE TABLE checkins (
          id TEXT PRIMARY KEY,
          link_id TEXT NOT NULL,
          request_id TEXT,
          submitted_at INTEGER NOT NULL,
          weight_kg REAL,
          inbody TEXT,
          note TEXT,
          photo_ids TEXT NOT NULL DEFAULT '[]',
          measurement_ids TEXT NOT NULL DEFAULT '[]',
          updated_at INTEGER NOT NULL DEFAULT 0
        )'''));
      expect(DatabaseHelper.migrations[9]!.where((s) => s.startsWith('CREATE TRIGGER')).length,
          SyncTriggers.create(9).length);
    });

    test('a v8 phone keeps its data and versions; a check-in is tracked from then on', () async {
      final h = await fromV8((db) async {
        await db.rawUpdate("UPDATE sync_state SET owner_uid = 'u', hlc = 500 WHERE id = 1");
        await db.rawUpdate('UPDATE sync_state SET applying_remote = 1 WHERE id = 1');
        await db.insert('body_measurements',
            {'id': 'm', 'measured_at': 1000, 'kind': 'weight', 'value': 80.0, 'updated_at': 123});
        await db.rawUpdate('UPDATE sync_state SET applying_remote = 0 WHERE id = 1');
      });
      final db = h.db;
      expect((await db.query('body_measurements')).single['updated_at'], 123);
      expect((await db.query('sync_state')).single['hlc'], 500);
      expect(await db.query('sync_outbox'), isEmpty, reason: 'the migration is nobody\'s change');

      await db.insert('checkins',
          {'id': 'c', 'link_id': 'a_b', 'submitted_at': 5000, 'weight_kg': 80.0, 'inbody': '{"bodyFat":18.5}'});
      expect((await db.query('sync_outbox')).map((r) => (r['entity'], r['entity_id'])), [('checkin', 'c')]);
      expect((await db.query('checkins')).single['photo_ids'], '[]');
      // The old tables' triggers still work, once.
      await db.update('body_measurements', {'value': 81.0}, where: 'id = ?', whereArgs: ['m']);
      expect((await db.query('sync_outbox')).map((r) => r['entity_id']), unorderedEquals(['c', 'm']));
      // Clearing the body values is a tracked change; a change to nothing is not.
      await db.delete('sync_outbox');
      await db.update('checkins', {'weight_kg': 80.0}, where: 'id = ?', whereArgs: ['c']);
      expect(await db.query('sync_outbox'), isEmpty);
      await db.update('checkins', {'weight_kg': null, 'inbody': null}, where: 'id = ?', whereArgs: ['c']);
      expect((await db.query('sync_outbox')).map((r) => r['entity_id']), ['c']);
      // The row needs its link and its time.
      await expectLater(db.insert('checkins', {'id': 'x', 'submitted_at': 1}), throwsA(isA<DatabaseException>()));
      await expectLater(db.insert('checkins', {'id': 'y', 'link_id': 'a_b'}), throwsA(isA<DatabaseException>()));
    });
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

/// A v5 row in every table, with a value in every column (none left at its
/// default), keyed by table in insertion order.
final _v5Rows = <String, Map<String, Object?>>{
  'exercises': _v4Rows['exercises']!,
  'programs': _v4Rows['programs']!,
  'routines': {..._v4Rows['routines']!, 'folder': 'Strength'},
  'routine_exercises': {..._v4Rows['routine_exercises']!, 'superset_group': 1},
  'import_batches': {
    'id': 'b', 'source': 'strong', 'imported_at': 3000, 'file_name': 'strong.csv',
    'created_exercise_ids': '["7d1c2a4e-0b7f-4c55-9a51-2f7d5c1e9b10"]',
    'created_routine_ids': '["r"]', 'learned_aliases': '[]',
  },
  'workout_sessions': {
    ..._v4Rows['workout_sessions']!,
    'import_source': 'strong',
    'import_key': 'strong:1970-01-01T00:00:10|Push',
    'import_batch': 'b',
    'notes': 'Felt strong',
  },
  'set_entries': {..._v4Rows['set_entries']!, 'superset_group': 0},
  'goals': _v4Rows['goals']!,
  'user_profile': _v4Rows['user_profile']!,
  'users': _v4Rows['users']!,
  'exercise_aliases': {
    'source': 'strong',
    'external_name': 'Landmine Press (Barbell)',
    'exercise_id': '7d1c2a4e-0b7f-4c55-9a51-2f7d5c1e9b10',
  },
};

/// A v6 row in every table, with a value in every column, keyed by table in
/// insertion order.
final _v6Rows = <String, Map<String, Object?>>{
  'exercises': {
    ..._v5Rows['exercises']!,
    'tracking': 'bodyweight',
    'bodyweight_factor': 0.65,
    'load_count': 2,
    'primary_muscles': '["shoulders"]',
    'secondary_muscles': '["triceps"]',
    'unit_override': 'lb',
  },
  'programs': _v5Rows['programs']!,
  'routines': _v5Rows['routines']!,
  'routine_exercises': {
    ..._v5Rows['routine_exercises']!,
    'target_duration_seconds': 45,
    'target_distance_m': 400.0,
    'set_plan': '[{"reps":5,"pct":65}]',
    'training_max_kg': 100.0,
  },
  'import_batches': _v5Rows['import_batches']!,
  'workout_sessions': _v5Rows['workout_sessions']!,
  'set_entries': {..._v5Rows['set_entries']!, 'duration_seconds': 30, 'distance_m': 10.0},
  'goals': _v5Rows['goals']!,
  'user_profile': _v5Rows['user_profile']!,
  'users': _v5Rows['users']!,
  'exercise_aliases': _v5Rows['exercise_aliases']!,
  'body_measurements': {'id': 'm', 'measured_at': 6000, 'kind': 'waist', 'value': 84.5, 'note': 'morning'},
};
