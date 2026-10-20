import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import 'backup_phone.dart';
import 'cloud_consent.dart';
import 'sync_schema.dart';

/// The hybrid logical clock behind every `updatedAt` (money.md §3.4, §3.6).
///
/// A value is epoch milliseconds that never goes backwards on a device and
/// moves past anything the device has pulled, so an edit made after seeing
/// another device's change always sorts after it, even with a slow clock.
/// Two ceilings keep a wrong clock from taking over:
/// - pulled values raise the clock by at most [ceiling] past this device's
///   time;
/// - a local tick never runs more than [ceiling] ahead of this device's time.
/// The security rules reject anything more than [serverWindow] (a day) ahead
/// of the server, so the ceiling is half that, leaving room for this
/// device's own drift.
///
/// The v7 triggers do the same in SQL. With `NOW` the device time in ms,
/// `C` = 43200000 and `OLD.updated_at` 0 for an insert:
/// `hlc = MAX(MAX(MIN(hlc + 1, NOW + C), NOW), OLD.updated_at + 1)`.
class HybridClock {
  HybridClock._();

  static const ceiling = Duration(hours: 12);
  static final _ceilingMs = ceiling.inMilliseconds;

  /// How far ahead of the server the security rules accept a value.
  static const serverWindow = Duration(days: 1);

  /// The next value: one past the clock, or the device time if later.
  static int tick(int hlc, int nowMs) => math.max(math.min(hlc + 1, nowMs + _ceilingMs), nowMs);

  /// The value for a write that replaces a version stamped [previous]: never
  /// at or below it, so an edit always beats the version it edited.
  static int stamp(int hlc, int nowMs, {int previous = 0}) =>
      math.max(tick(hlc, nowMs), previous + 1);

  /// The clock after seeing a pulled value.
  static int observe(int hlc, int remoteMs, int nowMs) =>
      math.max(hlc, math.min(remoteMs, nowMs + _ceilingMs));

  /// Whether the server would refuse [value] as too far ahead: it was
  /// stamped while this device's clock was far ahead, which has since been
  /// fixed. Such a value is re-stamped before upload.
  ///
  /// [serverNowMs] must be a time the server has certainly reached: the
  /// later of this device's clock and the newest server time it has seen
  /// (pull cursors, the account head). Judging by the device clock alone
  /// would be wrong on a phone whose clock is behind: another phone's
  /// accepted value plus one would look like the future, and lowering it
  /// would lose the edit (or loop forever on a delete). A value inside the
  /// window is left alone, even past [ceiling], for the same reason.
  static bool isFromTheFuture(int value, int serverNowMs) =>
      value > serverNowMs + serverWindow.inMilliseconds;
}

/// One pending upload: "the current state of this record needs pushing".
@immutable
class OutboxEntry {
  const OutboxEntry({
    required this.entity,
    required this.id,
    required this.seq,
    required this.queuedAt,
    this.attempts = 0,
    this.lastError,
    this.retryAt,
  });

  final SyncEntity entity;
  final String id;

  /// Grows with every enqueue, never reused. A push removes an entry only if
  /// its seq is still the one the push read, so a change made while the
  /// upload was in flight stays queued (money.md §3.6 push step 3, with a
  /// counter instead of a millisecond time, which two writes can share).
  final int seq;

  /// Device time of the enqueue, for the age of the oldest pending change.
  final int queuedAt;
  final int attempts;
  final String? lastError;

  /// Not retried before this device time (backoff after a rejected write).
  final int? retryAt;

  SyncKey get key => SyncKey(entity, id);

  @override
  String toString() =>
      'OutboxEntry($key, seq $seq, attempts $attempts${lastError == null ? '' : ', $lastError'})';
}

/// A record as the store holds it, in document shape.
@immutable
class LocalRecord {
  const LocalRecord({
    required this.entity,
    required this.id,
    required this.fields,
    required this.updatedAt,
  });

  final SyncEntity entity;
  final String id;

  /// Registry fields (document names), including any child list and the
  /// copied exercise names.
  final Map<String, Object?> fields;

  /// Its hybrid clock value. 0 for rows nobody changed (library rows,
  /// placeholders), which are never uploaded.
  final int updatedAt;
}

/// A document as pulled from the cloud, bookkeeping split out.
@immutable
class RemoteDoc {
  const RemoteDoc({
    required this.collection,
    required this.id,
    required this.data,
    required this.updatedAt,
    required this.deviceId,
    required this.deleted,
    required this.serverMicros,
  });

  final String collection;
  final String id;

