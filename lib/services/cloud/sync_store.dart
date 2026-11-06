import 'sync_models.dart';
import 'sync_schema.dart';

/// The local side of sync: what the sync engine needs from the database.
///
/// SQLite stays the source of truth (money.md §3.6). Schema v7 has the
/// bookkeeping tables (`sync_state`, `sync_outbox`, `sync_tombstones`,
/// `sync_cursors`, `sync_parked`) and the triggers that fill them
/// (`SyncTriggers`), and `SqliteSyncStore` implements this interface on the
/// app's database. `MemorySyncStore` is the reference implementation; its
/// behaviour is the contract, and `memory_sync_store_test.dart` runs the
/// same cases on both.
///
/// What the triggers do for the app's own writes (not part of this
/// interface, but the engine relies on it):
/// - Every insert, update and delete of a synced row stamps it with the
///   hybrid clock (`HybridClock.stamp`), guest or not.
/// - A delete always records a tombstone, guest or not, so a delete made
///   while signed out isn't undone at the next sign-in.
/// - The outbox fills only while an account is attached.
/// - Writing a routine item stamps and enqueues its routine.
/// - An update that changes no synced column records nothing.
/// - A restore (and "Erase all data", the library refresh and the demo
///   seeder) writes with the triggers off (`applying_remote = 1`); a restore
///   then calls `SyncEngine.adoptLocalDataset`, so it never turns into
///   tombstones (critic E10). An import is tracked like any other write:
///   its rows are new, and its Undo's deletes are real ones.
abstract class SyncStore {
  /// Runs [action] as one local transaction and returns its result. If
  /// [action] throws, nothing it wrote is kept.
  ///
  /// Writes made through [SyncTxn] are the engine's own: they never stamp,
  /// enqueue or tombstone by themselves (the SQLite store sets
  /// `applying_remote = 1` for the transaction). Foreign keys are checked at
  /// commit (`PRAGMA defer_foreign_keys = ON`). App writes wait for the
  /// transaction, as they do in SQLite.
  Future<T> transaction<T>(Future<T> Function(SyncTxn txn) action);
}

/// The operations available inside [SyncStore.transaction].
abstract class SyncTxn {
  // ---- bookkeeping -----------------------------------------------------

  Future<SyncState> state();
  Future<void> setDeviceId(String deviceId);
  Future<void> setOwner(String? uid);

  /// Advances the hybrid clock for a new local version that replaces one
  /// stamped [previous], and returns the value (`HybridClock.stamp`).
  Future<int> stamp(int nowMs, {int previous = 0});

  /// Raises the hybrid clock to at least [value] (already clamped).
  Future<void> observeClock(int value);
  Future<void> setCursor(String collection, int serverMicros);
  Future<void> setLastPulledHead(int? serverMicros);

  /// Forgets cursors, the last pulled head and parked documents, so the next
  /// pull reads the whole account again.
  Future<void> resetPullState();
  Future<void> setWriteBudget(int day, int used);
  Future<void> setLastHealthAt(int ms);

  // ---- records ---------------------------------------------------------

  /// The record in document shape, or null if there is no row. A routine
  /// carries its items; sets and items carry the copied exercise names.
  Future<LocalRecord?> read(SyncEntity entity, String id);
  Future<bool> exists(SyncEntity entity, String id);

  /// The ids of every row of [entity] (a single-row table's is its
  /// `singletonId`), in no particular order.
  Future<List<String>> ids(SyncEntity entity);

  /// Inserts or updates the row (UPDATE, then INSERT if nothing matched;
  /// never `INSERT OR REPLACE`, which would cascade). Only the fields given
  /// change; copied fields are ignored. A routine's items are matched by id:
  /// existing ids are updated, new ones inserted, missing ones deleted.
  Future<void> write(SyncEntity entity, String id, Map<String, Object?> fields, {required int updatedAt});

  /// Removes the row and records a tombstone at [deletedAt]. Rows that
  /// cascade with it get tombstones too and are listed in the result, as
  /// are rows whose reference was cleared. If rows that can't cascade still
  /// need it (sets that use a deleted custom exercise), the row stays and
  /// only the tombstone is recorded. Safe to call when the row is gone.
  Future<DeleteResult> delete(SyncEntity entity, String id, {required int deletedAt});

