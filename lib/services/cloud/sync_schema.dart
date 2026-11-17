import 'dart:convert';

/// What the sync engine syncs, and how each local table maps onto a Firestore
/// document (money.md §3.5-3.6, engineering critic E8).
///
/// This registry is the one description the rest of sync is built from:
/// - the pull order and the per-entity conflict rules in `SyncEngine`;
/// - the document mapping for SQLite rows ([SyncCodec]);
/// - the column lists of the v7 change-tracking triggers
///   ([SyncEntitySpec.trackedColumns]), so a new column can't be forgotten
///   by one trigger.
///
/// `test/cloud/sync/sync_schema_test.dart` compares it with the live SQLite
/// schema: every table and column must either be synced here or listed as
/// local-only with a reason. A migration that adds a column fails that test
/// until the column is placed. Fields carry the schema version that adds
/// their column ([SyncField.since]), so fields for later migrations can be
/// described before the column exists.
enum SyncEntity {
  exercise,
  program,
  routine,
  session,
  set,
  goal,
  measurement,
  checkin,
  profile;

  /// The name stored in `sync_outbox.entity` and `sync_tombstones.entity`.
  String get key => name;

  static SyncEntity? fromKey(String key) {
    for (final e in values) {
      if (e.key == key) return e;
    }
    return null;
  }
}

/// A record's identity in the sync bookkeeping: `(entity, id)`.
class SyncKey {
  const SyncKey(this.entity, this.id);

  final SyncEntity entity;
  final String id;

  @override
  bool operator ==(Object other) => other is SyncKey && other.entity == entity && other.id == id;

  @override
  int get hashCode => Object.hash(entity, id);

  @override
  String toString() => '${entity.key}/$id';
}

/// How a column's value is held in the document.
enum SyncFieldType {
  text,
  integer,
  real,

  /// SQLite `INTEGER` 0/1, a document `bool`.
  boolean,

  /// SQLite `TEXT` holding JSON, the decoded list or map in the document.
  json,
}

/// What to do with a pulled record whose parent row isn't on this device.
enum MissingParent {
  /// Keep the document aside and retry after later pulls (the parent is on
  /// its way, for example in the other device's next batch).
  park,

  /// Insert a stand-in row from the names copied into the document. Used for
  /// exercises: another device may have a newer bundled library.
  placeholder,
}

/// What to do with a pulled record whose parent was deleted here.
enum DeletedParent {
  /// The record goes too, like `ON DELETE CASCADE`; its deletion is pushed.
  cascade,

  /// The reference is cleared, like `ON DELETE SET NULL`.
  setNull,

  /// Treated like a missing parent ([MissingParent.placeholder]).
  placeholder,
}

/// A field that points at another synced record.
class SyncRef {
  const SyncRef(
    this.target, {
    required this.whenMissing,
    required this.whenDeleted,
    this.copies = const {},
  });

  final SyncEntity target;
  final MissingParent whenMissing;
  final DeletedParent whenDeleted;

  /// Fields of the target copied into this document (document field → target
  /// field), so a device without the target can build a placeholder. They
  /// are read through a join and never written back to this row.
  final Map<String, String> copies;
}

class SyncField {
  const SyncField(
    this.column,
    this.name,
    this.type, {
    this.since = 1,
    this.required = false,
    this.ref,
    this.sticky = false,
    this.customOnly = false,
  });

  /// SQLite column.
  final String column;

  /// Document field.
  final String name;
  final SyncFieldType type;

  /// The schema version whose migration adds the column.
  final int since;

  /// `NOT NULL` without a default: a new row can't be inserted without it.
  final bool required;
  final SyncRef? ref;

  /// Once set, a pulled null never clears it (a session's `finishedAt`).
  final bool sticky;

  /// Only a custom exercise takes this field from the cloud; a library row
  /// keeps the bundled value.
  final bool customOnly;
}

/// Rows of a child table embedded in the parent's document, matched by their
/// own stable ids (routine items, critic E8: never delete and re-insert).
class SyncChildSpec {
  const SyncChildSpec({
    required this.table,
    required this.parentColumn,
    required this.name,
    required this.orderField,
    required this.fields,
  });

  final String table;
  final String parentColumn;

