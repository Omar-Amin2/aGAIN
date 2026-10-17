import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/config/rest_limits.dart';
import 'package:workout_tracker/models/rest_plan.dart';
import 'package:workout_tracker/state/rest_store.dart';
import 'package:workout_tracker/widgets/common.dart';
import 'package:workout_tracker/widgets/rest_plan_strip.dart';

import '../support/fonts.dart';
import '../support/harness.dart';

/// The card's rest row (hevy-reference H9) and the rest sheet it opens
/// (roadmap §3.9): what the row says, Beginners' read-only line, edits
/// that go to this workout only, the per-set strip with the sets done off
/// and the next one highlighted, and the list put back where it was.
void main() {
  setUpAll(loadAppFonts);

  /// Back Squat 4 × 5: 1:30 after each set, 2:30 after set 3.
  final squat = [
    testRoutineItems.single.copyWith(targetSets: 4, setRestOverrides: [null, null, 150]),
  ];

  Finder rowButton(String label) => find.bySemanticsLabel('$label, change');

  Future<void> openSheet(WidgetTester tester) async {
    await tester.tap(find.byWidgetPredicate((w) => w is Semantics && (w.properties.label?.endsWith(', change') ?? false)));
    await tester.pumpAndSettle();
    expect(find.text('Rest for Back Squat'), findsOneWidget);
  }

  Future<void> logAndSkip(WidgetTester tester, SessionHarness s, int n) async {
    await tester.tap(find.text('Log set $n'));
    await tester.pump();
    s.rest.skip();
    await tester.pump();
  }

  testWidgets('the rest row: "Rest 1:30 · 1 custom", "Rest 2:30 · next set", "Rest off"', (tester) async {
    final s = await pumpSession(tester, items: squat);
    expect(find.text('Rest 1:30 · 1 custom'), findsOneWidget);
    expect(rowButton('Rest 1:30, 1 custom'), findsOneWidget, reason: 'an accent text button');

    await logAndSkip(tester, s, 1);
    expect(find.text('Rest 1:30 · 1 custom'), findsOneWidget, reason: 'set 2 rests the 1:30 too');
    await logAndSkip(tester, s, 2);
    expect(find.text('Rest 2:30 · next set'), findsOneWidget, reason: "set 3's own value is next");
    await logAndSkip(tester, s, 3);
    expect(find.text('Rest 1:30 · 1 custom'), findsOneWidget, reason: 'the last set: none, the usual line');

    s.controller.setRest(s.controller.exercises.single, RestLimits.off);
    await tester.pump();
    expect(find.text('Rest off · 1 custom'), findsOneWidget);
  });

  testWidgets('an edit that changes the rest under way moves it, once, as the sheet closes', (tester) async {
    final s = await pumpSession(tester, items: squat);
    await tester.tap(find.text('Log set 1'));
    await tester.pump();
    expect(s.rest.totalSeconds, 90);
    final generation = s.rest.generation;
    await openSheet(tester);
    await tester.tap(find.widgetWithText(ChoiceChip, '3:00').first);
    await tester.pump();
    expect(s.rest.totalSeconds, 90, reason: 'not while the sheet is open');
    await tester.tap(find.text('Done'));
    await tester.pumpAndSettle();
    expect(s.rest.endsAt, s.rest.startedAt!.add(const Duration(seconds: 180)), reason: 'from when it started');
    expect((s.rest.generation, s.rest.adjusted), (generation, false), reason: 'the same rest, the plan holds it');
    expect(find.text('This rest is now 3:00 too.'), findsOneWidget);

    // An edit that leaves this rest's value alone (set 3's own) moves nothing.
    await openSheet(tester);
    await tester.tap(find.bySemanticsLabel(RegExp(r'^Rest after set 3, ')));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ChoiceChip, '5:00').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Done'));
    await tester.pumpAndSettle();
    expect(s.rest.totalSeconds, 180);

    // Skipped (the lock screen) while the sheet was open: nothing to move.
    await openSheet(tester);
    await tester.tap(find.widgetWithText(ChoiceChip, '2:00').first);
    await tester.pump();
    s.rest.skip();
    await tester.tap(find.text('Done'));
    await tester.pumpAndSettle();
    expect(s.rest.isActive, isFalse);
    expect(find.text('This rest is now 2:00 too.'), findsNothing);
  });

  testWidgets('a plain exercise: "Rest 1:30", and "Rest off" once it is off', (tester) async {
    final s = await pumpSession(tester);
    expect(find.text('Rest 1:30'), findsOneWidget);
    s.controller.setRest(s.controller.exercises.single, RestLimits.off);
    await tester.pump();
    expect(find.text('Rest off'), findsOneWidget);
  });

  testWidgets('Beginners see the rest row as text, never hidden, opening nothing', (tester) async {
    final semantics = tester.ensureSemantics();
    await pumpSession(tester, items: squat, prefs: {'training.level': 'beginner'});
    // Beside calibration's start weight, the time alone (the ⏳ says what
    // it is); a screen reader hears it whole.
    expect(find.text('1:30 · 1 custom'), findsOneWidget);
    expect(find.text('Start with 100 kg'), findsOneWidget);
    expect(rowButton('Rest 1:30, 1 custom'), findsNothing);
    expect(
      tester.getSemantics(find.bySemanticsLabel('Rest 1:30, 1 custom')),
      isSemantics(label: 'Rest 1:30, 1 custom', isButton: false, hasTapAction: false),
    );
    await tester.tap(find.text('1:30 · 1 custom'));
    await tester.pumpAndSettle();
    expect(find.text('Rest for Back Squat'), findsNothing);
    semantics.dispose();
  });

  testWidgets('the sheet edits this workout only, kept for a restart; the routine waits for the finish',
      (tester) async {
    final s = await pumpSession(tester, items: squat);
    final e = s.controller.exercises.single;
    await openSheet(tester);
    expect(find.text('Every set'), findsOneWidget);
    expect(find.text('Applies to this workout. You can save it to Legs when you finish.'), findsOneWidget);
    for (final preset in ['Off', '1:00', '1:30', '2:00', '3:00', '5:00']) {
      expect(find.widgetWithText(ChoiceChip, preset), findsOneWidget, reason: preset);
    }

    await tester.tap(find.widgetWithText(ChoiceChip, '2:00'));
    await tester.pump();
    expect(e.restSeconds, 120);
    expect(e.rest.overrideFor(3), 150, reason: 'per-set values stay');
    // The stepper follows, and goes down to Off.
    expect(find.descendant(of: find.byType(RestStepper), matching: find.text('2:00')), findsOneWidget);

    await tester.tap(find.text('Done'));
    await tester.pumpAndSettle();
    expect(find.text('Rest 2:00 · 1 custom'), findsOneWidget);
    expect(s.app.routines.itemsFor(testRoutine.id).single.rest.defaultSeconds, 90, reason: 'the routine as it was');
    final kept = SessionRestPlan.fromJson(
        jsonDecode(s.app.prefs.getString(RestStore.sessionPlanKey(s.controller.session.id))!));
    expect(kept!.plans.values.single.defaultSeconds, 120, reason: 'rest.sessionPlan.<id>, for a restart');
    expect(s.controller.restChanges.single.session.defaultSeconds, 120, reason: 'offered at the finish');

    // Logging rests the new value.
    await tester.tap(find.text('Log set 1'));
    await tester.pump();
    expect(s.rest.totalSeconds, 120);
    s.rest.skip();
  });

  testWidgets('the strip: sets done off, the next one highlighted, one box edited, reset, and → Next',
      (tester) async {
    final semantics = tester.ensureSemantics();
    final s = await pumpSession(tester, items: squat);
    final e = s.controller.exercises.single;
    await logAndSkip(tester, s, 1);
    await openSheet(tester);

    // after 1, after 2, after 3, → Next.
    expect(find.byType(RestBox), findsNWidgets(4));
    expect(
      tester.getSemantics(find.bySemanticsLabel(RegExp(r'^Rest after set 1, '))),
      isSemantics(isButton: true, hasEnabledState: true, isEnabled: false),
      reason: 'set 1 is done',
    );
    expect(
      tester.getSemantics(find.bySemanticsLabel('Rest after set 2, 1 minute 30 seconds, same as set 1, next')),
      isSemantics(isButton: true, isEnabled: true, hasEnabledState: true, isSelected: true, hasSelectedState: true),
      reason: 'set 2 is next',
    );
    expect(find.bySemanticsLabel('Rest after set 3, 2 minutes 30 seconds, custom'), findsOneWidget);
    expect(find.bySemanticsLabel('Rest before the next exercise, 1 minute 30 seconds, from Settings'), findsOneWidget);

    // A done box does nothing.
    await tester.tap(find.bySemanticsLabel(RegExp(r'^Rest after set 1, ')));
    await tester.pumpAndSettle();
    expect(find.text('Rest after set 1'), findsNothing);

    // Set 2's own 3:00.
    await tester.tap(find.bySemanticsLabel(RegExp(r'^Rest after set 2, ')));
    await tester.pumpAndSettle();
    expect(find.text('Rest after set 2'), findsOneWidget);
    await tester.tap(find.widgetWithText(ChoiceChip, '3:00').last);
    await tester.pumpAndSettle();
    expect(e.rest.overrideFor(2), 180);
    expect(e.restSeconds, 90);
    expect(find.bySemanticsLabel('Rest after set 2, 3 minutes, custom, next'), findsOneWidget);

    // Back to set 1's: the routine sets none for it.
    await tester.tap(find.bySemanticsLabel(RegExp(r'^Rest after set 2, ')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Same as set 1 (1:30)'));
    await tester.pumpAndSettle();
    expect(e.rest.overrideFor(2), isNull);

    // → Next, stepped and Done.
    await tester.tap(find.bySemanticsLabel(RegExp(r'^Rest before the next exercise, ')));
    await tester.pumpAndSettle();
    expect(find.text('Rest before the next exercise'), findsOneWidget);
    await tester.tap(find.byTooltip('Longer rest').last);
    await tester.pump();
    await tester.tap(find.text('Done').last);
    await tester.pumpAndSettle();
    expect(e.rest.nextSeconds, 105);
    expect(find.bySemanticsLabel('Rest before the next exercise, 1 minute 45 seconds, custom'), findsOneWidget);
    await tester.tap(find.bySemanticsLabel(RegExp(r'^Rest before the next exercise, ')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Use app setting (1:30)'));
    await tester.pumpAndSettle();
    expect(e.rest.nextSeconds, isNull);

    // After 3, stepped and closed with the X: kept, as the sheet keeps its
    // own stepper.
    await tester.tap(find.bySemanticsLabel(RegExp(r'^Rest after set 3, ')));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Longer rest').last);
    await tester.pump();
    await tester.tap(find.byTooltip('Close').last);
    await tester.pumpAndSettle();
    expect(e.rest.overrideFor(3), 165);
    expect(find.text('Rest for Back Squat'), findsOneWidget, reason: 'only the picker closed');
    await tester.tap(find.bySemanticsLabel(RegExp(r'^Rest after set 3, ')));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Shorter rest').last);
    await tester.pump();
    await tester.tap(find.text('Done').last);
    await tester.pumpAndSettle();
    expect(e.rest.overrideFor(3), 150);
    expect(s.app.routines.itemsFor(testRoutine.id).single.rest, squat.single.rest, reason: 'this workout only');
    semantics.dispose();
  });

  testWidgets("a reset on the routine's own value: no value of its own, which follows Every set and saves as NULL",
      (tester) async {
    final semantics = tester.ensureSemantics();
    // Set 3's 2:30 and → Next 2:30, both the routine's.
    final s = await pumpSession(tester, items: [squat.single.copyWith(nextRestSeconds: () => 150)]);
    final e = s.controller.exercises.single;
    await openSheet(tester);

    await tester.tap(find.bySemanticsLabel(RegExp(r'^Rest before the next exercise, ')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Use app setting (1:30)'));
    await tester.pumpAndSettle();
    expect(e.rest.nextSeconds, isNull, reason: 'not a fixed 1:30: Settings, as it is then');
    expect(find.bySemanticsLabel('Rest before the next exercise, 1 minute 30 seconds, from Settings'), findsOneWidget);

    await tester.tap(find.bySemanticsLabel(RegExp(r'^Rest after set 3, ')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Same as set 1 (1:30)'));
    await tester.pumpAndSettle();
    expect(e.rest.overrideFor(3), isNull, reason: 'not a custom 1:30');
    expect(find.bySemanticsLabel('Rest after set 3, 1 minute 30 seconds, same as set 1'), findsOneWidget);

    // Both follow "Every set" from now on.
    await tester.tap(find.widgetWithText(ChoiceChip, '2:00').first);
    await tester.pump();
    expect(find.bySemanticsLabel('Rest after set 3, 2 minutes, same as set 1'), findsOneWidget);
    expect(find.bySemanticsLabel('Rest before the next exercise, 2 minutes, from Settings'), findsOneWidget);
    // Offered at the finish as NULLs, not as fixed values.
    expect(s.controller.restChanges.single.session, const RestPlan(defaultSeconds: 120));

    // "As in Legs" brings the routine's back.
    await tester.tap(find.bySemanticsLabel(RegExp(r'^Rest after set 3, ')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('As in Legs (2:30)'));
    await tester.pumpAndSettle();
    expect(e.rest.overrideFor(3), 150);
    await tester.tap(find.bySemanticsLabel(RegExp(r'^Rest before the next exercise, ')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('As in Legs (2:30)'));
    await tester.pumpAndSettle();
    expect(e.rest.nextSeconds, 150);
    semantics.dispose();
  });

  testWidgets('an exercise added in the workout rests one value: no strip', (tester) async {
    final s = await pumpSession(tester);
    s.controller.addExercise(s.app.library.find('seed-leg-press')!);
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.text('Leg Press').first, 200, scrollable: find.byType(Scrollable).first);
    await tester.tap(find.bySemanticsLabel(RegExp(r'^Rest \d:\d\d, change$')).last);
    await tester.pumpAndSettle();
    expect(find.text('Rest for Leg Press'), findsOneWidget);
    expect(find.byType(RestPlanStrip), findsNothing);
    expect(find.text('Applies to this workout.'), findsOneWidget);
  });

  testWidgets("closing the sheet puts the list back where it was (review C6)", (tester) async {
    final s = await pumpSession(tester, items: [
      ...squat,
      testRoutineItems.single.copyWith(id: 'item-squat-2', orderInRoutine: 1),
    ]);
    final list = tester.state<ScrollableState>(find.byType(Scrollable).first);
    list.position.jumpTo(120);
    await tester.pump();
    // The second card's row, in view.
    await tester.tap(find.bySemanticsLabel(RegExp(r', change$')).last);
    await tester.pumpAndSettle();
    expect(find.text('Rest for Back Squat'), findsOneWidget);
    // Something moves the list meanwhile (a card growing, the dock).
    list.position.jumpTo(0);
    await tester.tap(find.widgetWithText(ChoiceChip, '2:00'));
    await tester.pump();
    await tester.tap(find.text('Done'));
    await tester.pumpAndSettle();
    expect(list.position.pixels, 120);
    expect(s.controller.exercises.last.restSeconds, 120);
  });

  group('the strip and its picker (shared with the builder)', () {
    test('boxes: max(1, n − 1) between sets, then → Next', () {
      expect(RestPlanStrip.slotsFor(1), const [RestSlot.after(1), RestSlot.next()]);
      expect(RestPlanStrip.slotsFor(4),
          const [RestSlot.after(1), RestSlot.after(2), RestSlot.after(3), RestSlot.next()]);
    });

    test('values fall back as the resolver does; styles say whose value it is', () {
      const plan = RestPlan(defaultSeconds: 120, overrides: [null, null, 180]);
      expect(RestPlanStrip.valueOf(const RestSlot.after(1), plan), 120);
      expect(RestPlanStrip.valueOf(const RestSlot.after(2), plan), 120);
      expect(RestPlanStrip.valueOf(const RestSlot.after(3), plan), 180);
      expect(RestPlanStrip.valueOf(const RestSlot.next(), plan), 120, reason: 'Same as sets');
      expect(RestPlanStrip.valueOf(const RestSlot.next(), plan, nextFallback: 0), 0);
      expect(RestPlanStrip.styleOf(const RestSlot.after(1), plan), RestBoxStyle.standard);
      expect(RestPlanStrip.styleOf(const RestSlot.after(2), plan), RestBoxStyle.ghost);
      expect(RestPlanStrip.styleOf(const RestSlot.after(3), plan), RestBoxStyle.custom);
      expect(RestPlanStrip.styleOf(const RestSlot.next(), plan.withNext(60)), RestBoxStyle.custom);
      expect(RestPlanStrip.describe(const RestSlot.after(3), 180, RestBoxStyle.custom, sets: 4),
          'Rest after set 3, 3 minutes, custom');
      expect(RestPlanStrip.nextSlot(4, 0), const RestSlot.after(1));
      expect(RestPlanStrip.nextSlot(4, 2), const RestSlot.after(3));
      expect(RestPlanStrip.nextSlot(4, 3), const RestSlot.next());
    });

    test('the summary line', () {
      const plan = RestPlan(defaultSeconds: 120, overrides: [null, 150, 180]);
      expect(restSummary(plan, 4), 'Rest 2:00 · 2 custom');
      expect(restSummary(plan, 3), 'Rest 2:00 · 1 custom', reason: 'a box past the last set is hidden');
      expect(restSummary(const RestPlan(defaultSeconds: 0), 3), 'Rest off');
      expect(restSummary(plan, 4, short: true), '2:00 · 2 custom');
    });

    test('RestStepper.step: Off below 0:15 only with allowOff', () {
      expect(RestStepper.step(15, -15, allowOff: true), RestLimits.off);
      expect(RestStepper.step(RestLimits.off, 15, allowOff: true), 15);
      expect(RestStepper.step(RestLimits.off, -15, allowOff: true), isNull);
      expect(RestStepper.step(15, -15), isNull);
      expect(RestStepper.step(900, 15, allowOff: true), isNull);
      expect(RestStepper.step(90, 15), 105);
    });

    testWidgets('boxes are 64 × 48 at least, wrap past a line, and read as one button each', (tester) async {
      await pumpApp(tester, size: const Size(360, 640));
      int? tapped;
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: Padding(
            padding: const EdgeInsets.all(16),
            child: RestPlanStrip(
              plan: const RestPlan(defaultSeconds: 120, overrides: [null, null, 180]),
              sets: 8,
              onTap: (slot) => tapped = slot.set ?? 0,
            ),
          ),
        ),
      ));
      final boxes = find.byType(RestBox);
      expect(boxes, findsNWidgets(8), reason: '7 between sets and → Next');
      for (final box in tester.widgetList(boxes)) {
        final size = tester.getSize(find.byWidget(box));
        expect(size.width >= RestBox.size.width && size.height >= RestBox.size.height, isTrue, reason: '$size');
      }
      expect(tester.getTopLeft(boxes.last).dy, greaterThan(tester.getTopLeft(boxes.first).dy),
          reason: 'the Wrap breaks onto a second line');
      await tester.tap(find.bySemanticsLabel('Rest after set 3, 3 minutes, custom'));
      expect(tapped, 3);
    });

    testWidgets('the picker: the stepper goes to Off, presets pick at once, reset goes back', (tester) async {
      await pumpApp(tester);
      final results = <RestPick?>[];
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () async => results.add(await showRestPicker(context,
                  title: 'Rest after set 3', seconds: 15, resetLabel: 'Same as set 1 (2:00)')),
              child: const Text('open'),
            ),
          ),
        ),
      ));
      Future<void> open() async {
        await tester.tap(find.text('open'));
        await tester.pumpAndSettle();
      }

      await open();
      await tester.tap(find.byTooltip('Shorter rest'));
      await tester.pump();
      expect(find.descendant(of: find.byType(RestStepper), matching: find.text('Off')), findsOneWidget);
      await tester.tap(find.text('Done'));
      await tester.pumpAndSettle();
      await open();
      await tester.tap(find.widgetWithText(ChoiceChip, '5:00'));
      await tester.pumpAndSettle();
      await open();
      await tester.tap(find.text('Same as set 1 (2:00)'));
      await tester.pumpAndSettle();
      expect(results, const [RestPick.seconds(0), RestPick.seconds(300), RestPick.reset()]);
    });

    testWidgets('the picker closed with the X, a tap outside or a swipe keeps what the stepper shows', (tester) async {
      await pumpApp(tester);
      final results = <RestPick?>[];
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () async => results.add(await showRestPicker(context, title: 'Big lifts', seconds: 120)),
              child: const Text('open'),
            ),
          ),
        ),
      ));
      Future<void> openAndStep(List<String> taps) async {
        await tester.tap(find.text('open'));
        await tester.pumpAndSettle();
        for (final t in taps) {
          await tester.tap(find.byTooltip(t));
          await tester.pump();
        }
      }

      await openAndStep(['Longer rest']);
      await tester.tap(find.byTooltip('Close'));
      await tester.pumpAndSettle();
      await openAndStep(['Longer rest', 'Longer rest']);
      await tester.tapAt(const Offset(20, 20));
      await tester.pumpAndSettle();
      await openAndStep(['Shorter rest']);
      await tester.fling(find.text('Big lifts'), const Offset(0, 400), 2000);
      await tester.pumpAndSettle();
      expect(results, const [RestPick.seconds(135), RestPick.seconds(150), RestPick.seconds(105)]);

      // Stepped there and back: nothing changed, so nothing is written.
      await openAndStep(['Longer rest', 'Shorter rest']);
      await tester.tap(find.byTooltip('Close'));
      await tester.pumpAndSettle();
      await openAndStep([]);
      await tester.tap(find.byTooltip('Close'));
      await tester.pumpAndSettle();
      expect(results.skip(3), [null, null]);
    });
  });
}
