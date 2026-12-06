import 'dart:async';

import 'package:clock/clock.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart' show StringCharacters;

import '../config/app_info.dart';
import '../l10n/l10n.dart';
import '../models/body_measurement.dart';
import '../models/checkin.dart';
import '../models/coach_link.dart';
import '../models/coach_program.dart';
import '../services/cloud/cloud_consent.dart';
import '../services/cloud/coach_api.dart';
import '../services/cloud/coach_links.dart';
import '../services/cloud/photo_sharing.dart';
import '../services/cloud/photo_storage.dart';
import '../services/cloud/sync_remote.dart';
import 'account_controller.dart';
import 'body_store.dart';
import 'checkin_draft_store.dart';
import 'checkin_store.dart';

/// What each [CoachApiError] says on the coach and lifter screens. `signedOut`
/// can't happen where this is shown (the routes need an account), so it joins
/// the ones nothing can be done about.
String messageFor(CoachApiError e) => switch (e) {
  CoachApiError.invalidCode => tr("That isn't an {0} coach code. Check it with your coach.", [AppInfo.name]),
  CoachApiError.expired => tr('This invite has expired. Ask your coach for a new one.'),
  CoachApiError.used => tr('This invite was already used. Ask your coach for a new one.'),
  CoachApiError.ownCode => tr("That's your own invite."),
  CoachApiError.alreadyCoached => tr('You already have a coach. End that first in Settings › Account › Coach.'),
  CoachApiError.coachFull => tr("Your coach's plan is full. Ask them to make room, then ask for a new code."),
  CoachApiError.offline => tr("You're offline. Connect and try again."),
  CoachApiError.notAllowed ||
  CoachApiError.notYourLink ||
  CoachApiError.server ||
  CoachApiError.signedOut => tr('Something went wrong. Try again.'),
  CoachApiError.tooManyInvites => tr('You have 20 unused invites. Use or wait for one to expire.'),
  CoachApiError.notLinked => tr('You no longer coach this client.'),
  CoachApiError.backupOff => tr(
    'Their Back up & sync is off, so nothing can reach their phone. Ask them to turn it on.',
  ),
  CoachApiError.backupOffSelf => tr('Turn on Back up & sync to start this program.'),
  CoachApiError.invalidProgram => tr(
    "This program can't be sent. Every day needs an exercise, and a program has at most 28 days.",
  ),
  CoachApiError.programReplaced => tr('Your coach sent a newer version. Open that one instead.'),
  CoachApiError.programGone => tr("This program isn't available any more."),
  CoachApiError.tooManyTemplates => tr('You have 100 templates. Delete one to save another.'),
  CoachApiError.tooManyCheckins => tr("You've asked for 5 check-ins today. Try again tomorrow."),
  CoachApiError.checkinAnswered => tr("You've already sent this check-in."),
  CoachApiError.checkinClosed => tr("This check-in isn't open any more."),
  CoachApiError.otherPhoneBacksUp => tr(
    "This phone doesn't back up, so your coach can't get it from here. "
    'Send it from the phone your account backs up, or turn on live sync on all your phones.',
  ),
  CoachApiError.notAPdf => tr("That file isn't a PDF."),
  CoachApiError.pdfTooLarge => tr('That PDF is over 14 MB. Try a smaller copy.'),
  CoachApiError.tooManyPages => tr("That PDF has more than 20 pages. Send the plan's pages only."),
  CoachApiError.notAPlan => tr("That PDF doesn't look like a training plan."),
  CoachApiError.importsUsedUp => tr("You've used this month's 100 PDF imports. They come back on the 1st."),
  CoachApiError.importFailed => tr("Couldn't read a plan from that PDF. Try again, or build it in the editor."),
  CoachApiError.importTimedOut => tr('That PDF took too long to read. Try a shorter one.'),
};

