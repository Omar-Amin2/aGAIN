import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:sqflite/sqflite.dart';

import '../services/cloud/sync_models.dart';
import '../services/cloud/sync_schema.dart';
import '../services/cloud/sync_store.dart';
import 'database_helper.dart';
import 'library_seed.dart';
import 'repositories/routine_repository.dart';
import 'schema.dart';
import 'sync_triggers.dart';

/// The sync engine's store on the app's database (schema v7): the
/// [SyncStore] contract that `MemorySyncStore` shows, on SQLite.
///
/// The app's own writes are tracked by the v7 triggers (`SyncTriggers`):
/// stamped, queued while an account is attached, tombstoned on delete.
/// This class is the engine's side:
/// - **Its writes record nothing.** The first write of a transaction sets
///   `sync_state.applying_remote = 1` (the triggers' off switch) and
///   `PRAGMA defer_foreign_keys = ON`, so a pulled set may arrive before its
///   workout; both end with the transaction. Before it commits, the tables
///   it wrote are checked for broken links ([StateError]), so a bad page
///   rolls back whole instead of failing at COMMIT.
/// - **UPDATE, then INSERT** when nothing matched; never `INSERT OR
///   REPLACE`, which deletes the row first and would cascade into its
///   children (a workout's sets).
/// - **Routine items are matched by their own ids**: updated in place,
///   inserted, or deleted when the document no longer lists them.
/// - **The CHECKs a v1-origin install lacks** (`Schema.dartChecks`) are
///   enforced here, so a pulled row is refused on every install alike.
/// - **One import, two phones.** The same Strong or Hevy file imported on
///   two phones before they synced gives two workouts with one import key,
///   which the unique index refuses. The workout with the smaller id is
///   kept and the other deleted (with its sets), and that delete is
///   uploaded, so every phone keeps the same one and no set waits forever
///   for a workout that can't be stored.
class SqliteSyncStore implements SyncStore {
  SqliteSyncStore(this._db, {required this.reseedLibrary, DateTime Function()? clock})
      : _clock = clock ?? DateTime.now;

  /// The store on the app's database, re-seeding [library] (loaded when
  /// needed) after an erase.
  factory SqliteSyncStore.forApp(
    Database db, {
    Future<LibrarySeed> Function()? library,
    DateTime Function()? clock,
  }) {
    final load = library ?? LibrarySeed.load;
    return SqliteSyncStore(
      db,
      clock: clock,
      reseedLibrary: (txn) async {
        final seed = await load();
        final batch = txn.batch();
        DatabaseHelper.addSeedRows(batch, seed);
        await batch.commit(noResult: true);
      },
    );
  }

  final Database _db;
  final DateTime Function() _clock;

  /// Puts the bundled exercises back after [SyncTxn.eraseSyncedData] has
  /// removed every exercise, so library rows end up as a fresh install has
  /// them (the lifter's notes and settings on them gone).
  final Future<void> Function(Transaction txn) reseedLibrary;

  /// Tables holding the sync bookkeeping, not data.
  static const bookkeepingTables = {
    'sync_state',
    'sync_outbox',
    'sync_tombstones',
    'sync_cursors',
    'sync_parked',
  };

  @override
  Future<T> transaction<T>(Future<T> Function(SyncTxn txn) action) => _db.transaction((txn) async {
        final t = _SqliteTxn(this, txn);
        try {
          final result = await action(t);
          await t._finish();
          return result;
        } finally {
          t._closed = true;
        }
      });

  /// Whether [db] holds body data (a measurement, or a height or weight on
  /// the profile): what sign-out's "Remove workouts from this phone" would
  /// lose while the body-data consent is off and none of it is uploaded.
  static Future<bool> hasBodyData(DatabaseExecutor db) async {
    final rows = await db.rawQuery(
      'SELECT EXISTS (SELECT 1 FROM body_measurements) OR EXISTS (SELECT 1 FROM user_profile '
      'WHERE height_cm IS NOT NULL OR weight_kg IS NOT NULL) AS found',
    );
    return rows.single['found'] == 1;
  }

