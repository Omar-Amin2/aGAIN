/// The schema registry: every table, column and index the app's database
/// has, with the schema version that added it.
///
/// `DatabaseHelper.schema` (a fresh install) and the generated part of each
/// migration are both built from this one list, so a fresh database and an
/// upgraded one can't drift apart. New columns go at the **end** of their
/// table, in the order their `ALTER TABLE`s run: `PRAGMA table_info` reports
/// column positions, and the parity test compares them.
///
/// Rules for a column added after its table (`ALTER TABLE ... ADD COLUMN`):
/// no PRIMARY KEY or UNIQUE, a NOT NULL column needs a constant default, and
/// a REFERENCES column must default to NULL. CHECKs may not use JSON
/// functions, window functions or anything else newer than SQLite 3.8
/// (Android 5).
///
/// SQLite can't change a column's constraints or add a table CHECK in
/// place: the table has to be rebuilt ([TableDef.rebuilds]). Only a table no
/// other table references can be: sqflite runs the upgrade inside a
/// transaction, where `PRAGMA foreign_keys = OFF` does nothing, so dropping
/// a parent table would delete (or refuse to delete) its children. A CHECK
/// a parent table lacks on some installs is enforced in Dart instead
/// ([Schema.dartChecks]).
library;

/// One column: its name, the SQL after the name (type and constraints), and
/// the schema version that added it.
class ColumnDef {
  const ColumnDef(this.name, this.sql, {this.since = 1, this.sqlBefore = const {}});

  final String name;

  /// The type and constraints at [Schema.version].
  final String sql;
  final int since;

  /// What [sql] was before a table rebuild changed it, keyed by the version
  /// whose rebuild did: `{6: 'INTEGER NOT NULL CHECK (actual_reps > 0)'}`
  /// is that SQL up to v5 and [sql] from v6. Each key must be one of the
  /// table's [TableDef.rebuilds] (a test checks), so older versions' DDL
  /// stays exactly as it shipped.
  final Map<int, String> sqlBefore;

  /// The type and constraints at [version].
  String sqlAt(int version) {
    // The first change after [version] holds what the column was then.
    int? next;
    for (final v in sqlBefore.keys) {
      if (v > version && (next == null || v < next)) next = v;
    }
    return next == null ? sql : sqlBefore[next]!;
  }
}

/// A table constraint (a CHECK over several columns, a composite PRIMARY
/// KEY), written after the columns. SQLite only creates one with its table,
/// so one added after the table ([since]) comes with a rebuild.
class TableCheck {
  const TableCheck(this.sql, {this.since = 1});

  final String sql;
  final int since;
}

/// A CHECK that databases first created by v1 lack on a table no migration
/// rebuilds (`exercises`, `routines`, `workout_sessions`; decisions.md, P1
/// and P8): v1 made the table without it, and only a rebuild could add it.
/// Dart enforces it on every install instead ([Schema.dartChecks]).
class DartCheck {
  const DartCheck(this.table, this.column, this.condition,
      {required this.holds, required this.repairValue});

  final String table;
  final String column;

  /// The condition as the registry's CHECK writes it, so fresh installs
  /// have `CHECK ([condition])` on [column] (a test checks).
  final String condition;

  /// Whether a value of [column] passes, as SQLite would judge it.
  final bool Function(Object? value) holds;

  /// What a stored row that breaks it gets instead ([repairSql], and the
  /// rows of an older backup).
  final Object repairValue;

  String get check => 'CHECK ($condition)';

  /// Sets [column] to [repairValue] (its one argument) where the condition
  /// fails. NULL passes, as it does a CHECK.
  String get repairSql => 'UPDATE $table SET $column = ? WHERE NOT ($condition)';
}

/// An index on one or more columns of its table.
class IndexDef {
  const IndexDef(this.name, this.columns, {this.since = 1, this.unique = false, this.where});

  final String name;

  /// The indexed columns as SQL, e.g. `exercise_id, logged_at`.
  final String columns;
  final int since;

  /// `CREATE UNIQUE INDEX`.
  final bool unique;

  /// A partial index's condition, e.g. `import_key IS NOT NULL` (partial
  /// indexes need SQLite 3.8.0, which Android 5 has).
  final String? where;

  String createSql(String table, {bool ifNotExists = false}) =>
      'CREATE ${unique ? 'UNIQUE ' : ''}INDEX ${ifNotExists ? 'IF NOT EXISTS ' : ''}$name '
      'ON $table($columns)${where == null ? '' : ' WHERE $where'}';
}

class TableDef {
  const TableDef(
    this.name, {
    required this.columns,
    this.checks = const [],
    this.indexes = const [],
    this.since = 1,
    this.rebuilds = const [],
    this.dropped,
  });

  final String name;
  final List<ColumnDef> columns;

  /// Table constraints, written after the columns.
  final List<TableCheck> checks;
  final List<IndexDef> indexes;

  /// The version whose migration creates the whole table.
  final int since;

