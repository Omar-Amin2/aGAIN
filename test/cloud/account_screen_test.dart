import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:workout_tracker/config/legal_links.dart';
import 'package:workout_tracker/screens/account_screen.dart';
import 'package:workout_tracker/services/cloud/auth_service.dart';
import 'package:workout_tracker/services/cloud/cloud_consent.dart';
import 'package:workout_tracker/services/cloud/fake_auth_service.dart';
import 'package:workout_tracker/state/account_controller.dart';
import 'package:workout_tracker/theme/app_palette.dart';
import 'package:workout_tracker/theme/app_theme.dart';
import 'package:workout_tracker/widgets/buttons.dart';

import '../support/contrast.dart';
import '../support/fonts.dart';

void main() {
  late FakeAuthService auth;
  late FakeCloudDataEraser eraser;
  late SharedPreferences prefs;
  late DateTime now;
  late bool cloudReady;
  late List<Uri> opened;
  late int localErases;

  setUp(() async {
    opened = [];
    localErases = 0;
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
    now = DateTime(2026, 10, 6, 12);
    cloudReady = true;
    auth = FakeAuthService(clock: () => now);
    eraser = FakeCloudDataEraser();
  });

  tearDown(() => auth.dispose());

  /// Pushes the screen through its static route helper, like Settings will.
  Future<AccountController> open(
    WidgetTester tester, {
    Size size = const Size(390, 844),
    double textScale = 1,
    bool consent = false,
    bool syncWired = true,
    bool offersApple = false,
    TargetPlatform? platform,
    AppPalette palette = AppPalettes.competition,
  }) async {
    tester.view.physicalSize = size * 3;
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    final account = AccountController(
      auth: auth,
      cloudReady: () async => cloudReady,
      eraser: eraser,
      prefs: prefs,
      clock: () => now,
      // As the app wires its sync engine; false is a screen opened alone.
      stopSync: syncWired ? () async {} : null,
      eraseLocalData: syncWired ? () async => localErases++ : null,
      offersApple: offersApple,
    );
    addTearDown(account.dispose);
    if (consent) {
      await account.start();
      await account.recordConsent(bodyData: false);
    }
    await tester.pumpWidget(
      MaterialApp(
        theme: platform == null ? buildAppTheme(palette) : buildAppTheme(palette).copyWith(platform: platform),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(textScale)),
          child: child!,
        ),
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: TextButton(
                onPressed: () => AccountScreen.push(
                  context,
                  controller: account,
                  openUrl: (u) async {
                    opened.add(u);
                    return true;
                  },
                ),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    return account;
  }

  Finder field(String label) => find.widgetWithText(TextFormField, label);
  final primary = find.byType(PrimaryButton);

  Future<void> tapVisible(WidgetTester tester, Finder finder) async {
    // The keyboard down first, as a tap outside a field does: a focused
    // field scrolls itself back into view.
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pumpAndSettle();
    await tester.ensureVisible(finder);
    await tester.pumpAndSettle();
    await tester.tap(finder);
    await tester.pumpAndSettle();
  }

  Future<void> agree(WidgetTester tester) =>
      tapVisible(tester, find.text('I agree to back up my workout data'));

  testWidgets('signed out: the route opens with auth first, Account title, and collapsed privacy details',
      (tester) async {
    await open(tester);
    expect(find.byType(AccountScreen), findsOneWidget);
    expect(find.text('Account'), findsOneWidget);
    expect(find.text('Back up & sync'), findsNothing);
    expect(find.text('Continue with Google'), findsOneWidget);
    expect(find.text('Continue with Apple'), findsNothing, reason: 'Apple is off in this build');
    expect(field('Email'), findsOneWidget);
    expect(field('Name (optional)'), findsOneWidget, reason: 'new accounts by default');
    expect(
      tester.getTopLeft(find.text('Continue with Google')).dy,
      lessThan(tester.getTopLeft(find.text('I agree to back up my workout data')).dy),
      reason: 'auth controls sit above backup consent',
    );
    expect(find.textContaining('servers in the EU'), findsNothing, reason: 'collapsed until expanded');
    await tapVisible(tester, find.text("What's backed up & privacy"));
    expect(find.textContaining('servers in the EU'), findsOneWidget);
    expect(find.textContaining('never sold or used for ads'), findsOneWidget);
    expect(find.text('Include body measurements'), findsOneWidget);
    expect(find.textContaining('body fat and tape measurements'), findsOneWidget);

    // The body-data switch waits for the main agreement and starts off.
    final body = tester.widget<SwitchListTile>(find.byType(SwitchListTile));
    expect(body.value, isFalse);
    expect(body.onChanged, isNull);

    // A guest who came for "backup" and wants no account: the file backup.
    final file = find.widgetWithText(TextButton, 'Save a backup file instead');
    await tester.scrollUntilVisible(file, 200, scrollable: find.byType(Scrollable).first);
    expect(tester.getSize(file).height, greaterThanOrEqualTo(48));
  });

  testWidgets('creating an account waits for the tick; signing in carries the agreement over', (tester) async {
    auth.googleEmail = 'lee@gmail.com';
    final account = await open(tester);
    expect(find.textContaining('free cloud backup'), findsOneWidget);

    await tester.enterText(field('Email'), 'new@example.com');
    await tester.enterText(field('Password'), 'secret123');
    await tapVisible(tester, primary);
    expect(find.text(AccountController.consentRequiredMessage), findsOneWidget);
    expect(auth.calls, isEmpty, reason: 'a new account has no agreement to carry over');

    // Google needs no tick: an account that backs up already has the
    // agreement (the sync controller reads it). This one has none, so the
    // signed-in view asks before anything uploads.
    await tapVisible(tester, find.text('Continue with Google'));
    expect(find.byType(AccountScreen), findsNothing, reason: 'returns to the caller after sign-in');
    expect(find.text('Signed in as lee@gmail.com.'), findsOneWidget);
    expect(account.backupEnabled, isFalse);

    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('signedIn')), findsOneWidget, reason: 'the signed-in view');
    expect(find.text('Back up & sync'), findsOneWidget, reason: "the title stays: Settings' row's name");
    expect(find.text('Signed in with Google'), findsOneWidget);
    expect(find.text('Backup is off'), findsOneWidget);
    expect(find.textContaining("Tick the box below to back up this phone's workouts"), findsOneWidget);
    await agree(tester);
    expect(account.backupEnabled, isTrue);
    expect(find.text('Backup is off'), findsNothing);
  });

  testWidgets('a tick before signing in is recorded with the sign-in', (tester) async {
    auth.googleEmail = 'lee@gmail.com';
    final account = await open(tester);
    await agree(tester);
    await tapVisible(tester, find.text('Continue with Google'));
    expect(account.hasConsent, isTrue);
    expect(account.backupEnabled, isTrue);
    expect(find.text('Backup is off'), findsNothing);
  });

  testWidgets('Sign in with Apple: on iOS only, when the build offers it, above Google', (tester) async {
    auth.appleEmail = 'x7k2@privaterelay.appleid.com';
    final account = await open(tester, offersApple: true, platform: TargetPlatform.iOS);
    final apple = find.text('Continue with Apple');
    expect(apple, findsOneWidget);
    expect(tester.getTopLeft(apple).dy, lessThan(tester.getTopLeft(find.text('Continue with Google')).dy),
        reason: "Apple's rules: at least as prominent as the other providers");
    await tapVisible(tester, apple);
    expect(find.byType(AccountScreen), findsNothing);
    expect(account.user!.usesApple, isTrue);
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.text('Signed in with Apple'), findsOneWidget);
  });

  testWidgets('Sign in with Apple stays hidden on Android, and on iOS without the build flag', (tester) async {
    await open(tester, offersApple: true, platform: TargetPlatform.android);
    expect(find.text('Continue with Apple'), findsNothing);
  });

  testWidgets('Sign in with Apple stays hidden on iOS without the build flag', (tester) async {
    await open(tester, platform: TargetPlatform.iOS);
    expect(find.text('Continue with Apple'), findsNothing);
  });

  testWidgets('an agreement to an older text: the signed-in view says what changed and asks again', (tester) async {
    SharedPreferences.setMockInitialValues({
      'consent.version': 1,
      'consent.cloudAt': now.millisecondsSinceEpoch,
      'consent.bodyDataAt': now.millisecondsSinceEpoch,
    });
    prefs = await SharedPreferences.getInstance();
    auth
      ..addAccount(email: 'sam@example.com', password: 'secret123', emailVerified: true)
      ..signInAs('sam@example.com');
    final account = await open(tester);
    expect(account.consentOutdated, isTrue);
    expect(find.text("We've updated what backup covers"), findsOneWidget);
    final body = tester.widget<SwitchListTile>(find.byType(SwitchListTile));
    expect(body.value, isFalse, reason: 'the old body-data choice counts only once agreed again');
    await agree(tester);
    expect(account.hasConsent, isTrue);
    expect(account.consent!.version, CloudConsent.currentVersion);
    expect(find.text("We've updated what backup covers"), findsNothing);
  });

  testWidgets('the consent links the privacy policy', (tester) async {
    await open(tester);
    await tapVisible(tester, find.text("What's backed up & privacy"));
    await tapVisible(tester, find.text('Read the privacy policy'));
    expect(opened, [LegalLinks.privacyPolicy]);
  });

  testWidgets('create account: validation first, then the signed-in view', (tester) async {
    final account = await open(tester);

    await tapVisible(tester, primary);
    expect(find.text('Email is required'), findsOneWidget);
    expect(find.text('Password is required'), findsOneWidget);
    expect(find.text(AccountController.consentRequiredMessage), findsOneWidget);

    await tester.enterText(field('Name (optional)'), 'Sam Lifter');
    await tester.enterText(field('Email'), 'sam@example.com');
    await tester.enterText(field('Password'), 'short');
    await tapVisible(tester, primary);
    expect(find.text('At least 8 characters'), findsWidgets);

    await tester.enterText(field('Password'), 'secret123');
    await agree(tester);
    await tapVisible(tester, primary);

    expect(account.status, AccountStatus.signedIn);
    expect(find.byType(AccountScreen), findsNothing);
    expect(find.textContaining('Account created'), findsOneWidget);
    expect(account.hasConsent, isTrue);

    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('signedIn')), findsOneWidget, reason: 'the signed-in view');
    expect(find.text('Sam Lifter'), findsOneWidget);
    expect(find.text('sam@example.com'), findsOneWidget);
    expect(find.textContaining('Verify your email'), findsOneWidget);
  });

  testWidgets("the email check's failures show by the card, once", (tester) async {
    auth
      ..addAccount(email: 'sam@example.com', password: 'secret123')
      ..signInAs('sam@example.com');
    await open(tester, consent: true);
    for (final (button, code) in [
      ('Resend email', AuthErrorCode.network),
      ("I've verified", AuthErrorCode.tooManyRequests),
    ]) {
      auth.failNext(code);
      await tapVisible(tester, find.text(button));
      // In a snackbar, not under the consent panel too.
      expect(find.text(AccountController.messageFor(code)!), findsOneWidget, reason: button);
      expect(find.descendant(of: find.byType(SnackBar), matching: find.text(AccountController.messageFor(code)!)),
          findsOneWidget, reason: button);
    }
  });

  testWidgets('sign in with a wrong password shows a friendly error', (tester) async {
    auth.addAccount(email: 'sam@example.com', password: 'secret123');
    final account = await open(tester, consent: true);

    await tapVisible(tester, find.text('Sign in').first);
    expect(field('Name (optional)'), findsNothing);
    await tester.enterText(field('Email'), 'sam@example.com');
    await tester.enterText(field('Password'), 'not-it');
    await tapVisible(tester, primary);

    expect(
      find.text(AccountController.messageFor(AuthErrorCode.invalidCredentials)!),
      findsOneWidget,
    );
    expect(account.status, AccountStatus.signedOut);

    await tester.enterText(field('Password'), 'secret123');
    await tapVisible(tester, primary);
    expect(account.status, AccountStatus.signedIn);
    expect(find.byType(AccountScreen), findsNothing);
  });

  testWidgets('forgot password sends a reset link without revealing accounts', (tester) async {
    auth.addAccount(email: 'sam@example.com', password: 'secret123');
    await open(tester);

    await tapVisible(tester, find.text('Sign in').first);
    await tester.enterText(field('Email'), 'sam@example.com');
    await tapVisible(tester, find.text('Forgot password?'));
    expect(find.text('Reset password'), findsOneWidget);
    await tester.tap(find.text('Send link'));
    await tester.pumpAndSettle();

    expect(auth.resetEmailsSent, ['sam@example.com']);
    expect(
      find.text('If sam@example.com has an account, a reset link is on its way.'),
      findsOneWidget,
    );
  });

  testWidgets('Google for a password account switches to sign-in to link it', (tester) async {
    auth
      ..addAccount(email: 'sam@work.com', password: 'secret123')
      ..googleEmail = 'sam@work.com';
    final account = await open(tester, consent: true);

    await tapVisible(tester, find.text('Continue with Google'));
    expect(find.textContaining('Google will be linked'), findsOneWidget);
    expect(field('Name (optional)'), findsNothing, reason: 'now in sign-in mode');
    expect(find.text('sam@work.com'), findsOneWidget, reason: 'email filled in');

    await tester.enterText(field('Password'), 'secret123');
    await tapVisible(tester, primary);
    expect(account.user!.usesGoogle, isTrue);
    expect(find.byType(AccountScreen), findsNothing);
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.text('Signed in with email and Google'), findsOneWidget);
  });

  testWidgets('signed in: sign out after confirming, data stays', (tester) async {
    auth
      ..addAccount(email: 'sam@example.com', password: 'secret123', emailVerified: true)
      ..signInAs('sam@example.com');
    final account = await open(tester, consent: true);
    expect(find.byKey(const ValueKey('signedIn')), findsOneWidget, reason: 'the signed-in view');
    expect(find.textContaining('Verify your email'), findsNothing);

    await tapVisible(tester, find.widgetWithText(GlassButton, 'Sign out'));
    expect(find.text('Sign out?'), findsOneWidget);
    expect(find.textContaining('remove workouts'), findsNothing,
        reason: 'no sync engine on this screen: nothing says what is backed up');
    await tester.tap(find.widgetWithText(PrimaryButton, 'Sign out'));
    await tester.pumpAndSettle();

    expect(account.status, AccountStatus.signedOut);
    expect(find.byKey(const ValueKey('signedOut')), findsOneWidget, reason: 'the signed-out view');
    expect(find.text('Signed out. Your workouts are still on this phone.'), findsOneWidget);
  });

  testWidgets('signed in: the body-data switch saves on its own', (tester) async {
    auth
      ..addAccount(email: 'sam@example.com', password: 'secret123', emailVerified: true)
      ..signInAs('sam@example.com');
    final account = await open(tester, consent: true);
    expect(find.text('I agree to back up my workout data'), findsNothing, reason: 'already agreed');

    await tapVisible(tester, find.text('Include body measurements'));
    expect(account.consent!.includesBodyData, isTrue);
  });

  testWidgets('delete account: typed word, re-authentication, then erase', (tester) async {
    auth
      ..addAccount(email: 'sam@example.com', password: 'secret123', emailVerified: true)
      ..signInAs('sam@example.com', at: now.subtract(const Duration(hours: 1)));
    final account = await open(tester, consent: true);
    final uid = account.user!.uid;

    await tapVisible(tester, find.widgetWithText(TextButton, 'Delete account'));
    expect(find.text('Delete account?'), findsOneWidget);
    // Nothing renews here: no warning first, but the confirmation still says it (test/billing/account_pro_test.dart).
    expect(find.textContaining("doesn't cancel a subscription"), findsOneWidget);

    final confirm = find.widgetWithText(GlassButton, 'Delete account');
    expect(tester.widget<GlassButton>(confirm).onPressed, isNull, reason: 'nothing typed yet');
    await tester.enterText(find.byType(TextField).last, 'delet');
    await tester.pump();
    expect(tester.widget<GlassButton>(confirm).onPressed, isNull);
    await tester.enterText(find.byType(TextField).last, 'delete');
    await tester.pump();
    expect(tester.widget<GlassButton>(confirm).onPressed, isNotNull);
    await tapVisible(tester, confirm);

    // The sign-in is an hour old, so it asks for the password first.
    expect(find.text("Confirm it's you"), findsOneWidget);
    expect(eraser.erasedUids, isEmpty);
    await tester.enterText(find.widgetWithText(TextFormField, 'Password'), 'secret123');
    await tester.tap(find.text('Confirm'));
    await tester.pumpAndSettle();

    expect(eraser.erasedUids, [uid]);
    expect(auth.accountFor('sam@example.com'), isNull);
    expect(account.status, AccountStatus.signedOut);
    expect(find.byKey(const ValueKey('signedOut')), findsOneWidget, reason: 'the signed-out view');
    expect(find.text('Account deleted. Your workouts are still on this phone.'), findsOneWidget);
  });

  testWidgets('delete account: cancelling the sheet changes nothing', (tester) async {
    auth
      ..addAccount(email: 'sam@example.com', password: 'secret123', emailVerified: true)
      ..signInAs('sam@example.com');
    final account = await open(tester, consent: true);

    await tapVisible(tester, find.widgetWithText(TextButton, 'Delete account'));
    await tapVisible(tester, find.widgetWithText(TextButton, 'Cancel'));
    expect(find.text('Delete account?'), findsNothing);
    expect(eraser.erasedUids, isEmpty);
    expect(account.status, AccountStatus.signedIn);
  });

  Future<void> typeDelete(WidgetTester tester) async {
    await tester.enterText(find.byType(TextField).last, 'delete');
    await tester.pump();
    await tapVisible(tester, find.widgetWithText(GlassButton, 'Delete account'));
  }

  testWidgets('delete account: the sheet can erase this phone too', (tester) async {
    auth
      ..addAccount(email: 'sam@example.com', password: 'secret123', emailVerified: true)
      ..signInAs('sam@example.com');
    final account = await open(tester, consent: true);
    await tapVisible(tester, find.widgetWithText(TextButton, 'Delete account'));

    final erase = find.text('Also erase workouts from this phone');
    expect(tester.widget<SwitchListTile>(find.widgetWithText(SwitchListTile, 'Also erase workouts from this phone')).value, isFalse);
    await tapVisible(tester, erase);
    expect(find.textContaining('are removed too'), findsOneWidget);
    await typeDelete(tester);

    expect(account.status, AccountStatus.signedOut);
    expect(localErases, 1);
    expect(find.text('Account deleted, and the workouts on this phone were removed.'), findsOneWidget);
  });

  testWidgets('without a sync engine, the sheet never offers to erase this phone', (tester) async {
    auth
      ..addAccount(email: 'sam@example.com', password: 'secret123', emailVerified: true)
      ..signInAs('sam@example.com');
    final account = await open(tester, consent: true, syncWired: false);
    await tapVisible(tester, find.widgetWithText(TextButton, 'Delete account'));
    expect(find.text('Manage subscription'), findsOneWidget, reason: 'on every confirmation (money.md §3.3)');
    expect(find.text('Also erase workouts from this phone'), findsNothing);
    await typeDelete(tester);

    expect(account.status, AccountStatus.signedOut);
    expect(localErases, 0);
    expect(find.text('Account deleted. Your workouts are still on this phone.'), findsOneWidget);
  });

  testWidgets('after deletion the consent box is not ticked, even while Google disconnects', (tester) async {
    auth
      ..addAccount(email: 'sam@example.com', password: 'secret123', emailVerified: true)
      ..signInAs('sam@example.com');
    final account = await open(tester, consent: true);
    auth.afterDelete = Completer<void>();
    await tapVisible(tester, find.widgetWithText(TextButton, 'Delete account'));
    await typeDelete(tester);
    expect(account.status, AccountStatus.signedOut, reason: 'the user stream is already null');
    auth.afterDelete!.complete();
    await tester.pumpAndSettle();

    expect(account.hasConsent, isFalse);
    final box = tester.widget<CheckboxListTile>(find.byType(CheckboxListTile));
    expect(box.value, isFalse, reason: 'a new account needs a new tick');
    await tapVisible(tester, primary);
    expect(find.text(AccountController.consentRequiredMessage), findsOneWidget);
  });

  testWidgets('erased but not deleted: the screen says so and the account can be kept', (tester) async {
    auth
      ..addAccount(email: 'sam@example.com', password: 'secret123', emailVerified: true)
      ..signInAs('sam@example.com');
    final account = await open(tester, consent: true);
    await tapVisible(tester, find.widgetWithText(TextButton, 'Delete account'));
    auth.failNext(AuthErrorCode.network);
    await typeDelete(tester);

    expect(find.textContaining('Your cloud backup was erased, but your account still exists.'), findsWidgets);
    expect(account.backupEnabled, isFalse);
    await tapVisible(tester, find.text('Keep my account'));
    expect(account.deletePending, isFalse);
    expect(account.backupEnabled, isTrue);
    expect(find.text('Keep my account'), findsNothing);
  });

  testWidgets('turning backup off erases the cloud copy and keeps the sign-in', (tester) async {
    auth
      ..addAccount(email: 'sam@example.com', password: 'secret123', emailVerified: true)
      ..signInAs('sam@example.com');
    final account = await open(tester, consent: true);
    final uid = account.user!.uid;
    await tapVisible(tester, find.text('Turn off backup and erase the cloud copy'));
    expect(find.text('Turn off backup?'), findsOneWidget);
    await tester.tap(find.widgetWithText(TextButton, 'Turn off and erase'));
    await tester.pumpAndSettle();

    expect(eraser.erasedUids, [uid]);
    expect(account.status, AccountStatus.signedIn);
    expect(find.text('Backup is off and the cloud copy is erased.'), findsOneWidget);
    // Agreeing again is one tick away.
    await agree(tester);
    expect(account.hasConsent, isTrue);
  });

  testWidgets('a lost sign-in asks to sign in again, or to carry on without an account', (tester) async {
    auth
      ..addAccount(email: 'sam@example.com', password: 'secret123', emailVerified: true)
      ..signInAs('sam@example.com');
    final account = await open(tester, consent: true);
    auth.expireSession();
    await tester.pumpAndSettle();
    expect(account.status, AccountStatus.needsReauth);
    expect(find.text('Sign in again to resume backup'), findsOneWidget);
    expect(find.text('Continue with Google'), findsOneWidget);

    await tapVisible(tester, find.text('Use without an account'));
    await tester.tap(find.widgetWithText(TextButton, 'Use without account'));
    await tester.pumpAndSettle();
    expect(account.status, AccountStatus.signedOut);
    expect(find.text('Sign in again to resume backup'), findsNothing);
    expect(find.textContaining('free cloud backup'), findsOneWidget);
  });

  testWidgets('a lost sign-in of a password account opens on Sign in, its email filled in', (tester) async {
    auth
      ..addAccount(email: 'sam@example.com', password: 'secret123', emailVerified: true)
      ..signInAs('sam@example.com');
    final account = await open(tester, consent: true);
    auth.expireSession();
    await tester.pumpAndSettle();
    expect(account.status, AccountStatus.needsReauth);
    expect(find.text('You signed in with email.'), findsOneWidget);
    expect(field('Name (optional)'), findsNothing, reason: 'Sign in, not Create account');
    expect(tester.widget<TextFormField>(field('Email')).controller!.text, 'sam@example.com');
    final forgot = find.widgetWithText(TextButton, 'Forgot password?');
    expect(forgot, findsOneWidget);
    expect(tester.getSize(forgot).height, greaterThanOrEqualTo(48));

    await tester.enterText(field('Password'), 'secret123');
    await tapVisible(tester, primary);
    expect(account.status, AccountStatus.signedIn);
    expect(find.byKey(const ValueKey('signedIn')), findsOneWidget);
  });

  testWidgets('a lost Google sign-in says so and fills in no email', (tester) async {
    auth.googleEmail = 'lee@gmail.com';
    final account = await open(tester, consent: true);
    await tapVisible(tester, find.text('Continue with Google'));
    expect(account.status, AccountStatus.signedIn);
    expect(find.byType(AccountScreen), findsNothing);
    auth.expireSession();
    await tester.pumpAndSettle();
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.text('You signed in with Google.'), findsOneWidget);
    expect(tester.widget<TextFormField>(field('Email')).controller!.text, isEmpty);
  });

  testWidgets('Create account for an email that has one: Sign in, the email and password kept', (tester) async {
    auth.addAccount(email: 'sam@example.com', password: 'secret123');
    final account = await open(tester);
    await tester.enterText(field('Email'), 'sam@example.com');
    await tester.enterText(field('Password'), 'secret123');
    await agree(tester);
    await tapVisible(tester, primary);
    expect(find.text(AccountController.messageFor(AuthErrorCode.emailInUse)!), findsOneWidget);
    expect(field('Name (optional)'), findsNothing, reason: 'now in sign-in mode');
    expect(tester.widget<TextFormField>(field('Email')).controller!.text, 'sam@example.com');

    await tapVisible(tester, primary);
    expect(account.status, AccountStatus.signedIn, reason: 'one tap on Sign in finishes');
    expect(find.byType(AccountScreen), findsNothing);
  });

  testWidgets('switching to Sign in hides consent and clears its error', (tester) async {
    await open(tester);
    await tester.enterText(field('Email'), 'sam@example.com');
    await tester.enterText(field('Password'), 'secret123');
    await tapVisible(tester, primary);
    expect(find.text(AccountController.consentRequiredMessage), findsOneWidget);
    await tapVisible(tester, find.text('Sign in').first);
    expect(field('Name (optional)'), findsNothing);
    expect(find.text(AccountController.consentRequiredMessage), findsNothing);
    expect(find.text('I agree to back up my workout data'), findsNothing);
  });

  testWidgets('the screen speaks of the backup it runs, never of a later update', (tester) async {
    await open(tester);
    expect(find.textContaining('free cloud backup'), findsOneWidget);
    expect(find.textContaining('in sync'), findsNothing, reason: 'syncing several phones is Pro');
    expect(find.textContaining('later update'), findsNothing);

    auth
      ..addAccount(email: 'sam@example.com', password: 'secret123')
      ..signInAs('sam@example.com');
    await tester.pumpAndSettle();
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester.drag(find.byType(ListView), const Offset(0, -400));
    await tester.pumpAndSettle();
    expect(find.textContaining('Backup works while you wait'), findsOneWidget);
    expect(find.text("Backup isn't switched on yet"), findsNothing);
  });

  testWidgets('without Firebase it explains, keeps data safe and can retry', (tester) async {
    cloudReady = false;
    await open(tester);
    expect(find.text("Backup isn't available right now"), findsOneWidget);
    expect(find.textContaining('safe on this phone'), findsOneWidget);
    expect(find.text('Continue with Google'), findsNothing);

    cloudReady = true;
    await tapVisible(tester, find.text('Try again'));
    expect(find.text('Continue with Google'), findsOneWidget);
  });

  testWidgets('fits a 320 dp phone at text scale 1.3, signed out and in', (tester) async {
    await open(tester, size: const Size(320, 568), textScale: 1.3);
    await tester.drag(find.byType(ListView), const Offset(0, -2000));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);

    await agree(tester);
    await tapVisible(tester, find.text('Sign in').first);
    auth.googleEmail = 'a.really.long.address.for.testing@example.com';
    await tapVisible(tester, find.text('Continue with Google'));
    expect(find.byType(AccountScreen), findsNothing);
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('signedIn')), findsOneWidget, reason: 'the signed-in view');
    await tester.drag(find.byType(ListView), const Offset(0, -2000));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);

    // A lost sign-in: the banner with how the lifter signed in.
    auth.expireSession();
    await tester.pumpAndSettle();
    expect(find.text('You signed in with Google.'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.drag(find.byType(ListView), const Offset(0, -2000));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('the pending states fit a 320 dp phone at text scale 1.3', (tester) async {
    auth
      ..addAccount(email: 'a.really.long.address.for.testing@example.com', password: 'secret123')
      ..signInAs('a.really.long.address.for.testing@example.com');
    final account = await open(tester, size: const Size(320, 568), textScale: 1.3, consent: true);
    eraser.failNext(AuthErrorCode.network);
    final withdrawing = account.withdrawConsent(); // backup off, erase pending
    await tester.pumpAndSettle();
    expect(await withdrawing, isFalse);
    expect(find.text('Erase now'), findsOneWidget);
    await tester.drag(find.byType(ListView), const Offset(0, -2000));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);

    final agreeing = account.recordConsent(bodyData: false);
    await tester.pumpAndSettle();
    await agreeing;
    auth.failNext(AuthErrorCode.network);
    final deleting = account.deleteAccount(); // erased, not deleted
    await tester.pumpAndSettle();
    expect(await deleting, DeleteResult.failed);
    expect(find.text('Finish deleting'), findsOneWidget);
    await tester.drag(find.byType(ListView), const Offset(0, -2000));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('tap targets and labels meet the accessibility guidelines', (tester) async {
    final handle = tester.ensureSemantics();
    await open(tester);
    await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
    await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
    handle.dispose();
  });

  group('text contrast (4.5:1) in every palette', () {
    // P2's Chalk too: the plate yellow is 1.6:1 there.
    for (final palette in [...AppPalettes.all, ...AppPalettes.chalk]) {
      testWidgets('${palette.name} (${palette.brightness.name}): errors and destructive actions',
          (tester) async {
        final handle = tester.ensureSemantics();
        auth.addAccount(email: 'sam@example.com', password: 'secret123');
        final account = await open(tester, palette: palette);
        await tapVisible(tester, primary); // creating an account, no tick yet
        expectReadableText(tester, find.text(AccountController.consentRequiredMessage), palette);
        await agree(tester);
        // The ticked consent box: its fill on the card and its tick on the
        // fill, 3:1 each (a control's state).
        final box = tester.widget<Checkbox>(find.byType(Checkbox));
        expect(contrast(box.activeColor!, surfaces(palette)['card']!), greaterThanOrEqualTo(3.0),
            reason: 'the ticked box in ${palette.name}');
        expect(contrast(box.checkColor!, box.activeColor!), greaterThanOrEqualTo(3.0),
            reason: 'its tick in ${palette.name}');
        await tapVisible(tester, find.text('Sign in').first);
        await tester.enterText(field('Email'), 'sam@example.com');
        await tester.enterText(field('Password'), 'not-it');
        await tapVisible(tester, primary);
        final error = find.text(AccountController.messageFor(AuthErrorCode.invalidCredentials)!);
        await tester.ensureVisible(error);
        await tester.pumpAndSettle();
        expectReadableText(tester, error, palette);
        await expectLater(tester, meetsGuideline(textContrastGuideline));

        await tester.enterText(field('Password'), 'secret123');
        await tapVisible(tester, primary);
        expect(find.byType(AccountScreen), findsNothing);
        await tester.tap(find.text('open'));
        await tester.pumpAndSettle();
        for (final action in ['Turn off backup and erase the cloud copy', 'Delete account']) {
          await tester.ensureVisible(find.text(action));
          await tester.pumpAndSettle();
          expectReadableText(tester, find.text(action), palette);
          await expectLater(tester, meetsGuideline(textContrastGuideline), reason: action);
        }

        // The delete sheet sits on strong glass.
        await tapVisible(tester, find.text('Delete account'));
        await tester.enterText(find.byType(TextField).last, 'DELETE');
        await tester.pumpAndSettle();
        expectReadableText(
          tester,
          find.descendant(of: find.byType(GlassButton), matching: find.text('Delete account')),
          palette,
        );
        await tester.tap(find.text('Cancel'));
        await tester.pumpAndSettle();

        // The pending states: an erase that didn't finish, a deletion half-done.
        eraser.failNext(AuthErrorCode.network);
        final withdrawing = account.withdrawConsent();
        await tester.pumpAndSettle();
        expect(await withdrawing, isFalse);
        expectReadableText(tester, find.text('Erase now'), palette);
        expectReadableText(tester, find.textContaining('No connection'), palette);
        final agreeing = account.recordConsent(bodyData: false);
        await tester.pumpAndSettle();
        await agreeing;
        auth.failNext(AuthErrorCode.network);
        final deleting = account.deleteAccount();
        await tester.pumpAndSettle();
        expect(await deleting, DeleteResult.failed);
        expectReadableText(tester, find.text('Finish deleting'), palette);
        handle.dispose();
      });
    }
  });

  group('with the real fonts', () {
    // The test font draws every glyph as a square: at 200% the consent box
    // alone would be taller than the screen.
    setUpAll(loadAppFonts);

    testWidgets('signed in without the tick: one tap brings the box into view, even at 200% text', (tester) async {
      auth.googleEmail = 'lee@gmail.com';
      final account = await open(tester, size: const Size(320, 568), textScale: 2.0);
      await tapVisible(tester, find.text('Continue with Google'));
      expect(account.backupEnabled, isFalse);
      expect(find.byType(AccountScreen), findsNothing);
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      await tapVisible(tester, find.text('Review and agree'));
      final box = tester.getRect(find.byType(CheckboxListTile));
      final view = tester.getRect(find.byType(ListView));
      expect(box.top, greaterThanOrEqualTo(view.top));
      expect(box.bottom, lessThanOrEqualTo(view.bottom), reason: 'the box itself, not the top of its panel');
      await tester.tap(find.byType(Checkbox));
      await tester.pumpAndSettle();
      expect(account.backupEnabled, isTrue);
      expect(find.text('Review and agree'), findsNothing);
      expect(tester.takeException(), isNull);
    });
  });
}
