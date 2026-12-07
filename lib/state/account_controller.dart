import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../cloud/cloud_bootstrap.dart';
import '../config/sign_in_config.dart';
import '../services/cloud/auth_service.dart';
import '../services/cloud/cloud_consent.dart';
import '../services/cloud/cloud_data_eraser.dart';
import '../services/cloud/photo_storage.dart';
import '../services/cloud/firebase_auth_service.dart';
import '../l10n/l10n.dart';

enum AccountStatus {
  /// Waiting for Firebase and the first auth event.
  starting,

  /// Firebase didn't start on this launch; everything else works offline.
  unavailable,

  /// A guest: the default, and fully supported.
  signedOut,
  signedIn,

  /// The sign-in ended without the user signing out: an expired or revoked
  /// token, or the account deleted or disabled elsewhere (money.md §3.3,
  /// §3.8). Backup pauses, everything stays on the phone (still bound to
  /// that account), and the screen asks to sign in again.
  needsReauth,
}

/// What the controller is doing right now (one thing at a time).
enum AccountTask {
  emailSignIn,
  emailSignUp,
  google,
  apple,
  passwordReset,
  verification,
  refresh,
  updateEmail,
  updatePassword,
  signOut,
  reauthenticate,
  delete,

  /// Turning backup off and erasing the cloud copy (consent withdrawn).
  withdraw,
}

enum ReauthMethod { password, google, apple }

enum CredentialUpdateResult {
  updated,
  needsReauth,
  failed,
}

enum DeleteResult {
  deleted,

  /// Re-authenticate with [AccountController.reauthMethod], then call
  /// [AccountController.deleteAccount] again.
  needsReauth,
  failed,
}

/// The optional account behind Settings → Back up & sync.
///
/// Guest-first: the app never waits for this, and a failure here never
/// touches local data. Errors become one friendly line in [error]; the
/// screen shows it as is.
///
/// Sync follows [backupEnabled]. The owner of the sync engine passes
/// [stopSync] (`engine.detach`), which runs before anything is erased, so a
/// sync in flight can't put documents back after the erase, and
/// [eraseLocalData] (`engine.detach(eraseLocal: true)`) for "Also erase
/// workouts from this phone".
class AccountController extends ChangeNotifier {
  AccountController({
    required AuthService auth,
    required Future<bool> Function() cloudReady,
    Future<bool> Function()? cloudRetry,
    required CloudDataEraser eraser,
    SharedPreferences? prefs,
    DateTime Function()? clock,
    Future<void> Function()? stopSync,
    Future<void> Function()? eraseLocalData,
    this.offersApple = false,
  }) : _auth = auth,
       _cloudReady = cloudReady,
       _cloudRetry = cloudRetry,
       _eraser = eraser,
       _prefs = prefs,
       _now = clock ?? DateTime.now,
       _stopSync = stopSync,
       _eraseLocalData = eraseLocalData;

  /// The real thing: Firebase Auth, with Firestore erasure for deletion.
  factory AccountController.firebase({
    required CloudBootstrap cloud,
    SharedPreferences? prefs,
    Future<void> Function()? stopSync,
    Future<void> Function()? eraseLocalData,
  }) => AccountController(
    auth: FirebaseAuthService(),
    cloudReady: () => cloud.ready,
    cloudRetry: cloud.retry,
    // Progress-photo backup's images go with the documents.
    eraser: FirestoreDataEraser(photoFiles: FirebasePhotoStorage()),
    prefs: prefs,
    stopSync: stopSync,
    eraseLocalData: eraseLocalData,
    offersApple: SignInConfig.offersApple(defaultTargetPlatform),
  );

  /// Whether this build offers Sign in with Apple here (iOS, with the
  /// build flag: [SignInConfig]). The screen shows its button only then,
  /// and an account that uses Apple re-authenticates with it.
  final bool offersApple;

  /// The account this phone's backup belongs to: set at sign-in, cleared
  /// only when the user signs out, deletes the account or turns backup off
  /// after a lost sign-in. While it is set, a sign-in that ends by itself is
  /// [AccountStatus.needsReauth], not a sign-out.
  static const kAccountUid = 'account.uid';

