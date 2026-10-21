// The onboarding redesign (owner, 21 Oct; docs/superpowers/specs/
// 2026-10-21-onboarding-redesign-design.md): Welcome is one calm screen with
// both ways in, and it and the pages after it fit a 375×667 phone without
// scrolling, in English and Arabic.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/l10n/l10n.dart';
import 'package:workout_tracker/screens/import/workout_import_screen.dart';
import 'package:workout_tracker/screens/onboarding/onboarding_question_page.dart';
import 'package:workout_tracker/screens/welcome_screen.dart';
import 'package:workout_tracker/state/settings_controller.dart';

import '../support/harness.dart';

/// The smallest phone the redesign must fit: an iPhone SE.
const smallPhone = Size(375, 667);

/// Every scrollable on screen has nothing to scroll.
void expectNoScroll(WidgetTester tester, String page) {
  for (final s in tester.stateList<ScrollableState>(find.byType(Scrollable))) {
    if (s.position.axis != Axis.vertical) continue;
    expect(s.position.maxScrollExtent, 0, reason: '$page scrolls by ${s.position.maxScrollExtent}');
  }
}

/// [finder] is wholly on a [size] screen.
void expectOnScreen(WidgetTester tester, Finder finder, Size size) {
  expect(finder, findsOneWidget);
  final r = tester.getRect(finder);
  expect(r.bottom <= size.height && r.top >= 0, isTrue, reason: '$finder at $r');
}

const points = [
  'Every set in one tap, last time\'s numbers ready',
  'A rest timer on your lock screen',
  'See every lift get stronger',
  'Free, no ads, works offline',
];

Future<AppHarness> welcome(WidgetTester tester, {bool arabic = false, Size size = smallPhone}) => pumpApp(
      tester,
      onboarded: false,
      size: size,
      librarySeed: bundledLibrary,
      prefs: {if (arabic) SettingsController.languageKey: 'arabic'},
    );

void main() {
  for (final arabic in [false, true]) {
    final lang = arabic ? 'Arabic' : 'English';

    testWidgets('$lang: Welcome fits a small phone without scrolling', (tester) async {
      await welcome(tester, arabic: arabic);
      expect(find.byType(WelcomeScreen), findsOneWidget);
      expectNoScroll(tester, 'Welcome');
      expectOnScreen(tester, find.text(tr(kGetStartedLabel)), smallPhone);
      expectOnScreen(tester, find.text(tr(kHaveAccountLabel)), smallPhone);
      expect(find.text(tr('Lift. Log it. Come back stronger.')), findsOneWidget);
      for (final point in points) {
        expectOnScreen(tester, find.text(tr(point)), smallPhone);
      }
    });
  }

  testWidgets('Welcome at large text on a tiny phone: both ways in stay reachable', (tester) async {
    tester.platformDispatcher.textScaleFactorTestValue = 2.0;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await welcome(tester, size: const Size(320, 568));
    for (final label in [kGetStartedLabel, kHaveAccountLabel]) {
      await tester.scrollUntilVisible(find.text(label), 200, scrollable: find.byType(Scrollable).first);
      expect(find.text(label).hitTestable(), findsOneWidget, reason: label);
    }
  });

  testWidgets('Get started opens question 1', (tester) async {
    await welcome(tester);
    await tester.tap(find.text(kGetStartedLabel));
    await tester.pumpAndSettle();
    expect(find.byType(OnboardingQuestionPage), findsOneWidget);
  });

  testWidgets('Bring your history opens the import', (tester) async {
    await welcome(tester);
    await tester.tap(find.text('Coming from Strong or Hevy? Bring your history'));
    await tester.pumpAndSettle();
    expect(find.byType(WorkoutImportScreen), findsOneWidget);
  });
}
