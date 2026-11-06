import 'dart:async';
import 'dart:math' as math;

import 'sync_models.dart';
import 'sync_schema.dart';
import 'sync_store.dart';

/// In-memory [SyncStore]: the reference implementation of the store contract
/// and the database stand-in for sync tests.
///
/// Besides the engine's transactions it does what the app's repositories and
/// the v7 triggers (`SyncTriggers`) do on SQLite, so a test can act like the
/// app:
/// - [put] and [remove] stamp, enqueue and tombstone the way the triggers
///   do, including cascades (a deleted session's sets get tombstones);
/// - [untracked] writes the way a restore does (`applying_remote = 1`);
/// - [seedLibrary] adds bundled library rows, which are never uploaded.
///
/// Like SQLite it enforces required (NOT NULL) fields and foreign keys:
/// immediately for app writes, at commit for engine transactions (deferred
/// foreign keys). A failed transaction leaves nothing behind.
class MemorySyncStore implements SyncStore {
  MemorySyncStore({DateTime Function()? clock}) : _clock = clock ?? DateTime.now;

  final DateTime Function() _clock;
  _Db _db = _Db();
  final _library = <String, Map<String, Object?>>{};
  final _lock = _Mutex();
  bool _untracked = false;

  /// Committed engine transactions (for tests that count work).
  int transactions = 0;

  /// The next transaction fails at commit with this error (a database fault).
  Object? failNextTransaction;

  /// While set, every transaction fails with it (a database that is broken,
  /// not a document it refuses).
  Object? failAllTransactions;

  /// Stands in for SQLite CHECK constraints: a row it rejects can't be
  /// written, by the app or the engine.
  bool Function(SyncEntity entity, Map<String, Object?> fields)? check;

  int get _nowMs => _clock().millisecondsSinceEpoch;

  // ---- the engine's side -------------------------------------------------------

  @override
  Future<T> transaction<T>(Future<T> Function(SyncTxn txn) action) => _lock.run(() async {
    final work = _db.copy();
    final txn = _MemTxn(this, work);
    try {
      final result = await action(txn);
      final fail = failAllTransactions ?? failNextTransaction;
      if (fail != null) {
        failNextTransaction = null;
        throw fail;
      }
      _checkForeignKeys(work);
      _db = work;
      transactions++;
      return result;
    } finally {
      txn.closed = true;
    }
  });

  // ---- the app's side (repositories + v7 triggers) ------------------------------

  /// Inserts or updates a row (only the given fields change), as a
  /// repository would. Tracked: stamps it and, while an account is attached,
  /// enqueues it. Inside [untracked], [updatedAt] is stored as given (a
  /// restored row keeps its own) and nothing is recorded.
  Future<void> put(SyncEntity entity, String id, Map<String, Object?> fields, {int? updatedAt}) =>
      _lock.run(() async {
        final work = _db.copy();
        _put(work, entity, id, fields, tracked: !_untracked, updatedAt: updatedAt);
        _checkForeignKeys(work);
        _db = work;
      });

  /// Deletes a row, as a repository would, with SQLite's cascades. Tracked:
  /// the row and every cascaded row get tombstones; rows whose reference is
  /// cleared are stamped. Throws like SQLite's RESTRICT when sets still use
  /// an exercise.
  Future<void> remove(SyncEntity entity, String id) => _lock.run(() async {
    final work = _db.copy();
    _remove(work, entity, id, tracked: !_untracked);
    _checkForeignKeys(work);
    _db = work;
  });

  /// Runs [body] with the triggers off, like a restore.
  Future<void> untracked(Future<void> Function() body) async {
    _untracked = true;
    try {
      await body();
    } finally {
      _untracked = false;
    }
  }

  /// Adds bundled library exercises (`updatedAt` 0, never uploaded).
  Future<void> seedLibrary(Map<String, Map<String, Object?>> exercises) => _lock.run(() async {
    final work = _db.copy();
    for (final MapEntry(key: id, value: fields) in exercises.entries) {
      final row = {...fields, 'isCustom': false};
      _library[id] = row;
      _requireFields(SyncSchema.of(SyncEntity.exercise), id, row);
      work.rows[SyncEntity.exercise]![id] = _Row(_freeze(row), 0);
    }
    _db = work;
  });

