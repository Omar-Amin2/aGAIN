// Arabic on the screens the main audit (arabic_screens_test) doesn't open:
// first launch, the workout summary, Pro's screens once Pro is on sale, the
// exercise library and a library exercise's page (owner, 13 Oct: "check the
// rest of the app as well").
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/app_routes.dart';
import 'package:workout_tracker/l10n/l10n.dart';
import 'package:workout_tracker/models/experience_level.dart';
import 'package:workout_tracker/models/feature.dart';
import 'package:workout_tracker/screens/exercise_detail_screen.dart';
import 'package:workout_tracker/screens/insights_plus_screen.dart';
import 'package:workout_tracker/screens/pro_screen.dart';
import 'package:workout_tracker/screens/workout_summary_screen.dart';
import 'package:workout_tracker/state/settings_controller.dart';
import 'package:workout_tracker/widgets/adaptive.dart';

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

  // The main audit opens Training with nothing custom, so the count line
  // reads "Everything follows …" and the reset dialog never opens.
  testWidgets("Training's custom count and its reset dialog show Arabic, for 2 and for 1", (tester) async {
    final app = await pumpApp(tester, prefs: _arabic);
    await app.training.setFlag(Feature.formCues, true);
    await app.settings.setEffortScale(EffortScale.rir);
    final nav = tester.state<NavigatorState>(find.byType(Navigator).first);
    nav.pushNamed(AppRoutes.trainingSettings);
    await tester.pumpAndSettle();
    final reset = find.widgetWithText(AdaptiveTextButton, tr('Reset to {0} defaults', [ExperienceLevel.intermediate.label]));
    for (final count in [2, 1]) {
      if (count == 1) await app.settings.clearEffortScale();
      await tester.pumpAndSettle();
      await look(tester, 'Training, $count custom');
      await tester.ensureVisible(reset);
      await tester.tap(reset);
      await tester.pumpAndSettle();
      await look(tester, 'the reset dialog, $count custom');
      await tester.tap(find.text(tr('Cancel')));
      await tester.pumpAndSettle();
    }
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
}
