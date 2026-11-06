import 'dart:convert';

import 'package:clock/clock.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite/sqflite.dart';
import 'package:uuid/uuid.dart';

import 'library_seed.dart';
import 'schema.dart';
import 'seed_data.dart';
import 'sync_triggers.dart';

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
  DatabaseHelper._(this.db, {bool appliedLibrary = false, this.upgradeReport})
      : _appliedLibrary = appliedLibrary;

  final Database db;

  /// What opening did to bring an older database up to date; null when it
  /// was already current or just created.
  final UpgradeReport? upgradeReport;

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
      final prefs = await SharedPreferences.getInstance();
      final helper = await open(library: library, prefs: prefs);
      helper._shared = true;
      try {
        await library.refresh(helper.db, prefs, alreadyApplied: helper._appliedLibrary);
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
  /// pass none and get just the 10 core exercises). [prefs] receives what an
  /// upgrade keeps outside the database ([preSteps]: the old local
  /// accounts' names, for `LegacyAuthMigration`); without it that is lost.
  /// [singleInstance] false opens a second connection rather than sharing
  /// the open one (tests that hold several in-memory databases at once).
  static Future<DatabaseHelper> open({
    DatabaseFactory? factory,
    String? path,
    LibrarySeed library = LibrarySeed.empty,
    SharedPreferences? prefs,
    bool singleInstance = true,
  }) async {
    final f = factory ?? databaseFactory;
    final dbPath = path ?? p.join(await f.getDatabasesPath(), fileName);
    var appliedLibrary = false;
    UpgradeReport? report;
    final db = await f.openDatabase(
      dbPath,
      options: OpenDatabaseOptions(
        version: schemaVersion,
        singleInstance: singleInstance,
        onConfigure: (db) => db.execute('PRAGMA foreign_keys = ON'),
        onCreate: (db, v) async {
          await _onCreate(db, v, library);
          appliedLibrary = true;
        },
        onUpgrade: (db, from, to) async {
          report = await _onUpgrade(db, from, to, library, prefs);
          appliedLibrary = _upgradeAppliesLibrary(from);
        },
        // No transaction outlives a launch, so tracking is on at every open
        // (SyncTracking): a pause left behind by a crash can't stay.
        onOpen: (db) => db.rawUpdate(SyncTracking.resetSql),
      ),
    );
    return DatabaseHelper._(db, appliedLibrary: appliedLibrary, upgradeReport: report);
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
    // The bundled library is nobody's change: never stamped or queued.
    SyncTracking.pauseIn(batch);
    addSeedRows(batch, library);
    SyncTracking.resumeIn(batch);
    await batch.commit(noResult: true);
  }

  /// The rows a fresh install starts with: the core seed exercises, then
  /// [library] with its metadata. "Erase all data" (`DataEraser`) reuses it,
  /// so an erased phone matches a fresh install. Run it with tracking off
  /// ([SyncTracking]): the metadata is an update of every library row.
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
  /// v2 and v3 have shipped, so they stay literal. v4 to v7 are generated
  /// from the registry (v4 around its literal backfills); once a version
  /// ships, it must never change (later columns use the next `since`).
  /// What a migration needs Dart for runs right before ([preSteps]) or
  /// after ([dataSteps]) it.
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
    // Timed and cardio sets, exercise metadata, set plans and body
    // measurements. set_entries and routine_exercises are rebuilt to relax
    // `reps > 0` (and, on v1-origin installs, gain the CHECKs and RESTRICTs
    // v1 never declared); nothing references them, so dropping them fires
    // no foreign key action. The parents keep their tables ([dataSteps]).
    6: [
      ...Schema.newTables(6),
      ...Schema.addedColumns(6),
      ...Schema.rebuilds(6),
      ...Schema.addedIndexes(6),
    ],
    // Sync (money.md §3.4, decisions.md cloud-d): the bookkeeping tables,
    // `updated_at` on every synced table and the workout's writer, the
    // backfills, then the change-tracking triggers, created last so the
    // backfills fire none of them. The old local accounts go (their names
    // are kept first, [preSteps]).
    7: [
      ...Schema.newTables(7),
      ...Schema.addedColumns(7),
      ...SyncTriggers.backfills,
      ...Schema.addedIndexes(7),
      ...Schema.droppedTables(7),
      SyncTriggers.stateRow,
      ...SyncTriggers.create(7),
    ],
    // InBody scans (decisions, 18 Oct): body_measurements is rebuilt for the
    // scan's kinds, a BMR above 1000 and `scan_id`. Dropping the old table
    // drops its triggers, so every trigger is made again at v8 (the
    // measurement's now track `scan_id`). An older build skipped pulled
    // measurements of kinds it didn't know, so the collection is pulled
    // again from the start.
    8: [
      ...SyncTriggers.drop(7),
      ...Schema.newTables(8),
      ...Schema.addedColumns(8),
      ...Schema.rebuilds(8),
      ...Schema.addedIndexes(8),
      ...SyncTriggers.create(8),
      "DELETE FROM sync_cursors WHERE collection = 'measurements'",
      'UPDATE sync_state SET last_pulled_head = NULL WHERE id = 1',
    ],
    // Check-ins (coach-4): a new synced table. `SyncTriggers.create` makes
    // every table's triggers, so v8's go first and every one is made again.
    9: [
      ...Schema.newTables(9),
      ...Schema.addedColumns(9),
      ...Schema.addedIndexes(9),
      ...SyncTriggers.drop(8),
      ...SyncTriggers.create(9),
    ],
  };

  /// Work a migration needs Dart for, run in the upgrade transaction right
  /// before its statements, with the preferences [open] was given (null in
  /// tests that pass none).
  static final preSteps = <int, Future<void> Function(Database db, SharedPreferences? prefs)>{
    7: _v7KeepLegacyAccounts,
  };

  /// Where v7 keeps the old local accounts (`users`: id and display name,
  /// as a JSON list, in table order) for `LegacyAuthMigration`, which picks
  /// the lifter's name from them on the same launch and removes the key
  /// with the rest of `auth.`. Nothing else of the table is kept: no email,
  /// and no password hash.
  static const legacyAccountsKey = 'auth.legacyAccounts';

  /// v7's pre-step: the table is about to be dropped, so the names
  /// `LegacyAuthMigration` may still need (an install from before P1 that
  /// jumps straight to v7) are kept in [prefs].
  static Future<void> _v7KeepLegacyAccounts(Database db, SharedPreferences? prefs) async {
    if (prefs == null) return;
    final exists = await db.rawQuery(
        "SELECT 1 FROM sqlite_master WHERE type = 'table' AND name = 'users'");
    if (exists.isEmpty) return;
    final rows = await db.query('users', columns: ['id', 'display_name'], orderBy: 'rowid');
    if (rows.isEmpty) return;
    await prefs.setString(legacyAccountsKey,
        jsonEncode([for (final r in rows) {'id': r['id'], 'name': r['display_name']}]));
  }

  /// Work a migration needs Dart for, run in the same transaction right
  /// after its statements. Each returns the rows it repaired, by table.
  static final dataSteps = <int, Future<Map<String, int>> Function(Database db)>{
    6: _v6Data,
  };

  /// v6's data step (logging.md §2.4):
  /// 1. Rows of the tables no migration rebuilds that break a CHECK their
  ///    v1-era table lacks ([Schema.dartChecks]: a blank name, a negative
  ///    duration) are repaired, so every install's rows pass a fresh
  ///    install's rules (a backup or sync from it then fits anywhere).
  /// 2. The Settings body weight becomes the first weight measurement,
  ///    dated now. One the measurement's CHECK refuses (1000 kg or more,
  ///    which the profile allows) is left out and logged.
  static Future<Map<String, int>> _v6Data(Database db) async {
    final repaired = <String, int>{};
    for (final c in Schema.dartChecks) {
      final n = await db.rawUpdate(c.repairSql, [c.repairValue]);
      if (n == 0) continue;
      repaired.update(c.table, (m) => m + n, ifAbsent: () => n);
      debugPrint('Upgrade to v6: $n ${c.table} rows broke ${c.check}; set to ${c.repairValue}');
    }
    final profile = await db.query('user_profile', columns: ['weight_kg']);
    final weight = profile.firstOrNull?['weight_kg'];
    if (weight != null) {
      await db.insert(
        'body_measurements',
        {
          'id': const Uuid().v4(),
          'measured_at': clock.now().millisecondsSinceEpoch,
          'kind': 'weight',
          'value': weight,
        },
        conflictAlgorithm: ConflictAlgorithm.ignore,
      );
      final copied =
          Sqflite.firstIntValue(await db.rawQuery('SELECT COUNT(*) FROM body_measurements'));
      if (copied == 0) {
        debugPrint('Upgrade to v6: profile weight $weight kg left out of measurements');
      }
    }
    return repaired;
  }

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

  static Future<UpgradeReport> _onUpgrade(
      Database db, int from, int to, LibrarySeed library, SharedPreferences? prefs) async {
    final skipped = <String, int>{};
    final repaired = <String, int>{};
    Future<int> count(String table) async =>
        Sqflite.firstIntValue(await db.rawQuery('SELECT COUNT(*) FROM $table'))!;
    for (var v = from + 1; v <= to; v++) {
      final rebuilt = Schema.rebuiltAt(v);
      final before = {for (final t in rebuilt) t.name: await count(t.name)};
      await preSteps[v]?.call(db, prefs);
      for (final stmt in migrations[v] ?? const <String>[]) {
        await db.execute(stmt);
      }
      // A rebuild copies only the rows its new table accepts.
      for (final t in rebuilt) {
        final lost = before[t.name]! - await count(t.name);
        if (lost == 0) continue;
        skipped.update(t.name, (n) => n + lost, ifAbsent: () => lost);
        debugPrint('Upgrade to v$v: left out $lost ${t.name} rows that break its rules');
      }
      final step = dataSteps[v];
      if (step != null) {
        for (final MapEntry(key: table, value: n) in (await step(db)).entries) {
          repaired.update(table, (m) => m + n, ifAbsent: () => n);
        }
      }
    }
    if (_upgradeAppliesLibrary(from)) {
      final batch = db.batch();
      SyncTracking.pauseIn(batch);
      library.applyTo(batch);
      library.applyMetadata(batch);
      SyncTracking.resumeIn(batch);
      await batch.commit(noResult: true);
    }
    return UpgradeReport(from: from, to: to, skippedRows: skipped, repairedRows: repaired);
  }

  /// Installs from before v3 have no library rows, and ones from before v4
  /// no metadata, so upgrading them applies the library.
  /// [LibrarySeed.applyTo] adds only missing rows, so a v3 install loses
  /// nothing to it. Later asset refreshes go through [LibrarySeed.refresh].
  static bool _upgradeAppliesLibrary(int from) => from < 4;

  /// Every statement of a fresh install, generated from the registries
  /// (`schema.dart`, so each table lists its columns in registry order, and
  /// `SyncSchema` for the triggers), and the one `sync_state` row.
  static final List<String> schema = [
    ...Schema.create(),
    SyncTriggers.stateRow,
    ...SyncTriggers.create(Schema.version),
  ];
}

/// What upgrading an older database did besides adding to it. Every count
/// is also logged (`debugPrint`) when it happens.
class UpgradeReport {
  const UpgradeReport({
    required this.from,
    required this.to,
    this.skippedRows = const {},
    this.repairedRows = const {},
  });

  final int from;
  final int to;

  /// Rows a table rebuild left out, by table: they broke a rule of the
  /// rebuilt table (a v1-era row with RPE 11, say) or pointed at a row that
  /// doesn't exist. Nothing references them.
  final Map<String, int> skippedRows;

  /// Rows a data step changed to pass a rule, by table
  /// ([Schema.dartChecks]).
  final Map<String, int> repairedRows;

  /// Whether every row came through as it was.
  bool get isClean => skippedRows.isEmpty && repairedRows.isEmpty;

  @override
  String toString() =>
      'UpgradeReport(v$from → v$to, skipped $skippedRows, repaired $repairedRows)';
}