  /// A copy of the whole database, bookkeeping included, as Android Auto
  /// Backup or a phone-to-phone transfer restores it onto another phone.
  MemorySyncStore cloneDatabase({DateTime Function()? clock}) {
    final c = MemorySyncStore(clock: clock ?? _clock);
    c._db = _db.copy();
    c._library.addAll(_library);
    return c;
  }

  // ---- inspection --------------------------------------------------------------

  SyncState get state => _db.toState();

  LocalRecord? record(SyncEntity entity, String id) => _db.record(entity, id);

  Map<String, LocalRecord> records(SyncEntity entity) => {
    for (final id in _db.rows[entity]!.keys) id: _db.record(entity, id)!,
  };

  Map<SyncKey, int> get tombstones => Map.unmodifiable(_db.tombstones);

  List<OutboxEntry> get outbox => _db.sortedOutbox();

  List<ParkedDoc> get parkedDocs => List.unmodifiable(_db.parked.values);

  /// Everything that syncs, in a comparable shape: for each entity the rows
  /// anyone changed (`updatedAt` > 0) with their fields, plus the tombstones.
  /// Two converged devices have equal snapshots.
  Map<String, Object?> snapshot() => {
    for (final s in SyncSchema.entities)
      s.entity.key: {
        for (final MapEntry(key: id, value: row) in _db.rows[s.entity]!.entries)
          if (row.updatedAt > 0) id: row.fields,
      },
    'tombstones': {for (final k in _db.tombstones.keys) k.toString()},
  };

  // ---- internals ----------------------------------------------------------------

  void _put(_Db db, SyncEntity entity, String id, Map<String, Object?> fields, {required bool tracked, int? updatedAt}) {
    final spec = SyncSchema.of(entity);
    final existing = db.rows[entity]![id];
    final incoming = SyncCodec.storable(spec, fields);
    if (tracked &&
        existing != null &&
        incoming.entries.every((e) => syncValueEquals(e.value, existing.fields[e.key]))) {
      // Nothing changed: the update trigger's `OLD.x IS NOT NEW.x` stays quiet.
      return;
    }
    final merged = {...?existing?.fields, ...incoming};
    _requireFields(spec, id, merged);
    _check(entity, id, merged);
    final int at;
    if (tracked) {
      at = HybridClock.stamp(db.hlc, _nowMs, previous: existing?.updatedAt ?? 0);
      db.hlc = math.max(db.hlc, at);
    } else {
      at = updatedAt ?? existing?.updatedAt ?? 0;
    }
    db.rows[entity]![id] = _Row(_freeze(merged), at);
    if (tracked) _trigger(db, entity, id);
  }

  void _remove(_Db db, SyncEntity entity, String id, {required bool tracked}) {
    final rows = db.rows[entity]!;
    if (!rows.containsKey(id)) return;
    final cascade = _cascade(db, entity, id, restrict: true);
    for (final k in cascade.removed) {
      final row = db.rows[k.entity]!.remove(k.id)!;
      if (tracked) _tombstone(db, k, previous: row.updatedAt);
    }
    for (final k in cascade.detached) {
      // ON DELETE SET NULL is an UPDATE of the child, so its trigger stamps it.
      _put(db, k.entity, k.id, {_refFieldTo(k.entity, entity): null}, tracked: tracked);
    }
    final row = rows.remove(id)!;
    // A single-row table (the profile) has no delete trigger: its document
    // is never tombstoned, so it can always be written again.
    if (tracked && SyncSchema.of(entity).singletonId == null) {
      _tombstone(db, SyncKey(entity, id), previous: row.updatedAt);
    }
  }

  /// A delete's stamp, past the version it deletes, as the v7 trigger has it.
  void _tombstone(_Db db, SyncKey k, {int previous = 0}) {
    final at = HybridClock.stamp(db.hlc, _nowMs, previous: previous);
    db.hlc = math.max(db.hlc, at);
    db.tombstones[k] = at;
    _trigger(db, k.entity, k.id);
  }

