import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:google_sign_in/google_sign_in.dart';

import 'auth_service.dart';

/// [AuthService] on Firebase Auth, with Google through `google_sign_in` 7
/// and Apple through Firebase's own native flow (`signInWithProvider`, which
/// runs Apple's sheet on iOS; no extra package).
///
/// Construct it any time, but call it only after `CloudBootstrap.ready`
/// reports true: `FirebaseAuth.instance` is read lazily for that reason.
///
/// Google client ids come from the platform config (`default_web_client_id`
/// generated from google-services.json on Android, `GIDClientID` in
/// Info.plist on iOS), so nothing is hard-coded here. Apple needs the
/// "Sign in with Apple" capability on the Runner target and the Apple
/// provider in Firebase, which need the Apple Developer Program
/// (manual-steps.md); the screen offers it only when `SignInConfig` says so.
class FirebaseAuthService implements AuthService {
  FirebaseAuthService({FirebaseAuth? auth, GoogleSignIn? google, bool? appleRevocation})
    : _authOverride = auth,
      _googleOverride = google,
      _appleRevocation = appleRevocation ?? defaultTargetPlatform == TargetPlatform.iOS;

  /// Whether deleting an account that uses Apple revokes its Apple tokens
  /// first: where Apple's sheet runs (iOS), since revoking needs a fresh
  /// code from it. Elsewhere the account is deleted without (Apple isn't
  /// offered there, but an account linked on an iPhone can be deleted
  /// from Android too).
  final bool _appleRevocation;

  final FirebaseAuth? _authOverride;
  final GoogleSignIn? _googleOverride;

  FirebaseAuth get _auth => _authOverride ?? FirebaseAuth.instance;
  GoogleSignIn get _google => _googleOverride ?? GoogleSignIn.instance;

  Future<void>? _googleReady;
  DateTime? _lastAuthAt;

  /// A Google or Apple credential refused because the email already has a
  /// password account. It is linked after the user signs in with that
  /// password.
  AuthCredential? _pendingCredential;
  String? _pendingEmail;

  /// The authorization code of the last Apple sign-in on this install, to
  /// revoke the Apple tokens when the account is deleted. Apple accepts it
  /// once and for five minutes.
  String? _appleCode;
  DateTime? _appleCodeAt;
  static const _appleCodeLifetime = Duration(minutes: 4, seconds: 30);

  @override
  AccountUser? get currentUser => _toAccount(_auth.currentUser);

  @override
  Stream<AccountUser?> get userChanges => _auth.userChanges().map(_toAccount);

  /// For an account that uses Apple (where its tokens are revoked at
  /// deletion), only an Apple sign-in on this install whose code is still
  /// unused counts, so deletion asks for Apple again before it erases
  /// anything rather than half-way through.
  @override
  DateTime? get lastAuthenticatedAt {
    final user = _auth.currentUser;
    if (_appleRevocation && user != null && (_toAccount(user)?.usesApple ?? false)) {
      return _appleCode == null ? null : _appleCodeAt;
    }
    return _lastAuthAt ?? user?.metadata.lastSignInTime;
  }

  @override
  Future<AccountUser> signInWithEmail({required String email, required String password}) => _guard(
    () async {
      final cred = await _auth.signInWithEmailAndPassword(email: email.trim(), password: password);
      _lastAuthAt = DateTime.now();
      await _linkPending(cred.user!);
      return _toAccount(_auth.currentUser ?? cred.user)!;
    },
  );

  @override
  Future<AccountUser> signUpWithEmail({
    required String email,
    required String password,
    String? displayName,
  }) => _guard(() async {
    final cred = await _auth.createUserWithEmailAndPassword(
      email: email.trim(),
      password: password,
    );
    _lastAuthAt = DateTime.now();
    final user = cred.user!;
    final name = displayName?.trim();
    if (name != null && name.isNotEmpty) await user.updateDisplayName(name);
    // Backup isn't blocked while unverified, so a failed send is no reason
    // to fail the sign-up; the account screen offers "Resend".
    try {
      await user.sendEmailVerification();
    } on FirebaseException catch (e) {
      debugPrint('Verification email not sent: ${e.code}');
    }
    return _toAccount(_auth.currentUser ?? user)!.copyWith(displayName: name);
  });

  @override
  Future<void> sendPasswordReset(String email) =>
      _guard(() => _auth.sendPasswordResetEmail(email: email.trim()));

  @override
  Future<AccountUser> signInWithGoogle() => _guard(() async {
    final credential = await _googleCredential();
    try {
      final cred = await _auth.signInWithCredential(credential);
      _lastAuthAt = DateTime.now();
      return _toAccount(cred.user)!;
    } on FirebaseAuthException catch (e) {
      if (e.code == 'account-exists-with-different-credential') {
        _pendingCredential = e.credential ?? credential;
        _pendingEmail = e.email;
      }
      rethrow;
    }
  });

