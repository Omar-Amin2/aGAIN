import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';

import 'library_seed.dart';
import 'seed_data.dart';

/// Owns the SQLite connection and the schema.
///
/// Design notes:
/// * IDs are UUID strings, so every row maps 1:1 onto a Firestore document ID.
/// * Timestamps are epoch milliseconds (maps onto Firestore `Timestamp`).
/// * Foreign keys are enforced by SQLite (`PRAGMA foreign_keys = ON`), and
///   value rules (no negative reps/weight, RPE 1–10) are CHECK constraints so
///   bad data is rejected even if a UI validator is bypassed.
/// * Repositories read one table per query and assemble results in Dart
///   rather than relying on JOINs, so the same code shape works against
///   Firestore collections later.
class DatabaseHelper {
  DatabaseHelper._(this.db);

  final Database db;

  static const fileName = 'workout_tracker.db';
  static const schemaVersion = 3;

  /// [library] is the bundled exercise library to seed with (tests usually
  /// pass none and get just the 10 core exercises).
  static Future<DatabaseHelper> open({
    DatabaseFactory? factory,
    String? path,
    LibrarySeed library = LibrarySeed.empty,
  }) async {
    final f = factory ?? databaseFactory;
    final dbPath = path ?? p.join(await f.getDatabasesPath(), fileName);
    final db = await f.openDatabase(
      dbPath,
      options: OpenDatabaseOptions(
        version: schemaVersion,
        onConfigure: (db) => db.execute('PRAGMA foreign_keys = ON'),
        onCreate: (db, v) => _onCreate(db, v, library),
        onUpgrade: (db, from, to) => _onUpgrade(db, from, to, library),
      ),
    );
    return DatabaseHelper._(db);
  }

  Future<void> close() => db.close();

  static Future<void> _onCreate(Database db, int version, LibrarySeed library) async {
    final batch = db.batch();
    for (final stmt in schema) {
      batch.execute(stmt);
    }
    for (final e in seedExercises) {
      batch.insert('exercises', e.toMap());
    }
    library.applyTo(batch);
    await batch.commit(noResult: true);
  }

  /// Statements that bring a database *to* the keyed version.
  static const migrations = <int, List<String>>{
    2: [
      'ALTER TABLE exercises ADD COLUMN notes TEXT',
      'ALTER TABLE exercises ADD COLUMN is_unilateral INTEGER NOT NULL DEFAULT 0 '
          'CHECK (is_unilateral IN (0, 1))',
      "ALTER TABLE exercises ADD COLUMN weaker_side TEXT "
          "CHECK (weaker_side IS NULL OR weaker_side IN ('left', 'right'))",
      'ALTER TABLE routine_exercises ADD COLUMN rest_seconds INTEGER NOT NULL '
          'DEFAULT 90 CHECK (rest_seconds BETWEEN 0 AND 900)',
    ],
    3: [
      'ALTER TABLE exercises ADD COLUMN instructions TEXT',
      'ALTER TABLE exercises ADD COLUMN demo_images TEXT',
      "ALTER TABLE set_entries ADD COLUMN side TEXT "
          "CHECK (side IS NULL OR side IN ('left', 'right'))",
      'ALTER TABLE workout_sessions ADD COLUMN finished_at INTEGER',
      // Sessions saved before v3 with a duration were finished; ones with a
      // 0 duration were interrupted and stay open so they can be resumed.
      'UPDATE workout_sessions SET finished_at = date + duration_seconds * 1000 '
          'WHERE duration_seconds > 0',
    ],
  };

  static Future<void> _onUpgrade(
      Database db, int from, int to, LibrarySeed library) async {
    for (var v = from + 1; v <= to; v++) {
      for (final stmt in migrations[v] ?? const <String>[]) {
        await db.execute(stmt);
      }
    }
    if (from < 3) {
      final batch = db.batch();
      library.applyTo(batch);
      await batch.commit(noResult: true);
    }
  }