  /// The table's key for [id]: a single-row table's row is 1.
  static Object _rowId(SyncEntitySpec spec, String id) => spec.singletonId == null ? id : 1;
}

class _SqliteTxn implements SyncTxn {
  _SqliteTxn(this._store, this._txn);

  final SqliteSyncStore _store;
  final Transaction _txn;
  bool _closed = false;
  bool _writing = false;

  /// Tables this transaction wrote, checked for broken links at the end.
  final _written = <String>{};

  /// Records this store queued itself in this transaction (an import-key
  /// loser's delete): the engine's own `dequeue` of the record it was
  /// applying must not drop that upload.
  final _keepQueued = <SyncKey>{};

  Transaction get _t {
    if (_closed) throw StateError('SyncTxn used after its transaction ended');
    return _txn;
  }

  int get _now => _store._clock().millisecondsSinceEpoch;

  /// Before the first write: the triggers off, foreign keys checked at the
  /// end (both last until the transaction ends).
  Future<void> _write() async {
    final t = _t;
    if (_writing) return;
    _writing = true;
    await t.execute('PRAGMA defer_foreign_keys = ON');
    await t.rawUpdate(SyncTracking.pauseSql);
  }

  Future<void> _finish() async {
    if (!_writing) return;
    for (final table in _written) {
      final broken = await _t.rawQuery('PRAGMA foreign_key_check($table)');
      if (broken.isNotEmpty) {
        final b = broken.first;
        throw StateError('FOREIGN KEY constraint failed: $table row ${b['rowid']} → ${b['parent']}');
      }
    }
    await _t.rawUpdate(SyncTracking.resumeSql);
  }

  // ---- bookkeeping -----------------------------------------------------

  @override
  Future<SyncState> state() async {
    final row = (await _t.query('sync_state', where: 'id = 1')).firstOrNull ?? const {};
    final cursors = {
      for (final r in await _t.query('sync_cursors'))
        r['collection'] as String: r['server_micros'] as int,
    };
    return SyncState(
      deviceId: row['device_id'] as String?,
      ownerUid: row['owner_uid'] as String?,
      hlc: row['hlc'] as int? ?? 0,
      lastPulledHeadMicros: row['last_pulled_head'] as int?,
      cursors: Map.unmodifiable(cursors),
      budgetDay: row['budget_day'] as int?,
      budgetUsed: row['budget_used'] as int? ?? 0,
      lastHealthAt: row['last_health_at'] as int?,
    );
  }

  Future<void> _setState(Map<String, Object?> values) async {
    await _write();
    await _t.update('sync_state', values, where: 'id = 1');
  }

  @override
  Future<void> setDeviceId(String deviceId) => _setState({'device_id': deviceId});

  @override
  Future<void> setOwner(String? uid) => _setState({'owner_uid': uid});

  Future<int> _hlc() async =>
      Sqflite.firstIntValue(await _t.rawQuery('SELECT hlc FROM sync_state WHERE id = 1')) ?? 0;

  @override
  Future<int> stamp(int nowMs, {int previous = 0}) async {
    final at = HybridClock.stamp(await _hlc(), nowMs, previous: previous);
    await observeClock(at);
    return at;
  }

  @override
  Future<void> observeClock(int value) async {
    await _write();
    await _t.rawUpdate('UPDATE sync_state SET hlc = MAX(hlc, ?) WHERE id = 1', [value]);
  }

  @override
  Future<void> setCursor(String collection, int serverMicros) async {
    await _write();
    await _t.rawInsert('INSERT OR REPLACE INTO sync_cursors (collection, server_micros) VALUES (?, ?)',
        [collection, serverMicros]);
  }

  @override
  Future<void> setLastPulledHead(int? serverMicros) => _setState({'last_pulled_head': serverMicros});

  @override
  Future<void> resetPullState() async {
    await _write();
    await _t.delete('sync_cursors');
    await _t.delete('sync_parked');
    await _t.update('sync_state', {'last_pulled_head': null}, where: 'id = 1');
  }

  @override
  Future<void> setWriteBudget(int day, int used) => _setState({'budget_day': day, 'budget_used': used});

