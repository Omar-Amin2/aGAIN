import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:uuid/uuid.dart';

import 'backup_phone.dart';
import 'cloud_consent.dart';
import 'sync_models.dart';
import 'sync_remote.dart';
import 'sync_schema.dart';
import 'sync_store.dart';

/// How a database joins an account at sign-in (money.md §3.8).
enum AttachMode {
  /// This phone's data joins the account: everything local is queued for
  /// upload and the account's data is pulled. UUIDs make the union
  /// duplicate-free; the same record on both sides resolves by last writer.
  /// Also the right mode for a new account and for a fresh install.
  merge,

  /// "Erase this phone's data and sign in": local data goes first, then the
  /// account is downloaded.
  replaceLocal,
}

@immutable
class AttachResult {
  const AttachResult({required this.alreadyAttached, required this.enqueued, required this.erased});

  final bool alreadyAttached;

  /// Records queued for the initial upload.
  final int enqueued;
  final bool erased;
}

/// Two-way sync between the local database and the account's Firestore copy
/// (money.md §3.6, with the engineering critic's fixes E7-E10).
///
/// SQLite is the source of truth and logging never waits on the network.
/// Local writes are stamped with a hybrid clock and queued in an outbox by
/// the store's triggers; [syncOnce] pulls what other devices wrote, then
/// pushes the outbox in batches.
///
/// Conflict rules (the full list is in `SyncSchema`):
/// - **Sets are append-only.** Each has its own UUID, so two devices logging
///   at once never touch the same document. Edits are last writer wins.
/// - **Last writer wins** for everything else, on `updatedAt`. A tie goes to
///   the copy the server kept, which every device then adopts.
/// - **Deletes are final.** A tombstone is never undone, here or in the cloud
///   (the security rules enforce it too).
/// - **A session's `finishedAt` is never cleared** once set.
/// - **A record whose parent hasn't arrived waits** ("parked") instead of
///   failing the page; one whose parent was deleted goes too.
///
/// **One backed-up phone** without live sync ([SyncAccount.liveSync]: a
/// free account once Pro is on sale; `backup_phone.dart`): every run reads
/// `users/{uid}` first, and a phone the account doesn't back up stops there
/// ([SyncOutcome.otherPhoneBacksUp]) with nothing downloaded or uploaded;
/// its data and its queue stay. The first phone to sync names itself the
/// backed-up one; another becomes it only by [claimBackup]. With live sync
/// every phone syncs, and each upload names its phone, so the head follows
/// the phone used last.
///
/// Every operation runs one at a time. [detach] cancels a running sync at
/// its next step before it clears the account.
class SyncEngine {
  SyncEngine({
    required this.store,
    required this.remote,
    required this.installIds,
    DateTime Function()? clock,
    this.limits = const SyncLimits(),
    this.appVersion,
    Future<void> Function()? yieldToUi,
    String Function()? newInstallId,
    Future<SyncDevice> Function()? describeDevice,
  }) : _clock = clock ?? DateTime.now,
       _yield = yieldToUi ?? (() => Future<void>.delayed(Duration.zero)),
       _newInstallId = newInstallId ?? (() => const Uuid().v4().replaceAll('-', '')),
       _describeDevice = describeDevice;

  final SyncStore store;
  final SyncRemote remote;
  final InstallIdStore installIds;
  final SyncLimits limits;

  /// Reported in the device health document.
  final String? appVersion;

  final DateTime Function() _clock;
  final Future<void> Function() _yield;
  final String Function() _newInstallId;

  /// This phone for the account's registry and the backed-up phone's name
  /// (`describeThisPhone` in the app); null writes no registry entry.
  final Future<SyncDevice> Function()? _describeDevice;
  Future<SyncDevice?>? _device;

  /// When this engine last wrote its registry entry, per account (ms).
  final _registeredAt = <String, int>{};

  Future<void> _tail = Future<void>.value();
  int _epoch = 0;
  int _failures = 0;

  int get _nowMs => _clock().millisecondsSinceEpoch;

  // ---- account binding ---------------------------------------------------

  /// Binds the database to [uid] at sign-in and queues everything local for
  /// the initial upload (guest data included, money.md §3.8). The next
  /// [syncOnce] downloads the account and uploads the queue; both resume
  /// after a crash because the queue and the cursors live in the database.
  ///
  /// Already bound to [uid]: nothing changes. Bound to another account: the
  /// caller has asked the user (merge or erase) first.
  Future<AttachResult> attach(String uid, {AttachMode mode = AttachMode.merge}) => _exclusive(() async {
    await _ensureDeviceId();
    return store.transaction((t) async {
      final s = await t.state();
      if (s.ownerUid == uid) {
        return const AttachResult(alreadyAttached: true, enqueued: 0, erased: false);
      }
      final erase = mode == AttachMode.replaceLocal;
      if (erase) await t.eraseSyncedData();
      await t.clearOutbox();
      await t.resetPullState();
      await t.setOwner(uid);
      final enqueued = await t.enqueueAll(nowMs: _nowMs);
      return AttachResult(alreadyAttached: false, enqueued: enqueued, erased: erase);
    });
  });

  /// Unbinds the account at sign-out or after account deletion. A running
  /// sync stops at its next step first. The data stays on the phone as guest
  /// data unless [eraseLocal]; the outbox is dropped, since a later [attach]
  /// queues everything again.
  ///
  /// Before offering "Remove workouts from this phone", check
  /// [pendingCount]: those changes exist only here.
  Future<void> detach({bool eraseLocal = false}) {
    _epoch++;
    return _exclusive(
      () => store.transaction((t) async {
        if (eraseLocal) await t.eraseSyncedData();
        await t.clearOutbox();
        await t.resetPullState();
        await t.setOwner(null);
      }),
    );
  }

  /// Call after a restore or import that wrote with tracking off (critic
  /// E10). Every local record is queued and the whole account is read again,
  /// so the next sync merges the two copies by the usual rules: the newer
  /// edit wins, deletes stay final, and records only one side has are kept.
  /// The restore itself never produces tombstones. Returns the queue size.
  Future<int> adoptLocalDataset() => _exclusive(
    () => store.transaction((t) async {
      final s = await t.state();
      await t.resetPullState();
      if (s.ownerUid == null) return 0;
      return t.enqueueAll(nowMs: _nowMs);
    }),
  );

  /// Queues specific records (an import that wrote with tracking off).
  Future<void> enqueue(Iterable<SyncKey> keys) => _exclusive(
    () => store.transaction((t) async {
      if ((await t.state()).ownerUid == null) return;
      final now = _nowMs;
      for (final k in keys) {
        await t.enqueue(k.entity, k.id, nowMs: now);
      }
    }),
  );

  /// An Undo of deletes made here, before the records [keys] are written
  /// back as they were (a routine's, a program's): deletes that haven't
  /// left this phone (still queued, or no account bound) are forgotten, so
  /// the records put back go up as edits newer than the account's copies
  /// and win, as a workout's Undo does. Otherwise the next push would take
  /// them away again ("a restored row came back under a deleted id").
  /// Returns false, forgetting none, when one of them already reached the
  /// account: final there, so the caller writes them back under new ids.
  /// In the sync's turn, so no push under way sends a delete this forgets.
  Future<bool> forgetUnsentDeletes(Iterable<SyncKey> keys) => _exclusive(
    () => store.transaction((t) async {
      final bound = (await t.state()).ownerUid != null;
      final deleted = [
        for (final k in keys)
          if (await t.tombstone(k.entity, k.id) != null) k,
      ];
      final queued = {
        for (final k in deleted)
          if (await t.outboxEntry(k.entity, k.id) != null) k,
      };
      if (bound && queued.length < deleted.length) return false;
      for (final k in deleted) {
        await t.removeTombstone(k.entity, k.id);
        if (queued.contains(k)) await t.dequeue(k.entity, k.id);
      }
      return true;
    }),
  );

