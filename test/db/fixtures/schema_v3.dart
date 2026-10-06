// Frozen copy of `DatabaseHelper.schema` at schema version 3 (git tag
// `baseline-v3`). Never edit it: migration tests build a v3 database from it
// and upgrade that, so later schema changes are checked against what v3
// installs actually contain.

/// The v3 `CREATE` statements, verbatim.
const schemaV3 = [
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