  /// The outbox half of a trigger: only while an account is attached.
  void _trigger(_Db db, SyncEntity entity, String id) {
    if (db.ownerUid != null) db.enqueue(entity, id, _nowMs);
  }

  /// What deleting `(entity, id)` takes with it, like the SQLite schema's
  /// foreign keys: sessions → sets cascade; routines → sessions set null;
  /// programs → routines set null; exercises → goals cascade, and sets or
  /// routine items restrict.
  ({List<SyncKey> removed, List<SyncKey> detached, bool restricted}) _cascade(
    _Db db,
    SyncEntity entity,
    String id, {
    required bool restrict,
  }) {
    final removed = <SyncKey>[];
    final detached = <SyncKey>[];
    var restricted = false;
    switch (entity) {
      case SyncEntity.session:
        removed.addAll(_referencing(db, SyncEntity.set, 'sessionId', id));
      case SyncEntity.routine:
        detached.addAll(_referencing(db, SyncEntity.session, 'routineId', id));
      case SyncEntity.program:
        detached.addAll(_referencing(db, SyncEntity.routine, 'programId', id));
      case SyncEntity.exercise:
        final usedBySets = _referencing(db, SyncEntity.set, 'exerciseId', id).isNotEmpty;
        final usedByItems = db.rows[SyncEntity.routine]!.values.any(
          (r) => ((r.fields['items'] as List?) ?? const []).any((i) => (i as Map)['exerciseId'] == id),
        );
        if (usedBySets || usedByItems) {
          if (restrict) throw StateError('FOREIGN KEY constraint failed: exercise $id is in use');
          restricted = true;
        } else {
          removed.addAll(_referencing(db, SyncEntity.goal, 'targetExerciseId', id));
        }
      case SyncEntity.set ||
      SyncEntity.goal ||
      SyncEntity.measurement ||
      SyncEntity.checkin ||
      SyncEntity.profile:
        break;
    }
    return (removed: removed, detached: detached, restricted: restricted);
  }

  static List<SyncKey> _referencing(_Db db, SyncEntity child, String field, String parentId) => [
    for (final MapEntry(key: id, value: row) in db.rows[child]!.entries)
      if (row.fields[field] == parentId) SyncKey(child, id),
  ];

  static String _refFieldTo(SyncEntity child, SyncEntity parent) =>
      SyncSchema.of(child).refFields.firstWhere((f) => f.ref!.target == parent).name;

  void _check(SyncEntity entity, String id, Map<String, Object?> fields) {
    if (check != null && !check!(entity, fields)) {
      throw StateError('CHECK constraint failed: ${SyncSchema.of(entity).table} $id');
    }
  }

  static void _requireFields(SyncEntitySpec spec, String id, Map<String, Object?> fields) {
    if (!spec.canInsert(fields)) {
      throw StateError('NOT NULL constraint failed: ${spec.table} $id');
    }
  }

  /// SQLite's foreign-key check, over the whole database.
  static void _checkForeignKeys(_Db db) {
    for (final spec in SyncSchema.entities) {
      for (final MapEntry(key: id, value: row) in db.rows[spec.entity]!.entries) {
        for (final f in spec.refFields) {
          final target = row.fields[f.name];
          if (target != null && !db.rows[f.ref!.target]!.containsKey(target)) {
            throw StateError('FOREIGN KEY constraint failed: ${spec.table} $id.${f.name} → $target');
          }
        }
        final c = spec.children;
        if (c == null) continue;
        for (final item in (row.fields[c.name] as List?) ?? const []) {
          for (final f in c.fields.where((f) => f.ref != null)) {
            final target = (item as Map)[f.name];
            if (target != null && !db.rows[f.ref!.target]!.containsKey(target)) {
              throw StateError('FOREIGN KEY constraint failed: ${c.table} ${item['id']}.${f.name} → $target');
            }
          }
        }
      }
    }
  }
}

class _MemTxn implements SyncTxn {
  _MemTxn(this.store, this.db);

