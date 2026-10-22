// Trends' hard sets per muscle (logging.md §19.3, hevy-reference H20: free,
// Hevy charges for it): this week so far, last week or a 4-week average, on
// the muscle map and as bars against the 10–20 band, each read in words;
// the weight by muscle group as its toggle; behind Feature.strengthCharts,
// so a Beginner keeps P5a's simple charts.
import 'dart:convert';

import 'package:clock/clock.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:workout_tracker/models/muscle.dart';
import 'package:workout_tracker/models/set_entry.dart';
import 'package:workout_tracker/models/workout_session.dart';
import 'package:workout_tracker/screens/main_shell.dart';
import 'package:workout_tracker/screens/pro_screen.dart';
import 'package:workout_tracker/services/stats_service.dart';
import 'package:workout_tracker/widgets/charts.dart';
import 'package:workout_tracker/widgets/muscle_map.dart';
import 'package:workout_tracker/widgets/muscle_pictogram.dart';
import 'package:workout_tracker/widgets/pro_gate.dart';

import '../support/harness.dart';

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

var _n = 0;

/// A finished workout at [start] with [count] working sets of [exercise].
Future<void> _log(AppHarness app, DateTime start, String exercise, int count) async {
  final id = 'hs-${_n++}';
  await app.sessions.insertSession(WorkoutSession(id: id, date: start, durationSeconds: 0));
  for (var i = 0; i < count; i++) {
    await app.sessions.insertSet(SetEntry(
        id: '$id-$i', sessionId: id, exerciseId: exercise, actualReps: 8, actualWeight: 60, setNumber: i + 1));
  }
  await app.sessions.finishSession(id, 3600, start.add(const Duration(hours: 1)));
}

/// This week: 12 bench sets and 4 squat sets; last week 6 squat sets.
Future<AppHarness> _openTrends(WidgetTester tester, {String? level, bool proOnSale = false}) async {
  final app = await pumpApp(tester, seed: _muscles, prefs: {'training.level': ?level}, proOnSale: proOnSale);
  final weekStart = StatsService.startOfWeek(clock.now());
  final today = clock.now().subtract(const Duration(minutes: 90));
  await _log(app, today.isBefore(weekStart) ? weekStart : today, 'seed-bench-press', 12);
  await _log(app, today.isBefore(weekStart) ? weekStart : today, 'seed-back-squat', 4);
  await _log(app, weekStart.subtract(const Duration(days: 3)), 'seed-back-squat', 6);
  await app.history.load();
  MainShell.openProgress(
      tester.element(find.descendant(of: find.byType(MainShell), matching: find.byType(Scaffold)).first),
      ProgressSegment.trends);
  await tester.pumpAndSettle();
  return app;
}