  /// Document field holding the list.
  final String name;

  /// Field that orders the list in the document.
  final String orderField;
  final List<SyncField> fields;
}

class SyncEntitySpec {
  const SyncEntitySpec({
    required this.entity,
    required this.table,
    required this.collection,
    required this.fields,
    required this.rule,
    this.children,
    this.localOnly = const {},
    this.bodyData = false,
    this.singletonId,
    this.pushOnlyWithChild,
  });

  final SyncEntity entity;
  final String table;

  /// Firestore collection under `users/{uid}` (must be in `syncedCollection()`
  /// in firestore.rules).
  final String collection;
  final List<SyncField> fields;
  final SyncChildSpec? children;

  /// Columns deliberately kept on the device, with the reason.
  final Map<String, String> localOnly;

  /// Needs the separate body-data consent (money.md §3.9).
  final bool bodyData;

  /// For a single-row table: the only id, used both locally and as the
  /// document id (the SQLite store maps it onto its row).
  final String? singletonId;

  /// Held back from upload, on the device that writes it, until a record of
  /// this child entity points at it (a session with no sets yet, money.md
  /// §3.6 push step 6).
  final SyncEntity? pushOnlyWithChild;

  /// The conflict rule, in words (money.md §3.6).
  final String rule;

  Iterable<SyncField> fieldsAt(int schemaVersion) => fields.where((f) => f.since <= schemaVersion);

  SyncField? field(String name) {
    for (final f in fields) {
      if (f.name == name) return f;
    }
    return null;
  }

  Iterable<SyncField> get refFields => fields.where((f) => f.ref != null);

  /// Document fields copied in from referenced rows (never stored on this row).
  Set<String> get copiedFields => {
    for (final f in fields) ...?f.ref?.copies.keys,
    for (final f in children?.fields ?? const <SyncField>[]) ...?f.ref?.copies.keys,
  };

  /// The columns an `AFTER UPDATE OF …` trigger on [table] must list at
  /// [schemaVersion]: every synced column, in registry order.
  List<String> trackedColumns(int schemaVersion) => [for (final f in fieldsAt(schemaVersion)) f.column];

  /// The same for the child table (its triggers stamp the parent).
  List<String> trackedChildColumns(int schemaVersion) => [
    if (children case final c?) ...[
      c.parentColumn,
      for (final f in c.fields)
        if (f.since <= schemaVersion) f.column,
    ],
  ];

  /// Whether [fields] has every required field, so a new row can be inserted.
  bool canInsert(Map<String, Object?> fields) {
    for (final f in this.fields) {
      if (f.required && fields[f.name] == null) return false;
    }
    final c = children;
    if (c != null) {
      final items = fields[c.name];
      if (items is List) {
        for (final item in items) {
          if (item is! Map || item['id'] is! String) return false;
          for (final f in c.fields) {
            if (f.required && item[f.name] == null) return false;
          }
        }
      }
    }
    return true;
  }
}

/// The registry.
class SyncSchema {
  SyncSchema._();

  /// Every synced entity, in pull order: parents before the records that
  /// point at them (exercises → programs → routines → sessions → sets →
  /// goals → measurements → check-ins → meta).
  static const entities = <SyncEntitySpec>[
    _exercise,
    _program,
    _routine,
    _session,
    _set,
    _goal,
    _measurement,
    _checkin,
    _profile,
  ];

  /// Tables that are not synced at all, and why.
  static const localOnlyTables = <String, String>{
    'android_metadata': 'SQLite/Android internal.',
    'sqlite_sequence': 'SQLite internal.',
    'import_batches': "This phone's undo log for its Strong/Hevy imports (what each run "
        'created and the aliases it learned). Undo runs on the phone that imported; its '
        'deletes reach the other phones as tombstones, and the workouts themselves sync.',
    'exercise_aliases': "What another app calls one of our exercises, learned when this "
        "phone's import was reviewed: import matching memory, not training data. It is keyed "
        'by name rather than a UUID, and the next import on another phone asks again.',
    // v7's sync bookkeeping: this install's link to the account, which the
    // engine reads and writes through its store (sync_store.dart).
    'sync_state': "Sync bookkeeping: this install's id, the account, the hybrid clock, the "
        'last pulled head, the write budget and the health time.',
    'sync_outbox': 'Sync bookkeeping: the changes still to upload.',
    'sync_tombstones': 'Sync bookkeeping: what was deleted here (deletes are final).',
    'sync_cursors': 'Sync bookkeeping: how far each collection has been pulled.',
    'sync_parked': 'Sync bookkeeping: pulled documents waiting for their parent.',
  };