  static const schema = [
    '''
    CREATE TABLE exercises (
      id                TEXT PRIMARY KEY,
      name              TEXT NOT NULL CHECK (length(trim(name)) > 0),
      muscle_group      TEXT NOT NULL,
      equipment_type    TEXT NOT NULL,
      machine_photo_url TEXT,
      notes             TEXT,
      is_unilateral     INTEGER NOT NULL DEFAULT 0 CHECK (is_unilateral IN (0, 1)),
      weaker_side       TEXT CHECK (weaker_side IS NULL OR weaker_side IN ('left', 'right')),
      instructions      TEXT,
      demo_images       TEXT
    )''',
    '''
    CREATE TABLE routines (
      id         TEXT PRIMARY KEY,
      name       TEXT NOT NULL CHECK (length(trim(name)) > 0),
      created_at INTEGER NOT NULL
    )''',
    '''
    CREATE TABLE routine_exercises (
      id               TEXT PRIMARY KEY,
      routine_id       TEXT NOT NULL
                       REFERENCES routines(id) ON DELETE CASCADE,
      exercise_id      TEXT NOT NULL
                       REFERENCES exercises(id) ON DELETE RESTRICT,
      target_sets      INTEGER NOT NULL CHECK (target_sets > 0),
      target_reps      INTEGER NOT NULL CHECK (target_reps > 0),
      target_weight    REAL    NOT NULL CHECK (target_weight >= 0),
      order_in_routine INTEGER NOT NULL CHECK (order_in_routine >= 0),
      rest_seconds     INTEGER NOT NULL DEFAULT 90 CHECK (rest_seconds BETWEEN 0 AND 900)
    )''',
    'CREATE INDEX idx_routine_exercises_routine ON routine_exercises(routine_id)',
    '''
    CREATE TABLE workout_sessions (
      id               TEXT PRIMARY KEY,
      date             INTEGER NOT NULL,
      duration_seconds INTEGER NOT NULL DEFAULT 0 CHECK (duration_seconds >= 0),
      routine_id       TEXT
                       REFERENCES routines(id) ON DELETE SET NULL,
      finished_at      INTEGER
    )''',
    'CREATE INDEX idx_workout_sessions_date ON workout_sessions(date)',
    '''
    CREATE TABLE set_entries (
      id            TEXT PRIMARY KEY,
      session_id    TEXT NOT NULL
                    REFERENCES workout_sessions(id) ON DELETE CASCADE,
      exercise_id   TEXT NOT NULL
                    REFERENCES exercises(id) ON DELETE RESTRICT,
      actual_reps   INTEGER NOT NULL CHECK (actual_reps > 0),
      actual_weight REAL    NOT NULL CHECK (actual_weight >= 0),
      rpe           REAL    CHECK (rpe IS NULL OR (rpe >= 1 AND rpe <= 10)),
      set_number    INTEGER NOT NULL CHECK (set_number > 0),
      side          TEXT CHECK (side IS NULL OR side IN ('left', 'right'))
    )''',
    'CREATE INDEX idx_set_entries_session ON set_entries(session_id)',
    'CREATE INDEX idx_set_entries_exercise ON set_entries(exercise_id)',
    '''
    CREATE TABLE goals (
      id                 TEXT PRIMARY KEY,
      type               TEXT NOT NULL
                         CHECK (type IN ('targetOneRepMax', 'weeklySessionCount')),
      target_value       REAL NOT NULL CHECK (target_value > 0),
      target_exercise_id TEXT
                         REFERENCES exercises(id) ON DELETE CASCADE,
      CHECK (type <> 'targetOneRepMax' OR target_exercise_id IS NOT NULL)
    )''',
    '''
    CREATE TABLE user_profile (
      id        INTEGER PRIMARY KEY CHECK (id = 1),
      height_cm REAL CHECK (height_cm IS NULL OR height_cm > 0),
      weight_kg REAL CHECK (weight_kg IS NULL OR weight_kg > 0)
    )''',
    // Local-auth stand-in (not part of the domain model); Firebase Auth
    // replaces this table in Phase 4.
    '''
    CREATE TABLE users (
      id            TEXT PRIMARY KEY,
      email         TEXT NOT NULL UNIQUE COLLATE NOCASE,
      display_name  TEXT NOT NULL,
      password_hash TEXT NOT NULL,
      salt          TEXT NOT NULL,
      created_at    INTEGER NOT NULL
    )''',
  ];
}