  @override
  Future<void> setLastHealthAt(int ms) => _setState({'last_health_at': ms});

  // ---- records ---------------------------------------------------------

  Future<Map<String, Object?>?> _row(SyncEntitySpec spec, String id) async => (await _t.query(
        spec.table,
        where: 'id = ?',
        whereArgs: [SqliteSyncStore._rowId(spec, id)],
        limit: 1,
      ))
          .firstOrNull;

  @override
  Future<LocalRecord?> read(SyncEntity entity, String id) async {
    final spec = SyncSchema.of(entity);
    final row = await _row(spec, id);
    if (row == null) return null;
    final c = spec.children;
    final children = c == null
        ? null
        : [
            for (final r in await _t.query(c.table,
                where: '${c.parentColumn} = ?', whereArgs: [id], orderBy: 'rowid'))
              _readableJson(c.fields, c.table, r),
          ];
    final fields = SyncCodec.rowToFields(spec, _readableJson(spec.fields, spec.table, row), childRows: children);
    await _joinCopies(spec.fields, [fields]);
    if (c != null && fields[c.name] is List) {
      await _joinCopies(c.fields, (fields[c.name] as List).cast<Map<String, Object?>>());
    }
    return LocalRecord(entity: entity, id: id, fields: fields, updatedAt: row['updated_at'] as int);
  }

  /// [row] with any JSON column that isn't JSON read as NULL. The app only
  /// writes encoded JSON, but one damaged value must not stop every upload
  /// (the codec would throw on it each time the record is read).
  static Map<String, Object?> _readableJson(List<SyncField> fields, String table, Map<String, Object?> row) {
    Map<String, Object?>? out;
    for (final f in fields) {
      if (f.type != SyncFieldType.json) continue;
      final v = row[f.column];
      if (v is! String) continue;
      try {
        jsonDecode(v);
      } on FormatException {
        debugPrint('Sync: $table.${f.column} of ${row['id']} is not JSON; read as empty');
        (out ??= {...row})[f.column] = null;
      }
    }
    return out ?? row;
  }

  /// Fills in the fields documents copy from a referenced row (a set's
  /// exercise name), read from that row.
  Future<void> _joinCopies(List<SyncField> fields, List<Map<String, Object?>> records) async {
    for (final f in fields) {
      final ref = f.ref;
      if (ref == null || ref.copies.isEmpty) continue;
      final target = SyncSchema.of(ref.target);
      final ids = {for (final r in records) ?r[f.name] as String?};
      if (ids.isEmpty) continue;
      final columns = {
        for (final MapEntry(key: docField, value: targetField) in ref.copies.entries)
          docField: target.field(targetField)!.column,
      };
      final rows = {
        for (final r in await _t.query(target.table,
            columns: ['id', ...columns.values.toSet()],
            where: 'id IN (${List.filled(ids.length, '?').join(', ')})',
            whereArgs: ids.toList()))
          r['id']: r,
      };
      for (final rec in records) {
        final row = rows[rec[f.name]];
        if (row == null) continue;
        for (final MapEntry(key: docField, value: column) in columns.entries) {
          rec[docField] = row[column];
        }
      }
    }
  }

  @override
  Future<bool> exists(SyncEntity entity, String id) async {
    final spec = SyncSchema.of(entity);
    return (await _t.query(spec.table,
            columns: ['1'], where: 'id = ?', whereArgs: [SqliteSyncStore._rowId(spec, id)], limit: 1))
        .isNotEmpty;
  }

  @override
  Future<List<String>> ids(SyncEntity entity) async {
    final spec = SyncSchema.of(entity);
    if (spec.singletonId != null) {
      return await exists(entity, spec.singletonId!) ? [spec.singletonId!] : const [];
    }
    return [for (final r in await _t.query(spec.table, columns: ['id'])) r['id'] as String];
  }

