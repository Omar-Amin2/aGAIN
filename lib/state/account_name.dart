import 'dart:async';

import 'package:flutter/foundation.dart';

import '../models/public_profile.dart';
import '../services/cloud/public_profiles.dart';
import 'account_controller.dart';
import 'settings_controller.dart';

/// The lifter's name follows the account (owner, 21 Oct): it was a setting of
/// this phone only, so signing in never filled it and another phone never
/// had it.
///
/// - Signing in to an account with a name puts that name on the phone.
/// - Signing in to an account without one: the phone's name goes up to it
///   when it was typed here as a guest or for this account; one that came
///   from another account is cleared, so Sam doesn't see Mona's name.
/// - A change in Settings while signed in goes up to the account, once the
///   typing stops ([saveDelay]).
/// - Signing out keeps the name on the phone.
///
/// While signed in the name is also mirrored to `profiles/{uid}.name`, which
/// a linked coach or client reads (spec §4); that is best effort, the next
/// change or sign-in tries again.
///
/// Which account the phone's name belongs to is kept with it
/// ([SettingsController.displayNameOwner]; none: typed as a guest).
class AccountName {
  AccountName({required this.account, required this.settings, this.profiles}) {
    account.addListener(_onAccount);
    settings.addListener(_onSettings);
    _lastName = settings.displayName;
    _onAccount();
  }

  final AccountController account;
  final SettingsController settings;

  /// Where the name is mirrored for linked accounts; none in tests that don't care.
  final PublicProfiles? profiles;

  /// How long after the last keystroke a new name goes up.
  static const saveDelay = Duration(milliseconds: 800);

  String? _uid;
  late String _lastName;
  Timer? _save;

  /// Applying the account's name to the phone, which isn't a change to save.
  bool _applying = false;

  String? get _owner => settings.displayNameOwner;

  Future<void> _setOwner(String? uid) => settings.setDisplayNameOwner(uid);

  void _onAccount() {
    final user = account.user;
    final uid = account.status == AccountStatus.signedIn ? user?.uid : null;
    if (uid == _uid) return;
    _uid = uid;
    if (uid == null) return; // Signed out: the name stays on the phone.
    unawaited(_signedIn(uid, user?.displayName?.trim() ?? ''));
  }

  Future<void> _signedIn(String uid, String accountName) async {
    final local = settings.displayName;
    if (accountName.isNotEmpty) {
      await _apply(accountName);
    } else if (local.isNotEmpty && (_owner == null || _owner == uid)) {
      await account.saveName(local);
    } else if (local.isNotEmpty) {
      await _apply('');
    }
    await _setOwner(uid);
    await _mirror(uid);
  }

  /// Puts the phone's name on `profiles/{uid}`, if [uid] is still the account.
  Future<void> _mirror(String uid) async {
    final name = settings.displayName.trim();
    if (profiles == null || name.isEmpty || _uid != uid) return;
    try {
      await profiles!.saveName(uid, name.length > ProfileLimits.name ? name.substring(0, ProfileLimits.name) : name);
    } catch (e) {
      debugPrint("Couldn't mirror the name to the profile: $e");
    }
  }

  Future<void> _apply(String name) async {
    _applying = true;
    try {
      await settings.setDisplayName(name);
      _lastName = settings.displayName;
    } finally {
      _applying = false;
    }
  }

  void _onSettings() {
    final name = settings.displayName;
    if (name == _lastName) return;
    _lastName = name;
    if (_applying) return;
    final uid = _uid;
    if (uid == null) {
      // Typed as a guest: it belongs to no account yet.
      unawaited(_setOwner(null));
      return;
    }
    _save?.cancel();
    _save = Timer(saveDelay, () async {
      if (_uid != uid) return;
      await account.saveName(name);
      await _setOwner(uid);
      await _mirror(uid);
    });
  }

  @visibleForTesting
  bool get savePending => _save?.isActive ?? false;

  void dispose() {
    _save?.cancel();
    account.removeListener(_onAccount);
    settings.removeListener(_onSettings);
  }
}
