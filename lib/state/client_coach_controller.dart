import 'dart:async';

import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart' show StringCharacters;

import '../config/app_info.dart';
import '../l10n/l10n.dart';
import '../models/coach_link.dart';
import '../models/coach_program.dart';
import '../services/cloud/coach_api.dart';
import '../services/cloud/coach_links.dart';
import 'account_controller.dart';

/// What each [CoachApiError] says on the coach and lifter screens. `signedOut`
/// can't happen where this is shown (the routes need an account), so it joins
/// the ones nothing can be done about.
String messageFor(CoachApiError e) => switch (e) {
  CoachApiError.invalidCode => tr("That isn't an {0} coach code. Check it with your coach.", [AppInfo.name]),
  CoachApiError.expired => tr('This invite has expired. Ask your coach for a new one.'),
  CoachApiError.used => tr('This invite was already used.'),
  CoachApiError.ownCode => tr("That's your own invite."),
  CoachApiError.alreadyCoached => tr('You already have a coach. End that first in Settings › Account › Coach.'),
  CoachApiError.coachFull => tr("Your coach's plan is full."),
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
};

/// The lifter's side of a coach link: look an invite up, accept it, choose
/// whether the coach sees body data, end it, and start a program the coach
/// sent.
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
  })  : _api = api,
        _links = links,
        _account = account,
        _linkId = linkId,
        _linkCreatedAt = linkCreatedAt,
        _workoutInProgress = workoutInProgress,
        _syncNow = syncNow;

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
    var turnedOn = false;
    final ok = await _run(() async {
      if (body) turnedOn = await _ensureBodyConsent();
      try {
        await _api.accept(code, body: body);
        _endedLinkId = null;
      } on Object {
        // No link, so nothing to share with: put the consent back as it was.
        if (turnedOn) {
          try {
            await _account.setBodyDataConsent(false);
          } on Object catch (e) {
            // The accept's own failure is what the lifter needs to hear.
            debugPrint("Couldn't put the body-data consent back: $e");
          }
        }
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

  static CoachApiError _errorFor(Object e) => e is CoachApiException
      ? e.error
      : e is FirebaseException && e.code == 'unavailable'
          ? CoachApiError.offline
          : CoachApiError.server;

  /// True if it turned the consent on (it was off).
  Future<bool> _ensureBodyConsent() async {
    if (_account.consent?.includesBodyData ?? false) return false;
    await _account.setBodyDataConsent(true);
    // Without Back up & sync's agreement it does nothing; then the coach
    // would be promised data that never arrives.
    if (!(_account.consent?.includesBodyData ?? false)) {
      throw const CoachApiException(CoachApiError.server);
    }
    return true;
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
