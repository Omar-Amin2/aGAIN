import 'package:sqflite/sqflite.dart';

import '../../models/user_profile.dart';

class ProfileRepository {
  ProfileRepository(this._db);
  final Database _db;

  static const table = 'user_profile';

  Future<UserProfile> get() async {
    final rows = await _db.query(table, limit: 1);
    return rows.isEmpty ? const UserProfile() : UserProfile.fromMap(rows.first);
  }

  /// Single-row table: nothing references it, so REPLACE is safe here.
  Future<void> save(UserProfile profile) => _db.insert(
        table,
        profile.toMap(),
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
}
