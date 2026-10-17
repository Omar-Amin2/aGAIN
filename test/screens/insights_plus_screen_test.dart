// Insights+ (Pro) on screen: Trends shows its row only once Pro is on sale;
// without Pro the row opens Pro, with it the screen: plateaus, the weekly set
// targets, the custom chart and the monthly report to share.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:workout_tracker/l10n/l10n.dart';
import 'package:workout_tracker/models/exercise.dart';
import 'package:workout_tracker/models/exercise_tracking.dart';
import 'package:workout_tracker/models/muscle.dart';
import 'package:workout_tracker/models/set_entry.dart';
import 'package:workout_tracker/models/workout_session.dart';
import 'package:workout_tracker/screens/insights_plus_screen.dart';
import 'package:workout_tracker/screens/main_shell.dart';
import 'package:workout_tracker/screens/pro_screen.dart';
import 'package:workout_tracker/services/upsell_policy.dart';
import 'package:workout_tracker/state/lift_chart_store.dart';
import 'package:workout_tracker/state/settings_controller.dart';
import 'package:workout_tracker/state/training_profile.dart';
import 'package:workout_tracker/widgets/charts.dart';
import 'package:workout_tracker/widgets/pro_gate.dart';

import '../support/arabic_audit.dart';
import '../support/harness.dart';
import '../support/workouts.dart';

var _logged = 0;

/// A finished workout [ago] before now with [sets] of [exerciseId]: (kg,
/// reps, side, seconds). A left and right pair share a set number. History
/// reloads.
Future<void> _log(AppHarness app, String exerciseId, List<(double, int, Side?, int?)> sets,
    {required Duration ago}) async {
  final id = 'insights-${_logged++}';
  final start = DateTime.now().subtract(ago);
  await app.sessions.insertSession(WorkoutSession(id: id, date: start, durationSeconds: 0));
  for (final (i, (kg, reps, side, seconds)) in sets.indexed) {
    await app.sessions.insertSet(SetEntry(
      id: '$id-$i',
      sessionId: id,
      exerciseId: exerciseId,
      actualReps: reps,
      actualWeight: kg,
      setNumber: side == Side.right ? i : i + 1,
      side: side,
      durationSeconds: seconds,
    ));
  }
  await app.sessions.finishSession(id, 3600, start.add(const Duration(hours: 1)));
  await app.history.load();
}

/// Insights+ with lifetime Pro, on sale.
Future<AppHarness> _withPro(WidgetTester tester, {Map<String, Object> prefs = const {}}) async {
  final app = await pumpApp(tester, proOnSale: true, prefs: prefs);
  app.billing.grantLifetime();
  await app.pro.refresh();
  return app;
}

/// Past the first 3 launches (money.md §1.4's quiet start): this one is the 4th.
const _pastQuietStart = {UpsellPolicy.kLaunches: UpsellPolicy.quietLaunches};

Future<void> _openTrends(WidgetTester tester) async {
  MainShell.openProgress(
      tester.element(find.descendant(of: find.byType(MainShell), matching: find.byType(Scaffold)).first),
      ProgressSegment.trends);
  await tester.pumpAndSettle();
}