  final MemorySyncStore store;
  final _Db db;
  bool closed = false;

  _Db get _db {
    if (closed) throw StateError('SyncTxn used after its transaction ended');
    return db;
  }

  @override
  Future<SyncState> state() async => _db.toState();

  @override
  Future<void> setDeviceId(String deviceId) async => _db.deviceId = deviceId;

  @override
  Future<void> setOwner(String? uid) async => _db.ownerUid = uid;

  @override
  Future<int> stamp(int nowMs, {int previous = 0}) async {
    final at = HybridClock.stamp(_db.hlc, nowMs, previous: previous);
    _db.hlc = math.max(_db.hlc, at);
    return at;
  }

  @override
  Future<void> observeClock(int value) async => _db.hlc = math.max(_db.hlc, value);

  @override
  Future<void> setCursor(String collection, int serverMicros) async => _db.cursors[collection] = serverMicros;

  @override
  Future<void> setLastPulledHead(int? serverMicros) async => _db.lastPulledHead = serverMicros;

  @override
  Future<void> resetPullState() async {
    _db.cursors.clear();
    _db.lastPulledHead = null;
    _db.parked.clear();
  }

  @override
  Future<void> setWriteBudget(int day, int used) async {
    _db.budgetDay = day;
    _db.budgetUsed = used;
  }

  @override
  Future<void> setLastHealthAt(int ms) async => _db.lastHealthAt = ms;

  @override
  Future<LocalRecord?> read(SyncEntity entity, String id) async => _db.record(entity, id);

  @override
  Future<bool> exists(SyncEntity entity, String id) async => _db.rows[entity]!.containsKey(id);

  @override
  Future<List<String>> ids(SyncEntity entity) async => [..._db.rows[entity]!.keys];

  @override
  Future<void> write(SyncEntity entity, String id, Map<String, Object?> fields, {required int updatedAt}) async {
    final spec = SyncSchema.of(entity);
    final existing = _db.rows[entity]![id];
    final merged = {...?existing?.fields, ...SyncCodec.storable(spec, fields)};
    MemorySyncStore._requireFields(spec, id, merged);
    store._check(entity, id, merged);
    _db.rows[entity]![id] = _Row(_freeze(merged), updatedAt);
  }

  @override
  Future<DeleteResult> delete(SyncEntity entity, String id, {required int deletedAt}) async {
    final db = _db;
    db.tombstones[SyncKey(entity, id)] = deletedAt;
    if (!db.rows[entity]!.containsKey(id)) return const DeleteResult();
    final cascade = store._cascade(db, entity, id, restrict: false);
    for (final k in cascade.removed) {
      db.rows[k.entity]!.remove(k.id);
      db.tombstones[k] = deletedAt;
    }
    for (final k in cascade.detached) {
      final row = db.rows[k.entity]![k.id]!;
      final field = MemorySyncStore._refFieldTo(k.entity, entity);
      db.rows[k.entity]![k.id] = _Row(_freeze({...row.fields, field: null}), row.updatedAt);
    }
    if (!cascade.restricted) db.rows[entity]!.remove(id);
    return DeleteResult(removed: cascade.removed, detached: cascade.detached);
  }

  @override
  Future<void> insertPlaceholder(SyncEntity entity, String id, Map<String, Object?> fields) async {
    if (_db.rows[entity]!.containsKey(id)) return;
    MemorySyncStore._requireFields(SyncSchema.of(entity), id, fields);
    store._check(entity, id, fields);
    _db.rows[entity]![id] = _Row(_freeze(fields), 0);
  }

  /// The app's row form is SQLite's: none here.
  @override
  Future<Map<String, Object?>?> removedRoutine(String id) async => null;

  @override
  Future<bool> isReferenced(SyncEntity child, String field, String parentId) async =>
      _db.rows[child]!.values.any((r) => r.fields[field] == parentId);

  @override
  Future<int?> tombstone(SyncEntity entity, String id) async => _db.tombstones[SyncKey(entity, id)];

  @override
  Future<void> addTombstone(SyncEntity entity, String id, int deletedAt) async =>
      _db.tombstones[SyncKey(entity, id)] = deletedAt;