  /// Queues the body data after the user turns its consent on (it is held
  /// back while the consent is off).
  Future<int> enqueueBodyData() => _exclusive(
    () => store.transaction((t) async {
      if ((await t.state()).ownerUid == null) return 0;
      return t.enqueueAll(
        nowMs: _nowMs,
        only: {for (final s in SyncSchema.entities) if (s.bodyData) s.entity},
      );
    }),
  );

  /// Erases the body data from the cloud after the user withdraws its
  /// consent (money.md §3.9): the profile document and every document of a
  /// body-data collection (the measurements), tombstones included, read
  /// from the cloud so another phone's are found too. Update the consent
  /// first, so nothing uploads it again. The copy on the phone stays, and
  /// nothing of it is left queued. Throws [SyncRemoteException] (for
  /// example offline); the caller retries until it succeeds.
  Future<void> purgeBodyData(String uid) => _exclusive(() async {
    final specs = SyncSchema.entities.where((s) => s.bodyData).toList();
    final docs = <(String, String)>[];
    for (final s in specs) {
      if (s.singletonId != null) {
        docs.add((s.collection, s.singletonId!));
        continue;
      }
      PageToken? after;
      do {
        final page = await _timed(
          remote.changedSince(uid, s.collection, sinceMicros: 0, after: after, limit: limits.pullPageSize),
        );
        docs.addAll([for (final d in page.docs) (s.collection, d.id)]);
        after = page.next;
      } while (after != null);
    }
    // Check-ins are not deleted, their weight and InBody values are cleared:
    // read from the cloud like the measurements are, so another phone's
    // check-in not pulled here is found too.
    final cloudCheckins = <RemoteDoc>[];
    final checkins = SyncSchema.of(SyncEntity.checkin);
    PageToken? checkinPage;
    do {
      final page = await _timed(
        remote.changedSince(uid, checkins.collection, sinceMicros: 0, after: checkinPage, limit: limits.pullPageSize),
      );
      cloudCheckins.addAll([
        for (final d in page.docs)
          if (!d.deleted && (d.data['weightKg'] != null || d.data['inbody'] != null)) d,
      ]);
      checkinPage = page.next;
    } while (checkinPage != null);
    // Firestore commits at most 500 writes per batch.
    for (var i = 0; i < docs.length; i += _hardDeleteBatch) {
      await _timed(remote.hardDelete(uid, docs.sublist(i, math.min(docs.length, i + _hardDeleteBatch))));
    }
    await store.transaction((t) async {
      for (final e in await t.outbox(limit: 1 << 30)) {
        if (SyncSchema.of(e.entity).bodyData) await t.dequeue(e.entity, e.id);
      }
      await _clearCheckinBodyValues(t, cloudCheckins);
    });
  });

  /// A check-in is not body data (a photos-and-note one needs no consent),
  /// but the weight and InBody values it may carry are: they are set to null
  /// here as a new version of the check-in and queued, so the next push
  /// merges the nulls into the account's copy. [cloud] are the account's
  /// check-ins that carry such values; one this phone doesn't have yet is
  /// written here first (its other fields as they are), stamped past the
  /// account's version so the cleared one wins.
  Future<void> _clearCheckinBodyValues(SyncTxn t, List<RemoteDoc> cloud) async {
    final fromCloud = {for (final d in cloud) d.id: d};
    final ids = {...await t.ids(SyncEntity.checkin), ...fromCloud.keys};
    final spec = SyncSchema.of(SyncEntity.checkin);
    for (final id in ids) {
      if (await t.tombstone(SyncEntity.checkin, id) != null) continue;
      final local = await t.read(SyncEntity.checkin, id);
      final doc = fromCloud[id];
      if (local == null && doc == null) continue;
      final hasValues = (local?.fields['weightKg'] != null || local?.fields['inbody'] != null) || doc != null;
      if (!hasValues) continue;
      final base = local == null ? SyncCodec.fromRemote(spec, doc!.data) : const <String, Object?>{};
      if (local == null && !spec.canInsert(base)) continue;
      final now = _nowMs;
      await t.write(
        SyncEntity.checkin,
        id,
        {...base, 'weightKg': null, 'inbody': null},
        updatedAt: await t.stamp(now, previous: math.max(local?.updatedAt ?? 0, doc?.updatedAt ?? 0)),
      );
      await t.enqueue(SyncEntity.checkin, id, nowMs: now);
    }
  }

  static const _hardDeleteBatch = 400;

  /// Changes not uploaded yet.
  Future<int> pendingCount() =>
      _exclusive(() => store.transaction((t) async => (await t.outboxStats()).count));

  /// The account's backup agreement as `users/{uid}` keeps it for every
  /// phone of the account (null: none yet). The one read sync makes without
  /// a current agreement on this phone: a second phone signing in, or a
  /// newer consent text, checks whether the lifter already agreed on another
  /// phone (`reconcileConsent`). It reads that field's document only, never
  /// workout data. Throws [SyncRemoteException] (for example offline).
  Future<AccountConsent?> accountConsent(String uid) =>
      _exclusive(() async => (await _timed(remote.head(uid)))?.consent);

  /// Fires when another device writes to [uid]'s account (an AI app through
  /// the MCP server, another phone): its head moved past the last complete
  /// pull here, by a write that isn't this phone's. Listens to `users/{uid}`
  /// until cancelled, one read per change; errors as [SyncRemoteException].
  Stream<void> remoteChanges(String uid) =>
      remote.watchHead(uid).asyncMap((head) => _hasNews(uid, head)).where((news) => news);

  /// Checked after any sync under way, so a change that sync already pulled
  /// isn't news.
  Future<bool> _hasNews(String uid, RemoteHead? head) => _exclusive(() async {
    final at = head?.lastWriteMicros;
    if (at == null) return false;
    final state = await store.transaction((t) => t.state());
    if (state.ownerUid != uid || head!.lastWriteDevice == state.deviceId) return false;
    final pulled = state.lastPulledHeadMicros;
    return pulled == null || at > pulled;
  });

  /// The account this database is bound to; null for a guest.
  Future<String?> boundAccount() =>
      _exclusive(() => store.transaction((t) async => (await t.state()).ownerUid));

  /// Stops a running sync at its next step and waits for it (and anything
  /// queued before this call) to end. The account stays bound; the next
  /// [syncOnce] carries on where it stopped. For "Erase all data" and a
  /// restore, which must not run beside a sync.
  Future<void> stopRunning() {
    _epoch++;
    return _exclusive(() async {});
  }

  /// Makes this phone the account's backed-up phone ("Back up this phone"),
  /// for a phone that [syncOnce] stopped with [SyncOutcome.otherPhoneBacksUp].
  /// The next [syncOnce] then downloads the account (the restore) and
  /// uploads what waited here; the phone that backed up before stops at its
  /// next sync. Nothing is deleted anywhere. Throws [SyncRemoteException]
  /// (for example offline), and then nothing changed.
  Future<void> claimBackup(String uid) => _exclusive(() async {
    await _ensureDeviceId();
    final deviceId = (await store.transaction((t) => t.state())).deviceId!;
    final name = (await _thisDevice())?.name ?? '';
    await _timed(remote.setBackupPhone(uid, BackupPhone(deviceId: deviceId, name: name, movedAtMs: _nowMs)));
    // Seen now, in the registry too.
    _registeredAt.remove(uid);
  });

