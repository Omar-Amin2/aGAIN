import 'dart:async';

import 'package:flutter/widgets.dart';

import '../services/cloud/coach_access.dart';
import 'account_controller.dart';
import 'backoff.dart';

/// Whether Coach shows (spec §14), in two parts (owner, 17 Nov: any client
/// can be coached, as the server already allows):
///
/// - [enabled]: the fleet switch is on. The client's side shows: accepting
///   an invite, My coach, programs and check-ins sent to them.
/// - [canCoach]: [enabled] and this account is on the allow-list
///   (`coach_access/{uid}`). The coach's side shows: Clients, inviting,
///   sending programs, a coach's bio and gym.
///
/// Nothing coach-related is visible with the switch off.
///
/// Off while signed out, while checking and on any error, so a slow or
/// offline check never shows Coach for a moment. Checked again when the
/// signed-in account changes, when the app resumes (so one failed check while
/// offline doesn't leave Coach off until restart) and on [refresh]. A re-check
/// for the same account keeps the current answer until the new one arrives.
///
/// A first check that fails (offline, a server error) leaves [settled] false
/// and sets [checkFailed]; the gate then checks again by itself with
/// [Backoff] until one succeeds, the account changes or it is disposed. A
/// re-check that fails for an already settled account keeps its answer and
/// doesn't retry.
class CoachGate extends ChangeNotifier with WidgetsBindingObserver {
  CoachGate({required this.account, required this.source}) {
    account.addListener(_onAccount);
    WidgetsBinding.instance.addObserver(this);
    _onAccount();
  }

  /// A gate that is always off, for builds and tests without Coach. It still
  /// follows the account, for [settled].
  CoachGate.off(this.account) : source = null {
    account.addListener(_onAccount);
    _onAccount();
  }

  final AccountController account;
  final CoachAccessSource? source;

  String? _uid;
  bool _enabled = false;
  bool _allowed = false;
  int _check = 0;
  bool _disposed = false;

  bool get enabled => _enabled;

  /// [enabled], and this account may coach others (the allow-list).
  bool get canCoach => _enabled && _allowed;

  /// The account whose check last answered; null after any account change,
  /// so [settled] waits for the new account's own answer.
  String? _checkedUid;

  /// Whether [enabled] is a real answer for the account now: not while the
  /// account is still starting, nor until a signed-in account's check
  /// succeeds (the gate fails closed meanwhile, offline too). Listeners hear
  /// every change of it, together with [enabled]'s: never one without the
  /// other.
  bool get settled => account.status != AccountStatus.starting && (_uid == null || _checkedUid == _uid);

  bool _checkFailed = false;

  /// Whether the signed-in account's latest check failed (offline, a server
  /// error). A screen that waits for [settled] says so instead of spinning
  /// forever. The gate checks again on its own with [Backoff]; clears with a
  /// successful check or another account.
  bool get checkFailed => _checkFailed;

  final _backoff = Backoff();
  Timer? _retry;

  /// What listeners last heard.
  bool _heardEnabled = false;
  bool _heardAllowed = false;
  bool? _heardSettled;
  bool _heardFailed = false;

  void _onAccount() {
    final uid = account.status == AccountStatus.signedIn ? account.user?.uid : null;
    if (uid != _uid) {
      _uid = uid;
      // A different account (or the same one again) never inherits the last
      // answer, and isn't settled until its own check answers.
      _checkedUid = null;
      _enabled = false;
      _allowed = false;
      _checkFailed = false;
      _retry?.cancel();
      _backoff.reset();
      _publish();
      unawaited(refresh());
    } else {
      // The status alone may settle it (starting → signed out).
      _publish();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && !_disposed) unawaited(refresh());
  }

  /// Checks both switches again.
  Future<void> refresh() async {
    final source = this.source;
    final uid = _uid;
    // Anything still in flight is for an earlier account.
    final check = ++_check;
    _retry?.cancel();
    // Asking again shows as checking, not as the failure still on screen.
    if (uid != null && !settled && _checkFailed) {
      _checkFailed = false;
      _publish();
    }
    if (source == null || uid == null) {
      // Off is the answer: no source (a build without Coach), or no account.
      _enabled = false;
      _allowed = false;
      _checkedUid = uid;
      _checkFailed = false;
      return _publish();
    }
    bool on;
    bool allowed;
    try {
      on = await source.fleetEnabled();
      allowed = on && await source.accountAllowed(uid);
    } catch (e) {
      // A failed re-check (offline on resume) keeps what this account already
      // had; a first check or a new account is already off, so it fails closed.
      // Nor is it an answer: [settled] waits for one that succeeds.
      debugPrint("Couldn't check the coach switch: $e");
      if (check != _check || _disposed) return;
      _checkFailed = true;
      // A settled account keeps its answer; only an unsettled one is waited on.
      if (!settled) _retry = Timer(_backoff.next(null), () => unawaited(refresh()));
      return _publish();
    }
    // A new account always starts a new check, so [check] covers it.
    if (check != _check) return;
    // The answer and its being settled, heard at once.
    _enabled = on;
    _allowed = allowed;
    _checkedUid = uid;
    _checkFailed = false;
    _backoff.reset();
    _publish();
  }

  void _publish() {
    if (_disposed) return;
    final settled = this.settled;
    if (_enabled == _heardEnabled &&
        _allowed == _heardAllowed &&
        settled == _heardSettled &&
        _checkFailed == _heardFailed) {
      return;
    }
    _heardEnabled = _enabled;
    _heardAllowed = _allowed;
    _heardSettled = settled;
    _heardFailed = _checkFailed;
    notifyListeners();
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _retry?.cancel();
    if (source != null) WidgetsBinding.instance.removeObserver(this);
    account.removeListener(_onAccount);
    super.dispose();
  }
}