  @override
  Future<void> removeTombstone(SyncEntity entity, String id) async => _db.tombstones.remove(SyncKey(entity, id));

  @override
  Future<List<OutboxEntry>> outbox({required int limit, int afterSeq = 0, int? dueAt}) async => [
    for (final e in _db.sortedOutbox())
      if (e.seq > afterSeq && (dueAt == null || e.retryAt == null || e.retryAt! <= dueAt)) e,
  ].take(limit).toList();

  @override
  Future<OutboxEntry?> outboxEntry(SyncEntity entity, String id) async => _db.outbox[SyncKey(entity, id)];

  @override
  Future<void> enqueue(SyncEntity entity, String id, {required int nowMs}) async => _db.enqueue(entity, id, nowMs);

  @override
  Future<int> enqueueAll({required int nowMs, Set<SyncEntity>? only}) async {
    final db = _db;
    final keys = <SyncKey>{
      for (final entity in SyncEntity.values)
        if (only == null || only.contains(entity))
          for (final MapEntry(key: id, value: row) in db.rows[entity]!.entries)
            if (row.updatedAt > 0) SyncKey(entity, id),
      for (final k in db.tombstones.keys)
        if (only == null || only.contains(k.entity)) k,
    };
    for (final k in keys) {
      db.enqueue(k.entity, k.id, nowMs);
    }
    return keys.length;
  }

  @override
  Future<void> ack(Iterable<OutboxEntry> entries) async {
    for (final e in entries) {
      if (_db.outbox[e.key]?.seq == e.seq) _db.outbox.remove(e.key);
    }
  }

  @override
  Future<void> dequeue(SyncEntity entity, String id) async => _db.outbox.remove(SyncKey(entity, id));

  @override
  Future<void> recordFailure(Iterable<OutboxEntry> entries, {required String error, int? retryAt}) async {
    for (final e in entries) {
      final current = _db.outbox[e.key];
      if (current == null || current.seq != e.seq) continue;
      _db.outbox[e.key] = OutboxEntry(
        entity: current.entity,
        id: current.id,
        seq: current.seq,
        queuedAt: current.queuedAt,
        attempts: current.attempts + 1,
        lastError: error,
        retryAt: retryAt,
      );
    }
  }

  @override
  Future<void> clearRetries() async {
    for (final MapEntry(key: k, value: e) in _db.outbox.entries.toList()) {
      _db.outbox[k] = OutboxEntry(
        entity: e.entity,
        id: e.id,
        seq: e.seq,
        queuedAt: e.queuedAt,
        attempts: e.attempts,
        lastError: e.lastError,
      );
    }
  }

  @override
  Future<void> clearOutbox() async => _db.outbox.clear();

  @override
  Future<OutboxStats> outboxStats() async {
    final entries = _db.outbox.values;
    return OutboxStats(
      count: entries.length,
      oldestQueuedAt: entries.isEmpty ? null : entries.map((e) => e.queuedAt).reduce(math.min),
    );
  }

  @override
  Future<void> park(ParkedDoc doc) async {
    final existing = _db.parked[doc.key];
    if (existing != null && existing.doc.updatedAt > doc.doc.updatedAt) return;
    _db.parked[doc.key] = existing == null
        ? doc
        : ParkedDoc(doc: doc.doc, waitingFor: doc.waitingFor, parkedAt: math.min(existing.parkedAt, doc.parkedAt));
  }

  @override
  Future<List<ParkedDoc>> parked() async => _db.parked.values.toList();

  @override
  Future<void> unpark(SyncEntity entity, String id) async => _db.parked.remove(SyncKey(entity, id));

  @override
  Future<void> eraseSyncedData() async {
    final db = _db;
    for (final rows in db.rows.values) {
      rows.clear();
    }
    for (final MapEntry(key: id, value: fields) in store._library.entries) {
      db.rows[SyncEntity.exercise]![id] = _Row(_freeze(fields), 0);
    }
    db.tombstones.clear();
    db.outbox.clear();
    db.parked.clear();
    db.cursors.clear();
    db.lastPulledHead = null;
  }
}