  /// What deleting routine [id] takes, read before a pulled delete removes
  /// it, as `RemovedRoutines.toJson` writes it (its row, its items, the
  /// workouts that name it, the list's order), for Recently deleted. Null
  /// when there is no such row, or the store keeps no such form
  /// (`MemorySyncStore`). Reads only.
  Future<Map<String, Object?>?> removedRoutine(String id);

  /// Inserts a stand-in row (`updatedAt` 0, never uploaded) so a pulled
  /// record can point at it. A real document replaces it later.
  Future<void> insertPlaceholder(SyncEntity entity, String id, Map<String, Object?> fields);

  /// Whether any [child] row has [field] equal to [parentId].
  Future<bool> isReferenced(SyncEntity child, String field, String parentId);

  // ---- tombstones ------------------------------------------------------

  /// When the record was deleted here, or null.
  Future<int?> tombstone(SyncEntity entity, String id);
  Future<void> addTombstone(SyncEntity entity, String id, int deletedAt);

  /// Forgets a delete made here that never left the phone, because it was
  /// undone (`SyncEngine.forgetUnsentDeletes`). Safe when there is none.
  Future<void> removeTombstone(SyncEntity entity, String id);

  // ---- outbox ----------------------------------------------------------

  /// Entries in seq order, after [afterSeq]. With [dueAt], entries whose
  /// `retryAt` is later are left out.
  Future<List<OutboxEntry>> outbox({required int limit, int afterSeq = 0, int? dueAt});
  Future<OutboxEntry?> outboxEntry(SyncEntity entity, String id);

  /// Queues the record (replacing any entry for it, with a new seq).
  Future<void> enqueue(SyncEntity entity, String id, {required int nowMs});

  /// Queues every record that has ever changed (`updatedAt` > 0) and every
  /// tombstone, optionally only for [only]. Returns how many.
  Future<int> enqueueAll({required int nowMs, Set<SyncEntity>? only});

  /// Removes each entry whose seq is still the one given.
  Future<void> ack(Iterable<OutboxEntry> entries);
  Future<void> dequeue(SyncEntity entity, String id);

  /// Counts a failed attempt on each entry (whose seq still matches). With
  /// [retryAt] (a refused write), the entry waits until then; without it (the
  /// network), it stays due and the caller's schedule backs off instead.
  Future<void> recordFailure(Iterable<OutboxEntry> entries, {required String error, int? retryAt});

  /// Makes every entry due now (keeps the attempt counts).
  Future<void> clearRetries();
  Future<void> clearOutbox();
  Future<OutboxStats> outboxStats();

  // ---- parked documents --------------------------------------------------

  /// Keeps [doc] aside, replacing an older parked version of the record.
  Future<void> park(ParkedDoc doc);
  Future<List<ParkedDoc>> parked();
  Future<void> unpark(SyncEntity entity, String id);

  // ---- erase -------------------------------------------------------------

  /// Removes every synced record and all bookkeeping except the device id
  /// and the clock; library rows go back to their bundled state ("Erase
  /// this phone's data", money.md §3.8).
  Future<void> eraseSyncedData();
}

/// Holds this install's id outside the backed-up database (critic E9).
///
/// Android Auto Backup and iOS device migration copy the database to a new
/// phone. If the id lived only in the database, two phones would share it:
/// both would think they are the one writer of a workout in progress, and
/// `pruneEmptySessions` would treat the other phone's new sessions as its
/// own. The engine compares this id with the database's on every run and
/// adopts this one on a mismatch.
///
/// The app uses `FileInstallIdStore.noBackup()` (install_id_store.dart),
/// which keeps the id where backups and device transfers don't reach.
abstract class InstallIdStore {
  Future<String?> read();
  Future<void> write(String id);
}

/// In memory, for tests.
class MemoryInstallIdStore implements InstallIdStore {
  MemoryInstallIdStore([this._id]);

  String? _id;

  @override
  Future<String?> read() async => _id;

  @override
  Future<void> write(String id) async => _id = id;
}
