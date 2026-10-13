// Arabic on screen (P8 l10n): the main screens, opened in Arabic with a lifter's
// data, show no English words but names (the app's, brands, formats) and the
// lifter's own data. A string the tr() codemod missed shows up here by screen.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/app_routes.dart';
import 'package:workout_tracker/l10n/l10n.dart';
import 'package:workout_tracker/screens/exercise_detail_screen.dart';
import 'package:workout_tracker/screens/free_promise_screen.dart';
import 'package:workout_tracker/screens/pro_screen.dart';
import 'package:workout_tracker/screens/settings_screen.dart';
import 'package:workout_tracker/state/settings_controller.dart';
import 'package:workout_tracker/widgets/glass_nav_bar.dart';

import '../support/harness.dart';
import '../support/workouts.dart';

/// Words that stay as they are in Arabic: names, units and formats.
const _kept = {
  'aGAIN', 'Pro', 'RPE', 'RIR', 'PR', 'PRs', 'kg', 'lb', 'lbs', 'km', 'mi', 'CSV', 'Strong', 'Hevy',
  'ChatGPT', 'Claude', 'Gemini', 'MCP', 'PHUL', 'GZCLP', 'Insights', 'EZ', 'iOS', 'Android',
  'Google', 'Apple', 'Dynamic', 'Island', 'Live', 'Activity', 'Health', 'Connect', 'iCloud',
  'Drive', 'Samsung', 'Xiaomi', 'Oppo', 'Realme', 'Tecno', 'Infinix', 'itel', 'Phone', 'Master',
  'Wear', 'Play', 'JSON', 'Firebase', 'Gmail', 'max', 'RM', 'PRO', 'wtroutine',
  // Settings › Language names each language in its own words.
  'English',
};

/// The lifter's own data in the seed, which stays as they typed it.
const _theirs = {'Push', 'Pull', 'Legs', 'Lifter', 'Test'};

/// Every text on screen with an English word outside [_kept] and [_theirs].
List<String> _english(WidgetTester tester) {
  final word = RegExp(r'[A-Za-z]{3,}');
  final found = <String>{};
  void check(String? text) {
    if (text == null) return;
    for (final m in word.allMatches(text)) {
      if (!_kept.contains(m[0]) && !_theirs.contains(m[0])) {
        found.add(text.replaceAll('\n', ' '));
        return;
      }
    }
  }

  for (final e in find.byType(RichText).evaluate()) {
    check((e.widget as RichText).text.toPlainText());
  }
  for (final e in find.byType(EditableText).evaluate()) {
    check((e.widget as EditableText).controller.text);
  }
  return found.toList()..sort();
}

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
      final english = _english(tester);
      if (english.isNotEmpty) report[screen] = english;
    }

    for (final name in ['Home', 'Routines', 'History', 'Trends']) {
      await tester.tap(find.descendant(of: find.byType(GlassNavBar), matching: find.text(tr(name))));
      await tester.pumpAndSettle();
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
      // How to is left out: the library's instructions stay English for now
      // (decisions.md, "P8 l10n").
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
    await tester.tap(find.descendant(of: find.byType(GlassNavBar), matching: find.text(tr('Routines'))));
    await tester.pumpAndSettle();
    await tester.tap(find.text(tr('Start workout')).first);
    await tester.pumpAndSettle();
    look('workout');

    final lines = [
      for (final MapEntry(:key, :value) in report.entries) ...['## $key', ...value.map((t) => '  $t')],
    ];
    expect(lines, isEmpty, reason: 'English left on screen in Arabic:\n${lines.join('\n')}');
  });
  }
}
