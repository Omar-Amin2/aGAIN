import 'package:flutter/foundation.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:workout_tracker/db/database_helper.dart';
import 'package:workout_tracker/db/library_seed.dart';
import 'package:workout_tracker/db/schema.dart';
import 'package:workout_tracker/db/sqlite_sync_store.dart';
import 'package:workout_tracker/db/sync_triggers.dart';
import 'package:workout_tracker/services/cloud/cloud_consent.dart';
import 'package:workout_tracker/services/cloud/fake_sync_remote.dart';
import 'package:workout_tracker/services/cloud/memory_sync_store.dart';
import 'package:workout_tracker/services/cloud/sync_engine.dart';
import 'package:workout_tracker/services/cloud/sync_models.dart';
import 'package:workout_tracker/services/cloud/sync_schema.dart';
import 'package:workout_tracker/services/cloud/sync_store.dart';

/// Shared test clock: devices and the fake server read it (each device may
/// add its own skew).
class TestClock {
  TestClock([DateTime? start]) : _now = start ?? DateTime.utc(2026, 10, 6, 9);

  DateTime _now;
  DateTime now() => _now;
  int get ms => _now.millisecondsSinceEpoch;
  void advance(Duration d) => _now = _now.add(d);
}

const uid = 'alice';

final consent = CloudConsent(version: CloudConsent.currentVersion, cloudAt: DateTime.utc(2026, 10, 1));

/// Body data switched on a day after [consent] (a later decision, so it
/// wins over [consent] when the account and the phone are compared).
final bodyConsent = CloudConsent(
  version: CloudConsent.currentVersion,
  cloudAt: DateTime.utc(2026, 10, 1),
  bodyDataAt: DateTime.utc(2026, 10, 2),
);

/// Body data switched off again, after [bodyConsent].
final bodyOffConsent = CloudConsent(
  version: CloudConsent.currentVersion,
  cloudAt: DateTime.utc(2026, 10, 1),
  changedAt: DateTime.utc(2026, 10, 3),
);

/// The bundled library both devices ship with.
const library = <String, Map<String, Object?>>{
  'seed-bench': {'name': 'Bench Press', 'muscleGroup': 'Chest', 'equipmentType': 'Barbell'},
  'seed-squat': {'name': 'Back Squat', 'muscleGroup': 'Legs', 'equipmentType': 'Barbell'},
  'seed-row': {'name': 'Barbell Row', 'muscleGroup': 'Back', 'equipmentType': 'Barbell'},
};

/// A shared fake Firestore on the test clock.
FakeSyncRemote fakeRemote(TestClock clock) => FakeSyncRemote(clockMicros: () => clock.now().microsecondsSinceEpoch);

/// The two [SyncStore]s: the reference one in memory, and the app's on
/// SQLite (schema v7, with its triggers).
enum StoreKind { memory, sqlite }

/// A phone's database for sync tests, on either store: what the app's
/// repositories and the v7 triggers do to it (put, remove, a restore's
/// untracked writes, the bundled library) and what a test inspects.
abstract class TestDb {
  /// The engine's store.
  SyncStore get store;

  /// Inserts or updates a row as a repository would: only the given fields
  /// change, and a routine's items are matched by id. Tracked (stamped,
  /// queued while attached) unless inside [untracked], where [updatedAt]
  /// is stored as given. Throws a [StateError] where SQLite refuses.
  Future<void> put(SyncEntity entity, String id, Map<String, Object?> fields, {int? updatedAt});

  /// Deletes a row with SQLite's cascades, as a repository would.
  Future<void> remove(SyncEntity entity, String id);

  /// Runs [body] with the triggers off, like a restore.
  Future<void> untracked(Future<void> Function() body);

  /// Adds bundled library exercises (`updatedAt` 0, never uploaded).
  Future<void> seedLibrary(Map<String, Map<String, Object?>> exercises);

  Future<LocalRecord?> record(SyncEntity entity, String id);
  Future<Map<String, LocalRecord>> records(SyncEntity entity);
  Future<Map<SyncKey, int>> tombstones();
  Future<List<OutboxEntry>> outbox();
  Future<List<ParkedDoc>> parked();
  Future<SyncState> state();

