import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite/sqflite.dart';

import '../db/database_helper.dart';
import '../state/settings_controller.dart';
import '../state/training_profile.dart';

/// Carries an install from the local-account era (before P1) over to
/// guest-first, so it looks the same as before: no Welcome, the same name in
/// the greeting, the same rest.
///
/// Those accounts lived only on the device and all shared one set of data,
/// so nothing is lost by dropping the sign-in. Schema v7 drops their
/// `users` table; just before, its upgrade keeps each account's id and name
/// under [DatabaseHelper.legacyAccountsKey], which this reads (an install
/// from before P1 may go straight to v7) and then removes with the rest of
/// [retiredPrefix].
///
/// Run it on every launch, before `SettingsController` and the stores are
/// built. The name is copied on the first launch of P1 or later only, so a
/// name the lifter clears in Settings stays cleared; the other steps do
/// nothing once done.
class LegacyAuthMigration {
  LegacyAuthMigration._();

  /// The signed-in account's id in builds before P1.
  static const sessionKey = 'auth.currentUserId';

  /// The prefix of the local accounts' preferences ([sessionKey]). The
  /// prefix is retired with them: [run] removes every key under it, so
  /// nothing may use it again. (The optional cloud account uses `account.`.)
  static const retiredPrefix = 'auth.';

  static Future<void> run(Database db, SharedPreferences prefs) async {
    final training = TrainingProfile(prefs);
    try {
      if (!training.legacyChecked) await _keepDisplayName(prefs);
      for (final key in prefs.getKeys().where((k) => k.startsWith(retiredPrefix)).toList()) {
        await prefs.remove(key);
      }
      await training.migrateLegacy(
        hasData: await _hasData(db),
        legacyRestSeconds: prefs.getInt(TrainingProfile.legacyRestKey),
      );
    } finally {
      training.dispose();
    }
  }

  /// Copies the name of the account that was signed in (or, with no session,
  /// of the only account) to [SettingsController.displayNameKey], unless the
  /// lifter already has a name there. With several accounts and no session,
  /// whose name it would be is a guess, so none is copied.
  static Future<void> _keepDisplayName(SharedPreferences prefs) async {
    if (prefs.containsKey(SettingsController.displayNameKey)) return;
    final accounts = _legacyAccounts(prefs);
    final id = prefs.getString(sessionKey);
    final matches = id != null ? accounts.where((a) => a.id == id).take(1).toList() : accounts;
    if (matches.length != 1) return;
    final name = matches.single.name.trim();
    if (name.isNotEmpty) await prefs.setString(SettingsController.displayNameKey, name);
  }

  /// The accounts v7 kept before dropping `users`, in table order; none
  /// when the key is missing or unreadable.
  static List<({String id, String name})> _legacyAccounts(SharedPreferences prefs) {
    final raw = prefs.getString(DatabaseHelper.legacyAccountsKey);
    if (raw == null) return const [];
    try {
      final decoded = jsonDecode(raw);
      return [
        if (decoded is List)
          for (final a in decoded)
            if (a case {'id': final String id, 'name': final String name}) (id: id, name: name),
      ];
    } on FormatException {
      return const [];
    }
  }

  /// Whether the install has a routine or a workout. Run after empty
  /// sessions are pruned, so a workout opened and left empty doesn't count.
  static Future<bool> _hasData(Database db) async {
    final rows = await db.rawQuery('SELECT EXISTS (SELECT 1 FROM routines) '
        'OR EXISTS (SELECT 1 FROM workout_sessions) AS has_data');
    return rows.single['has_data'] == 1;
  }
}