  /// The lifter's stores outside SQLite (P2's Hive boxes, by name), which
  /// sync leaves on this phone, and why. The engine syncs SQLite rows only
  /// ([entities]); `AppStorage.entries` lists each box, and its test fails
  /// on a box that is neither here nor synced. The backup file and Android's
  /// device transfer carry them to a new phone.
  static const localOnlyStores = <String, String>{
    'favorites': 'Starred exercise ids in a Hive box, outside the tables the engine syncs. '
        'P9 can sync them as a field set (last writer wins per star) once it has a '
        'document for them; until then each phone keeps its own stars.',
    'progress_photos': 'Progress photo records whose images are files on this phone '
        '(documents/progress). Not the engine\'s: progress-photo backup (PhotoBackup, Pro) '
        'syncs them beside it, the images in Cloud Storage and a record each in `photos`, '
        'only with their own switch (consent.photosAt), as body photos are sensitive.',
    'routine_sections': "Which Routines tab sections are collapsed and the folders' order: "
        "how this phone's list is laid out. It also keeps the folders the lifter made or "
        'emptied (`keptFolder:<name>`): a folder with routines in it syncs with them '
        '(routines.folder), an empty one stays on its phone, and one deleted here can stay '
        'kept, empty, on another until P9 syncs these (manual-steps.md, P7 part 2). The '
        'backup file carries it all; a phone that signs in starts with every section at its '
        'default.',
  };

  /// Columns every synced table gets in v7 that are bookkeeping, not data.
  static const bookkeepingColumns = {'id', 'updated_at'};

  /// `meta/{id}` documents that are not entities (per-device sync health).
  static const deviceHealthPrefix = 'device_';

  /// The session field naming the one device that writes it while in
  /// progress (money.md §3.6).
  static const writerField = 'writerDeviceId';

  /// Whether a session with [writer] belongs to the device [deviceId]: its
  /// writer is this device, or it has none. The second case is safe because
  /// the cloud never holds a session without a writer: `SyncEngine` fills in
  /// the uploading device before a session's first upload (sessions from
  /// before v7 have none). So a session without one was made on this phone
  /// and hasn't been uploaded. `pruneEmptySessions` and the "In progress on
  /// another phone" check use the same rule.
  static bool isWrittenHere(Object? writer, String deviceId) => writer == null || writer == deviceId;

  static SyncEntitySpec of(SyncEntity entity) => entities.firstWhere((s) => s.entity == entity);

  /// The entity a pulled document belongs to, or null for documents sync
  /// doesn't apply (device health, anything unknown).
  static SyncEntitySpec? forDoc(String collection, String id) {
    for (final s in entities) {
      if (s.collection != collection) continue;
      if (s.singletonId != null && s.singletonId != id) continue;
      return s;
    }
    return null;
  }

  static SyncEntitySpec? forTable(String table) {
    for (final s in entities) {
      if (s.table == table) return s;
    }
    return null;
  }

  /// Firestore collections sync reads and writes, in pull order.
  static List<String> get collections {
    final out = <String>[];
    for (final s in entities) {
      if (!out.contains(s.collection)) out.add(s.collection);
    }
    return out;
  }

  /// Bundled library ids (`seed-*`, `fedb-*`, `again-*`); custom exercises use UUIDs.
  static bool isLibraryExerciseId(String id) =>
      id.startsWith('seed-') || id.startsWith('fedb-') || id.startsWith('again-');

  static const _exerciseCopies = {
    'exerciseName': 'name',
    'muscleGroup': 'muscleGroup',
    'equipmentType': 'equipmentType',
  };

  static const _exerciseRef = SyncRef(
    SyncEntity.exercise,
    whenMissing: MissingParent.placeholder,
    whenDeleted: DeletedParent.placeholder,
    copies: _exerciseCopies,
  );

