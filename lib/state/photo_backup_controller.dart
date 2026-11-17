import 'dart:async';

import 'package:flutter/foundation.dart';

import '../models/progress_photo.dart';
import '../services/cloud/photo_backup.dart';
import '../services/cloud/sync_models.dart';
import '../services/cloud/sync_remote.dart';
import 'account_controller.dart';
import 'progress_photo_store.dart';
import 'sync_controller.dart';

/// Progress-photo backup on this phone (Pro, audit C1): the switch, when a
/// [PhotoBackup] pass runs, and what the screens say about it.
///
/// **The switch** is the account's (`consent.photosAt`, [setOn]): off by
/// default, since these are body photos, and the same on every phone of the
/// account, like the body-data switch. Turning it on needs Back up & sync
/// and Pro (or the time before Pro goes on sale: [proUsable] is
/// `ProController.earlyAccessUsable`). Turning it off, here or on another
/// phone, deletes every copy in the account ([PhotoBackupLedger.purgeFor]);
/// the photos on the phones stay.
///
/// **When it runs:** after each sync that went through for the account
/// (money.md §3.7: on opening, every 10 minutes in front, when the network
/// comes back, on Back up now), and a moment after a photo is added, edited
/// or deleted while the last sync went through. Never during an erase, a
/// restore or the merge-or-erase choice ([SyncController.status]). What is
/// left (offline, an error) is done by a later pass: the queue is the
/// difference between the photos and [PhotoBackupLedger], which survives
/// restarts, and the deletes it keeps.
///
/// **When Pro ends** (decisions.md, "When Pro ends": nothing is locked or
/// deleted): new photos stay on the phone ([waiting] says so); the copies in
/// the account stay, keep their edits and deletes, and still download to a
/// new phone or after a restore, with Pro or not. The switch stays as it
/// was, and can still be turned off.
class PhotoBackupController extends ChangeNotifier implements ProgressPhotoHooks {
  PhotoBackupController({
    required this.backup,
    required this.account,
    required this.sync,
    required bool Function() proUsable,
    Listenable? proChanges,
    this.debounce = const Duration(seconds: 2),
  }) : _proUsable = proUsable,
       _proChanges = proChanges;

  final PhotoBackup backup;
  final AccountController account;
  final SyncController sync;
  final bool Function() _proUsable;
  final Listenable? _proChanges;

  /// How long after a photo changes the pass waits (a batch of ten is one).
  final Duration debounce;

  ProgressPhotoStore get store => backup.store;
  PhotoBackupLedger get ledger => backup.ledger;

  var _started = false;
  var _disposed = false;

  /// The account backing up, and its switch's date as last seen.
  String? _uid;
  int? _photosAt;

  /// The signed-in account whose backup was off when last seen: its
  /// account copy was erased (backup turned off) or never made.
  String? _offFor;

  /// The account whose last sync went through; passes run only for it.
  String? _syncedFor;
  var _wasSyncing = false;
  bool? _wasUsable;

  Future<void>? _running;

  /// Something holds the photo records alone ([exclusive]): no pass starts
  /// until it ends.
  Future<void>? _exclusive;
  var _kickedMeanwhile = false;
  var _again = false;
  var _askedSync = false;
  Timer? _soon;
  PhotoBackupReport? _last;

  // ---- what the screens read ---------------------------------------------------------

  /// The switch: on for this account.
  bool get on => account.hasConsent && (account.consent?.includesPhotos ?? false);

  /// Back up & sync is on for an account (the switch needs it).
  bool get backupOn => account.backupEnabled;

  /// New photos may go up: Pro, or before Pro is on sale.
  bool get proUsable => _proUsable();

  /// A pass is running.
  bool get busy => _running != null;

  /// How the last pass ended; null before the first.
  PhotoBackupOutcome? get lastOutcome => _last?.outcome;

  String? get _account => account.backupEnabled ? account.user?.uid : null;

  /// Whether [photo] is in the account (its image there too).
  bool inCloud(ProgressPhoto photo) {
    final uid = _account;
    return uid != null && ledger.inCloud(uid, photo.id);
  }

  /// [photo] is in the account but its image isn't on this phone yet: the
  /// grid shows "In your backup" for it, and a pass downloads it. Not one
  /// whose image is missing in the account: no pass tries it again, so it
  /// shows as missing.
  bool downloads(ProgressPhoto photo) {
    final uid = _account;
    return uid != null && _toDownload(photo, uid);
  }

  bool _toDownload(ProgressPhoto p, String uid) =>
      ledger.inCloud(uid, p.id) && ledger.skipped(uid, p.id) == null && store.fileOf(p) == null;

  /// Photos on this phone that are in the account.
  int get backedUp => _count((p, uid) => ledger.inCloud(uid, p.id));

