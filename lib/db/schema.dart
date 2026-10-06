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
library;

/// One column: its name, the SQL after the name (type and constraints), and
/// the schema version that added it.
class ColumnDef {
  const ColumnDef(this.name, this.sql, {this.since = 1});

  final String name;
  final String sql;
  final int since;
}

/// An index on one or more columns of its table.
class IndexDef {
  const IndexDef(this.name, this.columns, {this.since = 1});

  final String name;

  /// The indexed columns as SQL, e.g. `exercise_id, logged_at`.
  final String columns;
  final int since;
}

class TableDef {
  const TableDef(
    this.name, {
    required this.columns,
    this.checks = const [],
    this.indexes = const [],
    this.since = 1,
  });

  final String name;
  final List<ColumnDef> columns;

  /// Table-level constraints, written after the columns. They can only be
  /// created with the table: SQLite can't add a constraint later.
  final List<String> checks;
  final List<IndexDef> indexes;

  /// The version whose migration creates the whole table.
  final int since;

  /// The version a column first exists at: a column can't be older than its
  /// table.
  int _sinceOf(ColumnDef c) => c.since > since ? c.since : since;
  int _sinceOfIndex(IndexDef i) => i.since > since ? i.since : since;

  /// The table's columns as of [version].
  List<ColumnDef> columnsAt(int version) =>
      [for (final c in columns) if (_sinceOf(c) <= version) c];

  /// `CREATE TABLE` with the columns that exist at [version], in registry
  /// order, then the table constraints.
  String createSql(int version, {bool ifNotExists = false}) {
    final cols = columnsAt(version);
    final width = cols.fold(0, (w, c) => c.name.length > w ? c.name.length : w);
    final lines = [
      for (final c in cols) '  ${c.name.padRight(width)} ${c.sql}',
      for (final check in checks) '  $check',
    ];
    final exists = ifNotExists ? 'IF NOT EXISTS ' : '';
    return 'CREATE TABLE $exists$name (\n${lines.join(',\n')}\n)';
  }

  /// `CREATE INDEX` for the indexes that exist at [version]; with [onlyAt],
  /// just the ones added at exactly that version.
  List<String> indexSql(int version, {bool onlyAt = false, bool ifNotExists = false}) => [
        for (final i in indexes)
          if (onlyAt ? _sinceOfIndex(i) == version : _sinceOfIndex(i) <= version)
            'CREATE INDEX ${ifNotExists ? 'IF NOT EXISTS ' : ''}${i.name} '
                'ON $name(${i.columns})',
      ];

  /// `ALTER TABLE ... ADD COLUMN` for the columns added at [version] to a
  /// table that already existed.
  List<String> addColumnSql(int version) => [
        if (since < version)
          for (final c in columns)
            if (c.since == version) 'ALTER TABLE $name ADD COLUMN ${c.name} ${c.sql}',
      ];
}

class Schema {
  Schema._();

  /// The newest version in the registry.
  static const version = 4;

