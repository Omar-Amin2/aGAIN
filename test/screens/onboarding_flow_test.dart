// Onboarding (roadmap §4.5, §4.11, §4.13): Welcome's three questions and the
// plan page, the cold-start tap budget, Experienced and Skip, back keeping
// answers, the unit default, no pricing text, the installer's prefetch, and
// the edge cases of a kill mid-way and a failed install.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart' show Database;
import 'package:workout_tracker/data/onboarding_questions.dart';
import 'package:workout_tracker/data/starter_programs.dart';
import 'package:workout_tracker/db/repositories/program_repository.dart';
import 'package:workout_tracker/models/exercise.dart';
import 'package:workout_tracker/models/experience_level.dart';
import 'package:workout_tracker/models/goal.dart';
import 'package:workout_tracker/models/program.dart';
import 'package:workout_tracker/screens/active_session_screen.dart';
import 'package:workout_tracker/screens/main_shell.dart';
import 'package:workout_tracker/screens/nutrition_screen.dart';
import 'package:workout_tracker/screens/onboarding/onboarding_question_page.dart';
import 'package:workout_tracker/screens/onboarding/plan_preview_page.dart';
import 'package:workout_tracker/screens/program_editor_screen.dart';
import 'package:workout_tracker/screens/program_picker_screen.dart';
import 'package:workout_tracker/screens/welcome_screen.dart';
import 'package:workout_tracker/services/pro_offers.dart';
import 'package:workout_tracker/services/demo_service.dart';
import 'package:workout_tracker/services/program_installer.dart';
import 'package:workout_tracker/state/nutrition_profile.dart';
import 'package:workout_tracker/utils/units.dart';
import 'package:workout_tracker/widgets/buttons.dart';
import 'package:workout_tracker/widgets/program_sheets.dart' show TrainingMaxSheet;
import 'package:workout_tracker/widgets/rest_alert_cards.dart';

import '../support/harness.dart';

/// Offline demo frames that record each prefetch.
class _RecordingDemos extends DemoService {
  _RecordingDemos()
      : super(Directory(p.join(Directory.systemTemp.path, 'wt_onboarding_demos')),
            MockClient((_) async => http.Response('', 404)));

  final calls = <Set<String>>[];

  @override
  Future<void> prefetch(Iterable<Exercise> exercises) {
    calls.add({for (final e in exercises) e.id});
    return super.prefetch(exercises);
  }
}

/// A program repository whose enroll fails, as a full disk would.
class _FailingPrograms extends ProgramRepository {
  _FailingPrograms(super.db);

  @override
  Future<void> enroll(Program program, List<ProgramDay> days) async =>
      throw StateError('disk full (test)');
}

/// Onboarding's nutrition step not yet offered, as on a real first launch
/// (the harness turns it off): no Start may meet it (roadmap §4.5).
const _nutritionToOffer = {NutritionProfile.offeredKey: false};

/// The pricing words no onboarding page may show (roadmap §4.5).
final _pricing = RegExp(r'pro\b|premium|trial|subscribe|upgrade', caseSensitive: false);

const _timeZoneChannel = MethodChannel('flutter_timezone');

/// The phone's time zone, as the platform reports it.
void _timeZone(WidgetTester tester, String zone) {
  final messenger = tester.binding.defaultBinaryMessenger;
  messenger.setMockMethodCallHandler(_timeZoneChannel, (_) async => zone);
  addTearDown(() => messenger.setMockMethodCallHandler(_timeZoneChannel, null));
}

void _locale(WidgetTester tester, Locale locale) {
  tester.platformDispatcher.localeTestValue = locale;
  tester.platformDispatcher.localesTestValue = [locale];
  addTearDown(tester.platformDispatcher.clearLocaleTestValue);
  addTearDown(tester.platformDispatcher.clearLocalesTestValue);
}

/// Taps, counting each, and lets an answer's 250 ms advance finish. The
/// keyboard must never show on the way, only once a tap [toEditor] opens
/// the program editor: a new program asks for its name first (UX round 1).
class _Taps {
  _Taps(this.tester);
  final WidgetTester tester;
  int count = 0;

  Future<void> call(Finder finder, {bool settle = true, bool toEditor = false}) async {
    await tester.ensureVisible(finder);
    await tester.pumpAndSettle();
    await tester.tap(finder);
    count++;
    await tester.pump(OnboardingQuestionPage.advanceDelay);
    if (settle) await tester.pumpAndSettle();
    if (toEditor) {
      expect(tester.testTextInput.isVisible, isTrue, reason: "the new program's name");
      final field = tester.widget<EditableText>(
          find.descendant(of: find.byType(ProgramEditorScreen), matching: find.byType(EditableText)).first);
      expect(field.focusNode.hasFocus, isTrue);
    } else {
      expect(tester.testTextInput.isVisible, isFalse, reason: 'no keyboard, ever');
    }
  }
}