  /// The account's phones (`users/{uid}/devices`), for Back up & sync.
  /// Throws [SyncRemoteException].
  Future<List<AccountPhone>> accountPhones(String uid) => _timed(remote.devices(uid));

  /// Checks this install's id against the database's (critic E9). [syncOnce]
  /// does this itself; call it at startup to fix the id before the app
  /// starts or prunes sessions. Returns whether the id changed.
  Future<bool> prepare() => _exclusive(_ensureDeviceId);

  // ---- sync ----------------------------------------------------------------

  /// One sync: pull (unless [direction] is push-only), then push (unless
  /// pull-only). Never throws; the report says what happened.
  ///
  /// Uploads wait out the backoff of entries the server refused, unless
  /// [ignoreBackoff] (a manual "Back up now").
  Future<SyncReport> syncOnce({
    required SyncAccount account,
    SyncDirection direction = SyncDirection.both,
    bool ignoreBackoff = false,
    void Function(SyncProgress progress)? onProgress,
  }) => _exclusive(() => _run(account, direction, ignoreBackoff, onProgress));

  Future<SyncReport> _run(
    SyncAccount account,
    SyncDirection direction,
    bool ignoreBackoff,
    void Function(SyncProgress progress)? onProgress,
  ) async {
    final r = _Report();
    try {
      r.deviceIdChanged = await _ensureDeviceId();
      final state = await store.transaction((t) => t.state());
      if (state.ownerUid == null) return await _finish(r, SyncOutcome.notAttached);
      if (state.ownerUid != account.uid) return await _finish(r, SyncOutcome.ownerMismatch);
      if (!account.mayUpload) return await _finish(r, SyncOutcome.noConsent);
      final ctx = _Ctx(
        account: account,
        consent: account.consent!,
        deviceId: state.deviceId!,
        epoch: _epoch,
        report: r,
        onProgress: onProgress,
      );
      if (direction != SyncDirection.pushOnly) await _pull(ctx);
      if (direction != SyncDirection.pullOnly) await _push(ctx, ignoreBackoff: ignoreBackoff);
      if (ctx.claimAlone && ctx.claim != null) await _commitClaimOnly(ctx);
      _failures = 0;
      final outcome = r.outcome ?? SyncOutcome.synced;
      return await _finish(
        r,
        outcome,
        retryAfter: outcome == SyncOutcome.budgetExhausted ? _untilTomorrow() : null,
      );
    } on _Stop catch (s) {
      return _finish(r, s.outcome);
    } on SyncRemoteException catch (e) {
      final outcome = switch (e.kind) {
        SyncErrorKind.network || SyncErrorKind.other => SyncOutcome.offline,
        SyncErrorKind.quota => SyncOutcome.quotaExceeded,
        SyncErrorKind.permissionDenied || SyncErrorKind.unauthenticated => SyncOutcome.accessDenied,
        SyncErrorKind.invalid => SyncOutcome.failed,
      };
      _failures++;
      return _finish(r, outcome, error: e, retryAfter: limits.backoff(_failures));
    } catch (e, st) {
      debugPrint('Sync failed: $e\n$st');
      _failures++;
      return _finish(r, SyncOutcome.failed, error: e, retryAfter: limits.backoff(_failures));
    }
  }

  Future<SyncReport> _finish(_Report r, SyncOutcome outcome, {Object? error, Duration? retryAfter}) async {
    try {
      final (stats, parked) = await store.transaction(
        (t) async => (await t.outboxStats(), (await t.parked()).length),
      );
      r.pending = stats.count;
      r.oldestPendingAt = stats.oldestQueuedAt == null
          ? null
          : DateTime.fromMillisecondsSinceEpoch(stats.oldestQueuedAt!);
      r.parked = parked;
    } catch (e) {
      debugPrint('Sync: could not read the outbox: $e');
    }
    return r.build(outcome, error: error, retryAfter: retryAfter);
  }

  // ---- pull ------------------------------------------------------------------

  Future<void> _pull(_Ctx ctx) async {
    final uid = ctx.account.uid;
    final head = await _readHead(ctx);
    final headAt = head?.lastWriteMicros;
    final state = await store.transaction((t) => t.state());
    // E7: skip only when nothing was written since the last complete pull.
    // The device that wrote last doesn't matter: a push-only run of this
    // device must not hide another device's earlier write.
    if (headAt == null || (state.lastPulledHeadMicros != null && headAt <= state.lastPulledHeadMicros!)) {
      ctx.report.pullSkipped = true;
      return;
    }
    final overlap = limits.cursorOverlap.inMicroseconds;
    var downloaded = 0;
    for (final collection in SyncSchema.collections) {
      var cursor = state.cursors[collection] ?? 0;
      final since = math.max(0, cursor - overlap);
      PageToken? after;
      do {
        final page = await _timed(
          remote.changedSince(uid, collection, sinceMicros: since, after: after, limit: limits.pullPageSize),
        );
        _checkCancelled(ctx);
        if (page.docs.isNotEmpty) {
          cursor = await _applyPage(ctx, collection, page.docs, cursor);
          downloaded += page.docs.length;
          ctx.onProgress?.call(
            SyncProgress(phase: SyncPhase.downloading, done: downloaded, collection: collection),
          );
          await _yield();
          _checkCancelled(ctx);
        }
        after = page.next;
      } while (after != null);
    }
    await _retryParked(ctx);
    await store.transaction((t) => t.setLastPulledHead(headAt));
  }

  /// Applies one page and moves the cursor, in one transaction. If the page
  /// fails (a document the database refuses, such as a value outside a
  /// CHECK), each document is applied on its own and the bad ones are
  /// skipped, so one broken document can't stop sync for good.
  Future<int> _applyPage(_Ctx ctx, String collection, List<RemoteDoc> docs, int cursor) async {
    final newest = docs.fold<int>(cursor, (m, d) => math.max(m, d.serverMicros));
    try {
      await store.transaction((t) async {
        final now = _nowMs;
        final notes = _Notes();
        for (final doc in docs) {
          await _apply(t, doc, ctx, now, notes);
        }
        await t.setCursor(collection, newest);
        ctx.report.add(notes);
      });
    } on _Stop {
      rethrow;
    } catch (e) {
      debugPrint('Sync: page of $collection failed ($e); applying one by one');
      for (final doc in docs) {
        try {
          await store.transaction((t) async {
            final notes = _Notes();
            await _apply(t, doc, ctx, _nowMs, notes);
            ctx.report.add(notes);
          });
        } catch (e) {
          // If the database itself is failing, stop with the cursor where it
          // was; only a document the database refuses is skipped.
          await store.transaction((t) => t.state());
          debugPrint('Sync: skipped ${doc.collection}/${doc.id}: $e');
          ctx.report.malformed++;
        }
      }
      await store.transaction((t) => t.setCursor(collection, newest));
    }
    return newest;
  }