  /// That account's email and ways in (a comma list of [SignInProvider]
  /// names), kept with [kAccountUid] so a lost sign-in can say how the
  /// lifter signed in, and fill in a password account's email.
  static const kAccountEmail = 'account.email';
  static const kAccountProviders = 'account.providers';

  /// Consent was withdrawn for this uid but its cloud copy isn't erased yet.
  static const kCloudErasePending = 'account.cloudErasePending';

  /// The cloud copy of this uid was erased for deletion, but the account
  /// itself still exists.
  static const kDeletePending = 'account.deletePending';

  /// Firebase's server minimum is 6; we ask for 8 on new accounts.
  static const minPasswordLength = 8;

  /// Firebase wants a sign-in within about five minutes before deletion;
  /// ask again a little earlier so the delete doesn't fail half-way.
  static const recentLoginWindow = Duration(minutes: 4);

  /// Creating an account needs the tick first. Signing in doesn't: an
  /// account that backs up already carries the lifter's agreement, which
  /// the sync controller reads ([adoptConsent]); otherwise the signed-in
  /// view asks before anything uploads.
  static const consentRequiredMessage = 'To turn on backup, tick the box to agree first.';

  static const signOutEraseFailedMessage =
      "You're signed out, but the workouts on this phone couldn't be removed. "
      'Erase them from Settings › Backup & data if you want them gone.';

  static const localEraseFailedMessage =
      "Your account was deleted, but the workouts on this phone couldn't be removed. "
      'Try again from Settings › Backup & data › Erase all data on this phone.';

  final AuthService _auth;
  final Future<bool> Function() _cloudReady;
  final Future<bool> Function()? _cloudRetry;
  final CloudDataEraser _eraser;
  final DateTime Function() _now;
  final Future<void> Function()? _stopSync;
  final Future<void> Function()? _eraseLocalData;

  /// Awaited (for at most [beforeSignOutWait]) while the account is still
  /// signed in, just before [signOut] ends the session: what only the signed-in
  /// account may do, such as deleting this phone's push token document
  /// (PushRegistrar). A failure doesn't stop the sign-out.
  Future<void> Function()? beforeSignOut;
  static const beforeSignOutWait = Duration(seconds: 3);
  SharedPreferences? _prefs;
  CloudConsentStore? _consentStore;

  Future<void>? _started;
  StreamSubscription<AccountUser?>? _sub;
  bool _disposed = false;

  /// The account this phone's backup belongs to ([kAccountUid]).
  String? _accountUid;
  String? _accountEmail;
  Set<SignInProvider> _accountProviders = const {};

  /// The user is signing out or deleting: a null user is expected.
  bool _leaving = false;

  AccountStatus _status = AccountStatus.starting;
  AccountUser? _user;
  AccountTask? _busy;
  String? _error;
  AuthErrorCode? _errorCode;
  String? _linkEmail;
  String? _linkVia;
  CloudConsent? _consent;
  int _erased = 0;

  AccountStatus get status => _status;
  AccountUser? get user => _user;
  bool get isSignedIn => _status == AccountStatus.signedIn;
  bool get needsReauth => _status == AccountStatus.needsReauth;

  /// The account this phone's backup belongs to: the signed-in user, or the
  /// one to sign in again with ([AccountStatus.needsReauth]).
  String? get accountUid => _accountUid;

  /// That account's email and ways in, as last signed in ([kAccountEmail]).
  String? get accountEmail => _accountEmail;
  Set<SignInProvider> get accountProviders => _accountProviders;

  /// Consent was withdrawn, but the cloud copy isn't erased yet (the erase
  /// was interrupted); [finishCloudErase] finishes it.
  bool get cloudErasePending => _pendingFor(kCloudErasePending);

  /// The cloud copy is erased but the account wasn't deleted: finish with
  /// [deleteAccount], or keep the account with [keepAccount].
  bool get deletePending => _pendingFor(kDeletePending);

  /// Whether this phone may sync now. The merge's sync controller attaches
  /// and syncs only while this is true, and pauses otherwise.
  bool get backupEnabled => isSignedIn && hasConsent && !cloudErasePending && !deletePending;

  /// The signed-in user's ID token for the app's own server
  /// ([AuthService.idToken]); null for a guest.
  Future<String?> idToken() => _auth.idToken();

  AccountTask? get busy => _busy;
  bool get isBusy => _busy != null;