  @override
  Future<void> write(SyncEntity entity, String id, Map<String, Object?> fields, {required int updatedAt}) async {
    await _write();
    final spec = SyncSchema.of(entity);
    final stored = SyncCodec.storable(spec, fields);
    final row = SyncCodec.fieldsToRow(spec, stored);
    // The CHECKs a v1-origin install lacks, as a fresh install's would.
    Schema.checkRow(spec.table, row);
    if (entity == SyncEntity.session && !await _keepForImportKey(id, row, updatedAt)) return;
    final key = SqliteSyncStore._rowId(spec, id);
    final values = {...row, Schema.syncedColumn: updatedAt};
    final updated = await _t.update(spec.table, values, where: 'id = ?', whereArgs: [key]);
    if (updated == 0) await _t.insert(spec.table, {...values, 'id': key});
    _written.add(spec.table);
    final c = spec.children;
    final items = SyncCodec.fieldsToChildRows(spec, id, stored);
    if (c != null && items != null) await _writeChildren(c, id, items);
  }

  /// Updates the items that are still listed (by id, wherever they were),
  /// inserts the new ones and deletes the rest.
  Future<void> _writeChildren(SyncChildSpec c, String parentId, List<Map<String, Object?>> items) async {
    final listed = {for (final i in items) i['id']};
    for (final r in await _t.query(c.table, columns: ['id'], where: '${c.parentColumn} = ?', whereArgs: [parentId])) {
      if (!listed.contains(r['id'])) await _t.delete(c.table, where: 'id = ?', whereArgs: [r['id']]);
    }
    for (final item in items) {
      final values = {...item}..remove('id');
      final updated = await _t.update(c.table, values, where: 'id = ?', whereArgs: [item['id']]);
      if (updated == 0) await _t.insert(c.table, item);
    }
    _written.add(c.table);
  }

  /// Whether the session [id] with [row] (the version [updatedAt]) may be
  /// stored. Another workout with its import key (one file imported on two
  /// phones) loses if its id is the larger one: it is deleted here with its
  /// sets, and the deletes queued. If [id] is the larger one, it is the
  /// loser: it isn't stored, its tombstone (stamped past the version that
  /// arrived, so the cloud takes it) is queued, and its sets, when they
  /// arrive, go with it.
  Future<bool> _keepForImportKey(String id, Map<String, Object?> row, int updatedAt) async {
    final current = await _t.query('workout_sessions',
        columns: ['import_source', 'import_key', Schema.syncedColumn], where: 'id = ?', whereArgs: [id]);
    final before = current.firstOrNull;
    final source = row.containsKey('import_source') ? row['import_source'] : before?['import_source'];
    final importKey = row.containsKey('import_key') ? row['import_key'] : before?['import_key'];
    if (source == null || importKey == null) return true;
    final others = await _t.query('workout_sessions',
        columns: ['id', Schema.syncedColumn],
        where: 'import_source = ? AND import_key = ? AND id <> ?',
        whereArgs: [source, importKey, id]);
    for (final other in others) {
      final otherId = other['id'] as String;
      if (otherId.compareTo(id) < 0) {
        // The other workout stays; this one goes everywhere.
        final previous = math.max(before?[Schema.syncedColumn] as int? ?? 0, updatedAt);
        await _deleteQueued(SyncEntity.session, id, await stamp(_now, previous: previous));
        return false;
      }
      await _deleteQueued(SyncEntity.session, otherId, await stamp(_now, previous: other[Schema.syncedColumn] as int));
    }
    return true;
  }

  /// Deletes a record as the engine would push it: tombstones for it and
  /// what cascades, all queued and kept queued.
  Future<void> _deleteQueued(SyncEntity entity, String id, int deletedAt) async {
    final result = await delete(entity, id, deletedAt: deletedAt);
    for (final k in [SyncKey(entity, id), ...result.removed]) {
      await enqueue(k.entity, k.id, nowMs: _now);
      _keepQueued.add(k);
    }
    for (final k in result.detached) {
      final rec = await read(k.entity, k.id);
      if (rec == null) continue;
      await write(k.entity, k.id, SyncCodec.storable(SyncSchema.of(k.entity), rec.fields),
          updatedAt: await stamp(_now, previous: rec.updatedAt));
      await enqueue(k.entity, k.id, nowMs: _now);
      _keepQueued.add(k);
    }
  }

