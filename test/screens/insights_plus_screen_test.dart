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
import 'package:workout_tracker/state/training_profile.dart';
import 'package:workout_tracker/widgets/pro_gate.dart';

import '../support/harness.dart';
import '../support/workouts.dart';

Future<void> _openTrends(WidgetTester tester) async {
  MainShell.goTo(
      tester.element(find.descendant(of: find.byType(MainShell), matching: find.byType(Scaffold)).first),
      AppTab.trends);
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
    expect(find.text('Body weight'), findsWidgets, reason: 'at the end of Overview');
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

    await tester.tap(find.text('Add a target'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Chest').last);
    await tester.pumpAndSettle();
    expect(app.training.setTargets, {MuscleBucket.chest: 10});
    await tester.tap(find.byTooltip('More sets for Chest'));
    await tester.pumpAndSettle();
    expect(app.training.setTargets[MuscleBucket.chest], 11);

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

  testWidgets('a free lifter who reaches the screen sees what it does, not their data', (tester) async {
    await pumpApp(tester, proOnSale: true);
    InsightsPlusScreen.push(tester.element(find.byType(Navigator).first));
    await tester.pumpAndSettle();
    expect(find.byType(ProLockedPanel), findsOneWidget);
    expect(find.text('Plateaus'), findsNothing);
  });
}
