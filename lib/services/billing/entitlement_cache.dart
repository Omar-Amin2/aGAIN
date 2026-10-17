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

  final SharedPreferences _prefs;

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
