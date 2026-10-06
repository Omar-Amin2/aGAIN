// Frozen copy of schema version 5: what a fresh install creates
// (`Schema.create(5)`) and what the v4 → v5 upgrade runs
// (`DatabaseHelper.migrations[5]`), taken from the registry before v5
// shipped. Never edit it, for the reason `schema_v4.dart` gives: a change
// to a `since: 5` column goes in a new version (`since: 6`) instead.

/// The v5 `CREATE` statements (whitespace aside: tests normalize it).
const schemaV5 = [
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
      demo_images       TEXT,
      level             TEXT CHECK (level IS NULL OR level IN ('beginner','intermediate','expert')),
      mechanic          TEXT CHECK (mechanic IS NULL OR mechanic IN ('compound','isolation')),
      category          TEXT,
      is_custom         INTEGER NOT NULL DEFAULT 0 CHECK (is_custom IN (0, 1)),
      archived_at       INTEGER,
      weight_step_kg    REAL CHECK (weight_step_kg IS NULL OR weight_step_kg > 0)
    )''',
  '''
    CREATE TABLE programs (
      id          TEXT PRIMARY KEY,
      template_id TEXT NOT NULL CHECK (length(template_id) > 0),
      name        TEXT NOT NULL CHECK (length(trim(name)) > 0),
      started_at  INTEGER NOT NULL,
      archived_at INTEGER CHECK (archived_at IS NULL OR archived_at >= started_at)
    )''',
  '''
    CREATE TABLE routines (
      id          TEXT PRIMARY KEY,
      name        TEXT NOT NULL CHECK (length(trim(name)) > 0),
      created_at  INTEGER NOT NULL,
      position    INTEGER NOT NULL DEFAULT 0 CHECK (position >= 0),
      program_id  TEXT REFERENCES programs(id) ON DELETE SET NULL,
      program_day INTEGER CHECK (program_day IS NULL OR program_day >= 0),
      folder      TEXT CHECK (folder IS NULL OR length(trim(folder)) > 0)
    )''',
  'CREATE INDEX idx_routines_program ON routines(program_id)',
  '''
    CREATE TABLE routine_exercises (
      id                TEXT PRIMARY KEY,
      routine_id        TEXT NOT NULL REFERENCES routines(id) ON DELETE CASCADE,
      exercise_id       TEXT NOT NULL REFERENCES exercises(id) ON DELETE RESTRICT,
      target_sets       INTEGER NOT NULL CHECK (target_sets > 0),
      target_reps       INTEGER NOT NULL CHECK (target_reps > 0),
      target_weight     REAL NOT NULL CHECK (target_weight >= 0),
      order_in_routine  INTEGER NOT NULL CHECK (order_in_routine >= 0),
      rest_seconds      INTEGER NOT NULL DEFAULT 90 CHECK (rest_seconds BETWEEN 0 AND 900),
      target_reps_max   INTEGER CHECK (target_reps_max IS NULL OR target_reps_max >= target_reps),
      target_rpe        REAL CHECK (target_rpe IS NULL OR (target_rpe >= 5 AND target_rpe <= 10)),
      progression       TEXT CHECK (progression IS NULL OR progression IN ('none','linear','double','rpe','top_set')),
      warmup_sets       INTEGER NOT NULL DEFAULT 0 CHECK (warmup_sets BETWEEN 0 AND 10),
      set_rest_seconds  TEXT,
      next_rest_seconds INTEGER CHECK (next_rest_seconds IS NULL OR next_rest_seconds BETWEEN 0 AND 900),
      superset_group    INTEGER CHECK (superset_group IS NULL OR superset_group >= 0)
    )''',
  'CREATE INDEX idx_routine_exercises_routine ON routine_exercises(routine_id)',
  '''
    CREATE TABLE import_batches (
      id                   TEXT PRIMARY KEY,
      source               TEXT NOT NULL CHECK (length(source) > 0),
      imported_at          INTEGER NOT NULL,
      file_name            TEXT,
      created_exercise_ids TEXT,
      created_routine_ids  TEXT,
      learned_aliases      TEXT
    )''',
  '''
    CREATE TABLE workout_sessions (
      id               TEXT PRIMARY KEY,
      date             INTEGER NOT NULL,
      duration_seconds INTEGER NOT NULL DEFAULT 0 CHECK (duration_seconds >= 0),
      routine_id       TEXT REFERENCES routines(id) ON DELETE SET NULL,
      finished_at      INTEGER,
      name             TEXT,
      paused_at        INTEGER,
      paused_seconds   INTEGER NOT NULL DEFAULT 0 CHECK (paused_seconds >= 0),
      last_active_at   INTEGER,
      deleted_at       INTEGER,
      import_source    TEXT CHECK (import_source IS NULL OR length(import_source) > 0),
      import_key       TEXT CHECK (import_key IS NULL OR import_source IS NOT NULL),
      import_batch     TEXT REFERENCES import_batches(id) ON DELETE CASCADE CHECK (import_batch IS NULL OR import_source IS NOT NULL),
      notes            TEXT
    )''',
  'CREATE INDEX idx_workout_sessions_date ON workout_sessions(date)',
  'CREATE UNIQUE INDEX idx_workout_sessions_import ON workout_sessions(import_source, import_key) WHERE import_key IS NOT NULL',
  'CREATE INDEX idx_workout_sessions_import_batch ON workout_sessions(import_batch) WHERE import_batch IS NOT NULL',
  '''
    CREATE TABLE set_entries (
      id             TEXT PRIMARY KEY,
      session_id     TEXT NOT NULL REFERENCES workout_sessions(id) ON DELETE CASCADE,
      exercise_id    TEXT NOT NULL REFERENCES exercises(id) ON DELETE RESTRICT,
      actual_reps    INTEGER NOT NULL CHECK (actual_reps > 0),
      actual_weight  REAL NOT NULL CHECK (actual_weight >= 0),
      rpe            REAL CHECK (rpe IS NULL OR (rpe >= 1 AND rpe <= 10)),
      set_number     INTEGER NOT NULL CHECK (set_number > 0),
      side           TEXT CHECK (side IS NULL OR side IN ('left', 'right')),
      set_type       TEXT NOT NULL DEFAULT 'normal' CHECK (set_type IN ('normal','warmup','drop','failure')),
      effort         TEXT CHECK (effort IS NULL OR effort IN ('easy','good','hard')),
      logged_at      INTEGER,
      occurrence     INTEGER NOT NULL DEFAULT 0 CHECK (occurrence >= 0),
      superset_group INTEGER CHECK (superset_group IS NULL OR superset_group >= 0)
    )''',
  'CREATE INDEX idx_set_entries_session ON set_entries(session_id)',
  'CREATE INDEX idx_set_entries_exercise ON set_entries(exercise_id)',
  'CREATE INDEX idx_set_entries_exercise_logged ON set_entries(exercise_id, logged_at)',
  '''
    CREATE TABLE goals (
      id                 TEXT PRIMARY KEY,
      type               TEXT NOT NULL CHECK (type IN ('targetOneRepMax', 'weeklySessionCount')),
      target_value       REAL NOT NULL CHECK (target_value > 0),
      target_exercise_id TEXT REFERENCES exercises(id) ON DELETE CASCADE,
      CHECK (type <> 'targetOneRepMax' OR target_exercise_id IS NOT NULL)
    )''',
  '''
    CREATE TABLE user_profile (
      id        INTEGER PRIMARY KEY CHECK (id = 1),
      height_cm REAL CHECK (height_cm IS NULL OR height_cm > 0),
      weight_kg REAL CHECK (weight_kg IS NULL OR weight_kg > 0)
    )''',
  '''
    CREATE TABLE users (
      id            TEXT PRIMARY KEY,
      email         TEXT NOT NULL UNIQUE COLLATE NOCASE,
      display_name  TEXT NOT NULL,
      password_hash TEXT NOT NULL,
      salt          TEXT NOT NULL,
      created_at    INTEGER NOT NULL
    )''',
  '''
    CREATE TABLE exercise_aliases (
      source        TEXT NOT NULL CHECK (length(source) > 0),
      external_name TEXT NOT NULL COLLATE NOCASE CHECK (length(trim(external_name)) > 0),
      exercise_id   TEXT NOT NULL REFERENCES exercises(id) ON DELETE CASCADE,
      PRIMARY KEY (source, external_name)
    )''',
  'CREATE INDEX idx_exercise_aliases_exercise ON exercise_aliases(exercise_id)',
];

/// `DatabaseHelper.migrations[5]`: the new tables, then the new columns in
/// registry order, then the new indexes.
const migrationV5 = [
  '''
    CREATE TABLE import_batches (
      id                   TEXT PRIMARY KEY,
      source               TEXT NOT NULL CHECK (length(source) > 0),
      imported_at          INTEGER NOT NULL,
      file_name            TEXT,
      created_exercise_ids TEXT,
      created_routine_ids  TEXT,
      learned_aliases      TEXT
    )''',
  '''
    CREATE TABLE exercise_aliases (
      source        TEXT NOT NULL CHECK (length(source) > 0),
      external_name TEXT NOT NULL COLLATE NOCASE CHECK (length(trim(external_name)) > 0),
      exercise_id   TEXT NOT NULL REFERENCES exercises(id) ON DELETE CASCADE,
      PRIMARY KEY (source, external_name)
    )''',
  'CREATE INDEX idx_exercise_aliases_exercise ON exercise_aliases(exercise_id)',
  'ALTER TABLE routines ADD COLUMN folder TEXT CHECK (folder IS NULL OR length(trim(folder)) > 0)',
  'ALTER TABLE routine_exercises ADD COLUMN superset_group INTEGER CHECK (superset_group IS NULL OR superset_group >= 0)',
  'ALTER TABLE workout_sessions ADD COLUMN import_source TEXT CHECK (import_source IS NULL OR length(import_source) > 0)',
  'ALTER TABLE workout_sessions ADD COLUMN import_key TEXT CHECK (import_key IS NULL OR import_source IS NOT NULL)',
  'ALTER TABLE workout_sessions ADD COLUMN import_batch TEXT REFERENCES import_batches(id) ON DELETE CASCADE CHECK (import_batch IS NULL OR import_source IS NOT NULL)',
  'ALTER TABLE workout_sessions ADD COLUMN notes TEXT',
  'ALTER TABLE set_entries ADD COLUMN superset_group INTEGER CHECK (superset_group IS NULL OR superset_group >= 0)',
  'CREATE UNIQUE INDEX idx_workout_sessions_import ON workout_sessions(import_source, import_key) WHERE import_key IS NOT NULL',
  'CREATE INDEX idx_workout_sessions_import_batch ON workout_sessions(import_batch) WHERE import_batch IS NOT NULL',
];