/// Brings the card's period choice to the middle of the screen, clear of
/// the tab bar above and the floating nav bar below.
Future<void> _showCard(WidgetTester tester) async {
  // Overview's list (not the tabs' pager).
  final list = find.byWidgetPredicate((w) => w is Scrollable && w.axisDirection == AxisDirection.down).first;
  await tester.scrollUntilVisible(find.byType(MuscleMap), 300, scrollable: list);
  await Scrollable.ensureVisible(tester.element(find.text('Last week')), alignment: 0.4);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('this week so far: the map and the bars, each in words, against 10–20', (tester) async {
    final semantics = tester.ensureSemantics();
    await _openTrends(tester);
    await _showCard(tester);
    expect(find.text('Hard sets per muscle'), findsOneWidget);
    // The band's caveat and the counting rules are behind the (?) (no
    // caption line since 22 Oct).
    expect(find.textContaining('a commonly cited range, not a prescription'), findsNothing);
    expect(find.textContaining('RPE 7'), findsNothing);
    // The card's title, clear of the Progress tab's header above the list.
    await tester.ensureVisible(find.byTooltip('How hard sets are counted'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('How hard sets are counted'));
    await tester.pumpAndSettle();
    expect(find.textContaining('RPE 7 or harder'), findsOneWidget);
    expect(find.textContaining('a commonly cited range, not a prescription'), findsOneWidget);
    await tester.tap(find.text('Got it'));
    await tester.pumpAndSettle();

    final map = tester.widget<MuscleMap>(find.byType(MuscleMap));
    expect(map.shades[Muscle.chest], MuscleShade.full, reason: '12 sets: in the band');
    expect(map.shades[Muscle.shoulders], MuscleShade.light, reason: '6 sets');
    expect(map.shades[Muscle.quadriceps], MuscleShade.light);
    expect(map.shades.containsKey(Muscle.calves), isFalse);
    expect(map.semanticLabel, startsWith('Muscle map of hard sets, this week so far. 10 or more: Chest. '
        'fewer: Shoulders, Triceps, Quads, Glutes. none: Back'));

    final bars = tester.widget<HorizontalBars>(find.byType(HorizontalBars));
    expect(bars.band, (low: 10.0, high: 20.0));
    expect({for (final d in bars.data) d.label: (d.value, d.note)}, containsPair('Chest', (12.0, 'In range')));
    // This week is still under way: what is left to the band, not a verdict.
    expect({for (final d in bars.data) d.label: (d.value, d.note)}, containsPair('Quads', (4.0, '6 to go')));
    expect(find.text('Below range'), findsNothing);
    expect({for (final d in bars.data) d.partial}, {true}, reason: 'outlined, as the weekly chart\'s');
    expect(bars.data, hasLength(14), reason: 'every muscle, a week without one included');
    expect(find.semantics.byLabel('Chest: 12 hard sets, in range'), findsOne);
    String spoken(String muscle) => bars.semanticsOf!(bars.data.firstWhere((d) => d.label == muscle));
    expect(spoken('Glutes'), 'Glutes: 2 hard sets, 8 to go');
    expect(spoken('Calves'), 'Calves: 0 hard sets, 10 to go');
    expect(find.text('In range'), findsOneWidget, reason: 'said in words, not by colour');
    semantics.dispose();
  });

  testWidgets("each muscle's row leads with its pictogram, lit as the thumbnails light it, and is read as "
      'before (the merge of main into ux1)', (tester) async {
    final semantics = tester.ensureSemantics();
    await _openTrends(tester);
    await _showCard(tester);
    final bars = tester.widget<HorizontalBars>(find.byType(HorizontalBars));
    for (final d in bars.data) {
      final bucket = MuscleBucket.values.firstWhere((b) => b.label == d.label);
      final leading = d.leading;
      expect(leading, isA<MusclePictogram>(), reason: d.label);
      final painter = tester
          .widgetList<CustomPaint>(find.descendant(of: find.byWidget(leading!), matching: find.byType(CustomPaint)))
          .single
          .painter! as MusclePictogramPainter;
      expect(painter.view, PictogramView.ofBucket(bucket), reason: d.label);
      expect(painter.equipment, EquipmentHint.none);
      expect(tester.getSize(find.byWidget(leading)), const Size.square(32),
          reason: 'the smallest size the pictogram is drawn and checked at');
    }
    // Decorative: the row is still one sentence.
    expect(find.semantics.byLabel('Chest: 12 hard sets, in range'), findsOne);
    semantics.dispose();
  });

  for (final scale in [1.3, 2.0]) {
    testWidgets('the rows with their pictograms fit a 360 dp phone at ${(scale * 100).round()}% text', (tester) async {
      tester.view.physicalSize = const Size(360, 640) * tester.view.devicePixelRatio;
      addTearDown(tester.view.resetPhysicalSize);
      tester.platformDispatcher.textScaleFactorTestValue = scale;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await _openTrends(tester);
      // Overview's list (the tab bar scrolls sideways at large text).
      final list = find
          .byWidgetPredicate((w) => w is Scrollable && w.axisDirection == AxisDirection.down)
          .hitTestable()
          .first;
      final calves = find.text('Calves');
      await tester.scrollUntilVisible(calves, 200, scrollable: list, maxScrolls: 100);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull, reason: 'no overflow');
      final row = find.ancestor(of: calves, matching: find.byType(Row)).first;
      final pictogram = find.descendant(of: row, matching: find.byType(MusclePictogram));
      expect(pictogram, findsOneWidget, reason: 'beside the name, stacked or not');
      expect(tester.getRect(pictogram).right, lessThan(tester.getRect(calves).left));
    });
  }

  testWidgets('last week and the 4-week average, of the full weeks the lifter has trained in',
      (tester) async {
    final app = await _openTrends(tester);
    await _showCard(tester);
    await tester.tap(find.text('Last week'));
    await tester.pumpAndSettle();
    var bars = tester.widget<HorizontalBars>(find.byType(HorizontalBars));
    final last = {for (final d in bars.data) d.label: d.value};
    expect((last['Quads'], last['Chest'], last['Glutes']), (6.0, 0.0, 3.0));
    // A finished week is judged.
    expect(bars.data.firstWhere((d) => d.label == 'Chest').note, 'Below range');
    expect({for (final d in bars.data) d.partial}, {false});
    expect(tester.widget<MuscleMap>(find.byType(MuscleMap)).semanticLabel, contains('last week'));

    // Their first workout was last week: an average of that week, not
    // of four weeks three of which they hadn't started.
    await tester.tap(find.text('4-week avg'));
    await tester.pumpAndSettle();
    bars = tester.widget<HorizontalBars>(find.byType(HorizontalBars));
    expect({for (final d in bars.data) d.label: d.value}['Quads'], 6.0);
    expect(find.text('Last week only: your one full week so far.'), findsOneWidget);
    expect(tester.widget<MuscleMap>(find.byType(MuscleMap)).semanticLabel,
        contains('last week, your only full week so far'));

    // Four full weeks of history: 6 + 2 squat sets over 4.
    final weekStart = StatsService.startOfWeek(clock.now());
    await _log(app, DateTime(weekStart.year, weekStart.month, weekStart.day - 25, 9), 'seed-back-squat', 2);
    await app.history.load();
    await tester.pumpAndSettle();
    bars = tester.widget<HorizontalBars>(find.byType(HorizontalBars));
    expect({for (final d in bars.data) d.label: d.value}['Quads'], 2.0, reason: '8 sets over 4 full weeks');
    expect(find.textContaining('full weeks so far'), findsNothing);
    expect(tester.widget<MuscleMap>(find.byType(MuscleMap)).semanticLabel,
        contains('a week on average over the last 4 full weeks'));
  });

  testWidgets("a Pro lifter's own targets from Insights+ are what their rows say; when Pro ends they still show",
      (tester) async {
    final semantics = tester.ensureSemantics();
    final app = await _openTrends(tester, proOnSale: true);
    app.billing.grantLifetime();
    await app.pro.refresh();
    await app.training.setSetTarget(MuscleBucket.quads, 4);
    await app.training.setSetTarget(MuscleBucket.chest, 14);
    await tester.pumpAndSettle();
    await _showCard(tester);
    Map<String, String?> notes() =>
        {for (final d in tester.widget<HorizontalBars>(find.byType(HorizontalBars)).data) d.label: d.note};
    expect(notes(), allOf(containsPair('Quads', 'Target 4 met'), containsPair('Chest', 'Target 14')));
    expect(notes()['Glutes'], '8 to go', reason: 'no target of its own: the band');
    final bars = tester.widget<HorizontalBars>(find.byType(HorizontalBars));
    String spoken(String muscle) => bars.semanticsOf!(bars.data.firstWhere((d) => d.label == muscle));
    expect(spoken('Quads'), 'Quads: 4 hard sets, target 4, met');
    expect(find.semantics.byLabel('Chest: 12 hard sets, target 14'), findsOne);
    expect(tester.widget<HorizontalBars>(find.byType(HorizontalBars)).band, (low: 10.0, high: 20.0),
        reason: 'the shading stays the general guide');

    // Nothing the lifter made is locked (F106, owner 17 Oct): read-only here,
    // since changing them is Insights+'s, which is Pro.
    app.billing.refund();
    await app.pro.refresh();
    await tester.pumpAndSettle();
    expect(app.pro.isPro, isFalse);
    expect(notes(), allOf(containsPair('Quads', 'Target 4 met'), containsPair('Chest', 'Target 14')));
    expect(notes()['Glutes'], '8 to go');
    expect(app.training.setTargets, {MuscleBucket.quads: 4, MuscleBucket.chest: 14}, reason: 'kept');
    semantics.dispose();
  });

  testWidgets("on a phone the muscle card's Hard sets | Weight leads it; no Body weight card (22 Oct)",
      (tester) async {
    await _openTrends(tester);
    double top(Finder f) => tester.getTopLeft(f).dy;
    await tester.scrollUntilVisible(find.text('Hard sets per muscle'), 200,
        scrollable: find.byWidgetPredicate((w) => w is Scrollable && w.axisDirection == AxisDirection.down).first);
    expect(find.text('Body weight'), findsNothing, reason: 'Measures has it');
    await _showCard(tester);
    final weight = find.widgetWithText(ChoiceChip, 'Weight');
    expect(top(weight), lessThan(top(find.text('Last week'))), reason: 'what, then when, then the data');
    expect(top(weight), lessThan(top(find.byType(MuscleMap))));

    // Tapped, it is still in view to tap back: the rows below it go, not it
    // (at the bottom it went out of sight with them).
    await tester.tap(weight);
    await tester.pumpAndSettle();
    expect(find.text('Weight lifted by muscle group'), findsOneWidget);
    expect(find.widgetWithText(ChoiceChip, 'Hard sets').hitTestable(), findsOneWidget);
  });

  testWidgets('Weight shows the weight lifted by muscle group, all time', (tester) async {
    await _openTrends(tester);
    await _showCard(tester);
    await tester.ensureVisible(find.widgetWithText(ChoiceChip, 'Weight'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ChoiceChip, 'Weight'));
    await tester.pumpAndSettle();
    expect(find.text('Weight lifted by muscle group'), findsOneWidget);
    expect(find.text('Hard sets per muscle'), findsNothing);
    expect(find.byType(MuscleMap), findsNothing);
    final bars = tester.widget<HorizontalBars>(find.byType(HorizontalBars));
    expect([for (final d in bars.data) d.label], ['Chest', 'Legs']);
    expect(bars.band, isNull);
    // The span leads the (?) (no caption line since 22 Oct).
    await tester.tap(find.byTooltip('How weight by muscle is counted'));
    await tester.pumpAndSettle();
    expect(find.textContaining('All time, reps × weight'), findsOneWidget);
  });

  // FreeCharts (owner, 14 Oct): once Pro is on sale a free lifter's weight
  // by muscle group covers the last 4 months, and says so with a way to Pro.
  testWidgets('on sale, a free lifter\'s weight by muscle group covers the last 4 months, with a way to Pro',
      (tester) async {
    final app = await _openTrends(tester, proOnSale: true);
    await _log(app, clock.now().subtract(const Duration(days: 200)), 'seed-bench-press', 5);
    await app.history.load();
    await tester.pumpAndSettle();
    await _showCard(tester);
    await tester.ensureVisible(find.widgetWithText(ChoiceChip, 'Weight'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ChoiceChip, 'Weight'));
    await tester.pumpAndSettle();
    final bars = tester.widget<HorizontalBars>(find.byType(HorizontalBars));
    expect({for (final d in bars.data) d.label: d.value}, {'Chest': 12 * 8 * 60.0, 'Legs': 10 * 8 * 60.0},
        reason: "not the bench of 200 days ago");
    await tester.ensureVisible(find.text('See Pro'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('See Pro'));
    await tester.pumpAndSettle();
    expect(find.byType(ProScreen), findsOneWidget);
  });

  testWidgets('free, and a Beginner keeps the simple charts', (tester) async {
    await _openTrends(tester);
    expect(find.byType(ProGate), findsNothing);
    final app = await _openTrends(tester, level: 'beginner');
    expect(app.training.level?.name, 'beginner');
    expect(find.text('Hard sets per muscle'), findsNothing);
    expect(find.byType(MuscleMap), findsNothing);
    expect(find.text('Total weight lifted per week'), findsOneWidget);
  });
}