  static const _exercise = SyncEntitySpec(
    entity: SyncEntity.exercise,
    table: 'exercises',
    collection: 'exercises',
    rule: 'Last writer wins per document. Library rows sync only what the '
        'user changed (notes, single side, step); custom exercises sync all.',
    fields: [
      SyncField('name', 'name', SyncFieldType.text, required: true, customOnly: true),
      SyncField('muscle_group', 'muscleGroup', SyncFieldType.text, required: true, customOnly: true),
      SyncField('equipment_type', 'equipmentType', SyncFieldType.text, required: true, customOnly: true),
      SyncField('notes', 'notes', SyncFieldType.text, since: 2),
      SyncField('is_unilateral', 'isUnilateral', SyncFieldType.boolean, since: 2),
      SyncField('weaker_side', 'weakerSide', SyncFieldType.text, since: 2),
      SyncField('level', 'level', SyncFieldType.text, since: 4, customOnly: true),
      SyncField('mechanic', 'mechanic', SyncFieldType.text, since: 4, customOnly: true),
      SyncField('category', 'category', SyncFieldType.text, since: 4, customOnly: true),
      SyncField('is_custom', 'isCustom', SyncFieldType.boolean, since: 4),
      SyncField('archived_at', 'archivedAt', SyncFieldType.integer, since: 4),
      SyncField('weight_step_kg', 'weightStepKg', SyncFieldType.real, since: 4),
      SyncField('tracking', 'tracking', SyncFieldType.text, since: 6, customOnly: true),
      SyncField('bodyweight_factor', 'bodyweightFactor', SyncFieldType.real, since: 6, customOnly: true),
      SyncField('load_count', 'loadCount', SyncFieldType.integer, since: 6, customOnly: true),
      SyncField('primary_muscles', 'primaryMuscles', SyncFieldType.json, since: 6, customOnly: true),
      SyncField('secondary_muscles', 'secondaryMuscles', SyncFieldType.json, since: 6, customOnly: true),
      SyncField('unit_override', 'unitOverride', SyncFieldType.text, since: 6),
    ],
    localOnly: {
      'machine_photo_url': 'The photo file stays on this phone; photo sync is a later feature.',
      'instructions': 'Library content from the bundled asset, the same on every device.',
      'demo_images': 'Library content from the bundled asset, the same on every device.',
    },
  );

  static const _program = SyncEntitySpec(
    entity: SyncEntity.program,
    table: 'programs',
    collection: 'programs',
    rule: 'Last writer wins per document.',
    fields: [
      SyncField('template_id', 'templateId', SyncFieldType.text, since: 4, required: true),
      SyncField('name', 'name', SyncFieldType.text, since: 4, required: true),
      SyncField('started_at', 'startedAt', SyncFieldType.integer, since: 4, required: true),
      SyncField('archived_at', 'archivedAt', SyncFieldType.integer, since: 4),
    ],
  );

