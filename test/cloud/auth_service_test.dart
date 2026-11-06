import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:workout_tracker/services/cloud/auth_service.dart';
import 'package:workout_tracker/services/cloud/backup_phone.dart';
import 'package:workout_tracker/services/cloud/cloud_consent.dart';
import 'package:workout_tracker/services/cloud/cloud_data_eraser.dart';
import 'package:workout_tracker/services/cloud/fake_auth_service.dart';
import 'package:workout_tracker/services/cloud/firebase_auth_service.dart';
import 'package:workout_tracker/services/cloud/firestore_sync_remote.dart';

void main() {
  group('Firebase error codes', () {
    test('map to the app codes', () {
      const cases = {
        'invalid-credential': AuthErrorCode.invalidCredentials,
        'INVALID_LOGIN_CREDENTIALS': AuthErrorCode.invalidCredentials,
        'wrong-password': AuthErrorCode.invalidCredentials,
        'user-not-found': AuthErrorCode.invalidCredentials,
        'email-already-in-use': AuthErrorCode.emailInUse,
        'invalid-email': AuthErrorCode.invalidEmail,
        'weak-password': AuthErrorCode.weakPassword,
        'password-does-not-meet-requirements': AuthErrorCode.weakPassword,
        'user-disabled': AuthErrorCode.userDisabled,
        'too-many-requests': AuthErrorCode.tooManyRequests,
        'network-request-failed': AuthErrorCode.network,
        'unavailable': AuthErrorCode.network,
        'requires-recent-login': AuthErrorCode.requiresRecentLogin,
        'account-exists-with-different-credential':
            AuthErrorCode.accountExistsWithDifferentCredential,
        'credential-already-in-use': AuthErrorCode.credentialInUse,
        'user-mismatch': AuthErrorCode.userMismatch,
        'operation-not-allowed': AuthErrorCode.notAllowed,
        'user-token-expired': AuthErrorCode.sessionExpired,
        'no-app': AuthErrorCode.cloudUnavailable,
        'something-new': AuthErrorCode.unknown,
      };
      cases.forEach((code, expected) {
        expect(FirebaseAuthService.codeForFirebase(code), expected, reason: code);
      });
    });

    test('Google sign-in codes: closing the sheet is a cancel, setup problems say so', () {
      expect(
        FirebaseAuthService.codeForGoogle(GoogleSignInExceptionCode.canceled),
        AuthErrorCode.cancelled,
      );
      expect(
        FirebaseAuthService.codeForGoogle(GoogleSignInExceptionCode.interrupted),
        AuthErrorCode.cancelled,
      );
      expect(
        FirebaseAuthService.codeForGoogle(GoogleSignInExceptionCode.clientConfigurationError),
        AuthErrorCode.googleUnavailable,
      );
      expect(
        FirebaseAuthService.codeForGoogle(GoogleSignInExceptionCode.userMismatch),
        AuthErrorCode.userMismatch,
      );
      // Every code maps (the switch is exhaustive, this documents it).
      for (final code in GoogleSignInExceptionCode.values) {
        expect(FirebaseAuthService.codeForGoogle(code), isA<AuthErrorCode>());
      }
    });

    test('provider ids', () {
      expect(FirebaseAuthService.providerFor('password'), SignInProvider.password);
      expect(FirebaseAuthService.providerFor('google.com'), SignInProvider.google);
      expect(FirebaseAuthService.providerFor('apple.com'), SignInProvider.apple);
      expect(FirebaseAuthService.providerFor('phone'), SignInProvider.other);
    });

    test("Apple's sheet: closing it is a cancel, a sheet that can't run says so", () {
      expect(FirebaseAuthService.codeForFirebase('canceled'), AuthErrorCode.cancelled);
      for (final code in ['failed', 'invalid-response', 'not-handled']) {
        expect(FirebaseAuthService.codeForFirebase(code), AuthErrorCode.appleUnavailable, reason: code);
      }
    });
  });

  test('AccountUser labels fall back from name to email', () {
    expect(const AccountUser(uid: 'u', email: 'a@b.co', displayName: ' Sam ').label, 'Sam');
    expect(const AccountUser(uid: 'u', email: 'a@b.co', displayName: '  ').label, 'a@b.co');
    expect(const AccountUser(uid: 'u').label, 'Your account');
  });

  group('the rules file and the app agree', () {
    final rules = File('firestore.rules').readAsStringSync();

    test('account deletion erases every collection the rules allow', () {
      final list = RegExp(
        r'function syncedCollection\(collection\) \{\s*return collection in\s*\[([^\]]*)\]',
      ).firstMatch(rules)!.group(1)!;
      final collections = RegExp(r"'([a-z_]+)'").allMatches(list).map((m) => m.group(1)).toList();
      expect(FirestoreDataEraser.collections, unorderedEquals(collections));
      expect(FirestoreDataEraser.pageSize, lessThanOrEqualTo(500), reason: 'Firestore batch limit');
    });

    test('the consent record has exactly the fields the rules accept', () {
      final keys = RegExp(
        r"consent\.keys\(\)\.hasOnly\(\s*\[([^\]]*)\]\)",
      ).firstMatch(rules)!.group(1)!;
      final allowed = RegExp(r"'(\w+)'").allMatches(keys).map((m) => m.group(1)).toSet();
      final given = CloudConsent(version: 1, cloudAt: DateTime(2026)).toFirestore();
      final photos = CloudConsent(version: 1, cloudAt: DateTime(2026), photosAt: DateTime(2026)).toFirestore();
      final withdrawn = AccountConsent.withdrawn(DateTime(2026, 2)).toFirestore();
      // Every key these shapes write is allowed, and every allowed key is
      // written by one of them.
      expect({...given.keys, ...photos.keys, ...withdrawn.keys}, allowed);
      // photosAt only with photo backup on: the rules before it refuse the key.
      expect(given.containsKey('photosAt'), isFalse);
      expect(given['cloudAt'], isA<int>());
      expect(given['version'], isA<int>());
      expect(given['changedAt'], isA<int>());
      expect(given['bodyDataAt'], isNull);
      expect(withdrawn.keys, unorderedEquals(['withdrawnAt', 'changedAt']));
      // Each typed in the rules.
      for (final key in allowed) {
        expect(rules, contains(RegExp("opt(Int|IntOrNull)\\(data\\.consent, '$key'\\)")), reason: key);
      }
    });

    test("account deletion erases the account's list of phones too, and the head's backed-up phone is typed", () {
      expect(FirestoreDataEraser.registryCollections, [FirestoreSyncFormat.devicesCollection]);
      for (final c in FirestoreDataEraser.registryCollections) {
        expect(rules, contains('match /users/{userId}/$c/{deviceId}'), reason: c);
      }
      // What a coach sent: the owner may delete it (the generic match), and
      // the coach-programs match lets the owner list it.
      expect(FirestoreDataEraser.coachCollections, ['coachPrograms', 'pushTokens', 'coachEvents', 'checkinRequests']);
      // The phone's own writes: the owner lists (reads) and deletes both.
      expect(rules, contains(RegExp(r'match /users/\{userId\}/pushTokens/\{installId\} \{\s*allow read, delete: if isOwner\(userId\)')));
      expect(rules, contains(RegExp(r'match /users/\{userId\}/coachEvents/\{sessionId\} \{\s*allow read, delete: if isOwner\(userId\)')));
      expect(rules, contains('match /users/{userId}/coachPrograms/{id}'));
      expect(rules, contains(RegExp(r'match /users/\{userId\}/coachPrograms/\{id\} \{\s*(//[^\n]*\s*)*allow read: if isOwner\(userId\)')));
      for (final key in BackupPhone.headFields) {
        expect(rules, contains(RegExp("opt(String|Int)\\(data, '$key'")), reason: key);
      }
    });
  });

  group('FakeAuthService behaves like Firebase where the app relies on it', () {
    late FakeAuthService auth;
    setUp(() => auth = FakeAuthService());
    tearDown(() => auth.dispose());

    Future<AuthErrorCode?> failure(Future<void> Function() op) async {
      try {
        await op();
        return null;
      } on AuthFailure catch (e) {
        return e.code;
      }
    }

    test('sign-up rules and email enumeration protection', () async {
      expect(
        await failure(() => auth.signUpWithEmail(email: 'bad', password: 'secret123')),
        AuthErrorCode.invalidEmail,
      );
      expect(
        await failure(() => auth.signUpWithEmail(email: 'a@b.co', password: '12345')),
        AuthErrorCode.weakPassword,
      );
      await auth.signUpWithEmail(email: 'a@b.co', password: 'secret123');
      expect(
        await failure(() => auth.signUpWithEmail(email: 'A@B.co', password: 'secret123')),
        AuthErrorCode.emailInUse,
      );
      await auth.signOut();
      expect(
        await failure(() => auth.signInWithEmail(email: 'a@b.co', password: 'x')),
        AuthErrorCode.invalidCredentials,
      );
      expect(
        await failure(() => auth.signInWithEmail(email: 'z@b.co', password: 'x')),
        AuthErrorCode.invalidCredentials,
      );
      expect(await failure(() => auth.sendPasswordReset('z@b.co')), isNull);
    });

    test('userChanges follows sign-in and sign-out', () async {
      final seen = <String?>[];
      final sub = auth.userChanges.listen((u) => seen.add(u?.email));
      await pumpEventQueue();
      await auth.signUpWithEmail(email: 'a@b.co', password: 'secret123');
      await auth.signOut();
      await pumpEventQueue();
      expect(seen, [null, 'a@b.co', null]);
      await sub.cancel();
    });

    test('a signed-out user can do nothing that needs an account', () async {
      expect(await failure(auth.deleteAccount), AuthErrorCode.sessionExpired);
      expect(await failure(auth.sendEmailVerification), AuthErrorCode.sessionExpired);
      expect(
        await failure(() => auth.reauthenticateWithPassword('x')),
        AuthErrorCode.sessionExpired,
      );
    });
  });
}