  Future<void> _retryParked(_Ctx ctx) async {
    final parked = await store.transaction((t) => t.parked());
    if (parked.isEmpty) return;
    final order = {for (final (i, s) in SyncSchema.entities.indexed) s.entity: i};
    parked.sort((a, b) {
      final byEntity = order[a.key.entity]!.compareTo(order[b.key.entity]!);
      return byEntity != 0 ? byEntity : a.doc.serverMicros.compareTo(b.doc.serverMicros);
    });
    for (final p in parked) {
      try {
        await store.transaction((t) async {
          final notes = _Notes();
          await t.unpark(p.key.entity, p.key.id);
          await _apply(t, p.doc, ctx, _nowMs, notes, parkedAt: p.parkedAt);
          ctx.report.add(notes);
        });
      } catch (e) {
        debugPrint('Sync: dropped parked ${p.key}: $e');
        ctx.report.malformed++;
        await store.transaction((t) => t.unpark(p.key.entity, p.key.id));
      }
    }
  }

  /// Applies one pulled document under the conflict rules.
  Future<void> _apply(SyncTxn t, RemoteDoc doc, _Ctx ctx, int now, _Notes notes, {int? parkedAt}) async {
    final spec = SyncSchema.forDoc(doc.collection, doc.id);
    if (spec == null) return; // device health and anything this version doesn't sync
    final entity = spec.entity;
    final id = doc.id;
    await t.observeClock(HybridClock.observe(0, doc.updatedAt, now));

    // Deleted here: final. The local delete reaches the cloud through the
    // outbox; a remote tombstone means the cloud already has it.
    final localTombstone = await t.tombstone(entity, id);
    if (localTombstone != null) {
      await t.unpark(entity, id);
      if (await t.exists(entity, id)) {
        // A restored row came back under a deleted id: the delete wins.
        await _removeLocal(t, spec, id, localTombstone, now, notes);
      }
      if (doc.deleted) {
        await t.dequeue(entity, id);
      } else if (doc.updatedAt >= localTombstone) {
        // An edit stamped after the delete got to the cloud first. The
        // delete still wins, so it is stamped past that edit; otherwise the
        // rules would refuse it as older, forever.
        await t.addTombstone(entity, id, await t.stamp(now, previous: doc.updatedAt));
        await t.enqueue(entity, id, nowMs: now);
      } else {
        await _ensureQueued(t, entity, id, now);
      }
      return;
    }

    if (doc.deleted) {
      await t.unpark(entity, id);
      final local = await t.read(entity, id);
      if (local == null) {
        await t.addTombstone(entity, id, doc.updatedAt);
      } else {
        _noteRemoteDelete(spec, local, ctx, notes);
        if (entity == SyncEntity.routine) {
          // Read before it goes, for Recently deleted. Nothing is queued:
          // the delete is the cloud's already.
          final removed = await t.removedRoutine(id);
          if (removed != null) {
            notes.routinesDeletedElsewhere[id] = RoutineDeletedElsewhere(
                removed: removed, deviceId: doc.deviceId, deletedAtMs: math.min(doc.updatedAt, now));
          }
        }
        await _removeLocal(t, spec, id, doc.updatedAt, now, notes);
        notes.pulled++;
      }
      await t.dequeue(entity, id);
      return;
    }

    final incoming = SyncCodec.fromRemote(spec, doc.data);
    final local = await t.read(entity, id);
    if (local != null && local.updatedAt > doc.updatedAt) {
      // Ours is newer: make sure it goes up (it may predate the account).
      await _ensureQueued(t, entity, id, now);
      return;
    }

    // The remote copy is newer, or the same version. A tie goes to the copy
    // the server kept, so every device ends up with the same one.
    final merged = local == null ? _Merged(incoming, false) : _merge(spec, id, local.fields, incoming);
    if (local == null && !spec.canInsert(merged.fields)) {
      debugPrint('Sync: ${doc.collection}/$id lacks required fields; skipped');
      notes.malformed++;
      return;
    }
    final refs = await _resolveRefs(t, spec, merged.fields);
    switch (refs) {
      case _Park(:final waitingFor):
        await t.park(ParkedDoc(doc: doc, waitingFor: waitingFor, parkedAt: parkedAt ?? now));
        return;
      case _Drop():
        // Its parent was deleted here, so it goes too, everywhere.
        final at = await t.stamp(now, previous: math.max(doc.updatedAt, local?.updatedAt ?? 0));
        await t.unpark(entity, id);
        if (local == null) {
          await t.addTombstone(entity, id, at);
        } else {
          await _removeLocal(t, spec, id, at, now, notes);
          notes.pulled++;
        }
        await t.enqueue(entity, id, nowMs: now);
        return;
      case _Resolved(:final fields, :final cleared):
        await t.unpark(entity, id);
        final pending = await t.outboxEntry(entity, id);
        final mustPush = merged.keptSticky || cleared;
        final sameContent = local != null && SyncCodec.sameContent(spec, fields, local.fields);
        if (sameContent && !mustPush && local.updatedAt == doc.updatedAt) {
          // Already here (our own push coming back, or a re-read).
          await t.dequeue(entity, id);
          return;
        }
        final storable = SyncCodec.storable(spec, fields);
        if (mustPush) {
          // What we keep differs from the cloud copy: it becomes a new
          // version that goes up.
          final at = await t.stamp(now, previous: math.max(doc.updatedAt, local?.updatedAt ?? 0));
          await t.write(entity, id, storable, updatedAt: at);
          await t.enqueue(entity, id, nowMs: now);
        } else {
          await t.write(entity, id, storable, updatedAt: doc.updatedAt);
          await t.dequeue(entity, id);
        }
        if (!sameContent) {
          notes.pulled++;
          notes.changed.add(entity);
          if (local != null) _noteOverwrite(spec, id, local, fields, pending != null, ctx, notes);
        }
    }
  }

  _Merged _merge(SyncEntitySpec spec, String id, Map<String, Object?> local, Map<String, Object?> incoming) {
    final out = {...SyncCodec.storable(spec, local), ...incoming};
    var keptSticky = false;
    final libraryRow =
        spec.entity == SyncEntity.exercise &&
        (local['isCustom'] as bool? ?? !SyncSchema.isLibraryExerciseId(id)) == false;
    for (final f in spec.fields) {
      final mine = local[f.name];
      if (f.sticky && mine != null && incoming.containsKey(f.name) && incoming[f.name] == null) {
        out[f.name] = mine;
        keptSticky = true;
      }
      if (f.customOnly && libraryRow && local.containsKey(f.name)) out[f.name] = mine;
    }
    return _Merged(out, keptSticky);
  }

  /// Checks what [fields] points at. Parents that must exist decide first
  /// (park or drop); placeholders are inserted only once the record is
  /// going in.
  Future<_Refs> _resolveRefs(SyncTxn t, SyncEntitySpec spec, Map<String, Object?> fields) async {
    final out = Map<String, Object?>.of(fields);
    var cleared = false;
    final placeholders = <SyncKey, (SyncRef, Map<Object?, Object?>)>{};

    for (final f in spec.refFields) {
      final ref = f.ref!;
      final target = out[f.name];
      switch (await _refAction(t, ref, target)) {
        case null:
          break;
        case _RefAction.park:
          return _Park(SyncKey(ref.target, target as String));
        case _RefAction.drop:
          return const _Drop();
        case _RefAction.setNull:
          out[f.name] = null;
          cleared = true;
        case _RefAction.placeholder:
          placeholders[SyncKey(ref.target, target as String)] = (ref, out);
      }
    }
    final c = spec.children;
    if (c != null && out[c.name] is List) {
      for (final item in (out[c.name] as List).cast<Map<Object?, Object?>>()) {
        for (final f in c.fields.where((f) => f.ref != null)) {
          final ref = f.ref!;
          final target = item[f.name];
          switch (await _refAction(t, ref, target)) {
            case null:
              break;
            case _RefAction.park:
              return _Park(SyncKey(ref.target, target as String));
            case _RefAction.drop:
              return const _Drop();
            case _RefAction.setNull:
              // Item references are exercises (placeholders); the schema test
              // keeps it that way.
              assert(false, 'setNull on a child reference is not supported');
            case _RefAction.placeholder:
              placeholders[SyncKey(ref.target, target as String)] = (ref, item);
          }
        }
      }
    }
    for (final MapEntry(key: key, value: (ref, source)) in placeholders.entries) {
      await t.insertPlaceholder(key.entity, key.id, _placeholderFields(key, ref, source));
    }
    return _Resolved(out, cleared);
  }

