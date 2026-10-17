import 'dart:async';

import 'package:flutter/foundation.dart';

import 'account_controller.dart';
import 'pro_controller.dart';
import 'sync_controller.dart';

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

/// Live sync between several phones is Pro (decisions.md, "Free vs Pro,
/// revised before launch"); a free account backs up one phone. It follows
/// the rule of the other Pro features, [ProController.earlyAccessUsable]:
/// every phone syncs until Pro is on sale, and then with Pro. Pro's own
/// refresh runs before a new phone is asked to become the backed-up one.
/// Returns a function that removes the link.
VoidCallback linkSyncToPro(ProController pro, SyncController sync) {
  sync.setLiveSync(() => pro.earlyAccessUsable, refresh: pro.refresh);
  pro.addListener(sync.liveSyncChanged);
  return () {
    pro.removeListener(sync.liveSyncChanged);
    sync.setLiveSync(null);
  };
}