  @override
  Future<DeleteResult> delete(SyncEntity entity, String id, {required int deletedAt}) async {
    await _write();
    await addTombstone(entity, id, deletedAt);
    if (!await exists(entity, id)) return const DeleteResult();
    final removed = <SyncKey>[];
    final detached = <SyncKey>[];
    var restricted = false;
    // The registry's rules for a deleted parent are the schema's ON DELETE
    // clauses (a test checks): CASCADE, SET NULL, and RESTRICT for what
    // falls back to a placeholder (an exercise sets or items still use).
    for (final child in SyncSchema.entities) {
      for (final f in child.refFields) {
        if (f.ref!.target != entity) continue;
        final ids = [
          for (final r in await _t.query(child.table, columns: ['id'], where: '${f.column} = ?', whereArgs: [id]))
            '${r['id']}',
        ];
        switch (f.ref!.whenDeleted) {
          case DeletedParent.cascade:
            removed.addAll([for (final i in ids) SyncKey(child.entity, i)]);
          case DeletedParent.setNull:
            detached.addAll([for (final i in ids) SyncKey(child.entity, i)]);
          case DeletedParent.placeholder:
            if (ids.isNotEmpty) restricted = true;
        }
      }
      final c = child.children;
      if (c == null) continue;
      for (final f in c.fields) {
        if (f.ref?.target != entity) continue;
        final used = await _t.query(c.table, columns: ['1'], where: '${f.column} = ?', whereArgs: [id], limit: 1);
        if (used.isNotEmpty) restricted = true;
      }
    }
    if (restricted) return const DeleteResult();
    final spec = SyncSchema.of(entity);
    // Foreign keys do the rest: sets and goals go, references are cleared.
    await _t.delete(spec.table, where: 'id = ?', whereArgs: [SqliteSyncStore._rowId(spec, id)]);
    for (final k in removed) {
      await addTombstone(k.entity, k.id, deletedAt);
    }
    _written.add(spec.table);
    return DeleteResult(removed: removed, detached: detached);
  }

  @override
  Future<void> insertPlaceholder(SyncEntity entity, String id, Map<String, Object?> fields) async {
    if (await exists(entity, id)) return;
    await _write();
    final spec = SyncSchema.of(entity);
    final row = SyncCodec.fieldsToRow(spec, SyncCodec.storable(spec, fields));
    // A stand-in from copied names: a blank one gets the repaired value
    // rather than refusing the record that needs it.
    for (final c in Schema.dartChecks) {
      if (c.table == spec.table && row.containsKey(c.column) && !c.holds(row[c.column])) {
        row[c.column] = c.repairValue;
      }
    }
    await _t.insert(spec.table, {...row, 'id': SqliteSyncStore._rowId(spec, id), Schema.syncedColumn: 0});
    _written.add(spec.table);
  }

  @override
  Future<Map<String, Object?>?> removedRoutine(String id) async {
    final removed = await RoutineRepository.readIn(_t, [id]);
    return removed.routines.isEmpty ? null : removed.toJson();
  }

  @override
  Future<bool> isReferenced(SyncEntity child, String field, String parentId) async {
    final spec = SyncSchema.of(child);
    final column = spec.field(field)!.column;
    return (await _t.query(spec.table, columns: ['1'], where: '$column = ?', whereArgs: [parentId], limit: 1))
        .isNotEmpty;
  }

  // ---- tombstones ------------------------------------------------------

  @override
  Future<int?> tombstone(SyncEntity entity, String id) async => Sqflite.firstIntValue(await _t.rawQuery(
      'SELECT deleted_at FROM sync_tombstones WHERE entity = ? AND entity_id = ?', [entity.key, id]));

  @override
  Future<void> addTombstone(SyncEntity entity, String id, int deletedAt) async {
    await _write();
    await _t.rawInsert(
        'INSERT OR REPLACE INTO sync_tombstones (entity, entity_id, deleted_at) VALUES (?, ?, ?)',
        [entity.key, id, deletedAt]);
  }

  @override
  Future<void> removeTombstone(SyncEntity entity, String id) async {
    await _write();
    await _t.delete('sync_tombstones', where: 'entity = ? AND entity_id = ?', whereArgs: [entity.key, id]);
  }

