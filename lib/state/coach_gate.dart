import 'dart:async';

import 'package:flutter/foundation.dart';

import '../services/cloud/coach_access.dart';
import 'account_controller.dart';

/// Whether Coach shows at all (spec §14): the fleet switch is on and this
/// account is on the allow-list. Nothing coach-related is visible otherwise.
///
/// Off while signed out, while checking and on any error, so a slow or
/// offline check never shows Coach for a moment. Checked again when the
/// signed-in account changes and on [refresh].
class CoachGate extends ChangeNotifier {
  CoachGate({required this.account, required this.source}) {
    account.addListener(_onAccount);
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

  void _onAccount() {
    final uid = account.status == AccountStatus.signedIn ? account.user?.uid : null;
    if (uid == _uid) return;
    _uid = uid;
    unawaited(refresh());
  }

  /// Checks both switches again.
  Future<void> refresh() async {
    final source = this.source;
    final uid = _uid;
    // Anything still in flight is for an earlier account.
    final check = ++_check;
    if (source == null || uid == null) return _set(false);
    // Off while checking, so one account's answer is never kept for the next.
    _set(false);
    var on = false;
    try {
      on = await source.fleetEnabled() && await source.accountAllowed(uid);
    } catch (e) {
      debugPrint("Couldn't check the coach switch: $e");
    }
    if (check == _check) _set(on);
  }

  void _set(bool value) {
    if (_disposed || value == _enabled) return;
    _enabled = value;
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    account.removeListener(_onAccount);
    super.dispose();
  }
}
