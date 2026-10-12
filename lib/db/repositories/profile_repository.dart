import 'package:sqflite/sqflite.dart';

import '../../models/user_profile.dart';

/// The body profile (`user_profile`, one row): the height Settings shows,
/// and a body weight from before the Measures screen. Body weight is now
/// logged as measurements (`BodyStore`, logging.md §16.3); the profile's
/// weight is only the body-weight timeline's fallback when there is no
/// weigh-in (§16.1), so nothing in the app writes a new one.
class ProfileRepository {
  ProfileRepository(this._db);
  final Database _db;

  static const table = 'user_profile';

  Future<UserProfile> get() async {
    final rows = await _db.query(table, limit: 1);
    return rows.isEmpty ? const UserProfile() : UserProfile.fromMap(rows.first);
  }

  /// Saves the profile as given (Settings passes the weight it read, so
  /// saving the height keeps it).
  ///
  /// UPDATE, then INSERT when there is no row yet: REPLACE would delete
  /// the row first, and the sync trigger would then stamp the new one as if
  /// it had no earlier version.
  Future<void> save(UserProfile profile) => _db.transaction((txn) async {
        final row = profile.toMap();
        final updated = await txn.update(table, {...row}..remove('id'),
            where: 'id = ?', whereArgs: [UserProfile.singletonId]);
        if (updated == 0) await txn.insert(table, row);
      });
}
