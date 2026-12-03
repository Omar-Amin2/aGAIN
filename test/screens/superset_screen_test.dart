// Supersets and circuits on screen (P7, hevy-reference §2.8, §2.10–2.11,
// H10, §7.5, §7.6): the card's ⋮ "Add to superset" and its sheet
// ("Superset Back Squat with…"), the pill and the 3 dp rail with the
// group's letter, the round's rest and Smart Superset Scrolling, Remove
// from superset with Undo, a member dragged away, the builder's ⋮ and its
// save, History's bracket, and the session's layout budget with a superset.
import 'dart:async';

import 'package:flutter/gestures.dart' show kLongPressTimeout;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/models/routine.dart';
import 'package:workout_tracker/models/routine_exercise.dart';
import 'package:workout_tracker/screens/active_session_screen.dart';
import 'package:workout_tracker/screens/main_shell.dart';
import 'package:workout_tracker/screens/routine_builder_screen.dart';
import 'package:workout_tracker/state/active_session_controller.dart';
import 'package:workout_tracker/widgets/exercise_reorder.dart';
import 'package:workout_tracker/widgets/rest_timer_bar.dart';
import 'package:workout_tracker/widgets/session/exercise_card.dart';
import 'package:workout_tracker/widgets/session/set_dock.dart';
import 'package:workout_tracker/widgets/session_tile.dart';
import 'package:workout_tracker/widgets/superset_tag.dart';

import '../support/builder.dart';
import '../support/fonts.dart';
import '../support/harness.dart';
import '../support/workout_menu.dart';

