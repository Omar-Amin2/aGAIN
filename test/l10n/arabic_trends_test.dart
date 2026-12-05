// Trends and Home's goal bar in Arabic (P8 l10n): what arabic_screens_test
// can't see. Its word check skips "of" (two letters) and reads only the
// text drawn, so the Beginner's bar, the goals and what a screen reader
// hears are checked here, string by string.
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:workout_tracker/app_routes.dart';
import 'package:workout_tracker/l10n/l10n.dart';
import 'package:workout_tracker/models/goal.dart';
import 'package:workout_tracker/models/set_entry.dart';
import 'package:workout_tracker/models/workout_session.dart';
import 'package:workout_tracker/screens/exercise_detail_screen.dart';
import 'package:workout_tracker/screens/main_shell.dart';
import 'package:workout_tracker/state/settings_controller.dart';
import 'package:workout_tracker/widgets/charts.dart';
import 'package:workout_tracker/widgets/muscle_map.dart';

import '../support/arabic_audit.dart';
import '../support/harness.dart';
import '../support/workouts.dart';

/// The English words in [text] but those that stay in Arabic ([keptInArabic]), "of" included.
List<String> _english(String text) => [
      for (final m in RegExp(r'[A-Za-z]{2,}').allMatches(text))
        if (!keptInArabic.contains(m[0])) m[0]!,
    ];

Future<AppHarness> _pumpArabic(WidgetTester tester,
        {String? level, Future<void> Function(Database db)? seed}) =>
    pumpApp(tester, seed: seed, prefs: {
      SettingsController.languageKey: AppLanguage.arabic.name,
      'training.level': ?level,
    });

Future<void> _openTrends(WidgetTester tester) async {
  MainShell.openProgress(
      tester.element(find.descendant(of: find.byType(MainShell), matching: find.byType(Scaffold)).first),
      ProgressSegment.trends);
  await tester.pumpAndSettle();
}

Future<void> _muscles(Database db) async {
  Future<void> set(String id, List<String> primary, List<String> secondary) => db.update(
        'exercises',
        {'primary_muscles': jsonEncode(primary), 'secondary_muscles': jsonEncode(secondary)},
        where: 'id = ?',
        whereArgs: [id],
      );
  await set('seed-bench-press', ['chest'], ['shoulders', 'triceps']);
  await set('seed-back-squat', ['quadriceps'], ['glutes']);
}

