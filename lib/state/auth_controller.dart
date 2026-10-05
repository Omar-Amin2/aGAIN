import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';

import '../db/repositories/user_repository.dart';
import '../models/app_user.dart';
import '../services/password_hasher.dart';

enum AuthStatus { unknown, signedOut, signedIn }

class AuthException implements Exception {
  const AuthException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// Local-only authentication. The public surface (signIn/signUp/signOut,
/// currentUser) is what Firebase Auth will sit behind in Phase 4.
class AuthController extends ChangeNotifier {
  AuthController(this._users, this._prefs);

  static const _kSession = 'auth.currentUserId';

  final UserRepository _users;
  final SharedPreferences _prefs;

  AuthStatus _status = AuthStatus.unknown;
  AppUser? _user;

  AuthStatus get status => _status;
  AppUser? get user => _user;

  Future<void> restore() async {
    final id = _prefs.getString(_kSession);
    _user = id == null ? null : await _users.findById(id);
    _status = _user == null ? AuthStatus.signedOut : AuthStatus.signedIn;
    notifyListeners();
  }

  Future<void> signUp({
    required String name,
    required String email,
    required String password,
  }) async {
    if (await _users.findByEmail(email) != null) {
      throw const AuthException('An account with this email already exists.');
    }
    final salt = PasswordHasher.newSalt();
    final user = AppUser(
      id: const Uuid().v4(),
      email: email.trim(),
      displayName: name.trim(),
      createdAt: DateTime.now(),
    );
    await _users.insert(user, PasswordHasher.hash(password, salt), salt);
    await _startSession(user);
  }

  Future<void> signIn({required String email, required String password}) async {
    final cred = await _users.findByEmail(email);
    if (cred == null ||
        !PasswordHasher.verify(password, cred.salt, cred.passwordHash)) {
      throw const AuthException('Incorrect email or password.');
    }
    await _startSession(cred.user);
  }

  Future<void> signOut() async {
    await _prefs.remove(_kSession);
    _user = null;
    _status = AuthStatus.signedOut;
    notifyListeners();
  }

  Future<void> updateDisplayName(String name) async {
    final u = _user;
    if (u == null) return;
    await _users.updateDisplayName(u.id, name.trim());
    _user = AppUser(
      id: u.id,
      email: u.email,
      displayName: name.trim(),
      createdAt: u.createdAt,
    );
    notifyListeners();
  }

  Future<void> _startSession(AppUser user) async {
    await _prefs.setString(_kSession, user.id);
    _user = user;
    _status = AuthStatus.signedIn;
    notifyListeners();
  }
}
