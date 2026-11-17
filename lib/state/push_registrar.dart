import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../l10n/l10n.dart';
import '../services/push/push_messaging.dart';
import '../services/push/push_tokens.dart';
import 'account_controller.dart';
import 'backoff.dart';
import 'coach_gate.dart';
import 'settings_controller.dart';

/// Keeps this phone's FCM token in `users/{uid}/pushTokens/{installId}`
/// (coach-3) while it should get coach pushes: signed in, Coach on
/// ([CoachGate]) and backup on (Ruling Q6). Until then FCM isn't even
/// started. The token is written again when FCM refreshes it and when the
/// app's language changes (the triggers write in it; the Android channel is
/// renamed too). A missing token (iOS before its APNs token) or a failed
/// write is tried again after a [Backoff].
///
/// When any of the three goes off, the document goes (while the account is
/// still signed in, as the rules need: a sign-out runs
/// [AccountController.beforeSignOut] first) and the FCM token with it, so no
/// push reaches this phone after a sign-out. FCM being on is remembered
/// ([fcmOnKey]), so an app closed while Coach was on and opened after it went
/// off (the allow-list, the fleet switch) turns it off once the gate has
/// [CoachGate.settled]: the gate fails closed until then.
class PushRegistrar {
  PushRegistrar({
    required AccountController account,
    required CoachGate gate,
    required SettingsController settings,
    required PushMessaging messaging,
    required PushTokens tokens,
    required SharedPreferences prefs,
    required String? installId,
    required String platform,
  })  : _account = account,
        _gate = gate,
        _settings = settings,
        _messaging = messaging,
        _tokens = tokens,
        _prefs = prefs,
        _installId = installId,
        _platform = platform,
        _fcmUid = prefs.getString(fcmOnKey) {
    _account.addListener(_onChange);
    _gate.addListener(_onChange);
    _settings.addListener(_onChange);
    _account.beforeSignOut = _deleteTokenDocument;
    _schedule();
  }

  /// The account FCM was enabled for on this install, kept until its token
  /// is deleted.
  static const fcmOnKey = 'push.fcmOn';

  final AccountController _account;
  final CoachGate _gate;
  final SettingsController _settings;
  final PushMessaging _messaging;
  final PushTokens _tokens;
  final SharedPreferences _prefs;
  final String? _installId;
  final String _platform;

  /// FCM's new tokens, heard only while it is on (listening starts Firebase).
  StreamSubscription<String>? _refreshes;
  final _backoff = Backoff();
  Timer? _retry;
  Future<void> _work = Future.value();
  bool _queued = false;
  bool _disposed = false;

  /// The account FCM is on for (enabled, its token not deleted since), on
  /// this run or an earlier one; null while it is off.
  String? _fcmUid;

  /// The account registered on this run; null while none.
  String? _activeUid;

  /// The language the channel was last named in.
  String? _channelLang;

  /// The token FCM handed out since the last write, if any.
  String? _refreshed;

  /// What was last written for [_activeUid].
  PushTokenEntry? _written;

  /// Completes when the work in hand is done (tests).
  Future<void> get settled => _work;

  String? get _wantedUid {
    final uid = _account.user?.uid;
    if (_account.status != AccountStatus.signedIn || uid == null) return null;
    if (!_gate.enabled || !_account.backupEnabled || _installId == null) return null;
    return uid;
  }

  /// Whether "not wanted" is an answer yet. Not while the account is starting
  /// or the cloud didn't start (unavailable): FCM remembered on stays on.
  /// For the account FCM is on for, only once the gate has its own answer
  /// (it is off until then); for any other account at once, so the last
  /// one's pushes never reach it.
  bool get _mayTurnOff {
    final status = _account.status;
    if (status == AccountStatus.starting || status == AccountStatus.unavailable) return false;
    final signedIn = status == AccountStatus.signedIn ? _account.user?.uid : null;
    return _fcmUid != signedIn || _gate.settled;
  }