  /// The versions whose migration rebuilds the table at its new shape
  /// ([rebuildSql]): the only way to change a column's constraints
  /// ([ColumnDef.sqlBefore]) or add a [TableCheck]. No other table may
  /// reference a rebuilt table (a test checks; see the library comment).
  final List<int> rebuilds;

  /// The version whose migration drops the table (`DROP TABLE`), or null
  /// while it is part of the schema. A dropped table stays in
  /// [Schema.allTables], so the DDL of the versions that had it is still
  /// generated exactly as it shipped.
  final int? dropped;

  /// Whether the table is part of the schema at [version].
  bool existsAt(int version) => since <= version && (dropped == null || version < dropped!);

  /// The version a column first exists at: a column can't be older than its
  /// table.
  int _sinceOf(ColumnDef c) => c.since > since ? c.since : since;
  int _sinceOfIndex(IndexDef i) => i.since > since ? i.since : since;
  int _sinceOfCheck(TableCheck c) => c.since > since ? c.since : since;

  /// The table's columns as of [version].
  List<ColumnDef> columnsAt(int version) =>
      [for (final c in columns) if (_sinceOf(c) <= version) c];

  /// `CREATE TABLE` with the columns that exist at [version], in registry
  /// order and with their SQL at that version, then the table constraints
  /// of that version. [named] creates it under another name (a rebuild's
  /// copy).
  String createSql(int version, {bool ifNotExists = false, String? named}) {
    final cols = columnsAt(version);
    final width = cols.fold(0, (w, c) => c.name.length > w ? c.name.length : w);
    final lines = [
      for (final c in cols) '  ${c.name.padRight(width)} ${c.sqlAt(version)}',
      for (final check in checks)
        if (_sinceOfCheck(check) <= version) '  ${check.sql}',
    ];
    final exists = ifNotExists ? 'IF NOT EXISTS ' : '';
    return 'CREATE TABLE $exists${named ?? name} (\n${lines.join(',\n')}\n)';
  }

  /// `CREATE INDEX` for the indexes that exist at [version]; with [onlyAt],
  /// just the ones added at exactly that version.
  List<String> indexSql(int version, {bool onlyAt = false, bool ifNotExists = false}) => [
        for (final i in indexes)
          if (onlyAt ? _sinceOfIndex(i) == version : _sinceOfIndex(i) <= version)
            i.createSql(name, ifNotExists: ifNotExists),
      ];

  /// `ALTER TABLE ... ADD COLUMN` for the columns added at [version] to a
  /// table that already existed. A table rebuilt at [version] gets them
  /// from its rebuild instead.
  List<String> addColumnSql(int version) => [
        if (since < version && existsAt(version) && !rebuilds.contains(version))
          for (final c in columns)
            if (c.since == version)
              'ALTER TABLE $name ADD COLUMN ${c.name} ${c.sqlAt(version)}',
      ];

  /// The name of the copy a rebuild at [version] fills.
  String rebuildName(int version) => '${name}__v$version';

  /// The rebuild at [version] (one of [rebuilds]), with every list
  /// generated from the registry:
  ///
  /// 1. `CREATE TABLE <name>__v<version>` at the new shape;
  /// 2. copy every column the old table has, with its rowid, in rowid
  ///    order. `INSERT OR IGNORE` leaves out a row that breaks one of the
  ///    new table's NOT NULLs or CHECKs (SQLite itself judges them), and
  ///    the WHERE one that points at a row that doesn't exist (a foreign
  ///    key would abort the upgrade). New columns take their default.
  ///    `DatabaseHelper` counts the rows left out;
  /// 3. `DROP TABLE` the old one: nothing references it, so its implicit
  ///    DELETE fires no foreign key action;
  /// 4. rename the copy, and create the table's indexes.
  List<String> rebuildSql(int version) {
    assert(rebuilds.contains(version) && since < version);
    final copy = rebuildName(version);
    final old = {for (final c in columnsAt(version - 1)) c.name};
    final kept = [for (final c in columnsAt(version)) if (old.contains(c.name)) c];
    final names = kept.map((c) => c.name).join(', ');
    final links = [
      for (final c in kept)
        if (Schema.references.firstMatch(c.sqlAt(version)) case final m?)
          '(${c.name} IS NULL OR ${c.name} IN (SELECT ${m[2]} FROM ${m[1]}))',
    ];
    return [
      createSql(version, named: copy),
      'INSERT OR IGNORE INTO $copy (rowid, $names) SELECT rowid, $names FROM $name'
          '${links.isEmpty ? '' : ' WHERE ${links.join(' AND ')}'} ORDER BY rowid',
      'DROP TABLE $name',
      'ALTER TABLE $copy RENAME TO $name',
      ...indexSql(version),
    ];
  }
}

class Schema {
  Schema._();

  /// The newest version in the registry.
  static const version = 9;

  /// The tables of the schema at [version], in creation order: what the
  /// app's code reads, backs up and erases.
  static final tables = tablesAt(version);

  /// The tables at [at], in creation order.
  static List<TableDef> tablesAt(int at) => [
        for (final t in allTables)
          if (t.existsAt(at)) t,
      ];

