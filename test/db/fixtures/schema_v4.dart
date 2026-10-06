// Frozen copy of schema version 4: what a fresh install creates
// (`Schema.create(4)`) and what the v3 → v4 upgrade runs
// (`DatabaseHelper.migrations[4]`), taken from the registry before v4
// shipped. Never edit it. Both are generated from `schema.dart`, so without
// this copy an edit to a `since: 4` column would change fresh installs but
// not phones already at v4, and every parity test would still pass. A later
// change goes in a new version (`since: 5`) instead.

/// The v4 `CREATE` statements (whitespace aside: tests normalize it).
const schemaV4 = [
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
      program_day INTEGER CHECK (program_day IS NULL OR program_day >= 0)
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
      next_rest_seconds INTEGER CHECK (next_rest_seconds IS NULL OR next_rest_seconds BETWEEN 0 AND 900)
    )''',
  'CREATE INDEX idx_routine_exercises_routine ON routine_exercises(routine_id)',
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
      deleted_at       INTEGER
    )''',
  'CREATE INDEX idx_workout_sessions_date ON workout_sessions(date)',
  '''
    CREATE TABLE set_entries (
      id            TEXT PRIMARY KEY,
      session_id    TEXT NOT NULL REFERENCES workout_sessions(id) ON DELETE CASCADE,
      exercise_id   TEXT NOT NULL REFERENCES exercises(id) ON DELETE RESTRICT,
      actual_reps   INTEGER NOT NULL CHECK (actual_reps > 0),
      actual_weight REAL NOT NULL CHECK (actual_weight >= 0),
      rpe           REAL CHECK (rpe IS NULL OR (rpe >= 1 AND rpe <= 10)),
      set_number    INTEGER NOT NULL CHECK (set_number > 0),
      side          TEXT CHECK (side IS NULL OR side IN ('left', 'right')),
      set_type      TEXT NOT NULL DEFAULT 'normal' CHECK (set_type IN ('normal','warmup','drop','failure')),
      effort        TEXT CHECK (effort IS NULL OR effort IN ('easy','good','hard')),
      logged_at     INTEGER,
      occurrence    INTEGER NOT NULL DEFAULT 0 CHECK (occurrence >= 0)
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
];

/// The v3 → v4 migration, statement by statement, in order.
const migrationV4 = [
  '''
    CREATE TABLE IF NOT EXISTS exercises (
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
    CREATE TABLE IF NOT EXISTS routines (
      id         TEXT PRIMARY KEY,
      name       TEXT NOT NULL CHECK (length(trim(name)) > 0),
      created_at INTEGER NOT NULL
    )''',
  '''
    CREATE TABLE IF NOT EXISTS routine_exercises (
      id               TEXT PRIMARY KEY,
      routine_id       TEXT NOT NULL REFERENCES routines(id) ON DELETE CASCADE,
      exercise_id      TEXT NOT NULL REFERENCES exercises(id) ON DELETE RESTRICT,
      target_sets      INTEGER NOT NULL CHECK (target_sets > 0),
      target_reps      INTEGER NOT NULL CHECK (target_reps > 0),
      target_weight    REAL NOT NULL CHECK (target_weight >= 0),
      order_in_routine INTEGER NOT NULL CHECK (order_in_routine >= 0),
      rest_seconds     INTEGER NOT NULL DEFAULT 90 CHECK (rest_seconds BETWEEN 0 AND 900)
    )''',
  'CREATE INDEX IF NOT EXISTS idx_routine_exercises_routine ON routine_exercises(routine_id)',
  '''
    CREATE TABLE IF NOT EXISTS workout_sessions (
      id               TEXT PRIMARY KEY,
      date             INTEGER NOT NULL,
      duration_seconds INTEGER NOT NULL DEFAULT 0 CHECK (duration_seconds >= 0),
      routine_id       TEXT REFERENCES routines(id) ON DELETE SET NULL,
      finished_at      INTEGER
    )''',
  'CREATE INDEX IF NOT EXISTS idx_workout_sessions_date ON workout_sessions(date)',
  '''
    CREATE TABLE IF NOT EXISTS set_entries (
      id            TEXT PRIMARY KEY,
      session_id    TEXT NOT NULL REFERENCES workout_sessions(id) ON DELETE CASCADE,
      exercise_id   TEXT NOT NULL REFERENCES exercises(id) ON DELETE RESTRICT,
      actual_reps   INTEGER NOT NULL CHECK (actual_reps > 0),
      actual_weight REAL NOT NULL CHECK (actual_weight >= 0),
      rpe           REAL CHECK (rpe IS NULL OR (rpe >= 1 AND rpe <= 10)),
      set_number    INTEGER NOT NULL CHECK (set_number > 0),
      side          TEXT CHECK (side IS NULL OR side IN ('left', 'right'))
    )''',
  'CREATE INDEX IF NOT EXISTS idx_set_entries_session ON set_entries(session_id)',
  'CREATE INDEX IF NOT EXISTS idx_set_entries_exercise ON set_entries(exercise_id)',
  '''
    CREATE TABLE IF NOT EXISTS goals (
      id                 TEXT PRIMARY KEY,
      type               TEXT NOT NULL CHECK (type IN ('targetOneRepMax', 'weeklySessionCount')),
      target_value       REAL NOT NULL CHECK (target_value > 0),
      target_exercise_id TEXT REFERENCES exercises(id) ON DELETE CASCADE,
      CHECK (type <> 'targetOneRepMax' OR target_exercise_id IS NOT NULL)
    )''',
  '''
    CREATE TABLE IF NOT EXISTS user_profile (
      id        INTEGER PRIMARY KEY CHECK (id = 1),
      height_cm REAL CHECK (height_cm IS NULL OR height_cm > 0),
      weight_kg REAL CHECK (weight_kg IS NULL OR weight_kg > 0)
    )''',
  '''
    CREATE TABLE IF NOT EXISTS users (
      id            TEXT PRIMARY KEY,
      email         TEXT NOT NULL UNIQUE COLLATE NOCASE,
      display_name  TEXT NOT NULL,
      password_hash TEXT NOT NULL,
      salt          TEXT NOT NULL,
      created_at    INTEGER NOT NULL
    )''',
  '''
    CREATE TABLE programs (
      id          TEXT PRIMARY KEY,
      template_id TEXT NOT NULL CHECK (length(template_id) > 0),
      name        TEXT NOT NULL CHECK (length(trim(name)) > 0),
      started_at  INTEGER NOT NULL,
      archived_at INTEGER CHECK (archived_at IS NULL OR archived_at >= started_at)
    )''',
  "ALTER TABLE exercises ADD COLUMN level TEXT CHECK (level IS NULL OR level IN ('beginner','intermediate','expert'))",
  "ALTER TABLE exercises ADD COLUMN mechanic TEXT CHECK (mechanic IS NULL OR mechanic IN ('compound','isolation'))",
  'ALTER TABLE exercises ADD COLUMN category TEXT',
  'ALTER TABLE exercises ADD COLUMN is_custom INTEGER NOT NULL DEFAULT 0 CHECK (is_custom IN (0, 1))',
  'ALTER TABLE exercises ADD COLUMN archived_at INTEGER',
  'ALTER TABLE exercises ADD COLUMN weight_step_kg REAL CHECK (weight_step_kg IS NULL OR weight_step_kg > 0)',
  'ALTER TABLE routines ADD COLUMN position INTEGER NOT NULL DEFAULT 0 CHECK (position >= 0)',
  'ALTER TABLE routines ADD COLUMN program_id TEXT REFERENCES programs(id) ON DELETE SET NULL',
  'ALTER TABLE routines ADD COLUMN program_day INTEGER CHECK (program_day IS NULL OR program_day >= 0)',
  'ALTER TABLE routine_exercises ADD COLUMN target_reps_max INTEGER CHECK (target_reps_max IS NULL OR target_reps_max >= target_reps)',
  'ALTER TABLE routine_exercises ADD COLUMN target_rpe REAL CHECK (target_rpe IS NULL OR (target_rpe >= 5 AND target_rpe <= 10))',
  "ALTER TABLE routine_exercises ADD COLUMN progression TEXT CHECK (progression IS NULL OR progression IN ('none','linear','double','rpe','top_set'))",
  'ALTER TABLE routine_exercises ADD COLUMN warmup_sets INTEGER NOT NULL DEFAULT 0 CHECK (warmup_sets BETWEEN 0 AND 10)',
  'ALTER TABLE routine_exercises ADD COLUMN set_rest_seconds TEXT',
  'ALTER TABLE routine_exercises ADD COLUMN next_rest_seconds INTEGER CHECK (next_rest_seconds IS NULL OR next_rest_seconds BETWEEN 0 AND 900)',
  'ALTER TABLE workout_sessions ADD COLUMN name TEXT',
  'ALTER TABLE workout_sessions ADD COLUMN paused_at INTEGER',
  'ALTER TABLE workout_sessions ADD COLUMN paused_seconds INTEGER NOT NULL DEFAULT 0 CHECK (paused_seconds >= 0)',
  'ALTER TABLE workout_sessions ADD COLUMN last_active_at INTEGER',
  'ALTER TABLE workout_sessions ADD COLUMN deleted_at INTEGER',
  "ALTER TABLE set_entries ADD COLUMN set_type TEXT NOT NULL DEFAULT 'normal' CHECK (set_type IN ('normal','warmup','drop','failure'))",
  "ALTER TABLE set_entries ADD COLUMN effort TEXT CHECK (effort IS NULL OR effort IN ('easy','good','hard'))",
  'ALTER TABLE set_entries ADD COLUMN logged_at INTEGER',
  'ALTER TABLE set_entries ADD COLUMN occurrence INTEGER NOT NULL DEFAULT 0 CHECK (occurrence >= 0)',
  "UPDATE exercises SET is_custom = 1 WHERE id NOT LIKE 'seed-%' AND id NOT LIKE 'fedb-%'",
  'UPDATE routines SET position = (SELECT COUNT(*) FROM routines r2 WHERE r2.created_at > routines.created_at OR (r2.created_at = routines.created_at AND r2.id < routines.id))',
  'UPDATE workout_sessions SET last_active_at = COALESCE(finished_at, date)',
  'UPDATE workout_sessions SET name = (SELECT r.name FROM routines r WHERE r.id = workout_sessions.routine_id) WHERE routine_id IS NOT NULL',
  'UPDATE set_entries SET logged_at = (SELECT w.date FROM workout_sessions w WHERE w.id = set_entries.session_id)',
  'CREATE INDEX idx_routines_program ON routines(program_id)',
  'CREATE INDEX idx_set_entries_exercise_logged ON set_entries(exercise_id, logged_at)',
];