  /// What the work depends on: the account to register for, whether turning
  /// off may happen, and the language.
  String get _inputs => '$_wantedUid|$_mayTurnOff|${L10n.isArabic}';
  String? _seen;

  /// The account, the gate and Settings tick for much else; only a change
  /// that matters starts work (a pending retry keeps its backoff).
  void _onChange() {
    if (_inputs == _seen) return;
    _schedule();
  }

  void _schedule() {
    if (_disposed || _queued) return;
    _queued = true;
    _work = _work.then((_) {
      _queued = false;
      return _apply();
    });
  }

  Future<void> _apply() async {
    if (_disposed) return;
    _seen = _inputs;
    _retry?.cancel();
    _retry = null;
    try {
      final uid = _wantedUid;
      if (uid == null && !_mayTurnOff) return;
      // Off, or another account next: this token must not reach it.
      if (_fcmUid != null && _fcmUid != uid) await _turnOff(_fcmUid!);
      if (uid != null) await _register(uid);
    } catch (e) {
      debugPrint("Couldn't register for coach pushes: $e");
      _retryLater();
    }
  }

  Future<void> _register(String uid) async {
    if (_activeUid != uid) {
      await _prefs.setString(fcmOnKey, uid);
      await _messaging.enable();
      _fcmUid = uid;
      _refreshes ??= _messaging.tokenRefresh.listen((token) {
        _refreshed = token;
        _schedule();
      });
      _activeUid = uid;
      _written = null;
    }
    final lang = L10n.isArabic ? 'ar' : 'en';
    if (_channelLang != lang) {
      await _messaging.nameChannel(
        name: tr('Coach'),
        description: tr('Messages from your coach or your clients'),
      );
      _channelLang = lang;
    }
    final token = _refreshed ?? await _messaging.token();
    if (token == null) return _retryLater();
    final entry = PushTokenEntry(token: token, lang: lang, platform: _platform);
    if (entry == _written) return;
    await _tokens.put(uid, _installId!, entry);
    _written = entry;
    _refreshed = null;
    _backoff.reset();
  }

  /// The document goes while its account is still signed in (only it may
  /// delete it); failing that, the FCM token's deletion still stops the
  /// pushes (the server drops a dead token when a send fails).
  Future<void> _turnOff(String uid) async {
    _activeUid = null;
    _written = null;
    // Nothing FCM says from here on belongs to the next registration.
    unawaited(_refreshes?.cancel());
    _refreshes = null;
    _refreshed = null;
    if (_account.status == AccountStatus.signedIn && _account.user?.uid == uid && _installId != null) {
      try {
        await _tokens.delete(uid, _installId);
      } catch (e) {
        debugPrint("Couldn't remove this phone's push token: $e");
      }
    }
    await _messaging.deleteToken();
    _refreshed = null;
    _fcmUid = null;
    await _prefs.remove(fcmOnKey);
  }

  /// Sign-out is about to end the session (AccountController.beforeSignOut):
  /// the last moment the rules let this phone delete its own document.
  Future<void> _deleteTokenDocument() async {
    final uid = _activeUid;
    if (uid == null || _installId == null) return;
    if (_account.status != AccountStatus.signedIn || _account.user?.uid != uid) return;
    try {
      await _tokens.delete(uid, _installId);
    } catch (e) {
      debugPrint("Couldn't remove this phone's push token: $e");
    }
  }

  void _retryLater() {
    if (_disposed) return;
    _retry?.cancel();
    _retry = Timer(_backoff.next(null), _schedule);
  }

  void dispose() {
    _disposed = true;
    _retry?.cancel();
    unawaited(_refreshes?.cancel());
    _account.removeListener(_onChange);
    if (_account.beforeSignOut == _deleteTokenDocument) _account.beforeSignOut = null;
    _gate.removeListener(_onChange);
    _settings.removeListener(_onChange);
  }
}
