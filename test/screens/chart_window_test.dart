// The free chart window (FreeCharts, owner 14 Oct): without Pro, once it is
// on sale, charts reach back 4 months and a year or all time open Pro;
// before sales open and with Pro they reach as far as the history does.
// Records are never windowed, and an exercise opened from a workout doesn't
// mention Pro (roadmap §5.3). Trends' 1RM chart has the same 4M / 1Y / All
// as an exercise's page (Trends is Progress's second page since 17 Oct).
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/config/pro_features.dart';
import 'package:workout_tracker/models/set_entry.dart';
import 'package:workout_tracker/models/workout_session.dart';
import 'package:workout_tracker/screens/exercise_detail_screen.dart';
import 'package:workout_tracker/screens/main_shell.dart';
import 'package:workout_tracker/screens/pro_screen.dart';
import 'package:workout_tracker/widgets/charts.dart';
import 'package:workout_tracker/widgets/interactive_line_chart.dart';
import 'package:workout_tracker/widgets/pro_gate.dart';

import '../support/harness.dart';

const _squat = 'seed-back-squat';

var _logged = 0;

/// A finished workout [daysAgo] days back: one squat set of 5 at [kg].
Future<void> _squat5(AppHarness app, int daysAgo, double kg) async {
  final id = 'window-${_logged++}';
  final start = DateTime.now().subtract(Duration(days: daysAgo, hours: 1));
  await app.sessions.insertSession(WorkoutSession(id: id, date: start, durationSeconds: 0));
  await app.sessions.insertSet(
      SetEntry(id: '$id-0', sessionId: id, exerciseId: _squat, actualReps: 5, actualWeight: kg, setNumber: 1));
  await app.sessions.finishSession(id, 3600, start.add(const Duration(hours: 1)));
}

/// Squats 300 and 200 days back, then 60 and 10.
Future<void> _history(AppHarness app) async {
  await _squat5(app, 300, 80);
  await _squat5(app, 200, 90);
  await _squat5(app, 60, 100);
  await _squat5(app, 10, 110);
  await app.history.load();
}

Future<void> _openSquat(WidgetTester tester, AppHarness app) async {
  unawaited(openExerciseDetail(tester.element(find.byType(MainShell)), app.library.find(_squat)!));
  await tester.pumpAndSettle();
}

Future<void> _openTrendsLifts(WidgetTester tester) async {
  MainShell.openProgress(
      tester.element(find.descendant(of: find.byType(MainShell), matching: find.byType(Scaffold)).first),
      ProgressSegment.trends);
  await tester.pumpAndSettle();
  await tester.tap(find.widgetWithText(Tab, 'Lifts'));
  await tester.pumpAndSettle();
}

List<double> _line(WidgetTester tester) => find.byType(InteractiveLineChart).evaluate().isNotEmpty
    ? tester.widget<InteractiveLineChart>(find.byType(InteractiveLineChart).first).values
    : tester.widget<SparkLine>(find.byType(SparkLine).first).values;

void main() {
  test('the free window is the first range, 4 months', () {
    expect(FreeCharts.months, 4);
    expect(ChartRange.fourMonths.months, FreeCharts.months);
    expect([for (final r in ChartRange.values) if (!r.isPro) r], [ChartRange.fourMonths]);
    expect(chartRangeFor(ChartRange.all, full: false), ChartRange.fourMonths);
    expect(chartRangeFor(ChartRange.all, full: true), ChartRange.all);
  });

  group('an exercise\'s chart', () {
    testWidgets('before Pro is on sale, All reaches the whole history', (tester) async {
      final app = await pumpApp(tester);
      await _history(app);
      expect(app.pro.allTimeCharts, isTrue);
      await _openSquat(tester, app);
      expect(_line(tester), [100, 110]);
      await tester.tap(find.text('All'));
      await tester.pumpAndSettle();
      expect(_line(tester), [80, 90, 100, 110]);
      expect(find.byType(ProScreen), findsNothing);
      expect(find.textContaining('come with Pro'), findsNothing);
    });

    testWidgets('on sale, a free lifter sees 4 months; All opens Pro', (tester) async {
      final app = await pumpApp(tester, proOnSale: true);
      await _history(app);
      expect(app.pro.allTimeCharts, isFalse);
      await _openSquat(tester, app);
      expect(_line(tester), [100, 110]);
      expect(find.text('Charts show the last 4 months. A year and all time come with Pro.'), findsOneWidget);
      await tester.tap(find.text('All'));
      await tester.pumpAndSettle();
      expect(find.byType(ProScreen), findsOneWidget);
      Navigator.of(tester.element(find.byType(ProScreen))).pop();
      await tester.pumpAndSettle();
      expect(_line(tester), [100, 110], reason: 'still the free window');
      expect(find.text('80 kg', skipOffstage: false), findsNothing);
    });

    testWidgets('on sale, with lifetime, All reaches the whole history', (tester) async {
      final app = await pumpApp(tester, proOnSale: true);
      app.billing.grantLifetime();
      await app.pro.refresh();
      await _history(app);
      await tester.pumpAndSettle();
      await _openSquat(tester, app);
      await tester.tap(find.text('All'));
      await tester.pumpAndSettle();
      expect(_line(tester), [80, 90, 100, 110]);
      expect(find.textContaining('come with Pro'), findsNothing);
    });

    testWidgets('a lift with nothing in 4 months still shows its records', (tester) async {
      final app = await pumpApp(tester, proOnSale: true);
      await _squat5(app, 300, 80);
      await _squat5(app, 200, 90);
      await app.history.load();
      await _openSquat(tester, app);
      expect(find.text('No workouts with it in the last 4 months.'), findsOneWidget);
      await tester.scrollUntilVisible(find.text('Personal records'), 200, scrollable: find.byType(Scrollable).last);
      expect(find.text('90 kg', skipOffstage: false), findsWidgets, reason: 'records are all time');
    });
  });

  group('Trends', () {
    testWidgets('on sale, a free lifter\'s 1RM chart shows 4 months; All opens Pro', (tester) async {
      final app = await pumpApp(tester, proOnSale: true);
      await _history(app);
      await _openTrendsLifts(tester);
      expect(_line(tester), hasLength(2));
      expect(find.text('Charts show the last 4 months. A year and all time come with Pro.'), findsOneWidget);
      expect(find.byType(ChartWindowNote), findsNothing, reason: 'its own range says it');
      await tester.ensureVisible(find.text('All'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('All'));
      await tester.pumpAndSettle();
      expect(find.byType(ProScreen), findsOneWidget);
      Navigator.of(tester.element(find.byType(ProScreen))).pop();
      await tester.pumpAndSettle();
      expect(_line(tester), hasLength(2), reason: 'still the free window');
    });

    testWidgets('before Pro is on sale the 1RM chart reaches everything', (tester) async {
      final app = await pumpApp(tester);
      await _history(app);
      await _openTrendsLifts(tester);
      expect(_line(tester), hasLength(2), reason: 'it opens on 4M');
      await tester.ensureVisible(find.text('All'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('All'));
      await tester.pumpAndSettle();
      expect(_line(tester), hasLength(4));
      expect(find.byType(ProScreen), findsNothing);
      expect(find.textContaining('come with Pro'), findsNothing);
    });
  });
}