/// The lifter's side of a coach link: look an invite up, accept it, choose
/// whether the coach sees body data, end it, start a program the coach
/// sent, and answer a check-in the coach asked for.
///
/// [setShareBody] and [end] are the client's own writes to the link (what
/// firestore.rules allows them), so they also work from Firestore's offline
/// queue; only the coach ends through the server.
class ClientCoachController extends ChangeNotifier {
  ClientCoachController({
    required CoachApi api,
    required CoachLinks links,
    required AccountController account,
    required String? Function() linkId,
    DateTime? Function()? linkCreatedAt,
    bool Function()? workoutInProgress,
    Future<void> Function()? syncNow,
    CheckinStore? checkins,
    CheckinDraftStore? drafts,
    BodyStore? body,
    PhotoSharing? photoSharing,
    Future<bool> Function()? isOnline,
    Future<bool> Function(String requestId)? requestOpen,
    bool Function()? otherPhoneBacksUp,
  })  : _api = api,
        _links = links,
        _account = account,
        _linkId = linkId,
        _linkCreatedAt = linkCreatedAt,
        _workoutInProgress = workoutInProgress,
        _syncNow = syncNow,
        _checkins = checkins,
        _drafts = drafts,
        _body = body,
        _photoSharing = photoSharing,
        _isOnline = isOnline,
        _requestOpen = requestOpen,
        _otherPhoneBacksUp = otherPhoneBacksUp;

  final CoachApi _api;
  final CoachLinks _links;
  final AccountController _account;

  /// The id of the link to change, read when it is needed: the screen's
  /// current coach.
  final String? Function() _linkId;

  /// When that link was made, read when it is ended. Accepting the same coach
  /// again reactivates the same document id (`coach_client`) and rewrites
  /// this, which is what tells the new link from the one that was ended.
  final DateTime? Function()? _linkCreatedAt;

  /// Whether a workout is running on this phone: a program isn't started
  /// under it (the new version starts with the next workout).
  final bool Function()? _workoutInProgress;

  /// Pulls what the server wrote, so the program is on this phone before
  /// the screen says it's ready (`SyncController.syncNow`).
  final Future<void> Function()? _syncNow;

  /// What [submitCheckin] needs: where check-ins, drafts and the weight are
  /// kept, the photo sharing they go to the coach through, and whether the
  /// phone has a network (`NetworkWatch.isOnline`).
  final CheckinStore? _checkins;
  final CheckinDraftStore? _drafts;
  final BodyStore? _body;
  final PhotoSharing? _photoSharing;
  final Future<bool> Function()? _isOnline;

  /// Whether a request is still open, read from the server
  /// (`CheckinRequests.isOpen`), just before its check-in is saved.
  final Future<bool> Function(String requestId)? _requestOpen;

  /// Whether sync says another phone is the account's backed-up one
  /// (`SyncController.status` is `BackupStatus.otherPhone`): without live
  /// sync this phone's check-in would wait in its outbox for good.
  final bool Function()? _otherPhoneBacksUp;

  /// The longest a check-in's photos may take to go up before Send says
  /// offline: 15 s, and 5 s more for each photo (a check-in has at most
  /// three, one a pose).
  static Duration shareWaitFor(int photos) => Duration(seconds: 15 + 5 * photos.clamp(0, PhotoPose.values.length));

  /// The longest the read of whether a request is still open may take.
  static const requestReadWait = Duration(seconds: 15);

  /// The longest [acceptProgram] waits for [_syncNow]: after that the
  /// program arrives with a later sync.
  static const syncWait = Duration(seconds: 15);

  /// The most characters of the folder a program's days are filed in.
  static const maxFolder = 40;

  CoachApiError? _error;
  String? _endedLinkId;
  DateTime? _endedCreatedAt;

  /// Counts the calls, so a late refusal can tell it is no longer the latest.
  var _calls = 0;
  var _busy = false;
  var _disposed = false;

  /// What went wrong with the last call; null after one that worked.
  CoachApiError? get error => _error;
  bool get busy => _busy;