  /// Photos on this phone, with their image, not in the account yet: they
  /// go up with the next pass, or wait for Pro ([proUsable]).
  int get waiting {
    if (!on) return 0;
    return _count((p, uid) =>
        !ledger.inCloud(uid, p.id) && ledger.skipped(uid, p.id) == null && store.fileOf(p) != null);
  }

  /// Photos that can't be backed up (not an image the backup takes, or
  /// 10 MB or more).
  int get refused => on ? _count((p, uid) => !ledger.inCloud(uid, p.id) && ledger.skipped(uid, p.id) != null) : 0;

  /// Photos whose image is still to come from the account ([downloads]).
  int get toDownload => _count(_toDownload);

  int _count(bool Function(ProgressPhoto p, String uid) test) {
    final uid = _account;
    if (uid == null) return 0;
    return store.photos.where((p) => test(p, uid)).length;
  }

  // ---- the switch ----------------------------------------------------------------------

  /// Turns photo backup on or off for the account. On needs [backupOn] and
  /// [proUsable] (the screens open Back up & sync or Pro instead). Off
  /// deletes every copy in the account at the next pass.
  Future<void> setOn(bool value) async {
    final uid = _account;
    if (uid == null || value == on) return;
    if (value && !proUsable) return;
    if (!value) await ledger.setPurge(uid);
    await account.setPhotoBackupConsent(value);
    // The agreement goes up with a sync, and a pass follows it.
    unawaited(sync.syncNow());
  }

  // ---- lifecycle -----------------------------------------------------------------------

  /// Starts following the account, sync, Pro and the photos. Safe to call
  /// more than once.
  void start() {
    if (_started || _disposed) return;
    _started = true;
    store.hooks = this;
    // The Undos that held deletes back ended with the last launch (the
    // store emptied their folder when it opened).
    unawaited(ledger.releaseDeletes());
    store.listenable().addListener(_onPhotos);
    account.addListener(_onAccount);
    sync.addListener(_onSync);
    _proChanges?.addListener(_onPro);
    _wasUsable = proUsable;
    _wasSyncing = sync.isSyncing;
    _onAccount();
  }

  @override
  void dispose() {
    _disposed = true;
    if (_started) {
      if (identical(store.hooks, this)) store.hooks = null;
      store.listenable().removeListener(_onPhotos);
      account.removeListener(_onAccount);
      sync.removeListener(_onSync);
      _proChanges?.removeListener(_onPro);
    }
    _soon?.cancel();
    super.dispose();
  }

  void _onAccount() {
    final uid = _account;
    final photosAt = account.consent?.photosAt?.millisecondsSinceEpoch;
    if (uid != _uid) {
      _uid = uid;
      _photosAt = photosAt;
      _syncedFor = null;
    } else if (uid != null && photosAt != _photosAt) {
      final wasOn = _photosAt != null;
      _photosAt = photosAt;
      // Turned off (here or on another phone): every copy goes. Turned on,
      // or on again since: the account is read afresh, so a photo another
      // phone's switch-off deleted goes up again.
      unawaited(() async {
        if (wasOn && photosAt == null) await ledger.setPurge(uid);
        await ledger.reset(uid);
        _schedule(Duration.zero);
      }());
    }
    // Signed in with backup off (turned off and its copy erased, here or on
    // another phone): what this phone knew of that copy is gone with it.
    final signedIn = account.isSignedIn ? account.user?.uid : null;
    final off = signedIn != null && account.consent == null ? signedIn : null;
    if (off != null && off != _offFor) unawaited(ledger.reset(off));
    _offFor = off;
    _notify();
  }

  void _onSync() {
    final syncing = sync.isSyncing;
    if (_wasSyncing && !syncing) {
      final went = switch (sync.lastOutcome) {
        SyncOutcome.synced || SyncOutcome.budgetExhausted => true,
        _ => false,
      };
      _syncedFor = went ? _account : null;
      _askedSync = false;
      if (went) _schedule(Duration.zero);
    }
    _wasSyncing = syncing;
  }

  void _onPro() {
    final usable = proUsable;
    if (usable == _wasUsable) return;
    _wasUsable = usable;
    if (usable) _schedule(Duration.zero);
    _notify();
  }

  void _onPhotos() {
    _schedule(debounce);
    _notify();
  }

  // ---- ProgressPhotoHooks ----------------------------------------------------------------

  @override
  void deleted(String id, {required bool undoable}) {
    unawaited(ledger.queueDelete(id, due: !undoable));
  }

  @override
  void restored(String id) => unawaited(ledger.unqueueDelete(id));

  @override
  void purged(String id) {
    if (!ledger.deleteQueued(id)) return;
    unawaited(ledger.queueDelete(id, due: true));
    _schedule(Duration.zero);
  }

