import 'package:flutter/foundation.dart';

import '../config/app_info.dart';
import '../l10n/l10n.dart';
import '../services/cloud/coach_api.dart';
import '../services/cloud/coach_links.dart';
import 'account_controller.dart';

/// What each [CoachApiError] says on the lifter's screens. `signedOut` can't
/// happen where this is shown (the routes need an account), so it joins the
/// ones nothing can be done about.
String messageFor(CoachApiError e) => switch (e) {
  CoachApiError.invalidCode => tr("That isn't an {0} coach code. Check it with your coach.", [AppInfo.name]),
  CoachApiError.expired => tr('This invite has expired. Ask your coach for a new one.'),
  CoachApiError.used => tr('This invite was already used.'),
  CoachApiError.ownCode => tr("That's your own invite."),
  CoachApiError.alreadyCoached => tr('You already have a coach. End that first in Settings › Coach.'),
  CoachApiError.coachFull => tr("Your coach's plan is full."),
  CoachApiError.offline => tr("You're offline. Connect and try again."),
  CoachApiError.notAllowed ||
  CoachApiError.notYourLink ||
  CoachApiError.server ||
  CoachApiError.signedOut ||
  CoachApiError.tooManyInvites => tr('Something went wrong. Try again.'),
};

/// The lifter's side of a coach link: look an invite up, accept it, choose
/// whether the coach sees body data, and end it.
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
  })  : _api = api,
        _links = links,
        _account = account,
        _linkId = linkId;

  final CoachApi _api;
  final CoachLinks _links;
  final AccountController _account;

  /// The id of the link to change, read when it is needed: the screen's
  /// current coach.
  final String? Function() _linkId;

  CoachApiError? _error;
  var _busy = false;
  var _disposed = false;

  /// What went wrong with the last call; null after one that worked.
  CoachApiError? get error => _error;
  bool get busy => _busy;

  Future<CoachPreview?> preview(String code) => _run(() => _api.preview(code));

  /// Links to the coach whose invite [code] is. With [body], body-data consent
  /// is turned on first: without it nothing the coach would see reaches
  /// Firestore.
  Future<bool> accept(String code, {required bool body}) async {
    final ok = await _run(() async {
      if (body) await _ensureBodyConsent();
      await _api.accept(code, body: body);
      return true;
    });
    return ok ?? false;
  }

  Future<bool> setShareBody(bool on) async {
    final ok = await _run(() async {
      final id = _linkId();
      if (id == null) throw const CoachApiException(CoachApiError.notYourLink);
      if (on) await _ensureBodyConsent();
      await _links.setShareBody(id, on);
      return true;
    });
    return ok ?? false;
  }

  Future<bool> end() async {
    final ok = await _run(() async {
      final id = _linkId();
      if (id == null) throw const CoachApiException(CoachApiError.notYourLink);
      await _links.endAsClient(id);
      return true;
    });
    return ok ?? false;
  }

  Future<void> _ensureBodyConsent() async {
    if (_account.consent?.includesBodyData ?? false) return;
    await _account.setBodyDataConsent(true);
    // Without Back up & sync's agreement it does nothing; then the coach
    // would be promised data that never arrives.
    if (!(_account.consent?.includesBodyData ?? false)) {
      throw const CoachApiException(CoachApiError.server);
    }
  }

  /// Runs [op], keeping [busy] and [error]; null when it failed.
  Future<T?> _run<T>(Future<T> Function() op) async {
    if (_busy) return null;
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
      _error = CoachApiError.server;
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
