// Frozen copy of schema version 7: what a fresh install runs
// (`DatabaseHelper.schema`: the tables, the one `sync_state` row and the
// change-tracking triggers) and what the v6 → v7 upgrade runs
// (`DatabaseHelper.migrations[7]`), taken from the registries before v7
// shipped. Never edit it, for the reason `schema_v4.dart` gives: a change
// to a `since: 7` column, or to a trigger, goes in a new version instead
// (a later version drops and recreates the triggers it changes).

/// The triggers, generated from `SyncSchema` (`SyncTriggers.create(7)`).
const triggersV7 = [
  """
    CREATE TRIGGER sync_exercises_insert AFTER INSERT ON exercises
      WHEN NEW.is_custom = 1 AND (SELECT applying_remote FROM sync_state WHERE id = 1) = 0 BEGIN
        UPDATE exercises SET updated_at = MAX(MAX(MIN((SELECT hlc FROM sync_state WHERE id = 1) + 1, CAST((julianday('now') - 2440587.5) * 86400000 AS INTEGER) + 43200000), CAST((julianday('now') - 2440587.5) * 86400000 AS INTEGER)), 0 + 1) WHERE rowid = NEW.rowid;
        UPDATE sync_state SET hlc = MAX(hlc, COALESCE((SELECT updated_at FROM exercises WHERE rowid = NEW.rowid), 0)) WHERE id = 1;
        DELETE FROM sync_outbox WHERE entity = 'exercise' AND entity_id = NEW.id AND (SELECT owner_uid FROM sync_state WHERE id = 1) IS NOT NULL;
        INSERT INTO sync_outbox (entity, entity_id, queued_at) SELECT 'exercise', NEW.id, CAST((julianday('now') - 2440587.5) * 86400000 AS INTEGER) WHERE (SELECT owner_uid FROM sync_state WHERE id = 1) IS NOT NULL;
       
      END""",
  """
    CREATE TRIGGER sync_exercises_update AFTER UPDATE OF name, muscle_group, equipment_type, notes, is_unilateral, weaker_side, level, mechanic, category, is_custom, archived_at, weight_step_kg, tracking, bodyweight_factor, load_count, primary_muscles, secondary_muscles, unit_override ON exercises
      WHEN (SELECT applying_remote FROM sync_state WHERE id = 1) = 0 AND (OLD.name IS NOT NEW.name OR OLD.muscle_group IS NOT NEW.muscle_group OR OLD.equipment_type IS NOT NEW.equipment_type OR OLD.notes IS NOT NEW.notes OR OLD.is_unilateral IS NOT NEW.is_unilateral OR OLD.weaker_side IS NOT NEW.weaker_side OR OLD.level IS NOT NEW.level OR OLD.mechanic IS NOT NEW.mechanic OR OLD.category IS NOT NEW.category OR OLD.is_custom IS NOT NEW.is_custom OR OLD.archived_at IS NOT NEW.archived_at OR OLD.weight_step_kg IS NOT NEW.weight_step_kg OR OLD.tracking IS NOT NEW.tracking OR OLD.bodyweight_factor IS NOT NEW.bodyweight_factor OR OLD.load_count IS NOT NEW.load_count OR OLD.primary_muscles IS NOT NEW.primary_muscles OR OLD.secondary_muscles IS NOT NEW.secondary_muscles OR OLD.unit_override IS NOT NEW.unit_override) BEGIN
        UPDATE exercises SET updated_at = MAX(MAX(MIN((SELECT hlc FROM sync_state WHERE id = 1) + 1, CAST((julianday('now') - 2440587.5) * 86400000 AS INTEGER) + 43200000), CAST((julianday('now') - 2440587.5) * 86400000 AS INTEGER)), OLD.updated_at + 1) WHERE rowid = NEW.rowid;
        UPDATE sync_state SET hlc = MAX(hlc, COALESCE((SELECT updated_at FROM exercises WHERE rowid = NEW.rowid), 0)) WHERE id = 1;
        DELETE FROM sync_outbox WHERE entity = 'exercise' AND entity_id = NEW.id AND (SELECT owner_uid FROM sync_state WHERE id = 1) IS NOT NULL;
        INSERT INTO sync_outbox (entity, entity_id, queued_at) SELECT 'exercise', NEW.id, CAST((julianday('now') - 2440587.5) * 86400000 AS INTEGER) WHERE (SELECT owner_uid FROM sync_state WHERE id = 1) IS NOT NULL;
       
      END""",
  """
    CREATE TRIGGER sync_exercises_delete AFTER DELETE ON exercises
      WHEN (SELECT applying_remote FROM sync_state WHERE id = 1) = 0 BEGIN
        DELETE FROM sync_tombstones WHERE entity = 'exercise' AND entity_id = OLD.id;
        INSERT INTO sync_tombstones (entity, entity_id, deleted_at) VALUES ('exercise', OLD.id, MAX(MAX(MIN((SELECT hlc FROM sync_state WHERE id = 1) + 1, CAST((julianday('now') - 2440587.5) * 86400000 AS INTEGER) + 43200000), CAST((julianday('now') - 2440587.5) * 86400000 AS INTEGER)), OLD.updated_at + 1));
        UPDATE sync_state SET hlc = MAX(hlc, COALESCE((SELECT deleted_at FROM sync_tombstones WHERE entity = 'exercise' AND entity_id = OLD.id), 0)) WHERE id = 1;
        DELETE FROM sync_outbox WHERE entity = 'exercise' AND entity_id = OLD.id AND (SELECT owner_uid FROM sync_state WHERE id = 1) IS NOT NULL;
        INSERT INTO sync_outbox (entity, entity_id, queued_at) SELECT 'exercise', OLD.id, CAST((julianday('now') - 2440587.5) * 86400000 AS INTEGER) WHERE (SELECT owner_uid FROM sync_state WHERE id = 1) IS NOT NULL;
       
      END""",
  """
    CREATE TRIGGER sync_programs_insert AFTER INSERT ON programs
      WHEN (SELECT applying_remote FROM sync_state WHERE id = 1) = 0 BEGIN
        UPDATE programs SET updated_at = MAX(MAX(MIN((SELECT hlc FROM sync_state WHERE id = 1) + 1, CAST((julianday('now') - 2440587.5) * 86400000 AS INTEGER) + 43200000), CAST((julianday('now') - 2440587.5) * 86400000 AS INTEGER)), 0 + 1) WHERE rowid = NEW.rowid;
        UPDATE sync_state SET hlc = MAX(hlc, COALESCE((SELECT updated_at FROM programs WHERE rowid = NEW.rowid), 0)) WHERE id = 1;
        DELETE FROM sync_outbox WHERE entity = 'program' AND entity_id = NEW.id AND (SELECT owner_uid FROM sync_state WHERE id = 1) IS NOT NULL;
        INSERT INTO sync_outbox (entity, entity_id, queued_at) SELECT 'program', NEW.id, CAST((julianday('now') - 2440587.5) * 86400000 AS INTEGER) WHERE (SELECT owner_uid FROM sync_state WHERE id = 1) IS NOT NULL;
       
      END""",
  """
    CREATE TRIGGER sync_programs_update AFTER UPDATE OF template_id, name, started_at, archived_at ON programs
      WHEN (SELECT applying_remote FROM sync_state WHERE id = 1) = 0 AND (OLD.template_id IS NOT NEW.template_id OR OLD.name IS NOT NEW.name OR OLD.started_at IS NOT NEW.started_at OR OLD.archived_at IS NOT NEW.archived_at) BEGIN
        UPDATE programs SET updated_at = MAX(MAX(MIN((SELECT hlc FROM sync_state WHERE id = 1) + 1, CAST((julianday('now') - 2440587.5) * 86400000 AS INTEGER) + 43200000), CAST((julianday('now') - 2440587.5) * 86400000 AS INTEGER)), OLD.updated_at + 1) WHERE rowid = NEW.rowid;
        UPDATE sync_state SET hlc = MAX(hlc, COALESCE((SELECT updated_at FROM programs WHERE rowid = NEW.rowid), 0)) WHERE id = 1;
        DELETE FROM sync_outbox WHERE entity = 'program' AND entity_id = NEW.id AND (SELECT owner_uid FROM sync_state WHERE id = 1) IS NOT NULL;
        INSERT INTO sync_outbox (entity, entity_id, queued_at) SELECT 'program', NEW.id, CAST((julianday('now') - 2440587.5) * 86400000 AS INTEGER) WHERE (SELECT owner_uid FROM sync_state WHERE id = 1) IS NOT NULL;
       
      END""",
  """
    CREATE TRIGGER sync_programs_delete AFTER DELETE ON programs
      WHEN (SELECT applying_remote FROM sync_state WHERE id = 1) = 0 BEGIN
        DELETE FROM sync_tombstones WHERE entity = 'program' AND entity_id = OLD.id;
        INSERT INTO sync_tombstones (entity, entity_id, deleted_at) VALUES ('program', OLD.id, MAX(MAX(MIN((SELECT hlc FROM sync_state WHERE id = 1) + 1, CAST((julianday('now') - 2440587.5) * 86400000 AS INTEGER) + 43200000), CAST((julianday('now') - 2440587.5) * 86400000 AS INTEGER)), OLD.updated_at + 1));
        UPDATE sync_state SET hlc = MAX(hlc, COALESCE((SELECT deleted_at FROM sync_tombstones WHERE entity = 'program' AND entity_id = OLD.id), 0)) WHERE id = 1;
        DELETE FROM sync_outbox WHERE entity = 'program' AND entity_id = OLD.id AND (SELECT owner_uid FROM sync_state WHERE id = 1) IS NOT NULL;
        INSERT INTO sync_outbox (entity, entity_id, queued_at) SELECT 'program', OLD.id, CAST((julianday('now') - 2440587.5) * 86400000 AS INTEGER) WHERE (SELECT owner_uid FROM sync_state WHERE id = 1) IS NOT NULL;
       
      END""",
  """
    CREATE TRIGGER sync_routines_insert AFTER INSERT ON routines
      WHEN (SELECT applying_remote FROM sync_state WHERE id = 1) = 0 BEGIN
        UPDATE routines SET updated_at = MAX(MAX(MIN((SELECT hlc FROM sync_state WHERE id = 1) + 1, CAST((julianday('now') - 2440587.5) * 86400000 AS INTEGER) + 43200000), CAST((julianday('now') - 2440587.5) * 86400000 AS INTEGER)), 0 + 1) WHERE rowid = NEW.rowid;
        UPDATE sync_state SET hlc = MAX(hlc, COALESCE((SELECT updated_at FROM routines WHERE rowid = NEW.rowid), 0)) WHERE id = 1;
        DELETE FROM sync_outbox WHERE entity = 'routine' AND entity_id = NEW.id AND (SELECT owner_uid FROM sync_state WHERE id = 1) IS NOT NULL;
        INSERT INTO sync_outbox (entity, entity_id, queued_at) SELECT 'routine', NEW.id, CAST((julianday('now') - 2440587.5) * 86400000 AS INTEGER) WHERE (SELECT owner_uid FROM sync_state WHERE id = 1) IS NOT NULL;
       
      END""",
  """
    CREATE TRIGGER sync_routines_update AFTER UPDATE OF name, created_at, position, program_id, program_day, folder ON routines
      WHEN (SELECT applying_remote FROM sync_state WHERE id = 1) = 0 AND (OLD.name IS NOT NEW.name OR OLD.created_at IS NOT NEW.created_at OR OLD.position IS NOT NEW.position OR OLD.program_id IS NOT NEW.program_id OR OLD.program_day IS NOT NEW.program_day OR OLD.folder IS NOT NEW.folder) BEGIN
        UPDATE routines SET updated_at = MAX(MAX(MIN((SELECT hlc FROM sync_state WHERE id = 1) + 1, CAST((julianday('now') - 2440587.5) * 86400000 AS INTEGER) + 43200000), CAST((julianday('now') - 2440587.5) * 86400000 AS INTEGER)), OLD.updated_at + 1) WHERE rowid = NEW.rowid;
        UPDATE sync_state SET hlc = MAX(hlc, COALESCE((SELECT updated_at FROM routines WHERE rowid = NEW.rowid), 0)) WHERE id = 1;
        DELETE FROM sync_outbox WHERE entity = 'routine' AND entity_id = NEW.id AND (SELECT owner_uid FROM sync_state WHERE id = 1) IS NOT NULL;
        INSERT INTO sync_outbox (entity, entity_id, queued_at) SELECT 'routine', NEW.id, CAST((julianday('now') - 2440587.5) * 86400000 AS INTEGER) WHERE (SELECT owner_uid FROM sync_state WHERE id = 1) IS NOT NULL;
       
      END""",
  """
    CREATE TRIGGER sync_routines_delete AFTER DELETE ON routines
      WHEN (SELECT applying_remote FROM sync_state WHERE id = 1) = 0 BEGIN
        DELETE FROM sync_tombstones WHERE entity = 'routine' AND entity_id = OLD.id;
        INSERT INTO sync_tombstones (entity, entity_id, deleted_at) VALUES ('routine', OLD.id, MAX(MAX(MIN((SELECT hlc FROM sync_state WHERE id = 1) + 1, CAST((julianday('now') - 2440587.5) * 86400000 AS INTEGER) + 43200000), CAST((julianday('now') - 2440587.5) * 86400000 AS INTEGER)), OLD.updated_at + 1));
        UPDATE sync_state SET hlc = MAX(hlc, COALESCE((SELECT deleted_at FROM sync_tombstones WHERE entity = 'routine' AND entity_id = OLD.id), 0)) WHERE id = 1;
        DELETE FROM sync_outbox WHERE entity = 'routine' AND entity_id = OLD.id AND (SELECT owner_uid FROM sync_state WHERE id = 1) IS NOT NULL;
        INSERT INTO sync_outbox (entity, entity_id, queued_at) SELECT 'routine', OLD.id, CAST((julianday('now') - 2440587.5) * 86400000 AS INTEGER) WHERE (SELECT owner_uid FROM sync_state WHERE id = 1) IS NOT NULL;
       
      END""",
  """
    CREATE TRIGGER sync_routine_exercises_insert AFTER INSERT ON routine_exercises
      WHEN (SELECT applying_remote FROM sync_state WHERE id = 1) = 0 BEGIN
        UPDATE routines SET updated_at = MAX(MAX(MIN((SELECT hlc FROM sync_state WHERE id = 1) + 1, CAST((julianday('now') - 2440587.5) * 86400000 AS INTEGER) + 43200000), CAST((julianday('now') - 2440587.5) * 86400000 AS INTEGER)), updated_at + 1) WHERE id = NEW.routine_id;
        UPDATE sync_state SET hlc = MAX(hlc, COALESCE((SELECT updated_at FROM routines WHERE id = NEW.routine_id), 0)) WHERE id = 1;
        DELETE FROM sync_outbox WHERE entity = 'routine' AND entity_id = NEW.routine_id AND (SELECT owner_uid FROM sync_state WHERE id = 1) IS NOT NULL AND EXISTS (SELECT 1 FROM routines WHERE id = NEW.routine_id);
        INSERT INTO sync_outbox (entity, entity_id, queued_at) SELECT 'routine', NEW.routine_id, CAST((julianday('now') - 2440587.5) * 86400000 AS INTEGER) WHERE (SELECT owner_uid FROM sync_state WHERE id = 1) IS NOT NULL AND EXISTS (SELECT 1 FROM routines WHERE id = NEW.routine_id);
       
      END""",
  """
    CREATE TRIGGER sync_routine_exercises_update AFTER UPDATE OF routine_id, exercise_id, target_sets, target_reps, target_weight, target_duration_seconds, target_distance_m, order_in_routine, rest_seconds, target_reps_max, target_rpe, progression, warmup_sets, set_rest_seconds, next_rest_seconds, superset_group, set_plan, training_max_kg ON routine_exercises
      WHEN (SELECT applying_remote FROM sync_state WHERE id = 1) = 0 AND (OLD.routine_id IS NOT NEW.routine_id OR OLD.exercise_id IS NOT NEW.exercise_id OR OLD.target_sets IS NOT NEW.target_sets OR OLD.target_reps IS NOT NEW.target_reps OR OLD.target_weight IS NOT NEW.target_weight OR OLD.target_duration_seconds IS NOT NEW.target_duration_seconds OR OLD.target_distance_m IS NOT NEW.target_distance_m OR OLD.order_in_routine IS NOT NEW.order_in_routine OR OLD.rest_seconds IS NOT NEW.rest_seconds OR OLD.target_reps_max IS NOT NEW.target_reps_max OR OLD.target_rpe IS NOT NEW.target_rpe OR OLD.progression IS NOT NEW.progression OR OLD.warmup_sets IS NOT NEW.warmup_sets OR OLD.set_rest_seconds IS NOT NEW.set_rest_seconds OR OLD.next_rest_seconds IS NOT NEW.next_rest_seconds OR OLD.superset_group IS NOT NEW.superset_group OR OLD.set_plan IS NOT NEW.set_plan OR OLD.training_max_kg IS NOT NEW.training_max_kg) BEGIN
        UPDATE routines SET updated_at = MAX(MAX(MIN((SELECT hlc FROM sync_state WHERE id = 1) + 1, CAST((julianday('now') - 2440587.5) * 86400000 AS INTEGER) + 43200000), CAST((julianday('now') - 2440587.5) * 86400000 AS INTEGER)), updated_at + 1) WHERE id = NEW.routine_id;
        UPDATE sync_state SET hlc = MAX(hlc, COALESCE((SELECT updated_at FROM routines WHERE id = NEW.routine_id), 0)) WHERE id = 1;
        DELETE FROM sync_outbox WHERE entity = 'routine' AND entity_id = NEW.routine_id AND (SELECT owner_uid FROM sync_state WHERE id = 1) IS NOT NULL AND EXISTS (SELECT 1 FROM routines WHERE id = NEW.routine_id);
        INSERT INTO sync_outbox (entity, entity_id, queued_at) SELECT 'routine', NEW.routine_id, CAST((julianday('now') - 2440587.5) * 86400000 AS INTEGER) WHERE (SELECT owner_uid FROM sync_state WHERE id = 1) IS NOT NULL AND EXISTS (SELECT 1 FROM routines WHERE id = NEW.routine_id);
        UPDATE routines SET updated_at = MAX(MAX(MIN((SELECT hlc FROM sync_state WHERE id = 1) + 1, CAST((julianday('now') - 2440587.5) * 86400000 AS INTEGER) + 43200000), CAST((julianday('now') - 2440587.5) * 86400000 AS INTEGER)), updated_at + 1) WHERE id = OLD.routine_id AND OLD.routine_id <> NEW.routine_id;
        UPDATE sync_state SET hlc = MAX(hlc, COALESCE((SELECT updated_at FROM routines WHERE id = OLD.routine_id), 0)) WHERE id = 1 AND OLD.routine_id <> NEW.routine_id;
        DELETE FROM sync_outbox WHERE entity = 'routine' AND entity_id = OLD.routine_id AND (SELECT owner_uid FROM sync_state WHERE id = 1) IS NOT NULL AND EXISTS (SELECT 1 FROM routines WHERE id = OLD.routine_id) AND OLD.routine_id <> NEW.routine_id;
        INSERT INTO sync_outbox (entity, entity_id, queued_at) SELECT 'routine', OLD.routine_id, CAST((julianday('now') - 2440587.5) * 86400000 AS INTEGER) WHERE (SELECT owner_uid FROM sync_state WHERE id = 1) IS NOT NULL AND EXISTS (SELECT 1 FROM routines WHERE id = OLD.routine_id) AND OLD.routine_id <> NEW.routine_id;
       
      END""",
  """
    CREATE TRIGGER sync_routine_exercises_delete AFTER DELETE ON routine_exercises
      WHEN (SELECT applying_remote FROM sync_state WHERE id = 1) = 0 BEGIN
        UPDATE routines SET updated_at = MAX(MAX(MIN((SELECT hlc FROM sync_state WHERE id = 1) + 1, CAST((julianday('now') - 2440587.5) * 86400000 AS INTEGER) + 43200000), CAST((julianday('now') - 2440587.5) * 86400000 AS INTEGER)), updated_at + 1) WHERE id = OLD.routine_id;
        UPDATE sync_state SET hlc = MAX(hlc, COALESCE((SELECT updated_at FROM routines WHERE id = OLD.routine_id), 0)) WHERE id = 1;
        DELETE FROM sync_outbox WHERE entity = 'routine' AND entity_id = OLD.routine_id AND (SELECT owner_uid FROM sync_state WHERE id = 1) IS NOT NULL AND EXISTS (SELECT 1 FROM routines WHERE id = OLD.routine_id);
        INSERT INTO sync_outbox (entity, entity_id, queued_at) SELECT 'routine', OLD.routine_id, CAST((julianday('now') - 2440587.5) * 86400000 AS INTEGER) WHERE (SELECT owner_uid FROM sync_state WHERE id = 1) IS NOT NULL AND EXISTS (SELECT 1 FROM routines WHERE id = OLD.routine_id);
       
      END""",
  """
    CREATE TRIGGER sync_workout_sessions_insert AFTER INSERT ON workout_sessions
      WHEN (SELECT applying_remote FROM sync_state WHERE id = 1) = 0 BEGIN
        UPDATE workout_sessions SET updated_at = MAX(MAX(MIN((SELECT hlc FROM sync_state WHERE id = 1) + 1, CAST((julianday('now') - 2440587.5) * 86400000 AS INTEGER) + 43200000), CAST((julianday('now') - 2440587.5) * 86400000 AS INTEGER)), 0 + 1) WHERE rowid = NEW.rowid;
        UPDATE sync_state SET hlc = MAX(hlc, COALESCE((SELECT updated_at FROM workout_sessions WHERE rowid = NEW.rowid), 0)) WHERE id = 1;
        DELETE FROM sync_outbox WHERE entity = 'session' AND entity_id = NEW.id AND (SELECT owner_uid FROM sync_state WHERE id = 1) IS NOT NULL;
        INSERT INTO sync_outbox (entity, entity_id, queued_at) SELECT 'session', NEW.id, CAST((julianday('now') - 2440587.5) * 86400000 AS INTEGER) WHERE (SELECT owner_uid FROM sync_state WHERE id = 1) IS NOT NULL;
       
      END""",
  """
    CREATE TRIGGER sync_workout_sessions_update AFTER UPDATE OF date, duration_seconds, routine_id, finished_at, name, paused_at, paused_seconds, deleted_at, import_source, import_key, notes, device_id ON workout_sessions
      WHEN (SELECT applying_remote FROM sync_state WHERE id = 1) = 0 AND (OLD.date IS NOT NEW.date OR OLD.duration_seconds IS NOT NEW.duration_seconds OR OLD.routine_id IS NOT NEW.routine_id OR OLD.finished_at IS NOT NEW.finished_at OR OLD.name IS NOT NEW.name OR OLD.paused_at IS NOT NEW.paused_at OR OLD.paused_seconds IS NOT NEW.paused_seconds OR OLD.deleted_at IS NOT NEW.deleted_at OR OLD.import_source IS NOT NEW.import_source OR OLD.import_key IS NOT NEW.import_key OR OLD.notes IS NOT NEW.notes OR OLD.device_id IS NOT NEW.device_id) BEGIN
        UPDATE workout_sessions SET updated_at = MAX(MAX(MIN((SELECT hlc FROM sync_state WHERE id = 1) + 1, CAST((julianday('now') - 2440587.5) * 86400000 AS INTEGER) + 43200000), CAST((julianday('now') - 2440587.5) * 86400000 AS INTEGER)), OLD.updated_at + 1) WHERE rowid = NEW.rowid;
        UPDATE sync_state SET hlc = MAX(hlc, COALESCE((SELECT updated_at FROM workout_sessions WHERE rowid = NEW.rowid), 0)) WHERE id = 1;
        DELETE FROM sync_outbox WHERE entity = 'session' AND entity_id = NEW.id AND (SELECT owner_uid FROM sync_state WHERE id = 1) IS NOT NULL;
        INSERT INTO sync_outbox (entity, entity_id, queued_at) SELECT 'session', NEW.id, CAST((julianday('now') - 2440587.5) * 86400000 AS INTEGER) WHERE (SELECT owner_uid FROM sync_state WHERE id = 1) IS NOT NULL;
       
      END""",
  """
    CREATE TRIGGER sync_workout_sessions_delete AFTER DELETE ON workout_sessions
      WHEN (SELECT applying_remote FROM sync_state WHERE id = 1) = 0 BEGIN
        DELETE FROM sync_tombstones WHERE entity = 'session' AND entity_id = OLD.id;
        INSERT INTO sync_tombstones (entity, entity_id, deleted_at) VALUES ('session', OLD.id, MAX(MAX(MIN((SELECT hlc FROM sync_state WHERE id = 1) + 1, CAST((julianday('now') - 2440587.5) * 86400000 AS INTEGER) + 43200000), CAST((julianday('now') - 2440587.5) * 86400000 AS INTEGER)), OLD.updated_at + 1));
        UPDATE sync_state SET hlc = MAX(hlc, COALESCE((SELECT deleted_at FROM sync_tombstones WHERE entity = 'session' AND entity_id = OLD.id), 0)) WHERE id = 1;
        DELETE FROM sync_outbox WHERE entity = 'session' AND entity_id = OLD.id AND (SELECT owner_uid FROM sync_state WHERE id = 1) IS NOT NULL;
        INSERT INTO sync_outbox (entity, entity_id, queued_at) SELECT 'session', OLD.id, CAST((julianday('now') - 2440587.5) * 86400000 AS INTEGER) WHERE (SELECT owner_uid FROM sync_state WHERE id = 1) IS NOT NULL;
       
      END""",
  """
    CREATE TRIGGER sync_set_entries_insert AFTER INSERT ON set_entries
      WHEN (SELECT applying_remote FROM sync_state WHERE id = 1) = 0 BEGIN
        UPDATE set_entries SET updated_at = MAX(MAX(MIN((SELECT hlc FROM sync_state WHERE id = 1) + 1, CAST((julianday('now') - 2440587.5) * 86400000 AS INTEGER) + 43200000), CAST((julianday('now') - 2440587.5) * 86400000 AS INTEGER)), 0 + 1) WHERE rowid = NEW.rowid;
        UPDATE sync_state SET hlc = MAX(hlc, COALESCE((SELECT updated_at FROM set_entries WHERE rowid = NEW.rowid), 0)) WHERE id = 1;
        DELETE FROM sync_outbox WHERE entity = 'set' AND entity_id = NEW.id AND (SELECT owner_uid FROM sync_state WHERE id = 1) IS NOT NULL;
        INSERT INTO sync_outbox (entity, entity_id, queued_at) SELECT 'set', NEW.id, CAST((julianday('now') - 2440587.5) * 86400000 AS INTEGER) WHERE (SELECT owner_uid FROM sync_state WHERE id = 1) IS NOT NULL;
       
      END""",
  """
    CREATE TRIGGER sync_set_entries_update AFTER UPDATE OF session_id, exercise_id, actual_reps, actual_weight, rpe, set_number, side, set_type, effort, logged_at, occurrence, superset_group, duration_seconds, distance_m ON set_entries
      WHEN (SELECT applying_remote FROM sync_state WHERE id = 1) = 0 AND (OLD.session_id IS NOT NEW.session_id OR OLD.exercise_id IS NOT NEW.exercise_id OR OLD.actual_reps IS NOT NEW.actual_reps OR OLD.actual_weight IS NOT NEW.actual_weight OR OLD.rpe IS NOT NEW.rpe OR OLD.set_number IS NOT NEW.set_number OR OLD.side IS NOT NEW.side OR OLD.set_type IS NOT NEW.set_type OR OLD.effort IS NOT NEW.effort OR OLD.logged_at IS NOT NEW.logged_at OR OLD.occurrence IS NOT NEW.occurrence OR OLD.superset_group IS NOT NEW.superset_group OR OLD.duration_seconds IS NOT NEW.duration_seconds OR OLD.distance_m IS NOT NEW.distance_m) BEGIN
        UPDATE set_entries SET updated_at = MAX(MAX(MIN((SELECT hlc FROM sync_state WHERE id = 1) + 1, CAST((julianday('now') - 2440587.5) * 86400000 AS INTEGER) + 43200000), CAST((julianday('now') - 2440587.5) * 86400000 AS INTEGER)), OLD.updated_at + 1) WHERE rowid = NEW.rowid;
        UPDATE sync_state SET hlc = MAX(hlc, COALESCE((SELECT updated_at FROM set_entries WHERE rowid = NEW.rowid), 0)) WHERE id = 1;
        DELETE FROM sync_outbox WHERE entity = 'set' AND entity_id = NEW.id AND (SELECT owner_uid FROM sync_state WHERE id = 1) IS NOT NULL;
        INSERT INTO sync_outbox (entity, entity_id, queued_at) SELECT 'set', NEW.id, CAST((julianday('now') - 2440587.5) * 86400000 AS INTEGER) WHERE (SELECT owner_uid FROM sync_state WHERE id = 1) IS NOT NULL;
       
      END""",
  """
    CREATE TRIGGER sync_set_entries_delete AFTER DELETE ON set_entries
      WHEN (SELECT applying_remote FROM sync_state WHERE id = 1) = 0 BEGIN
        DELETE FROM sync_tombstones WHERE entity = 'set' AND entity_id = OLD.id;
        INSERT INTO sync_tombstones (entity, entity_id, deleted_at) VALUES ('set', OLD.id, MAX(MAX(MIN((SELECT hlc FROM sync_state WHERE id = 1) + 1, CAST((julianday('now') - 2440587.5) * 86400000 AS INTEGER) + 43200000), CAST((julianday('now') - 2440587.5) * 86400000 AS INTEGER)), OLD.updated_at + 1));
        UPDATE sync_state SET hlc = MAX(hlc, COALESCE((SELECT deleted_at FROM sync_tombstones WHERE entity = 'set' AND entity_id = OLD.id), 0)) WHERE id = 1;
        DELETE FROM sync_outbox WHERE entity = 'set' AND entity_id = OLD.id AND (SELECT owner_uid FROM sync_state WHERE id = 1) IS NOT NULL;
        INSERT INTO sync_outbox (entity, entity_id, queued_at) SELECT 'set', OLD.id, CAST((julianday('now') - 2440587.5) * 86400000 AS INTEGER) WHERE (SELECT owner_uid FROM sync_state WHERE id = 1) IS NOT NULL;
       
      END""",
  """
    CREATE TRIGGER sync_goals_insert AFTER INSERT ON goals
      WHEN (SELECT applying_remote FROM sync_state WHERE id = 1) = 0 BEGIN
        UPDATE goals SET updated_at = MAX(MAX(MIN((SELECT hlc FROM sync_state WHERE id = 1) + 1, CAST((julianday('now') - 2440587.5) * 86400000 AS INTEGER) + 43200000), CAST((julianday('now') - 2440587.5) * 86400000 AS INTEGER)), 0 + 1) WHERE rowid = NEW.rowid;
        UPDATE sync_state SET hlc = MAX(hlc, COALESCE((SELECT updated_at FROM goals WHERE rowid = NEW.rowid), 0)) WHERE id = 1;
        DELETE FROM sync_outbox WHERE entity = 'goal' AND entity_id = NEW.id AND (SELECT owner_uid FROM sync_state WHERE id = 1) IS NOT NULL;
        INSERT INTO sync_outbox (entity, entity_id, queued_at) SELECT 'goal', NEW.id, CAST((julianday('now') - 2440587.5) * 86400000 AS INTEGER) WHERE (SELECT owner_uid FROM sync_state WHERE id = 1) IS NOT NULL;
       
      END""",
  """
    CREATE TRIGGER sync_goals_update AFTER UPDATE OF type, target_value, target_exercise_id ON goals
      WHEN (SELECT applying_remote FROM sync_state WHERE id = 1) = 0 AND (OLD.type IS NOT NEW.type OR OLD.target_value IS NOT NEW.target_value OR OLD.target_exercise_id IS NOT NEW.target_exercise_id) BEGIN
        UPDATE goals SET updated_at = MAX(MAX(MIN((SELECT hlc FROM sync_state WHERE id = 1) + 1, CAST((julianday('now') - 2440587.5) * 86400000 AS INTEGER) + 43200000), CAST((julianday('now') - 2440587.5) * 86400000 AS INTEGER)), OLD.updated_at + 1) WHERE rowid = NEW.rowid;
        UPDATE sync_state SET hlc = MAX(hlc, COALESCE((SELECT updated_at FROM goals WHERE rowid = NEW.rowid), 0)) WHERE id = 1;
        DELETE FROM sync_outbox WHERE entity = 'goal' AND entity_id = NEW.id AND (SELECT owner_uid FROM sync_state WHERE id = 1) IS NOT NULL;
        INSERT INTO sync_outbox (entity, entity_id, queued_at) SELECT 'goal', NEW.id, CAST((julianday('now') - 2440587.5) * 86400000 AS INTEGER) WHERE (SELECT owner_uid FROM sync_state WHERE id = 1) IS NOT NULL;
       
      END""",
  """
    CREATE TRIGGER sync_goals_delete AFTER DELETE ON goals
      WHEN (SELECT applying_remote FROM sync_state WHERE id = 1) = 0 BEGIN
        DELETE FROM sync_tombstones WHERE entity = 'goal' AND entity_id = OLD.id;
        INSERT INTO sync_tombstones (entity, entity_id, deleted_at) VALUES ('goal', OLD.id, MAX(MAX(MIN((SELECT hlc FROM sync_state WHERE id = 1) + 1, CAST((julianday('now') - 2440587.5) * 86400000 AS INTEGER) + 43200000), CAST((julianday('now') - 2440587.5) * 86400000 AS INTEGER)), OLD.updated_at + 1));
        UPDATE sync_state SET hlc = MAX(hlc, COALESCE((SELECT deleted_at FROM sync_tombstones WHERE entity = 'goal' AND entity_id = OLD.id), 0)) WHERE id = 1;
        DELETE FROM sync_outbox WHERE entity = 'goal' AND entity_id = OLD.id AND (SELECT owner_uid FROM sync_state WHERE id = 1) IS NOT NULL;
        INSERT INTO sync_outbox (entity, entity_id, queued_at) SELECT 'goal', OLD.id, CAST((julianday('now') - 2440587.5) * 86400000 AS INTEGER) WHERE (SELECT owner_uid FROM sync_state WHERE id = 1) IS NOT NULL;
       
      END""",
  """
    CREATE TRIGGER sync_body_measurements_insert AFTER INSERT ON body_measurements
      WHEN (SELECT applying_remote FROM sync_state WHERE id = 1) = 0 BEGIN
        UPDATE body_measurements SET updated_at = MAX(MAX(MIN((SELECT hlc FROM sync_state WHERE id = 1) + 1, CAST((julianday('now') - 2440587.5) * 86400000 AS INTEGER) + 43200000), CAST((julianday('now') - 2440587.5) * 86400000 AS INTEGER)), 0 + 1) WHERE rowid = NEW.rowid;
        UPDATE sync_state SET hlc = MAX(hlc, COALESCE((SELECT updated_at FROM body_measurements WHERE rowid = NEW.rowid), 0)) WHERE id = 1;
        DELETE FROM sync_outbox WHERE entity = 'measurement' AND entity_id = NEW.id AND (SELECT owner_uid FROM sync_state WHERE id = 1) IS NOT NULL;
        INSERT INTO sync_outbox (entity, entity_id, queued_at) SELECT 'measurement', NEW.id, CAST((julianday('now') - 2440587.5) * 86400000 AS INTEGER) WHERE (SELECT owner_uid FROM sync_state WHERE id = 1) IS NOT NULL;
       
      END""",
  """
    CREATE TRIGGER sync_body_measurements_update AFTER UPDATE OF measured_at, kind, value, note ON body_measurements
      WHEN (SELECT applying_remote FROM sync_state WHERE id = 1) = 0 AND (OLD.measured_at IS NOT NEW.measured_at OR OLD.kind IS NOT NEW.kind OR OLD.value IS NOT NEW.value OR OLD.note IS NOT NEW.note) BEGIN
        UPDATE body_measurements SET updated_at = MAX(MAX(MIN((SELECT hlc FROM sync_state WHERE id = 1) + 1, CAST((julianday('now') - 2440587.5) * 86400000 AS INTEGER) + 43200000), CAST((julianday('now') - 2440587.5) * 86400000 AS INTEGER)), OLD.updated_at + 1) WHERE rowid = NEW.rowid;
        UPDATE sync_state SET hlc = MAX(hlc, COALESCE((SELECT updated_at FROM body_measurements WHERE rowid = NEW.rowid), 0)) WHERE id = 1;
        DELETE FROM sync_outbox WHERE entity = 'measurement' AND entity_id = NEW.id AND (SELECT owner_uid FROM sync_state WHERE id = 1) IS NOT NULL;
        INSERT INTO sync_outbox (entity, entity_id, queued_at) SELECT 'measurement', NEW.id, CAST((julianday('now') - 2440587.5) * 86400000 AS INTEGER) WHERE (SELECT owner_uid FROM sync_state WHERE id = 1) IS NOT NULL;
       
      END""",
  """
    CREATE TRIGGER sync_body_measurements_delete AFTER DELETE ON body_measurements
      WHEN (SELECT applying_remote FROM sync_state WHERE id = 1) = 0 BEGIN
        DELETE FROM sync_tombstones WHERE entity = 'measurement' AND entity_id = OLD.id;
        INSERT INTO sync_tombstones (entity, entity_id, deleted_at) VALUES ('measurement', OLD.id, MAX(MAX(MIN((SELECT hlc FROM sync_state WHERE id = 1) + 1, CAST((julianday('now') - 2440587.5) * 86400000 AS INTEGER) + 43200000), CAST((julianday('now') - 2440587.5) * 86400000 AS INTEGER)), OLD.updated_at + 1));
        UPDATE sync_state SET hlc = MAX(hlc, COALESCE((SELECT deleted_at FROM sync_tombstones WHERE entity = 'measurement' AND entity_id = OLD.id), 0)) WHERE id = 1;
        DELETE FROM sync_outbox WHERE entity = 'measurement' AND entity_id = OLD.id AND (SELECT owner_uid FROM sync_state WHERE id = 1) IS NOT NULL;
        INSERT INTO sync_outbox (entity, entity_id, queued_at) SELECT 'measurement', OLD.id, CAST((julianday('now') - 2440587.5) * 86400000 AS INTEGER) WHERE (SELECT owner_uid FROM sync_state WHERE id = 1) IS NOT NULL;
       
      END""",
  """
    CREATE TRIGGER sync_user_profile_insert AFTER INSERT ON user_profile
      WHEN (SELECT applying_remote FROM sync_state WHERE id = 1) = 0 BEGIN
        UPDATE user_profile SET updated_at = MAX(MAX(MIN((SELECT hlc FROM sync_state WHERE id = 1) + 1, CAST((julianday('now') - 2440587.5) * 86400000 AS INTEGER) + 43200000), CAST((julianday('now') - 2440587.5) * 86400000 AS INTEGER)), 0 + 1) WHERE rowid = NEW.rowid;
        UPDATE sync_state SET hlc = MAX(hlc, COALESCE((SELECT updated_at FROM user_profile WHERE rowid = NEW.rowid), 0)) WHERE id = 1;
        DELETE FROM sync_outbox WHERE entity = 'profile' AND entity_id = 'profile' AND (SELECT owner_uid FROM sync_state WHERE id = 1) IS NOT NULL;
        INSERT INTO sync_outbox (entity, entity_id, queued_at) SELECT 'profile', 'profile', CAST((julianday('now') - 2440587.5) * 86400000 AS INTEGER) WHERE (SELECT owner_uid FROM sync_state WHERE id = 1) IS NOT NULL;
       
      END""",
  """
    CREATE TRIGGER sync_user_profile_update AFTER UPDATE OF height_cm, weight_kg ON user_profile
      WHEN (SELECT applying_remote FROM sync_state WHERE id = 1) = 0 AND (OLD.height_cm IS NOT NEW.height_cm OR OLD.weight_kg IS NOT NEW.weight_kg) BEGIN
        UPDATE user_profile SET updated_at = MAX(MAX(MIN((SELECT hlc FROM sync_state WHERE id = 1) + 1, CAST((julianday('now') - 2440587.5) * 86400000 AS INTEGER) + 43200000), CAST((julianday('now') - 2440587.5) * 86400000 AS INTEGER)), OLD.updated_at + 1) WHERE rowid = NEW.rowid;
        UPDATE sync_state SET hlc = MAX(hlc, COALESCE((SELECT updated_at FROM user_profile WHERE rowid = NEW.rowid), 0)) WHERE id = 1;
        DELETE FROM sync_outbox WHERE entity = 'profile' AND entity_id = 'profile' AND (SELECT owner_uid FROM sync_state WHERE id = 1) IS NOT NULL;
        INSERT INTO sync_outbox (entity, entity_id, queued_at) SELECT 'profile', 'profile', CAST((julianday('now') - 2440587.5) * 86400000 AS INTEGER) WHERE (SELECT owner_uid FROM sync_state WHERE id = 1) IS NOT NULL;
       
      END""",
];