  /// What syncs, comparable across devices of one kind and with
  /// [remoteSnapshot]: per entity the rows anyone changed, plus tombstones.
  Future<Map<String, Object?>> snapshot();
}

/// [TestDb] on [MemorySyncStore].
class MemoryTestDb implements TestDb {
  MemoryTestDb(this.memory);

  final MemorySyncStore memory;

  @override
  SyncStore get store => memory;

  @override
  Future<void> put(SyncEntity entity, String id, Map<String, Object?> fields, {int? updatedAt}) =>
      memory.put(entity, id, fields, updatedAt: updatedAt);

  @override
  Future<void> remove(SyncEntity entity, String id) => memory.remove(entity, id);

  @override
  Future<void> untracked(Future<void> Function() body) => memory.untracked(body);

  @override
  Future<void> seedLibrary(Map<String, Map<String, Object?>> exercises) => memory.seedLibrary(exercises);

  @override
  Future<LocalRecord?> record(SyncEntity entity, String id) async => memory.record(entity, id);

  @override
  Future<Map<String, LocalRecord>> records(SyncEntity entity) async => memory.records(entity);

  @override
  Future<Map<SyncKey, int>> tombstones() async => memory.tombstones;

  @override
  Future<List<OutboxEntry>> outbox() async => memory.outbox;

  @override
  Future<List<ParkedDoc>> parked() async => memory.parkedDocs;

  @override
  Future<SyncState> state() async => memory.state;

  @override
  Future<Map<String, Object?>> snapshot() async => memory.snapshot();
}

/// [TestDb] on the app's database: `DatabaseHelper` creates it at the
/// latest schema, the engine works through [SqliteSyncStore], and app
/// writes go through plain SQL, so the v7 triggers do the tracking. The
/// triggers are recreated from `SyncTriggers` with the time read from
/// [clock] (`test_clock`) instead of the wall clock, so a phone's clock can
/// be wrong on purpose.
class SqliteTestDb implements TestDb {
  SqliteTestDb._(this.db, this._clock) {
    store = SqliteSyncStore(db, clock: _clock, reseedLibrary: _reseed);
  }

  static const _now = '(SELECT now_ms FROM test_clock WHERE id = 1)';

  static Future<SqliteTestDb> open({required DateTime Function() clock}) async {
    sqfliteFfiInit();
    final helper = await DatabaseHelper.open(
      factory: databaseFactoryFfiNoIsolate,
      path: inMemoryDatabasePath,
      singleInstance: false,
    );
    final db = helper.db;
    await db.execute('CREATE TABLE test_clock (id INTEGER PRIMARY KEY CHECK (id = 1), now_ms INTEGER NOT NULL)');
    await db.insert('test_clock', {'id': 1, 'now_ms': clock().millisecondsSinceEpoch});
    for (final sql in SyncTriggers.drop(Schema.version)) {
      await db.execute(sql);
    }
    for (final sql in SyncTriggers.create(Schema.version, now: _now)) {
      await db.execute(sql);
    }
    return SqliteTestDb._(db, clock);
  }

  final Database db;
  final DateTime Function() _clock;
  final _library = <String, Map<String, Object?>>{};
  @override
  late final SqliteSyncStore store;

  Future<void> close() => db.close();

  Future<void> _reseed(Transaction txn) async {
    final batch = txn.batch();
    DatabaseHelper.addSeedRows(batch, LibrarySeed.empty);
    await batch.commit(noResult: true);
    for (final MapEntry(key: id, value: fields) in _library.entries) {
      await txn.insert('exercises', _libraryRow(id, fields));
    }
  }

  static Map<String, Object?> _libraryRow(String id, Map<String, Object?> fields) {
    final spec = SyncSchema.of(SyncEntity.exercise);
    return {...SyncCodec.fieldsToRow(spec, {...fields, 'isCustom': false}), 'id': id};
  }

  static Object _rowId(SyncEntitySpec spec, String id) => spec.singletonId == null ? id : 1;

