import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite/sqflite.dart';

import '../db/repositories/user_repository.dart';
import '../state/settings_controller.dart';
import '../state/training_profile.dart';

/// Carries an install from the local-account era (before P1) over to
/// guest-first, so it looks the same as before: no Welcome, the same name in
/// the greeting, the same rest.
///
/// Those accounts lived only on the device and all shared one set of data,
/// so nothing is lost by dropping the sign-in. The `users` table stays
/// (P9 removes it).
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
      if (!training.legacyChecked) await _keepDisplayName(db, prefs);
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
  static Future<void> _keepDisplayName(Database db, SharedPreferences prefs) async {
    if (prefs.containsKey(SettingsController.displayNameKey)) return;
    final id = prefs.getString(sessionKey);
    final rows = id != null
        ? await db.query(UserRepository.table,
            columns: ['display_name'], where: 'id = ?', whereArgs: [id], limit: 1)
        : await db.query(UserRepository.table, columns: ['display_name'], limit: 2);
    if (rows.length != 1) return;
    final name = (rows.single['display_name'] as String?)?.trim() ?? '';
    if (name.isNotEmpty) await prefs.setString(SettingsController.displayNameKey, name);
  }

  /// Whether the install has a routine or a workout. Run after empty
  /// sessions are pruned, so a workout opened and left empty doesn't count.
  static Future<bool> _hasData(Database db) async {
    final rows = await db.rawQuery('SELECT EXISTS (SELECT 1 FROM routines) '
        'OR EXISTS (SELECT 1 FROM workout_sessions) AS has_data');
    return rows.single['has_data'] == 1;
  }
}
