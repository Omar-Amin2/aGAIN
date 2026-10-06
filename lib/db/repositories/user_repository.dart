import 'package:sqflite/sqflite.dart';

import '../../models/app_user.dart';

/// Stored credential row from the local sign-up of builds before P1. No
/// longer used to sign in; kept with its table until P9.
class StoredCredential {
  const StoredCredential(this.user, this.passwordHash, this.salt);
  final AppUser user;
  final String passwordHash;
  final String salt;
}

class UserRepository {
  UserRepository(this._db);
  final Database _db;

  static const table = 'users';

  Future<StoredCredential?> findByEmail(String email) async {
    final rows = await _db.query(
      table,
      where: 'email = ?',
      whereArgs: [email.trim()],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    final r = rows.first;
    return StoredCredential(
      AppUser.fromMap(r),
      r['password_hash'] as String,
      r['salt'] as String,
    );
  }

  Future<AppUser?> findById(String id) async {
    final rows =
        await _db.query(table, where: 'id = ?', whereArgs: [id], limit: 1);
    return rows.isEmpty ? null : AppUser.fromMap(rows.first);
  }

  Future<void> insert(AppUser user, String passwordHash, String salt) =>
      _db.insert(table, {
        'id': user.id,
        'email': user.email.trim(),
        'display_name': user.displayName,
        'password_hash': passwordHash,
        'salt': salt,
        'created_at': user.createdAt.millisecondsSinceEpoch,
      });

  Future<void> updateDisplayName(String id, String name) => _db.update(
        table,
        {'display_name': name},
        where: 'id = ?',
        whereArgs: [id],
      );
}