  @override
  Future<AccountUser> signInWithApple() => _guard(() async {
    try {
      final cred = await _auth.signInWithProvider(_appleProvider());
      _lastAuthAt = DateTime.now();
      _keepAppleCode(cred);
      return _toAccount(_auth.currentUser ?? cred.user)!;
    } on FirebaseAuthException catch (e) {
      if (e.code == 'account-exists-with-different-credential' && e.credential != null) {
        _pendingCredential = e.credential;
        _pendingEmail = e.email;
      }
      rethrow;
    }
  });

  @override
  Future<void> sendEmailVerification() => _guard(() async {
    await _requireUser().sendEmailVerification();
  });

  @override
  Future<void> updateDisplayName(String? name) => _guard(() async {
    final trimmed = name?.trim();
    // userChanges() hears it, so the controller's user has the new name.
    await _requireUser().updateDisplayName(trimmed == null || trimmed.isEmpty ? null : trimmed);
  });

  @override
  Future<AccountUser?> reloadUser() => _guard(() async {
    await _auth.currentUser?.reload();
    return _toAccount(_auth.currentUser);
  });

  @override
  Future<void> verifyBeforeUpdateEmail(String newEmail) => _guard(() async {
    await _requireUser().verifyBeforeUpdateEmail(newEmail.trim());
  });

  @override
  Future<void> updatePassword(String newPassword) => _guard(() async {
    await _requireUser().updatePassword(newPassword);
  });

  @override
  Future<void> reauthenticateWithPassword(String password) => _guard(() async {
    final user = _requireUser();
    final email = user.email;
    if (email == null) throw const AuthFailure(AuthErrorCode.userMismatch);
    await user.reauthenticateWithCredential(
      EmailAuthProvider.credential(email: email, password: password),
    );
    _lastAuthAt = DateTime.now();
  });

  @override
  Future<void> reauthenticateWithGoogle() => _guard(() async {
    final user = _requireUser();
    await user.reauthenticateWithCredential(await _googleCredential());
    _lastAuthAt = DateTime.now();
  });

  @override
  Future<void> reauthenticateWithApple() => _guard(() async {
    final user = _requireUser();
    final cred = await user.reauthenticateWithProvider(_appleProvider());
    _lastAuthAt = DateTime.now();
    _keepAppleCode(cred);
  });

  @override
  Future<String?> idToken() => _guard(() async => _auth.currentUser?.getIdToken());

  @override
  Future<void> signOut() => _guard(() async {
    _clearPending();
    _lastAuthAt = null;
    _appleCode = null;
    await _auth.signOut();
    // So the next "Continue with Google" shows the account chooser
    // instead of silently picking the same account.
    await _quietly(() => _googleReady == null ? Future.value() : _google.signOut());
  });

  @override
  Future<void> deleteAccount() => _guard(() async {
    final user = _requireUser();
    final account = _toAccount(user)!;
    final usedGoogle = account.usesGoogle;
    if (account.usesApple && _appleRevocation) {
      // Apple asks apps to revoke the user's Apple tokens when the account
      // is deleted (App Store guideline 5.1.1(v)). That takes a code from an
      // Apple sign-in in the last few minutes; without one, ask again.
      final code = _takeAppleCode();
      if (code == null) {
        throw const AuthFailure(AuthErrorCode.requiresRecentLogin, detail: 'apple code');
      }
      await _quietly(() => _auth.revokeTokenWithAuthorizationCode(code));
    }
    await user.delete();
    _clearPending();
    _lastAuthAt = null;
    // Also revoke the app's Google grant, so nothing of the account stays.
    if (usedGoogle) {
      await _quietly(() async {
        await _ensureGoogle();
        await _google.disconnect();
      });
    }
  });

  // ---- helpers --------------------------------------------------------------

  Future<void> _ensureGoogle() => _googleReady ??= _google.initialize().catchError((Object e) {
    _googleReady = null; // let a later tap try again
    throw e;
  });

  Future<AuthCredential> _googleCredential() async {
    await _ensureGoogle();
    if (!_google.supportsAuthenticate()) {
      throw const AuthFailure(AuthErrorCode.googleUnavailable, detail: 'authenticate unsupported');
    }
    final account = await _google.authenticate();
    final idToken = account.authentication.idToken;
    if (idToken == null) {
      throw const AuthFailure(AuthErrorCode.googleUnavailable, detail: 'no id token');
    }
    return GoogleAuthProvider.credential(idToken: idToken);
  }

  /// Apple's sheet asks for the name and email; the lifter can hide both
  /// (Apple then relays email through a private address).
  static AppleAuthProvider _appleProvider() => AppleAuthProvider()
    ..addScope('email')
    ..addScope('name');

  void _keepAppleCode(UserCredential cred) {
    final code = cred.additionalUserInfo?.authorizationCode;
    if (code == null) return;
    _appleCode = code;
    _appleCodeAt = DateTime.now();
  }

  /// The last Apple code if it is still fresh; each one works once.
  String? _takeAppleCode() {
    final code = _appleCode;
    final at = _appleCodeAt;
    _appleCode = null;
    if (code == null || at == null) return null;
    return DateTime.now().difference(at) < _appleCodeLifetime ? code : null;
  }

