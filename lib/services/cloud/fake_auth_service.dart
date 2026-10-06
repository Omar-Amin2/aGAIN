import 'dart:async';

import 'auth_service.dart';
import 'cloud_data_eraser.dart';

/// One account held by [FakeAuthService].
class FakeAccount {
  FakeAccount({
    required this.uid,
    required this.email,
    this.password,
    this.displayName,
    this.emailVerified = false,
    Set<SignInProvider>? providers,
  }) : providers = providers ?? {if (password != null) SignInProvider.password};

  final String uid;
  final String email;
  String? password;
  String? displayName;
  bool emailVerified;
  final Set<SignInProvider> providers;

  AccountUser toUser() => AccountUser(
    uid: uid,
    email: email,
    displayName: displayName,
    emailVerified: emailVerified,
    providers: Set.unmodifiable(providers),
  );
}

/// In-memory [AuthService] that behaves like Firebase Auth where the app
/// cares: email enumeration protection (wrong password and unknown email
/// look the same; resets succeed for unknown emails), the 6-character
/// server minimum, Google linking, and recent-login checks for deletion.
///
/// For tests and for any build without Firebase. Failures can be injected
/// with [failNext], and [hold] keeps calls pending to test busy states.
class FakeAuthService implements AuthService {
  FakeAuthService({DateTime Function()? clock}) : _now = clock ?? DateTime.now;

  final DateTime Function() _now;
  final _accounts = <String, FakeAccount>{};
  final _changes = StreamController<AccountUser?>.broadcast();
  var _nextUid = 1;

  FakeAccount? _current;
  DateTime? _lastAuthAt;
  String? _pendingGoogleEmail;

  /// What the Google sheet returns: an email, or null if the user cancels.
  String? googleEmail;

  /// Name Google reports for a new Google account.
  String? googleName;

  /// Account deletion fails with [AuthErrorCode.requiresRecentLogin] until
  /// the next sign-in or re-authentication.
  bool deleteNeedsRecentLogin = false;

  /// Firebase's email enumeration protection (on by default). Off, a reset
  /// for an unknown email fails with "user-not-found", like Firebase.
  bool enumerationProtection = true;

  /// When set, account deletion waits for it after the account is gone and
  /// before returning (Google's `disconnect()` on the network).
  Completer<void>? afterDelete;

  /// Called the moment an account is deleted (to check the order of steps).
  void Function()? onDeleted;

  /// Every call, by method name, for assertions.
  final calls = <String>[];
  final resetEmailsSent = <String>[];
  final verificationEmailsSent = <String>[];

  AuthFailure? _failure;
  Completer<void>? _hold;

  /// The next call (of any kind) throws [code].
  void failNext(AuthErrorCode code) => _failure = AuthFailure(code);

  /// Calls wait until the returned completer completes.
  Completer<void> hold() => _hold = Completer<void>();

  FakeAccount addAccount({
    required String email,
    String? password,
    String? displayName,
    bool emailVerified = false,
    Set<SignInProvider>? providers,
  }) => _accounts[email.toLowerCase()] = FakeAccount(
    uid: 'uid-${_nextUid++}',
    email: email,
    password: password,
    displayName: displayName,
    emailVerified: emailVerified,
    providers: providers,
  );

  FakeAccount? accountFor(String email) => _accounts[email.trim().toLowerCase()];

  /// Signs [email] in without a UI, e.g. to start a test signed in.
  void signInAs(String email, {DateTime? at}) {
    _current = accountFor(email)!;
    _lastAuthAt = at ?? _now();
    _emit();
  }

  @override
  AccountUser? get currentUser => _current?.toUser();

  @override
  Stream<AccountUser?> get userChanges => Stream.multi((c) {
    c.add(currentUser);
    final sub = _changes.stream.listen(c.add);
    c.onCancel = sub.cancel;
  });

  @override
  DateTime? get lastAuthenticatedAt => _lastAuthAt;

  @override
  Future<AccountUser> signInWithEmail({required String email, required String password}) =>
      _call('signInWithEmail', () {
        if (!_validEmail(email)) throw const AuthFailure(AuthErrorCode.invalidEmail);
        final account = accountFor(email);
        if (account == null || account.password == null || account.password != password) {
          throw const AuthFailure(AuthErrorCode.invalidCredentials);
        }
        if (_pendingGoogleEmail?.toLowerCase() == account.email.toLowerCase()) {
          account.providers.add(SignInProvider.google);
        }
        _pendingGoogleEmail = null;
        return _start(account);
      });

  @override
  Future<AccountUser> signUpWithEmail({
    required String email,
    required String password,
    String? displayName,
  }) => _call('signUpWithEmail', () {
    if (!_validEmail(email)) throw const AuthFailure(AuthErrorCode.invalidEmail);
    if (password.length < 6) throw const AuthFailure(AuthErrorCode.weakPassword);
    if (accountFor(email) != null) throw const AuthFailure(AuthErrorCode.emailInUse);
    final name = displayName?.trim();
    final account = addAccount(
      email: email.trim(),
      password: password,
      displayName: name == null || name.isEmpty ? null : name,
    );
    verificationEmailsSent.add(account.email);
    return _start(account);
  });