  /// The link this controller ended, until a refusal of that end (which can
  /// come long after, once the phone is back online) says it is still on.
  String? get endedLinkId => _endedLinkId;

  /// Whether [link] is the one this controller ended and should be shown as
  /// gone. Only that instance: the same coach linked again has the same id
  /// but a newer `createdAt`, and is live.
  bool hides(CoachLink link) {
    if (link.id != _endedLinkId) return false;
    final ended = _endedCreatedAt;
    return ended == null || !link.createdAt.isAfter(ended);
  }

  Future<CoachPreview?> preview(String code) => _run(() => _api.preview(code));

  /// Links to the coach whose invite [code] is. With [body], body-data consent
  /// is turned on first: without it nothing the coach would see reaches
  /// Firestore.
  Future<bool> accept(String code, {required bool body}) async {
    final ok = await _run(() async {
      final turnedOn = body ? await _ensureBodyConsent() : null;
      try {
        await _api.accept(code, body: body);
        _endedLinkId = null;
      } on Object {
        // No link, so nothing to share with: put the consent back as it was.
        await _putBack(turnedOn);
        rethrow;
      }
      return true;
    });
    return ok ?? false;
  }

  Future<bool> setShareBody(bool on) async {
    final ok = await _run(() async {
      final id = _linkId();
      if (id == null) throw const CoachApiException(CoachApiError.notYourLink);
      if (on) await _ensureBodyConsent();
      await _queued(_links.setShareBody(id, on), id);
      return true;
    });
    return ok ?? false;
  }

  Future<bool> end() async {
    final ok = await _run(() async {
      final id = _linkId();
      if (id == null) throw const CoachApiException(CoachApiError.notYourLink);
      final madeAt = _linkCreatedAt?.call();
      await _queued(_links.endAsClient(id), id, ends: true, madeAt: madeAt);
      return true;
    });
    return ok ?? false;
  }

  /// Whether a workout running on this phone holds a program back.
  bool get workoutInProgress => _workoutInProgress?.call() ?? false;

  /// The folder [p]'s days go in, in the client's language: "From Coach
  /// Karim", at most [maxFolder] characters.
  static String folderFor(PendingProgram p) =>
      tr('From Coach {0}', [p.coachName.trim()]).trim().characters.take(maxFolder).toString().trim();

  /// Starts [p] on this account, then syncs for at most [syncWait] so its
  /// routines are here. [synced] is whether that sync finished in time (false
  /// without a [syncNow]). Null when it was refused ([error] says why) or a
  /// workout is running ([error] null), when nothing is called.
  Future<({AcceptedProgram accepted, bool synced})?> acceptProgram(PendingProgram p) async {
    if (workoutInProgress) return null;
    return _run(() async {
      final accepted = await _api.acceptProgram(p.id, folder: folderFor(p));
      var synced = false;
      final sync = _syncNow;
      if (sync != null) {
        try {
          await sync().timeout(syncWait);
          synced = true;
        } on Object catch (e) {
          // Accepted all the same: the next sync brings it.
          debugPrint('Sync after starting a program did not finish: $e');
        }
      }
      return (accepted: accepted, synced: synced);
    });
  }