  /// Friendly text for the last failure, or null.
  String? get error => _error;
  AuthErrorCode? get errorCode => _errorCode;

  /// Set when Google was refused because the email has a password account:
  /// signing in with that password links Google to it.
  String? get linkEmail => _linkEmail;

  CloudConsent? get consent => _consent;
  bool get hasConsent => _consent?.isCurrent ?? false;

  /// This phone agreed to an older consent text ([CloudConsent.currentVersion]):
  /// backup pauses until the lifter agrees to the new one, here or on another
  /// phone of the account (the sync controller then adopts it).
  bool get consentOutdated => _consent != null && !_consent!.isCurrent;

  /// Cloud documents erased so far by a running [deleteAccount].
  int get erasedDocuments => _erased;

  /// Whether deletion and sign-out can also erase this phone's workouts:
  /// only when the owner of the sync engine passes `eraseLocalData`.
  /// Without it (a screen opened on its own) nothing offers it, so nothing
  /// claims to have done it.
  bool get canEraseLocalData => _eraseLocalData != null;

  /// How the signed-in user proves it's them before deletion. An account
  /// that uses Apple signs in with Apple again where Apple is offered: its
  /// Apple tokens are revoked at deletion, which needs a fresh Apple sign-in.
  ReauthMethod get reauthMethod {
    final u = _user;
    if (u != null && u.usesApple && offersApple) return ReauthMethod.apple;
    if (u != null && !u.usesPassword && u.usesGoogle) return ReauthMethod.google;
    if (u != null && !u.usesPassword && u.usesApple) return ReauthMethod.apple;
    return ReauthMethod.password;
  }

  /// Loads consent, waits for Firebase, then follows the signed-in user.
  /// Safe to call more than once.
  Future<void> start() => _started ??= _start();

  Future<void> _start({bool retrying = false}) async {
    final prefs = _prefs ??= await SharedPreferences.getInstance();
    _consentStore = CloudConsentStore(prefs);
    _consent = _consentStore!.read();
    _accountUid = prefs.getString(kAccountUid);
    _accountEmail = prefs.getString(kAccountEmail);
    final ways = (prefs.getString(kAccountProviders) ?? '').split(',');
    _accountProviders = {for (final p in SignInProvider.values) if (ways.contains(p.name)) p};
    bool ready;
    try {
      ready = await (retrying ? (_cloudRetry ?? _cloudReady) : _cloudReady)();
    } catch (_) {
      ready = false;
    }
    if (_disposed) return;
    if (!ready) {
      _status = AccountStatus.unavailable;
      _notify();
      return;
    }
    await _sub?.cancel();
    _sub = _auth.userChanges.listen(
      _onUser,
      onError: (Object e) {
        debugPrint('Account stream error: $e');
      },
    );
  }

  /// Tries Firebase again after [AccountStatus.unavailable].
  Future<void> retry() async {
    if (_status != AccountStatus.unavailable) return;
    _status = AccountStatus.starting;
    _notify();
    await (_started = _start(retrying: true));
  }

  void _onUser(AccountUser? user) {
    _user = user;
    if (user != null) {
      _status = AccountStatus.signedIn;
      _linkEmail = null;
      _linkVia = null;
      if (_accountUid != user.uid) {
        _accountUid = user.uid;
        unawaited(_prefs?.setString(kAccountUid, user.uid));
      }
      // Whenever they change, not only with the uid: Google linked to a
      // password account later is a new way in.
      final email = user.email;
      if (_accountEmail != email) {
        _accountEmail = email;
        unawaited(email == null ? _prefs?.remove(kAccountEmail) : _prefs?.setString(kAccountEmail, email));
      }
      if (!setEquals(_accountProviders, user.providers)) {
        _accountProviders = {...user.providers};
        unawaited(_prefs?.setString(kAccountProviders, [for (final p in _accountProviders) p.name].join(',')));
      }
    } else {
      // Signed out by the user, or never signed in: a guest. Otherwise the
      // sign-in ended by itself, and backup waits for it to come back.
      _status = _leaving || _accountUid == null
          ? AccountStatus.signedOut
          : AccountStatus.needsReauth;
    }
    _notify();
  }

