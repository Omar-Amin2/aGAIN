// Insights+ (Pro) on screen: Trends shows its row only once Pro is on sale;
// without Pro the row opens Pro, with it the screen: plateaus, the weekly set
// targets, the custom chart and the monthly report to share.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:workout_tracker/models/muscle.dart';
import 'package:workout_tracker/screens/insights_plus_screen.dart';
import 'package:workout_tracker/screens/main_shell.dart';
import 'package:workout_tracker/screens/pro_screen.dart';
import 'package:workout_tracker/state/lift_chart_store.dart';
import 'package:workout_tracker/state/training_profile.dart';
import 'package:workout_tracker/widgets/charts.dart';
import 'package:workout_tracker/widgets/pro_gate.dart';

import '../support/harness.dart';
import '../support/workouts.dart';

Future<void> _openTrends(WidgetTester tester) async {
  MainShell.openProgress(
      tester.element(find.descendant(of: find.byType(MainShell), matching: find.byType(Scaffold)).first),
      ProgressSegment.trends);
  await tester.pumpAndSettle();
}

Future<void> _scrollTo(WidgetTester tester, Finder target) async {
  await tester.scrollUntilVisible(target, 200, scrollable: find.byType(Scrollable).last);
  await tester.pumpAndSettle();
}

void main() {
  group('weekly set targets', () {
    late TrainingProfile training;
    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      training = TrainingProfile(await SharedPreferences.getInstance());
    });

    test('set, change and remove a muscle\'s target; out of range throws', () async {
      expect(training.setTargets, isEmpty);
      await training.setSetTarget(MuscleBucket.chest, 12);
      await training.setSetTarget(MuscleBucket.back, 14);
      expect(training.setTargets, {MuscleBucket.chest: 12, MuscleBucket.back: 14});
      await training.setSetTarget(MuscleBucket.chest, 0);
      expect(training.setTargets, {MuscleBucket.back: 14});
      expect(() => training.setSetTarget(MuscleBucket.back, 41), throwsRangeError);
    });

    test('a stored target this build can\'t read is skipped', () async {
      SharedPreferences.setMockInitialValues({'training.setTargets': '{"chest":12,"wings":3,"back":99}'});
      training = TrainingProfile(await SharedPreferences.getInstance());
      expect(training.setTargets, {MuscleBucket.chest: 12});
      SharedPreferences.setMockInitialValues({'training.setTargets': 'nope'});
      training = TrainingProfile(await SharedPreferences.getInstance());
      expect(training.setTargets, isEmpty);
    });
  });

  testWidgets('before Pro is on sale, Trends has no Insights+ row', (tester) async {
    final app = await pumpApp(tester);
    await logExercises(app, ['seed-bench-press'], ago: const Duration(days: 1));
    await _openTrends(tester);
    await tester.drag(find.byType(Scrollable).last, const Offset(0, -4000));
    await tester.pumpAndSettle();
    expect(find.text('Abs'), findsWidgets, reason: "the muscle card's last row, at the end of Overview");
    expect(find.text('Insights+', skipOffstage: false), findsNothing);
  });

  testWidgets('on sale, a free lifter\'s Insights+ row shows PRO and opens Pro', (tester) async {
    final app = await pumpApp(tester, proOnSale: true);
    await logExercises(app, ['seed-bench-press'], ago: const Duration(days: 1));
    await _openTrends(tester);
    final row = find.text('Insights+');
    await _scrollTo(tester, row);
    expect(find.descendant(of: find.byType(InsightsPlusRow), matching: find.byType(ProBadge)), findsOneWidget);
    await tester.tap(row);
    await tester.pumpAndSettle();
    expect(find.byType(ProScreen), findsOneWidget);
    expect(find.byType(InsightsPlusScreen), findsNothing);
  });

  testWidgets('with Pro: plateaus, a set target, the chart and the month shared', (tester) async {
    final app = await pumpApp(tester, proOnSale: true);
    app.billing.grantLifetime();
    await app.pro.refresh();
    await logExercises(app, ['seed-bench-press'], ago: const Duration(days: 1));
    await _openTrends(tester);
    final row = find.text('Insights+');
    await _scrollTo(tester, row);
    await tester.tap(row);
    await tester.pumpAndSettle();
    expect(find.byType(InsightsPlusScreen), findsOneWidget);
    expect(find.textContaining('No lift has stalled'), findsOneWidget);

    // A muscle with no sets starts at the band's low end.
    await tester.tap(find.text('Add a target'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Back').last);
    await tester.pumpAndSettle();
    expect(app.training.setTargets, {MuscleBucket.back: 10});
    await tester.tap(find.byTooltip('More sets for Back'));
    await tester.pumpAndSettle();
    expect(app.training.setTargets[MuscleBucket.back], 11);

    await _scrollTo(tester, find.text('Custom chart'));
    expect(find.text('Est. 1RM, RPE-adjusted'), findsOneWidget);
    await tester.tap(find.text('This year against last'));
    await tester.pumpAndSettle();
    expect(find.text('${DateTime.now().year - 1}'), findsOneWidget);

    final share = find.text('Share');
    await _scrollTo(tester, share);
    await tester.tap(share);
    await tester.pumpAndSettle();
    expect(app.sharer.sharedText.single, contains('Logged with aGAIN'));
  });

  testWidgets("a target's menu sets any number and removes it with Undo; the minus stops at 1", (tester) async {
    final app = await pumpApp(tester, proOnSale: true);
    app.billing.grantLifetime();
    await app.pro.refresh();
    await logExercises(app, ['seed-bench-press'], ago: const Duration(days: 1));
    await app.training.setSetTarget(MuscleBucket.calves, 2);
    InsightsPlusScreen.push(tester.element(find.byType(Navigator).first));
    await tester.pumpAndSettle();

    final fewer = find.byTooltip('Fewer sets for Calves');
    await tester.tap(fewer);
    await tester.pumpAndSettle();
    expect(app.training.setTargets[MuscleBucket.calves], 1);
    expect(tester.widget<IconButton>(find.ancestor(of: fewer, matching: find.byType(IconButton))).onPressed, isNull,
        reason: 'at 1 it no longer removes the target unasked');

    await tester.tap(find.byTooltip('Target options for Calves'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Edit'));
    await tester.pumpAndSettle();
    // The sheet's field, over the custom chart's lift picker.
    await tester.enterText(find.byType(TextField).last, '16');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(app.training.setTargets[MuscleBucket.calves], 16);

    await tester.tap(find.byTooltip('Target options for Calves'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Remove'));
    await tester.pumpAndSettle();
    expect(app.training.setTargets, isEmpty);
    expect(find.text('Removed the target for Calves'), findsOneWidget);
    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();
    expect(app.training.setTargets, {MuscleBucket.calves: 16}, reason: 'the same target back');
  });

  testWidgets('a free lifter who reaches the screen sees what it does, not their data', (tester) async {
    await pumpApp(tester, proOnSale: true);
    InsightsPlusScreen.push(tester.element(find.byType(Navigator).first));
    await tester.pumpAndSettle();
    expect(find.byType(ProLockedPanel), findsOneWidget);
    expect(find.text('Plateaus'), findsNothing);
  });

  testWidgets("the custom chart is kept as it was left, its lift Trends' too, picked from the same A–Z list",
      (tester) async {
    final app = await pumpApp(tester, proOnSale: true);
    app.billing.grantLifetime();
    await app.pro.refresh();
    await logExercises(app, ['seed-bench-press', 'seed-back-squat'], ago: const Duration(days: 1));
    await logExercises(app, ['seed-lat-pulldown'], ago: const Duration(days: 2));
    final shell = tester.element(find.byType(MainShell));
    Future<void> open() async {
      InsightsPlusScreen.push(shell);
      await tester.pumpAndSettle();
      await _scrollTo(tester, find.text('Custom chart'));
    }

    await open();
    final picker = find.byType(DropdownMenu<String>);
    await tester.tap(picker);
    await tester.pumpAndSettle();
    expect([
      for (final b in find.byType(MenuItemButton).evaluate())
        tester.widget<Text>(find.descendant(of: find.byWidget(b.widget), matching: find.byType(Text))).data!,
    ], ['Back Squat', 'Barbell Bench Press', 'Lat Pulldown']);
    await tester.tap(find.widgetWithText(MenuItemButton, 'Lat Pulldown'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Heaviest weight'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('3M'));
    await tester.pumpAndSettle();
    expect(app.prefs.getString(LiftChartStore.liftKey), 'seed-lat-pulldown');
    await tester.pageBack();
    await tester.pumpAndSettle();

    // Trends follows the lift picked there.
    await _openTrends(tester);
    await tester.tap(find.widgetWithText(Tab, 'Lifts'));
    await tester.pumpAndSettle();
    expect(tester.widget<DropdownMenu<String>>(picker).initialSelection, 'seed-lat-pulldown');

    await open();
    expect(tester.widget<DropdownMenu<String>>(picker).initialSelection, 'seed-lat-pulldown');
    expect(tester.widget<ChoiceChip>(find.widgetWithText(ChoiceChip, 'Heaviest weight')).selected, isTrue);
    expect(tester.widget<SegmentedButton<ChartRange>>(find.byType(SegmentedButton<ChartRange>)).selected,
        {ChartRange.threeMonths});
  });
}
