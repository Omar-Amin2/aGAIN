import 'dart:async';

import 'package:flutter/foundation.dart';

import 'account_controller.dart';
import 'pro_controller.dart';

/// Keeps Pro on the signed-in account: RevenueCat's `logIn` / `logOut` and
/// the once-per-account preview check follow every sign-in, sign-out and
/// account deletion. A lost sign-in ([AccountStatus.needsReauth]) or a
/// Firebase that didn't start changes nothing, so a subscriber stays Pro
/// meanwhile. Returns a function that removes the link.
VoidCallback linkProToAccount(AccountController account, ProController pro) {
  void follow() {
    switch (account.status) {
      case AccountStatus.signedIn:
        unawaited(pro.setUser(account.user?.uid));
      case AccountStatus.signedOut:
        unawaited(pro.setUser(null));
      case AccountStatus.starting || AccountStatus.unavailable || AccountStatus.needsReauth:
        break;
    }
  }

  account.addListener(follow);
  follow();
  return () => account.removeListener(follow);
}
