// The onboarding redesign (owner, 21 Oct; docs/superpowers/specs/
// 2026-10-21-onboarding-redesign-design.md): Welcome is one calm screen with
// both ways in, and it and the pages after it fit a 375×667 phone without
// scrolling, in English and Arabic.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/l10n/l10n.dart';
import 'package:workout_tracker/screens/import/workout_import_screen.dart';
import 'package:workout_tracker/screens/onboarding/onboarding_question_page.dart';
import 'package:workout_tracker/data/onboarding_questions.dart';
import 'package:workout_tracker/screens/main_shell.dart';
import 'package:workout_tracker/screens/onboarding/plan_preview_page.dart';
import 'package:workout_tracker/screens/welcome_screen.dart';
import 'package:workout_tracker/widgets/buttons.dart';
import 'package:workout_tracker/widgets/barbell.dart';
import 'package:workout_tracker/state/settings_controller.dart';

import '../support/fonts.dart';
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
  // The app's own fonts: the test font is about twice as wide, so a fit
  // measured in it is no fit at all.
  setUpAll(loadAppFonts);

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

  /// Taps [answer] on a question page and waits for the next page.
  Future<void> answer(WidgetTester tester, String answer) async {
    await tester.tap(find.text(tr(answer)));
    await tester.pump(OnboardingQuestionPage.advanceDelay);
    await tester.pumpAndSettle();
  }

  for (final arabic in [false, true]) {
    final lang = arabic ? 'Arabic' : 'English';

    testWidgets('$lang: the three questions fit a small phone without scrolling', (tester) async {
      await welcome(tester, arabic: arabic);
      await tester.tap(find.text(tr(kGetStartedLabel)));
      await tester.pumpAndSettle();
      expectNoScroll(tester, 'Q1');
      await answer(tester, "I've got the basics");
      expectNoScroll(tester, 'Q2');
      await answer(tester, '3');
      expectNoScroll(tester, 'Q3');
    });
  }

  testWidgets('the step is read out, not shown as a title; no picture above the question', (tester) async {
    await welcome(tester);
    await tester.tap(find.text(kGetStartedLabel));
    await tester.pumpAndSettle();
    expect(find.bySemanticsLabel('Step 1 of 4'), findsOneWidget);
    expect(find.text('Step 1 of 4'), findsNothing);
    expect(find.byType(BarbellHero), findsNothing);
    expect(find.text('You can change this later in Settings.'), findsOneWidget);
    await answer(tester, "I've got the basics");
    expect(find.byIcon(Icons.event_repeat_rounded), findsNothing);
    await answer(tester, '3');
    expect(find.byIcon(Icons.place_outlined), findsNothing);
  });

  testWidgets('days are one row of round buttons, at least 48 dp', (tester) async {
    await welcome(tester);
    await tester.tap(find.text(kGetStartedLabel));
    await tester.pumpAndSettle();
    await answer(tester, "I'm new");
    final rows = {for (final d in ['2', '3', '4', '5', '6']) tester.getCenter(find.text(d)).dy};
    expect(rows, hasLength(1), reason: 'one row');
    for (final d in ['2', '6']) {
      final size = tester.getSize(find.bySemanticsLabel('$d days a week'));
      expect(size.width >= 48 && size.height >= 48, isTrue, reason: '$d is $size');
    }
    expect(find.text('days a week'), findsNothing);
    expect(find.text('3 days is a great start. Your plan rotates its workouts across them.'), findsOneWidget);
    await tester.tap(find.text('5'));
    await tester.pumpAndSettle();
    expect(find.text(kBeginnerRotationNote), findsOneWidget);
  });

  /// Welcome to the plan page with [level] and, below Experienced, 3 days
  /// at a full gym.
  Future<void> toPlan(WidgetTester tester, String level, {bool arabic = false}) async {
    await tester.tap(find.text(tr(kGetStartedLabel)));
    await tester.pumpAndSettle();
    await answer(tester, level);
    await answer(tester, '3');
    await answer(tester, 'Full gym');
    expect(find.byType(PlanPreviewPage), findsOneWidget);
  }

  for (final arabic in [false, true]) {
    for (final level in ["I'm new", "I've got the basics"]) {
      testWidgets('${arabic ? 'Arabic' : 'English'}: the plan for "$level" fits a small phone', (tester) async {
        await welcome(tester, arabic: arabic);
        await toPlan(tester, level, arabic: arabic);
        expectNoScroll(tester, 'the plan');
      });
    }
  }

  testWidgets('the plan is a short summary with one main button', (tester) async {
    await welcome(tester, size: phoneSize);
    await toPlan(tester, "I'm new");
    expect(find.text('Your plan is ready'), findsOneWidget);
    expect(find.text('Starter Full Body · 3 days a week · about 25 min'), findsOneWidget);
    expect(find.text('Full Body A'), findsOneWidget);
    expect(find.text('Full Body B'), findsOneWidget);
    expect(find.textContaining('Your working weight'), findsNothing);
    expect(find.text('Free, always'), findsNothing);
    expect(find.text('Start weights are set for you. Change them on the first set.'), findsOneWidget);
    expect(find.byType(PrimaryButton), findsOneWidget);
    expect(find.widgetWithText(PrimaryButton, 'Start Full Body A now'), findsOneWidget);
    expect(find.widgetWithText(GlassButton, kGoHomeLabel), findsOneWidget);
  });

  testWidgets("a day of the plan opens its exercises", (tester) async {
    await welcome(tester, size: phoneSize);
    await toPlan(tester, "I'm new");
    expect(find.text('Leg Press'), findsNothing);
    await tester.tap(find.text('Full Body A'));
    await tester.pumpAndSettle();
    expect(find.text('Leg Press'), findsOneWidget);
  });

  testWidgets('Go to my home saves the plan and ends on Home', (tester) async {
    final app = await welcome(tester, size: phoneSize);
    await toPlan(tester, "I'm new");
    await tester.tap(find.text(kGoHomeLabel));
    await tester.pumpAndSettle();
    // The one-time nutrition offer may come first; Skip goes on.
    if (find.text('Skip').evaluate().isNotEmpty && find.byType(MainShell).evaluate().isEmpty) {
      await tester.tap(find.text('Skip').last);
      await tester.pumpAndSettle();
    }
    expect(find.byType(MainShell), findsOneWidget);
    expect(app.routines.activeProgram, isNotNull);
  });

  testWidgets('the day row fits a 320-wide phone at large text', (tester) async {
    tester.platformDispatcher.textScaleFactorTestValue = 2.0;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await welcome(tester, size: const Size(320, 568));
    await tester.scrollUntilVisible(find.text(kGetStartedLabel), 200, scrollable: find.byType(Scrollable).first);
    await tester.tap(find.text(kGetStartedLabel));
    await tester.pumpAndSettle();
    await answer(tester, "I'm new");
    expect(tester.takeException(), isNull);
    for (final d in ['2', '6']) {
      final r = tester.getRect(find.bySemanticsLabel('$d days a week'));
      expect(r.left >= 0 && r.right <= 320, isTrue, reason: '$d at $r');
      expect(r.width >= 48, isTrue);
    }
  });
}