  /// For the sync controller, when a sync is refused as unauthenticated or
  /// without access: checks the sign-in with Firebase. If it is gone
  /// (revoked, expired, the account deleted or disabled elsewhere), backup
  /// pauses with "Sign in again". Offline, nothing changes.
  Future<void> syncAccessDenied() async {
    if (!isSignedIn || _busy != null) return;
    try {
      final fresh = await _auth.reloadUser();
      if (fresh != null) {
        _onUser(fresh);
        return;
      }
    } on AuthFailure catch (f) {
      const gone = {
        AuthErrorCode.sessionExpired,
        AuthErrorCode.userDisabled,
        AuthErrorCode.invalidCredentials,
      };
      if (!gone.contains(f.code)) return;
    }
    _user = null;
    _status = AccountStatus.needsReauth;
    _notify();
  }

  /// After a lost sign-in: stop backing up to that account and keep using
  /// the phone as a guest. The workouts stay.
  Future<void> forgetAccount() async {
    if (_status != AccountStatus.needsReauth || _busy != null) return;
    _begin(AccountTask.signOut);
    try {
      await _stopSyncQuietly();
      await _forgetAccount();
      _status = AccountStatus.signedOut;
    } finally {
      _end();
    }
  }

  void clearError() {
    if (_error == null) return;
    _error = null;
    _errorCode = null;
    _notify();
  }

  // ---- consent --------------------------------------------------------------

  /// Records the user's agreement to cloud backup; [bodyData] adds height
  /// and body weight, [photos] progress-photo backup (null keeps it as it
  /// is). Keeps the original dates when nothing changed.
  ///
  /// [beforeAccountKnown]: ticked before the account's own agreement could
  /// be read (the sign-in form, or the signed-in view while that read is
  /// under way or failed). On a phone with no current agreement of its own,
  /// the body-data and photo choices then stand only for an account that
  /// has none: they are dated [CloudConsent.undecided], so any decision the
  /// account holds wins the merge ([reconcileConsent]). A switch left at
  /// its default off would otherwise withdraw body data for the whole
  /// account, and with it every check-in's weight (coach-4 I1).
  Future<void> recordConsent({required bool bodyData, bool? photos, bool beforeAccountKnown = false}) async {
    final now = _now();
    final old = _consent;
    final current = old != null && old.isCurrent ? old : null;
    final provisional = beforeAccountKnown && current == null;
    var next = CloudConsent(
      version: CloudConsent.currentVersion,
      cloudAt: current?.cloudAt ?? now,
      bodyDataAt: bodyData ? (current?.bodyDataAt ?? now) : null,
      photosAt: (photos ?? current?.includesPhotos ?? false) ? (current?.photosAt ?? now) : null,
      changedAt: provisional ? CloudConsent.undecided : now,
    );
    // Agreeing again after a withdrawal whose erase didn't finish: the user
    // wants the backup back, so the erase is no longer wanted.
    if (cloudErasePending) await _setPending(kCloudErasePending, null);
    if (old != null && next.sameTermsAs(old)) return;
    // A decision is never dated before the one it replaces (a clock moved
    // back), or another phone would take the older one for the newer.
    if (!provisional && old != null && !now.isAfter(old.changedAt)) {
      next = CloudConsent(
        version: next.version,
        cloudAt: next.cloudAt,
        bodyDataAt: next.bodyDataAt,
        photosAt: next.photosAt,
        changedAt: old.changedAt.add(const Duration(milliseconds: 1)),
      );
    }
    _consent = next;
    _notify();
    await _consentStore?.save(next);
  }

  /// Takes the account's agreement, given or changed on another phone of
  /// the account (money.md §3.9; read from `users/{uid}` by the sync
  /// controller, `reconcileConsent`). Nothing changes while this phone is
  /// erasing its cloud copy or deleting the account.
  Future<void> adoptConsent(CloudConsent consent) async {
    if (!consent.isCurrent || consent == _consent || !isSignedIn) return;
    if (cloudErasePending || deletePending || _busy == AccountTask.withdraw || _busy == AccountTask.delete) {
      return;
    }
    _consent = consent;
    _notify();
    await _consentStore?.save(consent);
  }

