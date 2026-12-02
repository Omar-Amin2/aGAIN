import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:workout_tracker/services/cloud/auth_service.dart';
import 'package:workout_tracker/services/cloud/cloud_consent.dart';
import 'package:workout_tracker/services/cloud/cloud_data_eraser.dart';
import 'package:workout_tracker/services/cloud/fake_auth_service.dart';
import 'package:workout_tracker/state/account_controller.dart';

void main() {
  late FakeAuthService auth;
  late FakeCloudDataEraser eraser;
  late SharedPreferences prefs;
  late DateTime now;
  late bool cloudReady;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
    now = DateTime(2026, 10, 6, 12);
    cloudReady = true;
    auth = FakeAuthService(clock: () => now);
    eraser = FakeCloudDataEraser();
  });

  tearDown(() => auth.dispose());

  /// What happened, in order: sync stopped, cloud erased, account deleted,
  /// local data erased.
  late List<String> steps;

  Future<AccountController> started({bool consent = true, bool offersApple = false}) async {
    steps = [];
    auth.onDeleted = () => steps.add('account deleted');
    final c = AccountController(
      auth: auth,
      cloudReady: () async => cloudReady,
      eraser: _Logged(eraser, steps),
      prefs: prefs,
      clock: () => now,
      stopSync: () async => steps.add('stop sync'),
      eraseLocalData: () async => steps.add('erase local'),
      offersApple: offersApple,
    );
    addTearDown(c.dispose);
    await c.start();
    await pumpEventQueue();
    if (consent) await c.recordConsent(bodyData: false);
    return c;
  }

  String? message(AuthErrorCode code, {String? email}) =>
      AccountController.messageFor(code, email: email);

  group('starting', () {
    test('a guest is signed out once the cloud is ready', () async {
      final c = await started(consent: false);
      expect(c.status, AccountStatus.signedOut);
      expect(c.user, isNull);
      expect(c.hasConsent, isFalse);
    });

    test('a stored sign-in comes back as signed in', () async {
      auth.addAccount(email: 'sam@example.com', password: 'secret123');
      auth.signInAs('sam@example.com');
      final c = await started();
      expect(c.status, AccountStatus.signedIn);
      expect(c.user!.email, 'sam@example.com');
    });

    test('without Firebase, the app stays offline and actions explain why', () async {
      cloudReady = false;
      final c = await started();
      expect(c.status, AccountStatus.unavailable);

      expect(await c.signInWithEmail(email: 'a@b.co', password: 'x'), isFalse);
      expect(c.error, message(AuthErrorCode.cloudUnavailable));
      expect(auth.calls, isEmpty, reason: 'nothing reaches the auth service');

      cloudReady = true;
      await c.retry();
      await pumpEventQueue();
      expect(c.status, AccountStatus.signedOut);
    });

    test('Try again starts Firebase again, not just the old answer', () async {
      cloudReady = false;
      var retried = 0;
      final c = AccountController(
        auth: auth,
        cloudReady: () async => cloudReady,
        cloudRetry: () async {
          retried++;
          return true;
        },
        eraser: eraser,
        prefs: prefs,
      );
      addTearDown(c.dispose);
      await c.start();
      expect(c.status, AccountStatus.unavailable);
      await c.retry();
      await pumpEventQueue();
      expect(retried, 1);
      expect(c.status, AccountStatus.signedOut);
    });
  });

  group('a sign-in that ends by itself (money.md §3.3)', () {
    Future<AccountController> signedIn() async {
      auth.addAccount(email: 'sam@example.com', password: 'secret123');
      auth.signInAs('sam@example.com');
      return started();
    }

    test('an account deleted or disabled elsewhere asks to sign in again, keeping everything', () async {
      final c = await signedIn();
      final uid = c.user!.uid;
      auth.expireSession();
      await pumpEventQueue();
      expect(c.status, AccountStatus.needsReauth);
      expect(c.accountUid, uid, reason: 'the backup still belongs to that account');
      expect(c.backupEnabled, isFalse, reason: 'sync pauses');
      expect(steps, isEmpty, reason: 'nothing stopped or erased: local data untouched');
      expect(c.hasConsent, isTrue);

      expect(await c.signInWithEmail(email: 'sam@example.com', password: 'secret123'), isTrue);
      expect(c.status, AccountStatus.signedIn);
      expect(c.backupEnabled, isTrue);
    });

    test('it survives a restart: the next launch still asks', () async {
      await signedIn();
      auth.expireSession();
      await pumpEventQueue();
      final next = await started();
      expect(next.status, AccountStatus.needsReauth);
    });

    test("the account's email and ways in are kept for it, a way linked later too", () async {
      auth.addAccount(email: 'sam@work.com', password: 'secret123');
      final c = await started();
      expect(await c.signInWithEmail(email: 'sam@work.com', password: 'secret123'), isTrue);
      expect(c.accountEmail, 'sam@work.com');
      expect(c.accountProviders, {SignInProvider.password});
      // Google linked to it later: the same uid, a new way in.
      auth.accountFor('sam@work.com')!.providers.add(SignInProvider.google);
      expect(await c.refreshUser(), isTrue);
      expect(c.accountProviders, {SignInProvider.password, SignInProvider.google});
      auth.expireSession();
      await pumpEventQueue();

      final next = await started();
      expect(next.status, AccountStatus.needsReauth);
      expect(next.accountEmail, 'sam@work.com');
      expect(next.accountProviders, {SignInProvider.password, SignInProvider.google});
      await next.forgetAccount();
      expect(next.accountEmail, isNull);
      expect(next.accountProviders, isEmpty);
      expect(prefs.getString(AccountController.kAccountEmail), isNull);
      expect(prefs.getString(AccountController.kAccountProviders), isNull);
    });

    test('a sync refused for access checks the sign-in; offline changes nothing', () async {
      final c = await signedIn();
      auth.failNext(AuthErrorCode.network);
      await c.syncAccessDenied();
      expect(c.status, AccountStatus.signedIn);

      auth.failNext(AuthErrorCode.sessionExpired);
      await c.syncAccessDenied();
      expect(c.status, AccountStatus.needsReauth);
    });

    test('"use without an account" stops backup and becomes a guest', () async {
      final c = await signedIn();
      auth.expireSession();
      await pumpEventQueue();
      await c.forgetAccount();
      expect(c.status, AccountStatus.signedOut);
      expect(c.accountUid, isNull);
      expect(prefs.getString(AccountController.kAccountUid), isNull);
      expect(steps, ['stop sync']);
    });

    test('signing out yourself is not a lost sign-in', () async {
      final c = await signedIn();
      expect(await c.signOut(), isTrue);
      expect(c.status, AccountStatus.signedOut);
      expect(c.accountUid, isNull);
      expect(steps, ['stop sync'], reason: 'the engine stops before the account goes');
      expect((await started()).status, AccountStatus.signedOut);
    });
  });

  group('consent', () {
    test('creating an account waits for the agreement; signing in to one does not', () async {
      final c = await started(consent: false);
      expect(await c.createAccount(email: 'new@example.com', password: 'secret123'), isFalse);
      expect(c.error, AccountController.consentRequiredMessage);
      expect(auth.calls, isEmpty);

      // An account that backs up already carries the agreement (the sync
      // controller reads it); until then backup stays off.
      auth.googleEmail = 'lee@gmail.com';
      expect(await c.signInWithGoogle(), isTrue);
      expect(c.isSignedIn, isTrue);
      expect(c.hasConsent, isFalse);
      expect(c.backupEnabled, isFalse);
    });

    test('body data is a separate choice, off by default, and dates are kept', () async {
      final c = await started(consent: false);
      await c.recordConsent(bodyData: false);
      final first = c.consent!;
      expect(first.version, CloudConsent.currentVersion);
      expect(first.cloudAt, now);
      expect(first.includesBodyData, isFalse);

      now = now.add(const Duration(days: 3));
      await c.setBodyDataConsent(true);
      expect(c.consent!.cloudAt, first.cloudAt, reason: 'the original agreement date stays');
      expect(c.consent!.bodyDataAt, now);

      // Stored for the next launch, in the shape the security rules accept.
      final stored = CloudConsentStore(prefs).read()!;
      expect(stored, c.consent);
      expect(stored.toFirestore(), {
        'cloudAt': first.cloudAt.millisecondsSinceEpoch,
        'bodyDataAt': now.millisecondsSinceEpoch,
        // No photosAt with photo backup off: the rules before it refuse the key.
        'version': CloudConsent.currentVersion,
        'changedAt': now.millisecondsSinceEpoch,
      });

      await c.setBodyDataConsent(false);
      expect(CloudConsentStore(prefs).read()!.bodyDataAt, isNull);
    });

    test('consent to an older text counts as none, and says it is outdated', () async {
      SharedPreferences.setMockInitialValues({
        'consent.version': CloudConsent.currentVersion - 1,
        'consent.cloudAt': now.millisecondsSinceEpoch,
      });
      prefs = await SharedPreferences.getInstance();
      final c = await started(consent: false);
      expect(c.consent, isNotNull);
      expect(c.hasConsent, isFalse);
      expect(c.consentOutdated, isTrue);
      await c.recordConsent(bodyData: false);
      expect(c.consentOutdated, isFalse);
      expect(c.consent!.cloudAt, now, reason: 'a new agreement, dated now');
    });

    test('every decision is dated, never before the one it replaces', () async {
      final c = await started(consent: false);
      await c.recordConsent(bodyData: false);
      expect(c.consent!.changedAt, now);
      // The same answer again changes nothing.
      now = now.add(const Duration(hours: 1));
      await c.recordConsent(bodyData: false);
      expect(c.consent!.changedAt, now.subtract(const Duration(hours: 1)));
      // The clock moved back: the switch still dates after the last decision.
      now = now.subtract(const Duration(days: 2));
      await c.setBodyDataConsent(true);
      expect(c.consent!.changedAt.isAfter(DateTime(2026, 10, 6, 12)), isTrue);
    });

    test("a tick before the account's agreement is known never outranks the account's decision (coach-4 I1)",
        () async {
      auth.addAccount(email: 'sam@example.com', password: 'secret123');
      auth.signInAs('sam@example.com');
      final c = await started(consent: false);
      await c.recordConsent(bodyData: false, beforeAccountKnown: true);
      expect(c.hasConsent, isTrue);
      expect(c.consent!.cloudAt, now);
      expect(c.consent!.changedAt, CloudConsent.undecided);

      final bodyOn = CloudConsent(
        version: CloudConsent.currentVersion,
        cloudAt: DateTime(2026, 9, 1),
        bodyDataAt: DateTime(2026, 9, 2),
        changedAt: DateTime(2026, 9, 2),
      );
      expect(reconcileConsent(c.consent, AccountConsent.given(bodyOn)),
          isA<AdoptConsent>().having((d) => d.consent, 'consent', bodyOn),
          reason: "the account's body data on wins");
      expect(reconcileConsent(c.consent, null), isA<KeepConsent>(),
          reason: 'an account with no agreement takes the box as ticked');
      expect(reconcileConsent(c.consent, AccountConsent.withdrawn(DateTime(2026, 9, 3))), isA<KeepConsent>(),
          reason: 'agreeing again after a withdrawal elsewhere still agrees');
      await c.consentWithdrawnElsewhere(DateTime(2026, 9, 3));
      expect(c.hasConsent, isTrue);

      // A phone with its own agreement decides as it always did.
      await c.adoptConsent(bodyOn);
      now = now.add(const Duration(hours: 1));
      await c.recordConsent(bodyData: false, beforeAccountKnown: true);
      expect(c.consent!.changedAt, now);
      expect(c.consent!.includesBodyData, isFalse);
    });

    test("another phone's agreement is taken; not while this phone erases or deletes", () async {
      auth.addAccount(email: 'sam@example.com', password: 'secret123');
      auth.signInAs('sam@example.com');
      final c = await started(consent: false);
      final fromB = CloudConsent(
        version: CloudConsent.currentVersion,
        cloudAt: DateTime(2026, 9, 1),
        bodyDataAt: DateTime(2026, 9, 2),
      );
      await c.adoptConsent(fromB);
      expect(c.consent, fromB);
      expect(c.backupEnabled, isTrue);
      expect(CloudConsentStore(prefs).read(), fromB, reason: 'kept for the next launch');

      // An older text is never taken.
      await c.adoptConsent(CloudConsent(version: CloudConsent.currentVersion - 1, cloudAt: DateTime(2026)));
      expect(c.consent, fromB);

      // Turning backup off here wins over an agreement read meanwhile.
      eraser.failNext(AuthErrorCode.network);
      await c.withdrawConsent();
      expect(c.cloudErasePending, isTrue);
      await c.adoptConsent(fromB);
      expect(c.hasConsent, isFalse);
    });

    test('backup turned off on another phone ends the agreement here, unless agreed since', () async {
      auth.addAccount(email: 'sam@example.com', password: 'secret123');
      auth.signInAs('sam@example.com');
      final c = await started();
      final agreedAt = c.consent!.changedAt;

      // A withdrawal from before this phone's agreement changes nothing.
      await c.consentWithdrawnElsewhere(agreedAt.subtract(const Duration(minutes: 1)));
      expect(c.hasConsent, isTrue);
      expect(steps, isEmpty);

      await c.consentWithdrawnElsewhere(agreedAt.add(const Duration(minutes: 1)));
      expect(c.hasConsent, isFalse);
      expect(c.backupEnabled, isFalse);
      expect(CloudConsentStore(prefs).read(), isNull);
      expect(steps, ['stop sync'], reason: "this phone's sync stops too");
      expect(c.isSignedIn, isTrue, reason: 'the sign-in and the workouts stay');
      expect(eraser.erasedUids, isEmpty, reason: 'the other phone erased the cloud copy');
    });
  });

  group('email', () {
    test('creating an account signs in, names it and sends a verification email', () async {
      final c = await started();
      expect(
        await c.createAccount(email: ' sam@example.com ', password: 'secret123', name: ' Sam '),
        isTrue,
      );
      expect(c.status, AccountStatus.signedIn);
      expect(c.user!.displayName, 'Sam');
      expect(c.user!.emailVerified, isFalse);
      expect(c.user!.usesPassword, isTrue);
      expect(auth.verificationEmailsSent, ['sam@example.com']);
      expect(c.error, isNull);
    });

    test('an email that already has an account says so', () async {
      auth.addAccount(email: 'sam@example.com', password: 'secret123');
      final c = await started();
      expect(await c.createAccount(email: 'sam@example.com', password: 'another123'), isFalse);
      expect(c.error, message(AuthErrorCode.emailInUse));
      expect(c.status, AccountStatus.signedOut);
    });

    test('a wrong password and an unknown email read the same', () async {
      auth.addAccount(email: 'sam@example.com', password: 'secret123');
      final c = await started();
      expect(await c.signInWithEmail(email: 'sam@example.com', password: 'nope'), isFalse);
      final wrongPassword = c.error;
      expect(await c.signInWithEmail(email: 'nobody@example.com', password: 'nope'), isFalse);
      expect(c.error, wrongPassword);
      expect(c.error, message(AuthErrorCode.invalidCredentials));
    });

    test('a network failure becomes one friendly line', () async {
      auth.addAccount(email: 'sam@example.com', password: 'secret123');
      final c = await started();
      auth.failNext(AuthErrorCode.network);
      expect(await c.signInWithEmail(email: 'sam@example.com', password: 'secret123'), isFalse);
      expect(c.error, message(AuthErrorCode.network));
      expect(c.errorCode, AuthErrorCode.network);

      // The next try clears it.
      expect(await c.signInWithEmail(email: 'sam@example.com', password: 'secret123'), isTrue);
      expect(c.error, isNull);
    });

    test('password reset still says nothing with enumeration protection off', () async {
      auth.enumerationProtection = false;
      final c = await started(consent: false);
      expect(await c.sendPasswordReset('nobody@example.com'), isTrue);
      expect(c.error, isNull);
    });

    test('password reset never reveals whether an account exists', () async {
      auth.addAccount(email: 'sam@example.com', password: 'secret123');
      final c = await started(consent: false);
      expect(await c.sendPasswordReset('sam@example.com'), isTrue);
      expect(await c.sendPasswordReset('nobody@example.com'), isTrue);
      expect(auth.resetEmailsSent, ['sam@example.com']);

      expect(await c.sendPasswordReset('not an email'), isFalse);
      expect(c.error, message(AuthErrorCode.invalidEmail));
    });

    test('verification: resend, then pick up the verified state', () async {
      final c = await started();
      await c.createAccount(email: 'sam@example.com', password: 'secret123');
      expect(await c.resendVerification(), isTrue);
      expect(auth.verificationEmailsSent, hasLength(2));

      auth.verifyEmail('sam@example.com');
      expect(await c.refreshUser(), isTrue);
      expect(c.user!.emailVerified, isTrue);
    });

    test('one action at a time: a second tap while busy is ignored', () async {
      auth.addAccount(email: 'sam@example.com', password: 'secret123');
      final c = await started();
      final gate = auth.hold();
      final first = c.signInWithEmail(email: 'sam@example.com', password: 'secret123');
      expect(c.busy, AccountTask.emailSignIn);
      expect(await c.signInWithGoogle(), isFalse);
      gate.complete();
      expect(await first, isTrue);
      expect(c.isBusy, isFalse);
      expect(auth.calls, ['signInWithEmail']);
    });
  });

  group('Google', () {
    test('a new Google account signs in', () async {
      auth
        ..googleEmail = 'lee@gmail.com'
        ..googleName = 'Lee';
      final c = await started();
      expect(await c.signInWithGoogle(), isTrue);
      expect(c.user!.label, 'Lee');
      expect(c.user!.usesGoogle, isTrue);
      expect(c.reauthMethod, ReauthMethod.google);
    });

    test('closing the Google sheet shows nothing', () async {
      final c = await started();
      expect(await c.signInWithGoogle(), isFalse);
      expect(c.error, isNull);
      expect(c.errorCode, AuthErrorCode.cancelled);
      expect(c.status, AccountStatus.signedOut);
    });

    test('Google for a password account asks for the password once, then links', () async {
      auth
        ..addAccount(email: 'sam@work.com', password: 'secret123')
        ..googleEmail = 'sam@work.com';
      final c = await started();
      expect(await c.signInWithGoogle(), isFalse);
      expect(c.errorCode, AuthErrorCode.accountExistsWithDifferentCredential);
      expect(c.linkEmail, 'sam@work.com');
      expect(c.error, contains('sam@work.com'));

      expect(await c.signInWithEmail(email: 'sam@work.com', password: 'secret123'), isTrue);
      expect(c.user!.usesGoogle, isTrue);
      expect(c.user!.usesPassword, isTrue);
      expect(c.linkEmail, isNull);

      // Google now signs straight in.
      await c.signOut();
      expect(await c.signInWithGoogle(), isTrue);
    });
  });

  group('sign out', () {
    test('returns to guest and keeps the consent on this phone', () async {
      auth.addAccount(email: 'sam@example.com', password: 'secret123');
      auth.signInAs('sam@example.com');
      final c = await started();
      expect(await c.signOut(), isTrue);
      expect(c.status, AccountStatus.signedOut);
      expect(c.user, isNull);
      expect(c.hasConsent, isTrue);
    });
  });

  group('delete account', () {
    Future<AccountController> signedIn({
      Duration signedInAgo = Duration.zero,
      Set<SignInProvider>? providers,
    }) async {
      auth.addAccount(
        email: 'sam@example.com',
        password: providers == null ? 'secret123' : null,
        providers: providers,
      );
      auth.signInAs('sam@example.com', at: now.subtract(signedInAgo));
      return started();
    }

    test('stops sync, erases the cloud copy, then the account, and withdraws consent', () async {
      final c = await signedIn();
      final uid = c.user!.uid;
      expect(await c.deleteAccount(), DeleteResult.deleted);
      expect(eraser.erasedUids, [uid]);
      expect(steps, ['stop sync', 'erase cloud', 'account deleted'], reason: 'local data is kept by default');
      expect(auth.accountFor('sam@example.com'), isNull);
      expect(c.status, AccountStatus.signedOut, reason: 'a deleted account is no lost sign-in');
      expect(c.accountUid, isNull);
      expect(c.consent, isNull);
      expect(CloudConsentStore(prefs).read(), isNull);
    });

    test('"also erase workouts from this phone" runs only once the account is gone', () async {
      final c = await signedIn();
      expect(await c.deleteAccount(eraseLocalData: true), DeleteResult.deleted);
      expect(steps, ['stop sync', 'erase cloud', 'account deleted', 'erase local']);

      auth
        ..addAccount(email: 'lee@example.com', password: 'secret123')
        ..signInAs('lee@example.com');
      final d = await started();
      auth.failNext(AuthErrorCode.network); // the erase works, the account delete doesn't
      expect(await d.deleteAccount(eraseLocalData: true), DeleteResult.failed);
      expect(steps, isNot(contains('erase local')), reason: 'the workouts stay while the account does');
    });

    test('with no sync engine wired in, a local erase is neither offered nor claimed', () async {
      auth
        ..addAccount(email: 'sam@example.com', password: 'secret123')
        ..signInAs('sam@example.com');
      final c = AccountController(
        auth: auth,
        cloudReady: () async => true,
        eraser: eraser,
        prefs: prefs,
        clock: () => now,
      );
      addTearDown(c.dispose);
      await c.start();
      await pumpEventQueue();
      await c.recordConsent(bodyData: false);
      expect(c.canEraseLocalData, isFalse);
      expect(await c.deleteAccount(eraseLocalData: true), DeleteResult.deleted);
      expect(c.error, isNull);
    });

    test('erased but not deleted: says so, pauses backup, and can finish or keep the account', () async {
      final c = await signedIn();
      final uid = c.user!.uid;
      auth.failNext(AuthErrorCode.network);
      expect(await c.deleteAccount(), DeleteResult.failed);
      expect(eraser.erasedUids, [uid]);
      expect(c.error, 'Your cloud backup was erased, but your account still exists. ${message(AuthErrorCode.network)}');
      expect(c.status, AccountStatus.signedIn);
      expect(c.deletePending, isTrue);
      expect(c.backupEnabled, isFalse, reason: 'nothing uploads into the erased account meanwhile');
      expect(c.hasConsent, isTrue);

      // The next launch remembers it.
      final again = await started();
      expect(again.deletePending, isTrue);

      // Keeping the account turns backup back on (everything uploads again).
      await again.keepAccount();
      expect(again.deletePending, isFalse);
      expect(again.backupEnabled, isTrue);

      // Or finishing: deleting again erases again (safe) and deletes.
      auth.failNext(AuthErrorCode.network);
      expect(await again.deleteAccount(), DeleteResult.failed);
      expect(await again.deleteAccount(), DeleteResult.deleted);
      expect(again.deletePending, isFalse);
      expect(prefs.getString(AccountController.kDeletePending), isNull);
    });

    test('an unexpected error during the erase is reported, never thrown', () async {
      final c = await signedIn();
      eraser.throwNext(StateError('bug'));
      expect(await c.deleteAccount(), DeleteResult.failed);
      expect(c.error, "Your account wasn't deleted. ${message(AuthErrorCode.unknown)}");
      expect(c.isBusy, isFalse, reason: 'the other account actions work again');
      expect(c.status, AccountStatus.signedIn);
    });

    test('an old sign-in re-authenticates before anything is erased', () async {
      final c = await signedIn(signedInAgo: const Duration(minutes: 10));
      expect(await c.deleteAccount(), DeleteResult.needsReauth);
      expect(eraser.erasedUids, isEmpty, reason: 'nothing erased by an attempt that cannot finish');
      expect(c.reauthMethod, ReauthMethod.password);

      expect(await c.reauthenticateWithPassword('wrong'), isFalse);
      expect(c.error, message(AuthErrorCode.invalidCredentials));
      expect(await c.deleteAccount(), DeleteResult.needsReauth);

      expect(await c.reauthenticateWithPassword('secret123'), isTrue);
      expect(await c.deleteAccount(), DeleteResult.deleted);
      expect(eraser.erasedUids, hasLength(1));
    });

    test('Google accounts confirm with Google, and only with the same account', () async {
      final c = await signedIn(
        signedInAgo: const Duration(hours: 2),
        providers: {SignInProvider.google},
      );
      expect(c.reauthMethod, ReauthMethod.google);
      expect(await c.deleteAccount(), DeleteResult.needsReauth);

      auth.googleEmail = 'someone.else@gmail.com';
      expect(await c.reauthenticateWithGoogle(), isFalse);
      expect(c.error, message(AuthErrorCode.userMismatch));

      auth.googleEmail = 'sam@example.com';
      expect(await c.reauthenticateWithGoogle(), isTrue);
      expect(await c.deleteAccount(), DeleteResult.deleted);
    });

    test(
      'Firebase asking for a recent login anyway is handled, and erasing again is safe',
      () async {
        final c = await signedIn();
        auth.deleteNeedsRecentLogin = true;
        expect(await c.deleteAccount(), DeleteResult.needsReauth);
        expect(c.status, AccountStatus.signedIn);

        expect(await c.reauthenticateWithPassword('secret123'), isTrue);
        expect(await c.deleteAccount(), DeleteResult.deleted);
        expect(eraser.erasedUids, hasLength(2), reason: 'the erase resumes from where it was');
      },
    );

    test('a failed erase keeps the account and says nothing was deleted', () async {
      final c = await signedIn();
      eraser.failNext(AuthErrorCode.network);
      expect(await c.deleteAccount(), DeleteResult.failed);
      expect(c.error, "Your account wasn't deleted. ${message(AuthErrorCode.network)}");
      expect(c.status, AccountStatus.signedIn);
      expect(auth.accountFor('sam@example.com'), isNotNull);
      expect(c.hasConsent, isTrue);
    });

    test('the consent is off before the account stream reports the deletion', () async {
      final c = await signedIn();
      final consentWhenSignedOut = <bool>[];
      c.addListener(() {
        if (c.status == AccountStatus.signedOut) consentWhenSignedOut.add(c.hasConsent);
      });
      auth.afterDelete = Completer<void>(); // Google's disconnect() still running
      final deleting = c.deleteAccount();
      await pumpEventQueue();
      expect(c.status, AccountStatus.signedOut);
      auth.afterDelete!.complete();
      expect(await deleting, DeleteResult.deleted);
      expect(consentWhenSignedOut, everyElement(isFalse));
    });

    test('reports erase progress while running', () async {
      final c = await signedIn();
      eraser.documents = 1234;
      final seen = <int>[];
      c.addListener(() {
        if (c.busy == AccountTask.delete) seen.add(c.erasedDocuments);
      });
      expect(await c.deleteAccount(), DeleteResult.deleted);
      expect(seen, containsAllInOrder([0, 1234]));
    });
  });

  group('withdrawing consent (money.md §3.9)', () {
    Future<AccountController> signedIn() async {
      auth.addAccount(email: 'sam@example.com', password: 'secret123');
      auth.signInAs('sam@example.com');
      return started();
    }

    test('stops sync, erases the cloud copy and keeps the sign-in and the workouts', () async {
      final c = await signedIn();
      final uid = c.user!.uid;
      expect(c.backupEnabled, isTrue);
      expect(await c.withdrawConsent(), isTrue);
      expect(steps, ['stop sync', 'erase cloud', 'record withdrawal']);
      expect(eraser.withdrawals.single.$1, uid, reason: "so the account's other phones stop too");
      expect(eraser.erasedUids, [uid]);
      expect(c.status, AccountStatus.signedIn);
      expect(c.hasConsent, isFalse);
      expect(CloudConsentStore(prefs).read(), isNull);
      expect(c.backupEnabled, isFalse);
      expect(c.cloudErasePending, isFalse);

      // Agreeing again turns backup back on.
      await c.recordConsent(bodyData: false);
      expect(c.backupEnabled, isTrue);
    });

    test('offline: backup is off at once, and the erase can be finished later', () async {
      final c = await signedIn();
      eraser.failNext(AuthErrorCode.network);
      expect(await c.withdrawConsent(), isFalse);
      expect(c.error, "Backup is off, but the cloud copy isn't erased yet. ${message(AuthErrorCode.network)}");
      expect(c.hasConsent, isFalse, reason: 'nothing uploads from the first step');
      expect(c.cloudErasePending, isTrue);
      expect(c.backupEnabled, isFalse);

      final again = await started(consent: false);
      expect(again.cloudErasePending, isTrue, reason: 'remembered across launches');
      expect(await again.finishCloudErase(), isTrue);
      expect(again.cloudErasePending, isFalse);
      expect(eraser.erasedUids, hasLength(1));
    });

    test('agreeing again before the erase finished keeps the cloud copy', () async {
      final c = await signedIn();
      eraser.failNext(AuthErrorCode.network);
      await c.withdrawConsent();
      await c.recordConsent(bodyData: false);
      expect(c.cloudErasePending, isFalse);
      expect(c.backupEnabled, isTrue);
    });
  });

  group('Sign in with Apple', () {
    test('a new Apple account signs in; a password account links Apple after its password', () async {
      final c = await started(offersApple: true);
      auth.appleEmail = 'x7k2@privaterelay.appleid.com';
      expect(await c.signInWithApple(), isTrue);
      expect(c.user!.usesApple, isTrue);
      expect(c.user!.label, 'x7k2@privaterelay.appleid.com');
      await c.signOut();

      auth.addAccount(email: 'sam@example.com', password: 'secret123');
      auth.appleEmail = 'sam@example.com';
      expect(await c.signInWithApple(), isFalse);
      expect(c.errorCode, AuthErrorCode.accountExistsWithDifferentCredential);
      expect(c.error, contains('Apple will be linked'));
      expect(c.linkEmail, 'sam@example.com');
      expect(await c.signInWithEmail(email: 'sam@example.com', password: 'secret123'), isTrue);
      expect(c.user!.usesApple && c.user!.usesPassword, isTrue);
    });

    test('closing the Apple sheet shows nothing', () async {
      final c = await started(offersApple: true);
      auth.appleEmail = null;
      expect(await c.signInWithApple(), isFalse);
      expect(c.error, isNull);
      expect(c.errorCode, AuthErrorCode.cancelled);
    });

    test('deleting an Apple account asks for Apple first, before any erase, then revokes its tokens', () async {
      auth.addAccount(email: 'lee@icloud.com', providers: {SignInProvider.apple});
      auth.signInAs('lee@icloud.com'); // a sign-in from an earlier launch: no Apple code here
      final c = await started(offersApple: true);
      expect(c.reauthMethod, ReauthMethod.apple);
      expect(await c.deleteAccount(), DeleteResult.needsReauth);
      expect(eraser.erasedUids, isEmpty, reason: 'nothing is erased by an attempt that would stop');

      auth.appleEmail = 'lee@icloud.com';
      expect(await c.reauthenticateWithApple(), isTrue);
      expect(await c.deleteAccount(), DeleteResult.deleted);
      expect(auth.appleTokensRevoked, hasLength(1));
      expect(steps, ['stop sync', 'erase cloud', 'account deleted']);
    });

    test('where Apple is not offered, an account with Apple and a password re-authenticates with the password', () async {
      auth.addAccount(email: 'lee@icloud.com', password: 'secret123', providers: {
        SignInProvider.apple,
        SignInProvider.password,
      });
      auth.signInAs('lee@icloud.com');
      final c = await started();
      expect(c.reauthMethod, ReauthMethod.password);
      final appleOnly = AccountController(
        auth: auth,
        cloudReady: () async => true,
        eraser: eraser,
        prefs: prefs,
      );
      addTearDown(appleOnly.dispose);
      auth.addAccount(email: 'kim@icloud.com', providers: {SignInProvider.apple});
      auth.signInAs('kim@icloud.com');
      await appleOnly.start();
      await pumpEventQueue();
      expect(appleOnly.reauthMethod, ReauthMethod.apple, reason: 'it has no other way in');
    });
  });

  test('every failure has friendly text; only a closed Google sheet is silent', () {
    for (final code in AuthErrorCode.values) {
      final text = AccountController.messageFor(code, email: 'sam@example.com');
      if (code == AuthErrorCode.cancelled) {
        expect(text, isNull);
        continue;
      }
      expect(text, isNotNull, reason: code.name);
      expect(text, endsWith('.'), reason: code.name);
      expect(text!.toLowerCase(), isNot(contains('firebase')), reason: code.name);
      expect(text, isNot(contains(code.name)), reason: code.name);
    }
  });

  test('the auth stream emits the current user on listen, like Firebase', () async {
    final first = Completer<AccountUser?>();
    final sub = auth.userChanges.listen(first.complete);
    expect(await first.future, isNull);
    await sub.cancel();
  });

  group('changeEmail and changePassword', () {
    test('updates email/password when recently signed in and asks reauth when stale', () async {
      final c = await started();
      auth.addAccount(email: 'mona@example.com', password: 'old-password');
      auth.signInAs('mona@example.com', at: now.subtract(const Duration(minutes: 10)));
      await pumpEventQueue();

      expect(await c.changeEmail('next@example.com'), CredentialUpdateResult.needsReauth);
      expect(await c.changePassword('new-password'), CredentialUpdateResult.needsReauth);
      expect(auth.updateEmailRequests, isEmpty);

      expect(await c.reauthenticateWithPassword('old-password'), isTrue);
      expect(await c.changeEmail('next@example.com'), CredentialUpdateResult.updated);
      expect(auth.updateEmailRequests, ['next@example.com']);
      expect(await c.changePassword('new-password'), CredentialUpdateResult.updated);
      expect(auth.accountFor('mona@example.com')!.password, 'new-password');
    });
  });
}

/// Logs the erase into the controller's step list.
class _Logged implements CloudDataEraser {
  _Logged(this.inner, this.steps);
  final FakeCloudDataEraser inner;
  final List<String> steps;

  @override
  Future<void> eraseUserData(String uid, {void Function(int deleted)? onProgress}) async {
    await inner.eraseUserData(uid, onProgress: onProgress);
    steps.add('erase cloud');
  }

  @override
  Future<void> recordWithdrawal(String uid, DateTime at) async {
    await inner.recordWithdrawal(uid, at);
    steps.add('record withdrawal');
  }
}