  static const _routine = SyncEntitySpec(
    entity: SyncEntity.routine,
    table: 'routines',
    collection: 'routines',
    rule: 'Last writer wins on the whole document, items included. Items keep '
        'their ids. Overwriting an unsent local edit is reported.',
    fields: [
      SyncField('name', 'name', SyncFieldType.text, required: true),
      SyncField('created_at', 'createdAt', SyncFieldType.integer, required: true),
      SyncField('position', 'position', SyncFieldType.integer, since: 4),
      SyncField(
        'program_id',
        'programId',
        SyncFieldType.text,
        since: 4,
        ref: SyncRef(
          SyncEntity.program,
          whenMissing: MissingParent.park,
          whenDeleted: DeletedParent.setNull,
        ),
      ),
      SyncField('program_day', 'programDay', SyncFieldType.integer, since: 4),
      // The folder the lifter filed it in (hevy-reference H15); null is "My
      // routines". Last writer wins with the rest of the routine.
      SyncField('folder', 'folder', SyncFieldType.text, since: 5),
    ],
    children: SyncChildSpec(
      table: 'routine_exercises',
      parentColumn: 'routine_id',
      name: 'items',
      orderField: 'order',
      fields: [
        SyncField('exercise_id', 'exerciseId', SyncFieldType.text, required: true, ref: _exerciseRef),
        SyncField('target_sets', 'targetSets', SyncFieldType.integer, required: true),
        SyncField('target_reps', 'targetReps', SyncFieldType.integer, required: true),
        SyncField('target_weight', 'targetWeightKg', SyncFieldType.real, required: true),
        SyncField('target_duration_seconds', 'targetDurationSeconds', SyncFieldType.integer, since: 6),
        SyncField('target_distance_m', 'targetDistanceM', SyncFieldType.real, since: 6),
        SyncField('order_in_routine', 'order', SyncFieldType.integer, required: true),
        SyncField('rest_seconds', 'restSeconds', SyncFieldType.integer, since: 2),
        SyncField('target_reps_max', 'targetRepsMax', SyncFieldType.integer, since: 4),
        SyncField('target_rpe', 'targetRpe', SyncFieldType.real, since: 4),
        SyncField('progression', 'progression', SyncFieldType.text, since: 4),
        SyncField('warmup_sets', 'warmupSets', SyncFieldType.integer, since: 4),
        SyncField('set_rest_seconds', 'setRestSeconds', SyncFieldType.json, since: 4),
        SyncField('next_rest_seconds', 'nextRestSeconds', SyncFieldType.integer, since: 4),
        // INTEGER (logging.md §2): a group number, members contiguous in order.
        SyncField('superset_group', 'supersetGroup', SyncFieldType.integer, since: 5),
        SyncField('set_plan', 'setPlan', SyncFieldType.json, since: 6),
        SyncField('training_max_kg', 'trainingMaxKg', SyncFieldType.real, since: 6),
      ],
    ),
  );

  static const _session = SyncEntitySpec(
    entity: SyncEntity.session,
    table: 'workout_sessions',
    collection: 'sessions',
    pushOnlyWithChild: SyncEntity.set,
    rule: 'One writer (writerDeviceId) while in progress; last writer wins '
        'otherwise. finishedAt, once set, is never cleared.',
    fields: [
      SyncField('date', 'date', SyncFieldType.integer, required: true),
      SyncField('duration_seconds', 'durationSeconds', SyncFieldType.integer),
      SyncField(
        'routine_id',
        'routineId',
        SyncFieldType.text,
        ref: SyncRef(
          SyncEntity.routine,
          whenMissing: MissingParent.park,
          whenDeleted: DeletedParent.setNull,
        ),
      ),
      SyncField('finished_at', 'finishedAt', SyncFieldType.integer, since: 3, sticky: true),
      SyncField('name', 'name', SyncFieldType.text, since: 4),
      SyncField('paused_at', 'pausedAt', SyncFieldType.integer, since: 4),
      SyncField('paused_seconds', 'pausedSeconds', SyncFieldType.integer, since: 4),
      SyncField('deleted_at', 'deletedAt', SyncFieldType.integer, since: 4),
      // Where an imported workout came from and its identity there, so a
      // re-import on any phone adds nothing (idx_workout_sessions_import).
      SyncField('import_source', 'importSource', SyncFieldType.text, since: 5),
      SyncField('import_key', 'importKey', SyncFieldType.text, since: 5),
      SyncField('notes', 'notes', SyncFieldType.text, since: 5),
      SyncField('device_id', 'writerDeviceId', SyncFieldType.text, since: 7),
    ],
    localOnly: {
      'last_active_at': 'A heartbeat for the away gap on the device running the '
          'workout; syncing it would push the session on every touch.',
      'import_batch': 'Points at this phone\'s import_batches row (local-only, '
          'ON DELETE CASCADE): another phone has no such row, so its foreign key '
          'would refuse the workout. Undo by batch stays on the phone that imported.',
    },
  );

