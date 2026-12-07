// Nutrition targets (owner, 13 Oct): the Measures card offers them, the
// screen fills in height and the latest weigh-in, shows the targets as the
// answers come, saves them and logs a changed weight; Settings links to it;
// onboarding offers it once as an optional last step.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/screens/onboarding/plan_preview_page.dart' show kGoHomeLabel;
import 'package:workout_tracker/app_routes.dart';
import 'package:workout_tracker/db/repositories/profile_repository.dart';
import 'package:workout_tracker/models/body_measurement.dart';
import 'package:workout_tracker/models/user_profile.dart';
import 'package:workout_tracker/screens/home_screen.dart';
import 'package:workout_tracker/screens/main_shell.dart';
import 'package:workout_tracker/screens/nutrition_results_screen.dart';
import 'package:workout_tracker/screens/nutrition_screen.dart';
import 'package:workout_tracker/screens/settings_screen.dart';
import 'package:workout_tracker/services/nutrition_calculator.dart';
import 'package:workout_tracker/state/nutrition_profile.dart';
import 'package:workout_tracker/theme/app_palette.dart';
import 'package:workout_tracker/utils/units.dart';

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
    expect(find.descendant(of: find.byType(NutritionTargetsCard), matching: find.text('Not set up')), findsOneWidget);
    // Under the chart, not over it.
    expect(tester.getTopLeft(find.byType(NutritionTargetsCard)).dy,
        greaterThan(tester.getBottomLeft(find.bySemanticsLabel('Chart: Body weight, change')).dy));

    await _tap(tester, find.byType(NutritionTargetsCard));
    expect(find.byType(NutritionScreen), findsOneWidget);
    expect(find.text('Fill in the questions below to see your daily targets.'), findsOneWidget);
    expect(find.text('Height (cm)'), findsNothing, reason: 'no duplicate standalone Height input');
    expect(find.text('Body weight (kg)'), findsNothing, reason: 'no duplicate standalone Weight input');
    expect(find.text('Body stats'), findsOneWidget);
    expect(find.text('80 kg · 180 cm'), findsOneWidget);

    // Edit in Account opens Settings › Account so Height, Sex & Birth year live with personal details.
    await _tap(tester, find.text('Edit in Account'));
    expect(find.byType(SettingsGroupScreen), findsOneWidget);
    await _tap(tester, find.text('Male'));
    await _tap(tester, find.text('Birth year'));
    await tester.enterText(find.widgetWithText(TextFormField, 'Birth year'), '${DateTime(2026).year - 30}');
    await _tap(tester, find.text('Save'));
    await tester.pageBack();
    await tester.pumpAndSettle();

    expect(find.byType(NutritionScreen), findsOneWidget);
    expect(find.text('80 kg · 180 cm · Male · 30 yrs'), findsOneWidget);
    expect(find.text('2,760'), findsOneWidget, reason: 'maintenance, active, the preview');
    expect(find.text('145 g'), findsOneWidget);

    await _tap(tester, find.widgetWithText(ChoiceChip, 'Lose fat'));
    expect(find.text('2,210'), findsOneWidget);

    // Scrolling past the top summary pins the 48 px live macro strip.
    await tester.ensureVisible(find.text('Save targets'));
    await tester.pumpAndSettle();
    expect(find.textContaining('2,210 kcal · 175g P'), findsOneWidget);
    await Scrollable.ensureVisible(
      tester.element(find.widgetWithText(ChoiceChip, 'Build muscle')),
      alignment: 0.5,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ChoiceChip, 'Build muscle'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Save targets'));
    await tester.pumpAndSettle();
    expect(find.textContaining('3,030 kcal · 145g P'), findsOneWidget);
    await Scrollable.ensureVisible(
      tester.element(find.widgetWithText(ChoiceChip, 'Lose fat')),
      alignment: 0.5,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ChoiceChip, 'Lose fat'));
    await tester.pumpAndSettle();

    // Save shows what was saved, over the form (owner, 18 Oct).
    await _tap(tester, find.text('Save targets'));
    expect(find.byType(NutritionResultsScreen), findsOneWidget);
    expect(find.text('2,210'), findsOneWidget);
    expect(find.text('175 g'), findsOneWidget);
    expect(find.text('From your age, height, weight and how active you are, you burn about 2,760 kcal a day.'),
        findsOneWidget);
    expect(find.text('To lose fat, your target is 20% under that.'), findsOneWidget);
    expect(find.text('Protein is 2.2 g for each kg of your body weight.'), findsOneWidget);
    expect(find.text('Fat is about a quarter of the calories, and carbs make up the rest.'), findsOneWidget);

    // Edit details: the form again, as it was filled in.
    await _tap(tester, find.text('Edit details'));
    expect(find.byType(NutritionResultsScreen), findsNothing);
    expect(find.text('80 kg · 180 cm · Male · 30 yrs'), findsOneWidget);
    await _tap(tester, find.widgetWithText(ChoiceChip, 'Build muscle'));
    await _tap(tester, find.text('Save targets'));
    expect(find.text('To build muscle, your target is 10% over that.'), findsOneWidget);
    expect(find.text('Protein is 1.8 g for each kg of your body weight.'), findsOneWidget);
    await _tap(tester, find.text('Edit details'));
    await _tap(tester, find.widgetWithText(ChoiceChip, 'Lose fat'));
    await _tap(tester, find.text('Save targets'));

    // Done closes both.
    await _tap(tester, find.text('Done'));
    expect(find.byType(NutritionResultsScreen), findsNothing);
    expect(find.byType(NutritionScreen), findsNothing);
    final n = app.settings.nutrition;
    expect(n.isSetUp, isTrue);
    expect(n.sex, NutritionSex.male);
    expect(n.goal, NutritionGoal.lose);
    expect(app.body.history(MeasurementKind.weight), hasLength(1), reason: 'the weight was unchanged, three Saves');
    // Measures' card shows them now, and follows a new weigh-in.
    expect(find.text('2,210'), findsOneWidget);
    await app.body.add(kind: MeasurementKind.weight, value: 90, measuredAt: DateTime(2026, 1, 4));
    await tester.pumpAndSettle();
    expect(find.text('2,210'), findsNothing);
  });

  testWidgets('Turn off targets is styled in dangerText and clears the answers', (tester) async {
    final app = await pumpApp(tester);
    await ProfileRepository(app.db.db).save(const UserProfile(heightCm: 170));
    await app.body.add(kind: MeasurementKind.weight, value: 62.5, measuredAt: DateTime(2026, 1, 1));
    await app.prefs.setString(NutritionProfile.sexKey, NutritionSex.female.name);
    await app.prefs.setInt(NutritionProfile.birthYearKey, 1990);
    app.settings.nutrition.reload();

    unawaited(_nav(tester).pushNamed(AppRoutes.nutrition));
    await tester.pumpAndSettle();
    await _tap(tester, find.text('Save targets'));
    await _tap(tester, find.text('Done'));
    expect(app.settings.nutrition.isSetUp, isTrue);
    ScaffoldMessenger.of(tester.element(find.byType(MainShell))).removeCurrentSnackBar();

    unawaited(_nav(tester).pushNamed(AppRoutes.nutrition));
    await tester.pumpAndSettle();
    final turnOffFinder = find.widgetWithText(TextButton, 'Turn off targets');
    await tester.ensureVisible(turnOffFinder);
    await tester.pumpAndSettle();
    final turnOffButton = tester.widget<TextButton>(turnOffFinder);
    final palette = tester.element(turnOffFinder).palette;
    expect(turnOffButton.style?.foregroundColor?.resolve({}), palette.dangerText);
    await _tap(tester, turnOffFinder);
    expect(app.settings.nutrition.isSetUp, isFalse);
  });

  testWidgets('onboarding with lb: height is feet and inches; untouched it stays exact, typed it is stored in cm',
      (tester) async {
    final app = await pumpApp(tester);
    await app.settings.setUnit(WeightUnit.lb);
    await ProfileRepository(app.db.db).save(const UserProfile(heightCm: 180));
    await app.body.add(kind: MeasurementKind.weight, value: 80, measuredAt: DateTime(2026, 1, 1));
    unawaited(_nav(tester).pushNamed(AppRoutes.nutrition, arguments: {'onboarding': true}));
    await tester.pumpAndSettle();
    expect(find.text('Height (cm)'), findsNothing);
    final feet = find.widgetWithText(TextField, 'Height'), inches = find.widgetWithText(TextField, 'Inches');
    expect(find.descendant(of: feet, matching: find.text('5')), findsOneWidget);
    expect(find.descendant(of: inches, matching: find.text('10.9')), findsOneWidget);
    await _tap(tester, find.widgetWithText(ChoiceChip, 'Male'));
    await tester.enterText(_field('Birth year'), '1990');
    await _tap(tester, find.text('Continue'));
    Future<double?> stored() async => (await ProfileRepository(app.db.db).get()).heightCm;
    expect(await stored(), 180, reason: 'not 180.09 through 5 ft 10.9 in');

    unawaited(_nav(tester).pushNamed(AppRoutes.nutrition, arguments: {'onboarding': true}));
    await tester.pumpAndSettle();
    await tester.enterText(feet, '3');
    await tester.enterText(inches, '2');
    await _tap(tester, find.text('Continue'));
    expect(find.text('From 4 ft 0 in to 8 ft 2 in'), findsOneWidget, reason: 'the limits in the shown unit');
    await tester.enterText(inches, '12');
    await _tap(tester, find.text('Continue'));
    expect(find.text('Under 12 inches'), findsOneWidget);
    await tester.enterText(feet, '6');
    await tester.enterText(inches, '0');
    await _tap(tester, find.text('Continue'));
    expect(find.byType(NutritionScreen), findsNothing);
    expect(await stored(), closeTo(182.88, 1e-9));
  });

  testWidgets("Turn off targets has the app's Undo, which puts every answer back", (tester) async {
    final app = await pumpApp(tester);
    await ProfileRepository(app.db.db).save(const UserProfile(heightCm: 170));
    await app.settings.nutrition.save(
      sex: NutritionSex.female,
      birthYear: 1990,
      activity: ActivityLevel.light,
      goal: NutritionGoal.gain,
      customCalories: 2300,
      customProteinG: 140,
    );
    unawaited(_nav(tester).pushNamed(AppRoutes.nutrition));
    await tester.pumpAndSettle();
    await _tap(tester, find.text('Turn off targets'));
    expect(find.byType(NutritionScreen), findsNothing);
    final n = app.settings.nutrition;
    expect(n.isSetUp, isFalse);
    expect(find.text('Nutrition targets turned off.'), findsOneWidget);
    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();
    expect((n.isSetUp, n.sex, n.birthYear, n.activity, n.goal, n.customCalories, n.customProteinG),
        (true, NutritionSex.female, 1990, ActivityLevel.light, NutritionGoal.gain, 2300, 140));
  });

  testWidgets('says what is missing instead of saving', (tester) async {
    final app = await pumpApp(tester);
    unawaited(_nav(tester).pushNamed(AppRoutes.nutrition));
    await tester.pumpAndSettle();
    expect(find.text('Log weight'), findsOneWidget);
    await _tap(tester, find.text('Save targets'));
    expect(find.text('Add your height, sex, and birth year in Account.'), findsNWidgets(2),
        reason: 'both the snackbar and the banner inline error');
    expect(app.settings.nutrition.isSetUp, isFalse);
    ScaffoldMessenger.of(tester.element(find.byType(NutritionScreen))).removeCurrentSnackBar();
    await tester.pageBack();
    await tester.pumpAndSettle();

    unawaited(_nav(tester).pushNamed(AppRoutes.nutrition, arguments: {'onboarding': true}));
    await tester.pumpAndSettle();
    await _tap(tester, find.text('Continue'));
    expect(find.text('Pick male or female: the estimate differs by it.'), findsOneWidget);
    ScaffoldMessenger.of(tester.element(find.byType(NutritionScreen))).removeCurrentSnackBar();
    await _tap(tester, find.widgetWithText(ChoiceChip, 'Male'));
    await tester.enterText(_field('Birth year'), '${DateTime(2026).year - 10}');
    await _tap(tester, find.text('Continue'));
    expect(find.text('Targets are for 16 and older'), findsOneWidget);
    expect(find.text('Check your birth year.'), findsOneWidget);
    expect(find.byType(NutritionScreen), findsOneWidget);
    expect(app.settings.nutrition.isSetUp, isFalse);
  });

  testWidgets('onboarding: a failed Continue shows every error at once and scrolls to the first', (tester) async {
    await pumpApp(tester, size: const Size(360, 640));
    unawaited(_nav(tester).pushNamed(AppRoutes.nutrition, arguments: {'onboarding': true}));
    await tester.pumpAndSettle();
    await _tap(tester, find.text('Continue'));
    expect(find.text('Pick male or female: the estimate differs by it.'), findsOneWidget);
    expect(find.text('Pick one'), findsOneWidget, reason: 'under the chips, which show no error');
    expect(find.text('Enter a year, like 1995'), findsOneWidget, reason: 'the fields too, in the same press');
    expect(find.text('Enter a number'), findsNWidgets(2));
    ScaffoldMessenger.of(tester.element(find.byType(NutritionScreen))).removeCurrentSnackBar();

    await _tap(tester, find.widgetWithText(ChoiceChip, 'Male'));
    expect(find.text('Pick one'), findsNothing);
    await _tap(tester, find.text('Continue'));
    expect(find.text('Add your birth year.'), findsOneWidget);
    // Scrolled back up to it, below the app bar and above the fold.
    final field = tester.getRect(_field('Birth year'));
    final view = tester.getRect(find.byType(Scrollable).first);
    expect(field.top, greaterThanOrEqualTo(view.top));
    expect(field.bottom, lessThanOrEqualTo(view.bottom));
    expect(FocusManager.instance.primaryFocus?.context?.widget, isNot(isA<EditableText>()),
        reason: 'no keyboard over the other errors');

    // Fixed as it is typed, once a Continue has failed.
    await tester.enterText(_field('Birth year'), '1990');
    await tester.pumpAndSettle();
    expect(find.text('Enter a year, like 1995'), findsNothing);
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

    await tap(find.text('Get started'));
    await tap(find.text("I've got the basics"));
    await tap(find.text('4'));
    await tap(find.text('Full gym'));
    await tap(find.text(kGoHomeLabel));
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

  testWidgets('onboarding: Skip for now, under Continue, finishes it too', (tester) async {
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

    await tap(find.text('Get started'));
    await tap(find.text("I've got the basics"));
    await tap(find.text('4'));
    await tap(find.text('Full gym'));
    await tap(find.text(kGoHomeLabel));
    expect(find.byType(NutritionScreen), findsOneWidget);
    expect(find.text('Turn off targets'), findsNothing);
    await tester.ensureVisible(find.text('Skip for now'));
    await tester.pumpAndSettle();
    expect(tester.getRect(find.text('Skip for now')).top, greaterThan(tester.getRect(find.text('Continue')).bottom),
        reason: 'under the main button');

    await tap(find.text('Skip for now'));
    expect(find.byType(NutritionScreen), findsNothing);
    expect(find.byType(MainShell), findsOneWidget);
    expect(app.training.isOnboarded, isTrue);
    expect(app.settings.nutrition.offered, isTrue);
    expect(app.settings.nutrition.isSetUp, isFalse);
  });

  testWidgets("Home's card: none without targets; with them, the calories and macros, and a tap opens them",
      (tester) async {
    final app = await pumpApp(tester);
    await ProfileRepository(app.db.db).save(const UserProfile(heightCm: 180));
    await app.body.add(kind: MeasurementKind.weight, value: 80, measuredAt: DateTime(2026, 1, 1));
    await tester.pumpAndSettle();
    expect(find.byType(HomeScreen), findsOneWidget);
    expect(find.text('Daily targets'), findsNothing, reason: 'not set up: Measures and the nudge offer them');

    await app.settings.nutrition.save(
      sex: NutritionSex.male,
      birthYear: DateTime(2026).year - 30,
      activity: ActivityLevel.moderate,
      goal: NutritionGoal.maintain,
    );
    await tester.pumpAndSettle();
    final card = find.byType(NutritionHomeCard);
    expect(find.descendant(of: card, matching: find.text('Daily targets')), findsOneWidget);
    expect(find.descendant(of: card, matching: find.text('2,760 kcal')), findsOneWidget);
    expect(find.descendant(of: card, matching: find.text('145 g protein')), findsOneWidget);
    expect(find.descendant(of: card, matching: find.textContaining('g carbs')), findsOneWidget);
    expect(find.descendant(of: card, matching: find.textContaining('g fat')), findsOneWidget);

    await _tap(tester, card);
    expect(find.byType(NutritionScreen), findsOneWidget);
    await _tap(tester, find.text('Turn off targets'));
    ScaffoldMessenger.of(tester.element(find.byType(MainShell))).removeCurrentSnackBar();
    await tester.pumpAndSettle();
    expect(find.text('Daily targets'), findsNothing, reason: 'turned off, it goes');
  });

  test('the lines on how: calories set by hand, and the floor under a deficit', () {
    const inputs = NutritionInputs(
      sex: NutritionSex.female,
      age: 60,
      heightCm: 150,
      weightKg: 45,
      activity: ActivityLevel.sedentary,
      goal: NutritionGoal.lose,
    );
    final floor = NutritionCalculator.targets(inputs);
    expect(floor.atMinimum, isTrue);
    expect(floor.calories, 1200);
    expect(
      NutritionResultsScreen.howLines(floor, inputs,
          unit: WeightUnit.kg, customCalories: false, customProtein: false),
      contains("1,200 kcal is the lowest target to set without a professional's advice."),
    );
    final own = NutritionCalculator.targets(inputs, customCalories: 1800, customProteinG: 100);
    expect(own.atMinimum, isFalse);
    expect(
      NutritionResultsScreen.howLines(own, inputs, unit: WeightUnit.kg, customCalories: true, customProtein: true),
      containsAll(['Your calories are the ones you set.', 'Protein is the amount you set.']),
    );
  });
}
