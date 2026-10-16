// Arabic on the screens the main audit (arabic_screens_test) doesn't open:
// first launch, the workout summary, Pro's screens once Pro is on sale, the
// exercise library and a library exercise's page (owner, 13 Oct: "check the
// rest of the app as well").
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/app_routes.dart';
import 'package:workout_tracker/l10n/l10n.dart';
import 'package:workout_tracker/models/goal.dart';
import 'package:workout_tracker/screens/exercise_detail_screen.dart';
import 'package:workout_tracker/screens/home_screen.dart';
import 'package:workout_tracker/screens/insights_plus_screen.dart';
import 'package:workout_tracker/screens/pro_screen.dart';
import 'package:workout_tracker/screens/workout_summary_screen.dart';
import 'package:workout_tracker/state/settings_controller.dart';
import 'package:workout_tracker/widgets/glass_nav_bar.dart';
import 'package:workout_tracker/widgets/program_sheets.dart';
import 'package:workout_tracker/widgets/session/exercise_card.dart';
import 'package:workout_tracker/widgets/session/session_actions.dart';
import 'package:workout_tracker/widgets/session/set_dock.dart';
import 'package:workout_tracker/widgets/session_tile.dart';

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

  testWidgets("a Beginner's Home shows Arabic: the plan cards and this week's bar (F205)", (tester) async {
    // No data: the large plan card leads.
    await pumpApp(tester, prefs: {..._arabic, 'training.level': 'beginner'});
    expect(find.text('ابدأ بخطة'), findsOneWidget);
    await look(tester, 'Beginner Home, fresh install');
    await tester.pumpWidget(const SizedBox());

    // Their own routines, no plan: the compact card and the weekly bar.
    final app = await pumpApp(tester, prefs: {..._arabic, 'training.level': 'beginner'});
    final [push, _, _] = await savePushPullLegs(app);
    await app.goals.add(type: GoalType.weeklySessionCount, targetValue: 1);
    await logFinished(app, push, ago: const Duration(minutes: 90));
    await tester.pumpAndSettle();
    expect(find.text('ابدأ بخطة'), findsOneWidget);
    await look(tester, 'Beginner Home, own routines');
    // "of" is two letters, under the audit's word length.
    expect(find.textContaining(' of '), findsNothing);
    expect(find.bySemanticsLabel(RegExp('^هذا الأسبوع: .*، تم بلوغ الهدف\$')), findsOneWidget);
    expect(report, isEmpty, reason: 'English left on screen in Arabic:\n${lines()}');
  });

  testWidgets("a set's removal, the minimised bar, History's delete and End program show Arabic (F171, F176)",
      (tester) async {
    final s = await pumpSession(tester, prefs: _arabic);
    await tester.tap(find.byType(LogSetButton));
    await tester.pump();
    s.rest.skip();
    await tester.pumpAndSettle();
    // A set taken out of the table: its Undo snackbar.
    removeSetWithUndo(tester.element(find.byType(SessionExerciseCard).first), s.controller.exercises.single, 3);
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.text('تمت إزالة المجموعة 3'), findsOneWidget);
    await look(tester, 'set removed');

    // Minimised, a set saved: no "started today" on the bar.
    await tester.tap(find.byTooltip(tr('Minimise workout')));
    await tester.pumpAndSettle();
    expect(find.textContaining('بدأ اليوم'), findsNothing, reason: 'started today');
    await look(tester, 'workout bar');

    // End program: its question and its snackbar.
    final [push, pull, legs] = await savePushPullLegs(s.app);
    // Named with the seed's own words, which stay as typed.
    final program = await s.app.routines.createProgram('Push Pull Legs', [push.id, pull.id, legs.id]);
    await tester.pumpAndSettle();
    unawaited(confirmEndProgram(tester.element(find.byType(HomeScreen)), program));
    await tester.pumpAndSettle();
    await look(tester, 'End program?');
    await tester.tap(find.text(tr('End program')).last);
    await tester.pump(const Duration(milliseconds: 600));
    await look(tester, 'program ended');
    await tester.pumpAndSettle();

    // History's Delete workout: its question's buttons.
    await logFinished(s.app, push, ago: const Duration(days: 1));
    await tester.pumpAndSettle();
    await tester.tap(find.descendant(of: find.byType(GlassNavBar), matching: find.text(tr('History'))));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(SessionTile).first);
    await tester.pumpAndSettle();
    final delete = find.text(tr('Delete workout'));
    await tester.ensureVisible(delete);
    await tester.pumpAndSettle();
    await tester.tap(delete);
    await tester.pumpAndSettle();
    expect(find.text(tr('Delete workout?')), findsOneWidget);
    expect(find.text('Delete'), findsNothing, reason: 'its button in Arabic');
    await look(tester, 'Delete workout?');
    expect(report, isEmpty, reason: 'English left on screen in Arabic:\n${lines()}');
  });
}
