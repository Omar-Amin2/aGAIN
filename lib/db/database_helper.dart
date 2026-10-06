import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite/sqflite.dart';

import 'library_seed.dart';
import 'schema.dart';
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
/// * Tables, columns and indexes are declared once, in `schema.dart`.
class DatabaseHelper {
  DatabaseHelper._(this.db, {bool appliedLibrary = false}) : _appliedLibrary = appliedLibrary;

  final Database db;

  /// Whether opening created or upgraded the database and, in doing so,
  /// applied the library it was given (rows, details and metadata).
  final bool _appliedLibrary;

  static const fileName = 'workout_tracker.db';
  static const schemaVersion = Schema.version;

  static Future<DatabaseHelper>? _instance;

  /// The app's database (Lecture 3's singleton): the default file with the
  /// bundled exercise library, opened on first use and shared from then on.
  /// Callers that arrive while it is still opening wait for the same open.
  /// A failed open is not cached, so the next call tries again.
  ///
  /// The library is kept current by [LibrarySeed.assetVersion]: a refreshed
  /// asset reaches an existing install on its first launch.
  static Future<DatabaseHelper> get instance => _instance ??= _openInstance();

  static Future<DatabaseHelper> _openInstance() async {
    try {
      final library = await LibrarySeed.load();
      final helper = await open(library: library);
      helper._shared = true;
      try {
        await library.refresh(helper.db, await SharedPreferences.getInstance(),
            alreadyApplied: helper._appliedLibrary);
      } catch (e) {
        // The database works without it; the version isn't recorded, so the
        // next launch tries again.
        debugPrint('Library refresh failed: $e');
      }
      return helper;
    } catch (_) {
      _instance = null;
      rethrow;
    }
  }

  /// Whether this is [instance], which [close] then forgets.
  bool _shared = false;

  /// Opens (creating or upgrading) the database at [path] with [factory].
  /// The app uses [instance]; tests open their own, usually in memory.
  /// [library] is the bundled exercise library to seed with (tests usually
  /// pass none and get just the 10 core exercises).
  static Future<DatabaseHelper> open({
    DatabaseFactory? factory,
    String? path,
    LibrarySeed library = LibrarySeed.empty,
  }) async {
    final f = factory ?? databaseFactory;
    final dbPath = path ?? p.join(await f.getDatabasesPath(), fileName);
    var appliedLibrary = false;
    final db = await f.openDatabase(
      dbPath,
      options: OpenDatabaseOptions(
        version: schemaVersion,
        onConfigure: (db) => db.execute('PRAGMA foreign_keys = ON'),
        onCreate: (db, v) async {
          await _onCreate(db, v, library);
          appliedLibrary = true;
        },
        onUpgrade: (db, from, to) async {
          await _onUpgrade(db, from, to, library);
          appliedLibrary = _upgradeAppliesLibrary(from);
        },
      ),
    );
    return DatabaseHelper._(db, appliedLibrary: appliedLibrary);
  }

  Future<void> close() {
    if (_shared) _instance = null;
    return db.close();
  }

  static Future<void> _onCreate(Database db, int version, LibrarySeed library) async {
    final batch = db.batch();
    for (final stmt in schema) {
      batch.execute(stmt);
    }
    addSeedRows(batch, library);
    await batch.commit(noResult: true);
  }

  /// The rows a fresh install starts with: the core seed exercises, then
  /// [library] with its metadata. "Erase all data" (`DataEraser`) reuses it,
  /// so an erased phone matches a fresh install.
  static void addSeedRows(Batch batch, LibrarySeed library) {
    for (final e in seedExercises) {
      batch.insert('exercises', e.toMap());
    }
    library.applyTo(batch);
    // The seeds' level, mechanic and category come from the asset.
    library.applyMetadata(batch);
  }