Future<void> _scrollTo(WidgetTester tester, Finder target) async {
  // Insights+'s own list when it is open: its custom chart's lift picker
  // (a text field, which scrolls too) can be the last scrollable.
  final insights = find.descendant(of: find.byType(InsightsPlusScreen), matching: find.byType(Scrollable));
  await tester.scrollUntilVisible(target, 200,
      scrollable: insights.evaluate().isEmpty ? find.byType(Scrollable).last : insights.first);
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

  testWidgets('on sale, the first 3 launches are quiet: no Insights+ row for a free lifter, '
      "but a Pro lifter's way in stays", (tester) async {
    final app =
        await pumpApp(tester, proOnSale: true, prefs: {UpsellPolicy.kLaunches: UpsellPolicy.quietLaunches - 1});
    await logExercises(app, ['seed-bench-press'], ago: const Duration(days: 1));
    expect(app.pro.upsell.launches, UpsellPolicy.quietLaunches, reason: 'this is the 3rd');
    await _openTrends(tester);
    // The row is there, at the end of Overview, but shows nothing.
    await _scrollTo(tester, find.byType(InsightsPlusRow));
    expect(find.text('Insights+', skipOffstage: false), findsNothing);

    app.billing.grantLifetime();
    await app.pro.refresh();
    await tester.pumpAndSettle();
    await _scrollTo(tester, find.text('Insights+'));
    expect(find.descendant(of: find.byType(InsightsPlusRow), matching: find.byType(ProBadge)), findsNothing);
  });

  testWidgets('on sale, a free lifter\'s Insights+ row shows PRO and opens Pro', (tester) async {
    final app = await pumpApp(tester, proOnSale: true, prefs: _pastQuietStart);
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

  testWidgets("the custom chart charts any exercise with the metrics that fit it; a hold leaves Trends' lift alone",
      (tester) async {
    final app = await _withPro(tester);
    final plank = await app.library.addCustom(
        name: 'Plank', muscleGroup: MuscleGroups.core, equipmentType: 'Bodyweight', tracking: ExerciseTracking.duration);
    await logExercises(app, ['seed-bench-press'], ago: const Duration(days: 2));
    await _log(app, plank.id, [(0, 0, null, 60), (0, 0, null, 75)], ago: const Duration(days: 1));
    await app.prefs.setString(LiftChartStore.liftKey, 'seed-bench-press');
    InsightsPlusScreen.push(tester.element(find.byType(MainShell)));
    await tester.pumpAndSettle();
    await _scrollTo(tester, find.text('Custom chart'));
    expect(find.widgetWithText(ChoiceChip, 'Est. 1RM, RPE-adjusted'), findsOneWidget);
    expect(find.widgetWithText(ChoiceChip, 'Sets per week'), findsOneWidget);

    await tester.tap(find.byType(DropdownMenu<String>));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(MenuItemButton, 'Plank'));
    await tester.pumpAndSettle();
    expect([for (final c in tester.widgetList<ChoiceChip>(find.byType(ChoiceChip))) (c.label as Text).data],
        ['Best time', 'Session time', 'Sets per week'],
        reason: "a hold's own metrics, with something to chart; no 1RM");
    expect(find.text('Latest: 1:15'), findsOneWidget, reason: 'the longest hold first');
    await tester.tap(find.widgetWithText(ChoiceChip, 'Session time'));
    await tester.pumpAndSettle();
    expect(find.text('Latest: 2:15'), findsOneWidget);
    await tester.tap(find.widgetWithText(ChoiceChip, 'Sets per week'));
    await tester.pumpAndSettle();
    expect(find.text('Latest: 2 sets'), findsOneWidget);
    expect(app.prefs.getString(LiftChartStore.insightsExerciseKey), plank.id);
    expect(app.prefs.getString(LiftChartStore.liftKey), 'seed-bench-press', reason: "Trends' 1RM chart keeps its lift");

    // Back on a lift, the metric picked stays (the bench has sets a week too).
    await tester.tap(find.byType(DropdownMenu<String>));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(MenuItemButton, 'Barbell Bench Press'));
    await tester.pumpAndSettle();
    expect(app.prefs.containsKey(LiftChartStore.insightsExerciseKey), isFalse);
    expect(tester.widget<ChoiceChip>(find.widgetWithText(ChoiceChip, 'Sets per week')).selected, isTrue);
    expect(find.text('Latest: 1 set'), findsOneWidget);
  });

  testWidgets("left/right balance: each side's best a week and the weaker side in words; how to start without",
      (tester) async {
    final app = await _withPro(tester);
    await logExercises(app, ['seed-bench-press'], ago: const Duration(days: 9));
    InsightsPlusScreen.push(tester.element(find.byType(MainShell)));
    await tester.pumpAndSettle();
    await _scrollTo(tester, find.text('Left/right balance'));
    expect(find.textContaining('Turn on Log each side separately'), findsOneWidget);

    final row = await app.library.addCustom(
        name: 'One-Arm Row', muscleGroup: MuscleGroups.back, equipmentType: 'Dumbbell', isUnilateral: true);
    // Even a week ago; the right 20% behind now.
    await _log(app, row.id, [(30, 10, Side.left, null), (30, 10, Side.right, null)], ago: const Duration(days: 8));
    await _log(app, row.id, [(30, 10, Side.left, null), (24, 10, Side.right, null)], ago: const Duration(days: 1));
    await tester.pumpAndSettle();
    await _scrollTo(tester, find.text('Your right side is 20% behind: 32 kg against 40 kg.'));
    expect(find.text('Best est. 1RM of each side, by week'), findsOneWidget);
    expect(find.textContaining('The gap was 0% in the week of'), findsOneWidget);
    expect(find.textContaining('Turn on Log each side separately'), findsNothing);
    expect(find.text('Left'), findsOneWidget, reason: "the chart's key");
    expect(find.text('Right'), findsOneWidget);
  });

  group('in Arabic', () {
    setUpAll(() async => L10n.init());
    tearDown(L10n.reset);

    testWidgets('the balance card reads right to left, all in Arabic', (tester) async {
      final app = await _withPro(tester, prefs: {SettingsController.languageKey: 'arabic'});
      expect(L10n.isArabic, isTrue);
      // The lifter's own name for it, as they typed it.
      final row = await app.library.addCustom(
          name: 'تجديف بذراع', muscleGroup: MuscleGroups.back, equipmentType: 'Dumbbell', isUnilateral: true);
      await _log(app, row.id, [(30, 10, Side.left, null), (24, 10, Side.right, null)], ago: const Duration(days: 1));
      InsightsPlusScreen.push(tester.element(find.byType(MainShell)));
      await tester.pumpAndSettle();
      final status = find.text('جانبك الأيمن متأخر بنسبة 20%: 32 kg مقابل 40 kg.');
      await _scrollTo(tester, status);
      expect(find.text(tr('Left/right balance')), findsOneWidget);
      expect(Directionality.of(tester.element(status)), TextDirection.rtl);
      // The key reads from the start edge, on the right: left (يسار), then right (يمين).
      expect(tester.getTopRight(find.text('يسار')).dx, greaterThan(tester.getTopRight(find.text('يمين')).dx));
      expect(englishOnScreen(tester), isEmpty);
    });
  });
}