  /// Every table, in creation order.
  static const tables = <TableDef>[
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
    ]),
    // A starter program the lifter enrolled in; its days are routines.
    TableDef('programs', since: 4, columns: [
      ColumnDef('id', 'TEXT PRIMARY KEY'),
      ColumnDef('template_id', 'TEXT NOT NULL CHECK (length(template_id) > 0)'),
      ColumnDef('name', 'TEXT NOT NULL CHECK (length(trim(name)) > 0)'),
      ColumnDef('started_at', 'INTEGER NOT NULL'),
      ColumnDef('archived_at',
          'INTEGER CHECK (archived_at IS NULL OR archived_at >= started_at)'),
    ]),
    TableDef('routines', columns: [
      ColumnDef('id', 'TEXT PRIMARY KEY'),
      ColumnDef('name', 'TEXT NOT NULL CHECK (length(trim(name)) > 0)'),
      ColumnDef('created_at', 'INTEGER NOT NULL'),
      ColumnDef('position', 'INTEGER NOT NULL DEFAULT 0 CHECK (position >= 0)', since: 4),
      ColumnDef('program_id', 'TEXT REFERENCES programs(id) ON DELETE SET NULL', since: 4),
      ColumnDef('program_day', 'INTEGER CHECK (program_day IS NULL OR program_day >= 0)',
          since: 4),
    ], indexes: [
      IndexDef('idx_routines_program', 'program_id', since: 4),
    ]),
    TableDef('routine_exercises', columns: [
      ColumnDef('id', 'TEXT PRIMARY KEY'),
      ColumnDef('routine_id', 'TEXT NOT NULL REFERENCES routines(id) ON DELETE CASCADE'),
      ColumnDef('exercise_id', 'TEXT NOT NULL REFERENCES exercises(id) ON DELETE RESTRICT'),
      ColumnDef('target_sets', 'INTEGER NOT NULL CHECK (target_sets > 0)'),
      ColumnDef('target_reps', 'INTEGER NOT NULL CHECK (target_reps > 0)'),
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
    ], indexes: [
      IndexDef('idx_routine_exercises_routine', 'routine_id'),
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
    ], indexes: [
      IndexDef('idx_workout_sessions_date', 'date'),
    ]),
    TableDef('set_entries', columns: [
      ColumnDef('id', 'TEXT PRIMARY KEY'),
      ColumnDef('session_id',
          'TEXT NOT NULL REFERENCES workout_sessions(id) ON DELETE CASCADE'),
      ColumnDef('exercise_id', 'TEXT NOT NULL REFERENCES exercises(id) ON DELETE RESTRICT'),
      ColumnDef('actual_reps', 'INTEGER NOT NULL CHECK (actual_reps > 0)'),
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
    ], indexes: [
      IndexDef('idx_set_entries_session', 'session_id'),
      IndexDef('idx_set_entries_exercise', 'exercise_id'),
      // "Last time" lookups (`SessionRepository.recentSetsFor`).
      IndexDef('idx_set_entries_exercise_logged', 'exercise_id, logged_at', since: 4),
    ]),
    // goals, user_profile and users reached fresh installs without a
    // migration, so v1-origin installs lack them until v4's repair.
    TableDef('goals', columns: [
      ColumnDef('id', 'TEXT PRIMARY KEY'),
      ColumnDef('type',
          "TEXT NOT NULL CHECK (type IN ('targetOneRepMax', 'weeklySessionCount'))"),
      ColumnDef('target_value', 'REAL NOT NULL CHECK (target_value > 0)'),
      ColumnDef('target_exercise_id', 'TEXT REFERENCES exercises(id) ON DELETE CASCADE'),
    ], checks: [
      "CHECK (type <> 'targetOneRepMax' OR target_exercise_id IS NOT NULL)",
    ]),
    TableDef('user_profile', columns: [
      ColumnDef('id', 'INTEGER PRIMARY KEY CHECK (id = 1)'),
      ColumnDef('height_cm', 'REAL CHECK (height_cm IS NULL OR height_cm > 0)'),
      ColumnDef('weight_kg', 'REAL CHECK (weight_kg IS NULL OR weight_kg > 0)'),
    ]),
    // Local-auth stand-in, no longer routed (guest-first since v4).
    // LegacyAuthMigration reads the name from it; P9 drops it.
    TableDef('users', columns: [
      ColumnDef('id', 'TEXT PRIMARY KEY'),
      ColumnDef('email', 'TEXT NOT NULL UNIQUE COLLATE NOCASE'),
      ColumnDef('display_name', 'TEXT NOT NULL'),
      ColumnDef('password_hash', 'TEXT NOT NULL'),
      ColumnDef('salt', 'TEXT NOT NULL'),
      ColumnDef('created_at', 'INTEGER NOT NULL'),
    ]),
  ];

  /// Every statement that creates a fresh database at [at]: each table in
  /// order, followed by its indexes.
  static List<String> create([int at = version]) => [
        for (final t in tables)
          if (t.since <= at) ...[t.createSql(at), ...t.indexSql(at)],
      ];

  /// Creates whatever a database just below [at] should already have but
  /// may lack, at its shape as of `at - 1`: `CREATE ... IF NOT EXISTS`, so
  /// complete installs are untouched. (v1 installs never got goals,
  /// user_profile, users or the indexes.)
  static List<String> repairs(int at) => [
        for (final t in tables)
          if (t.since < at) ...[
            t.createSql(at - 1, ifNotExists: true),
            ...t.indexSql(at - 1, ifNotExists: true),
          ],
      ];

  /// The tables first created at [at], with their indexes.
  static List<String> newTables(int at) => [
        for (final t in tables)
          if (t.since == at) ...[t.createSql(at), ...t.indexSql(at)],
      ];

  /// `ADD COLUMN`s for the columns added at [at], in registry order.
  static List<String> addedColumns(int at) => [for (final t in tables) ...t.addColumnSql(at)];

  /// Indexes added at [at] to tables that already existed.
  static List<String> addedIndexes(int at) => [
        for (final t in tables)
          if (t.since < at) ...t.indexSql(at, onlyAt: true),
      ];
}