  /// Every table any version had, in creation order, dropped ones included
  /// ([TableDef.dropped]), so older versions' DDL is generated as shipped.
  static const allTables = <TableDef>[
    TableDef('exercises', columns: [
      ColumnDef('id', 'TEXT PRIMARY KEY'),
      ColumnDef('name', 'TEXT NOT NULL CHECK (length(trim(name)) > 0)'),
      ColumnDef('muscle_group', 'TEXT NOT NULL'),
      ColumnDef('equipment_type', 'TEXT NOT NULL'),
      ColumnDef('machine_photo_url', 'TEXT'),
      ColumnDef('notes', 'TEXT', since: 2),
      ColumnDef('is_unilateral', 'INTEGER NOT NULL DEFAULT 0 CHECK (is_unilateral IN (0, 1))',
          since: 2),
      ColumnDef('weaker_side',
          "TEXT CHECK (weaker_side IS NULL OR weaker_side IN ('left', 'right'))",
          since: 2),
      ColumnDef('instructions', 'TEXT', since: 3),
      ColumnDef('demo_images', 'TEXT', since: 3),
      // free-exercise-db metadata (`LibrarySeed`); NULL for custom exercises.
      ColumnDef('level',
          "TEXT CHECK (level IS NULL OR level IN ('beginner','intermediate','expert'))",
          since: 4),
      ColumnDef('mechanic',
          "TEXT CHECK (mechanic IS NULL OR mechanic IN ('compound','isolation'))",
          since: 4),
      ColumnDef('category', 'TEXT', since: 4),
      ColumnDef('is_custom', 'INTEGER NOT NULL DEFAULT 0 CHECK (is_custom IN (0, 1))', since: 4),
      ColumnDef('archived_at', 'INTEGER', since: 4),
      ColumnDef('weight_step_kg',
          'REAL CHECK (weight_step_kg IS NULL OR weight_step_kg > 0)',
          since: 4),
      // How a set of it is logged (logging.md §14): weight and reps; reps
      // with optional added weight; reps with assistance; a hold; distance
      // and time. The vocabulary is logging.md §2.6's `ExerciseTracking`.
      ColumnDef(
          'tracking',
          "TEXT NOT NULL DEFAULT 'weightReps' CHECK (tracking IN "
              "('weightReps','bodyweight','assisted','duration','cardio'))",
          since: 6),
      // The share of the lifter's body weight a rep moves, for volume
      // (logging.md §17): 1 for a pull-up, 0.65 for a push-up, 0 otherwise.
      ColumnDef('bodyweight_factor',
          'REAL NOT NULL DEFAULT 0 CHECK (bodyweight_factor BETWEEN 0 AND 1)',
          since: 6),
      // 2 when the weight is per dumbbell and volume counts it twice (§17.3).
      ColumnDef('load_count', 'INTEGER NOT NULL DEFAULT 1 CHECK (load_count IN (1, 2))',
          since: 6),
      // JSON lists of free-exercise-db muscle names, from the library. No
      // json_valid CHECK: JSON1 isn't on every Android SQLite.
      ColumnDef('primary_muscles', 'TEXT', since: 6),
      ColumnDef('secondary_muscles', 'TEXT', since: 6),
      // The unit this exercise's weights are in when it isn't the app's (a
      // machine stacked in pounds, roadmap U24); NULL follows Settings.
      ColumnDef('unit_override',
          "TEXT CHECK (unit_override IS NULL OR unit_override IN ('kg','lb'))",
          since: 6),
      // Sync's hybrid clock value of the row's last change ([syncedColumn]).
      _updatedAt,
    ]),
    // A starter program the lifter enrolled in; its days are routines.
    TableDef('programs', since: 4, columns: [
      ColumnDef('id', 'TEXT PRIMARY KEY'),
      ColumnDef('template_id', 'TEXT NOT NULL CHECK (length(template_id) > 0)'),
      ColumnDef('name', 'TEXT NOT NULL CHECK (length(trim(name)) > 0)'),
      ColumnDef('started_at', 'INTEGER NOT NULL'),
      ColumnDef('archived_at',
          'INTEGER CHECK (archived_at IS NULL OR archived_at >= started_at)'),
      _updatedAt,
    ]),
    TableDef('routines', columns: [
      ColumnDef('id', 'TEXT PRIMARY KEY'),
      ColumnDef('name', 'TEXT NOT NULL CHECK (length(trim(name)) > 0)'),
      ColumnDef('created_at', 'INTEGER NOT NULL'),
      ColumnDef('position', 'INTEGER NOT NULL DEFAULT 0 CHECK (position >= 0)', since: 4),
      ColumnDef('program_id', 'TEXT REFERENCES programs(id) ON DELETE SET NULL', since: 4),
      ColumnDef('program_day', 'INTEGER CHECK (program_day IS NULL OR program_day >= 0)',
          since: 4),
      // A folder the lifter made (hevy-reference H15): its name, shared by
      // the routines in it; NULL is "My routines". The folders UI reads and
      // writes it; until then it stays NULL.
      ColumnDef('folder', 'TEXT CHECK (folder IS NULL OR length(trim(folder)) > 0)', since: 5),
      _updatedAt,
    ], indexes: [
      IndexDef('idx_routines_program', 'program_id', since: 4),
    ]),
    TableDef('routine_exercises', columns: [
      ColumnDef('id', 'TEXT PRIMARY KEY'),
      ColumnDef('routine_id', 'TEXT NOT NULL REFERENCES routines(id) ON DELETE CASCADE'),
      ColumnDef('exercise_id', 'TEXT NOT NULL REFERENCES exercises(id) ON DELETE RESTRICT'),
      ColumnDef('target_sets', 'INTEGER NOT NULL CHECK (target_sets > 0)'),
      // 0 for a timed or distance target (the metric CHECK below).
      ColumnDef('target_reps', 'INTEGER NOT NULL CHECK (target_reps >= 0)',
          sqlBefore: {6: 'INTEGER NOT NULL CHECK (target_reps > 0)'}),
      ColumnDef('target_weight', 'REAL NOT NULL CHECK (target_weight >= 0)'),
      ColumnDef('order_in_routine', 'INTEGER NOT NULL CHECK (order_in_routine >= 0)'),
      ColumnDef('rest_seconds',
          'INTEGER NOT NULL DEFAULT 90 CHECK (rest_seconds BETWEEN 0 AND 900)',
          since: 2),
      ColumnDef('target_reps_max',
          'INTEGER CHECK (target_reps_max IS NULL OR target_reps_max >= target_reps)',
          since: 4),
      ColumnDef('target_rpe',
          'REAL CHECK (target_rpe IS NULL OR (target_rpe >= 5 AND target_rpe <= 10))',
          since: 4),
      // Every rule planned, including later ones: a CHECK can't be changed.
      ColumnDef(
          'progression',
          "TEXT CHECK (progression IS NULL OR progression IN "
              "('none','linear','double','rpe','top_set'))",
          since: 4),
      ColumnDef('warmup_sets', 'INTEGER NOT NULL DEFAULT 0 CHECK (warmup_sets BETWEEN 0 AND 10)',
          since: 4),
      // JSON list of int|null, written only by `RestPlan.encodeOverrides`.
      // No json_valid CHECK: JSON1 isn't on every Android SQLite.
      ColumnDef('set_rest_seconds', 'TEXT', since: 4),
      ColumnDef('next_rest_seconds',
          'INTEGER CHECK (next_rest_seconds IS NULL OR next_rest_seconds BETWEEN 0 AND 900)',
          since: 4),
      // Items sharing a group are a superset; members are contiguous in
      // `order_in_routine` (logging.md §15). The builder UI comes later.
      ColumnDef('superset_group', 'INTEGER CHECK (superset_group IS NULL OR superset_group >= 0)',
          since: 5),
      // Timed and cardio targets (logging.md §14.3).
      ColumnDef('target_duration_seconds',
          'INTEGER CHECK (target_duration_seconds IS NULL OR target_duration_seconds > 0)',
          since: 6),
      ColumnDef('target_distance_m',
          'REAL CHECK (target_distance_m IS NULL OR target_distance_m > 0)',
          since: 6),
      // A plan per set (AMRAP "5+", percentages of [training_max_kg]): JSON,
      // read by Dart. No json_valid CHECK (no JSON1 on Android 5).
      ColumnDef('set_plan', 'TEXT', since: 6),
      ColumnDef('training_max_kg', 'REAL CHECK (training_max_kg IS NULL OR training_max_kg > 0)',
          since: 6),
    ], checks: [
      // Every target has something to aim at: reps, a time or a distance.
      // COALESCE, because NULL passes a CHECK.
      TableCheck(
          'CHECK (target_reps > 0 OR COALESCE(target_duration_seconds, 0) > 0 '
          'OR COALESCE(target_distance_m, 0) > 0)',
          since: 6),
    ], indexes: [
      IndexDef('idx_routine_exercises_routine', 'routine_id'),
    ], rebuilds: [
      6,
    ]),
    // One run of the Strong/Hevy importer (`lib/services/import/`): when it
    // ran and what it created, so Undo can take it all back. Its workouts
    // point at it (`workout_sessions.import_batch`).
    TableDef('import_batches', since: 5, columns: [
      ColumnDef('id', 'TEXT PRIMARY KEY'),
      ColumnDef('source', 'TEXT NOT NULL CHECK (length(source) > 0)'),
      ColumnDef('imported_at', 'INTEGER NOT NULL'),
      ColumnDef('file_name', 'TEXT'),
      // JSON lists of ids, written only by `ImportBatch.toMap`: the custom
      // exercises and routines the import created, which Undo removes when
      // nothing else uses them. No json_valid CHECK (no JSON1 on Android 5).
      ColumnDef('created_exercise_ids', 'TEXT'),
      ColumnDef('created_routine_ids', 'TEXT'),
      // JSON list of the aliases the import saved, each with the exercise
      // the name meant before (or null), so Undo can put them back.
      ColumnDef('learned_aliases', 'TEXT'),
    ]),
    TableDef('workout_sessions', columns: [
      ColumnDef('id', 'TEXT PRIMARY KEY'),
      ColumnDef('date', 'INTEGER NOT NULL'),
      ColumnDef('duration_seconds',
          'INTEGER NOT NULL DEFAULT 0 CHECK (duration_seconds >= 0)'),
      ColumnDef('routine_id', 'TEXT REFERENCES routines(id) ON DELETE SET NULL'),
      ColumnDef('finished_at', 'INTEGER', since: 3),
      ColumnDef('name', 'TEXT', since: 4),
      ColumnDef('paused_at', 'INTEGER', since: 4),
      ColumnDef('paused_seconds', 'INTEGER NOT NULL DEFAULT 0 CHECK (paused_seconds >= 0)',
          since: 4),
      ColumnDef('last_active_at', 'INTEGER', since: 4),
      ColumnDef('deleted_at', 'INTEGER', since: 4),
      // Where an imported workout came from. The vocabulary is Dart's
      // (`ImportSource`), so a new importer needs no table rebuild.
      ColumnDef('import_source',
          'TEXT CHECK (import_source IS NULL OR length(import_source) > 0)',
          since: 5),
      // The workout's identity in its source: re-importing a file adds
      // nothing (`idx_workout_sessions_import`).
      ColumnDef('import_key', 'TEXT CHECK (import_key IS NULL OR import_source IS NOT NULL)',
          since: 5),
      // The run that added it. Undo deletes the batch, and its workouts and
      // their sets cascade.
      ColumnDef(
          'import_batch',
          'TEXT REFERENCES import_batches(id) ON DELETE CASCADE '
              'CHECK (import_batch IS NULL OR import_source IS NOT NULL)',
          since: 5),
      ColumnDef('notes', 'TEXT', since: 5),
      _updatedAt,
      // The install that writes the workout while it is in progress
      // (money.md §3.6): NULL for one made here and not uploaded yet
      // (`SyncSchema.isWrittenHere`). A backup leaves it out: it names a
      // phone, not the lifter's data.
      ColumnDef('device_id', 'TEXT', since: 7),
    ], indexes: [
      IndexDef('idx_workout_sessions_date', 'date'),
      IndexDef('idx_workout_sessions_import', 'import_source, import_key',
          since: 5, unique: true, where: 'import_key IS NOT NULL'),
      IndexDef('idx_workout_sessions_import_batch', 'import_batch',
          since: 5, where: 'import_batch IS NOT NULL'),
    ]),
    TableDef('set_entries', columns: [
      ColumnDef('id', 'TEXT PRIMARY KEY'),
      ColumnDef('session_id',
          'TEXT NOT NULL REFERENCES workout_sessions(id) ON DELETE CASCADE'),
      ColumnDef('exercise_id', 'TEXT NOT NULL REFERENCES exercises(id) ON DELETE RESTRICT'),
      // 0 for a hold or a distance (the metric CHECK below).
      ColumnDef('actual_reps', 'INTEGER NOT NULL CHECK (actual_reps >= 0)',
          sqlBefore: {6: 'INTEGER NOT NULL CHECK (actual_reps > 0)'}),
      ColumnDef('actual_weight', 'REAL NOT NULL CHECK (actual_weight >= 0)'),
      ColumnDef('rpe', 'REAL CHECK (rpe IS NULL OR (rpe >= 1 AND rpe <= 10))'),
      ColumnDef('set_number', 'INTEGER NOT NULL CHECK (set_number > 0)'),
      ColumnDef('side', "TEXT CHECK (side IS NULL OR side IN ('left', 'right'))", since: 3),
      ColumnDef(
          'set_type',
          "TEXT NOT NULL DEFAULT 'normal' "
              "CHECK (set_type IN ('normal','warmup','drop','failure'))",
          since: 4),
      // Dart keeps effort and rpe mutually exclusive (`SetEntry`).
      ColumnDef('effort', "TEXT CHECK (effort IS NULL OR effort IN ('easy','good','hard'))",
          since: 4),
      ColumnDef('logged_at', 'INTEGER', since: 4),
      // 0 for the first card of an exercise in a session (P7: the same
      // exercise twice).
      ColumnDef('occurrence', 'INTEGER NOT NULL DEFAULT 0 CHECK (occurrence >= 0)', since: 4),
      // The superset the set was logged in, within its workout (Hevy's
      // `superset_id` on import), so a resumed or exported workout keeps it.
      ColumnDef('superset_group', 'INTEGER CHECK (superset_group IS NULL OR superset_group >= 0)',
          since: 5),
      // A hold's time and a cardio set's distance (logging.md §14.1).
      ColumnDef('duration_seconds',
          'INTEGER CHECK (duration_seconds IS NULL OR duration_seconds > 0)',
          since: 6),
      ColumnDef('distance_m', 'REAL CHECK (distance_m IS NULL OR distance_m > 0)', since: 6),
      _updatedAt,
    ], checks: [
      // Every set measured something: reps, a time or a distance.
      TableCheck(
          'CHECK (actual_reps > 0 OR COALESCE(duration_seconds, 0) > 0 '
          'OR COALESCE(distance_m, 0) > 0)',
          since: 6),
    ], indexes: [
      IndexDef('idx_set_entries_session', 'session_id'),
      IndexDef('idx_set_entries_exercise', 'exercise_id'),
      // "Last time" lookups (`SessionRepository.recentSetsFor`).
      IndexDef('idx_set_entries_exercise_logged', 'exercise_id, logged_at', since: 4),
    ], rebuilds: [
      6,
    ]),
    // goals, user_profile and users reached fresh installs without a
    // migration, so v1-origin installs lack them until v4's repair.
    TableDef('goals', columns: [
      ColumnDef('id', 'TEXT PRIMARY KEY'),
      ColumnDef('type',
          "TEXT NOT NULL CHECK (type IN ('targetOneRepMax', 'weeklySessionCount'))"),
      ColumnDef('target_value', 'REAL NOT NULL CHECK (target_value > 0)'),
      ColumnDef('target_exercise_id', 'TEXT REFERENCES exercises(id) ON DELETE CASCADE'),
      _updatedAt,
    ], checks: [
      TableCheck("CHECK (type <> 'targetOneRepMax' OR target_exercise_id IS NOT NULL)"),
    ]),
    TableDef('user_profile', columns: [
      ColumnDef('id', 'INTEGER PRIMARY KEY CHECK (id = 1)'),
      ColumnDef('height_cm', 'REAL CHECK (height_cm IS NULL OR height_cm > 0)'),
      ColumnDef('weight_kg', 'REAL CHECK (weight_kg IS NULL OR weight_kg > 0)'),
      _updatedAt,
    ]),
    // Local-auth stand-in from before guest-first (v4). v7 drops it, after
    // its pre-step has kept the accounts' names for LegacyAuthMigration.
    TableDef('users', dropped: 7, columns: [
      ColumnDef('id', 'TEXT PRIMARY KEY'),
      ColumnDef('email', 'TEXT NOT NULL UNIQUE COLLATE NOCASE'),
      ColumnDef('display_name', 'TEXT NOT NULL'),
      ColumnDef('password_hash', 'TEXT NOT NULL'),
      ColumnDef('salt', 'TEXT NOT NULL'),
      ColumnDef('created_at', 'INTEGER NOT NULL'),
    ]),
    // What another app calls one of our exercises ("Bench Press (Barbell)"
    // in a Strong file), learned when an import is reviewed so the next one
    // matches without asking. Deleting the exercise forgets its aliases.
    TableDef('exercise_aliases', since: 5, columns: [
      ColumnDef('source', 'TEXT NOT NULL CHECK (length(source) > 0)'),
      ColumnDef('external_name',
          'TEXT NOT NULL COLLATE NOCASE CHECK (length(trim(external_name)) > 0)'),
      ColumnDef('exercise_id', 'TEXT NOT NULL REFERENCES exercises(id) ON DELETE CASCADE'),
    ], checks: [
      TableCheck('PRIMARY KEY (source, external_name)'),
    ], indexes: [
      IndexDef('idx_exercise_aliases_exercise', 'exercise_id'),
    ]),
    // Body weight and tape measurements over time (logging.md §2.3, §16):
    // kg, % or cm by kind, always stored metric. In SQLite rather than a
    // Hive box because bodyweight volume joins them with sets by date.
    // v8 rebuilds it for an InBody scan (decisions, 18 Oct): its kinds, a
    // BMR in kcal (above 1000) and the scan's rows grouped by `scan_id`.
    TableDef('body_measurements', since: 6, rebuilds: [8], columns: [
      ColumnDef('id', 'TEXT PRIMARY KEY'),
      ColumnDef('measured_at', 'INTEGER NOT NULL'),
      ColumnDef(
          'kind',
          "TEXT NOT NULL CHECK (kind IN ('weight','bodyFat','waist','chest','hips','arm',"
              "'thigh','calf','neck','shoulders','skeletalMuscle','bodyFatMass','bmi',"
              "'visceralFat','bmr','inBodyScore'))",
          sqlBefore: {
            8: "TEXT NOT NULL CHECK (kind IN ('weight','bodyFat','waist','chest','hips','arm',"
                "'thigh','calf','neck','shoulders'))",
          }),
      ColumnDef('value', 'REAL NOT NULL CHECK (value > 0 AND value < 10000)',
          sqlBefore: {8: 'REAL NOT NULL CHECK (value > 0 AND value < 1000)'}),
      ColumnDef('note', 'TEXT'),
      // The InBody scan the row was logged in; its rows share it. No
      // foreign key: a scan is its rows.
      ColumnDef('scan_id', 'TEXT', since: 8),
      _updatedAt,
    ], checks: [
      TableCheck("CHECK (kind <> 'bodyFat' OR value <= 75)"),
      TableCheck("CHECK (kind = 'bmr' OR value < 1000)", since: 8),
    ], indexes: [
      IndexDef('idx_body_measurements_kind_date', 'kind, measured_at'),
      IndexDef('idx_body_measurements_scan', 'scan_id', since: 8),
    ]),
    // A check-in the lifter answered for their coach (coach-4; firestore.rules
    // `checkins`): created once and synced. `link_id` is the coach link
    // ('{coach}_{client}') it was sent for; `inbody` holds the scan's values
    // by kind ({"bodyFat": 18.5}); `photo_ids` and `measurement_ids` are
    // JSON lists of ids. Nothing references it (the ids are by value).
    TableDef('checkins', since: 9, columns: [
      ColumnDef('id', 'TEXT PRIMARY KEY'),
      ColumnDef('link_id', 'TEXT NOT NULL'),
      ColumnDef('request_id', 'TEXT'),
      ColumnDef('submitted_at', 'INTEGER NOT NULL'),
      ColumnDef('weight_kg', 'REAL'),
      ColumnDef('inbody', 'TEXT'),
      ColumnDef('note', 'TEXT'),
      ColumnDef('photo_ids', "TEXT NOT NULL DEFAULT '[]'"),
      ColumnDef('measurement_ids', "TEXT NOT NULL DEFAULT '[]'"),
      _updatedAt,
    ]),
    // ---- sync bookkeeping (v7; money.md §3.4, decisions.md cloud-d) ----
    // Filled by the change-tracking triggers (`SyncTriggers`) and the sync
    // engine's store (`SqliteSyncStore`). None of it travels in a backup:
    // it describes this install's link to the account, not the lifter's
    // data. Nothing references these tables, so a later version can
    // rebuild them.
    //
    // The one row: this install's id (kept outside backups too, critic E9),
    // the account the database syncs with (NULL for a guest), whether the
    // engine is writing (the triggers record nothing while it is), the
    // hybrid clock, the account head at the last complete pull (E7), the
    // daily write budget (E10) and when the health document was written.
    TableDef('sync_state', since: 7, columns: [
      ColumnDef('id', 'INTEGER PRIMARY KEY CHECK (id = 1)'),
      ColumnDef('device_id', 'TEXT'),
      ColumnDef('owner_uid', 'TEXT'),
      ColumnDef('applying_remote',
          'INTEGER NOT NULL DEFAULT 0 CHECK (applying_remote IN (0, 1))'),
      ColumnDef('hlc', 'INTEGER NOT NULL DEFAULT 0'),
      ColumnDef('last_pulled_head', 'INTEGER'),
      ColumnDef('budget_day', 'INTEGER'),
      ColumnDef('budget_used', 'INTEGER NOT NULL DEFAULT 0'),
      ColumnDef('last_health_at', 'INTEGER'),
    ]),
    // What still has to go up: one row per record, "its current state needs
    // pushing". Re-queuing replaces the row, and AUTOINCREMENT gives it a
    // new seq that is never reused, so an upload's acknowledgement only
    // removes the version it sent.
    TableDef('sync_outbox', since: 7, columns: [
      ColumnDef('seq', 'INTEGER PRIMARY KEY AUTOINCREMENT'),
      ColumnDef('entity', 'TEXT NOT NULL CHECK (length(entity) > 0)'),
      ColumnDef('entity_id', 'TEXT NOT NULL'),
      ColumnDef('queued_at', 'INTEGER NOT NULL'),
      ColumnDef('attempts', 'INTEGER NOT NULL DEFAULT 0'),
      ColumnDef('last_error', 'TEXT'),
      ColumnDef('retry_at', 'INTEGER'),
    ], checks: [
      TableCheck('UNIQUE (entity, entity_id)'),
    ]),
    // Every delete, guest or not, so a delete made while signed out is not
    // undone at the next sign-in. Deletes are final.
    TableDef('sync_tombstones', since: 7, columns: [
      ColumnDef('entity', 'TEXT NOT NULL'),
      ColumnDef('entity_id', 'TEXT NOT NULL'),
      ColumnDef('deleted_at', 'INTEGER NOT NULL'),
    ], checks: [
      TableCheck('PRIMARY KEY (entity, entity_id)'),
    ]),
    // Per collection: the newest server time (microseconds) pulled.
    TableDef('sync_cursors', since: 7, columns: [
      ColumnDef('collection', 'TEXT PRIMARY KEY'),
      ColumnDef('server_micros', 'INTEGER NOT NULL'),
    ]),
    // Pulled documents waiting for the record they point at (a set whose
    // workout hasn't arrived): the document as JSON, its version, and what
    // it waits for.
    TableDef('sync_parked', since: 7, columns: [
      ColumnDef('entity', 'TEXT NOT NULL'),
      ColumnDef('entity_id', 'TEXT NOT NULL'),
      ColumnDef('doc', 'TEXT NOT NULL'),
      ColumnDef('doc_updated_at', 'INTEGER NOT NULL'),
      ColumnDef('waiting_entity', 'TEXT NOT NULL'),
      ColumnDef('waiting_id', 'TEXT NOT NULL'),
      ColumnDef('parked_at', 'INTEGER NOT NULL'),
    ], checks: [
      TableCheck('PRIMARY KEY (entity, entity_id)'),
    ]),
  ];