  /// Puts [previous] back as this phone's agreement, exactly (its dates
  /// too), in place of [replacing], which this phone recorded since: a
  /// change taken back because what it was for failed. Kept at its own date,
  /// it never outranks a decision made on another phone meanwhile, as a new
  /// one dated now would. Nothing changes when the agreement isn't
  /// [replacing] any more (another phone's was adopted, the lifter changed
  /// it), or while this phone erases its cloud copy or deletes the account.
  Future<void> restoreConsent(CloudConsent previous, {required CloudConsent replacing}) async {
    if (_consent != replacing || !previous.isCurrent) return;
    if (cloudErasePending || deletePending || _busy == AccountTask.withdraw || _busy == AccountTask.delete) {
      return;
    }
    _consent = previous;
    _notify();
    await _consentStore?.save(previous);
  }

  /// Backup was turned off on another phone of the account at [at] (its
  /// cloud copy erased there): this phone stops too and its agreement goes,
  /// unless the lifter agreed here after that. The workouts stay on the
  /// phone; agreeing again binds it to the account afresh and uploads them.
  Future<void> consentWithdrawnElsewhere(DateTime at) async {
    final c = _consent;
    if (c == null || c.decidedAt.isAfter(at)) return;
    await _consentStore?.clear();
    _consent = null;
    _notify();
    await _stopSyncQuietly();
  }

  /// Turns backup off and erases the cloud copy, keeping the sign-in
  /// (money.md §3.9: withdrawing consent stops sync and deletes the cloud
  /// data). The phone's workouts stay. Nothing uploads from the first step;
  /// if the erase can't finish (offline), [cloudErasePending] offers to
  /// finish it with [finishCloudErase].
  Future<bool> withdrawConsent() async {
    final user = _user;
    if (user == null || !isSignedIn || _busy != null) return false;
    _begin(AccountTask.withdraw);
    _erased = 0;
    try {
      await _consentStore?.clear();
      _consent = null;
      await _setPending(kCloudErasePending, user.uid);
      _notify();
      await _eraseCloudCopy(user.uid);
      return true;
    } on AuthFailure catch (f) {
      _failWithdraw(f.code, f.detail);
      return false;
    } catch (e) {
      _failWithdraw(AuthErrorCode.unknown, '$e');
      return false;
    } finally {
      _end();
    }
  }

  /// Finishes the erase of a withdrawal that couldn't finish.
  Future<bool> finishCloudErase() async {
    final user = _user;
    if (user == null || !cloudErasePending || _busy != null) return false;
    _begin(AccountTask.withdraw);
    _erased = 0;
    try {
      await _eraseCloudCopy(user.uid);
      return true;
    } on AuthFailure catch (f) {
      _failWithdraw(f.code, f.detail);
      return false;
    } catch (e) {
      _failWithdraw(AuthErrorCode.unknown, '$e');
      return false;
    } finally {
      _end();
    }
  }

  Future<void> _eraseCloudCopy(String uid) async {
    // Stop this phone's sync first, so nothing it sends lands after the erase.
    await _stopSync?.call();
    await _eraser.eraseUserData(uid, onProgress: _progress);
    // Then tell the account's other phones, which stop instead of filling
    // the erased copy again.
    await _eraser.recordWithdrawal(uid, _now());
    await _setPending(kCloudErasePending, null);
  }

  void _failWithdraw(AuthErrorCode code, String? detail) => _fail(
    code,
    detail: detail,
    message: tr('Backup is off, but the cloud copy isn\'t erased yet. {0}', [messageFor(code) ?? '']).trim(),
  );

  /// The separate body-data switch (off by default).
  Future<void> setBodyDataConsent(bool on) async {
    if (!hasConsent) return;
    await recordConsent(bodyData: on);
  }

  /// Progress-photo backup's switch (off by default; Pro). Turning it off
  /// is followed by `PhotoBackupController`, which deletes the copies.
  Future<void> setPhotoBackupConsent(bool on) async {
    if (!hasConsent) return;
    await recordConsent(bodyData: _consent?.includesBodyData ?? false, photos: on);
  }

  // ---- sign-in --------------------------------------------------------------

  /// Signing in needs no tick: an account that backs up already carries
  /// the agreement ([consentRequiredMessage]).
  Future<bool> signInWithEmail({required String email, required String password}) => _signIn(
    AccountTask.emailSignIn,
    () => _auth.signInWithEmail(email: email, password: password),
  );