class _Row {
  const _Row(this.fields, this.updatedAt);
  final Map<String, Object?> fields;
  final int updatedAt;
}

class _Db {
  final rows = <SyncEntity, Map<String, _Row>>{for (final e in SyncEntity.values) e: {}};
  final tombstones = <SyncKey, int>{};
  final outbox = <SyncKey, OutboxEntry>{};
  final parked = <SyncKey, ParkedDoc>{};
  final cursors = <String, int>{};
  String? deviceId;
  String? ownerUid;
  int hlc = 0;
  int? lastPulledHead;
  int? budgetDay;
  int budgetUsed = 0;
  int? lastHealthAt;
  int seq = 0;

  _Db copy() {
    final c = _Db();
    for (final MapEntry(key: e, value: r) in rows.entries) {
      c.rows[e]!.addAll(r);
    }
    c.tombstones.addAll(tombstones);
    c.outbox.addAll(outbox);
    c.parked.addAll(parked);
    c.cursors.addAll(cursors);
    c.deviceId = deviceId;
    c.ownerUid = ownerUid;
    c.hlc = hlc;
    c.lastPulledHead = lastPulledHead;
    c.budgetDay = budgetDay;
    c.budgetUsed = budgetUsed;
    c.lastHealthAt = lastHealthAt;
    c.seq = seq;
    return c;
  }

  SyncState toState() => SyncState(
    deviceId: deviceId,
    ownerUid: ownerUid,
    hlc: hlc,
    lastPulledHeadMicros: lastPulledHead,
    cursors: Map.unmodifiable(cursors),
    budgetDay: budgetDay,
    budgetUsed: budgetUsed,
    lastHealthAt: lastHealthAt,
  );

  void enqueue(SyncEntity entity, String id, int nowMs) {
    final k = SyncKey(entity, id);
    outbox[k] = OutboxEntry(entity: entity, id: id, seq: ++seq, queuedAt: nowMs);
  }

  List<OutboxEntry> sortedOutbox() => outbox.values.toList()..sort((a, b) => a.seq.compareTo(b.seq));

  /// The row in document shape, with the copied exercise names joined in.
  LocalRecord? record(SyncEntity entity, String id) {
    final row = rows[entity]![id];
    if (row == null) return null;
    final spec = SyncSchema.of(entity);
    final fields = Map<String, Object?>.of(row.fields);
    _joinCopies(spec.fields, fields);
    final c = spec.children;
    if (c != null && fields[c.name] is List) {
      fields[c.name] = [
        for (final item in fields[c.name] as List) _joinCopies(c.fields, Map<String, Object?>.of(item as Map<String, Object?>)),
      ];
    }
    return LocalRecord(entity: entity, id: id, fields: fields, updatedAt: row.updatedAt);
  }

  Map<String, Object?> _joinCopies(List<SyncField> specFields, Map<String, Object?> into) {
    for (final f in specFields) {
      final ref = f.ref;
      if (ref == null || ref.copies.isEmpty) continue;
      final target = rows[ref.target]![into[f.name]];
      if (target == null) continue;
      for (final MapEntry(key: docField, value: targetField) in ref.copies.entries) {
        into[docField] = target.fields[targetField];
      }
    }
    return into;
  }
}

/// A deep, unmodifiable copy, so no caller can change a stored row.
Map<String, Object?> _freeze(Map<Object?, Object?> fields) =>
    Map.unmodifiable({for (final e in fields.entries) e.key as String: _freezeValue(e.value)});

Object? _freezeValue(Object? v) => switch (v) {
  final Map<Object?, Object?> m => _freeze(m),
  final List<Object?> l => List<Object?>.unmodifiable(l.map(_freezeValue)),
  _ => v,
};

class _Mutex {
  Future<void> _tail = Future<void>.value();

  Future<T> run<T>(Future<T> Function() body) {
    final previous = _tail;
    final gate = Completer<void>();
    _tail = gate.future;
    return previous.then((_) => body()).whenComplete(gate.complete);
  }
}
