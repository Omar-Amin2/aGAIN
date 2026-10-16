// Arabic on the screens the main audit (arabic_screens_test) doesn't open:
// first launch, the workout summary, Pro's screens once Pro is on sale, the
// exercise library and a library exercise's page (owner, 13 Oct: "check the
// rest of the app as well"), the level-up lines, and ending or deleting a
// program, whose sentences used to have English glued in.
import 'dart:async';


import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/app_routes.dart';
import 'package:workout_tracker/data/onboarding_questions.dart';
import 'package:workout_tracker/data/starter_programs.dart';
import 'package:workout_tracker/l10n/l10n.dart';
import 'package:workout_tracker/models/experience_level.dart';
import 'package:workout_tracker/screens/main_shell.dart';
import 'package:workout_tracker/screens/exercise_detail_screen.dart';
import 'package:workout_tracker/screens/insights_plus_screen.dart';
import 'package:workout_tracker/screens/pro_screen.dart';
import 'package:workout_tracker/screens/workout_summary_screen.dart';
import 'package:workout_tracker/services/level_advisor.dart';
import 'package:workout_tracker/services/program_installer.dart';
import 'package:workout_tracker/state/settings_controller.dart';
import 'package:workout_tracker/utils/units.dart';
import 'package:workout_tracker/widgets/level_up_card.dart';
import 'package:workout_tracker/widgets/program_sheets.dart';

import '../support/arabic_audit.dart';
import '../support/harness.dart';
import '../support/workouts.dart';

const _arabic = {SettingsController.languageKey: 'arabic'};