  static Future<_RefAction?> _refAction(SyncTxn t, SyncRef ref, Object? target) async {
    if (target is! String || await t.exists(ref.target, target)) return null;
    if (await t.tombstone(ref.target, target) != null) {
      return switch (ref.whenDeleted) {
        DeletedParent.cascade => _RefAction.drop,
        DeletedParent.setNull => _RefAction.setNull,
        DeletedParent.placeholder => _RefAction.placeholder,
      };
    }
    return switch (ref.whenMissing) {
      MissingParent.park => _RefAction.park,
      MissingParent.placeholder => _RefAction.placeholder,
    };
  }

  static Map<String, Object?> _placeholderFields(SyncKey key, SyncRef ref, Map<Object?, Object?> source) {
    final fields = <String, Object?>{
      for (final MapEntry(key: docField, value: targetField) in ref.copies.entries)
        if (source[docField] is String) targetField: source[docField],
    };
    if (key.entity == SyncEntity.exercise) {
      fields.putIfAbsent('name', () => 'Unknown exercise');
      fields.putIfAbsent('muscleGroup', () => 'Other');
      fields.putIfAbsent('equipmentType', () => 'Other');
      fields['isCustom'] = !SyncSchema.isLibraryExerciseId(key.id);
    }
    return fields;
  }

  /// Deletes a row here and queues what the delete changed: tombstones for
  /// rows that cascaded, a new version of rows whose reference was cleared.
  Future<void> _removeLocal(SyncTxn t, SyncEntitySpec spec, String id, int deletedAt, int now, _Notes notes) async {
    final result = await t.delete(spec.entity, id, deletedAt: deletedAt);
    notes.changed.add(spec.entity);
    for (final k in result.removed) {
      await t.enqueue(k.entity, k.id, nowMs: now);
      notes.changed.add(k.entity);
    }
    for (final k in result.detached) {
      final rec = await t.read(k.entity, k.id);
      if (rec == null) continue;
      final at = await t.stamp(now, previous: rec.updatedAt);
      await t.write(k.entity, k.id, SyncCodec.storable(SyncSchema.of(k.entity), rec.fields), updatedAt: at);
      await t.enqueue(k.entity, k.id, nowMs: now);
      notes.changed.add(k.entity);
    }
  }

  Future<void> _ensureQueued(SyncTxn t, SyncEntity entity, String id, int now) async {
    if (await t.outboxEntry(entity, id) == null) await t.enqueue(entity, id, nowMs: now);
  }

  void _noteRemoteDelete(SyncEntitySpec spec, LocalRecord local, _Ctx ctx, _Notes notes) {
    if (spec.entity != SyncEntity.session || local.fields['finishedAt'] != null) return;
    final writer = local.fields[SyncSchema.writerField];
    if (writer == null || writer == ctx.deviceId) notes.openSessionsDeleted.add(local.id);
  }

  void _noteOverwrite(
    SyncEntitySpec spec,
    String id,
    LocalRecord local,
    Map<String, Object?> fields,
    bool hadPendingEdit,
    _Ctx ctx,
    _Notes notes,
  ) {
    if (spec.entity == SyncEntity.routine && hadPendingEdit) notes.routinesOverwritten.add(id);
    if (spec.entity == SyncEntity.session && local.fields['finishedAt'] == null) {
      final before = local.fields[SyncSchema.writerField];
      final after = fields[SyncSchema.writerField];
      if ((before == null || before == ctx.deviceId) && after != null && after != ctx.deviceId) {
        notes.sessionsTakenOver.add(id);
      }
    }
  }

  /// Reads `users/{uid}` once per run and settles the backup agreement
  /// with the account's before anything is read or written: another phone
  /// may have changed it (body data on or off, a newer text) or turned
  /// backup off. Stops the run with [SyncOutcome.consentWithdrawn] then.
  Future<RemoteHead?> _readHead(_Ctx ctx) async {
    final head = await _timed(remote.head(ctx.account.uid));
    _checkCancelled(ctx);
    ctx.headRead = true;
    final headAt = head?.lastWriteMicros;
    if (headAt != null) ctx.serverSeenMicros = math.max(ctx.serverSeenMicros, headAt);
    switch (reconcileConsent(ctx.consent, head?.consent)) {
      case KeepConsent():
        break;
      case AdoptConsent(:final consent):
        ctx.consent = consent;
        ctx.report.adoptedConsent = consent;
      case ConsentWithdrawnElsewhere(:final at):
        ctx.report.consentWithdrawnAt = at;
        throw const _Stop(SyncOutcome.consentWithdrawn);
      case AskForConsent():
        // Can't follow from a current agreement here; refuse rather than
        // upload under an older text.
        throw const _Stop(SyncOutcome.noConsent);
    }
    // This phone decided something the account doesn't show yet (body data
    // switched, a newer text agreed to): the push writes it, with nothing
    // else if there is nothing else to send, so the other phones see it.
    // Not into a missing head: that account is new (its first upload
    // writes the agreement) or was just erased or deleted, and an idle
    // phone mustn't bring it back.
    ctx.headConsentStale = head != null && head.consent != AccountConsent.given(ctx.consent);
    // Not into a missing head either (as above).
    if (head != null) await _registerIfDue(ctx);
    await _settleBackupPhone(ctx, head);
    return head;
  }

  /// One backed-up phone (`backup_phone.dart`). The head names it; an
  /// account from before the registry names none, and then the phone that
  /// uploaded last is it (not the AI connector, which writes too). Without
  /// live sync, a run on another phone stops here. Otherwise this phone is
  /// named the backed-up one: with its next upload, and, when no phone is
  /// named yet or live sync is off, on its own at the end of the run.
  Future<void> _settleBackupPhone(_Ctx ctx, RemoteHead? head) async {
    final named = head?.backupPhone;
    final lastWriter = head?.lastWriteDevice;
    final holder = named?.deviceId ?? (nonPhoneWriters.contains(lastWriter) ? null : lastWriter);
    if (holder != null && holder != ctx.deviceId && !ctx.account.liveSync) {
      ctx.report.backupPhone = named ?? BackupPhone(deviceId: holder);
      final s = await store.transaction((t) => t.state());
      ctx.report.backedUpHereBefore = s.lastPulledHeadMicros != null || s.cursors.isNotEmpty;
      throw const _Stop(SyncOutcome.otherPhoneBacksUp);
    }
    final mine = named?.deviceId == ctx.deviceId;
    final name = (await _thisDevice())?.name ?? (mine ? named!.name : '');
    if (mine && named!.name == name) {
      ctx.report.backupPhone = named;
      return;
    }
    ctx.report.backupPhone = named ?? (holder == null ? null : BackupPhone(deviceId: holder));
    ctx.claim = BackupPhone(
      deviceId: ctx.deviceId,
      name: name,
      movedAtMs: mine ? named!.movedAtMs ?? _nowMs : _nowMs,
    );
    // A missing head is written by the first upload, never on its own.
    ctx.claimAlone = head != null && (holder == null || !ctx.account.liveSync);
  }

