// Feature.strengthCharts in Trends (roadmap §4.3, §4.9): the same tabs at
// every level; without the flag (a Beginner's default) the muscle and
// estimated 1RM charts and the records give way to "Total weight lifted per
// week" and "Best sets".
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/models/experience_level.dart';
import 'package:workout_tracker/models/feature.dart';
import 'package:workout_tracker/models/set_entry.dart';
import 'package:workout_tracker/models/set_type.dart';
import 'package:workout_tracker/models/workout_session.dart';
import 'package:workout_tracker/screens/main_shell.dart';
import 'package:workout_tracker/screens/training_settings_screen.dart';
import 'package:workout_tracker/services/stats_service.dart';
import 'package:workout_tracker/widgets/charts.dart';

import '../support/harness.dart';
import '../support/workouts.dart';

/// Squat and bench over three weeks, the squat getting heavier, and push-ups
/// at bodyweight.
Future<void> _fill(AppHarness app) async {
  for (var week = 0; week < 3; week++) {
    await logExercises(app, ['seed-back-squat', 'seed-bench-press'], ago: Duration(days: 7 * week + 1));
  }
  final start = DateTime.now().subtract(const Duration(days: 2));
  await app.sessions.insertSession(WorkoutSession(id: 'heavy', date: start, durationSeconds: 0));
  for (final (i, (exercise, kg, reps)) in [
    ('seed-back-squat', 100.0, 5),
    ('seed-back-squat', 100.0, 6),
    ('fedb-Pushups', 0.0, 20),
    ('fedb-Pushups', 0.0, 15),
  ].indexed) {
    await app.sessions.insertSet(SetEntry(
        id: 'heavy-$i', sessionId: 'heavy', exerciseId: exercise, actualReps: reps,
        actualWeight: kg, setNumber: i + 1));
  }
  await app.sessions.finishSession('heavy', 3600, start.add(const Duration(hours: 1)));
  await app.history.load();
}

Future<AppHarness> _openTrends(WidgetTester tester, {String? level, Size size = phoneSize}) async {
  final app = await pumpApp(tester,
      size: size, librarySeed: bundledLibrary, prefs: {'training.level': ?level});
  await _fill(app);
  MainShell.openProgress(
      tester.element(find.descendant(of: find.byType(MainShell), matching: find.byType(Scaffold)).first),
      ProgressSegment.trends);
  await tester.pumpAndSettle();
  return app;
}

