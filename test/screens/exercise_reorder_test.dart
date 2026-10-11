// Moving exercises (owner feedback, UX round 1: "the moving of exercises
// position could be more smooth and better"), Hevy's way, in the routine
// builder and the workout: a long press on a card's header (or a drag on the
// builder's handle) turns the cards into one line each with the pressed one
// lifted under the finger, in the same gesture; the others make way with a
// tick at each new place; the list scrolls at its edges; the drop settles
// and the cards come back. Screen readers and keyboards move cards without
// a drag.
import 'dart:async';

import 'package:flutter/gestures.dart' show kLongPressTimeout;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/db/seed_data.dart';
import 'package:workout_tracker/models/routine.dart';
import 'package:workout_tracker/models/routine_exercise.dart';
import 'package:workout_tracker/screens/exercise_detail_screen.dart';
import 'package:workout_tracker/screens/main_shell.dart';
import 'package:workout_tracker/screens/routine_builder_screen.dart';
import 'package:workout_tracker/widgets/exercise_reorder.dart';
import 'package:workout_tracker/widgets/routine_builder/routine_exercise_card.dart';
import 'package:workout_tracker/widgets/session/exercise_card.dart';
import 'package:workout_tracker/widgets/session/set_dock.dart';

import '../support/builder.dart';
import '../support/fonts.dart';
import '../support/harness.dart';

final _routine = Routine(id: 'routine-twelve', name: 'Twelve', createdAt: DateTime(2026));

/// One line's height at the default text size.
final _line = CompactReorderList.extentFor(TextScaler.noScaling);

/// The haptics asked for, by type ("HapticFeedbackType.selectionClick").
List<String> _haptics(WidgetTester tester) {
  final calls = <String>[];
  tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
    if (call.method == 'HapticFeedback.vibrate') calls.add(call.arguments as String);
    return null;
  });
  addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));
  return calls;
}

/// A routine of 12 exercises (the ten seed ones and two of the lifter's),
/// open in the builder. Returns the names in order.
Future<(AppHarness, List<String>)> _openTwelve(WidgetTester tester, {Size size = const Size(390, 844)}) async {
  final app = await pumpApp(tester, size: size);
  final own = [
    await app.library.addCustom(name: 'Landmine Press', muscleGroup: 'Shoulders', equipmentType: 'Barbell'),
    await app.library.addCustom(name: 'Sled Push', muscleGroup: 'Legs', equipmentType: 'Other'),
  ];
  final exercises = [...seedExercises, ...own];
  await app.routines.save(_routine, [
    for (var i = 0; i < exercises.length; i++)
      RoutineExercise(
        id: 'item-$i',
        routineId: _routine.id,
        exerciseId: exercises[i].id,
        targetSets: 3,
        targetReps: 10,
        targetWeight: 20,
        orderInRoutine: i,
        restSeconds: 90,
      ),
  ]);
  unawaited(openRoutineBuilder(tester.element(find.byType(MainShell)), routine: _routine));
  await tester.pumpAndSettle();
  return (app, [for (final e in exercises) e.name]);
}

/// The routine's exercises by name, as saved.
List<String> _saved(AppHarness app) {
  final names = {for (final e in app.library.all) e.id: e.name};
  return [for (final i in app.routines.itemsFor(_routine.id)) names[i.exerciseId]!];
}

Future<void> _save(WidgetTester tester) async {
  await tester.tap(find.text('Save changes'));
  await tester.pumpAndSettle();
  expect(find.byType(RoutineBuilderScreen), findsNothing);
}

/// Presses [at] until the long press lifts its card: the lines show, and
/// the pointer drags its line from the next frame.
Future<TestGesture> _lift(WidgetTester tester, Finder at) async {
  final gesture = await tester.startGesture(tester.getCenter(at));
  await tester.pump(kLongPressTimeout + const Duration(milliseconds: 50));
  await tester.pump();
  return gesture;
}

/// Moves [gesture] by [dy] in 8 dp steps, a frame each.
Future<void> _drag(WidgetTester tester, TestGesture gesture, double dy) async {
  final steps = (dy.abs() / 8).ceil();
  for (var i = 0; i < steps; i++) {
    await gesture.moveBy(Offset(0, dy / steps));
    await tester.pump(const Duration(milliseconds: 16));
  }
}

ExerciseReorderHostState _host(WidgetTester tester) =>
    tester.state<ExerciseReorderHostState>(find.byType(ExerciseReorderHost));