  /// Names this phone the backed-up one in `users/{uid}`, with no document
  /// to carry it. Like [_commitHeadOnly], `lastWriteAt` stays.
  Future<void> _commitClaimOnly(_Ctx ctx) async {
    _checkCancelled(ctx);
    final now = _nowMs;
    if (await _budgetLeft(now) < 1) return;
    await _timed(remote.setBackupPhone(ctx.account.uid, ctx.claim!));
    _claimed(ctx);
    await store.transaction((t) => _spend(t, 1, now));
  }

  /// The run's claim went up (with a push or on its own).
  void _claimed(_Ctx ctx) {
    final claim = ctx.claim;
    if (claim == null) return;
    ctx.report.backupPhone = claim;
    ctx.claim = null;
  }

  Future<SyncDevice?> _thisDevice() {
    final describe = _describeDevice;
    if (describe == null) return Future.value();
    return _device ??= describe().then<SyncDevice?>((d) => d, onError: (Object e) {
      debugPrint('Phone not described: $e');
      _device = null;
      return null;
    });
  }

  /// This phone's registry entry, at most once a day per account (and
  /// again after [claimBackup]). Best effort: the registry only names the
  /// phones on screen, so a refusal (rules not deployed yet) or a dropped
  /// write never stops a sync. Not counted in the daily budget: one write a
  /// day can't run up a bill.
  Future<void> _registerIfDue(_Ctx ctx) async {
    final uid = ctx.account.uid;
    final last = _registeredAt[uid];
    final now = _nowMs;
    if (last != null && now - last < const Duration(days: 1).inMilliseconds) return;
    final device = await _thisDevice();
    if (device == null) return;
    try {
      await _timed(remote.putDevice(uid, ctx.deviceId, device, appVersion: appVersion));
      _registeredAt[uid] = now;
    } on SyncRemoteException catch (e) {
      debugPrint('Sync: registry entry not written: $e');
    }
    _checkCancelled(ctx);
  }

  // ---- push ------------------------------------------------------------------

  Future<void> _push(_Ctx ctx, {required bool ignoreBackoff}) async {
    final start = await store.transaction((t) => t.outboxStats());
    // Without live sync a run always learns whether this phone is the
    // backed-up one, so a push with nothing to send doesn't pass for a
    // backup on a phone that isn't backing up.
    if (start.count == 0 && !ctx.headRead && !ctx.account.liveSync) await _readHead(ctx);
    if (start.count == 0) {
      if (ctx.headConsentStale) await _commitHeadOnly(ctx);
      return;
    }
    // A push-only run reads the head too, so it never uploads (or writes
    // into the account's agreement) against a decision another phone made
    // since: one document read per run with something to send.
    if (!ctx.headRead) await _readHead(ctx);
    var afterSeq = 0;
    var done = 0;
    var healthDue = await _healthDue();
    while (true) {
      _checkCancelled(ctx);
      final now = _nowMs;
      final budget = await _budgetLeft(now);
      // Room for at least one document and the head.
      if (budget < 2) {
        ctx.report.outcome = SyncOutcome.budgetExhausted;
        return;
      }
      final withHealth = healthDue && budget >= 3;
      final size = math.min(limits.pushBatchSize, budget - 1 - (withHealth ? 1 : 0));
      final batch = await store.transaction(
        (t) => _buildBatch(
          t,
          ctx,
          afterSeq: afterSeq,
          size: size,
          dueAt: ignoreBackoff ? null : now,
          now: now,
          withHealth: withHealth,
        ),
      );
      if (batch.read.isEmpty) break;
      afterSeq = batch.read.last.seq;
      if (batch.writes.isEmpty) {
        await store.transaction((t) => t.ack(batch.skipped));
      } else {
        await _commit(ctx, batch, now);
        if (batch.health) healthDue = false;
      }
      done += batch.written.length + batch.skipped.length;
      ctx.onProgress?.call(SyncProgress(phase: SyncPhase.uploading, done: done, total: start.count));
    }
    if (ctx.headConsentStale) await _commitHeadOnly(ctx);
  }

  /// Writes this phone's agreement into `users/{uid}` on its own: the run
  /// found the account's older and had no document to carry it. It leaves
  /// `lastWriteAt` alone, so no phone pulls again for it.
  Future<void> _commitHeadOnly(_Ctx ctx) async {
    _checkCancelled(ctx);
    final now = _nowMs;
    if (await _budgetLeft(now) < 1) return;
    await _timed(remote.setConsent(ctx.account.uid, ctx.consent.toFirestore()));
    ctx.headConsentStale = false;
    await store.transaction((t) => _spend(t, 1, now));
  }

  HeadUpdate _headUpdate(_Ctx ctx) =>
      HeadUpdate(deviceId: ctx.deviceId, consent: ctx.consent.toFirestore(), backup: ctx.claim);

  Future<_Batch> _buildBatch(
    SyncTxn t,
    _Ctx ctx, {
    required int afterSeq,
    required int size,
    required int? dueAt,
    required int now,
    required bool withHealth,
  }) async {
    final entries = await t.outbox(limit: size, afterSeq: afterSeq, dueAt: dueAt);
    final batch = _Batch(entries);
    final notes = _Notes();
    // "From the future" is judged by the server's time where this device
    // knows it, so a phone whose clock is behind never lowers a valid value.
    final serverNow = math.max(now, _serverFloorMs(await t.state(), ctx));
    for (final e in entries) {
      if ((ctx.sends[e.key] ?? 0) >= limits.maxSendsPerRun) {
        // Sent too often in this run already; it stays queued for the next.
        continue;
      }
      final spec = SyncSchema.of(e.entity);
      final deletedAt = await t.tombstone(e.entity, e.id);
      if (deletedAt != null) {
        if (await t.exists(e.entity, e.id)) await _removeLocal(t, spec, e.id, deletedAt, now, notes);
        var at = deletedAt;
        if (HybridClock.isFromTheFuture(at, serverNow)) {
          at = await t.stamp(now);
          await t.addTombstone(e.entity, e.id, at);
        }
        batch.add(e, RemoteWrite.tombstone(collection: spec.collection, id: e.id, updatedAt: at, deviceId: ctx.deviceId));
        ctx.sent(e.key);
        continue;
      }
      final rec = await t.read(e.entity, e.id);
      if (rec == null || (spec.bodyData && !ctx.consent.includesBodyData)) {
        // Gone with a remote delete, or body data without its consent.
        batch.skipped.add(e);
        continue;
      }
      final child = spec.pushOnlyWithChild;
      if (child != null && _writtenHere(rec, ctx) && !await t.isReferenced(child, _refFieldTo(child, spec.entity), e.id)) {
        // A workout started here with no sets yet waits, so prune can remove
        // it quietly. Only here: this device is the one that prunes it.
        continue;
      }
      var fields = rec.fields;
      if (spec.entity == SyncEntity.session && fields[SyncSchema.writerField] == null) {
        // A session from before v7 (or from a seeder) has no writer. Only the
        // phone it was made on can upload it this way, so that phone claims
        // it. The cloud then never holds a session without a writer, and no
        // other phone takes it for its own (and prunes it) after a partial
        // download (SyncSchema.isWrittenHere).
        fields = {...fields, SyncSchema.writerField: ctx.deviceId};
        await t.write(e.entity, e.id, {SyncSchema.writerField: ctx.deviceId}, updatedAt: rec.updatedAt);
      }
      var at = rec.updatedAt;
      if (HybridClock.isFromTheFuture(at, serverNow)) {
        // Stamped while the device clock was far ahead; the server would
        // refuse it until that time comes.
        at = await t.stamp(now);
        await t.write(e.entity, e.id, SyncCodec.storable(spec, fields), updatedAt: at);
      }
      batch.add(
        e,
        RemoteWrite.put(
          collection: spec.collection,
          id: e.id,
          fields: _documentFields(spec, fields),
          updatedAt: at,
          deviceId: ctx.deviceId,
        ),
      );
      ctx.sent(e.key);
    }
    if (withHealth && batch.writes.isNotEmpty) {
      final stats = await t.outboxStats();
      final parked = (await t.parked()).length;
      batch.writes.add(
        RemoteWrite.put(
          collection: 'meta',
          id: '${SyncSchema.deviceHealthPrefix}${ctx.deviceId}',
          fields: {
            'lastSyncAt': now,
            'appVersion': appVersion,
            'pendingCount': stats.count,
            'oldestPendingAgeSec': stats.oldestQueuedAt == null ? 0 : (now - stats.oldestQueuedAt!) ~/ 1000,
            'parkedCount': parked,
          },
          updatedAt: await t.stamp(now),
          deviceId: ctx.deviceId,
        ),
      );
      batch.health = true;
    }
    ctx.report.add(notes);
    return batch;
  }