  /// The device's time, for the triggers.
  Future<void> _tick(DatabaseExecutor e) =>
      e.update('test_clock', {'now_ms': _clock().millisecondsSinceEpoch}, where: 'id = 1');

  /// Sets the triggers' time to the device's now, before writes made
  /// outside [put] and [remove] (the app's repositories on [db]).
  Future<void> tick() => _tick(db);

  static Future<T> _asStateError<T>(Future<T> Function() body) async {
    try {
      return await body();
    } on DatabaseException catch (e) {
      throw StateError('$e');
    }
  }

  @override
  Future<void> put(SyncEntity entity, String id, Map<String, Object?> fields, {int? updatedAt}) =>
      _asStateError(() => db.transaction((txn) async {
            await _tick(txn);
            final spec = SyncSchema.of(entity);
            final stored = SyncCodec.storable(spec, fields);
            final row = SyncCodec.fieldsToRow(spec, stored);
            if (updatedAt != null && await SyncTracking.isPaused(txn)) row[Schema.syncedColumn] = updatedAt;
            final key = _rowId(spec, id);
            final exists = (await txn.query(spec.table, where: 'id = ?', whereArgs: [key])).isNotEmpty;
            if (!exists) {
              await txn.insert(spec.table, {...row, 'id': key});
            } else if (row.isNotEmpty) {
              await txn.update(spec.table, row, where: 'id = ?', whereArgs: [key]);
            }
            final c = spec.children;
            final items = SyncCodec.fieldsToChildRows(spec, id, stored);
            if (c == null || items == null) return;
            final listed = {for (final i in items) i['id']};
            for (final r in await txn.query(c.table, where: '${c.parentColumn} = ?', whereArgs: [id])) {
              if (!listed.contains(r['id'])) await txn.delete(c.table, where: 'id = ?', whereArgs: [r['id']]);
            }
            for (final item in items) {
              final n = await txn.update(c.table, {...item}..remove('id'), where: 'id = ?', whereArgs: [item['id']]);
              if (n == 0) await txn.insert(c.table, item);
            }
          }));

  @override
  Future<void> remove(SyncEntity entity, String id) => _asStateError(() => db.transaction((txn) async {
        await _tick(txn);
        final spec = SyncSchema.of(entity);
        await txn.delete(spec.table, where: 'id = ?', whereArgs: [_rowId(spec, id)]);
      }));

  @override
  Future<void> untracked(Future<void> Function() body) => SyncTracking.pausedWhile(db, body);

  @override
  Future<void> seedLibrary(Map<String, Map<String, Object?>> exercises) async {
    _library.addAll(exercises);
    for (final MapEntry(key: id, value: fields) in exercises.entries) {
      await db.insert('exercises', _libraryRow(id, fields));
    }
  }

  Future<T> _read<T>(Future<T> Function(SyncTxn t) body) => store.transaction(body);

  @override
  Future<LocalRecord?> record(SyncEntity entity, String id) => _read((t) => t.read(entity, id));

  @override
  Future<Map<String, LocalRecord>> records(SyncEntity entity) async {
    final spec = SyncSchema.of(entity);
    final ids = [
      for (final r in await db.query(spec.table, columns: ['id'], orderBy: 'rowid'))
        spec.singletonId ?? '${r['id']}',
    ];
    return _read((t) async => {for (final id in ids) id: (await t.read(entity, id))!});
  }

  @override
  Future<Map<SyncKey, int>> tombstones() async => {
        for (final r in await db.query('sync_tombstones', orderBy: 'rowid'))
          SyncKey(SyncEntity.fromKey(r['entity'] as String)!, r['entity_id'] as String): r['deleted_at'] as int,
      };

  @override
  Future<List<OutboxEntry>> outbox() => _read((t) => t.outbox(limit: 1 << 30));

  @override
  Future<List<ParkedDoc>> parked() => _read((t) => t.parked());

  @override
  Future<SyncState> state() => _read((t) => t.state());