Future<void> _tab(WidgetTester tester, String name) async {
  await tester.tap(find.widgetWithText(Tab, name));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('a Beginner gets the same tabs, weekly bars titled plainly, and Best sets', (tester) async {
    await _openTrends(tester, level: 'beginner');
    expect([for (final t in tester.widgetList<Tab>(find.byType(Tab))) t.text], ['Overview', 'Lifts', 'Goals']);

    expect(find.text('Total weight lifted per week'), findsOneWidget);
    expect(find.text('Weight lifted per week'), findsNothing);
    expect(find.byType(SimpleBarChart), findsOneWidget);
    expect(find.text('Hard sets per muscle'), findsNothing);
    expect(find.text('Weight lifted by muscle group'), findsNothing);
    expect(find.byType(HorizontalBars), findsNothing);

    await _tab(tester, 'Lifts');
    expect(find.text('Best sets'), findsOneWidget);
    expect(find.text('Estimated 1RM progression'), findsNothing);
    expect(find.text('Personal records'), findsNothing);
    expect(find.byType(SparkLine), findsNothing);
    expect(find.text('est. 1RM'), findsNothing);
    // The heaviest set, the most reps on a tie; bodyweight by reps.
    expect(find.text('100 kg × 6'), findsOneWidget);
    expect(find.text('40 kg × 8'), findsOneWidget, reason: 'the bench');
    expect(find.text('20 reps'), findsOneWidget, reason: 'push-ups at bodyweight');

    await _tab(tester, 'Goals');
    expect(find.text('Your goals'), findsOneWidget, reason: 'goals are the same at every level');
    expect(tester.takeException(), isNull);
  });

  testWidgets('Intermediate keeps every chart (today\'s Trends)', (tester) async {
    await _openTrends(tester, level: 'intermediate');
    expect(find.text('Weight lifted per week'), findsOneWidget);
    // P8: hard sets per muscle lead; the weight by muscle group is its toggle.
    // Below the Body weight card on a phone.
    await tester.scrollUntilVisible(find.text('Hard sets per muscle'), 300,
        scrollable: find.byWidgetPredicate((w) => w is Scrollable && w.axisDirection == AxisDirection.down).first);
    expect(find.text('Hard sets per muscle'), findsOneWidget);
    await _tab(tester, 'Lifts');
    expect(find.text('Estimated 1RM progression'), findsOneWidget);
    await tester.scrollUntilVisible(find.text('Personal records'), 300,
        scrollable: find.byWidgetPredicate((w) => w is Scrollable && w.axisDirection == AxisDirection.down).first);
    expect(find.text('Personal records'), findsOneWidget);
    expect(find.text('Best sets'), findsNothing);
  });

  testWidgets('the other weekly charts keep their titles; a flip rebuilds in place', (tester) async {
    final app = await _openTrends(tester, level: 'beginner');
    // The third chip wraps to a second line, which (with some weeks' chart
    // labels) sits under the tab bar: bring it to the middle first.
    await Scrollable.ensureVisible(tester.element(find.widgetWithText(ChoiceChip, 'Sets')),
        alignment: 0.5);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ChoiceChip, 'Sets'));
    await tester.pumpAndSettle();
    expect(find.text('Sets per week'), findsOneWidget);
    await tester.tap(find.widgetWithText(ChoiceChip, 'Volume'));
    await tester.pumpAndSettle();

    await app.training.setFlag(Feature.strengthCharts, true);
    await tester.pumpAndSettle();
    expect(find.text('Weight lifted per week'), findsOneWidget, reason: 'the override shows the charts');
    expect(find.text('Hard sets per muscle', skipOffstage: false), findsOneWidget);
  });

  testWidgets('the dashboard (840 dp and up) swaps the same sections', (tester) async {
    await _openTrends(tester, level: 'beginner', size: const Size(1280, 900));
    expect(find.byType(TabBar), findsNothing);
    expect(find.text('Total weight lifted per week'), findsOneWidget);
    expect(find.text('Best sets'), findsOneWidget);
    expect(find.text('Goals'), findsOneWidget);
    expect(find.byType(SparkLine), findsNothing);
    expect(find.byType(HorizontalBars), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('past 8 exercises on a Beginner\'s dashboard Best sets says "See all", a page of every one',
      (tester) async {
    final app = await _openTrends(tester, level: 'beginner', size: const Size(1280, 900));
    await logExercises(app, [
      'seed-chest-press-machine', 'seed-lat-pulldown', 'seed-seated-cable-row', 'seed-leg-press',
      'seed-overhead-press', 'seed-bicep-curl', 'seed-tricep-pushdown', 'seed-cable-crunch',
    ], ago: const Duration(days: 1));
    await tester.pumpAndSettle();
    // Push-ups, by reps, sort last: the first one cut.
    expect(find.text('20 reps'), findsNothing);
    final seeAll = find.widgetWithText(TextButton, 'See all 11 exercises');
    await tester.ensureVisible(seeAll);
    await tester.pumpAndSettle();
    await tester.tap(seeAll);
    await tester.pumpAndSettle();
    expect(find.descendant(of: find.byType(AppBar), matching: find.text('Best sets')), findsOneWidget);
    expect(find.text('20 reps'), findsOneWidget);
  });

  testWidgets('on a phone a Beginner\'s Lifts tab lists every best set', (tester) async {
    final app = await _openTrends(tester, level: 'beginner');
    await logExercises(app, [
      'seed-chest-press-machine', 'seed-lat-pulldown', 'seed-seated-cable-row', 'seed-leg-press',
      'seed-overhead-press', 'seed-bicep-curl', 'seed-tricep-pushdown', 'seed-cable-crunch',
    ], ago: const Duration(days: 1));
    await tester.pumpAndSettle();
    await _tab(tester, 'Lifts');
    expect(find.textContaining('See all'), findsNothing);
    await tester.scrollUntilVisible(find.text('20 reps'), 200,
        scrollable: find.byWidgetPredicate((w) => w is Scrollable && w.axisDirection == AxisDirection.down).last);
    expect(find.text('20 reps'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  test('bestSets: heaviest first, more reps on a tie, warm-ups left out, bodyweight by reps', () {
    final day = DateTime(2026, 9, 1);
    final sessions = [
      WorkoutSession(id: 'a', date: day, durationSeconds: 0, finishedAt: day),
      WorkoutSession(id: 'b', date: day.add(const Duration(days: 2)), durationSeconds: 0, finishedAt: day),
      WorkoutSession(id: 'gone', date: day, durationSeconds: 0, finishedAt: day, deletedAt: day),
    ];
    SetEntry s(String session, String exercise, double kg, int reps, [SetType type = SetType.normal]) =>
        SetEntry(id: '$session-$exercise-$kg-$reps', sessionId: session, exerciseId: exercise,
            actualReps: reps, actualWeight: kg, setNumber: 1, setType: type);
    final best = StatsService.bestSets(sessions: sessions, setsBySession: {
      'a': [s('a', 'squat', 100, 5), s('a', 'pushup', 0, 12), s('a', 'curl', 20, 10)],
      'b': [
        s('b', 'squat', 100, 7),
        s('b', 'squat', 140, 1, SetType.warmup),
        s('b', 'pushup', 0, 20),
        s('b', 'curl', 25, 4, SetType.drop),
      ],
      'gone': [s('gone', 'squat', 200, 1)],
    });
    expect([for (final b in best) (b.exerciseId, b.weightKg, b.reps, b.date.day)], [
      ('squat', 100.0, 7, 3),
      ('curl', 20.0, 10, 1),
      ('pushup', 0.0, 20, 3),
    ]);
    expect(best.last.isBodyweight, isTrue);
  });

  group('where the level hides the strength charts, a line says so', () {
    const hint = 'Hard sets per muscle, the muscle map and estimated 1RM charts are hidden at your level.';
    final link = find.widgetWithText(TextButton, 'Turn on in Training settings');
    Finder overviewList() =>
        find.byWidgetPredicate((w) => w is Scrollable && w.axisDirection == AxisDirection.down).first;

    testWidgets('on Lifts and Overview, opening Training settings on the switch', (tester) async {
      await _openTrends(tester, level: 'beginner');
      await tester.scrollUntilVisible(find.text(hint), 300, scrollable: overviewList());
      expect(find.text(hint), findsOneWidget, reason: "in the muscle card's place");
      await _tab(tester, 'Lifts');
      expect(find.text(hint), findsOneWidget, reason: 'under Best sets');
      await tester.ensureVisible(link);
      await tester.pumpAndSettle();
      await tester.tap(link);
      await tester.pumpAndSettle();
      expect(tester.widget<TrainingSettingsScreen>(find.byType(TrainingSettingsScreen)).focus,
          Feature.strengthCharts);
      await tester.pump(const Duration(seconds: 3));
      await tester.pumpAndSettle();
    });

    testWidgets('once on the dashboard', (tester) async {
      await _openTrends(tester, level: 'beginner', size: const Size(1280, 900));
      expect(find.text(hint, skipOffstage: false), findsOneWidget);
    });

    testWidgets('never with the charts on, nor once switched off by hand, at any level', (tester) async {
      final app = await _openTrends(tester, level: 'intermediate');
      expect(find.text(hint, skipOffstage: false), findsNothing);
      await _tab(tester, 'Lifts');
      expect(find.text(hint, skipOffstage: false), findsNothing);

      await app.training.setFlag(Feature.strengthCharts, false);
      await tester.pumpAndSettle();
      expect(find.text('Best sets'), findsOneWidget);
      expect(find.text(hint, skipOffstage: false), findsNothing, reason: 'off by choice: not asked again');
      // The override outlives a level change (roadmap §4.1).
      await app.training.setLevel(ExperienceLevel.beginner);
      await tester.pumpAndSettle();
      expect(find.text(hint, skipOffstage: false), findsNothing);
    });
  });
}
