import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'entitlements.dart';

/// The phone's copy of [Entitlements], so Pro works offline and shows from
/// the first frame (no Pro/Free flicker while the store answers).
///
/// Reads are synchronous: SharedPreferences is already loaded at startup.
class EntitlementCache {
  EntitlementCache(this._prefs);

  static const kStore = 'pro.cache';

  /// The account the cache follows: the last uid `ProController.setUser`
  /// was given, none for a guest. Kept across launches: a launch whose
  /// sign-in was lost never names the account, and its cache is still that
  /// account's when the phone goes on as a guest.
  static const kUser = 'pro.cache.user';

  final SharedPreferences _prefs;

  String? readUser() => _prefs.getString(kUser);

  Future<void> writeUser(String? uid) async {
    if (uid == null) {
      await _prefs.remove(kUser);
    } else {
      await _prefs.setString(kUser, uid);
    }
  }

  Entitlements read() => Entitlements(store: _readStore());

  StoreEntitlement? _readStore() {
    final raw = _prefs.getString(kStore);
    if (raw == null) return null;
    try {
      final json = jsonDecode(raw);
      if (json is! Map<String, Object?>) throw FormatException('not an object', raw);
      return StoreEntitlement.fromJson(json);
    } catch (e) {
      // Only an app bug writes a broken cache (bad JSON or a wrong type);
      // the next store answer replaces it.
      debugPrint('Ignoring a broken Pro cache: $e');
      return null;
    }
  }

  Future<void> write(Entitlements e) async {
    final store = e.store;
    if (store == null) {
      await _prefs.remove(kStore);
    } else {
      await _prefs.setString(kStore, jsonEncode(store.toJson()));
    }
  }
}