  /// A new account has no agreement yet, so this one asks first.
  Future<bool> createAccount({required String email, required String password, String? name}) =>
      _signIn(
        AccountTask.emailSignUp,
        () => _auth.signUpWithEmail(email: email, password: password, displayName: name),
        needsConsent: true,
      );

  Future<bool> signInWithGoogle() => _signIn(AccountTask.google, _auth.signInWithGoogle);

  /// Sign in with Apple ([offersApple]).
  Future<bool> signInWithApple() => _signIn(AccountTask.apple, _auth.signInWithApple);

  Future<bool> _signIn(AccountTask task, Future<AccountUser> Function() op, {bool needsConsent = false}) {
    if (needsConsent && !hasConsent) {
      _fail(null, message: tr(consentRequiredMessage));
      return Future.value(false);
    }
    return _run(task, () async => _onUser(await op()));
  }

  /// Always reports success for a well-formed email, whether or not an
  /// account exists (so the screen can't reveal who has one).
  Future<bool> sendPasswordReset(String email) => _run(AccountTask.passwordReset, () async {
    try {
      await _auth.sendPasswordReset(email);
    } on AuthFailure catch (f) {
      // With email enumeration protection off, Firebase answers
      // "user-not-found". Saying so would reveal who has an account (and
      // "email and password don't match" makes no sense here), so it reads
      // like success.
      if (f.code != AuthErrorCode.invalidCredentials) rethrow;
    }
  });

  Future<bool> resendVerification() => _run(AccountTask.verification, _auth.sendEmailVerification);

  /// Picks up changes made elsewhere, such as a verified email.
  Future<bool> refreshUser() => _run(AccountTask.refresh, () async {
    final fresh = await _auth.reloadUser();
    if (fresh != null) _onUser(fresh);
  });

  /// Signs out. The workouts stay on the phone (roadmap U18), unless
  /// [eraseLocalData]: "Remove workouts from this phone", which the screen
  /// offers only once everything here is in the account (money.md §3.8).
  /// They go last, once the account is let go of; if that fails, the
  /// sign-out stands and [error] says the workouts are still here.
  /// Saves [name] to the signed-in account, quietly: the name stays on the
  /// phone either way, and a failure is tried again with the next change
  /// (`AccountName`). False when it didn't go up.
  Future<bool> saveName(String? name) async {
    if (_user == null) return false;
    try {
      await _auth.updateDisplayName(name);
      return true;
    } catch (e) {
      debugPrint('Name not saved to the account: $e');
      return false;
    }
  }

  Future<bool> signOut({bool eraseLocalData = false}) => _run(AccountTask.signOut, () async {
    _leaving = true;
    try {
      // Cancel the engine first, then let go of the account (money.md §3.10).
      await _stopSyncQuietly();
      final before = beforeSignOut;
      if (before != null) {
        try {
          await before().timeout(beforeSignOutWait);
        } catch (e) {
          debugPrint('Before sign-out: $e');
        }
      }
      await _auth.signOut();
      await _forgetAccount();
      _onUser(null);
    } finally {
      _leaving = false;
    }
    final eraseLocal = _eraseLocalData;
    if (eraseLocalData && eraseLocal != null) {
      try {
        await eraseLocal();
      } catch (e) {
        debugPrint('Local data not removed at sign-out: $e');
        _error = signOutEraseFailedMessage;
      }
    }
  });

  // ---- deletion -------------------------------------------------------------

  Future<bool> reauthenticateWithPassword(String password) =>
      _run(AccountTask.reauthenticate, () => _auth.reauthenticateWithPassword(password));

  Future<bool> reauthenticateWithGoogle() =>
      _run(AccountTask.reauthenticate, _auth.reauthenticateWithGoogle);

  Future<bool> reauthenticateWithApple() =>
      _run(AccountTask.reauthenticate, _auth.reauthenticateWithApple);

  Future<CredentialUpdateResult> changeEmail(String newEmail) =>
      _updateCredential(AccountTask.updateEmail, () => _auth.verifyBeforeUpdateEmail(newEmail));

  Future<CredentialUpdateResult> changePassword(String newPassword) =>
      _updateCredential(AccountTask.updatePassword, () => _auth.updatePassword(newPassword));

