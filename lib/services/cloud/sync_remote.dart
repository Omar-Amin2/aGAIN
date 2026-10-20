import 'backup_phone.dart';
import 'sync_models.dart';

/// The cloud side of sync: the account's documents under `users/{uid}`.
///
/// `FirestoreSyncRemote` is the real one; `FakeSyncRemote` is an in-memory
/// Firestore that enforces the same security rules, for tests.
///
/// Document format (firestore.rules and decisions.md, cloud-a contract):
/// every document has `updatedAt` (int ms, the writer's hybrid clock),
/// `serverUpdatedAt` (server timestamp), `deviceId` and `deleted`; a
/// tombstone has nothing else. Every write fails with [SyncRemoteException].
abstract class SyncRemote {
  /// `users/{uid}`, or null if it doesn't exist.
  Future<RemoteHead?> head(String uid);

  /// `users/{uid}` as the server has it: now, then after every change, until
  /// cancelled (null while it doesn't exist). One read per change; the
  /// phone listens only while the app is in front. Fails with
  /// [SyncRemoteException] and ends.
  Stream<RemoteHead?> watchHead(String uid);

  /// Documents of [collection] with `serverUpdatedAt` after [sinceMicros],
  /// ordered by `(serverUpdatedAt, id)`, continuing after [after].
  Future<RemotePage> changedSince(
    String uid,
    String collection, {
    required int sinceMicros,
    PageToken? after,
    required int limit,
  });

  /// One document, read from the server, or null if it doesn't exist.
  Future<RemoteDoc?> fetch(String uid, String collection, String id);

  /// Writes [writes] and merges [head] into `users/{uid}` (with
  /// `lastWriteAt` = server time) in one atomic batch. If any write is
  /// refused, none is applied.
  ///
  /// A live document is written field by field: the fields given replace
  /// theirs, and fields this app version doesn't know stay (a newer app's
  /// data survives an older app's edit). A tombstone replaces the document.
  Future<void> commit(String uid, List<RemoteWrite> writes, HeadUpdate head);

  /// Replaces `users/{uid}.consent` with [consent] and nothing else: a
  /// change of the account's agreement with no document to upload. It
  /// leaves `lastWriteAt` alone, so no phone pulls again for it (each run
  /// reads the head's agreement anyway).
  Future<void> setConsent(String uid, Map<String, Object?> consent);

  /// Hard-deletes documents (withdrawing body-data consent). Sync itself
  /// never hard-deletes; it writes tombstones.
  Future<void> hardDelete(String uid, List<(String collection, String id)> docs);

  /// Names [phone] the account's backed-up phone in `users/{uid}`
  /// (`backupDevice`, `backupDeviceName`, `backupMovedAt`) and nothing else.
  /// Like [setConsent], it leaves `lastWriteAt` alone.
  Future<void> setBackupPhone(String uid, BackupPhone phone);

  /// Writes this install's entry of the account's registry,
  /// `users/{uid}/devices/{deviceId}`, with `lastSeenAt` = server time.
  Future<void> putDevice(String uid, String deviceId, SyncDevice device, {String? appVersion});

  /// The account's registry, read from the server.
  Future<List<AccountPhone>> devices(String uid);
}

enum SyncErrorKind {
  /// No network, a timeout, or Firestore unavailable. Retry later.
  network,

  /// Quota used up (`resource-exhausted`). Retry later.
  quota,

  /// The security rules refused it: a newer copy, a final tombstone, a clock
  /// too far ahead, or no access to the account.
  permissionDenied,

  /// The sign-in is no longer valid.
  unauthenticated,

  /// Malformed or too large.
  invalid,

  /// Anything else; treated as temporary.
  other,
}

class SyncRemoteException implements Exception {
  const SyncRemoteException(this.kind, [this.detail]);

  final SyncErrorKind kind;
  final String? detail;

  bool get isTransient =>
      kind == SyncErrorKind.network || kind == SyncErrorKind.quota || kind == SyncErrorKind.other;

  @override
  String toString() => 'SyncRemoteException(${kind.name}${detail == null ? '' : ': $detail'})';
}