  static const _set = SyncEntitySpec(
    entity: SyncEntity.set,
    table: 'set_entries',
    collection: 'sets',
    rule: 'Append-only: a new UUID per set, so two devices never create the '
        'same one. Edits are last writer wins; deletes are final.',
    fields: [
      SyncField(
        'session_id',
        'sessionId',
        SyncFieldType.text,
        required: true,
        ref: SyncRef(
          SyncEntity.session,
          whenMissing: MissingParent.park,
          whenDeleted: DeletedParent.cascade,
        ),
      ),
      SyncField('exercise_id', 'exerciseId', SyncFieldType.text, required: true, ref: _exerciseRef),
      SyncField('actual_reps', 'reps', SyncFieldType.integer, required: true),
      SyncField('actual_weight', 'weightKg', SyncFieldType.real, required: true),
      SyncField('rpe', 'rpe', SyncFieldType.real),
      SyncField('set_number', 'setNumber', SyncFieldType.integer, required: true),
      SyncField('side', 'side', SyncFieldType.text, since: 3),
      SyncField('set_type', 'setType', SyncFieldType.text, since: 4),
      SyncField('effort', 'effort', SyncFieldType.text, since: 4),
      SyncField('logged_at', 'loggedAt', SyncFieldType.integer, since: 4),
      SyncField('occurrence', 'occurrence', SyncFieldType.integer, since: 4),
      SyncField('superset_group', 'supersetGroup', SyncFieldType.integer, since: 5),
      SyncField('duration_seconds', 'durationSeconds', SyncFieldType.integer, since: 6),
      SyncField('distance_m', 'distanceM', SyncFieldType.real, since: 6),
    ],
  );

  static const _goal = SyncEntitySpec(
    entity: SyncEntity.goal,
    table: 'goals',
    collection: 'goals',
    rule: 'Created and deleted; the only edit is an exercise merge pointing it at '
        'the merged exercise. Last writer wins.',
    fields: [
      SyncField('type', 'type', SyncFieldType.text, required: true),
      SyncField('target_value', 'targetValue', SyncFieldType.real, required: true),
      SyncField(
        'target_exercise_id',
        'targetExerciseId',
        SyncFieldType.text,
        ref: SyncRef(
          SyncEntity.exercise,
          whenMissing: MissingParent.placeholder,
          whenDeleted: DeletedParent.cascade,
        ),
      ),
    ],
  );

  /// Body weight, tape measurements and InBody scans' values (schema v6;
  /// `scanId` v8, decisions 18 Oct), logging.md §16: body
  /// data, so like the profile they go up only with the separate body-data
  /// consent (money.md §3.9), and withdrawing it erases the collection.
  static const _measurement = SyncEntitySpec(
    entity: SyncEntity.measurement,
    table: 'body_measurements',
    collection: 'measurements',
    bodyData: true,
    rule: 'Last writer wins per document. Uploaded only with the body-data consent.',
    fields: [
      SyncField('measured_at', 'measuredAt', SyncFieldType.integer, since: 6, required: true),
      SyncField('kind', 'kind', SyncFieldType.text, since: 6, required: true),
      SyncField('value', 'value', SyncFieldType.real, since: 6, required: true),
      SyncField('note', 'note', SyncFieldType.text, since: 6),
      SyncField('scan_id', 'scanId', SyncFieldType.text, since: 8),
    ],
  );

  /// A check-in the client answered for their coach (schema v9, coach-4):
  /// the link it was sent for, when it was sent, and what the client chose to
  /// include. `photoIds` are the shared progress photos (at most 20 ids of at
  /// most 128 characters, Ruling R5) and `measurementIds` the measurements
  /// logged with it. Not body data: a check-in of photos and a note needs no
  /// body consent; its weight and InBody values are cleared if the consent is
  /// withdrawn (`SyncEngine.purgeBodyData`).
  static const _checkin = SyncEntitySpec(
    entity: SyncEntity.checkin,
    table: 'checkins',
    collection: 'checkins',
    rule: 'Created once by the client; last writer wins. Body values cleared '
        'when the body-data consent is withdrawn.',
    fields: [
      SyncField('link_id', 'linkId', SyncFieldType.text, since: 9, required: true),
      SyncField('request_id', 'requestId', SyncFieldType.text, since: 9),
      SyncField('submitted_at', 'submittedAt', SyncFieldType.integer, since: 9, required: true),
      SyncField('weight_kg', 'weightKg', SyncFieldType.real, since: 9),
      SyncField('inbody', 'inbody', SyncFieldType.json, since: 9),
      SyncField('note', 'note', SyncFieldType.text, since: 9),
      SyncField('photo_ids', 'photoIds', SyncFieldType.json, since: 9),
      SyncField('measurement_ids', 'measurementIds', SyncFieldType.json, since: 9),
    ],
  );

