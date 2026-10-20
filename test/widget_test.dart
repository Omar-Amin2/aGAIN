import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/config/app_info.dart';
import 'package:workout_tracker/models/experience_level.dart';
import 'package:workout_tracker/screens/main_shell.dart';
import 'package:workout_tracker/screens/welcome_screen.dart';

import 'support/harness.dart';

void main() {
  testWidgets('a fresh install: Welcome -> Start training -> Skip opens the tabs, with no account',
      (tester) async {
    // iPhone 13-sized viewport, as the app starts on a new phone.
    final app = await pumpApp(tester, onboarded: false);

    expect(find.byType(WelcomeScreen), findsOneWidget);
    expect(find.bySemanticsLabel(AppInfo.name), findsOneWidget);
    // Guest-first: nothing to fill in. The account is only an optional way in,
    // behind Restore from a backup › From your account (F146).
    expect(find.byType(TextField), findsNothing);
    for (final account in ['Email', 'Password', 'Sign In', 'Create account', 'Get started',
        'I already have an account']) {
      expect(find.text(account), findsNothing, reason: account);
    }
    expect(find.text('No account needed. Your workouts stay on this phone.'), findsOneWidget);

    await tester.ensureVisible(find.text('Start training'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Start training'));
    await tester.pumpAndSettle();
    // The first question: still nothing to type and no account.
    expect(find.text('How much have you lifted before?'), findsOneWidget);
    expect(find.byType(TextField), findsNothing);
    expect(app.training.isOnboarded, isFalse);
    await tester.tap(find.text('Skip'));
    await tester.pumpAndSettle();

    expect(find.byType(MainShell), findsOneWidget);
    expect(find.byType(WelcomeScreen), findsNothing);
    expect(find.byType(TextField), findsNothing);
    expect(find.text('Hello'), findsOneWidget, reason: 'no name was asked for');
    expect(app.training.isOnboarded, isTrue);
    expect(app.prefs.getInt('training.onboardedAt'), isNotNull, reason: 'the next launch skips Welcome');
    expect(app.training.level, ExperienceLevel.intermediate, reason: "Skip is today's app");
    expect(app.routines.routines, isEmpty, reason: 'no program');
    expect(app.prefs.getKeys().where((k) => k.startsWith('auth.')), isEmpty);
  });
}