void main() {
  setUpAll(() async => L10n.init());
  tearDown(L10n.reset);

  final report = <String, List<String>>{};
  Future<void> look(WidgetTester tester, String screen) async {
    void read(String where) {
      final english = englishOnScreen(tester);
      if (english.isNotEmpty) report[where] = english;
    }

    read(screen);
    final scrollables = find.byType(Scrollable);
    if (scrollables.evaluate().isNotEmpty) {
      await tester.drag(scrollables.first, const Offset(0, -4000), warnIfMissed: false);
      await tester.pumpAndSettle();
      read('$screen (end)');
    }
  }

  String lines() => [
        for (final MapEntry(:key, :value) in report.entries) ...['## $key', ...value.map((t) => '  $t')],
      ].join('\n');

  setUp(report.clear);

  testWidgets('first launch shows Arabic', (tester) async {
    await pumpApp(tester, onboarded: false, prefs: _arabic);
    expect(L10n.isArabic, isTrue);
    await look(tester, 'welcome');
    final nav = tester.state<NavigatorState>(find.byType(Navigator).first);
    nav.pushNamed(AppRoutes.onboardingQuestion);
    await tester.pumpAndSettle();
    await look(tester, 'onboarding question');
    // Q2 for a Beginner on 6 days: the chips, Continue and the rotation note.
    for (final answer in [tr("I'm new"), '6']) {
      await tester.ensureVisible(find.text(answer));
      await tester.pumpAndSettle();
      await tester.tap(find.text(answer));
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();
    }
    expect(find.text(tr(kBeginnerRotationNote)), findsOneWidget);
    await look(tester, 'onboarding Q2, a Beginner on 6 days');
    expect(report, isEmpty, reason: 'English left on screen in Arabic:\n${lines()}');
  });

  testWidgets('the workout summary, Pro on sale, Insights+ and the starter plans show Arabic', (tester) async {
    final app = await pumpApp(tester, librarySeed: bundledLibrary, proOnSale: true, prefs: _arabic);
    app.billing.grantLifetime();
    await app.pro.refresh();
    final routines = await savePushPullLegs(app);
    final done = await logFinished(app, routines.first, ago: const Duration(days: 1));
    await tester.pumpAndSettle();
    final nav = tester.state<NavigatorState>(find.byType(Navigator).first);

    nav.pushNamed(AppRoutes.workoutSummary, arguments: WorkoutSummaryScreen.arguments(done.id));
    await tester.pumpAndSettle();
    await look(tester, 'workout summary');
    nav.pop();
    await tester.pumpAndSettle();

    for (final (name, screen) in <(String, Widget)>[
      ('Pro', const ProScreen()),
      ('Insights+', const InsightsPlusScreen()),
    ]) {
      nav.push(MaterialPageRoute<void>(builder: (_) => screen));
      await tester.pumpAndSettle();
      await look(tester, name);
      nav.pop();
      await tester.pumpAndSettle();
    }

    nav.pushNamed(AppRoutes.programs);
    await tester.pumpAndSettle();
    await look(tester, 'starter plans, Pro on sale');
    nav.pop();
    await tester.pumpAndSettle();
    expect(report, isEmpty, reason: 'English left on screen in Arabic:\n${lines()}');
  });

  testWidgets('the exercise library and a library exercise show Arabic', (tester) async {
    await pumpApp(tester, librarySeed: bundledLibrary, prefs: _arabic);
    final nav = tester.state<NavigatorState>(find.byType(Navigator).first);
    nav.pushNamed(AppRoutes.library);
    await tester.pumpAndSettle();
    await look(tester, 'library');
    nav.pop();
    await tester.pumpAndSettle();
    // A core library exercise (one with an Arabic name, steps and tips).
    for (final tab in ExerciseDetailTab.values) {
      nav.pushNamed(AppRoutes.exerciseDetail, arguments: {'exerciseId': 'fedb-Barbell_Curl', 'tab': tab});
      await tester.pumpAndSettle();
      await look(tester, 'Barbell Curl, ${tab.name}');
      nav.pop();
      await tester.pumpAndSettle();
    }
    expect(report, isEmpty, reason: 'English left on screen in Arabic:\n${lines()}');
  });

  testWidgets('the level-up lines, and ending or deleting a program, are whole Arabic sentences',
      (tester) async {
    final app = await pumpApp(tester, librarySeed: bundledLibrary, prefs: _arabic);
    // Two letters count: "3 of 6" and "in" were glued in.
    final latin = RegExp(r'[A-Za-z]{2,}');
    String nameOf(String id) => app.library.find(id)?.displayName ?? id;
    final toward = LevelReadiness(
        from: ExperienceLevel.beginner, to: ExperienceLevel.intermediate, since: DateTime(2026), weeks: 3, workouts: 8);
    final ready = LevelReadiness(
        from: ExperienceLevel.intermediate,
        to: ExperienceLevel.advanced,
        since: DateTime(2026),
        weeks: 18,
        workouts: 45,
        workingSets: 100,
        rpeSets: 62);
    for (final line in [
      levelReadinessLine(toward, nameOf: nameOf),
      levelReadinessLine(ready, nameOf: nameOf),
      levelUpEvidence(ready, nameOf: nameOf),
    ]) {
      expect(latin.hasMatch(line.replaceAll('RPE', '')), isFalse, reason: line);
    }

    void screen(String where) {
      final english = englishOnScreen(tester);
      if (english.isNotEmpty) report[where] = english;
    }

    final installed = await ProgramInstaller(routines: app.routines, findExercise: app.library.find)
        .install(StarterPrograms.starterFullBody, WeightUnit.kg);
    await tester.pumpAndSettle();
    final shell = tester.element(find.byType(MainShell));
    unawaited(confirmEndProgram(shell, installed.program));
    await tester.pumpAndSettle();
    screen('End program');
    await tester.tap(find.text(tr('End program')).last);
    await tester.pumpAndSettle();
    screen('End program, its snackbar');
    ScaffoldMessenger.of(shell).removeCurrentSnackBar();
    await tester.pumpAndSettle();

    unawaited(confirmDeleteProgram(shell, installed.program));
    await tester.pumpAndSettle();
    screen('Delete program');
    await tester.tap(find.text(tr('Delete its routines too')));
    await tester.pumpAndSettle();
    await tester.tap(find.text(tr('Delete program')).last);
    await tester.pumpAndSettle();
    screen('Delete program, its snackbar');
    expect(report, isEmpty, reason: 'English left on screen in Arabic:\n${lines()}');
  });
}