  /// Sends [draft] as the answer to [request] (coach-4 F18), in this order:
  /// refused with `checkinAnswered` when this phone already answered it, and
  /// with `otherPhoneBacksUp` when, without live sync, another phone is the
  /// account's backed-up one (its check-in would never upload from here);
  /// offline, refused with nothing written; with a weight or InBody scan,
  /// body-data consent on first; then the photos shared with the coach,
  /// without a photosShared event (the check-in's own push tells the coach),
  /// the main step that needs the network, cut off as offline after
  /// [shareWaitFor]: when it fails nothing is written here and a consent this
  /// call turned on is put back. The request is read once more from the
  /// server (`checkinClosed` when it is no longer open, as a failed share
  /// is handled). Then the weight is
  /// logged, the check-in saved with id `draft.checkinId`, a sync started and
  /// the draft cleared. A share that half-succeeded leaves those photos
  /// shared; sending again shares them again, harmlessly.
  ///
  /// [request] must be one of the client's current link
  /// ([linkId] says which), signed in as the account it was read for.
  Future<bool> submitCheckin(PendingCheckin request, CheckinDraft draft) async {
    final ok = await _run(() async {
      final checkins = _checkins!, drafts = _drafts!, body = _body!;
      final uid = _account.user?.uid;
      if (uid == null || _linkId() != request.linkId || draft.requestId != request.id) {
        throw const CoachApiException(CoachApiError.notYourLink);
      }
      if (checkins.forRequest(request.id) != null) throw const CoachApiException(CoachApiError.checkinAnswered);
      if (_otherPhoneBacksUp?.call() ?? false) throw const CoachApiException(CoachApiError.otherPhoneBacksUp);
      if (!await (_isOnline?.call() ?? Future.value(true))) throw const CoachApiException(CoachApiError.offline);

      final parts = request.parts;
      final weight = parts.contains(CheckinPart.weight) ? draft.weightKg : null;
      final scan = parts.contains(CheckinPart.inbody) && draft.scanId != null ? body.scan(draft.scanId!) : null;
      final photoIds = parts.contains(CheckinPart.photos)
          ? [for (final pose in PhotoPose.values) ?draft.photoIds[pose]]
          : const <String>[];
      final note = parts.contains(CheckinPart.note) ? draft.note?.trim() : null;

      ({CloudConsent previous, CloudConsent made})? turnedOn;
      try {
        if (weight != null || scan != null) turnedOn = await _ensureBodyConsent();
        if (photoIds.isNotEmpty) {
          final sharing = _photoSharing;
          if (sharing == null) throw const CoachApiException(CoachApiError.server);
          // Past its wait it is offline; a share still under way finishes
          // on its own, and sending again shares those photos harmlessly.
          await sharing.share(uid, request.linkId, photoIds, announce: false).timeout(shareWaitFor(photoIds.length));
        }
        // Signed out or switched while the photos went: nothing for this
        // account is written here.
        if (_account.user?.uid != uid || _linkId() != request.linkId) {
          throw const CoachApiException(CoachApiError.notYourLink);
        }
        // Answered on another phone, or replaced, since this one heard of it.
        final stillOpen = _requestOpen;
        if (stillOpen != null && !await stillOpen(request.id).timeout(requestReadWait)) {
          throw const CoachApiException(CoachApiError.checkinClosed);
        }
      } on Object {
        await _putBack(turnedOn);
        rethrow;
      }

      final now = clock.now();
      final logged = weight == null
          ? null
          : await body.add(kind: MeasurementKind.weight, value: weight, measuredAt: now);
      final checkin = Checkin(
        id: draft.checkinId,
        linkId: request.linkId,
        requestId: request.id,
        submittedAt: now,
        weightKg: weight,
        inbody: {for (final e in (scan?.values ?? const <MeasurementKind, BodyMeasurement>{}).entries) e.key: e.value.value},
        note: note == null || note.isEmpty ? null : note,
        photoIds: photoIds,
        measurementIds: [?logged?.id, ...?scan?.values.values.map((m) => m.id)],
      );
      try {
        if (!checkin.isValid) throw ArgumentError.value(checkin, 'draft', 'not a check-in a document may hold');
        await checkins.add(checkin);
      } on Object {
        // No check-in names it: the weigh-in goes as well.
        if (logged != null) {
          try {
            await body.delete(logged.id);
          } on Object catch (e) {
            debugPrint("Couldn't take back the check-in's weigh-in: $e");
          }
        }
        rethrow;
      }
      final sync = _syncNow;
      if (sync != null) {
        unawaited(sync().catchError((Object e) => debugPrint('Sync after a check-in did not finish: $e')));
      }
      await drafts.clear(uid);
      return true;
    });
    return ok ?? false;
  }

