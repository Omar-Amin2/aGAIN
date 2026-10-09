// P4's rest surfaces besides the panel, the builder's cards and Settings
// (which have their own checks): the workout's rest sheet with its strip,
// the builder's rest sheet, the rest picker they open, the permission card
// (both steps) and the late-alert card. Each meets the tap-target and label
// guidelines, and survives 200% text on a 360 × 640 phone with nothing cut
// off and every button reachable.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/models/routine.dart';
import 'package:workout_tracker/models/routine_exercise.dart';
import 'package:workout_tracker/screens/main_shell.dart';
import 'package:workout_tracker/screens/routine_builder_screen.dart';
import 'package:workout_tracker/screens/workout_summary_screen.dart';
import 'package:workout_tracker/services/nudge_queue.dart';
import 'package:workout_tracker/widgets/rest_alert_cards.dart';
import 'package:workout_tracker/widgets/rest_plan_strip.dart';

import '../support/builder.dart';
import '../support/fonts.dart';
import '../support/harness.dart';

void main() {
  setUpAll(loadAppFonts);

  const small = Size(360, 640);
  const guidelines = [androidTapTargetGuideline, iOSTapTargetGuideline, labeledTapTargetGuideline];

  Future<void> expectGuidelines(WidgetTester tester, String what) async {
    for (final g in guidelines) {
      await expectLater(tester, meetsGuideline(g), reason: '$what: ${g.description}');
    }
  }

  /// 200%, the app's largest (`WorkoutTrackerApp.maxTextScale`).
  void largeText(WidgetTester tester) {
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
  }

  /// [f] can be scrolled into view and tapped. (A RenderFlex overflow
  /// anywhere fails the test by itself.)
  Future<void> expectReachable(WidgetTester tester, Finder f, String what) async {
    await tester.ensureVisible(f);
    await tester.pumpAndSettle();
    expect(f.hitTestable(), findsOneWidget, reason: '$what can be tapped');
  }

  /// Taps the strip's box named [name] ("after 3", "Next").
  Future<void> tapBox(WidgetTester tester, String name) async {
    final box = find.byWidgetPredicate((w) => w is RestBox && w.label == name);
    await tester.ensureVisible(box);
    await tester.pumpAndSettle();
    await tester.tap(box);
    await tester.pumpAndSettle();
  }

  /// The open picker's own controls: the stepper, a preset, the reset and
  /// Done (the topmost of each).
  Future<void> expectPickerReachable(WidgetTester tester, String reset) async {
    await expectReachable(tester, find.byTooltip('Longer rest').last, "the picker's stepper");
    await expectReachable(tester, find.widgetWithText(ChoiceChip, '5:00').last, 'a preset');
    await expectReachable(tester, find.text(reset), 'the reset');
    await expectReachable(tester, find.text('Done').last, "the picker's Done");
  }

  group("the workout's rest sheet, its strip and the picker", () {
    /// Back Squat 4 × 5: 1:30 after each set, 2:30 after set 3.
    final squat = [testRoutineItems.single.copyWith(targetSets: 4, setRestOverrides: [null, null, 150])];

    Future<void> openSheet(WidgetTester tester) async {
      await tester.tap(
          find.byWidgetPredicate((w) => w is Semantics && (w.properties.label?.endsWith(', change') ?? false)));
      await tester.pumpAndSettle();
      expect(find.text('Rest for Back Squat'), findsOneWidget);
    }

    testWidgets('tap targets and labels', (tester) async {
      final semantics = tester.ensureSemantics();
      await pumpSession(tester, items: squat);
      await openSheet(tester);
      await expectGuidelines(tester, 'the sheet and its strip');
      await tapBox(tester, 'after 3');
      expect(find.text('Same as set 1 (1:30)'), findsOneWidget);
      await expectGuidelines(tester, 'the picker');
      semantics.dispose();
    });

    testWidgets('200% on 360 × 640: nothing cut off, every control reachable', (tester) async {
      largeText(tester);
      await pumpSession(tester, size: small, items: squat);
      await openSheet(tester);
      await expectReachable(tester, find.widgetWithText(ChoiceChip, '5:00'), 'a preset');
      for (final box in ['after 1', 'after 2', 'after 3', 'Next']) {
        await expectReachable(tester, find.byWidgetPredicate((w) => w is RestBox && w.label == box), box);
      }
      await expectReachable(tester, find.text('Done'), 'Done');

      await tapBox(tester, 'after 3');
      await expectPickerReachable(tester, 'Same as set 1 (1:30)');
      await tester.tap(find.text('Done').last);
      await tester.pumpAndSettle();
      await expectReachable(tester, find.text('Done'), 'Done, after the picker');
      await tester.tap(find.text('Done'));
      await tester.pumpAndSettle();
      expect(find.text('Rest for Back Squat'), findsNothing);
    });
  });

  group("the builder's rest sheet and the picker", () {
    const bench = 'Barbell Bench Press';

    Future<void> openBuilder(WidgetTester tester, {Size size = phoneSize}) async {
      final app = await pumpApp(tester, size: size);
      await app.routines.save(Routine(id: 'routine-push', name: 'Push', createdAt: DateTime(2026)), [
        const RoutineExercise(
          id: 'item-bench',
          routineId: 'routine-push',
          exerciseId: 'seed-bench-press',
          targetSets: 4,
          targetReps: 8,
          targetWeight: 60,
          orderInRoutine: 0,
          restSeconds: 90,
          setRestOverrides: [null, null, 150],
          nextRestSeconds: 120,
        ),
      ]);
      unawaited(openRoutineBuilder(tester.element(find.byType(MainShell)), routine: app.routines.find('routine-push')));
      await tester.pumpAndSettle();
      expect(find.byType(RoutineBuilderScreen), findsOneWidget);
    }

    testWidgets('tap targets and labels', (tester) async {
      final semantics = tester.ensureSemantics();
      await openBuilder(tester);
      await openRestSheet(tester, bench);
      await expectGuidelines(tester, 'the sheet and its strip');
      await tapBox(tester, 'after 3');
      expect(find.text('Same as set 1 (1:30)'), findsOneWidget);
      await expectGuidelines(tester, 'the picker');
      semantics.dispose();
    });

    testWidgets('200% on 360 × 640: nothing cut off, every control reachable', (tester) async {
      largeText(tester);
      await openBuilder(tester, size: small);
      await openRestSheet(tester, bench);
      for (final box in ['after 1', 'after 2', 'after 3', 'Next']) {
        await expectReachable(tester, find.byWidgetPredicate((w) => w is RestBox && w.label == box), box);
      }
      await expectReachable(tester, find.text('Done'), 'Done');
      await tapBox(tester, 'Next');
      await expectPickerReachable(tester, 'Use app setting (Same as sets)');
      await tester.tap(find.text('Done').last);
      await tester.pumpAndSettle();
      await closeRestSheet(tester);
      expect(find.text('Rest for $bench'), findsNothing);
    });
  });

  group('the rest-alert cards', () {
    const ask = 'Hear when rest is over, even with your phone locked.';
    const exact = 'Exact timing (recommended): alerts can be minutes late without it.';
    const late = 'Rest alerts were late on this phone.';
    final inCard = find.byType(RestPermissionCard);

    testWidgets('the permission card, both steps: tap targets and labels', (tester) async {
      final semantics = tester.ensureSemantics();
      final s = await pumpSession(tester, firstWorkout: true);
      s.alerts.exactAllowed = false;
      expect(find.text(ask), findsOneWidget);
      await expectGuidelines(tester, 'step 1');
      await tester.tap(find.descendant(of: inCard, matching: find.text('Allow')));
      await tester.pumpAndSettle();
      expect(find.text(exact), findsOneWidget);
      await expectGuidelines(tester, 'step 2');
      semantics.dispose();
    });

    testWidgets('the permission card at 200% on 360 × 640, both steps', (tester) async {
      largeText(tester);
      final s = await pumpSession(tester, size: small, firstWorkout: true);
      s.alerts.exactAllowed = false;
      await expectReachable(tester, find.text(ask), 'step 1');
      await expectReachable(tester, find.descendant(of: inCard, matching: find.text('Not now')), 'Not now');
      await expectReachable(tester, find.descendant(of: inCard, matching: find.text('Allow')), 'Allow');
      await tester.tap(find.descendant(of: inCard, matching: find.text('Allow')));
      await tester.pumpAndSettle();
      await expectReachable(tester, find.text(exact), 'step 2');
      await expectReachable(tester, find.descendant(of: inCard, matching: find.text('Not now')), 'Not now, step 2');
      await expectReachable(tester, find.descendant(of: inCard, matching: find.text('Allow')), 'Allow, step 2');
    });

    /// A workout finished with the late-alert card asked for, on the
    /// summary with the card in view.
    Future<SessionHarness> summaryWithLateCard(WidgetTester tester, {Size size = phoneSize}) async {
      final s = await pumpSession(tester, size: size);
      s.alerts.exactAllowed = false;
      await s.app.settings.nudges.request(Nudge.lateRestAlerts);
      await tester.tap(find.text('Log set 1'));
      await tester.pump();
      s.rest.skip();
      await tester.pumpAndSettle();
      await tester.tap(find.text('Finish').first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Finish').last);
      await tester.pumpAndSettle();
      expect(find.byType(WorkoutSummaryScreen), findsOneWidget);
      await tester.scrollUntilVisible(find.text(late), 300, scrollable: find.byType(Scrollable).first);
      await tester.pumpAndSettle();
      return s;
    }

    testWidgets('the late-alert card with exact timing and all four battery tips: tap targets and labels',
        (tester) async {
      final semantics = tester.ensureSemantics();
      await summaryWithLateCard(tester);
      for (final maker in ['Xiaomi', 'Oppo / Realme', 'Tecno, Infinix, itel', 'Samsung']) {
        expect(find.textContaining('$maker: ', findRichText: true), findsOneWidget, reason: maker);
      }
      await tester.ensureVisible(find.text('Allow exact timing'));
      await tester.pumpAndSettle();
      await expectGuidelines(tester, 'the late-alert card');
      semantics.dispose();
    });

    testWidgets('the late-alert card at 200% on 360 × 640', (tester) async {
      largeText(tester);
      await summaryWithLateCard(tester, size: small);
      for (final maker in ['Xiaomi', 'Oppo / Realme', 'Tecno, Infinix, itel', 'Samsung']) {
        await expectReachable(tester, find.textContaining('$maker: ', findRichText: true), maker);
      }
      await expectReachable(tester, find.text('Allow exact timing'), 'Allow exact timing');
      await expectReachable(
          tester, find.descendant(of: find.byType(LateRestAlertsCard), matching: find.byTooltip('Close')), 'Close');
    });
  });
}