void main() {
  setUpAll(loadAppFonts);

  group('the routine builder', () {
    testWidgets(
        '12 exercises: a long press collapses the cards to lines and drags the pressed one, with a tick '
        'per place, no card built meanwhile, and a settle into the new order', (tester) async {
      final (app, names) = await _openTwelve(tester);
      final haptics = _haptics(tester);
      final first = names.first;
      final start = tester.getCenter(find.text(first));

      final gesture = await _lift(tester, find.text(first));
      expect(find.byType(CompactReorderList), findsOneWidget, reason: 'one line per exercise');
      expect(find.byType(RoutineExerciseCard), findsNothing, reason: 'the cards wait offstage');
      expect(_host(tester).reordering, isTrue);
      expect(haptics, ['HapticFeedbackType.mediumImpact'], reason: 'the lift');

      var cardBuilds = 0;
      debugOnRebuildDirtyWidget = (element, _) {
        if (element.widget is RoutineExerciseCard) cardBuilds++;
      };
      addTearDown(() => debugOnRebuildDirtyWidget = null);
      await _drag(tester, gesture, _line * 3);
      debugOnRebuildDirtyWidget = null;
      expect(cardBuilds, 0, reason: 'only the lines are drawn while dragging');
      expect(haptics.where((h) => h == 'HapticFeedbackType.selectionClick'), hasLength(3),
          reason: 'a tick at each of three new places');
      // The lifted line, under the finger, with its shadow: one line high.
      final lifted = find.byWidgetPredicate((w) => w is Material && w.elevation > 7);
      expect(lifted, findsOneWidget);
      expect(tester.getSize(lifted).height, closeTo(_line - CompactReorderList.gap, 1), reason: 'one line');
      expect(tester.getRect(lifted).contains(start + Offset(0, _line * 3)), isTrue, reason: 'under the finger');

      await gesture.up();
      await tester.pumpAndSettle();
      expect(haptics.last, 'HapticFeedbackType.lightImpact', reason: 'the drop');
      expect(find.byType(CompactReorderList), findsNothing, reason: 'the cards are back');
      expect(_host(tester).reordering, isFalse);
      expect(builderCard(first), findsOneWidget, reason: 'the moved card is brought into view');
      expect(tester.takeException(), isNull);

      await _save(tester);
      expect(_saved(app), [...names.sublist(1, 4), first, ...names.sublist(4)]);
    });

    testWidgets('near the bottom edge the lines scroll by themselves: the first goes last', (tester) async {
      final (app, names) = await _openTwelve(tester, size: const Size(390, 700));
      final gesture = await _lift(tester, find.text(names.first));
      // To the bottom of the list (above Save), and held there.
      final bottom = tester.getRect(find.byType(CompactReorderList)).bottom;
      await _drag(tester, gesture, bottom - 30 - tester.getCenter(find.text(names.first).last).dy);
      for (var i = 0; i < 180; i++) {
        await tester.pump(const Duration(milliseconds: 16));
      }
      await gesture.up();
      await tester.pumpAndSettle();
      await _save(tester);
      expect(_saved(app), [...names.sublist(1), names.first]);
    });

    testWidgets('the handle drags at once, without the long press', (tester) async {
      final (app, names) = await _openTwelve(tester);
      final second = names[1];
      final handle = find.descendant(of: builderCard(second), matching: find.byType(ReorderHandle));
      expect(tester.getSize(handle), const Size(48, 48), reason: 'a 48 dp target (ux.md §6)');
      final gesture = await tester.startGesture(tester.getCenter(handle));
      await gesture.moveBy(const Offset(0, -24));
      await tester.pump();
      await tester.pump();
      expect(find.byType(CompactReorderList), findsOneWidget);
      await _drag(tester, gesture, -_line);
      await gesture.up();
      await tester.pumpAndSettle();
      await _save(tester);
      expect(_saved(app), [second, names.first, ...names.sublist(2)]);
    });

    testWidgets('a long press let go without a move changes nothing, and a plain tap still works',
        (tester) async {
      final (app, names) = await _openTwelve(tester);
      final gesture = await _lift(tester, find.text(names.first));
      expect(find.byType(CompactReorderList), findsOneWidget);
      await gesture.up();
      await tester.pumpAndSettle();
      expect(find.byType(CompactReorderList), findsNothing);
      // A tap on the card's set still opens its sheet.
      await chooseSetType(tester, names.first, 'Set 1', 'Warm-up');
      expect(warmupRows(names.first), 1);
      expect(tester.takeException(), isNull);
      await _save(tester);
      expect(_saved(app), names);
    });

    testWidgets('a screen reader moves a card with Move up / Move down, and hears where it went',
        (tester) async {
      final semantics = tester.ensureSemantics();
      final (app, names) = await _openTwelve(tester);
      SemanticsNode node(String name) => tester.getSemantics(builderCard(name));
      List<String> actions(String name) => [
            for (final id in node(name).getSemanticsData().customSemanticsActionIds ?? <int>[])
              CustomSemanticsAction.getAction(id)!.label!,
          ];
      expect(actions(names.first), ['Move down', 'Move to the end']);
      expect(actions(names[1]), containsAll(['Move to the start', 'Move up', 'Move down', 'Move to the end']));

      final down = actions(names.first).indexOf('Move down');
      final id = node(names.first).getSemanticsData().customSemanticsActionIds![down];
      final target = node(names.first);
      target.owner!.performAction(target.id, SemanticsAction.customAction, id);
      await tester.pumpAndSettle();
      expect(tester.takeAnnouncements().map((a) => a.message), contains('${names.first} moved to 2 of 12'));
      expect(actions(names.first), containsAll(['Move up', 'Move down']));
      expect(actions(names[1]), ['Move down', 'Move to the end'], reason: 'first now');
      await _save(tester);
      expect(_saved(app), [names[1], names.first, ...names.sublist(2)]);
      semantics.dispose();
    });

    testWidgets('a keyboard moves a card with Alt+↓ and Alt+↑ on its handle', (tester) async {
      final (app, names) = await _openTwelve(tester);
      final handle = find.descendant(of: builderCard(names.first), matching: find.byType(ReorderHandle));
      final focus = find.descendant(of: handle, matching: find.byType(Focus)).first;
      Focus.of(tester.element(find.descendant(of: focus, matching: find.byType(Listener)).first)).requestFocus();
      await tester.pump();
      Future<void> alt(LogicalKeyboardKey key) async {
        await tester.sendKeyDownEvent(LogicalKeyboardKey.altLeft);
        await tester.sendKeyEvent(key);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.altLeft);
        await tester.pumpAndSettle();
      }

      await alt(LogicalKeyboardKey.arrowDown);
      await alt(LogicalKeyboardKey.arrowDown);
      await alt(LogicalKeyboardKey.arrowUp);
      await _save(tester);
      expect(_saved(app), [names[1], names.first, ...names.sublist(2)]);
    });

    testWidgets('one exercise has nothing to move: no lines, no actions', (tester) async {
      final semantics = tester.ensureSemantics();
      final app = await pumpApp(tester);
      await app.routines.save(_routine, const [
        RoutineExercise(id: 'only', routineId: 'routine-twelve', exerciseId: 'seed-back-squat',
            targetSets: 3, targetReps: 5, targetWeight: 100, orderInRoutine: 0),
      ]);
      unawaited(openRoutineBuilder(tester.element(find.byType(MainShell)), routine: _routine));
      await tester.pumpAndSettle();
      final gesture = await _lift(tester, find.text('Back Squat'));
      expect(find.byType(CompactReorderList), findsNothing);
      await gesture.up();
      await tester.pumpAndSettle();
      expect(tester.getSemantics(builderCard('Back Squat')).getSemanticsData().customSemanticsActionIds ?? [],
          isEmpty);
      semantics.dispose();
    });

    testWidgets('the lines fit at 200% text, the name on one line', (tester) async {
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final (_, names) = await _openTwelve(tester, size: const Size(360, 640));
      final gesture = await _lift(tester, find.text(names.first).first);
      expect(find.byType(CompactReorderList), findsOneWidget);
      expect(tester.takeException(), isNull, reason: 'nothing overflows');
      await gesture.up();
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });
  });

  group('the workout', () {
    final three = [
      ...testRoutineItems,
      const RoutineExercise(id: 'item-press', routineId: 'routine-legs', exerciseId: 'seed-leg-press',
          targetSets: 3, targetReps: 10, targetWeight: 160, orderInRoutine: 1, restSeconds: 90),
      const RoutineExercise(id: 'item-curl', routineId: 'routine-legs', exerciseId: 'seed-bicep-curl',
          targetSets: 2, targetReps: 12, targetWeight: 12, orderInRoutine: 2, restSeconds: 60),
    ];

    List<String> order(SessionHarness s) => [for (final e in s.controller.exercises) e.exercise.name];

    testWidgets('a long press on a card\'s header lifts it; dropped two places down, the workout follows',
        (tester) async {
      final haptics = _haptics(tester);
      final s = await pumpSession(tester, items: three);
      final gesture = await _lift(tester, find.text('Back Squat').first);
      expect(find.byType(CompactReorderList), findsOneWidget);
      expect(find.byType(SessionExerciseCard), findsNothing);
      expect(tester.getRect(find.byType(CompactReorderList)).bottom,
          lessThanOrEqualTo(tester.getTopLeft(find.byType(DockSurface)).dy + 0.5),
          reason: 'the lines end above the set dock, where they scroll by themselves');
      await _drag(tester, gesture, _line * 2);
      await gesture.up();
      await tester.pumpAndSettle();
      expect(haptics.where((h) => h == 'HapticFeedbackType.selectionClick'), hasLength(2));
      expect(order(s), ['Leg Press', 'Dumbbell Bicep Curl', 'Back Squat']);
      expect(find.byType(SessionExerciseCard), findsWidgets, reason: 'the cards are back');
      expect(s.controller.finalPlan.exercises.map((e) => e.exerciseId),
          ['seed-leg-press', 'seed-bicep-curl', 'seed-back-squat'], reason: 'kept with the workout');
      expect(tester.takeException(), isNull);
    });

    testWidgets("the card's name: a tap opens its page (P8), a long press on it lifts the card (the merge)",
        (tester) async {
      final s = await pumpSession(tester, items: three);
      await tester.tap(find.text('Leg Press').first);
      await tester.pumpAndSettle();
      expect(find.byType(ExerciseDetailScreen), findsOneWidget, reason: 'the name\'s tap');
      expect(find.byType(CompactReorderList), findsNothing, reason: 'no lift from a tap');
      Navigator.of(tester.element(find.byType(ExerciseDetailScreen))).pop();
      await tester.pumpAndSettle();

      final gesture = await _lift(tester, find.text('Leg Press').first);
      expect(find.byType(CompactReorderList), findsOneWidget, reason: 'the header\'s long press');
      await _drag(tester, gesture, _line);
      await gesture.up();
      await tester.pumpAndSettle();
      expect(find.byType(ExerciseDetailScreen), findsNothing, reason: 'a long press opens no page');
      expect(order(s), ['Back Squat', 'Dumbbell Bicep Curl', 'Leg Press'], reason: 'one place down');
    });

    testWidgets('a logged set stays with its card through a move', (tester) async {
      final s = await pumpSession(tester, items: three);
      await tester.tap(find.text('Log set 1'));
      await tester.pump();
      s.rest.skip();
      await tester.pumpAndSettle();
      final gesture = await _lift(tester, find.text('Back Squat').first);
      expect(find.text('1 of 3 sets logged'), findsOneWidget, reason: 'the line says how far it is');
      await _drag(tester, gesture, _line);
      await gesture.up();
      await tester.pumpAndSettle();
      expect(order(s), ['Leg Press', 'Back Squat', 'Dumbbell Bicep Curl']);
      expect(s.controller.exercises[1].sets, hasLength(1));
    });

    testWidgets("a screen reader moves a card from its ⋮, which carries the Move actions", (tester) async {
      final semantics = tester.ensureSemantics();
      final s = await pumpSession(tester, items: three);
      final menu = find.byTooltip('Options for Leg Press');
      final data = tester.getSemantics(menu).getSemanticsData();
      expect(data.hasAction(SemanticsAction.tap), isTrue, reason: 'still the options button');
      final labels = [for (final id in data.customSemanticsActionIds!) CustomSemanticsAction.getAction(id)!.label];
      expect(labels, ['Move to the start', 'Move up', 'Move down', 'Move to the end']);
      final up = data.customSemanticsActionIds![labels.indexOf('Move up')];
      final target = tester.getSemantics(menu);
      target.owner!.performAction(target.id, SemanticsAction.customAction, up);
      await tester.pumpAndSettle();
      expect(order(s), ['Leg Press', 'Back Squat', 'Dumbbell Bicep Curl']);
      semantics.dispose();
    });

    testWidgets('the Reorder exercises sheet: a long press on a line drags it, with its ticks', (tester) async {
      final haptics = _haptics(tester);
      final s = await pumpSession(tester, items: three);
      await tester.tap(find.byTooltip('Options for Back Squat'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Reorder exercises'));
      await tester.pumpAndSettle();
      final sheet = find.byType(CompactReorderList);
      final line = find.descendant(of: sheet, matching: find.text('Dumbbell Bicep Curl'));
      final gesture = await tester.startGesture(tester.getCenter(line));
      await tester.pump(kLongPressTimeout + const Duration(milliseconds: 50));
      await _drag(tester, gesture, -_line * 2);
      await gesture.up();
      await tester.pumpAndSettle();
      expect(haptics, containsAllInOrder(['HapticFeedbackType.mediumImpact', 'HapticFeedbackType.selectionClick']));
      expect(order(s), ['Dumbbell Bicep Curl', 'Back Squat', 'Leg Press']);
      await tester.tap(find.byTooltip('Close'));
      await tester.pumpAndSettle();
      expect(sheet, findsNothing);
    });
  });
}