  /// Statements that bring a database *to* the keyed version. sqflite runs
  /// the whole upgrade in one transaction, so a failure leaves the old
  /// version intact. Every statement must run on SQLite 3.8 (Android 5): no
  /// `RENAME COLUMN`, window functions, UPSERT or JSON1.
  ///
  /// v2 and v3 have shipped, so they stay literal. v4 and v5 are generated
  /// from the registry (v4 around its literal backfills); once a version
  /// ships, it must never change (later columns use the next `since`).
  static final migrations = <int, List<String>>{
    2: const [
      'ALTER TABLE exercises ADD COLUMN notes TEXT',
      'ALTER TABLE exercises ADD COLUMN is_unilateral INTEGER NOT NULL DEFAULT 0 '
          'CHECK (is_unilateral IN (0, 1))',
      "ALTER TABLE exercises ADD COLUMN weaker_side TEXT "
          "CHECK (weaker_side IS NULL OR weaker_side IN ('left', 'right'))",
      'ALTER TABLE routine_exercises ADD COLUMN rest_seconds INTEGER NOT NULL '
          'DEFAULT 90 CHECK (rest_seconds BETWEEN 0 AND 900)',
    ],
    3: const [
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
    4: [
      // 1. Repair v1-origin installs: they never got goals, user_profile,
      //    users or any index. The DDL is the registry's, so parity holds.
      ...Schema.repairs(4),
      // 2. New tables (programs), then every new column in registry order.
      ...Schema.newTables(4),
      ...Schema.addedColumns(4),
      // 3. Backfills.
      ..._v4Backfills,
      // 4. New indexes, built once the backfilled values are in.
      ...Schema.addedIndexes(4),
    ],
    // Import (batches, aliases, the workout's source and key), workout
    // notes and superset groups. Every new column is nullable, so nothing
    // needs a backfill.
    5: [
      ...Schema.newTables(5),
      ...Schema.addedColumns(5),
      ...Schema.addedIndexes(5),
    ],
  };

  static const _v4Backfills = [
    // Library and seed ids are fixed; everything else the lifter created.
    "UPDATE exercises SET is_custom = 1 WHERE id NOT LIKE 'seed-%' AND id NOT LIKE 'fedb-%'",
    // Routines keep the order the list showed before v4: newest first
    // (ties broken by id).
    'UPDATE routines SET position = (SELECT COUNT(*) FROM routines r2 '
        'WHERE r2.created_at > routines.created_at '
        'OR (r2.created_at = routines.created_at AND r2.id < routines.id))',
    'UPDATE workout_sessions SET last_active_at = COALESCE(finished_at, date)',
    // A session keeps its routine's name even if the routine is deleted later.
    'UPDATE workout_sessions SET name = (SELECT r.name FROM routines r '
        'WHERE r.id = workout_sessions.routine_id) WHERE routine_id IS NOT NULL',
    // Older sets didn't record when they were logged: use the session start.
    'UPDATE set_entries SET logged_at = (SELECT w.date FROM workout_sessions w '
        'WHERE w.id = set_entries.session_id)',
  ];

  static Future<void> _onUpgrade(
      Database db, int from, int to, LibrarySeed library) async {
    for (var v = from + 1; v <= to; v++) {
      for (final stmt in migrations[v] ?? const <String>[]) {
        await db.execute(stmt);
      }
    }
    if (_upgradeAppliesLibrary(from)) {
      final batch = db.batch();
      library.applyTo(batch);
      library.applyMetadata(batch);
      await batch.commit(noResult: true);
    }
  }

  /// Installs from before v3 have no library rows, and ones from before v4
  /// no metadata, so upgrading them applies the library.
  /// [LibrarySeed.applyTo] adds only missing rows, so a v3 install loses
  /// nothing to it. Later asset refreshes go through [LibrarySeed.refresh].
  static bool _upgradeAppliesLibrary(int from) => from < 4;

  /// Every CREATE statement of a fresh install, generated from the registry
  /// (`schema.dart`), so each table lists its columns in registry order.
  static final List<String> schema = Schema.create();
}