  /// How long a write may take to be answered before it counts as made. The
  /// ones Firestore holds while the phone is offline are applied here at once
  /// but answered only on reconnecting, so waiting for them would lock the
  /// screen for as long as the phone is offline.
  static const _answerWait = Duration(seconds: 1);

  /// Waits for [write]'s answer for [_answerWait]; after that it is queued, and
  /// a refusal that comes later is shown as an error, unless a newer call has
  /// started since (its state is the one to keep). [linkId] is the link written;
  /// an end that was refused leaves it linked again whatever else happened.
  Future<void> _queued(Future<void> write, String linkId, {bool ends = false, DateTime? madeAt}) async {
    final call = _calls;
    try {
      await write.timeout(_answerWait);
      if (ends) _markEnded(linkId, madeAt);
    } on TimeoutException {
      if (ends) _markEnded(linkId, madeAt);
      unawaited(write.then<void>((_) {}, onError: (Object e) {
        debugPrint('Coach link write was refused: $e');
        if (ends && _endedLinkId == linkId) _endedLinkId = null;
        if (call == _calls && !_busy) _error = _errorFor(e);
        _notify();
      }));
    }
  }

  void _markEnded(String linkId, DateTime? madeAt) {
    _endedLinkId = linkId;
    _endedCreatedAt = madeAt;
  }

  static CoachApiError _errorFor(Object e) => switch (e) {
    CoachApiException(:final error) => error,
    FirebaseException(code: 'unavailable') => CoachApiError.offline,
    SyncRemoteException(kind: SyncErrorKind.network) => CoachApiError.offline,
    PhotoStorageException(kind: PhotoStorageErrorKind.network) => CoachApiError.offline,
    TimeoutException() => CoachApiError.offline,
    _ => CoachApiError.server,
  };

  /// Turns body-data consent on when it is off: the record it replaced and
  /// the one it made, or null when it was on already.
  Future<({CloudConsent previous, CloudConsent made})?> _ensureBodyConsent() async {
    final previous = _account.consent;
    if (previous?.includesBodyData ?? false) return null;
    await _account.setBodyDataConsent(true);
    // Without Back up & sync's agreement it does nothing; then the coach
    // would be promised data that never arrives.
    final made = _account.consent;
    if (previous == null || made == null || !made.includesBodyData) {
      throw const CoachApiException(CoachApiError.server);
    }
    return (previous: previous, made: made);
  }

  /// After a failed send or accept, the consent [turnedOn] replaced, put back
  /// as it was, its date and all (`AccountController.restoreConsent`). Never
  /// a new "off" dated now: on a phone whose "off" is stale (body data turned
  /// on on another phone since its last sync), that would be the account's
  /// newest decision, and withdrawing body data erases every check-in's
  /// weight for good (coach-4 final review, concern 2).
  Future<void> _putBack(({CloudConsent previous, CloudConsent made})? turnedOn) async {
    if (turnedOn == null) return;
    try {
      await _account.restoreConsent(turnedOn.previous, replacing: turnedOn.made);
    } on Object catch (e) {
      // The call's own failure is what the lifter needs to hear.
      debugPrint("Couldn't put the body-data consent back: $e");
    }
  }

  /// Runs [op], keeping [busy] and [error]; null when it failed.
  Future<T?> _run<T>(Future<T> Function() op) async {
    if (_busy) return null;
    _calls++;
    _busy = true;
    _error = null;
    _notify();
    try {
      return await op();
    } on CoachApiException catch (e) {
      _error = e.error;
    } on Object catch (e) {
      // A write the rules or the network refused.
      debugPrint('Coach call failed: $e');
      _error = _errorFor(e);
    } finally {
      _busy = false;
      _notify();
    }
    return null;
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