  /// Whether this device writes [rec], as `pruneEmptySessions` decides it.
  static bool _writtenHere(LocalRecord rec, _Ctx ctx) =>
      SyncSchema.isWrittenHere(rec.fields[SyncSchema.writerField], ctx.deviceId);

  /// The newest server time this device has seen (pull cursors, the last
  /// pulled head, the head and documents read in this run), in ms. The
  /// server has certainly reached it, whatever this device's clock says.
  static int _serverFloorMs(SyncState s, _Ctx ctx) {
    var micros = math.max(ctx.serverSeenMicros, s.lastPulledHeadMicros ?? 0);
    for (final c in s.cursors.values) {
      micros = math.max(micros, c);
    }
    return micros ~/ 1000;
  }

  static String _refFieldTo(SyncEntity child, SyncEntity parent) =>
      SyncSchema.of(child).refFields.firstWhere((f) => f.ref!.target == parent).name;

  /// The document's entity fields: the registry's fields, the child list
  /// and the copied names, nothing else.
  static Map<String, Object?> _documentFields(SyncEntitySpec spec, Map<String, Object?> fields) {
    final known = {
      for (final f in spec.fields) f.name,
      if (spec.children != null) spec.children!.name,
      ...spec.copiedFields,
    };
    return {
      for (final e in fields.entries)
        if (known.contains(e.key)) e.key: e.value,
    };
  }

  Future<void> _commit(_Ctx ctx, _Batch batch, int now) async {
    final head = _headUpdate(ctx);
    try {
      await _timed(remote.commit(ctx.account.uid, batch.writes, head));
    } on SyncRemoteException catch (e) {
      if (e.kind == SyncErrorKind.permissionDenied || e.kind == SyncErrorKind.invalid) {
        await _commitOneByOne(ctx, batch, head, now);
        return;
      }
      if (e.kind != SyncErrorKind.unauthenticated) {
        await store.transaction((t) => t.recordFailure(batch.written, error: e.kind.name, retryAt: null));
      }
      rethrow;
    }
    ctx.headConsentStale = false;
    _claimed(ctx);
    await store.transaction((t) async {
      await t.ack([...batch.written, ...batch.skipped]);
      await _spend(t, batch.writes.length + 1, now);
      if (batch.health) await t.setLastHealthAt(now);
    });
    ctx.report.pushed += batch.written.length;
  }

  /// The batch was refused as a whole. Find which documents the server
  /// won't take and why, one at a time.
  Future<void> _commitOneByOne(_Ctx ctx, _Batch batch, HeadUpdate head, int now) async {
    await store.transaction((t) => t.ack(batch.skipped));
    for (final (i, write) in batch.writes.indexed) {
      _checkCancelled(ctx);
      final entry = i < batch.written.length ? batch.written[i] : null; // null = health
      try {
        await _timed(remote.commit(ctx.account.uid, [write], head));
        ctx.headConsentStale = false;
        _claimed(ctx);
        await store.transaction((t) async {
          if (entry != null) await t.ack([entry]);
          await _spend(t, 2, now);
          if (entry == null) await t.setLastHealthAt(now);
        });
        if (entry != null) ctx.report.pushed++;
      } on SyncRemoteException catch (e) {
        final refused = e.kind == SyncErrorKind.permissionDenied || e.kind == SyncErrorKind.invalid;
        if (!refused) {
          if (e.kind != SyncErrorKind.unauthenticated) {
            final rest = batch.written.skip(i).toList();
            await store.transaction((t) => t.recordFailure(rest, error: e.kind.name, retryAt: null));
          }
          rethrow;
        }
        if (entry != null) await _resolveRefused(ctx, write, entry, e, now);
      }
    }
  }

  /// A single write was refused. If the cloud has a newer copy or a
  /// tombstone, that copy is applied here and the entry is done. Otherwise
  /// the refusal is real (a clock far ahead, an oversized document): it is
  /// counted, kept and retried with backoff.
  Future<void> _resolveRefused(_Ctx ctx, RemoteWrite write, OutboxEntry entry, SyncRemoteException e, int now) async {
    final current = await _timed(remote.fetch(ctx.account.uid, write.collection, write.id));
    if (current != null) ctx.serverSeenMicros = math.max(ctx.serverSeenMicros, current.serverMicros);
    final resolved = await store.transaction((t) async {
      final notes = _Notes();
      if (current != null) await _apply(t, current, ctx, now, notes);
      ctx.report.add(notes);
      final still = await t.outboxEntry(entry.entity, entry.id);
      if (still == null) return true;
      final requeued = still.seq != entry.seq;
      // Re-queued by the cloud copy (a delete stamped past an edit): it goes
      // up again in this run, unless it already went up too often. Then it
      // is a refusal that keeps coming back, and it waits like one.
      if (requeued && (ctx.sends[entry.key] ?? 0) < limits.maxSendsPerRun) return true;
      await t.recordFailure(
        [still],
        error: 'refused: ${e.kind.name}${e.detail == null ? '' : ' (${e.detail})'}',
        retryAt: now + limits.backoff(still.attempts + 1).inMilliseconds,
      );
      return false;
    });
    if (!resolved) ctx.report.rejected++;
  }

  // ---- budget and health ------------------------------------------------------

  /// The budget is per local day, so it refills at midnight.
  Duration _untilTomorrow() {
    final now = DateTime.fromMillisecondsSinceEpoch(_nowMs); // local, like _day
    return DateTime(now.year, now.month, now.day + 1).difference(now);
  }