  /// Entity fields only (no `updatedAt`, `serverUpdatedAt`, `deviceId`,
  /// `deleted`).
  final Map<String, Object?> data;
  final int updatedAt;
  final String deviceId;
  final bool deleted;

  /// `serverUpdatedAt` in microseconds, the pull cursor's unit.
  final int serverMicros;

  @override
  String toString() => 'RemoteDoc($collection/$id, updatedAt $updatedAt${deleted ? ', deleted' : ''})';
}

/// One document write in a push.
@immutable
class RemoteWrite {
  const RemoteWrite.put({
    required this.collection,
    required this.id,
    required Map<String, Object?> this.fields,
    required this.updatedAt,
    required this.deviceId,
  });

  const RemoteWrite.tombstone({
    required this.collection,
    required this.id,
    required this.updatedAt,
    required this.deviceId,
  }) : fields = null;

  final String collection;
  final String id;

  /// Entity fields; null for a tombstone.
  final Map<String, Object?>? fields;
  final int updatedAt;
  final String deviceId;

  bool get isTombstone => fields == null;

  @override
  String toString() => 'RemoteWrite($collection/$id${isTombstone ? ', tombstone' : ''})';
}

/// The account head document `users/{uid}`, as far as sync reads it.
@immutable
class RemoteHead {
  const RemoteHead({this.lastWriteMicros, this.lastWriteDevice, this.consent, this.backupPhone});

  /// Server time of the last sync write by any device (E7's skip check).
  final int? lastWriteMicros;
  final String? lastWriteDevice;

  /// The account's backup agreement, as the phones of the account last
  /// wrote it (`users/{uid}.consent`); null when there is none yet.
  final AccountConsent? consent;

  /// The phone the account backs up (`backupDevice`); null when no phone
  /// has been named yet.
  final BackupPhone? backupPhone;
}

/// What a push merges into `users/{uid}` in the same batch as its documents.
@immutable
class HeadUpdate {
  const HeadUpdate({required this.deviceId, required this.consent, this.backup});

  final String deviceId;

  /// The consent the upload relies on (`CloudConsent.toFirestore()`): this
  /// phone's, merged with the account's as the run read it, so an upload
  /// never writes back an older decision than the one it saw. It replaces
  /// the account's `consent` whole.
  final Map<String, Object?> consent;

  /// This phone, named the backed-up one with the upload ([BackupPhone]);
  /// null leaves the account's backed-up phone as it is.
  final BackupPhone? backup;
}

/// Where a cursor query continues: after this document.
@immutable
class PageToken {
  const PageToken(this.serverMicros, this.docId);

  final int serverMicros;
  final String docId;
}

@immutable
class RemotePage {
  const RemotePage(this.docs, {this.next});

  final List<RemoteDoc> docs;

  /// Null on the last page.
  final PageToken? next;
}

/// A pulled document set aside until the record it points at arrives.
@immutable
class ParkedDoc {
  const ParkedDoc({required this.doc, required this.waitingFor, required this.parkedAt});

  final RemoteDoc doc;
  final SyncKey waitingFor;

  /// Device time it was first parked (for the "unresolved orphans" health
  /// figure).
  final int parkedAt;

  SyncKey get key => SyncKey(SyncSchema.forDoc(doc.collection, doc.id)!.entity, doc.id);
}

/// The store's sync bookkeeping (`sync_state` and `sync_cursors` in v7).
@immutable
class SyncState {
  const SyncState({
    this.deviceId,
    this.ownerUid,
    this.hlc = 0,
    this.lastPulledHeadMicros,
    this.cursors = const {},
    this.budgetDay,
    this.budgetUsed = 0,
    this.lastHealthAt,
  });

  /// The install this database belongs to. Compared with the id kept outside
  /// backups on every sync (critic E9).
  final String? deviceId;

  /// The account this database syncs with; null for a guest.
  final String? ownerUid;
  final int hlc;

  /// The head's `lastWriteAt` at the start of the last complete pull. A pull
  /// is skipped only while the head is no newer (critic E7).
  final int? lastPulledHeadMicros;

  /// Per collection: the newest `serverUpdatedAt` applied, in microseconds.
  final Map<String, int> cursors;

  /// Day (yyyymmdd, device time) of the write budget below.
  final int? budgetDay;
  final int budgetUsed;

  /// Device time of the last sync-health document.
  final int? lastHealthAt;
}

@immutable
class OutboxStats {
  const OutboxStats({required this.count, this.oldestQueuedAt});

  final int count;
  final int? oldestQueuedAt;
}

/// The consequences of a local delete that the engine has to push.
@immutable
class DeleteResult {
  const DeleteResult({this.removed = const [], this.detached = const []});