  /// The records were replaced (a restore, a merge, an erase). Whatever
  /// shares they say are the backup file's, not the account's: the marks are
  /// cleared here, and the pull starts over (the ledger forgets its cursor),
  /// so the next pass brings back the account's real marks.
  @override
  void replaced() => unawaited(exclusive(() async {
    // Under the lock: a pass under way ends first, so it can't write marks
    // or ledger entries from before the replacement over these.
    await ledger.resetAll();
    final marked = [for (final photo in store.shared) photo.id];
    if (marked.isNotEmpty) await store.setShared(marked, null);
    _schedule(Duration.zero);
  }).catchError((Object e) {
    debugPrint('Photo backup: could not clear the shares after a restore: $e');
  }));

  // ---- running -------------------------------------------------------------------------

  /// Whether a pass may start now for [uid]: its last sync went through
  /// and none runs now.
  bool _mayRun(String uid) =>
      _mayGoOn(uid) && _syncedFor == uid && sync.installId != null && store.canSave && !sync.isSyncing;

  /// Whether a pass under way for [uid] may go on: a sync starting beside
  /// it doesn't stop it; the account leaving (signing out, being deleted or
  /// turning backup off, as `SyncController` stops for), an erase, a restore
  /// or the merge-or-erase choice does.
  bool _mayGoOn(String uid) =>
      !_disposed &&
      _account == uid &&
      switch (account.busy) {
        AccountTask.signOut || AccountTask.delete || AccountTask.withdraw => false,
        _ => true,
      } &&
      switch (sync.status) {
        BackupStatus.upToDate || BackupStatus.syncing || BackupStatus.waiting => true,
        _ => false,
      };

  void _schedule(Duration after) {
    if (_disposed) return;
    _soon?.cancel();
    _soon = Timer(after, _kick);
  }

  void _kick() {
    final uid = _account;
    if (uid == null || !_mayRun(uid)) return;
    if (_exclusive != null) {
      _kickedMeanwhile = true;
      return;
    }
    if (_running != null) {
      _again = true;
      return;
    }
    _running = _loop(uid).whenComplete(() {
      _running = null;
      _notify();
    });
    _notify();
  }

  Future<void> _loop(String uid) async {
    do {
      _again = false;
      final consent = account.consent;
      final device = sync.installId;
      if (consent == null || device == null) return;
      final report = await backup.run(PhotoBackupRun(
        uid: uid,
        deviceId: device,
        consent: consent,
        uploadNew: consent.includesPhotos && proUsable,
        // Each record it sends writes [consent] into the account: once the
        // phone's agreement moved (the switch turned off), it would undo
        // that there. [_onAccount] runs the next pass under the new one.
        cancelled: () => !_mayGoOn(uid) || account.consent != consent,
      ));
      _last = report;
      if (report.outcome == PhotoBackupOutcome.consentChanged && !_askedSync) {
        // Another phone changed the agreement: the sync takes it, and its
        // end runs the next pass.
        _askedSync = true;
        unawaited(sync.syncNow());
        return;
      }
      _notify();
    } while (_again && _mayRun(uid));
  }

  /// Waits for the pass under way, if any. The account's sign-out, deletion
  /// and withdrawal stop sync with it (`main`): the pass stops at its next
  /// step once the account is leaving ([_mayGoOn]), and an upload in flight
  /// ends before the erase lists the images, so none is left behind.
  Future<void> idle() => _exclusive ?? _running ?? Future.value();

  /// Runs [body] as the only writer of the account's photo records and
  /// images: waits for the pass under way (or an earlier [exclusive]) to
  /// end, and starts no pass until [body] has. Photo sharing writes under
  /// it, so a switch-off purge that has listed the records can't delete a
  /// photo that is being shared, and the next pass sees the share done.
  ///
  /// With [uid], the account must still be backing up as that user once the
  /// wait is over (it may have signed out or turned backup off meanwhile):
  /// otherwise [body] does not run and this throws
  /// [SyncErrorKind.unauthenticated]. [body] must not call [exclusive]
  /// itself: it would wait for itself, so that is a [StateError].
  Future<T> exclusive<T>(Future<T> Function() body, {String? uid}) async {
    if (Zone.current[_exclusiveZone] == this) {
      throw StateError('exclusive() inside exclusive() would wait for itself');
    }
    while (_exclusive != null || _running != null) {
      await (_exclusive ?? _running)!;
    }
    if (uid != null && (_disposed || _account != uid)) {
      throw const SyncRemoteException(SyncErrorKind.unauthenticated, 'the account left while waiting');
    }
    final done = Completer<void>();
    _exclusive = done.future;
    try {
      return await runZoned(body, zoneValues: {_exclusiveZone: this});
    } finally {
      _exclusive = null;
      done.complete();
      if (_kickedMeanwhile) {
        _kickedMeanwhile = false;
        _schedule(Duration.zero);
      }
    }
  }

  static final _exclusiveZone = Object();

  /// One pass now, if one may run, and waits for it (tests, "Back up now").
  Future<void> runNow() {
    _kick();
    return _running ?? Future.value();
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }
}
