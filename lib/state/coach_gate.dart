import 'dart:async';

import 'package:flutter/widgets.dart';

import '../services/cloud/coach_access.dart';
import 'account_controller.dart';

/// Whether Coach shows at all (spec §14): the fleet switch is on and this
/// account is on the allow-list. Nothing coach-related is visible otherwise.
///
/// Off while signed out, while checking and on any error, so a slow or
/// offline check never shows Coach for a moment. Checked again when the
/// signed-in account changes, when the app resumes (so one failed check while
/// offline doesn't leave Coach off until restart) and on [refresh]. A re-check
/// for the same account keeps the current answer until the new one arrives.
class CoachGate extends ChangeNotifier with WidgetsBindingObserver {
  CoachGate({required this.account, required this.source}) {
    account.addListener(_onAccount);
    WidgetsBinding.instance.addObserver(this);
    _onAccount();
  }

  /// A gate that is always off, for builds and tests without Coach.
  CoachGate.off(this.account) : source = null;

  final AccountController account;
  final CoachAccessSource? source;

  String? _uid;
  bool _enabled = false;
  int _check = 0;
  bool _disposed = false;

  bool get enabled => _enabled;

  /// The account checked last; [settled] waits for it to be [_uid].
  String? _checkedUid;

  /// Whether [enabled] is a real answer for the account now: not while the
  /// account is still starting, nor until a signed-in account's first check
  /// succeeds (the gate fails closed meanwhile, offline too). Notifies when
  /// it turns.
  bool get settled => account.status != AccountStatus.starting && (_uid == null || _checkedUid == _uid);

  void _onAccount() {
    final uid = account.status == AccountStatus.signedIn ? account.user?.uid : null;
    if (uid == _uid) return;
    _uid = uid;
    // A different account never inherits the last one's answer.
    _set(false);
    unawaited(refresh());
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
    if (source == null || uid == null) return _set(false);
    bool on;
    try {
      on = await source.fleetEnabled() && await source.accountAllowed(uid);
    } catch (e) {
      // A failed re-check (offline on resume) keeps what this account already
      // had; a first check or a new account is already off, so it fails closed.
      // Nor is it an answer: [settled] waits for one that succeeds.
      debugPrint("Couldn't check the coach switch: $e");
      return;
    }
    if (check != _check) return;
    _checked(uid);
    _set(on);
  }

  void _checked(String uid) {
    if (_disposed || _checkedUid == uid) return;
    _checkedUid = uid;
    // Only [settled] may have changed: say so even when [enabled] didn't.
    if (_uid == uid) notifyListeners();
  }

  void _set(bool value) {
    if (_disposed || value == _enabled) return;
    _enabled = value;
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    if (source != null) WidgetsBinding.instance.removeObserver(this);
    account.removeListener(_onAccount);
    super.dispose();
  }
}