  @override
  Future<Map<String, Object?>> snapshot() async {
    final out = <String, Object?>{};
    for (final spec in SyncSchema.entities) {
      final rows = await records(spec.entity);
      out[spec.entity.key] = {
        for (final MapEntry(key: id, value: r) in rows.entries)
          if (r.updatedAt > 0) id: SyncCodec.storable(spec, r.fields),
      };
    }
    out['tombstones'] = {for (final k in (await tombstones()).keys) k.toString()};
    return out;
  }
}

/// A fresh [TestDb] of [kind] on [clock].
Future<TestDb> openTestDb(StoreKind kind, {required DateTime Function() clock}) async => switch (kind) {
  StoreKind.memory => MemoryTestDb(MemorySyncStore(clock: clock)),
  StoreKind.sqlite => await SqliteTestDb.open(clock: clock),
};

/// One phone: a database, an engine and the app actions a user takes.
///
/// On the memory store unless [db] says otherwise; [store] and the
/// synchronous [sets] and [sessions] are the memory store's, for tests that
/// inspect it directly.
class Device {
  Device(
    this.name, {
    required this.remote,
    required this.clock,
    this.skew = Duration.zero,
    String? installId,
    SyncLimits limits = const SyncLimits(),
    MemorySyncStore? store,
    TestDb? db,
    InstallIdStore? installIds,
  }) : assert(store == null || db == null),
       installIds = installIds ?? MemoryInstallIdStore(installId ?? 'install-$name') {
    this.db = db ?? MemoryTestDb(store ?? MemorySyncStore(clock: now));
    engine = SyncEngine(
      store: this.db.store,
      remote: remote,
      installIds: this.installIds,
      clock: now,
      limits: limits,
      appVersion: '1.0.0',
      yieldToUi: () async {},
    );
  }

  final String name;
  final FakeSyncRemote remote;
  final TestClock clock;
  Duration skew;
  final InstallIdStore installIds;
  late final TestDb db;
  late final SyncEngine engine;
  var account = SyncAccount(uid: uid, consent: consent);
  var _ids = 0;

  /// The memory store (memory devices only).
  MemorySyncStore get store => (db as MemoryTestDb).memory;

  DateTime now() => clock.now().add(skew);

  String newId(String kind) => '$name-$kind-${++_ids}';

  Future<void> install() => db.seedLibrary(library);

  Future<AttachResult> signIn({AttachMode mode = AttachMode.merge, String as = uid}) {
    account = SyncAccount(uid: as, consent: account.consent);
    return engine.attach(as, mode: mode);
  }

  Future<SyncReport> sync({
    SyncDirection direction = SyncDirection.both,
    bool ignoreBackoff = true,
    void Function(SyncProgress)? onProgress,
  }) => engine.syncOnce(account: account, direction: direction, ignoreBackoff: ignoreBackoff, onProgress: onProgress);

  Future<SyncReport> push() => sync(direction: SyncDirection.pushOnly);
  Future<SyncReport> pull() => sync(direction: SyncDirection.pullOnly);

  // ---- app actions ----

  /// A [legacy] session has no writer, like every session from before v7
  /// (and anything a seeder writes).
  Future<String> startSession({String? id, String? routineId, bool legacy = false}) async {
    final sid = id ?? newId('session');
    await db.put(SyncEntity.session, sid, {
      'date': now().millisecondsSinceEpoch,
      'durationSeconds': 0,
      'routineId': routineId,
      'finishedAt': null,
      'writerDeviceId': legacy ? null : (await installIds.read()) ?? 'install-$name',
    });
    return sid;
  }

  /// The app's `pruneEmptySessions` on the next launch: this phone's
  /// sessions with no sets (money.md §3.4, `SyncSchema.isWrittenHere`).
  /// Returns the pruned ids.
  Future<List<String>> pruneEmptySessions() async {
    final deviceId = (await db.state()).deviceId ?? (await installIds.read()) ?? 'install-$name';
    final pruned = <String>[];
    final sets = await allSets();
    for (final MapEntry(key: id, value: s) in (await allSessions()).entries) {
      final hasSets = sets.values.any((e) => e.fields['sessionId'] == id);
      if (!hasSets && SyncSchema.isWrittenHere(s.fields[SyncSchema.writerField], deviceId)) {
        await db.remove(SyncEntity.session, id);
        pruned.add(id);
      }
    }
    return pruned;
  }