  Future<void> _linkPending(User user) async {
    final pending = _pendingCredential;
    final email = _pendingEmail;
    _clearPending();
    if (pending == null) return;
    if (email != null && email.toLowerCase() != user.email?.toLowerCase()) return;
    try {
      await user.linkWithCredential(pending);
    } on FirebaseAuthException catch (e) {
      // Signing in worked; a failed link only means Google or Apple isn't
      // added yet.
      debugPrint('${pending.providerId} not linked: ${e.code}');
    }
  }

  void _clearPending() {
    _pendingCredential = null;
    _pendingEmail = null;
  }

  User _requireUser() =>
      _auth.currentUser ??
      (throw const AuthFailure(AuthErrorCode.sessionExpired, detail: 'no user'));

  static Future<void> _quietly(Future<void> Function() op) async {
    try {
      await op();
    } catch (e) {
      debugPrint('Ignored: $e');
    }
  }

  /// Runs [op] and turns every provider exception into an [AuthFailure].
  static Future<T> _guard<T>(Future<T> Function() op) async {
    try {
      return await op();
    } on AuthFailure {
      rethrow;
    } on FirebaseAuthException catch (e) {
      throw AuthFailure(codeForFirebase(e.code), email: e.email, detail: e.code);
    } on FirebaseException catch (e) {
      throw AuthFailure(codeForFirebase(e.code), detail: '${e.plugin}/${e.code}');
    } on GoogleSignInException catch (e) {
      throw AuthFailure(codeForGoogle(e.code), detail: 'google/${e.code.name}');
    } on PlatformException catch (e) {
      throw AuthFailure(codeForFirebase(e.code), detail: 'platform/${e.code}');
    } catch (e) {
      throw AuthFailure(AuthErrorCode.unknown, detail: '$e');
    }
  }

  static AccountUser? _toAccount(User? user) {
    if (user == null) return null;
    return AccountUser(
      uid: user.uid,
      email: user.email,
      displayName: user.displayName,
      emailVerified: user.emailVerified,
      providers: {for (final info in user.providerData) providerFor(info.providerId)},
    );
  }

  @visibleForTesting
  static SignInProvider providerFor(String providerId) => switch (providerId) {
    'password' => SignInProvider.password,
    'google.com' => SignInProvider.google,
    'apple.com' => SignInProvider.apple,
    _ => SignInProvider.other,
  };

  /// Firebase Auth (and Firestore) error codes, which arrive kebab-case from
  /// the plugin and occasionally as upper snake case from the REST layer
  /// (`INVALID_LOGIN_CREDENTIALS`).
  @visibleForTesting
  static AuthErrorCode codeForFirebase(String code) =>
      switch (code.toLowerCase().replaceAll('_', '-')) {
        'invalid-credential' ||
        'invalid-login-credentials' ||
        'wrong-password' ||
        'user-not-found' ||
        'missing-password' => AuthErrorCode.invalidCredentials,
        'email-already-in-use' => AuthErrorCode.emailInUse,
        'invalid-email' || 'missing-email' => AuthErrorCode.invalidEmail,
        'weak-password' || 'password-does-not-meet-requirements' => AuthErrorCode.weakPassword,
        'user-disabled' => AuthErrorCode.userDisabled,
        'too-many-requests' || 'quota-exceeded' => AuthErrorCode.tooManyRequests,
        'network-request-failed' ||
        'network-error' ||
        'unavailable' ||
        'deadline-exceeded' => AuthErrorCode.network,
        'requires-recent-login' => AuthErrorCode.requiresRecentLogin,
        'account-exists-with-different-credential' =>
          AuthErrorCode.accountExistsWithDifferentCredential,
        'credential-already-in-use' || 'provider-already-linked' => AuthErrorCode.credentialInUse,
        'user-mismatch' => AuthErrorCode.userMismatch,
        'operation-not-allowed' || 'admin-restricted-operation' => AuthErrorCode.notAllowed,
        'user-token-expired' ||
        'invalid-user-token' ||
        'no-current-user' => AuthErrorCode.sessionExpired,
        'no-app' || 'not-initialized' => AuthErrorCode.cloudUnavailable,
        // Apple's sheet (ASAuthorizationError, as the iOS plugin names them).
        'canceled' || 'web-context-cancelled' => AuthErrorCode.cancelled,
        'failed' || 'invalid-response' || 'not-handled' || 'unsupported-platform' =>
          AuthErrorCode.appleUnavailable,
        _ => AuthErrorCode.unknown,
      };

  @visibleForTesting
  static AuthErrorCode codeForGoogle(GoogleSignInExceptionCode code) => switch (code) {
    GoogleSignInExceptionCode.canceled ||
    GoogleSignInExceptionCode.interrupted => AuthErrorCode.cancelled,
    GoogleSignInExceptionCode.clientConfigurationError ||
    GoogleSignInExceptionCode.providerConfigurationError ||
    GoogleSignInExceptionCode.uiUnavailable => AuthErrorCode.googleUnavailable,
    GoogleSignInExceptionCode.userMismatch => AuthErrorCode.userMismatch,
    GoogleSignInExceptionCode.unknownError => AuthErrorCode.unknown,
  };
}
