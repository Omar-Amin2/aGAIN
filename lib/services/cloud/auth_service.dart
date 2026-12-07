import 'package:flutter/foundation.dart';
import '../../l10n/l10n.dart';

/// How an account can sign in. Only the providers the app offers are named;
/// anything else Firebase reports (phone, say) is [other]. Apple is offered
/// on iOS only, once it is switched on (`SignInConfig`).
enum SignInProvider { password, google, apple, other }

/// The signed-in Firebase user, reduced to what the app needs.
///
/// The account is optional: it only turns on backup and sync. Nothing in the
/// app depends on it being present, so this is never required to log a set.
@immutable
class AccountUser {
  const AccountUser({
    required this.uid,
    this.email,
    this.displayName,
    this.emailVerified = false,
    this.providers = const {},
  });

  final String uid;
  final String? email;
  final String? displayName;
  final bool emailVerified;
  final Set<SignInProvider> providers;

  bool get usesPassword => providers.contains(SignInProvider.password);
  bool get usesGoogle => providers.contains(SignInProvider.google);
  bool get usesApple => providers.contains(SignInProvider.apple);

  /// Name to show: the display name, else the email, else a neutral label.
  String get label {
    final name = displayName?.trim();
    if (name != null && name.isNotEmpty) return name;
    return email ?? tr('Your account');
  }

  AccountUser copyWith({
    String? displayName,
    bool? emailVerified,
    Set<SignInProvider>? providers,
  }) => AccountUser(
    uid: uid,
    email: email,
    displayName: displayName ?? this.displayName,
    emailVerified: emailVerified ?? this.emailVerified,
    providers: providers ?? this.providers,
  );

  @override
  bool operator ==(Object other) =>
      other is AccountUser &&
      other.uid == uid &&
      other.email == email &&
      other.displayName == displayName &&
      other.emailVerified == emailVerified &&
      setEquals(other.providers, providers);

  @override
  int get hashCode =>
      Object.hash(uid, email, displayName, emailVerified, Object.hashAllUnordered(providers));

  @override
  String toString() => 'AccountUser($uid, $email)';
}

/// Why an account action failed, independent of Firebase's string codes.
/// [AccountController.messageFor] turns each one into friendly text.
enum AuthErrorCode {
  /// Wrong password or no such account. With email enumeration protection
  /// on, Firebase can't tell the two apart, and neither do we.
  invalidCredentials,
  emailInUse,
  invalidEmail,
  weakPassword,
  userDisabled,
  tooManyRequests,
  network,

  /// The action needs a fresh sign-in (account deletion, for one).
  requiresRecentLogin,

  /// A Google sign-in for an email that already has a password account.
  /// The Google credential is kept and linked after the password sign-in.
  accountExistsWithDifferentCredential,

  /// The Google account is already linked to a different account.
  credentialInUse,

  /// Re-authentication picked a different account than the signed-in one.
  userMismatch,

  /// The sign-in method is turned off in the Firebase console.
  notAllowed,

  /// Google sign-in can't run here (no Play services, misconfigured client).
  googleUnavailable,

  /// Sign in with Apple can't run here (no Apple ID on the device, or the
  /// capability isn't set up in this build).
  appleUnavailable,

  /// The stored sign-in is no longer valid (revoked, deleted elsewhere).
  sessionExpired,

  /// Firebase didn't start on this launch; the app is running offline-only.
  cloudUnavailable,

  /// The user closed the Google sheet. Not an error worth showing.
  cancelled,
  unknown,
}

class AuthFailure implements Exception {
  const AuthFailure(this.code, {this.email, this.detail});

  final AuthErrorCode code;

  /// The email involved, when the provider reports one (used for linking).
  final String? email;

  /// The provider's own code or message, for logs only (never shown).
  final String? detail;

  @override
  String toString() => 'AuthFailure(${code.name}${detail == null ? '' : ': $detail'})';
}

/// The optional account (guest-first: the app works fully without one).
///
/// [FirebaseAuthService] is the real one; [FakeAuthService] backs tests and
/// any build without Firebase. Every method throws [AuthFailure] and nothing
/// else, so callers have one error type to handle.
abstract class AuthService {
  /// The signed-in user, or null for a guest.
  AccountUser? get currentUser;

  /// Emits the current user on listen, then every sign-in, sign-out and
  /// profile change (name, verification).
  Stream<AccountUser?> get userChanges;

  /// When this install last proved the user's identity (sign-in, sign-up or
  /// re-authentication). Firebase refuses sensitive actions such as account
  /// deletion when this is more than about five minutes ago.
  DateTime? get lastAuthenticatedAt;

  Future<AccountUser> signInWithEmail({required String email, required String password});

  /// Creates the account, sets [displayName] if given, and sends a
  /// verification email (best effort; backup isn't blocked while unverified).
  Future<AccountUser> signUpWithEmail({
    required String email,
    required String password,
    String? displayName,
  });

  /// Sends a reset link. Succeeds for unknown emails too, so the screen can't
  /// be used to find out who has an account.
  Future<void> sendPasswordReset(String email);

  /// Throws [AuthFailure] with [AuthErrorCode.cancelled] if the user closes
  /// the Google sheet.
  Future<AccountUser> signInWithGoogle();

  /// Sign in with Apple (iOS; App Store guideline 4.8 asks for it next to
  /// Google). Throws [AuthErrorCode.cancelled] if the user closes Apple's
  /// sheet. An email that already has a password account fails with
  /// [AuthErrorCode.accountExistsWithDifferentCredential], and Apple is
  /// linked after the password sign-in, as Google is.
  Future<AccountUser> signInWithApple();

  Future<void> sendEmailVerification();

  /// Saves [name] as the signed-in account's name (null or blank removes
  /// it), so it comes back on another phone (owner, 21 Oct: the name
  /// follows the account; `AccountName`).
  Future<void> updateDisplayName(String? name);

  /// Refreshes the user from the server (e.g. after verifying the email).
  Future<AccountUser?> reloadUser();

  /// Sends a confirmation link to [newEmail]; Firebase switches the account
  /// email once that link is opened. Throws [AuthErrorCode.requiresRecentLogin]
  /// if the last sign-in is stale.
  Future<void> verifyBeforeUpdateEmail(String newEmail);

  /// Updates the signed-in password. Throws [AuthErrorCode.requiresRecentLogin]
  /// if the last sign-in is stale.
  Future<void> updatePassword(String newPassword);

  Future<void> reauthenticateWithPassword(String password);
  Future<void> reauthenticateWithGoogle();
  Future<void> reauthenticateWithApple();

  Future<void> signOut();

  /// The signed-in user's Firebase ID token, which the app's own server
  /// checks (Connect an AI app's pairing code, `McpPairing`); null for a
  /// guest.
  Future<String?> idToken();

  /// Deletes the signed-in account. Throws [AuthErrorCode.requiresRecentLogin]
  /// when the last sign-in is too old; re-authenticate, then call again.
  /// An account that signs in with Apple has its Apple tokens revoked first
  /// (App Store guideline 5.1.1(v)), which needs an Apple sign-in from the
  /// last few minutes: without one this asks for re-authentication too.
  /// Cloud data is erased separately, before this ([CloudDataEraser]).
  Future<void> deleteAccount();
}