  // ---- outbox ----------------------------------------------------------

  static OutboxEntry? _entry(Map<String, Object?> r) {
    final entity = SyncEntity.fromKey(r['entity'] as String);
    if (entity == null) return null;
    return OutboxEntry(
      entity: entity,
      id: r['entity_id'] as String,
      seq: r['seq'] as int,
      queuedAt: r['queued_at'] as int,
      attempts: r['attempts'] as int,
      lastError: r['last_error'] as String?,
      retryAt: r['retry_at'] as int?,
    );
  }

  @override
  Future<List<OutboxEntry>> outbox({required int limit, int afterSeq = 0, int? dueAt}) async {
    final rows = await _t.query(
      'sync_outbox',
      where: dueAt == null ? 'seq > ?' : 'seq > ? AND (retry_at IS NULL OR retry_at <= ?)',
      whereArgs: [afterSeq, ?dueAt],
      orderBy: 'seq',
      limit: limit,
    );
    return [for (final r in rows) ?_entry(r)];
  }

  @override
  Future<OutboxEntry?> outboxEntry(SyncEntity entity, String id) async {
    final rows = await _t.query('sync_outbox',
        where: 'entity = ? AND entity_id = ?', whereArgs: [entity.key, id], limit: 1);
    return rows.isEmpty ? null : _entry(rows.single);
  }

  @override
  Future<void> enqueue(SyncEntity entity, String id, {required int nowMs}) async {
    await _write();
    await _t.rawInsert('INSERT OR REPLACE INTO sync_outbox (entity, entity_id, queued_at) VALUES (?, ?, ?)',
        [entity.key, id, nowMs]);
  }

  @override
  Future<int> enqueueAll({required int nowMs, Set<SyncEntity>? only}) async {
    await _write();
    final specs = [
      for (final s in SyncSchema.entities)
        if (only == null || only.contains(s.entity)) s,
    ];
    String idOf(SyncEntitySpec s) => s.singletonId == null ? 'id' : "'${s.singletonId}'";
    final keys = [for (final s in specs) "'${s.entity.key}'"].join(', ');
    final changed = [
      for (final s in specs)
        "SELECT '${s.entity.key}' AS entity, ${idOf(s)} AS entity_id FROM ${s.table} WHERE ${Schema.syncedColumn} > 0",
    ];
    final deleted = 'SELECT entity, entity_id FROM sync_tombstones${only == null ? '' : ' WHERE entity IN ($keys)'}';
    // Parents first, in the registry's order, then the deletes.
    for (final select in [...changed, deleted]) {
      await _t.rawInsert(
          'INSERT OR REPLACE INTO sync_outbox (entity, entity_id, queued_at) SELECT entity, entity_id, ? FROM ($select)',
          [nowMs]);
    }
    return Sqflite.firstIntValue(
            await _t.rawQuery('SELECT COUNT(*) FROM (${[...changed, deleted].join(' UNION ')})')) ??
        0;
  }

  @override
  Future<void> ack(Iterable<OutboxEntry> entries) async {
    if (entries.isEmpty) return;
    await _write();
    final batch = _t.batch();
    for (final e in entries) {
      batch.delete('sync_outbox',
          where: 'seq = ? AND entity = ? AND entity_id = ?', whereArgs: [e.seq, e.entity.key, e.id]);
    }
    await batch.commit(noResult: true);
  }

  @override
  Future<void> dequeue(SyncEntity entity, String id) async {
    if (_keepQueued.contains(SyncKey(entity, id))) return;
    await _write();
    await _t.delete('sync_outbox', where: 'entity = ? AND entity_id = ?', whereArgs: [entity.key, id]);
  }

  @override
  Future<void> recordFailure(Iterable<OutboxEntry> entries, {required String error, int? retryAt}) async {
    if (entries.isEmpty) return;
    await _write();
    final batch = _t.batch();
    for (final e in entries) {
      batch.rawUpdate(
          'UPDATE sync_outbox SET attempts = attempts + 1, last_error = ?, retry_at = ? '
          'WHERE seq = ? AND entity = ? AND entity_id = ?',
          [error, retryAt, e.seq, e.entity.key, e.id]);
    }
    await batch.commit(noResult: true);
  }