void main() {
  setUpAll(() async => L10n.init());
  tearDown(L10n.reset);

  testWidgets("a Beginner's week tile on Home says \"of\" in Arabic, on screen and spoken", (tester) async {
    final semantics = tester.ensureSemantics();
    final app = await _pumpArabic(tester, level: 'beginner');
    final [push, _, _] = await savePushPullLegs(app);
    await app.goals.add(type: GoalType.weeklySessionCount, targetValue: 3);
    await logFinished(app, push, ago: thisWeeksAgo(app, const Duration(minutes: 90)));
    await tester.pumpAndSettle();
    expect(L10n.isArabic, isTrue);
    final label = tr('{0} of {1}', [1, plural(3, 'workout')]);
    expect(label, isNot(contains(' of ')));
    expect(find.text('1/3'), findsOneWidget, reason: "Home's tile shows the numbers; it speaks the words");
    expect(find.textContaining(' of '), findsNothing);
    expect(find.bySemanticsLabel(tr('This week: {0}', [label])), findsOneWidget);

    // Met: the whole sentence is Arabic, ", goal met" too.
    await logFinished(app, push, ago: thisWeeksAgo(app, const Duration(minutes: 30)));
    await logFinished(app, push, ago: thisWeeksAgo(app, const Duration(minutes: 10)));
    await tester.pumpAndSettle();
    final met = tr('This week: {0}, goal met', [tr('{0} of {1}', [3, plural(3, 'workout')])]);
    expect(_english(met), isEmpty);
    expect(find.bySemanticsLabel(met), findsOneWidget);
    semantics.dispose();
  });

  testWidgets('a 1RM goal reads in Arabic, its title and its bar', (tester) async {
    final app = await _pumpArabic(tester);
    await logExercises(app, ['seed-back-squat'], ago: const Duration(days: 1));
    await app.goals.add(type: GoalType.targetOneRepMax, targetValue: 150, exerciseId: 'seed-back-squat');
    await app.goals.add(type: GoalType.weeklySessionCount, targetValue: 3);
    await _openTrends(tester);
    await tester.tap(find.widgetWithText(Tab, tr('Goals')));
    await tester.pumpAndSettle();

    expect(find.textContaining('1RM'), findsNothing, reason: 'the title in Arabic');
    expect(find.textContaining(tr('{0} 1RM', ['']).trim()), findsOneWidget);
    final bars = tester.widgetList<LinearProgressIndicator>(find.byType(LinearProgressIndicator)).toList();
    expect(bars, hasLength(2));
    for (final b in bars) {
      expect(_english(b.semanticsLabel!), isEmpty, reason: b.semanticsLabel);
    }
  });

  testWidgets('hard sets are spoken in Arabic: the map and every row', (tester) async {
    final app = await _pumpArabic(tester, seed: _muscles);
    await logExercises(app, ['seed-bench-press', 'seed-back-squat'], ago: const Duration(minutes: 90));
    await _openTrends(tester);
    await tester.scrollUntilVisible(find.byType(MuscleMap), 300,
        scrollable: find.byWidgetPredicate((w) => w is Scrollable && w.axisDirection == AxisDirection.down).first);

    final map = tester.widget<MuscleMap>(find.byType(MuscleMap));
    expect(_english(map.semanticLabel), isEmpty, reason: map.semanticLabel);
    final bars = tester.widget<HorizontalBars>(find.byType(HorizontalBars));
    for (final d in bars.data) {
      final spoken = bars.semanticsOf!(d);
      expect(_english(spoken), isEmpty, reason: spoken);
    }
    // The weekly chart's "this week so far" too.
    final weekly = tester.widget<SimpleBarChart>(find.byType(SimpleBarChart));
    expect(weekly.semanticLabel, contains(tr('this week so far')));
  });

  testWidgets("an exercise's chart runs right to left, its dates under the points they name", (tester) async {
    final app = await _pumpArabic(tester);
    for (final days in [40, 20, 2]) {
      await logExercises(app, ['seed-bench-press'], ago: Duration(days: days));
    }
    Navigator.of(tester.element(find.byType(MainShell))).pushNamed(AppRoutes.exerciseDetail,
        arguments: {'exerciseId': 'seed-bench-press', 'tab': ExerciseDetailTab.summary});
    await tester.pumpAndSettle();
    final line = find.byType(SparkLine).first;
    await tester.ensureVisible(line);
    await tester.pumpAndSettle();
    final flip = tester.widget<Transform>(find.descendant(of: line, matching: find.byType(Transform)));
    expect(flip.transform.storage[0], -1, reason: 'the oldest point on the right');
    // The row under it: the range's start first (on the right, under the
    // oldest point), today last (on the left, under the newest).
    final dates = find.descendant(
        of: find.ancestor(of: line, matching: find.byType(Column)).first,
        matching: find.byWidgetPredicate((w) => w is Row && w.children.length == 3 && w.children[1] is Spacer));
    final texts = find.descendant(of: dates, matching: find.byType(Text));
    expect(tester.getCenter(texts.first).dx, greaterThan(tester.getCenter(texts.last).dx));
  });

  testWidgets('only bodyweight lifts: Lifts says why there is no 1RM chart, in Arabic', (tester) async {
    final app = await _pumpArabic(tester, seed: (db) => db.insert('exercises', {
          'id': 'pullup', 'name': 'Pull-up', 'muscle_group': 'Back', 'equipment_type': 'Bodyweight',
          'is_custom': 1, 'tracking': 'bodyweight', 'bodyweight_factor': 1.0,
        }));
    final start = DateTime.now().subtract(const Duration(days: 1));
    await app.sessions.insertSession(WorkoutSession(id: 'pull', date: start, durationSeconds: 0));
    await app.sessions.insertSet(SetEntry(
        id: 'pull-1', sessionId: 'pull', exerciseId: 'pullup', actualReps: 10, actualWeight: 0, setNumber: 1));
    await app.sessions.finishSession('pull', 3600, start.add(const Duration(hours: 1)));
    await app.history.load();
    await _openTrends(tester);
    await tester.tap(find.widgetWithText(Tab, tr('Lifts')));
    await tester.pumpAndSettle();
    expect(find.textContaining('The estimated 1RM'), findsNothing);
    expect(
        find.text(tr('The estimated 1RM charts lifts done with a weight. Your bodyweight work\'s records are on '
            'each exercise\'s page.')),
        findsOneWidget);
  });

  testWidgets('a cut records list says "See all" in Arabic, the count with its plural', (tester) async {
    final app = await pumpApp(tester,
        size: const Size(1024, 1366), prefs: {SettingsController.languageKey: AppLanguage.arabic.name});
    await logExercises(app, [
      'seed-bench-press', 'seed-chest-press-machine', 'seed-lat-pulldown', 'seed-seated-cable-row',
      'seed-back-squat', 'seed-leg-press', 'seed-overhead-press', 'seed-bicep-curl', 'seed-tricep-pushdown',
      'seed-cable-crunch',
    ], ago: const Duration(days: 1));
    await _openTrends(tester);
    final label = tr('See all {0}', [plural(10, 'record')]);
    expect(_english(label), isEmpty);
    expect(find.text(label), findsOneWidget);
  });
}
