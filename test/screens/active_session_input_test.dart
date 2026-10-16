import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/models/exercise.dart';
import 'package:workout_tracker/screens/active_session_screen.dart';
import 'package:workout_tracker/theme/app_palette.dart';
import 'package:workout_tracker/widgets/session/set_keypad.dart';

import '../support/fonts.dart';
import '../support/harness.dart';

void main() {
  // Real glyph widths, for the layout check at the end.
  setUpAll(loadAppFonts);

  /// A key of the workout's keypad.
  Finder key(String label) => find.descendant(of: find.byType(SetKeypad), matching: find.text(label));

  testWidgets('keypad: typing 60 replaces the weight, Hide keeps it', (tester) async {
    final s = await pumpSession(tester); // Back Squat 3 × 5 at 100 kg
    await tester.tap(find.bySemanticsLabel('Weight'));
    await tester.pumpAndSettle();
    expect(find.byType(SetKeypad), findsOneWidget);
    expect(find.bySemanticsLabel('Weight (kg)'), findsOneWidget, reason: 'the field being typed into');

    await tester.tap(key('6'));
    await tester.tap(key('0'));
    await tester.pump();
    expect(key('60▏'), findsOneWidget, reason: 'the first key replaces 100, never 1006');
    await tester.tap(find.bySemanticsLabel('Hide keypad'));
    await tester.pumpAndSettle();
    expect(find.byType(SetKeypad), findsNothing);
    expect(s.controller.exercises.single.draftWeight, 60);
    expect(find.text('60'), findsNWidgets(2), reason: 'the dock and the current row');

    await tester.tap(find.text('Log set 1'));
    await tester.pump();
    final stored = await s.app.sessions.getAllSets();
    expect(stored.single.actualWeight, 60);
  });

  testWidgets('keypad: the list behind it still scrolls and taps (owner, 12 Oct)', (tester) async {
    final s = await pumpSession(tester);
    await tester.tap(find.bySemanticsLabel('Weight'));
    await tester.pumpAndSettle();
    expect(find.byType(SetKeypad), findsOneWidget);

    // A tap on another value moves the keypad there; what was typed is kept.
    await tester.tap(key('7'));
    await tester.tap(key('0'));
    await tester.tap(find.bySemanticsLabel('Set 2 reps'));
    await tester.pumpAndSettle();
    expect(find.byType(SetKeypad), findsOneWidget);
    expect(find.bySemanticsLabel('Reps'), findsWidgets);
    final e = s.controller.exercises.single;
    expect(s.controller.rowValues(e, (setNumber: 1, side: null)).weightKg, 70);

    // A drag on the list scrolls it rather than being swallowed by a barrier.
    final list = tester.state<ScrollableState>(find.byType(Scrollable).first);
    final before = list.position.pixels;
    await tester.drag(find.text('Back Squat').first, const Offset(0, -200));
    await tester.pumpAndSettle();
    expect(find.byType(SetKeypad), findsOneWidget, reason: 'scrolling keeps the keypad');
    if (list.position.maxScrollExtent > 0) expect(list.position.pixels, isNot(before));
  });

  testWidgets('keypad: swiped down, it keeps what was typed (owner, 12 Oct)', (tester) async {
    final s = await pumpSession(tester);
    await tester.tap(find.bySemanticsLabel('Weight'));
    await tester.pumpAndSettle();
    await tester.tap(key('9'));
    await tester.tap(key('0'));
    await tester.pump();
    await tester.fling(find.byType(SetKeypad), const Offset(0, 600), 2000);
    await tester.pumpAndSettle();
    expect(find.byType(SetKeypad), findsNothing);
    expect(s.controller.exercises.single.draftWeight, 90);
  });

  testWidgets('keypad: an out-of-range value typed and swiped away is dropped', (tester) async {
    final s = await pumpSession(tester);
    await tester.tap(find.bySemanticsLabel('Reps'));
    await tester.pumpAndSettle();
    await tester.tap(key('0'));
    await tester.pump();
    await tester.fling(find.byType(SetKeypad), const Offset(0, 600), 2000);
    await tester.pumpAndSettle();
    expect(find.byType(SetKeypad), findsNothing);
    expect(s.controller.exercises.single.draftReps, 5);
  });

  testWidgets('keypad: Next goes from the weight to the reps, then to the next set', (tester) async {
    final s = await pumpSession(tester);
    final squat = s.controller.exercises.single;
    await tester.tap(find.bySemanticsLabel('Weight'));
    await tester.pumpAndSettle();
    await tester.tap(key('Next'));
    await tester.pumpAndSettle();
    await tester.tap(key('8'));
    await tester.tap(key('Next'));
    await tester.pumpAndSettle();
    expect(squat.editOf((setNumber: 1, side: null))?.reps, 8, reason: 'set 1 keeps its 8 reps');
    expect(s.controller.currentRowOf(squat).setNumber, 2, reason: 'Next moved on to set 2');
    await tester.tap(find.bySemanticsLabel('Plus 2.5 kg'));
    await tester.pumpAndSettle();
    expect(s.controller.rowValues(squat, (setNumber: 2, side: null)).weightKg, 102.5, reason: '± steps the field');
    await tester.tap(find.bySemanticsLabel('Hide keypad'));
    await tester.pumpAndSettle();
    expect(squat.draftReps, 5, reason: "set 2's own reps");
  });

  testWidgets("keypad: on a set's first side the last field's key is Done, so Log logs that side (F243)",
      (tester) async {
    final s = await pumpSession(tester);
    await s.app.library.setDetails('seed-back-squat', isUnilateral: true, weakerSide: Side.left);
    await tester.pump();
    final squat = s.controller.exercises.single;
    await tester.tap(find.bySemanticsLabel('Reps').first);
    await tester.pumpAndSettle();
    expect(key('Done'), findsOneWidget);
    await tester.tap(key('8'));
    await tester.tap(key('Done'));
    await tester.pumpAndSettle();
    expect(find.byType(SetKeypad), findsNothing);
    expect(s.controller.currentRowOf(squat), (setNumber: 1, side: Side.left), reason: 'still the side typed');
    await tester.tap(find.text('Log set 1, left side'));
    await tester.pump();
    expect(squat.entryFor((setNumber: 1, side: Side.left))?.actualReps, 8);
    expect(s.controller.rowValues(squat, (setNumber: 1, side: Side.right)).reps, 8, reason: 'the other side copies it');
    s.rest.skip();
  });

  testWidgets('keypad: an untouched weight in lb does not drift', (tester) async {
    final s = await pumpSession(tester, prefs: {'settings.unit': 'lb'});
    await tester.tap(find.bySemanticsLabel('Weight'));
    await tester.pumpAndSettle();
    await tester.tap(find.bySemanticsLabel('Hide keypad'));
    await tester.pumpAndSettle();
    expect(s.controller.exercises.single.draftWeight, 100, reason: 'still exactly 100 kg');
  });

  testWidgets('keypad: 0 reps is refused with a message and the value stays', (tester) async {
    final s = await pumpSession(tester);
    await tester.tap(find.bySemanticsLabel('Reps'));
    await tester.pumpAndSettle();
    await tester.tap(key('0'));
    await tester.tap(key('Next'));
    await tester.pumpAndSettle();
    expect(find.text('At least 1 rep'), findsOneWidget);
    expect(find.byType(SetKeypad), findsOneWidget, reason: 'it stays open to retype');
    expect(s.controller.exercises.single.draftReps, 5);
  });

  testWidgets('stepper, timer and rest-chip targets are at least 48 dp', (tester) async {
    await pumpSession(tester);
    void expectTarget(String label, {double minHeight = 48}) {
      final size = tester.getSize(find.bySemanticsLabel(label));
      expect(size.width, greaterThanOrEqualTo(48), reason: '$label is $size');
      expect(size.height, greaterThanOrEqualTo(minHeight), reason: '$label is $size');
    }

    for (final b in ['Decrease Reps', 'Increase Reps', 'Decrease Weight (kg)', 'Increase Weight (kg)']) {
      expectTarget(b);
    }
    final startRest = tester.getSize(find.byTooltip('Start rest'));
    expect(startRest.shortestSide, greaterThanOrEqualTo(48), reason: 'Start rest is $startRest');
    expectTarget('Rest 1:30, change');
    expectTarget('Add set to Back Squat');
    expectTarget('Plates: 20 + 2×25 + 2×15');
    expectTarget('Set 1, normal. Change set type');
    expectTarget('Mark set 1 done');
    expectTarget('Set 2 weight');
    expectTarget('Set 2 reps');
    expectTarget('Undo');

    // The rest panel's buttons, while resting.
    await tester.tap(find.byTooltip('Start rest'));
    await tester.pump();
    expectTarget('15 seconds less rest');
    expectTarget('15 seconds more rest');
    expectTarget('Skip rest');

    expectTarget('Details for Back Squat');

    // The padding around the rest pill is part of its target.
    final chip = tester.getRect(find.bySemanticsLabel('Rest 1:30, change'));
    await tester.tapAt(chip.topLeft + const Offset(4, 2));
    await tester.pumpAndSettle();
    expect(find.text('Rest for Back Squat'), findsOneWidget);
  });

  testWidgets('the header\'s minimise button is a 48 dp target around its 44 dp circle',
      (tester) async {
    final s = await pumpSession(tester);
    // With nothing logged, minimising discards: log one first.
    await tester.tap(find.text('Log set 1'));
    await tester.pump();
    final minimise = find.byTooltip('Minimise workout');
    final rect = tester.getRect(minimise);
    expect(rect.size, const Size.square(48));
    expect(
      tester.getSemantics(minimise),
      isSemantics(tooltip: 'Minimise workout', isButton: true, hasTapAction: true, isEnabled: true,
          hasEnabledState: true),
    );

    // A tap in the margin outside the circle still counts.
    await tester.tapAt(rect.topLeft + const Offset(1, 1));
    await tester.pumpAndSettle();
    expect(find.byType(ActiveSessionScreen), findsNothing, reason: 'back on the tabs');
    expect(s.app.history.inProgress.single.id, s.controller.session.id);
  });

  testWidgets('a stepper button at its limit reads as disabled', (tester) async {
    await pumpSession(tester, items: [testRoutineItems.single.copyWith(targetReps: 1, targetWeight: 0)]);
    expect(
      tester.getSemantics(find.bySemanticsLabel('Decrease Reps')),
      isSemantics(isButton: true, hasEnabledState: true, isEnabled: false),
      reason: '1 rep is the least',
    );
    expect(
      tester.getSemantics(find.bySemanticsLabel('Decrease Weight (kg)')),
      isSemantics(isButton: true, hasEnabledState: true, isEnabled: false),
      reason: '0 kg is the least',
    );
    expect(
      tester.getSemantics(find.bySemanticsLabel('Increase Reps')),
      isSemantics(isButton: true, hasEnabledState: true, isEnabled: true, hasTapAction: true),
    );
  });

  testWidgets('the exercise thumbnail is a labelled button that opens the details',
      (tester) async {
    await pumpSession(tester);
    await tester.tap(find.bySemanticsLabel('Details for Back Squat'));
    await tester.pumpAndSettle();
    expect(find.text('Notes'), findsOneWidget);
  });

  testWidgets('a stepper reads as one adjustable value', (tester) async {
    final semantics = tester.ensureSemantics();
    final s = await pumpSession(tester);
    final weight = find.semantics.byLabel('Weight');
    // The value and the values a swipe up or down leads to, which screen
    // readers announce after the swipe.
    expect(
      weight.evaluate().single,
      isSemantics(
        label: 'Weight',
        value: '100 kilograms',
        increasedValue: '102.5 kilograms',
        decreasedValue: '97.5 kilograms',
        hasTapAction: true,
        hasIncreaseAction: true,
        hasDecreaseAction: true,
      ),
    );

    tester.semantics.performAction(weight, SemanticsAction.increase);
    await tester.pump();
    expect(s.controller.exercises.single.draftWeight, 102.5);
    expect(weight.evaluate().single,
        isSemantics(label: 'Weight', value: '102.5 kilograms', increasedValue: '105 kilograms'));

    final reps = find.semantics.byLabel('Reps');
    expect(reps.evaluate().single,
        isSemantics(label: 'Reps', value: '5', increasedValue: '6', decreasedValue: '4'));
    s.controller.updateDraft(s.controller.exercises.single, reps: 1);
    await tester.pump();
    expect(reps.evaluate().single,
        isSemantics(label: 'Reps', value: '1', increasedValue: '2', hasDecreaseAction: false),
        reason: 'no step below 1 rep');

    tester.semantics.tap(reps);
    await tester.pumpAndSettle();
    expect(find.byType(SetKeypad), findsOneWidget, reason: 'double tap opens the keypad');
    semantics.dispose();
  });

  testWidgets('exercise names and set values render in primary text', (tester) async {
    await pumpSession(tester);
    final p = tester.element(find.text('Back Squat').first).palette;
    Color? colorOf(Finder text) => tester
        .widget<RichText>(find.descendant(of: text, matching: find.byType(RichText)))
        .text
        .style
        ?.color;

    expect(colorOf(find.text('Back Squat').first), p.textPrimary, reason: 'the card title');
    await tester.tap(find.text('Log set 1'));
    await tester.pump();
    // Set 1 logged, set 2 current, set 3 still to do; then the dock.
    final weights = find.text('100');
    expect(weights, findsNWidgets(4));
    expect(colorOf(weights.at(0)), p.textPrimary, reason: 'logged');
    expect(colorOf(weights.at(1)), p.textPrimary, reason: 'current');
    expect(colorOf(weights.at(2)), p.textPrimary,
        reason: 'pending too: the plan reads as clearly as what is logged (owner, 12 Oct)');
  });

  testWidgets('the card fits a 360 dp phone at text scale 1.3', (tester) async {
    tester.platformDispatcher.textScaleFactorTestValue = 1.3;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final s = await pumpSession(tester, size: const Size(360, 640), prefs: {'settings.unit': 'lb'});
    final e = s.controller.exercises.single;
    s.controller.updateDraft(e, reps: 12, weight: 1000 / 2.2046226218);
    await tester.pump();
    expect(find.text('1000'), findsNWidgets(2), reason: 'the dock and the current row');
    expect(tester.getSize(find.bySemanticsLabel('Increase Weight (lb)')).width, 48);
    // A RenderFlex overflow would have failed the test by now.
  });
}