  @override
  Future<void> clearRetries() async {
    await _write();
    await _t.rawUpdate('UPDATE sync_outbox SET retry_at = NULL WHERE retry_at IS NOT NULL');
  }

  @override
  Future<void> clearOutbox() async {
    await _write();
    await _t.delete('sync_outbox');
  }

  @override
  Future<OutboxStats> outboxStats() async {
    final r = (await _t.rawQuery('SELECT COUNT(*) AS n, MIN(queued_at) AS oldest FROM sync_outbox')).single;
    return OutboxStats(count: r['n'] as int, oldestQueuedAt: r['oldest'] as int?);
  }

  // ---- parked documents --------------------------------------------------

  @override
  Future<void> park(ParkedDoc doc) async {
    await _write();
    final key = doc.key;
    final existing = (await _t.query('sync_parked',
            columns: ['doc_updated_at', 'parked_at'],
            where: 'entity = ? AND entity_id = ?',
            whereArgs: [key.entity.key, key.id]))
        .firstOrNull;
    if (existing != null && (existing['doc_updated_at'] as int) > doc.doc.updatedAt) return;
    final d = doc.doc;
    await _t.rawInsert(
      'INSERT OR REPLACE INTO sync_parked '
      '(entity, entity_id, doc, doc_updated_at, waiting_entity, waiting_id, parked_at) '
      'VALUES (?, ?, ?, ?, ?, ?, ?)',
      [
        key.entity.key,
        key.id,
        jsonEncode({
          'collection': d.collection,
          'id': d.id,
          'data': d.data,
          'updatedAt': d.updatedAt,
          'deviceId': d.deviceId,
          'deleted': d.deleted,
          'serverMicros': d.serverMicros,
        }),
        d.updatedAt,
        doc.waitingFor.entity.key,
        doc.waitingFor.id,
        existing == null ? doc.parkedAt : math.min(existing['parked_at'] as int, doc.parkedAt),
      ],
    );
  }

  @override
  Future<List<ParkedDoc>> parked() async => [
        for (final r in await _t.query('sync_parked', orderBy: 'rowid')) ?_parked(r),
      ];

  static ParkedDoc? _parked(Map<String, Object?> r) {
    final waiting = SyncEntity.fromKey(r['waiting_entity'] as String);
    final d = jsonDecode(r['doc'] as String) as Map<String, Object?>;
    if (waiting == null || SyncSchema.forDoc(d['collection'] as String, d['id'] as String) == null) return null;
    return ParkedDoc(
      doc: RemoteDoc(
        collection: d['collection'] as String,
        id: d['id'] as String,
        data: (d['data'] as Map).cast<String, Object?>(),
        updatedAt: d['updatedAt'] as int,
        deviceId: d['deviceId'] as String,
        deleted: d['deleted'] as bool,
        serverMicros: d['serverMicros'] as int,
      ),
      waitingFor: SyncKey(waiting, r['waiting_id'] as String),
      parkedAt: r['parked_at'] as int,
    );
  }

  @override
  Future<void> unpark(SyncEntity entity, String id) async {
    await _write();
    await _t.delete('sync_parked', where: 'entity = ? AND entity_id = ?', whereArgs: [entity.key, id]);
  }

  // ---- erase -------------------------------------------------------------

  @override
  Future<void> eraseSyncedData() async {
    await _write();
    // Children before parents, so no foreign key refuses; every exercise
    // goes and the bundled ones come back.
    for (final t in Schema.tables.reversed) {
      if (SqliteSyncStore.bookkeepingTables.contains(t.name)) continue;
      await _t.delete(t.name);
    }
    await _store.reseedLibrary(_t);
    for (final t in ['sync_outbox', 'sync_tombstones', 'sync_parked', 'sync_cursors']) {
      await _t.delete(t);
    }
    await _t.update('sync_state', {'last_pulled_head': null}, where: 'id = 1');
    _keepQueued.clear();
  }
}
