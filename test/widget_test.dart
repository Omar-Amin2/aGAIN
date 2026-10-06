import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/screens/main_shell.dart';
import 'package:workout_tracker/screens/welcome_screen.dart';

import 'support/harness.dart';

void main() {
  testWidgets('a fresh install: Welcome -> Start training opens the tabs, with no account',
      (tester) async {
    // iPhone 13-sized viewport, as the app starts on a new phone.
    final app = await pumpApp(tester, onboarded: false);

    expect(find.byType(WelcomeScreen), findsOneWidget);
    expect(find.text('Workout\nTracker'), findsOneWidget);
    // Guest-first: nothing to fill in, and no way into an account.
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

    expect(find.byType(MainShell), findsOneWidget);
    expect(find.byType(WelcomeScreen), findsNothing);
    expect(find.byType(TextField), findsNothing);
    expect(find.text('Hello'), findsOneWidget, reason: 'no name was asked for');
    expect(app.training.isOnboarded, isTrue);
    expect(app.prefs.getInt('training.onboardedAt'), isNotNull, reason: 'the next launch skips Welcome');
    expect(app.training.level, isNull, reason: 'P5 asks for the level; Intermediate applies until then');
    expect(app.prefs.getKeys().where((k) => k.startsWith('auth.')), isEmpty);
  });
}