  /// Rows that went with it (a session's sets); each now has a tombstone.
  final List<SyncKey> removed;

  /// Rows whose reference to it was cleared (`ON DELETE SET NULL`); their
  /// new content has to be stamped and pushed.
  final List<SyncKey> detached;
}

/// Who is syncing: the signed-in account and the consent it gave.
@immutable
class SyncAccount {
  const SyncAccount({required this.uid, required this.consent, this.liveSync = true});

  final String uid;

  /// Nothing is uploaded without a current consent (money.md §3.9).
  final CloudConsent? consent;

  /// Every phone of the account syncs (Pro, or anyone before Pro is on
  /// sale). Off, only the backed-up phone does ([BackupPhone]): the others
  /// stop with [SyncOutcome.otherPhoneBacksUp].
  final bool liveSync;

  bool get mayUpload => consent?.isCurrent ?? false;
  bool get mayUploadBodyData => mayUpload && consent!.includesBodyData;
}

/// Sizes, timeouts and caps. The defaults are the production values.
@immutable
class SyncLimits {
  const SyncLimits({
    this.pushBatchSize = 200,
    this.pullPageSize = 500,
    this.cursorOverlap = const Duration(seconds: 5),
    this.requestTimeout = const Duration(seconds: 30),
    this.maxBackoff = const Duration(minutes: 15),
    this.dailyWriteBudget = 10000,
    this.healthEvery = const Duration(hours: 1),
    this.maxSendsPerRun = 3,
  }) : assert(pushBatchSize > 0 && pushBatchSize <= 400),
       assert(pullPageSize > 0);

  /// Documents per batch. Firestore allows 500 writes; each document also
  /// carries a server-timestamp transform, which used to count as a second
  /// write, and the head document rides along. 200 is safe under either rule.
  final int pushBatchSize;

  /// Documents per pulled page; each page is applied in one transaction.
  final int pullPageSize;

  /// Each cursor query starts this far before the cursor (money.md §3.6
  /// pull step 2). Re-reading a document is harmless.
  final Duration cursorOverlap;

  /// A Firestore call that doesn't answer in time counts as offline. With
  /// the offline cache off, a commit made offline would otherwise wait until
  /// the network returns.
  final Duration requestTimeout;
  final Duration maxBackoff;

  /// Document writes per device per day (critic E10). A 16K-set import
  /// drains over two days; normal use (a few hundred writes) never reaches
  /// it. It also bounds the bill if a bug ever re-queued records forever.
  final int dailyWriteBudget;

  /// How often the per-device health document is written (money.md §3.11).
  final Duration healthEvery;

  /// How many times one record may be sent in one sync. A change made while
  /// its upload is in flight goes up again in the same run; anything that
  /// keeps coming back (a refusal that re-queues itself) waits for the next
  /// run, so a run always ends.
  final int maxSendsPerRun;

  /// Backoff after [attempts] consecutive failures: 2^n s, capped.
  Duration backoff(int attempts) {
    final seconds = math.pow(2, attempts.clamp(1, 20)).toInt();
    final d = Duration(seconds: seconds);
    return d > maxBackoff ? maxBackoff : d;
  }
}

enum SyncDirection { both, pushOnly, pullOnly }

enum SyncOutcome {
  /// Everything that could run ran (check [SyncReport.pending] and
  /// [SyncReport.rejected]).
  synced,

  /// No account is attached to this database (guest).
  notAttached,

  /// The database belongs to a different account than the signed-in one;
  /// the merge-or-erase choice has to run first (money.md §3.8).
  ownerMismatch,

  /// No current cloud consent: nothing is read or written.
  noConsent,

  /// The network or Firestore didn't answer; nothing was lost.
  offline,

  /// Firestore's quota ran out (Spark plan); retried later.
  quotaExceeded,

  /// This device's daily write budget is used up; uploads continue tomorrow.
  budgetExhausted,

  /// The account's data can't be reached with this sign-in ("Backup paused:
  /// sign in again", money.md §3.7).
  accessDenied,

  /// Sign-out or a newer request stopped the run between steps.
  cancelled,

  /// Backup was turned off on another phone of the account after this
  /// phone last agreed ([SyncReport.consentWithdrawnAt]): the cloud copy was
  /// erased there, and nothing was read or written here.
  consentWithdrawn,

  /// Live sync is off and the account backs up another phone
  /// ([SyncReport.backupPhone]): nothing was read but the head, and nothing
  /// written. Everything stays on this phone, and its changes wait there
  /// until it becomes the backed-up phone (`SyncEngine.claimBackup`).
  otherPhoneBacksUp,

  /// Something unexpected; see [SyncReport.error].
  failed,
}