  /// `updated_at`: the hybrid clock value of a synced row's last change
  /// (`HybridClock`), stamped by the v7 triggers. 0 for a row nobody
  /// changed (a bundled library exercise), which is never uploaded. Every
  /// table `SyncSchema` syncs has it, at the end (a test checks).
  static const _updatedAt = ColumnDef('updated_at', 'INTEGER NOT NULL DEFAULT 0', since: 7);

  /// The column [_updatedAt] adds to each synced table.
  static const syncedColumn = 'updated_at';

  /// `REFERENCES <table>(<column>)` in a column's SQL.
  static final references = RegExp(r'REFERENCES (\w+)\((\w+)\)');

  /// The CHECKs a database first created by v1 lacks on the tables no
  /// migration rebuilds. A parent table can't be rebuilt in the upgrade
  /// transaction (see the library comment), so Dart holds these rules on
  /// every install instead: the v6 upgrade repairs stored rows that break
  /// them (`DatabaseHelper`), an older backup's rows are repaired the same
  /// way and a newer one's refused (`DatabaseBackupSection`), and the
  /// repositories check what they write ([checkRow]). On other installs
  /// SQLite's own CHECK agrees.
  static const dartChecks = [
    DartCheck('exercises', 'name', 'length(trim(name)) > 0',
        holds: _hasText, repairValue: 'Unnamed exercise'),
    DartCheck('routines', 'name', 'length(trim(name)) > 0',
        holds: _hasText, repairValue: 'Unnamed routine'),
    DartCheck('workout_sessions', 'duration_seconds', 'duration_seconds >= 0',
        holds: _notNegative, repairValue: 0),
  ];