void main() {
  setUpAll(loadAppFonts);

  RoutineExercise item(String id, String exercise, int order,
          {int sets = 3, int reps = 8, double kg = 50, int rest = 90, int? group}) =>
      RoutineExercise(
          id: id,
          routineId: 'routine-legs',
          exerciseId: exercise,
          targetSets: sets,
          targetReps: reps,
          targetWeight: kg,
          orderInRoutine: order,
          restSeconds: rest,
          supersetGroup: group);

  RoutineExercise squat({int sets = 3, int? group}) =>
      item('item-squat', 'seed-back-squat', 0, sets: sets, reps: 5, kg: 100, rest: 90, group: group);
  RoutineExercise legPress({int sets = 3, int? group}) =>
      item('item-leg-press', 'seed-leg-press', 1, sets: sets, reps: 10, kg: 160, rest: 120, group: group);
  final curl = item('item-curl', 'seed-bicep-curl', 2, reps: 12, kg: 12, rest: 60);

  Future<void> openMenu(WidgetTester tester, String exercise) async {
    final button = find.byTooltip('Options for $exercise');
    await tester.ensureVisible(button);
    await tester.pumpAndSettle();
    await tester.tap(button);
    await tester.pumpAndSettle();
  }

  /// The open superset sheet's row for [exercise].
  Finder sheetRow(String exercise) =>
      find.ancestor(of: find.text(exercise).last, matching: find.byType(InkWell)).first;

  Finder spoken(String label) => find.bySemanticsLabel(label, skipOffstage: false);

  testWidgets(
      '⋮ Add to superset pairs two cards (pill, rail, letter); Log goes round with no rest between them; '
      'a third makes a circuit; Remove from superset has Undo', (tester) async {
    final semantics = tester.ensureSemantics();
    final s = await pumpSession(tester, items: [squat(), legPress(), curl]);
    final c = s.controller;
    await openMenu(tester, 'Back Squat');
    expect(find.text('Add to superset'), findsOneWidget);
    expect(find.text('Remove from superset'), findsNothing);
    await tester.tap(find.text('Add to superset'));
    await tester.pumpAndSettle();
    expect(find.text('Superset Back Squat with…'), findsOneWidget);
    expect(find.text('Done in turn, a set of each, then rest.'), findsOneWidget);
    await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
    await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
    await tester.tap(sheetRow('Leg Press'));
    await tester.pumpAndSettle();

    expect(spoken('Superset A, 1 of 2'), findsOneWidget);
    expect(spoken('Superset A, 2 of 2'), findsOneWidget);
    expect(find.byKey(SupersetRail.railKey), findsNWidgets(2), reason: 'a 3 dp rail on each card');
    final pills = tester.widgetList<SupersetPill>(find.byType(SupersetPill)).toList();
    expect(pills.map((p) => p.tag.letter), everyElement('A'), reason: 'the letter, never colour alone');
    expect(tester.takeAnnouncements().map((a) => a.message), contains('Back Squat and Leg Press are Superset A'));
    // The chips say when each rest runs: after a round that ends on it
    // (whichever is logged first, the other comes straight after).
    expect(spoken('Rest 1:30, after round, change'), findsOneWidget);
    expect(spoken('Rest 2:00, after round, change'), findsOneWidget);

    // The dock's Log: on to the leg press, no rest between them.
    await tester.tap(find.byType(LogSetButton));
    await tester.pump();
    expect(c.focusedExercise!.exercise.id, 'seed-leg-press');
    expect(find.byKey(RestTimerBar.runningKey), findsNothing);
    await tester.pumpAndSettle();
    // The round's end: the leg press's own rest, then back to the squat.
    await tester.tap(find.byType(LogSetButton));
    await tester.pump();
    expect(find.byKey(RestTimerBar.runningKey), findsOneWidget);
    expect(s.rest.totalSeconds, 120);
    expect(c.focusedExercise!.exercise.id, 'seed-back-squat');
    s.rest.skip();
    await tester.pumpAndSettle();

    // A third, from its own ⋮: tapping a member makes a circuit.
    await openMenu(tester, 'Dumbbell Bicep Curl');
    await tester.tap(find.text('Add to superset'));
    await tester.pumpAndSettle();
    expect(find.text('Done in turn, a set of each, then rest. Pick one in a superset to make a circuit.'),
        findsOneWidget);
    expect(find.descendant(of: sheetRow('Back Squat'), matching: find.byType(SupersetPill)), findsOneWidget);
    await tester.tap(sheetRow('Back Squat'));
    await tester.pumpAndSettle();
    expect(spoken('Circuit A, 3 of 3'), findsOneWidget);

    // A member's ⋮: Add to Circuit A has no one left to add; Remove from
    // superset, with Undo.
    await openMenu(tester, 'Leg Press');
    expect(find.text('Add to Circuit A'), findsNothing);
    await tester.tap(find.text('Remove from superset'));
    await tester.pumpAndSettle();
    expect(find.text('Leg Press left Circuit A.'), findsOneWidget);
    expect([for (final e in c.exercises) e.exercise.id], ['seed-back-squat', 'seed-bicep-curl', 'seed-leg-press']);
    expect(spoken('Superset A, 2 of 2'), findsOneWidget);
    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();
    expect([for (final e in c.exercises) e.exercise.id], ['seed-back-squat', 'seed-leg-press', 'seed-bicep-curl']);
    expect(spoken('Circuit A, 2 of 3'), findsOneWidget);
    expect(tester.takeException(), isNull);
    semantics.dispose();
  });

  testWidgets('Smart Superset Scrolling (§2.8): the round brings the next member into view and back, '
      'with no animation under reduced motion', (tester) async {
    tester.platformDispatcher.accessibilityFeaturesTestValue = const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    final s = await pumpSession(tester,
        size: const Size(360, 640), items: [squat(sets: 6, group: 0), legPress(sets: 6, group: 0), curl]);
    final cards = find.byType(SessionExerciseCard, skipOffstage: false);
    final list = tester.getRect(find.byType(ListView).first);
    double topOf(int i) => tester.getTopLeft(cards.at(i)).dy;
    expect(topOf(1), greaterThan(list.top + 0.5 * list.height), reason: 'the leg press starts far down');

    await tester.tap(find.byType(LogSetButton));
    await tester.pump();
    await tester.pump();
    // At once, with no animation: its top a tenth of the way down.
    expect(topOf(1), inInclusiveRange(list.top, list.top + 0.15 * list.height));
    expect(s.controller.focusedExercise!.exercise.id, 'seed-leg-press');

    await tester.tap(find.byType(LogSetButton));
    await tester.pump();
    await tester.pump();
    s.rest.skip();
    await tester.pump();
    expect(s.controller.focusedExercise!.exercise.id, 'seed-back-squat');
    expect(topOf(0), inInclusiveRange(list.top - 60, list.top + 0.15 * list.height), reason: 'back to the first');
    // Its current row is above the dock.
    final dockTop = tester.getTopLeft(find.byType(DockSurface)).dy;
    final current = tester.getRect(find.bySemanticsLabel('Mark set 2 done').first);
    expect(current.bottom, lessThanOrEqualTo(dockTop));
    expect(tester.takeException(), isNull);
  });

  // The curl first, then the squat and the leg press as Superset A.
  RoutineExercise curlFirst() => item('item-curl', 'seed-bicep-curl', 0, reps: 12, kg: 12, rest: 60);
  RoutineExercise squatAfter({int sets = 3}) =>
      item('item-squat', 'seed-back-squat', 1, sets: sets, reps: 5, kg: 100, rest: 90, group: 0);
  RoutineExercise legPressAfter({int sets = 3}) =>
      item('item-leg-press', 'seed-leg-press', 2, sets: sets, reps: 10, kg: 160, rest: 120, group: 0);
  List<(String, String?)> layout(ActiveSessionController c) =>
      [for (final e in c.exercises) (e.exercise.id, c.supersetOf(e)?.label)];

  /// The haptics asked for, by type ("HapticFeedbackType.selectionClick").
  List<String> haptics(WidgetTester tester) {
    final calls = <String>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'HapticFeedback.vibrate') calls.add(call.arguments as String);
      return null;
    });
    addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));
    return calls;
  }

  testWidgets('a card dragged over a superset never parts it: the group makes way as one, once passed, and the '
      'card drops past it', (tester) async {
    final ticks = haptics(tester);
    final s = await pumpSession(tester, items: [curlFirst(), squatAfter(), legPressAfter()]);
    final line = CompactReorderList.extentFor(TextScaler.noScaling);
    final gesture = await tester.startGesture(tester.getCenter(find.text('Dumbbell Bicep Curl').first));
    await tester.pump(kLongPressTimeout + const Duration(milliseconds: 50));
    await tester.pump();
    final lines = find.byType(CompactReorderList);
    expect(lines, findsOneWidget);
    final scroll =
        tester.state<ScrollableState>(find.descendant(of: lines, matching: find.byType(Scrollable)).first).position;
    // In the lines' own terms, however far they scroll by themselves.
    double topOf(String name) =>
        tester.getTopLeft(find.descendant(of: lines, matching: find.text(name))).dy + scroll.pixels;
    final squatAt = topOf('Back Squat');
    Future<void> drag(double dy) async {
      final steps = (dy.abs() / 8).ceil();
      for (var i = 0; i < steps; i++) {
        await gesture.moveBy(Offset(0, dy / steps));
        await tester.pump(const Duration(milliseconds: 16));
      }
      await tester.pump(const Duration(milliseconds: 300));
    }

    // Over the middle of the group: no gap opens between its members.
    await drag(line * 1.5);
    expect(topOf('Leg Press') - topOf('Back Squat'), moreOrLessEquals(line, epsilon: 0.5));
    expect(topOf('Back Squat'), moreOrLessEquals(squatAt, epsilon: 0.5), reason: 'not passed yet: nothing moves');
    expect(ticks.where((t) => t == 'HapticFeedbackType.selectionClick'), isEmpty);
    // Past it: both make way together, with one tick.
    await drag(line * 1.8);
    expect(topOf('Leg Press') - topOf('Back Squat'), moreOrLessEquals(line, epsilon: 0.5));
    expect(topOf('Back Squat'), moreOrLessEquals(squatAt - line, epsilon: 0.5));
    expect(ticks.where((t) => t == 'HapticFeedbackType.selectionClick'), hasLength(1));
    await gesture.up();
    await tester.pumpAndSettle();
    expect(layout(s.controller), [
      ('seed-back-squat', 'Superset A'),
      ('seed-leg-press', 'Superset A'),
      ('seed-bicep-curl', null),
    ]);
    expect(find.byType(SessionExerciseCard), findsWidgets, reason: 'the cards are back');
    expect(tester.takeException(), isNull);
  });

  testWidgets("the Reorder exercises sheet: a line dragged by its handle over a superset drops past it, whole",
      (tester) async {
    final s = await pumpSession(tester, items: [curlFirst(), squatAfter(), legPressAfter()]);
    await openMenu(tester, 'Back Squat');
    await tester.tap(find.text('Reorder exercises'));
    await tester.pumpAndSettle();
    final sheet = find.byType(CompactReorderList);
    final line = CompactReorderList.extentFor(TextScaler.noScaling);
    final handle = find.descendant(
        of: find.ancestor(
            of: find.descendant(of: sheet, matching: find.text('Dumbbell Bicep Curl')), matching: find.byType(Row)),
        matching: find.byIcon(Icons.drag_handle_rounded));
    final ticks = haptics(tester);
    final gesture = await tester.startGesture(tester.getCenter(handle));
    await tester.pump();
    // Past the whole group (the touch slop first).
    for (var i = 0; i < 40; i++) {
      await gesture.moveBy(Offset(0, line * 3.8 / 40));
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(ticks, ['HapticFeedbackType.mediumImpact', 'HapticFeedbackType.selectionClick'],
        reason: 'lifted at once, then one place: the group makes way as one');
    await gesture.up();
    await tester.pumpAndSettle();
    expect(layout(s.controller), [
      ('seed-back-squat', 'Superset A'),
      ('seed-leg-press', 'Superset A'),
      ('seed-bicep-curl', null),
    ]);
    expect(find.text('Leg Press left Superset A.'), findsNothing, reason: 'nothing left its superset');
  });

  testWidgets("a member dragged within its own superset moves there, and stays in it", (tester) async {
    final s = await pumpSession(tester, items: [squat(group: 0), legPress(group: 0), curl]);
    final line = CompactReorderList.extentFor(TextScaler.noScaling);
    final gesture = await tester.startGesture(tester.getCenter(find.text('Back Squat').first));
    await tester.pump(kLongPressTimeout + const Duration(milliseconds: 50));
    await tester.pump();
    for (var i = 0; i < 8; i++) {
      await gesture.moveBy(Offset(0, line / 8));
      await tester.pump(const Duration(milliseconds: 16));
    }
    await gesture.up();
    await tester.pumpAndSettle();
    expect(layout(s.controller), [
      ('seed-leg-press', 'Superset A'),
      ('seed-back-squat', 'Superset A'),
      ('seed-bicep-curl', null),
    ]);
  });

  testWidgets("a screen reader's Move into a superset's middle goes past it: it hears the place the card went to, "
      'and that card comes into view', (tester) async {
    tester.platformDispatcher.accessibilityFeaturesTestValue = const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    final semantics = tester.ensureSemantics();
    final s = await pumpSession(tester,
        size: const Size(360, 640), items: [curlFirst(), squatAfter(sets: 6), legPressAfter(sets: 6)]);
    tester.takeAnnouncements();
    final node = tester.getSemantics(find.byTooltip('Options for Dumbbell Bicep Curl'));
    final ids = node.getSemanticsData().customSemanticsActionIds!;
    final down = ids.firstWhere((id) => CustomSemanticsAction.getAction(id)!.label == 'Move down');
    node.owner!.performAction(node.id, SemanticsAction.customAction, down);
    await tester.pumpAndSettle();
    expect(layout(s.controller), [
      ('seed-back-squat', 'Superset A'),
      ('seed-leg-press', 'Superset A'),
      ('seed-bicep-curl', null),
    ]);
    expect(tester.takeAnnouncements().map((a) => a.message), contains('Dumbbell Bicep Curl moved to 3 of 3'),
        reason: 'where it is, not the place asked for');
    final list = tester.getRect(find.byType(ListView).first);
    final curlCard =
        find.ancestor(of: find.text('Dumbbell Bicep Curl').first, matching: find.byType(SessionExerciseCard));
    expect(tester.getTopLeft(curlCard).dy, inInclusiveRange(list.top, list.top + 0.15 * list.height),
        reason: 'its own card brought into view');
    semantics.dispose();
  });

  testWidgets("the superset sheet's rows are buttons a screen reader can press", (tester) async {
    final semantics = tester.ensureSemantics();
    final s = await pumpSession(tester, items: [squat(), legPress(), curl]);
    await openMenu(tester, 'Back Squat');
    await tester.tap(find.text('Add to superset'));
    await tester.pumpAndSettle();
    final row = find.bySemanticsLabel(RegExp(r'^Leg Press, '));
    expect(tester.getSemantics(row), isSemantics(isButton: true, hasTapAction: true));
    final node = tester.getSemantics(row);
    node.owner!.performAction(node.id, SemanticsAction.tap);
    await tester.pumpAndSettle();
    expect(layout(s.controller).take(2), [('seed-back-squat', 'Superset A'), ('seed-leg-press', 'Superset A')]);
    semantics.dispose();
  });

  testWidgets('Smart Superset Scrolling, animated: the list scrolls to the next member over a moment, its current '
      'row ending above the dock', (tester) async {
    final s = await pumpSession(tester,
        size: const Size(360, 640), items: [squat(sets: 6, group: 0), legPress(sets: 6, group: 0), curl]);
    final position = tester.state<ScrollableState>(
        find.descendant(of: find.byType(ListView).first, matching: find.byType(Scrollable)).first).position;
    final start = position.pixels;
    await tester.tap(find.byType(LogSetButton));
    await tester.pump();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    final midway = position.pixels;
    expect(midway, greaterThan(start), reason: 'on its way');
    await tester.pumpAndSettle();
    expect(position.pixels, greaterThan(midway), reason: 'an animation, not a jump');
    expect(s.controller.focusedExercise!.exercise.id, 'seed-leg-press');
    final list = tester.getRect(find.byType(ListView).first);
    final press = find.byType(SessionExerciseCard, skipOffstage: false).at(1);
    expect(tester.getTopLeft(press).dy, inInclusiveRange(list.top, list.top + 0.15 * list.height));
    final dockTop = tester.getTopLeft(find.byType(DockSurface)).dy;
    expect(tester.getRect(find.descendant(of: press, matching: find.bySemanticsLabel('Mark set 1 done'))).bottom,
        lessThanOrEqualTo(dockTop));
  });

  testWidgets("Smart Superset Scrolling leaves the list where it is when the next member's row shows already",
      (tester) async {
    final s = await pumpSession(tester, items: [squat(sets: 2, group: 0), legPress(sets: 2, group: 0), curl]);
    final position = tester.state<ScrollableState>(
        find.descendant(of: find.byType(ListView).first, matching: find.byType(Scrollable)).first).position;
    position.jumpTo(40);
    await tester.pump();
    await tester.tap(find.byType(LogSetButton));
    await tester.pump();
    await tester.pump();
    await tester.pumpAndSettle();
    expect(s.controller.focusedExercise!.exercise.id, 'seed-leg-press');
    expect(position.pixels, 40, reason: "the leg press's row was in view: nothing jumps");
  });

  testWidgets('a member dragged away from the others leaves its superset, with Undo', (tester) async {
    final semantics = tester.ensureSemantics();
    final s = await pumpSession(tester, items: [squat(group: 0), legPress(group: 0), curl]);
    final c = s.controller;
    // A screen reader's Move down on the leg press's ⋮: past the curl.
    final node = tester.getSemantics(find.byTooltip('Options for Leg Press'));
    final ids = node.getSemanticsData().customSemanticsActionIds!;
    final down = ids.firstWhere((id) => CustomSemanticsAction.getAction(id)!.label == 'Move down');
    node.owner!.performAction(node.id, SemanticsAction.customAction, down);
    await tester.pumpAndSettle();
    expect([for (final e in c.exercises) e.exercise.id], ['seed-back-squat', 'seed-bicep-curl', 'seed-leg-press']);
    expect(find.text('Leg Press left Superset A.'), findsOneWidget);
    expect(find.byType(SupersetPill), findsNothing, reason: 'a superset of one is none');
    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();
    expect([for (final e in c.exercises) e.exercise.id], ['seed-back-squat', 'seed-leg-press', 'seed-bicep-curl']);
    expect(spoken('Superset A, 2 of 2'), findsOneWidget);
    semantics.dispose();
  });

  testWidgets("360×640 with real insets: a superset's pill costs no set row (§7.6: 5 idle, 4 resting)",
      (tester) async {
    tester.view.padding = const FakeViewPadding(top: 24 * 3, bottom: 16 * 3);
    addTearDown(tester.view.resetPadding);
    final semantics = tester.ensureSemantics();
    await pumpSession(tester, size: const Size(360, 640), items: [squat(sets: 8, group: 0), legPress(group: 0)]);
    int rowsInView() {
      final dockTop = tester.getTopLeft(find.byType(DockSurface)).dy;
      var n = 0;
      for (final cell in find
          .bySemanticsLabel(RegExp(r'^Set \d+, (normal|personal record)(\. Change set type)?$'))
          .evaluate()) {
        final box = cell.renderObject! as RenderBox;
        final rect = box.localToGlobal(Offset.zero) & box.size;
        if (rect.top >= 0 && rect.bottom <= dockTop) n++;
      }
      return n;
    }

    expect(spoken('Superset A, 1 of 2'), findsOneWidget);
    expect(tester.getRect(spoken('Superset A, 1 of 2')).top, greaterThanOrEqualTo(0));
    expect(rowsInView(), greaterThanOrEqualTo(5), reason: 'idle');
    await tapWorkoutMenu(tester, 'Start rest');
    await tester.pump();
    expect(find.byKey(RestTimerBar.runningKey), findsOneWidget);
    expect(rowsInView(), greaterThanOrEqualTo(4), reason: 'resting');
    semantics.dispose();
  });

  testWidgets("at 200% text on a 360 dp phone: the cards' pills, the menu and the sheet fit and meet the "
      'guidelines', (tester) async {
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final semantics = tester.ensureSemantics();
    await pumpSession(tester, size: const Size(360, 640), items: [squat(group: 0), legPress(group: 0), curl]);
    expect(tester.takeException(), isNull);
    expect(tester.widgetList<SupersetPill>(find.byType(SupersetPill)).first.short, isTrue,
        reason: 'the letter alone where the word would crowd the rest row');
    await openMenu(tester, 'Dumbbell Bicep Curl');
    await tester.tap(find.text('Add to superset'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    for (final g in [androidTapTargetGuideline, labeledTapTargetGuideline, textContrastGuideline]) {
      await expectLater(tester, meetsGuideline(g));
    }
    semantics.dispose();
  });

  testWidgets("the builder's ⋮: Add to superset moves the pick next to it; a card moved into the group goes "
      'past it; the save numbers the groups 0, 1… with members together', (tester) async {
    final app = await pumpApp(tester, size: const Size(390, 1400));
    final routine = Routine(id: 'r-push', name: 'Push', createdAt: DateTime(2026));
    RoutineExercise r(String id, String exercise, int order) => RoutineExercise(
        id: id, routineId: 'r-push', exerciseId: exercise, targetSets: 3, targetReps: 8, targetWeight: 40,
        orderInRoutine: order);
    await app.routines.save(routine, [
      r('i-bench', 'seed-bench-press', 0),
      r('i-row', 'seed-seated-cable-row', 1),
      r('i-push', 'seed-tricep-pushdown', 2),
    ]);
    final semantics = tester.ensureSemantics();
    unawaited(openRoutineBuilder(tester.element(find.byType(MainShell)), routine: routine));
    await tester.pumpAndSettle();

    await openMenu(tester, 'Barbell Bench Press');
    expect(find.text('Remove exercise'), findsOneWidget);
    await tester.tap(find.text('Add to superset'));
    await tester.pumpAndSettle();
    expect(find.text('Superset Barbell Bench Press with…'), findsOneWidget);
    await tester.tap(sheetRow('Tricep Pushdown'));
    await tester.pumpAndSettle();
    double topOf(String name) => tester.getTopLeft(builderCard(name)).dy;
    expect(topOf('Tricep Pushdown'), lessThan(topOf('Seated Cable Row')), reason: 'next to the bench');
    expect(find.descendant(of: builderCard('Barbell Bench Press'), matching: find.byType(SupersetPill)),
        findsOneWidget);
    expect(find.descendant(of: builderCard('Tricep Pushdown'), matching: find.byKey(SupersetRail.railKey)),
        findsOneWidget);

    // The row moved up between them goes before the group, and is heard
    // there.
    tester.takeAnnouncements();
    final node = tester.getSemantics(builderCard('Seated Cable Row'));
    final ids = node.getSemanticsData().customSemanticsActionIds!;
    final up = ids.firstWhere((id) => CustomSemanticsAction.getAction(id)!.label == 'Move up');
    node.owner!.performAction(node.id, SemanticsAction.customAction, up);
    await tester.pumpAndSettle();
    expect(topOf('Seated Cable Row'), lessThan(topOf('Barbell Bench Press')));
    expect(tester.takeAnnouncements().map((a) => a.message), contains('Seated Cable Row moved to 1 of 3'));

    // Remove from superset, then Undo.
    await openMenu(tester, 'Tricep Pushdown');
    await tester.tap(find.text('Remove from superset'));
    await tester.pumpAndSettle();
    expect(find.text('Tricep Pushdown left Superset A.'), findsOneWidget);
    expect(find.byType(SupersetPill), findsNothing);
    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();
    expect(find.byType(SupersetPill), findsNWidgets(2));

    await tester.tap(find.text('Save changes'));
    await tester.pumpAndSettle();
    expect(find.byType(RoutineBuilderScreen), findsNothing);
    final items = app.routines.itemsFor(routine.id);
    expect([for (final i in items) (i.exerciseId, i.supersetGroup, i.orderInRoutine)], [
      ('seed-seated-cable-row', null, 0),
      ('seed-bench-press', 0, 1),
      ('seed-tricep-pushdown', 0, 2),
    ]);
    expect(tester.takeException(), isNull);
    semantics.dispose();
  });

  testWidgets("History's workout draws a superset's blocks in a bracket, together, with its pill",
      (tester) async {
    final app = await pumpApp(tester);
    final c = await ActiveSessionController.start(repo: app.sessions, library: app.library.byId);
    final bench = c.addExercise(app.library.find('seed-bench-press')!);
    final squat = c.addExercise(app.library.find('seed-back-squat')!);
    final row = c.addExercise(app.library.find('seed-seated-cable-row')!);
    expect(c.pairSuperset(bench, row), isNull);
    for (final e in [bench, squat, row]) {
      expect(await c.logNext(e)!.saved, isNull);
    }
    expect(await c.finish(), isTrue);
    await app.history.load();
    showSessionDetail(tester.element(find.byType(MainShell)), app.history.sessions.single).ignore();
    await tester.pumpAndSettle();
    final bracket = find.byKey(const ValueKey('history-superset-bracket'));
    expect(bracket, findsOneWidget);
    expect(find.descendant(of: bracket, matching: find.text('Superset A')), findsOneWidget);
    expect(find.descendant(of: bracket, matching: find.text('Barbell Bench Press')), findsOneWidget);
    expect(find.descendant(of: bracket, matching: find.text('Seated Cable Row')), findsOneWidget);
    expect(find.descendant(of: bracket, matching: find.text('Back Squat')), findsNothing);
    expect(tester.getTopLeft(find.text('Back Squat')).dy, greaterThan(tester.getBottomLeft(bracket).dy),
        reason: 'the superset together, then the squat');

    // Repeat workout: the superset again, its cards together.
    await tester.ensureVisible(find.text('Repeat workout'));
    await tester.tap(find.text('Repeat workout'));
    await tester.pumpAndSettle();
    final again = tester.widget<ActiveSessionScreen>(find.byType(ActiveSessionScreen)).controller;
    expect([for (final e in again.exercises) (e.exercise.id, again.supersetOf(e)?.label)], [
      ('seed-bench-press', 'Superset A'),
      ('seed-seated-cable-row', 'Superset A'),
      ('seed-back-squat', null),
    ]);
  });

  testWidgets("the summary offers a superset made in the workout, and Update saves it to the routine",
      (tester) async {
    final s = await pumpSession(tester, items: [squat(), legPress(), curl]);
    final c = s.controller;
    expect(c.pairSuperset(c.exercises[0], c.exercises[1]), isNull);
    for (final e in [...c.exercises]) {
      expect(await c.logNext(e)!.saved, isNull);
    }
    await tester.pumpAndSettle();
    await tester.tap(find.text('Finish'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Finish').last);
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.text('Update Legs?'), 300, scrollable: find.byType(Scrollable).first);
    await tester.tap(find.text('Update Legs?'));
    await tester.pumpAndSettle();
    final described = find.text('Supersets: Back Squat + Leg Press (was none)');
    await tester.scrollUntilVisible(described, 200, scrollable: find.byType(Scrollable).first);
    expect(described, findsOneWidget);
    expect(find.descendant(of: find.ancestor(of: described, matching: find.byType(CheckboxListTile)),
        matching: find.text('Changed in this workout')), findsOneWidget, reason: 'ticked: the lifter made it');
    await tester.ensureVisible(find.text('Update routine'));
    await tester.tap(find.text('Update routine'));
    await tester.pumpAndSettle();
    final items = s.app.routines.itemsFor(testRoutine.id);
    expect([for (final i in items) (i.exerciseId, i.supersetGroup)], [
      ('seed-back-squat', 0),
      ('seed-leg-press', 0),
      ('seed-bicep-curl', null),
    ]);
  });

  testWidgets('the workout screen keeps its tables for a superset made mid-workout', (tester) async {
    final s = await pumpSession(tester, items: [squat(), legPress(), curl]);
    final c = s.controller;
    expect(c.pairSuperset(c.exercises[2], c.exercises[0]), isNull);
    await tester.pumpAndSettle();
    final kept = s.app.settings.sessionLayouts.load(c.session.id)!;
    // The squat, picked, moved next to the curl.
    expect([for (final p in kept.exercises) (p.exerciseId, p.supersetGroup != null)], [
      ('seed-leg-press', false),
      ('seed-bicep-curl', true),
      ('seed-back-squat', true),
    ]);
    expect(find.byType(ActiveSessionScreen), findsOneWidget);
  });
}