  static const _profile = SyncEntitySpec(
    entity: SyncEntity.profile,
    table: 'user_profile',
    collection: 'meta',
    singletonId: 'profile',
    bodyData: true,
    rule: 'Last writer wins. Uploaded only with the body-data consent.',
    fields: [
      SyncField('height_cm', 'heightCm', SyncFieldType.real),
      SyncField('weight_kg', 'weightKg', SyncFieldType.real),
    ],
  );
}

/// Converts between SQLite rows and document fields using the registry.
///
/// The SQLite `SyncStore` (v7) reads a row (plus its child rows and the
/// copied exercise names) and hands [rowToFields] to the engine; it writes
/// what the engine applies with [fieldsToRow] and [fieldsToChildRows]. Only
/// fields present in the input are converted, so a document from an older
/// app version never clears a column it doesn't know.
class SyncCodec {
  SyncCodec._();

  static Map<String, Object?> rowToFields(
    SyncEntitySpec spec,
    Map<String, Object?> row, {
    List<Map<String, Object?>>? childRows,
  }) {
    final out = <String, Object?>{};
    for (final f in spec.fields) {
      if (!row.containsKey(f.column)) continue;
      out[f.name] = _fromColumn(f.type, row[f.column]);
    }
    final c = spec.children;
    if (c != null && childRows != null) {
      final items = [
        for (final r in childRows)
          {
            'id': r['id'],
            for (final f in c.fields)
              if (r.containsKey(f.column)) f.name: _fromColumn(f.type, r[f.column]),
          },
      ]..sort((a, b) => _compareOrder(a[c.orderField], b[c.orderField]));
      out[c.name] = items;
    }
    return out;
  }

  /// Column values for the entity's own row. Copied and child fields are not
  /// part of the row.
  static Map<String, Object?> fieldsToRow(SyncEntitySpec spec, Map<String, Object?> fields) => {
    for (final f in spec.fields)
      if (fields.containsKey(f.name)) f.column: _toColumn(f.type, fields[f.name]),
  };

  /// Child rows for [parentId], each keeping its own id. The store updates
  /// rows whose id exists, inserts new ids and deletes ids that are gone.
  /// Null when the document carries no child list.
  static List<Map<String, Object?>>? fieldsToChildRows(
    SyncEntitySpec spec,
    String parentId,
    Map<String, Object?> fields,
  ) {
    final c = spec.children;
    if (c == null || fields[c.name] is! List) return null;
    return [
      for (final item in (fields[c.name] as List).cast<Map<Object?, Object?>>())
        {
          'id': item['id'],
          c.parentColumn: parentId,
          for (final f in c.fields)
            if (item.containsKey(f.name)) f.column: _toColumn(f.type, item[f.name]),
        },
    ];
  }

  /// Cleans a pulled document: keeps the registry's fields with the right
  /// types and drops everything else (unknown fields from a newer app
  /// version stay in the cloud, see `FirestoreSyncRemote`). A value of the
  /// wrong type is dropped as if absent, never stored.
  static Map<String, Object?> fromRemote(SyncEntitySpec spec, Map<String, Object?> data) {
    final out = <String, Object?>{};
    for (final f in spec.fields) {
      if (!data.containsKey(f.name)) continue;
      final v = _normalize(f.type, data[f.name]);
      if (v is _Invalid) continue;
      out[f.name] = v;
    }
    final c = spec.children;
    if (c != null && data[c.name] is List) {
      final items = <Map<String, Object?>>[];
      for (final raw in data[c.name] as List) {
        if (raw is! Map || raw['id'] is! String) continue;
        final item = <String, Object?>{'id': raw['id']};
        for (final f in c.fields) {
          if (!raw.containsKey(f.name)) continue;
          final v = _normalize(f.type, raw[f.name]);
          if (v is _Invalid) continue;
          item[f.name] = v;
        }
        _keepCopies(c.fields, raw, item);
        items.add(item);
      }
      items.sort((a, b) => _compareOrder(a[c.orderField], b[c.orderField]));
      out[c.name] = items;
    }
    _keepCopies(spec.fields, data, out);
    return out;
  }

