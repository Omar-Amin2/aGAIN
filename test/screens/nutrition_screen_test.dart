// Nutrition targets (owner, 13 Oct): the Measures card offers them, the
// screen fills in height and the latest weigh-in, shows the targets as the
// answers come, saves them and logs a changed weight; Settings links to it;
// onboarding offers it once as an optional last step.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/app_routes.dart';
import 'package:workout_tracker/db/repositories/profile_repository.dart';
import 'package:workout_tracker/models/body_measurement.dart';
import 'package:workout_tracker/models/user_profile.dart';
import 'package:workout_tracker/screens/main_shell.dart';
import 'package:workout_tracker/screens/nutrition_screen.dart';
import 'package:workout_tracker/services/nutrition_calculator.dart';
import 'package:workout_tracker/state/nutrition_profile.dart';

import '../support/harness.dart';

NavigatorState _nav(WidgetTester tester) => Navigator.of(tester.element(find.byType(MainShell)));

Future<void> _tap(WidgetTester tester, Finder f) async {
  // The keyboard down first, as a lifter would close it before Save.
  FocusManager.instance.primaryFocus?.unfocus();
  await tester.pumpAndSettle();
  await tester.ensureVisible(f);
  await tester.pumpAndSettle();
  await tester.tap(f);
  await tester.pumpAndSettle();
}

Finder _field(String label) => find.widgetWithText(TextFormField, label);

void main() {
  testWidgets('Measures offers the targets; the screen fills in, previews, saves', (tester) async {
    final app = await pumpApp(tester);
    await ProfileRepository(app.db.db).save(const UserProfile(heightCm: 180));
    await app.body.add(kind: MeasurementKind.weight, value: 80, measuredAt: DateTime(2026, 1, 1));
    unawaited(_nav(tester).pushNamed(AppRoutes.body));
    await tester.pumpAndSettle();
    expect(find.text('Daily calories and macros from your measurements.'), findsOneWidget);

    await _tap(tester, find.byType(NutritionTargetsCard));
    expect(find.byType(NutritionScreen), findsOneWidget);
    expect(find.text('Fill in the questions below to see your daily targets.'), findsOneWidget);
    expect(find.descendant(of: _field('Height (cm)'), matching: find.text('180')), findsOneWidget);
    expect(find.descendant(of: _field('Body weight (kg)'), matching: find.text('80')), findsOneWidget);

    await _tap(tester, find.widgetWithText(ChoiceChip, 'Male'));
    await tester.enterText(_field('Birth year'), '${DateTime(2026).year - 30}');
    await tester.pumpAndSettle();
    expect(find.text('2,760'), findsOneWidget, reason: 'maintenance, active, the preview');
    expect(find.text('145 g'), findsOneWidget);

    await _tap(tester, find.widgetWithText(ChoiceChip, 'Lose fat'));
    expect(find.text('2,210'), findsOneWidget);

    await _tap(tester, find.text('Save targets'));
    expect(find.byType(NutritionScreen), findsNothing);
    final n = app.settings.nutrition;
    expect(n.isSetUp, isTrue);
    expect(n.sex, NutritionSex.male);
    expect(n.goal, NutritionGoal.lose);
    expect(app.body.history(MeasurementKind.weight), hasLength(1), reason: 'the weight was unchanged');
    // Measures' card shows them now, and follows a new weigh-in.
    expect(find.text('2,210'), findsOneWidget);
    await app.body.add(kind: MeasurementKind.weight, value: 90, measuredAt: DateTime(2026, 1, 4));
    await tester.pumpAndSettle();
    expect(find.text('2,210'), findsNothing);
  });

  testWidgets('a changed weight is logged as a weigh-in; Turn off clears the answers', (tester) async {
    final app = await pumpApp(tester);
    await ProfileRepository(app.db.db).save(const UserProfile(heightCm: 170));
    unawaited(_nav(tester).pushNamed(AppRoutes.nutrition));
    await tester.pumpAndSettle();
    await _tap(tester, find.widgetWithText(ChoiceChip, 'Female'));
    await tester.enterText(_field('Birth year'), '1990');
    await tester.enterText(_field('Body weight (kg)'), '62.5');
    await _tap(tester, find.text('Save targets'));
    expect(app.body.latest(MeasurementKind.weight)!.value, 62.5);
    expect(app.settings.nutrition.isSetUp, isTrue);
    ScaffoldMessenger.of(tester.element(find.byType(MainShell))).removeCurrentSnackBar();

    unawaited(_nav(tester).pushNamed(AppRoutes.nutrition));
    await tester.pumpAndSettle();
    await _tap(tester, find.text('Turn off targets'));
    expect(app.settings.nutrition.isSetUp, isFalse);
  });

  testWidgets('says what is missing instead of saving', (tester) async {
    final app = await pumpApp(tester);
    unawaited(_nav(tester).pushNamed(AppRoutes.nutrition));
    await tester.pumpAndSettle();
    await _tap(tester, find.text('Save targets'));
    expect(find.text('Pick male or female: the estimate differs by it.'), findsOneWidget);
    ScaffoldMessenger.of(tester.element(find.byType(NutritionScreen))).removeCurrentSnackBar();
    await _tap(tester, find.widgetWithText(ChoiceChip, 'Male'));
    await tester.enterText(_field('Birth year'), '${DateTime(2026).year - 10}');
    await _tap(tester, find.text('Save targets'));
    expect(find.text('Targets are for 16 and older'), findsOneWidget);
    expect(find.byType(NutritionScreen), findsOneWidget);
    expect(app.settings.nutrition.isSetUp, isFalse);
  });

  testWidgets('onboarding offers it once, last; Skip finishes onboarding', (tester) async {
    final app = await pumpApp(
      tester,
      onboarded: false,
      librarySeed: bundledLibrary,
      prefs: {NutritionProfile.offeredKey: false},
    );
    Future<void> tap(Finder f) async {
      await tester.ensureVisible(f);
      await tester.pumpAndSettle();
      await tester.tap(f);
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();
    }

    await tap(find.text('Start training'));
    await tap(find.text("I've got the basics"));
    await tap(find.text('4'));
    await tap(find.text('Full gym'));
    await tap(find.text("I'll start at the gym"));
    expect(find.byType(NutritionScreen), findsOneWidget);
    expect(app.training.isOnboarded, isFalse);
    await tester.ensureVisible(find.text('Continue'));

    await tap(find.text('Skip'));
    expect(find.byType(NutritionScreen), findsNothing);
    expect(find.byType(MainShell), findsOneWidget);
    expect(app.training.isOnboarded, isTrue);
    expect(app.settings.nutrition.offered, isTrue);
    expect(app.settings.nutrition.isSetUp, isFalse);
  });
}
