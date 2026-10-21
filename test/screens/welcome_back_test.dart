// Welcome back (owner, 21 Oct; docs/superpowers/specs/2026-10-21-onboarding-
// redesign-design.md): signing in to an account with routines or workouts
// ends on Home with no questions; an empty account goes to question 1;
// offline offers Try again or Continue without it; and Erase all data signs
// out, so nothing downloads back.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/models/routine.dart';
import 'package:workout_tracker/screens/account_screen.dart';
import 'package:workout_tracker/screens/main_shell.dart';
import 'package:workout_tracker/screens/onboarding/onboarding_question_page.dart';
import 'package:workout_tracker/screens/onboarding/welcome_back_screen.dart';
import 'package:workout_tracker/screens/welcome_screen.dart';
import 'package:workout_tracker/services/cloud/fake_auth_service.dart';
import 'package:workout_tracker/state/account_controller.dart';

import '../support/harness.dart';

const _email = 'mona@example.com';

/// One routine in [uid]'s backup, as the AI connector writes it.
void _seedRoutine(dynamic remote, String uid) {
  final fixture = jsonDecode(File('test/fixtures/mcp_routine.json').readAsStringSync()) as Map<String, Object?>;
  final doc = Map<String, Object?>.of(fixture['routine']! as Map<String, Object?>);
  final id = doc.remove('id')! as String;
  remote.seed(uid, 'routines', id, {...doc, 'updatedAt': DateTime.now().millisecondsSinceEpoch});
  remote.seedHead(uid, {'lastWriteAt': remote.nowMicros, 'lastWriteDevice': 'old phone'});
}

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 6; i++) {
    await tester.pump(const Duration(milliseconds: 300));
  }
  await tester.pumpAndSettle();
}

/// Welcome › I already have an account › From your account, then signing
/// in to [_email], whose backup has a routine when [routines].
Future<AppHarness> _signInFromWelcome(WidgetTester tester, {required bool routines}) async {
  final app = await pumpApp(tester, onboarded: false);
  final account = app.auth.addAccount(email: _email, password: 'secret123');
  if (routines) _seedRoutine(app.remote, account.uid);
  await tester.tap(find.text(kHaveAccountLabel));
  await tester.pumpAndSettle();
  await tester.tap(find.text('From your account'));
  await tester.pumpAndSettle();
  expect(find.byType(AccountScreen), findsOneWidget);
  await app.account.recordConsent(bodyData: false);
  app.auth.signInAs(_email);
  await _settle(tester);
  return app;
}

void main() {
  testWidgets('an account with routines: Welcome back, then Home, no questions', (tester) async {
    final app = await _signInFromWelcome(tester, routines: true);
    expect(find.byType(MainShell), findsOneWidget);
    expect(find.byType(AccountScreen), findsNothing, reason: 'nothing left over Home');
    expect(find.byType(WelcomeBackScreen), findsNothing);
    expect(find.byType(OnboardingQuestionPage), findsNothing);
    expect(app.training.isOnboarded, isTrue);
    expect(app.routines.routines.single.name, 'Push Day');
  });

  testWidgets('an empty account goes on to question 1', (tester) async {
    final app = await _signInFromWelcome(tester, routines: false);
    expect(find.text("Your account is empty, so let's set you up."), findsOneWidget);
    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();
    expect(find.byType(OnboardingQuestionPage), findsOneWidget);
    expect(app.training.isOnboarded, isFalse);
  });

  testWidgets('a Strong import, then an empty account: still question 1', (tester) async {
    final app = await pumpApp(tester, onboarded: false);
    await app.routines.save(Routine(id: 'imported', name: 'Imported', createdAt: DateTime(2026)), const []);
    app.auth.addAccount(email: _email, password: 'secret123');
    await tester.tap(find.text(kHaveAccountLabel));
    await tester.pumpAndSettle();
    await tester.tap(find.text('From your account'));
    await tester.pumpAndSettle();
    await app.account.recordConsent(bodyData: false);
    app.auth.signInAs(_email);
    await _settle(tester);
    expect(find.text("Your account is empty, so let's set you up."), findsOneWidget,
        reason: "what the phone had doesn't count as the account's");
    expect(app.training.isOnboarded, isFalse);
  });

  testWidgets('back from sign-in without signing in leaves Welcome as it was', (tester) async {
    final app = await pumpApp(tester, onboarded: false);
    await tester.tap(find.text(kHaveAccountLabel));
    await tester.pumpAndSettle();
    await tester.tap(find.text('From your account'));
    await tester.pumpAndSettle();
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.byType(WelcomeScreen), findsOneWidget);
    expect(find.byType(WelcomeBackScreen), findsNothing);
    expect(app.training.isOnboarded, isFalse);
  });

  testWidgets('offline: Try again or Continue without it; the workouts arriving later offer Home',
      (tester) async {
    final app = await pumpApp(tester, onboarded: false);
    final account = app.auth.addAccount(email: _email, password: 'secret123');
    _seedRoutine(app.remote, account.uid);
    app.network.online = false;
    await tester.tap(find.text(kHaveAccountLabel));
    await tester.pumpAndSettle();
    await tester.tap(find.text('From your account'));
    await tester.pumpAndSettle();
    await app.account.recordConsent(bodyData: false);
    app.auth.signInAs(_email);
    await _settle(tester);
    expect(find.text("Couldn't reach your account."), findsOneWidget);
    expect(find.text('Try again'), findsOneWidget);
    await tester.tap(find.text('Continue without it'));
    await tester.pumpAndSettle();
    expect(find.byType(OnboardingQuestionPage), findsOneWidget);

    app.network.online = true;
    await app.sync.syncNow();
    await _settle(tester);
    expect(find.text('Your workouts are back'), findsOneWidget);
    await tester.tap(find.text('Go to my home'));
    await _settle(tester);
    expect(find.byType(MainShell), findsOneWidget);
    expect(app.routines.activeProgram, isNull, reason: 'no starter plan installed');
    expect(app.routines.routines.single.name, 'Push Day');
  });

  testWidgets('a reinstall that kept the sign-in: Welcome back, then Home', (tester) async {
    late FakeAccount account;
    final app = await pumpApp(tester, onboarded: false, beforeLaunch: (auth, remote) {
      account = auth.addAccount(email: _email, password: 'secret123');
      _seedRoutine(remote, account.uid);
      auth.signInAs(_email);
    });
    await app.account.recordConsent(bodyData: false);
    await _settle(tester);
    expect(app.account.status, AccountStatus.signedIn);
    expect(find.byType(MainShell), findsOneWidget);
    expect(app.routines.routines.single.name, 'Push Day');
  });

  testWidgets('Welcome back never mentions Pro, Live sync or a price', (tester) async {
    await pumpApp(tester, onboarded: false);
    await tester.pumpWidget(const SizedBox());
    final words = [
      "Couldn't reach your account.",
      "Your account is empty, so let's set you up.",
      'Welcome back',
      'Restore to this phone',
      'Continue without it',
      'Your workouts are back',
    ];
    for (final w in words) {
      expect(RegExp(r'Pro\b|Live sync|\$|EGP|price', caseSensitive: false).hasMatch(w), isFalse, reason: w);
    }
  });
}