  /// SQLite's `length(trim(x)) > 0`: its `trim` strips spaces only.
  static bool _hasText(Object? v) => v is! String || v.replaceAll(' ', '').isNotEmpty;
  static bool _notNegative(Object? v) => v is! num || v >= 0;

  /// The first of [dartChecks] that [row] (columns of [table], any subset)
  /// breaks, or null.
  static DartCheck? violation(String table, Map<String, Object?> row) {
    for (final c in dartChecks) {
      if (c.table == table && row.containsKey(c.column) && !c.holds(row[c.column])) return c;
    }
    return null;
  }

  /// Throws an [ArgumentError] when [row] breaks one of [dartChecks], as a
  /// fresh install's CHECK would refuse it.
  static void checkRow(String table, Map<String, Object?> row) {
    final c = violation(table, row);
    if (c != null) {
      throw ArgumentError.value(row[c.column], '$table.${c.column}', 'breaks ${c.check}');
    }
  }

  /// Every statement that creates a fresh database at [at]: each table in
  /// order, followed by its indexes.
  static List<String> create([int at = version]) => [
        for (final t in tablesAt(at)) ...[t.createSql(at), ...t.indexSql(at)],
      ];

  /// Creates whatever a database just below [at] should already have but
  /// may lack, at its shape as of `at - 1`: `CREATE ... IF NOT EXISTS`, so
  /// complete installs are untouched. (v1 installs never got goals,
  /// user_profile, users or the indexes.)
  static List<String> repairs(int at) => [
        for (final t in tablesAt(at - 1)) ...[
          t.createSql(at - 1, ifNotExists: true),
          ...t.indexSql(at - 1, ifNotExists: true),
        ],
      ];