  /// Copied names are kept (as text only) for placeholders.
  static void _keepCopies(List<SyncField> fields, Map<Object?, Object?> from, Map<String, Object?> into) {
    for (final f in fields) {
      for (final copy in f.ref?.copies.keys ?? const <String>[]) {
        if (from[copy] is String) into[copy] = from[copy];
      }
    }
  }

  /// [fields] without the copied fields, which belong to the referenced row.
  static Map<String, Object?> storable(SyncEntitySpec spec, Map<String, Object?> fields) {
    final copied = spec.copiedFields;
    if (copied.isEmpty) return fields;
    final c = spec.children;
    return {
      for (final e in fields.entries)
        if (!copied.contains(e.key))
          e.key: (c != null && e.key == c.name && e.value is List)
              ? [
                  for (final item in (e.value as List).cast<Map<Object?, Object?>>())
                    {
                      for (final ie in item.entries)
                        if (!copied.contains(ie.key)) ie.key as String: ie.value,
                    },
                ]
              : e.value,
    };
  }

  /// Whether every field in [a] has the same value in [b] (copied fields
  /// ignored). Fields [a] doesn't carry don't count.
  static bool sameContent(SyncEntitySpec spec, Map<String, Object?> a, Map<String, Object?> b) {
    final copied = spec.copiedFields;
    final c = spec.children;
    for (final e in a.entries) {
      if (copied.contains(e.key)) continue;
      if (c != null && e.key == c.name) {
        if (!_sameItems(e.value, b[e.key], copied)) return false;
        continue;
      }
      if (!syncValueEquals(e.value, b[e.key])) return false;
    }
    return true;
  }

  static bool _sameItems(Object? a, Object? b, Set<String> copied) {
    if (a is! List || b is! List) return syncValueEquals(a, b);
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      final x = a[i] as Map;
      final y = b[i] as Map;
      final keys = {...x.keys, ...y.keys}.where((k) => !copied.contains(k));
      for (final k in keys) {
        if (!syncValueEquals(x[k], y[k])) return false;
      }
    }
    return true;
  }

  static int _compareOrder(Object? a, Object? b) => ((a as num?) ?? 0).compareTo((b as num?) ?? 0);

  static Object? _fromColumn(SyncFieldType type, Object? v) {
    if (v == null) return null;
    return switch (type) {
      SyncFieldType.boolean => v is bool ? v : (v as num) != 0,
      SyncFieldType.real => (v as num).toDouble(),
      SyncFieldType.integer => (v as num).toInt(),
      SyncFieldType.json => v is String ? jsonDecode(v) : v,
      SyncFieldType.text => v as String,
    };
  }

  static Object? _toColumn(SyncFieldType type, Object? v) {
    if (v == null) return null;
    return switch (type) {
      SyncFieldType.boolean => (v as bool) ? 1 : 0,
      SyncFieldType.real => (v as num).toDouble(),
      SyncFieldType.integer => (v as num).toInt(),
      SyncFieldType.json => jsonEncode(v),
      SyncFieldType.text => v as String,
    };
  }

  static Object? _normalize(SyncFieldType type, Object? v) {
    if (v == null) return null;
    switch (type) {
      case SyncFieldType.text:
        return v is String ? v : const _Invalid();
      case SyncFieldType.integer:
        if (v is int) return v;
        if (v is double && v == v.roundToDouble() && v.isFinite) return v.toInt();
        return const _Invalid();
      case SyncFieldType.real:
        return v is num && v.isFinite ? v.toDouble() : const _Invalid();
      case SyncFieldType.boolean:
        return v is bool ? v : const _Invalid();
      case SyncFieldType.json:
        return v is List || v is Map ? v : const _Invalid();
    }
  }
}

class _Invalid {
  const _Invalid();
}

/// Deep equality for document values: numbers compare by value (100 ==
/// 100.0), lists in order, maps by key.
bool syncValueEquals(Object? a, Object? b) {
  if (a is num && b is num) return a == b;
  if (a is List && b is List) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (!syncValueEquals(a[i], b[i])) return false;
    }
    return true;
  }
  if (a is Map && b is Map) {
    if (a.length != b.length) return false;
    for (final k in a.keys) {
      if (!b.containsKey(k) || !syncValueEquals(a[k], b[k])) return false;
    }
    return true;
  }
  return a == b;
}
