import 'dart:async';

import 'package:flutter/foundation.dart';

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
/// still signed in, as the rules need) and the FCM token with it, so no
/// push reaches this phone after a sign-out.
class PushRegistrar {
  PushRegistrar({
    required AccountController account,
    required CoachGate gate,
    required SettingsController settings,
    required PushMessaging messaging,
    required PushTokens tokens,
    required String? installId,
    required String platform,
  })  : _account = account,
        _gate = gate,
        _settings = settings,
        _messaging = messaging,
        _tokens = tokens,
        _installId = installId,
        _platform = platform {
    _account.addListener(_onChange);
    _gate.addListener(_onChange);
    _settings.addListener(_onChange);
    _schedule();
  }

  final AccountController _account;
  final CoachGate _gate;
  final SettingsController _settings;
  final PushMessaging _messaging;
  final PushTokens _tokens;
  final String? _installId;
  final String _platform;

  /// FCM's new tokens, heard only while it is on (listening starts Firebase).
  StreamSubscription<String>? _refreshes;
  final _backoff = Backoff();
  Timer? _retry;
  Future<void> _work = Future.value();
  bool _queued = false;
  bool _disposed = false;

  /// The account this phone is registered for; null while none.
  String? _activeUid;

  /// FCM was enabled and its token not deleted since.
  bool _fcmOn = false;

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

  /// What the work depends on: the account to register for, and the language.
  String get _inputs => '$_wantedUid|${L10n.isArabic}';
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
      if (_activeUid != null && _activeUid != uid) await _forget(_activeUid!);
      // Off, or another account next: this token must not reach it.
      if (_fcmOn && _activeUid == null) {
        unawaited(_refreshes?.cancel());
        _refreshes = null;
        await _messaging.deleteToken();
        _fcmOn = false;
      }
      if (uid != null) await _register(uid);
    } catch (e) {
      debugPrint("Couldn't register for coach pushes: $e");
      _retryLater();
    }
  }

  Future<void> _register(String uid) async {
    if (_activeUid != uid) {
      _fcmOn = true;
      await _messaging.enable();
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
  Future<void> _forget(String uid) async {
    _activeUid = null;
    _written = null;
    _refreshed = null;
    if (_account.status != AccountStatus.signedIn || _account.user?.uid != uid) return;
    try {
      await _tokens.delete(uid, _installId!);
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
    _gate.removeListener(_onChange);
    _settings.removeListener(_onChange);
  }
}