  static int _day(int ms) {
    final d = DateTime.fromMillisecondsSinceEpoch(ms);
    return d.year * 10000 + d.month * 100 + d.day;
  }

  Future<int> _budgetLeft(int now) => store.transaction((t) async {
    final s = await t.state();
    final used = s.budgetDay == _day(now) ? s.budgetUsed : 0;
    return limits.dailyWriteBudget - used;
  });

  Future<void> _spend(SyncTxn t, int writes, int now) async {
    final s = await t.state();
    final day = _day(now);
    await t.setWriteBudget(day, (s.budgetDay == day ? s.budgetUsed : 0) + writes);
  }

  Future<bool> _healthDue() => store.transaction((t) async {
    final last = (await t.state()).lastHealthAt;
    return last == null || _nowMs - last >= limits.healthEvery.inMilliseconds;
  });

  // ---- plumbing ----------------------------------------------------------------

  /// E9: the install id lives outside the database; a database restored from
  /// another install takes this install's id. The outbox stays: re-sending a
  /// change is harmless (the newer copy wins, tombstones are final), while
  /// dropping the outbox would lose changes the old phone never uploaded.
  /// The pull starts over, as after a restore ([adoptLocalDataset]): this
  /// install hasn't synced with the account yet, so where the account backs
  /// up the old phone it is asked whether to take the backup, rather than
  /// told the backup moved away from it ([SyncReport.backedUpHereBefore]).
  Future<bool> _ensureDeviceId() async {
    var install = await installIds.read();
    if (install == null || install.isEmpty) {
      install = _newInstallId();
      await installIds.write(install);
    }
    final id = install;
    return store.transaction((t) async {
      final s = await t.state();
      if (s.deviceId == id) return false;
      await t.setDeviceId(id);
      if (s.deviceId == null) return false;
      await t.resetPullState();
      await t.clearRetries();
      return true;
    });
  }

  Future<T> _timed<T>(Future<T> call) => call.timeout(
    limits.requestTimeout,
    onTimeout: () => throw const SyncRemoteException(SyncErrorKind.network, 'timeout'),
  );

  void _checkCancelled(_Ctx ctx) {
    if (ctx.epoch != _epoch) throw const _Stop(SyncOutcome.cancelled);
  }

  Future<T> _exclusive<T>(Future<T> Function() body) {
    final previous = _tail;
    final gate = Completer<void>();
    _tail = gate.future;
    return previous.then((_) => body()).whenComplete(gate.complete);
  }
}

class _Ctx {
  _Ctx({
    required this.account,
    required this.consent,
    required this.deviceId,
    required this.epoch,
    required this.report,
    required this.onProgress,
  });

  final SyncAccount account;

  /// The agreement this run uploads under: this phone's, merged with the
  /// account's once the head is read ([SyncEngine._readHead]).
  CloudConsent consent;

  /// Whether this run has read `users/{uid}` yet.
  bool headRead = false;

  /// The account's agreement, as read, differs from [consent]: a write of
  /// the head is due.
  bool headConsentStale = false;

  /// This phone, to be named the backed-up one with the next head write
  /// ([SyncEngine._settleBackupPhone]); [claimAlone]: even with no upload.
  BackupPhone? claim;
  bool claimAlone = false;
  final String deviceId;
  final int epoch;
  final _Report report;
  final void Function(SyncProgress progress)? onProgress;

  /// The newest server time read in this run (the head, fetched documents).
  int serverSeenMicros = 0;

  /// How often each record was sent in this run ([SyncLimits.maxSendsPerRun]).
  final sends = <SyncKey, int>{};

  void sent(SyncKey key) => sends.update(key, (n) => n + 1, ifAbsent: () => 1);
}

class _Stop implements Exception {
  const _Stop(this.outcome);
  final SyncOutcome outcome;
}

class _Merged {
  _Merged(this.fields, this.keptSticky);
  final Map<String, Object?> fields;
  final bool keptSticky;
}

enum _RefAction { park, drop, setNull, placeholder }

sealed class _Refs {
  const _Refs();
}

class _Park extends _Refs {
  const _Park(this.waitingFor);
  final SyncKey waitingFor;
}

class _Drop extends _Refs {
  const _Drop();
}

class _Resolved extends _Refs {
  const _Resolved(this.fields, this.cleared);
  final Map<String, Object?> fields;
  final bool cleared;
}

class _Batch {
  _Batch(this.read);

  /// Every entry looked at (including held-back ones).
  final List<OutboxEntry> read;

  /// Entries with a write, in the order of [writes].
  final written = <OutboxEntry>[];

  /// Entries with nothing to send; acked with the batch.
  final skipped = <OutboxEntry>[];
  final writes = <RemoteWrite>[];
  bool health = false;

  void add(OutboxEntry e, RemoteWrite w) {
    written.add(e);
    writes.add(w);
  }
}

/// Observations from one transaction, merged into the report only once it
/// has committed.
class _Notes {
  int pulled = 0;
  int malformed = 0;
  final changed = <SyncEntity>{};
  final sessionsTakenOver = <String>{};
  final openSessionsDeleted = <String>{};
  final routinesOverwritten = <String>{};
  final routinesDeletedElsewhere = <String, RoutineDeletedElsewhere>{};
}

class _Report {
  SyncOutcome? outcome;
  int pushed = 0;
  int pulled = 0;
  bool pullSkipped = false;
  int pending = 0;
  DateTime? oldestPendingAt;
  int parked = 0;
  int rejected = 0;
  int malformed = 0;
  bool deviceIdChanged = false;
  CloudConsent? adoptedConsent;
  DateTime? consentWithdrawnAt;
  BackupPhone? backupPhone;
  bool backedUpHereBefore = false;
  final changed = <SyncEntity>{};
  final sessionsTakenOver = <String>{};
  final openSessionsDeleted = <String>{};
  final routinesOverwritten = <String>{};

  /// By routine id: a page applied again one by one notes its deletes twice.
  final routinesDeletedElsewhere = <String, RoutineDeletedElsewhere>{};

  void add(_Notes n) {
    pulled += n.pulled;
    malformed += n.malformed;
    changed.addAll(n.changed);
    sessionsTakenOver.addAll(n.sessionsTakenOver);
    openSessionsDeleted.addAll(n.openSessionsDeleted);
    routinesOverwritten.addAll(n.routinesOverwritten);
    routinesDeletedElsewhere.addAll(n.routinesDeletedElsewhere);
  }

  SyncReport build(SyncOutcome outcome, {Object? error, Duration? retryAfter}) => SyncReport(
    outcome: outcome,
    pushed: pushed,
    pulled: pulled,
    pullSkipped: pullSkipped,
    pending: pending,
    oldestPendingAt: oldestPendingAt,
    parked: parked,
    rejected: rejected,
    malformed: malformed,
    changed: Set.unmodifiable(changed),
    sessionsTakenOver: Set.unmodifiable(sessionsTakenOver),
    openSessionsDeleted: Set.unmodifiable(openSessionsDeleted),
    routinesOverwritten: Set.unmodifiable(routinesOverwritten),
    routinesDeletedElsewhere: List.unmodifiable(routinesDeletedElsewhere.values),
    retryAfter: retryAfter,
    deviceIdChanged: deviceIdChanged,
    adoptedConsent: adoptedConsent,
    consentWithdrawnAt: consentWithdrawnAt,
    backupPhone: backupPhone,
    backedUpHereBefore: backedUpHereBefore,
    error: error,
  );
}