  /// The tables first created at [at], with their indexes.
  static List<String> newTables(int at) => [
        for (final t in allTables)
          if (t.since == at) ...[t.createSql(at), ...t.indexSql(at)],
      ];

  /// `ADD COLUMN`s for the columns added at [at], in registry order.
  static List<String> addedColumns(int at) => [for (final t in allTables) ...t.addColumnSql(at)];

  /// Indexes added at [at] to tables that already existed. A table rebuilt
  /// at [at] creates all of its own.
  static List<String> addedIndexes(int at) => [
        for (final t in tablesAt(at))
          if (t.since < at && !t.rebuilds.contains(at)) ...t.indexSql(at, onlyAt: true),
      ];

  /// The tables the migration to [at] rebuilds, in registry order.
  static List<TableDef> rebuiltAt(int at) => [
        for (final t in tablesAt(at))
          if (t.rebuilds.contains(at)) t,
      ];

  /// `DROP TABLE` for the tables the migration to [at] drops. `IF EXISTS`:
  /// a v1-origin install got `users` only from v4's repair.
  static List<String> droppedTables(int at) => [
        for (final t in allTables)
          if (t.dropped == at) 'DROP TABLE IF EXISTS ${t.name}',
      ];

  /// Every rebuild the migration to [at] runs ([TableDef.rebuildSql]).
  static List<String> rebuilds(int at) => [for (final t in rebuiltAt(at)) ...t.rebuildSql(at)];
}