  Future<CredentialUpdateResult> _updateCredential(AccountTask task, Future<void> Function() op) async {
    if (_user == null || !isSignedIn || _busy != null) return CredentialUpdateResult.failed;
    if (!_recentlyAuthenticated) return CredentialUpdateResult.needsReauth;
    if (await _run(task, op)) return CredentialUpdateResult.updated;
    if (_errorCode == AuthErrorCode.requiresRecentLogin) {
      clearError();
      return CredentialUpdateResult.needsReauth;
    }
    return CredentialUpdateResult.failed;
  }

  /// Deletes the account (money.md §3.3), in an order that leaves nothing
  /// behind: this phone's sync stops first (so nothing it sends lands after
  /// the erase), then the cloud copy is erased, then the account. With
  /// [eraseLocalData], this phone's workouts go last, once the account is
  /// gone; otherwise they stay.
  ///
  /// Asks for re-authentication first when the last sign-in is old, so the
  /// cloud data isn't erased by an attempt that then can't finish. If the
  /// account can't be deleted after the erase, [deletePending] says so and
  /// the error says the backup is gone; trying again is safe.
  Future<DeleteResult> deleteAccount({bool eraseLocalData = false}) async {
    final user = _user;
    if (user == null || !isSignedIn || _busy != null) return DeleteResult.failed;
    if (!_recentlyAuthenticated) return DeleteResult.needsReauth;
    _begin(AccountTask.delete);
    _erased = 0;
    final consent = _consent;
    try {
      await _stopSync?.call();
      await _eraser.eraseUserData(user.uid, onProgress: _progress);
      await _setPending(kDeletePending, user.uid);
      // The account goes next. Its user stream turns null on the way, which
      // is no lost sign-in, and the consent goes with it.
      _leaving = true;
      _consent = null;
      await _auth.deleteAccount();
      await _consentStore?.clear();
      await _setPending(kDeletePending, null);
      await _forgetAccount();
      _onUser(null);
      final eraseLocal = _eraseLocalData;
      if (eraseLocalData && eraseLocal != null) {
        try {
          await eraseLocal();
        } catch (e) {
          debugPrint('Local data not erased: $e');
          _error = localEraseFailedMessage;
        }
      }
      return DeleteResult.deleted;
    } on AuthFailure catch (f) {
      _consent ??= consent;
      if (f.code == AuthErrorCode.requiresRecentLogin) return DeleteResult.needsReauth;
      _failDelete(f.code, f.detail);
      return DeleteResult.failed;
    } catch (e) {
      _consent ??= consent;
      _failDelete(AuthErrorCode.unknown, '$e');
      return DeleteResult.failed;
    } finally {
      _leaving = false;
      _end();
    }
  }

  /// After an erase whose account deletion didn't finish: keep the account.
  /// Backup turns back on, and the sync controller uploads everything on this
  /// phone again.
  Future<void> keepAccount() async {
    if (!deletePending) return;
    await _setPending(kDeletePending, null);
    _notify();
  }

  void _failDelete(AuthErrorCode code, String? detail) {
    final reason = messageFor(code) ?? '';
    _fail(
      code,
      detail: detail,
      message: deletePending
          ? tr('Your cloud backup was erased, but your account still exists. {0}', [reason]).trim()
          : tr('Your account wasn\'t deleted. {0}', [reason]).trim(),
    );
  }

  bool get _recentlyAuthenticated {
    final last = _auth.lastAuthenticatedAt;
    return last != null && _now().difference(last) < recentLoginWindow;
  }

  // ---- helpers --------------------------------------------------------------

  void _progress(int n) {
    _erased = n;
    _notify();
  }

  bool _pendingFor(String key) {
    final uid = _user?.uid;
    return uid != null && _prefs?.getString(key) == uid;
  }

  Future<void> _setPending(String key, String? uid) async {
    final prefs = _prefs;
    if (prefs == null) return;
    if (uid == null) {
      await prefs.remove(key);
    } else {
      await prefs.setString(key, uid);
    }
  }

  Future<void> _forgetAccount() async {
    _accountUid = null;
    _accountEmail = null;
    _accountProviders = const {};
    await _prefs?.remove(kAccountUid);
    await _prefs?.remove(kAccountEmail);
    await _prefs?.remove(kAccountProviders);
  }