  @override
  Future<void> sendPasswordReset(String email) => _call('sendPasswordReset', () {
    if (!_validEmail(email)) throw const AuthFailure(AuthErrorCode.invalidEmail);
    // Like Firebase with enumeration protection: no error for unknown emails.
    if (accountFor(email) != null) {
      resetEmailsSent.add(email.trim());
    } else if (!enumerationProtection) {
      throw const AuthFailure(AuthErrorCode.invalidCredentials, detail: 'user-not-found');
    }
  });

  @override
  Future<AccountUser> signInWithGoogle() => _call('signInWithGoogle', () {
    final email = _pickGoogle();
    var account = accountFor(email);
    if (account != null && !account.providers.contains(SignInProvider.google)) {
      // Firebase's "one account per email": a password account must sign
      // in with its password first, then Google gets linked to it.
      _pendingGoogleEmail = account.email;
      throw AuthFailure(AuthErrorCode.accountExistsWithDifferentCredential, email: account.email);
    }
    account ??= addAccount(
      email: email,
      displayName: googleName,
      emailVerified: true,
      providers: {SignInProvider.google},
    );
    return _start(account);
  });

  @override
  Future<void> sendEmailVerification() => _call('sendEmailVerification', () {
    verificationEmailsSent.add(_requireUser().email);
  });

  @override
  Future<AccountUser?> reloadUser() => _call('reloadUser', () {
    _emit();
    return currentUser;
  });

  @override
  Future<void> reauthenticateWithPassword(String password) =>
      _call('reauthenticateWithPassword', () {
        final account = _requireUser();
        if (account.password == null || account.password != password) {
          throw const AuthFailure(AuthErrorCode.invalidCredentials);
        }
        _proved();
      });

  @override
  Future<void> reauthenticateWithGoogle() => _call('reauthenticateWithGoogle', () {
    final account = _requireUser();
    final email = _pickGoogle();
    if (email.toLowerCase() != account.email.toLowerCase()) {
      throw const AuthFailure(AuthErrorCode.userMismatch);
    }
    _proved();
  });

  @override
  Future<void> signOut() => _call('signOut', () {
    _current = null;
    _lastAuthAt = null;
    _pendingGoogleEmail = null;
    _emit();
  });

  @override
  Future<void> deleteAccount() async {
    await _call('deleteAccount', () {
      final account = _requireUser();
      if (deleteNeedsRecentLogin) throw const AuthFailure(AuthErrorCode.requiresRecentLogin);
      _accounts.remove(account.email.toLowerCase());
      _current = null;
      _lastAuthAt = null;
      onDeleted?.call();
      _emit();
    });
    await afterDelete?.future;
  }

  /// Simulates the user verifying their email in another app.
  void verifyEmail(String email) => accountFor(email)!.emailVerified = true;

  /// Mirrors Firebase deleting or disabling the account elsewhere.
  void expireSession() {
    _current = null;
    _emit();
  }

  void dispose() => _changes.close();

  // ---- helpers --------------------------------------------------------------

  Future<T> _call<T>(String name, T Function() op) async {
    calls.add(name);
    final hold = _hold;
    if (hold != null) {
      await hold.future;
      if (identical(_hold, hold)) _hold = null;
    }
    // Real calls never complete synchronously.
    await Future<void>.delayed(Duration.zero);
    final failure = _failure;
    if (failure != null) {
      _failure = null;
      throw failure;
    }
    return op();
  }

  String _pickGoogle() =>
      googleEmail ?? (throw const AuthFailure(AuthErrorCode.cancelled, detail: 'sheet closed'));

  FakeAccount _requireUser() =>
      _current ?? (throw const AuthFailure(AuthErrorCode.sessionExpired, detail: 'no user'));

  AccountUser _start(FakeAccount account) {
    _current = account;
    _proved();
    _emit();
    return account.toUser();
  }

  void _proved() {
    _lastAuthAt = _now();
    deleteNeedsRecentLogin = false;
  }

  void _emit() {
    if (!_changes.isClosed) _changes.add(currentUser);
  }

  static bool _validEmail(String email) =>
      RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(email.trim());
}

/// Records erasures instead of talking to Firestore.
class FakeCloudDataEraser implements CloudDataEraser {
  final erasedUids = <String>[];

  /// Documents "deleted" per call, reported through onProgress.
  int documents = 0;

  Object? _failure;
  void failNext(AuthErrorCode code) => _failure = AuthFailure(code);

  /// The next erase throws [error] as it is (a bug, not an [AuthFailure]).
  void throwNext(Object error) => _failure = error;

  @override
  Future<void> eraseUserData(String uid, {void Function(int deleted)? onProgress}) async {
    await Future<void>.delayed(Duration.zero);
    final failure = _failure;
    if (failure != null) {
      _failure = null;
      throw failure;
    }
    if (documents > 0) onProgress?.call(documents);
    erasedUids.add(uid);
  }
}
