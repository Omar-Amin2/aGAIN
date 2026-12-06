// Arabic on screen (P8 l10n): the main screens, opened in Arabic with a lifter's
// data, show no English words but names (the app's, brands, formats) and the
// lifter's own data. A string the tr() codemod missed shows up here by screen.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/screens/routines_screen.dart';
import 'package:workout_tracker/app_routes.dart';
import 'package:workout_tracker/l10n/l10n.dart';
import 'package:workout_tracker/screens/exercise_detail_screen.dart';
import 'package:workout_tracker/screens/free_promise_screen.dart';
import 'package:workout_tracker/screens/main_shell.dart';
import 'package:workout_tracker/screens/pro_screen.dart';
import 'package:workout_tracker/screens/settings_screen.dart';
import 'package:workout_tracker/state/settings_controller.dart';
import 'package:workout_tracker/widgets/glass_nav_bar.dart';

import '../support/arabic_audit.dart';
import '../support/harness.dart';
import '../support/workouts.dart';

void main() {
  setUpAll(() async => L10n.init());
  tearDown(L10n.reset);

  for (final size in [phoneSize, const Size(360, 640)]) {
    testWidgets('the main screens show Arabic, with nothing overflowing, at ${size.width.round()} dp',
      (tester) async {
    final app = await pumpApp(tester,
        size: size,
        librarySeed: bundledLibrary,
        prefs: {SettingsController.languageKey: AppLanguage.arabic.name});
    final routines = await savePushPullLegs(app);
    await logFinished(app, routines.first, ago: const Duration(days: 1));
    await tester.pumpAndSettle();
    expect(L10n.isArabic, isTrue);

    final report = <String, List<String>>{};
    void look(String screen) {
      final english = englishOnScreen(tester);
      if (english.isNotEmpty) report[screen] = english;
    }

    for (final name in ['Home', 'Programs', 'History', 'Trends', 'Measures']) {
      final page = ProgressSegment.values.asNameMap()[name.toLowerCase()];
      if (page != null) {
        await openProgress(tester, page);
      } else {
        await tester.tap(find.descendant(of: find.byType(GlassNavBar), matching: find.text(tr(name))));
        await tester.pumpAndSettle();
      }
      look(name);
      final scrollables = find.byType(Scrollable);
      if (scrollables.evaluate().isNotEmpty) {
        await tester.drag(scrollables.first, const Offset(0, -4000), warnIfMissed: false);
        await tester.pumpAndSettle();
        look('$name (end)');
      }
    }
    final nav = tester.state<NavigatorState>(find.byType(Navigator).first);
    for (final (route, args) in <(String, Object?)>[
      (AppRoutes.routineBuilder, {'routine': routines.first}),
      (AppRoutes.programEditor, null),
      (AppRoutes.exerciseDetail, {'exerciseId': 'seed-bench-press'}),
      // How to, with its steps and form tips in Arabic (owner, 13 Oct).
      (AppRoutes.exerciseDetail, {'exerciseId': 'seed-bench-press', 'tab': ExerciseDetailTab.howTo}),
      (AppRoutes.exerciseDetail, {'exerciseId': 'seed-bench-press', 'tab': ExerciseDetailTab.summary}),
      (AppRoutes.settings, null),
      (AppRoutes.trainingSettings, null),
      (AppRoutes.tips, null),
      (AppRoutes.library, null),
      (AppRoutes.programs, null),
      (AppRoutes.body, null),
      (AppRoutes.progressPhotos, null),
    ]) {
      nav.pushNamed(route, arguments: args);
      await tester.pumpAndSettle();
      look('$route ${args ?? ''}');
      // Scrolled to the end, for what is below the fold.
      final scrollables = find.byType(Scrollable);
      if (scrollables.evaluate().isNotEmpty) {
        await tester.drag(scrollables.first, const Offset(0, -4000), warnIfMissed: false);
        await tester.pumpAndSettle();
        look('$route ${args ?? ''} (end)');
      }
      nav.pop();
      await tester.pumpAndSettle();
    }

    for (final (name, screen) in <(String, Widget)>[
      ('Pro', const ProScreen()),
      ('Free promise', const FreePromiseScreen()),
      for (final g in SettingsGroup.values) ('Settings › ${g.name}', SettingsGroupScreen(group: g)),
    ]) {
      nav.push(MaterialPageRoute<void>(builder: (_) => screen));
      await tester.pumpAndSettle();
      look(name);
      await tester.drag(find.byType(Scrollable).first, const Offset(0, -4000), warnIfMissed: false);
      await tester.pumpAndSettle();
      look('$name (end)');
      nav.pop();
      await tester.pumpAndSettle();
    }

    // A workout in progress, from the routine's Start.
    nav.popUntil((r) => r.isFirst);
    await tester.pumpAndSettle();
    await tester.tap(find.descendant(of: find.byType(GlassNavBar), matching: find.text(tr('Programs'))));
    await tester.pumpAndSettle();
    final start = find.descendant(of: find.byType(RoutinesScreen), matching: find.byTooltip(tr('Start workout'))).first;
    await tester.ensureVisible(start);
    await tester.pumpAndSettle();
    await tester.tap(start);
    await tester.pumpAndSettle();
    look('workout');

    // The rest after the first set (F36): the panel's caption, the
    // lock-screen countdown and the rest-over alert, then overtime. The
    // countdown ticks, so no pumpAndSettle.
    await tester.tap(find.text(tr('Log {0}', [tr('set {0}', [1])])));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    look('resting');
    for (final state in [AppLifecycleState.inactive, AppLifecycleState.hidden, AppLifecycleState.paused]) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }
    final word = RegExp(r'[A-Za-z]{3,}');
    for (final (name, text) in [
      ('countdown title', app.alerts.ongoing?.title),
      ('countdown', app.alerts.ongoing?.body),
      ('rest over', app.alerts.end?.body),
    ]) {
      expect(text, isNotNull, reason: name);
      if (word.allMatches(text!).any((m) => !keptInArabic.contains(m[0]))) report[name] = [text];
    }
    for (final state in [AppLifecycleState.hidden, AppLifecycleState.inactive, AppLifecycleState.resumed]) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }
    await tester.pump();
    // The signed numbers read left to right, or Arabic draws "15+".
    for (final label in ['−15', '+15']) {
      expect(tester.widget<Text>(find.text(label)).textDirection, TextDirection.ltr, reason: label);
    }
    await tester.pump(const Duration(minutes: 3));
    look('overtime');
    final over = find.textContaining(RegExp(r'^\+\d+:\d\d$'));
    expect(over, findsOneWidget);
    expect(tester.widget<Text>(over).textDirection, TextDirection.ltr);
    await tester.tap(find.text(tr('Done')));
    await tester.pump();

    final lines = [
      for (final MapEntry(:key, :value) in report.entries) ...['## $key', ...value.map((t) => '  $t')],
    ];
    expect(lines, isEmpty, reason: 'English left on screen in Arabic:\n${lines.join('\n')}');
  });
  }
}