  Future<String> logSet(
    String sessionId, {
    String? id,
    String exerciseId = 'seed-bench',
    int reps = 5,
    double weightKg = 100,
    int setNumber = 1,
  }) async {
    final setId = id ?? newId('set');
    await db.put(SyncEntity.set, setId, {
      'sessionId': sessionId,
      'exerciseId': exerciseId,
      'reps': reps,
      'weightKg': weightKg,
      'rpe': null,
      'setNumber': setNumber,
      'loggedAt': now().millisecondsSinceEpoch,
    });
    return setId;
  }

  Future<void> editSet(String id, {int? reps, double? weightKg}) =>
      db.put(SyncEntity.set, id, {'reps': ?reps, 'weightKg': ?weightKg});

  Future<void> finishSession(String id, {int seconds = 1800}) => db.put(SyncEntity.session, id, {
    'durationSeconds': seconds,
    'finishedAt': now().millisecondsSinceEpoch,
  });

  Future<String> saveRoutine(String name, List<String> exerciseIds, {String? id}) async {
    final rid = id ?? newId('routine');
    final existing = await db.record(SyncEntity.routine, rid);
    final oldItems = (existing?.fields['items'] as List?)?.cast<Map<Object?, Object?>>() ?? const [];
    await db.put(SyncEntity.routine, rid, {
      'name': name,
      'createdAt': existing?.fields['createdAt'] ?? now().millisecondsSinceEpoch,
      'items': [
        for (final (i, ex) in exerciseIds.indexed)
          {
            // Items keep their ids across saves (roadmap P1).
            'id': i < oldItems.length ? oldItems[i]['id'] : newId('item'),
            'exerciseId': ex,
            'targetSets': 3,
            'targetReps': 8,
            'targetWeightKg': 60.0,
            'order': i,
            'restSeconds': 90,
          },
      ],
    });
    return rid;
  }

  /// Memory devices only; [allSets] and [allSessions] work on both.
  Map<String, LocalRecord> get sets => store.records(SyncEntity.set);
  Map<String, LocalRecord> get sessions => store.records(SyncEntity.session);

  Future<Map<String, LocalRecord>> allSets() => db.records(SyncEntity.set);
  Future<Map<String, LocalRecord>> allSessions() => db.records(SyncEntity.session);
}

/// Syncs every device, round after round, until a whole round moves
/// nothing, so changes have travelled all the way around.
/// Fails if that takes more than [maxRounds].
Future<void> settle(List<Device> devices, {int maxRounds = 25}) async {
  for (var round = 0; round < maxRounds; round++) {
    var quiet = true;
    for (final d in devices) {
      d.remote.offline = false;
      final r = await d.sync();
      if (const bool.fromEnvironment('SYNC_TRACE')) debugPrint('round $round ${d.name}: $r');
      // Pending entries may be workouts held back until they have a set;
      // the caller prunes those. Anything moving, refused or failing is not
      // quiet.
      if (r.pushed > 0 || r.pulled > 0 || r.rejected > 0 || r.parked > 0 || !r.ok) quiet = false;
    }
    if (quiet) return;
  }
  throw StateError('devices did not settle in $maxRounds rounds');
}

/// The account's cloud copy in the shape of `MemorySyncStore.snapshot`.
Map<String, Object?> remoteSnapshot(FakeSyncRemote remote, {String user = uid}) {
  final out = <String, Object?>{};
  final tombstones = <String>{};
  for (final spec in SyncSchema.entities) {
    final rows = <String, Object?>{};
    for (final MapEntry(key: id, value: data) in remote.docs(user, spec.collection).entries) {
      if (SyncSchema.forDoc(spec.collection, id)?.entity != spec.entity) continue;
      if (data['deleted'] == true) {
        tombstones.add(SyncKey(spec.entity, id).toString());
      } else {
        rows[id] = SyncCodec.storable(spec, SyncCodec.fromRemote(spec, data));
      }
    }
    out[spec.entity.key] = rows;
  }
  out['tombstones'] = tombstones;
  return out;
}