  /// Sign-out goes ahead even if the engine can't be stopped: the database
  /// stays bound to the old account, and the next sign-in asks to merge or
  /// erase (money.md §3.8).
  Future<void> _stopSyncQuietly() async {
    try {
      await _stopSync?.call();
    } catch (e) {
      debugPrint('Sync not stopped: $e');
    }
  }

  void _begin(AccountTask task) {
    _busy = task;
    _error = null;
    _errorCode = null;
    _notify();
  }

  void _end() {
    _busy = null;
    _notify();
  }

  Future<bool> _run(AccountTask task, Future<void> Function() op) async {
    if (_busy != null) return false;
    if (_status == AccountStatus.unavailable || _status == AccountStatus.starting) {
      _fail(AuthErrorCode.cloudUnavailable);
      return false;
    }
    _busy = task;
    _error = null;
    _errorCode = null;
    _notify();
    try {
      await op();
      return true;
    } on AuthFailure catch (f) {
      if (f.code == AuthErrorCode.accountExistsWithDifferentCredential) {
        _linkEmail = f.email;
        _linkVia = task == AccountTask.apple ? tr('Apple') : tr('Google');
      }
      _fail(f.code, email: f.email, detail: f.detail);
      return false;
    } finally {
      _busy = null;
      _notify();
    }
  }

  void _fail(AuthErrorCode? code, {String? email, String? detail, String? message}) {
    _errorCode = code;
    _error = message ?? (code == null ? null : messageFor(code, email: email, via: _linkVia));
    // Setup problems are worth a log line; a wrong password is not.
    if (code == AuthErrorCode.unknown ||
        code == AuthErrorCode.googleUnavailable ||
        code == AuthErrorCode.appleUnavailable ||
        code == AuthErrorCode.notAllowed) {
      debugPrint('Account ${code!.name}: $detail');
    }
    _notify();
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _sub?.cancel();
    super.dispose();
  }

  /// One friendly sentence per failure; null means "show nothing" (the user
  /// closed the Google or Apple sheet themselves). [via] names the provider
  /// that gets linked ("Google" unless said).
  static String? messageFor(AuthErrorCode code, {String? email, String? via}) => switch (code) {
    AuthErrorCode.invalidCredentials =>
      tr('That email and password don\'t match. Check them, or reset your password.'),
    // The screen has switched to Sign in, the email and password kept.
    AuthErrorCode.emailInUse => tr('This email already has an account. Enter its password to sign in.'),
    AuthErrorCode.invalidEmail => tr('That email address doesn\'t look right.'),
    AuthErrorCode.weakPassword =>
      tr('Choose a longer password: at least {0} characters.', [minPasswordLength]),
    AuthErrorCode.userDisabled => tr('This account has been turned off. Contact support for help.'),
    AuthErrorCode.tooManyRequests => tr('Too many attempts. Wait a few minutes, then try again.'),
    AuthErrorCode.network => tr('No connection. Check your internet and try again.'),
    AuthErrorCode.requiresRecentLogin => tr('For your security, confirm it\'s you first.'),
    AuthErrorCode.accountExistsWithDifferentCredential =>
      tr('{0} already has an account with a password. Sign in with your password and {1} will be linked to it.', [email ?? tr('This email'), via ?? tr('Google')]),
    AuthErrorCode.credentialInUse => tr('That Google account is linked to a different account.'),
    AuthErrorCode.userMismatch => tr('That\'s a different account. Use the one you\'re signed in with.'),
    AuthErrorCode.notAllowed => tr('This way of signing in isn\'t available. Try another one.'),
    AuthErrorCode.googleUnavailable =>
      tr('Google sign-in isn\'t available on this device. Use email instead.'),
    AuthErrorCode.appleUnavailable =>
      tr('Sign in with Apple isn\'t available on this device. Use email instead.'),
    AuthErrorCode.sessionExpired => tr('Your sign-in has expired. Sign in again.'),
    AuthErrorCode.cloudUnavailable =>
      tr('Backup can\'t start right now. Your workouts are safe on this phone.'),
    AuthErrorCode.cancelled => null,
    AuthErrorCode.unknown => tr('Something went wrong. Try again.'),
  };
}