enum SyncPhase { downloading, uploading }

@immutable
class SyncProgress {
  const SyncProgress({required this.phase, required this.done, this.total, this.collection});

  final SyncPhase phase;
  final int done;

  /// Known for uploads (the outbox size); unknown for downloads.
  final int? total;
  final String? collection;

  double? get fraction => total == null || total == 0 ? null : (done / total!).clamp(0, 1).toDouble();
}

/// A routine another device deleted, as this phone had it just before the
/// pulled delete removed it (`SyncTxn.removedRoutine`).
@immutable
class RoutineDeletedElsewhere {
  const RoutineDeletedElsewhere({required this.removed, required this.deviceId, required this.deletedAtMs});

  /// What went, as `RemovedRoutines.toJson` writes it.
  final Map<String, Object?> removed;

  /// The device that deleted it: another phone's install id, or `mcp`
  /// ([nonPhoneWriters]) for an AI app.
  final String deviceId;

  /// When it was deleted (the tombstone's stamp, never later than the pull).
  final int deletedAtMs;
}

/// What one `SyncEngine.syncOnce` did.
@immutable
class SyncReport {
  const SyncReport({
    required this.outcome,
    this.pushed = 0,
    this.pulled = 0,
    this.pullSkipped = false,
    this.pending = 0,
    this.oldestPendingAt,
    this.parked = 0,
    this.rejected = 0,
    this.malformed = 0,
    this.changed = const {},
    this.sessionsTakenOver = const {},
    this.openSessionsDeleted = const {},
    this.routinesOverwritten = const {},
    this.routinesDeletedElsewhere = const [],
    this.retryAfter,
    this.deviceIdChanged = false,
    this.adoptedConsent,
    this.consentWithdrawnAt,
    this.backupPhone,
    this.backedUpHereBefore = false,
    this.error,
  });

  final SyncOutcome outcome;

  /// Documents written to the cloud (head excluded).
  final int pushed;

  /// Pulled documents that changed local data.
  final int pulled;

  /// The head said nothing changed since the last full pull.
  final bool pullSkipped;

  /// Outbox entries still waiting.
  final int pending;
  final DateTime? oldestPendingAt;

  /// Pulled documents waiting for a record that hasn't arrived.
  final int parked;

  /// Uploads the server refused for a reason other than a newer copy (a
  /// wrong clock, an oversized document). They are retried with backoff and
  /// must be shown, not dropped (decisions.md, cloud-a contract).
  final int rejected;

  /// Pulled documents that couldn't be stored (missing required fields).
  final int malformed;

  /// Entities whose local data changed, so their stores reload (money.md
  /// §3.6 pull step 8).
  final Set<SyncEntity> changed;

  /// Workouts in progress here that another device continued ("This workout
  /// continued on another device").
  final Set<String> sessionsTakenOver;

  /// Workouts in progress here that another device deleted.
  final Set<String> openSessionsDeleted;

  /// Routines whose unsent edit here lost to a newer one ("'Push Day' was
  /// updated from your other device").
  final Set<String> routinesOverwritten;

  /// Routines here that another device deleted (another phone, or an AI
  /// app through the MCP server), as they were just before the delete, for
  /// Recently deleted (`RoutineStore.keepDeletedElsewhere`).
  final List<RoutineDeletedElsewhere> routinesDeletedElsewhere;

  /// When to try again after a failure.
  final Duration? retryAfter;

  /// The database came from another install (a restored backup) and took
  /// this install's id (critic E9).
  final bool deviceIdChanged;

  /// The account's agreement differed from this phone's and was newer in
  /// part (given or changed on another phone): the run used this merge of
  /// the two, and the phone should keep it from now on.
  final CloudConsent? adoptedConsent;

  /// When backup was turned off on another phone ([SyncOutcome.consentWithdrawn]).
  final DateTime? consentWithdrawnAt;

  /// The account's backed-up phone, as this run read and left it (this
  /// phone's own once it named itself); null when the head wasn't read or
  /// names none.
  final BackupPhone? backupPhone;

  /// With [SyncOutcome.otherPhoneBacksUp]: this phone had downloaded the
  /// account before, so the backup moved away from it (rather than a phone
  /// that never synced being asked).
  final bool backedUpHereBefore;
  final Object? error;

  bool get ok => outcome == SyncOutcome.synced;

  @override
  String toString() =>
      'SyncReport(${outcome.name}, pushed $pushed, pulled $pulled'
      '${pullSkipped ? ', pull skipped' : ''}, pending $pending, parked $parked, '
      'rejected $rejected${error == null ? '' : ', error $error'})';
}