/// The v7 `CREATE` statements (whitespace aside: tests normalize it), the
/// `sync_state` row, then [triggersV7].
const schemaV7 = [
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
      weight_step_kg    REAL CHECK (weight_step_kg IS NULL OR weight_step_kg > 0),
      tracking          TEXT NOT NULL DEFAULT 'weightReps' CHECK (tracking IN ('weightReps','bodyweight','assisted','duration','cardio')),
      bodyweight_factor REAL NOT NULL DEFAULT 0 CHECK (bodyweight_factor BETWEEN 0 AND 1),
      load_count        INTEGER NOT NULL DEFAULT 1 CHECK (load_count IN (1, 2)),
      primary_muscles   TEXT,
      secondary_muscles TEXT,
      unit_override     TEXT CHECK (unit_override IS NULL OR unit_override IN ('kg','lb')),
      updated_at        INTEGER NOT NULL DEFAULT 0
    )''',
  '''
    CREATE TABLE programs (
      id          TEXT PRIMARY KEY,
      template_id TEXT NOT NULL CHECK (length(template_id) > 0),
      name        TEXT NOT NULL CHECK (length(trim(name)) > 0),
      started_at  INTEGER NOT NULL,
      archived_at INTEGER CHECK (archived_at IS NULL OR archived_at >= started_at),
      updated_at  INTEGER NOT NULL DEFAULT 0
    )''',
  '''
    CREATE TABLE routines (
      id          TEXT PRIMARY KEY,
      name        TEXT NOT NULL CHECK (length(trim(name)) > 0),
      created_at  INTEGER NOT NULL,
      position    INTEGER NOT NULL DEFAULT 0 CHECK (position >= 0),
      program_id  TEXT REFERENCES programs(id) ON DELETE SET NULL,
      program_day INTEGER CHECK (program_day IS NULL OR program_day >= 0),
      folder      TEXT CHECK (folder IS NULL OR length(trim(folder)) > 0),
      updated_at  INTEGER NOT NULL DEFAULT 0
    )''',
  'CREATE INDEX idx_routines_program ON routines(program_id)',
  '''
    CREATE TABLE routine_exercises (
      id                      TEXT PRIMARY KEY,
      routine_id              TEXT NOT NULL REFERENCES routines(id) ON DELETE CASCADE,
      exercise_id             TEXT NOT NULL REFERENCES exercises(id) ON DELETE RESTRICT,
      target_sets             INTEGER NOT NULL CHECK (target_sets > 0),
      target_reps             INTEGER NOT NULL CHECK (target_reps >= 0),
      target_weight           REAL NOT NULL CHECK (target_weight >= 0),
      order_in_routine        INTEGER NOT NULL CHECK (order_in_routine >= 0),
      rest_seconds            INTEGER NOT NULL DEFAULT 90 CHECK (rest_seconds BETWEEN 0 AND 900),
      target_reps_max         INTEGER CHECK (target_reps_max IS NULL OR target_reps_max >= target_reps),
      target_rpe              REAL CHECK (target_rpe IS NULL OR (target_rpe >= 5 AND target_rpe <= 10)),
      progression             TEXT CHECK (progression IS NULL OR progression IN ('none','linear','double','rpe','top_set')),
      warmup_sets             INTEGER NOT NULL DEFAULT 0 CHECK (warmup_sets BETWEEN 0 AND 10),
      set_rest_seconds        TEXT,
      next_rest_seconds       INTEGER CHECK (next_rest_seconds IS NULL OR next_rest_seconds BETWEEN 0 AND 900),
      superset_group          INTEGER CHECK (superset_group IS NULL OR superset_group >= 0),
      target_duration_seconds INTEGER CHECK (target_duration_seconds IS NULL OR target_duration_seconds > 0),
      target_distance_m       REAL CHECK (target_distance_m IS NULL OR target_distance_m > 0),
      set_plan                TEXT,
      training_max_kg         REAL CHECK (training_max_kg IS NULL OR training_max_kg > 0),
      CHECK (target_reps > 0 OR COALESCE(target_duration_seconds, 0) > 0 OR COALESCE(target_distance_m, 0) > 0)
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
      notes            TEXT,
      updated_at       INTEGER NOT NULL DEFAULT 0,
      device_id        TEXT
    )''',
  'CREATE INDEX idx_workout_sessions_date ON workout_sessions(date)',
  'CREATE UNIQUE INDEX idx_workout_sessions_import ON workout_sessions(import_source, import_key) WHERE import_key IS NOT NULL',
  'CREATE INDEX idx_workout_sessions_import_batch ON workout_sessions(import_batch) WHERE import_batch IS NOT NULL',
  '''
    CREATE TABLE set_entries (
      id               TEXT PRIMARY KEY,
      session_id       TEXT NOT NULL REFERENCES workout_sessions(id) ON DELETE CASCADE,
      exercise_id      TEXT NOT NULL REFERENCES exercises(id) ON DELETE RESTRICT,
      actual_reps      INTEGER NOT NULL CHECK (actual_reps >= 0),
      actual_weight    REAL NOT NULL CHECK (actual_weight >= 0),
      rpe              REAL CHECK (rpe IS NULL OR (rpe >= 1 AND rpe <= 10)),
      set_number       INTEGER NOT NULL CHECK (set_number > 0),
      side             TEXT CHECK (side IS NULL OR side IN ('left', 'right')),
      set_type         TEXT NOT NULL DEFAULT 'normal' CHECK (set_type IN ('normal','warmup','drop','failure')),
      effort           TEXT CHECK (effort IS NULL OR effort IN ('easy','good','hard')),
      logged_at        INTEGER,
      occurrence       INTEGER NOT NULL DEFAULT 0 CHECK (occurrence >= 0),
      superset_group   INTEGER CHECK (superset_group IS NULL OR superset_group >= 0),
      duration_seconds INTEGER CHECK (duration_seconds IS NULL OR duration_seconds > 0),
      distance_m       REAL CHECK (distance_m IS NULL OR distance_m > 0),
      updated_at       INTEGER NOT NULL DEFAULT 0,
      CHECK (actual_reps > 0 OR COALESCE(duration_seconds, 0) > 0 OR COALESCE(distance_m, 0) > 0)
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
      updated_at         INTEGER NOT NULL DEFAULT 0,
      CHECK (type <> 'targetOneRepMax' OR target_exercise_id IS NOT NULL)
    )''',
  '''
    CREATE TABLE user_profile (
      id         INTEGER PRIMARY KEY CHECK (id = 1),
      height_cm  REAL CHECK (height_cm IS NULL OR height_cm > 0),
      weight_kg  REAL CHECK (weight_kg IS NULL OR weight_kg > 0),
      updated_at INTEGER NOT NULL DEFAULT 0
    )''',
  '''
    CREATE TABLE exercise_aliases (
      source        TEXT NOT NULL CHECK (length(source) > 0),
      external_name TEXT NOT NULL COLLATE NOCASE CHECK (length(trim(external_name)) > 0),
      exercise_id   TEXT NOT NULL REFERENCES exercises(id) ON DELETE CASCADE,
      PRIMARY KEY (source, external_name)
    )''',
  'CREATE INDEX idx_exercise_aliases_exercise ON exercise_aliases(exercise_id)',
  '''
    CREATE TABLE body_measurements (
      id          TEXT PRIMARY KEY,
      measured_at INTEGER NOT NULL,
      kind        TEXT NOT NULL CHECK (kind IN ('weight','bodyFat','waist','chest','hips','arm','thigh','calf','neck','shoulders')),
      value       REAL NOT NULL CHECK (value > 0 AND value < 1000),
      note        TEXT,
      updated_at  INTEGER NOT NULL DEFAULT 0,
      CHECK (kind <> 'bodyFat' OR value <= 75)
    )''',
  'CREATE INDEX idx_body_measurements_kind_date ON body_measurements(kind, measured_at)',
  '''
    CREATE TABLE sync_state (
      id               INTEGER PRIMARY KEY CHECK (id = 1),
      device_id        TEXT,
      owner_uid        TEXT,
      applying_remote  INTEGER NOT NULL DEFAULT 0 CHECK (applying_remote IN (0, 1)),
      hlc              INTEGER NOT NULL DEFAULT 0,
      last_pulled_head INTEGER,
      budget_day       INTEGER,
      budget_used      INTEGER NOT NULL DEFAULT 0,
      last_health_at   INTEGER
    )''',
  '''
    CREATE TABLE sync_outbox (
      seq        INTEGER PRIMARY KEY AUTOINCREMENT,
      entity     TEXT NOT NULL CHECK (length(entity) > 0),
      entity_id  TEXT NOT NULL,
      queued_at  INTEGER NOT NULL,
      attempts   INTEGER NOT NULL DEFAULT 0,
      last_error TEXT,
      retry_at   INTEGER,
      UNIQUE (entity, entity_id)
    )''',
  '''
    CREATE TABLE sync_tombstones (
      entity     TEXT NOT NULL,
      entity_id  TEXT NOT NULL,
      deleted_at INTEGER NOT NULL,
      PRIMARY KEY (entity, entity_id)
    )''',
  '''
    CREATE TABLE sync_cursors (
      collection    TEXT PRIMARY KEY,
      server_micros INTEGER NOT NULL
    )''',
  '''
    CREATE TABLE sync_parked (
      entity         TEXT NOT NULL,
      entity_id      TEXT NOT NULL,
      doc            TEXT NOT NULL,
      doc_updated_at INTEGER NOT NULL,
      waiting_entity TEXT NOT NULL,
      waiting_id     TEXT NOT NULL,
      parked_at      INTEGER NOT NULL,
      PRIMARY KEY (entity, entity_id)
    )''',
  'INSERT INTO sync_state (id) VALUES (1)',
  ...triggersV7,
];

/// `DatabaseHelper.migrations[7]`: the sync bookkeeping tables, the new
/// columns in registry order, the backfills, dropping `users`, the
/// `sync_state` row, then [triggersV7].
const migrationV7 = [
  '''
    CREATE TABLE sync_state (
      id               INTEGER PRIMARY KEY CHECK (id = 1),
      device_id        TEXT,
      owner_uid        TEXT,
      applying_remote  INTEGER NOT NULL DEFAULT 0 CHECK (applying_remote IN (0, 1)),
      hlc              INTEGER NOT NULL DEFAULT 0,
      last_pulled_head INTEGER,
      budget_day       INTEGER,
      budget_used      INTEGER NOT NULL DEFAULT 0,
      last_health_at   INTEGER
    )''',
  '''
    CREATE TABLE sync_outbox (
      seq        INTEGER PRIMARY KEY AUTOINCREMENT,
      entity     TEXT NOT NULL CHECK (length(entity) > 0),
      entity_id  TEXT NOT NULL,
      queued_at  INTEGER NOT NULL,
      attempts   INTEGER NOT NULL DEFAULT 0,
      last_error TEXT,
      retry_at   INTEGER,
      UNIQUE (entity, entity_id)
    )''',
  '''
    CREATE TABLE sync_tombstones (
      entity     TEXT NOT NULL,
      entity_id  TEXT NOT NULL,
      deleted_at INTEGER NOT NULL,
      PRIMARY KEY (entity, entity_id)
    )''',
  '''
    CREATE TABLE sync_cursors (
      collection    TEXT PRIMARY KEY,
      server_micros INTEGER NOT NULL
    )''',
  '''
    CREATE TABLE sync_parked (
      entity         TEXT NOT NULL,
      entity_id      TEXT NOT NULL,
      doc            TEXT NOT NULL,
      doc_updated_at INTEGER NOT NULL,
      waiting_entity TEXT NOT NULL,
      waiting_id     TEXT NOT NULL,
      parked_at      INTEGER NOT NULL,
      PRIMARY KEY (entity, entity_id)
    )''',
  'ALTER TABLE exercises ADD COLUMN updated_at INTEGER NOT NULL DEFAULT 0',
  'ALTER TABLE programs ADD COLUMN updated_at INTEGER NOT NULL DEFAULT 0',
  'ALTER TABLE routines ADD COLUMN updated_at INTEGER NOT NULL DEFAULT 0',
  'ALTER TABLE workout_sessions ADD COLUMN updated_at INTEGER NOT NULL DEFAULT 0',
  'ALTER TABLE workout_sessions ADD COLUMN device_id TEXT',
  'ALTER TABLE set_entries ADD COLUMN updated_at INTEGER NOT NULL DEFAULT 0',
  'ALTER TABLE goals ADD COLUMN updated_at INTEGER NOT NULL DEFAULT 0',
  'ALTER TABLE user_profile ADD COLUMN updated_at INTEGER NOT NULL DEFAULT 0',
  'ALTER TABLE body_measurements ADD COLUMN updated_at INTEGER NOT NULL DEFAULT 0',
  "UPDATE exercises SET updated_at = CAST((julianday('now') - 2440587.5) * 86400000 AS INTEGER) WHERE updated_at = 0 AND (is_custom = 1 OR notes IS NOT NULL OR is_unilateral = 1 OR weaker_side IS NOT NULL OR archived_at IS NOT NULL OR weight_step_kg IS NOT NULL OR unit_override IS NOT NULL)",
  'UPDATE programs SET updated_at = MAX(1, started_at, COALESCE(archived_at, 0)) WHERE updated_at = 0',
  'UPDATE routines SET updated_at = MAX(1, created_at) WHERE updated_at = 0',
  'UPDATE workout_sessions SET updated_at = MAX(1, date, COALESCE(finished_at, 0), COALESCE(deleted_at, 0)) WHERE updated_at = 0',
  'UPDATE set_entries SET updated_at = MAX(1, COALESCE(logged_at, (SELECT w.date FROM workout_sessions w WHERE w.id = set_entries.session_id), 0)) WHERE updated_at = 0',
  "UPDATE goals SET updated_at = CAST((julianday('now') - 2440587.5) * 86400000 AS INTEGER) WHERE updated_at = 0",
  "UPDATE body_measurements SET updated_at = CAST((julianday('now') - 2440587.5) * 86400000 AS INTEGER) WHERE updated_at = 0",
  "UPDATE user_profile SET updated_at = CAST((julianday('now') - 2440587.5) * 86400000 AS INTEGER) WHERE updated_at = 0",
  'DROP TABLE IF EXISTS users',
  'INSERT INTO sync_state (id) VALUES (1)',
  ...triggersV7,
];