/// Every piece of text on screen, and every semantics label.
List<String> _texts(WidgetTester tester) => [
      for (final t in tester.widgetList<RichText>(find.byType(RichText))) t.text.toPlainText(),
      for (final s in tester.widgetList<Semantics>(find.byType(Semantics)))
        if (s.properties.label case final String label) label,
    ];

Finder _checked(String label) => find.byWidgetPredicate((w) =>
    w is Semantics &&
    (w.properties.label?.startsWith(label) ?? false) &&
    w.properties.checked == true);

void main() {
  Future<AppHarness> fresh(WidgetTester tester,
          {Map<String, Object> prefs = const {},
          DemoService? demos,
          ProgramRepository Function(Database db)? programs,
          Size size = phoneSize}) =>
      pumpApp(tester,
          onboarded: false,
          prefs: prefs,
          librarySeed: bundledLibrary,
          demos: demos,
          size: size,
          programRepository: programs);

  testWidgets('cold start to a logged set: 7 taps, no keyboard (the OS prompt faked)',
      (tester) async {
    final demos = _RecordingDemos();
    final app = await fresh(tester, demos: demos, prefs: _nutritionToOffer);
    final tap = _Taps(tester);
    expect(find.byType(WelcomeScreen), findsOneWidget);

    await tap(find.text('Get started'));
    expect(find.text('How much have you lifted before?'), findsOneWidget);
    expect(app.training.onboardingStarted, isTrue);
    await tap(find.text("I'm new"));
    expect(find.text('How many days a week can you train?'), findsOneWidget);
    await tap(find.text('3'));
    expect(find.text('Where do you train?'), findsOneWidget);
    await tap(find.text('Full gym'));
    expect(find.byType(PlanPreviewPage), findsOneWidget);
    expect(find.textContaining('Starter Full Body'), findsOneWidget);

    await tap(find.text('Start Full Body A now'));
    // The OS notification prompt, answered Allow by the fake.
    expect(app.alerts.permissionRequests, 1);
    tap.count++;
    expect(find.byType(NutritionScreen), findsNothing, reason: 'the targets wait for Home');
    expect(find.byType(ActiveSessionScreen), findsOneWidget);
    final session = tester.widget<ActiveSessionScreen>(find.byType(ActiveSessionScreen)).controller;
    final program = app.routines.activeProgram!;
    expect(program.templateId, 'beg_full_body');
    expect(session.session.routineId, app.routines.routinesIn(program.id).first.id,
        reason: 'Full Body A, day 0');

    await tap(find.text('Log set 1'), settle: false);
    await tester.pump(const Duration(milliseconds: 500));
    expect(tap.count, lessThanOrEqualTo(7));
    expect(await app.db.db.query('set_entries'), hasLength(1), reason: 'set 1 is logged');

    // What Start did, in order.
    expect(app.training.isOnboarded, isTrue);
    expect(app.training.level, ExperienceLevel.beginner);
    expect((app.training.daysPerWeek, app.training.equipment), (3, EquipmentAccess.gym));
    expect(app.goals.goals.map((g) => (g.type, g.targetValue)), [(GoalType.weeklySessionCount, 3.0)]);
    expect(app.routines.routinesIn(program.id).map((r) => r.name), ['Full Body A', 'Full Body B']);
    expect(demos.calls.last, StarterPrograms.starterFullBody.exerciseIds,
        reason: "the installer prefetched the program's how-to pictures");
    expect(app.settings.unitChosen, isTrue);
    expect(app.settings.nutrition.offered, isFalse, reason: "still to offer, on Home's card");
  });

  testWidgets('Experienced reaches the plan page in 2 taps; Start freeform workout is the 3rd',
      (tester) async {
    final app = await fresh(tester, prefs: _nutritionToOffer);
    final tap = _Taps(tester);
    await tap(find.text('Get started'));
    await tap(find.text("I'm experienced"));
    expect(tap.count, 2);
    expect(find.byType(PlanPreviewPage), findsOneWidget);
    for (final offer in ['Start freeform workout', 'Create a program', 'Browse starter plans']) {
      expect(find.text(offer), findsOneWidget, reason: offer);
    }
    expect(find.text('Weight units'), findsOneWidget, reason: 'units always show');

    await tap(find.text('Start freeform workout'));
    // Nothing stands between the third tap and the workout (roadmap §4.5):
    // the plan page leaves the OS prompt to the first workout, and there
    // P4's card asks before set 1 instead of the launcher before it opens.
    expect(app.alerts.permissionRequests, 0, reason: 'no prompt before the workout');
    expect(tap.count, 3);
    expect(find.byType(NutritionScreen), findsNothing, reason: 'no form before the workout');
    expect(find.byType(ActiveSessionScreen), findsOneWidget);
    expect(find.byType(RestPermissionCard), findsOneWidget);
    expect(find.text('Hear when rest is over, even with your phone locked.'), findsOneWidget);
    await tester.tap(find.descendant(of: find.byType(RestPermissionCard), matching: find.text('Allow')));
    await tester.pumpAndSettle();
    expect(app.alerts.permissionRequests, 1, reason: "the card's Allow, once");
    final session = tester.widget<ActiveSessionScreen>(find.byType(ActiveSessionScreen)).controller;
    expect(session.isFreeform, isTrue);
    expect(app.training.level, ExperienceLevel.advanced);
    expect(app.training.isOnboarded, isTrue);
    expect(app.routines.routines, isEmpty);
    expect(app.goals.goals, isEmpty, reason: 'no weekly goal for Advanced');
    expect(app.settings.nutrition.offered, isFalse);
  });

  testWidgets('Experienced with rest alerts off: an empty workout in 3 taps, no prompt',
      (tester) async {
    final app = await fresh(tester, prefs: {'settings.restAlerts': false, ..._nutritionToOffer});
    final tap = _Taps(tester);
    await tap(find.text('Get started'));
    await tap(find.text("I'm experienced"));
    await tap(find.text('Start freeform workout'));
    expect(find.byType(ActiveSessionScreen), findsOneWidget);
    expect(tap.count, 3);
    expect(app.alerts.permissionRequests, 0);
    expect(app.settings.restAlerts, isFalse);
  });

  testWidgets("Experienced: the plan page doesn't prompt; the first workout does", (tester) async {
    final app = await fresh(tester, prefs: _nutritionToOffer);
    final tap = _Taps(tester);
    await tap(find.text('Get started'));
    await tap(find.text("I'm experienced"));
    await tap(find.text('Create a program'), toEditor: true);
    expect(find.byType(ProgramEditorScreen), findsOneWidget);
    expect(find.byType(NutritionScreen), findsNothing, reason: 'nothing before the editor either');
    expect(app.alerts.permissionRequests, 0, reason: 'no workout yet, no prompt');
    expect(app.settings.restAlerts, isTrue, reason: 'the switch was on');
    expect(app.settings.rest.permissionAsked, isFalse, reason: 'still to ask, in the first workout');
  });

  testWidgets("Experienced: Create a program opens the program editor; Browse starter plans shows that plan",
      (tester) async {
    final app = await fresh(tester);
    final tap = _Taps(tester);
    await tap(find.text('Get started'));
    await tap(find.text("I'm experienced"));
    await tap(find.text('Browse starter plans'));
    expect(find.byType(ProgramPickerScreen), findsOneWidget);
    expect(find.text('For you'), findsOneWidget);
    expect(find.text('Push Pull Legs'), findsOneWidget, reason: 'the 3-day default offers I2 first');
    await tap(find.text('PHUL'));
    expect(find.byType(PlanPreviewPage), findsOneWidget);
    expect(find.text('Start Power Upper now'), findsOneWidget);
    await tap(find.text('Back to my own log'));
    expect(find.text('Create a program'), findsOneWidget);
    await tap(find.text('Create a program'), toEditor: true);
    expect(find.byType(ProgramEditorScreen), findsOneWidget);
    expect(app.training.level, ExperienceLevel.advanced);
    expect(app.routines.programs, isEmpty);
  });

  testWidgets('5/3/1 from onboarding asks for its training maxes; backing out starts nothing',
      (tester) async {
    final app = await fresh(tester);
    final tap = _Taps(tester);
    await tap(find.text('Get started'));
    await tap(find.text("I'm experienced"));
    await tap(find.text('Browse starter plans'));
    await tap(find.text('Show all ${StarterPrograms.all.length} plans'));
    await tap(find.text('5/3/1'));
    expect(find.text('Start 5/3/1 W1 Squat now'), findsOneWidget);
    await tap(find.text('Start 5/3/1 W1 Squat now'));
    expect(find.byType(TrainingMaxSheet), findsOneWidget);
    Navigator.of(tester.element(find.byType(TrainingMaxSheet))).pop();
    await tester.pumpAndSettle();
    expect(find.byType(PlanPreviewPage), findsOneWidget);
    expect(app.routines.routines, isEmpty);
    expect(app.training.isOnboarded, isFalse);

    await tap(find.text('Start 5/3/1 W1 Squat now'));
    for (var i = 0; i < StarterPrograms.fiveThreeOne.trainingMaxLifts.length; i++) {
      await tester.tap(find.descendant(of: find.byType(TrainingMaxSheet), matching: find.text('Add')).first);
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), '100');
      await tester.tap(find.widgetWithText(TextButton, 'Save'));
      await tester.pumpAndSettle();
    }
    await tester.ensureVisible(find.text('Start 5/3/1'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Start 5/3/1'));
    await tester.pumpAndSettle();
    expect(find.byType(ActiveSessionScreen), findsOneWidget);
    expect(app.training.isOnboarded, isTrue);
    final days = app.routines.routinesIn(app.routines.activeProgram!.id);
    expect(days.first.name, '5/3/1 W1 Squat');
    for (final day in days.take(4)) {
      expect(app.routines.itemsFor(day.id).first.trainingMaxKg, 100, reason: day.name);
    }
  });

  testWidgets('Skip on any page keeps the answers: no program, goal or prompt, on Home', (tester) async {
    const said = "You're on Intermediate. Change features any time in Settings › Workout.";
    for (final depth in [0, 1, 2, 3]) {
      final app = await fresh(tester);
      final tap = _Taps(tester);
      await tap(find.text('Get started'));
      if (depth >= 1) await tap(find.text("I'm new"));
      if (depth >= 2) await tap(find.text('4'));
      if (depth >= 3) await tap(find.text('No equipment'));
      if (depth >= 3) expect(find.byType(PlanPreviewPage), findsOneWidget, reason: 'Skip on the plan');
      await tap(find.text('Skip'));
      expect(find.byType(MainShell), findsOneWidget, reason: 'Skip at $depth');
      expect(app.training.isOnboarded, isTrue);
      // Today's app only when nothing was answered, and then it says so.
      expect(app.training.level, depth == 0 ? ExperienceLevel.intermediate : ExperienceLevel.beginner,
          reason: 'Skip at $depth');
      expect(find.text(said), depth == 0 ? findsOneWidget : findsNothing, reason: 'Skip at $depth');
      // It leaves by itself: it covers the buttons at the bottom of the screen.
      await tester.pump(const Duration(seconds: 11));
      await tester.pumpAndSettle();
      expect(find.text(said), findsNothing, reason: 'gone after a while, Skip at $depth');
      if (depth >= 2) expect(app.training.daysPerWeek, 4);
      if (depth >= 3) expect(app.training.equipment, EquipmentAccess.none);
      expect(app.routines.routines, isEmpty);
      expect(app.routines.programs, isEmpty);
      expect(app.goals.goals, isEmpty);
      expect(app.alerts.permissionRequests, 0, reason: 'nothing asked on the way');
      // Nothing chosen, so no "Your plan is ready." (ProOffers).
      expect(app.training.planChosenAt, isNull);
      await tester.pumpWidget(const SizedBox());
    }
  });

  testWidgets("Experienced, then Skip on the plan: Advanced, with the unit the page shows", (tester) async {
    _timeZone(tester, 'Africa/Cairo');
    final app = await fresh(tester);
    final tap = _Taps(tester);
    await tap(find.text('Get started'));
    await tap(find.text("I'm experienced"));
    await tap(find.text('lb'));
    await tap(find.text('Skip'));
    expect(find.byType(MainShell), findsOneWidget);
    expect(app.training.level, ExperienceLevel.advanced, reason: 'not taken down to Intermediate');
    expect(app.settings.unit, WeightUnit.lb, reason: 'the lifter picked lb over the kg shown');
    expect(app.routines.programs, isEmpty);
    expect(app.goals.goals, isEmpty);
    expect(app.alerts.permissionRequests, 0);
  });

  testWidgets("Skip takes the phone's unit, as the plan page would, unless one was chosen", (tester) async {
    for (final (zone, prefs, unit) in [
      ('America/New_York', const <String, Object>{}, WeightUnit.lb),
      ('Africa/Cairo', const <String, Object>{}, WeightUnit.kg),
      ('America/New_York', const <String, Object>{'settings.unit': 'kg'}, WeightUnit.kg),
    ]) {
      _timeZone(tester, zone);
      _locale(tester, const Locale('en', 'US'));
      final app = await fresh(tester, prefs: prefs);
      final tap = _Taps(tester);
      await tap(find.text('Get started'));
      await tap(find.text('Skip'));
      expect(app.settings.unit, unit, reason: '$zone $prefs');
      await tester.pumpWidget(const SizedBox());
    }
  });

  testWidgets('system back keeps the answers given; Change answers starts afresh', (tester) async {
    final semantics = tester.ensureSemantics();
    await fresh(tester);
    final tap = _Taps(tester);
    await tap(find.text('Get started'));
    await tap(find.text("I'm new"));
    await tap(find.text('4'));
    expect(find.text('Where do you train?'), findsOneWidget);

    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.text('How many days a week can you train?'), findsOneWidget);
    expect(_checked('4 days a week'), findsOneWidget, reason: 'Q2 still shows 4');
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.text('How much have you lifted before?'), findsOneWidget);
    expect(_checked("I'm new"), findsOneWidget, reason: 'Q1 still shows New');
    expect(tester.getSemantics(find.text("I'm new")),
        matchesSemantics(
          label: "I'm new. Under 6 months, or no fixed plan",
          hasEnabledState: true,
          isEnabled: true,
          hasCheckedState: true,
          isChecked: true,
          isInMutuallyExclusiveGroup: true,
          isSelected: true,
          hasSelectedState: true,
          hasTapAction: true,
        ));

    // Forward again to the plan, then Change answers: a fresh Q1 over Welcome.
    await tap(find.text("I'm new"));
    await tap(find.text('3'));
    await tap(find.text('Dumbbells at home'));
    expect(find.textContaining('Dumbbell Basics'), findsOneWidget);
    await tap(find.text('Change answers'));
    expect(find.text('How much have you lifted before?'), findsOneWidget);
    expect(_checked("I'm new"), findsNothing, reason: 'cleared');
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.byType(WelcomeScreen), findsOneWidget, reason: 'only Welcome under it');
    semantics.dispose();
  });

  testWidgets("a Beginner picking 5 or 6 days reads the rotation note, then Continue",
      (tester) async {
    await fresh(tester);
    final tap = _Taps(tester);
    await tap(find.text('Get started'));
    await tap(find.text("I'm new"));
    await tap(find.text('6'));
    expect(find.text(kBeginnerRotationNote), findsOneWidget);
    expect(find.text('How many days a week can you train?'), findsOneWidget, reason: 'it waits');
    await tap(find.text('Continue'));
    expect(find.text('Where do you train?'), findsOneWidget);
    // An Intermediate isn't held.
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tap(find.text("I've got the basics"));
    await tap(find.text('6'));
    expect(find.text(kBeginnerRotationNote), findsNothing);
    expect(find.text('Where do you train?'), findsOneWidget);
  });

  testWidgets('the units default: kg in Cairo even on English (US); lb in New York; kg in London',
      (tester) async {
    Future<void> toPlan() async {
      final tap = _Taps(tester);
      await tap(find.text('Get started'));
      await tap(find.text("I'm new"));
      await tap(find.text('3'));
      await tap(find.text('Full gym'));
    }

    WeightUnit shown() => tester
        .widget<SegmentedButton<WeightUnit>>(find.byType(SegmentedButton<WeightUnit>))
        .selected
        .single;

    for (final (zone, locale, unit, press) in [
      ('Africa/Cairo', const Locale('en', 'US'), WeightUnit.kg, '3 × 8–12 · 40 kg'),
      ('America/New_York', const Locale('en', 'US'), WeightUnit.lb, '3 × 8–12 · 80 lb'),
      ('Europe/London', const Locale('en', 'GB'), WeightUnit.kg, '3 × 8–12 · 40 kg'),
      ('Asia/Yangon', const Locale('my', 'MM'), WeightUnit.kg, '3 × 8–12 · 40 kg'),
    ]) {
      _timeZone(tester, zone);
      _locale(tester, locale);
      final app = await fresh(tester);
      await toPlan();
      // The start weights show in the day's exercises.
      await tester.tap(find.text('Full Body A'));
      await tester.pumpAndSettle();
      expect(shown(), unit, reason: '$zone $locale');
      expect(find.text(press), findsOneWidget, reason: 'the leg press in $unit');
      expect(app.settings.unitChosen, isFalse, reason: 'nothing stored before Start');
      await tester.pumpWidget(const SizedBox());
    }
  });

  testWidgets('a chosen unit wins over the default, and the picker writes it on Start',
      (tester) async {
    _timeZone(tester, 'Africa/Cairo');
    final app = await fresh(tester, prefs: {'settings.unit': 'lb'});
    final tap = _Taps(tester);
    await tap(find.text('Get started'));
    await tap(find.text("I'm new"));
    await tap(find.text('3'));
    await tap(find.text('Full gym'));
    await tap(find.text('Full Body A'));
    expect(find.text('3 × 8–12 · 80 lb'), findsOneWidget);
    await tap(find.text('kg'));
    expect(find.text('3 × 8–12 · 40 kg'), findsOneWidget);
    await tap(find.text(kGoHomeLabel));
    expect(app.settings.unit, WeightUnit.kg);
    final day0 = app.routines.routinesIn(app.routines.activeProgram!.id).first;
    expect(app.routines.itemsFor(day0.id).first.targetWeight, 40);
  });

  testWidgets("I'll start at the gym: the plan is saved and Home shows, no workout",
      (tester) async {
    final app = await fresh(tester);
    final tap = _Taps(tester);
    await tap(find.text('Get started'));
    await tap(find.text("I've got the basics"));
    await tap(find.text('4'));
    await tap(find.text('Full gym'));
    expect(find.textContaining('Upper/Lower'), findsOneWidget, reason: 'I1 for 4 days');
    expect(find.textContaining('Your working weight'), findsNothing, reason: 'not on every row (owner, 21 Oct)');
    await tap(find.text(kGoHomeLabel));
    expect(find.byType(MainShell), findsOneWidget);
    expect(find.byType(ActiveSessionScreen), findsNothing);
    expect(app.training.level, ExperienceLevel.intermediate);
    expect(app.routines.routinesIn(app.routines.activeProgram!.id).map((r) => r.name),
        ['Upper A', 'Lower A', 'Upper B', 'Lower B']);
    expect(app.goals.goals.single.targetValue, 4);
    expect(app.alerts.permissionRequests, 1, reason: 'the alert switch was on');
  });

  testWidgets("Pro on sale: Home offers it once, right after onboarding, with Not now (ProOffers)",
      (tester) async {
    final app = await pumpApp(tester, onboarded: false, proOnSale: true);
    app.billing.yearlyTrialDays = 7;
    final tap = _Taps(tester);
    await tap(find.text('Get started'));
    await tap(find.text("I've got the basics"));
    await tap(find.text('4'));
    await tap(find.text('Full gym'));
    expect(find.text('Your plan is ready.'), findsNothing, reason: 'never inside onboarding');
    await tap(find.text(kGoHomeLabel));
    expect(find.byType(MainShell), findsOneWidget);
    expect(find.text('Your plan is ready.'), findsOneWidget);
    expect(find.text('Try 7 days free'), findsOneWidget, reason: "the yearly plan's trial");
    expect(find.textContaining('7 days free, then '), findsOneWidget, reason: "the store's own price");
    await tester.tap(find.text('Not now'));
    await tester.pumpAndSettle();
    expect(find.text('Your plan is ready.'), findsNothing);
    expect(app.pro.proOffers.shownAt(ProEntry.onboarding), isNotNull);
    expect(app.training.planChosenAt, isNotNull);
    // Back to Home from another tab, and from a screen over the tabs: once only.
    await tester.tap(find.text('Programs'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Home'));
    await tester.pumpAndSettle();
    expect(find.text('Your plan is ready.'), findsNothing);
  });

  testWidgets("Start now: the offer waits while the workout is open", (tester) async {
    final app = await pumpApp(tester, onboarded: false, proOnSale: true);
    final tap = _Taps(tester);
    await tap(find.text('Get started'));
    await tap(find.text("I've got the basics"));
    await tap(find.text('4'));
    await tap(find.text('Full gym'));
    await tap(find.text('Start Upper A now'));
    expect(find.byType(ActiveSessionScreen), findsOneWidget);
    expect(find.text('Your plan is ready.'), findsNothing);
    expect(app.pro.proOffers.shownAt(ProEntry.onboarding), isNull);
  });

  testWidgets('Alerts off: no OS prompt, rest alerts off; an existing weekly goal stays the only one',
      (tester) async {
    final app = await fresh(tester);
    await app.goals.add(type: GoalType.weeklySessionCount, targetValue: 5);
    final tap = _Taps(tester);
    await tap(find.text('Get started'));
    await tap(find.text("I'm new"));
    await tap(find.text('2'));
    await tap(find.text('No equipment'));
    expect(find.textContaining('No-Equipment Starter'), findsOneWidget);
    await tap(find.text('Alert when rest ends'));
    await tap(find.text(kGoHomeLabel));
    expect(app.alerts.permissionRequests, 0);
    expect(app.settings.restAlerts, isFalse);
    expect(app.goals.goals.map((g) => g.targetValue), [5], reason: 'not a second weekly goal');
  });

  testWidgets('Other plans swaps the plan the page shows', (tester) async {
    final app = await fresh(tester);
    final tap = _Taps(tester);
    await tap(find.text('Get started'));
    await tap(find.text("I'm new"));
    await tap(find.text('3'));
    await tap(find.text('Full gym'));
    await tap(find.text('Other plans'));
    expect(find.text('For you'), findsOneWidget);
    expect(find.text('Barbell Basics 3×5'), findsOneWidget, reason: 'B4 is offered with B1');
    await tap(find.text('Show all ${StarterPrograms.all.length} plans'));
    await tap(find.text('Dumbbell Basics'));
    expect(find.byType(PlanPreviewPage), findsOneWidget);
    expect(find.text('Start Dumbbell A now'), findsOneWidget);
    await tap(find.text(kGoHomeLabel));
    expect(app.routines.activeProgram?.templateId, 'beg_dumbbell');
  });

  testWidgets('no onboarding page shows pricing words', (tester) async {
    final seen = <String>[];
    void collect() => seen.addAll(_texts(tester));
    await fresh(tester);
    final tap = _Taps(tester);
    await tap(find.text('Get started'));
    collect();
    await tap(find.text("I'm new"));
    collect();
    await tap(find.text('6'));
    collect();
    await tap(find.text('Continue'));
    collect();
    await tap(find.text('Full gym'));
    for (var i = 0; i < 4; i++) {
      collect();
      await tester.drag(find.byType(Scrollable).last, const Offset(0, -400));
      await tester.pumpAndSettle();
    }
    await tap(find.text('Other plans'));
    await tap(find.text('Show all ${StarterPrograms.all.length} plans'));
    for (var i = 0; i < 6; i++) {
      collect();
      await tester.drag(find.byType(Scrollable).last, const Offset(0, -500));
      await tester.pumpAndSettle();
    }
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tap(find.text('Change answers'));
    await tap(find.text("I'm experienced"));
    collect();
    expect(seen, containsAll([
      'How much have you lifted before?',
      'How many days a week can you train?',
      'Where do you train?',
      'Your plan is ready',
      'Alert when rest ends',
      'PHUL',
      'Start freeform workout',
    ]), reason: 'every page was read');
    expect(seen.where(_pricing.hasMatch), isEmpty);
    // Every plan's own words too, whichever page shows them.
    for (final t in StarterPrograms.all) {
      for (final text in [t.name, t.blurb, t.howItProgresses, ...t.days.map((d) => d.name)]) {
        expect(_pricing.hasMatch(text), isFalse, reason: text);
      }
    }
    for (final q in onboardingQuestions) {
      expect(_pricing.hasMatch('${q['title']} ${q['detail']}'), isFalse);
    }
  });

  testWidgets('the pages are named routes with their arguments', (tester) async {
    await fresh(tester);
    final tap = _Taps(tester);
    RouteSettings settingsOf(Type page) =>
        ModalRoute.of(tester.element(find.byType(page)))!.settings;
    await tap(find.text('Get started'));
    expect(settingsOf(OnboardingQuestionPage).name, '/onboarding/question');
    expect((settingsOf(OnboardingQuestionPage).arguments as Map)['index'], 0);
    await tap(find.text("I'm new"));
    final q2 = settingsOf(OnboardingQuestionPage).arguments as Map;
    expect(q2['index'], 1);
    expect(q2['answers'], {'level': 'beginner'});
    await tap(find.text('5'));
    await tap(find.text('Continue'));
    await tap(find.text('Dumbbells at home'));
    final plan = settingsOf(PlanPreviewPage);
    expect(plan.name, '/onboarding/plan');
    expect((plan.arguments as Map)['answers'], {'level': 'beginner', 'days': 5, 'equipment': 'dumbbells'});
    await tap(find.text('Other plans'));
    expect(settingsOf(ProgramPickerScreen).name, '/programs');
    expect(find.text('Dumbbell Basics'), findsOneWidget, reason: 'B2 for dumbbells');
  });

  testWidgets('closed mid-way: the app opens on question 1 again, answers gone', (tester) async {
    final app = await fresh(tester, prefs: {'training.onboardingStarted': true});
    expect(find.text('How much have you lifted before?'), findsOneWidget);
    expect(find.byType(MainShell), findsNothing, reason: 'not taken for a legacy install');
    expect(_checked("I'm new"), findsNothing);
    expect(app.training.isOnboarded, isFalse);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.byType(WelcomeScreen), findsOneWidget);
  });

  testWidgets('closed after the install but before onboarded: the same program is reused',
      (tester) async {
    final app = await fresh(tester, prefs: {'training.onboardingStarted': true});
    // The earlier run got this far: B1 installed, then the app closed.
    final earlier = await ProgramInstaller(routines: app.routines, findExercise: app.library.find)
        .install(StarterPrograms.starterFullBody, WeightUnit.kg);
    final tap = _Taps(tester);
    await tap(find.text("I'm new"));
    await tap(find.text('3'));
    await tap(find.text('Full gym'));
    await tap(find.text(kGoHomeLabel));
    expect(app.routines.programs.map((p) => p.id), [earlier.program.id]);
    expect(app.routines.routines, hasLength(2), reason: 'not installed twice');
    expect(app.training.isOnboarded, isTrue);
  });

  testWidgets('a failed install rolls back and stays on the page with a snackbar', (tester) async {
    final app = await fresh(tester, programs: (db) => _FailingPrograms(db));
    final tap = _Taps(tester);
    await tap(find.text('Get started'));
    await tap(find.text("I'm new"));
    await tap(find.text('3'));
    await tap(find.text('Full gym'));
    await tap(find.text('Start Full Body A now'));
    expect(find.text("Couldn't set up your plan. Try again."), findsOneWidget);
    expect(find.byType(PlanPreviewPage), findsOneWidget);
    expect(find.byType(ActiveSessionScreen), findsNothing);
    expect(app.routines.routines, isEmpty);
    expect(app.training.isOnboarded, isFalse);
    expect(app.goals.goals, isEmpty);
    expect(app.alerts.permissionRequests, 0);
    // And the page still works.
    expect(tester.widget<PrimaryButton>(find.widgetWithText(PrimaryButton, 'Start Full Body A now')).onPressed,
        isNotNull);
  });

  testWidgets('the plan pins both Start buttons on a phone, and keeps them together when short',
      (tester) async {
    for (final (size, pinned) in [(const Size(360, 640), true), (const Size(360, 520), false)]) {
      await fresh(tester, size: size);
      final tap = _Taps(tester);
      await tap(find.text('Get started'));
      await tap(find.text("I'm new"));
      await tap(find.text('3'));
      await tap(find.text('Full gym'));
      final scroll =
          find.descendant(of: find.byType(PlanPreviewPage), matching: find.byType(SingleChildScrollView));
      bool scrolls(String text) => find.descendant(of: scroll, matching: find.text(text)).evaluate().isNotEmpty;
      expect(scrolls('Start Full Body A now'), !pinned, reason: '$size');
      expect(scrolls(kGoHomeLabel), !pinned, reason: 'never one without the other');
      expect(scrolls('Change answers'), isTrue, reason: 'the links stay in the page');
      if (pinned) {
        expect(find.text('Start Full Body A now').hitTestable(), findsOneWidget, reason: 'no scroll to reach it');
        expect(find.text(kGoHomeLabel).hitTestable(), findsOneWidget);
      }
      await tester.pumpWidget(const SizedBox());
    }
  });

  testWidgets('every page lays out at 200% text on a 360 × 640 phone, cards 72 dp and up',
      (tester) async {
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await fresh(tester, size: const Size(360, 640));
    final tap = _Taps(tester);
    await tap(find.text('Get started'));
    expect(tester.getSize(find.ancestor(of: find.text("I'm new"), matching: find.byType(Card))).height,
        greaterThanOrEqualTo(72));
    await tap(find.text("I'm new"));
    await tap(find.text('3'));
    for (final place in ['Full gym', 'Dumbbells at home', 'No equipment']) {
      await tester.ensureVisible(find.text(place));
      expect(tester.getSize(find.ancestor(of: find.text(place), matching: find.byType(Card))).height,
          greaterThanOrEqualTo(72));
    }
    await tap(find.text('Full gym'));
    await tester.ensureVisible(find.text('Change answers'));
    await tester.pumpAndSettle();
    await tap(find.text('Other plans'));
    await tap(find.text('Show all ${StarterPrograms.all.length} plans'));
    await tester.ensureVisible(find.text('PHUL'));
    await tester.pumpAndSettle();
    // A RenderFlex overflow anywhere would have failed the test by now.
    expect(tester.takeException(), isNull);
  }, variant: TargetPlatformVariant({TargetPlatform.android, TargetPlatform.iOS}));

  testWidgets('every page meets the tap-target and label guidelines', (tester) async {
    final semantics = tester.ensureSemantics();
    Future<void> check(String page) async {
      for (final g in [androidTapTargetGuideline, iOSTapTargetGuideline, labeledTapTargetGuideline]) {
        await expectLater(tester, meetsGuideline(g), reason: '$page: ${g.description}');
      }
    }

    await fresh(tester);
    final tap = _Taps(tester);
    await tap(find.text('Get started'));
    await check('Q1');
    await tap(find.text("I'm new"));
    await check('Q2');
    await tap(find.text('3'));
    await check('Q3');
    await tap(find.text('Full gym'));
    await check('the plan');
    await tester.ensureVisible(find.text('Change answers'));
    await tester.pumpAndSettle();
    await check('the plan, scrolled');
    await tap(find.text('Other plans'));
    await check('the plans');
    semantics.dispose();
  });

  testWidgets('the equipment grid has three columns from 600 dp', (tester) async {
    await fresh(tester, size: const Size(800, 1100));
    final tap = _Taps(tester);
    await tap(find.text('Get started'));
    await tap(find.text("I'm new"));
    await tap(find.text('3'));
    final gym = tester.getRect(find.ancestor(of: find.text('Full gym'), matching: find.byType(Card)));
    final none = tester.getRect(find.ancestor(of: find.text('No equipment'), matching: find.byType(Card)));
    expect(none.top, gym.top, reason: 'one row');
    expect(none.left, greaterThan(gym.right));
  });
}
