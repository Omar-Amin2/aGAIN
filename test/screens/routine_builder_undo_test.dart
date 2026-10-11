// The routine builder after the owner's feedback. UX round 1: "Add
// exercises" at the top ("i should be able to add exercise while seeing the
// routine at the top not only at the bottom"), and Undo for removing an
// exercise or a set, which puts it back exactly. UX round 2: one way to do
// each thing, so the bar's "+" is the one Add (it had the heading's "+ Add"
// and the button under the list beside it); a routine with none has the
// button under its name too, its empty state's.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/db/seed_data.dart';
import 'package:workout_tracker/models/routine.dart';
import 'package:workout_tracker/models/routine_exercise.dart';
import 'package:workout_tracker/screens/main_shell.dart';
import 'package:workout_tracker/screens/routine_builder_screen.dart';

import '../support/builder.dart';
import '../support/fonts.dart';
import '../support/harness.dart';

final _routine = Routine(id: 'routine-full', name: 'Full body', createdAt: DateTime(2026));

List<RoutineExercise> _items(List<String> ids) => [
      for (var i = 0; i < ids.length; i++)
        RoutineExercise(
          id: 'item-$i',
          routineId: _routine.id,
          exerciseId: ids[i],
          targetSets: 3,
          targetReps: 10,
          targetWeight: 20,
          orderInRoutine: i,
          restSeconds: 90,
          nextRestSeconds: i == 0 ? 120 : null,
        ),
    ];

Future<AppHarness> _open(WidgetTester tester, List<String> ids, {Size size = phoneSize}) async {
  final app = await pumpApp(tester, size: size);
  await app.routines.save(_routine, _items(ids));
  unawaited(openRoutineBuilder(tester.element(find.byType(MainShell)), routine: _routine));
  await tester.pumpAndSettle();
  return app;
}

/// Picks [name] in the open picker and adds it.
Future<void> _pick(WidgetTester tester, String name) async {
  await tester.enterText(find.byType(TextField).first, name);
  await tester.pumpAndSettle();
  await tester.tap(find.text(name).last);
  await tester.pump();
  await tester.tap(find.text('Add 1 exercise'));
  await tester.pumpAndSettle();
}

/// The snackbar's card (its widget spans its margin too).
final _snack = find.descendant(of: find.byType(SnackBar), matching: find.byType(Material)).first;

List<String> _saved(AppHarness app) => [for (final i in app.routines.itemsFor(_routine.id)) i.exerciseId];

Future<void> _save(WidgetTester tester) async {
  await tester.tap(find.text('Save changes'));
  await tester.pumpAndSettle();
  expect(find.byType(RoutineBuilderScreen), findsNothing);
}

void main() {
  setUpAll(loadAppFonts);

  final all = [for (final e in seedExercises) e.id];

  group('Add exercises: the bar\'s +', () {
    testWidgets('an empty routine has the bar\'s + and its own button; with an exercise the + and a button under the list',
        (tester) async {
      final app = await pumpApp(tester);
      unawaited(openRoutineBuilder(tester.element(find.byType(MainShell))));
      await tester.pumpAndSettle();
      final bar = find.byKey(RoutineBuilderScreen.addKey);
      expect(bar, findsOneWidget);
      expect(find.byTooltip('Add exercises'), findsOneWidget, reason: 'read "Add exercises"');
      expect(find.ancestor(of: bar, matching: find.byType(AppBar)), findsOneWidget, reason: 'in the bar');
      expect(tester.getSize(bar).height, greaterThanOrEqualTo(48));
      final empty = find.byKey(RoutineBuilderScreen.addEmptyKey);
      expect(empty, findsOneWidget, reason: "the empty routine's own button");
      expect(tester.getTopLeft(empty).dy, lessThan(400), reason: 'right under the name');

      // The empty state's button does the job too.
      await tester.tap(empty);
      await tester.pumpAndSettle();
      await _pick(tester, 'Back Squat');
      expect(builderCard('Back Squat'), findsOneWidget);
      expect(empty, findsNothing, reason: 'gone once the routine has an exercise');
      expect(find.byKey(RoutineBuilderScreen.addEndKey), findsOneWidget, reason: 'a button under the list');
      expect(find.text('Add exercises'), findsOneWidget, reason: 'the same name as the bar\'s +');
      expect(find.text('Add'), findsNothing, reason: 'no "+ Add" beside the heading');
      expect(bar, findsOneWidget, reason: 'and the bar\'s +');
      expect(app.routines.routines, isEmpty, reason: 'nothing saved yet');

      await tester.tap(bar);
      await tester.pumpAndSettle();
      await _pick(tester, 'Leg Press');
      expect(builderCard('Leg Press'), findsOneWidget);

      // The button under the list does the job too, adding at the end.
      final end = find.byKey(RoutineBuilderScreen.addEndKey);
      await tester.ensureVisible(end);
      await tester.pumpAndSettle();
      await tester.tap(end);
      await tester.pumpAndSettle();
      await _pick(tester, 'Lat Pulldown');
      expect(builderCard('Lat Pulldown'), findsOneWidget);
    });

    testWidgets('from the top of a long routine, the new exercise goes at the end and scrolls into view; '
        'from the end the + is still in reach', (tester) async {
      final app = await _open(tester, all);
      final list = find.descendant(of: find.byKey(RoutineBuilderScreen.listKey), matching: find.byType(Scrollable)).first;
      expect(tester.state<ScrollableState>(list).position.pixels, 0);
      final bar = find.byKey(RoutineBuilderScreen.addKey);

      await tester.tap(bar);
      await tester.pumpAndSettle();
      final custom = await app.library.addCustom(name: 'Sled Push', muscleGroup: 'Legs', equipmentType: 'Other');
      await tester.pumpAndSettle();
      await _pick(tester, 'Sled Push');
      expect(builderCard('Sled Push').hitTestable(), findsOneWidget, reason: 'scrolled to it');
      expect(tester.state<ScrollableState>(list).position.pixels, greaterThan(1000));

      // At the end of the list: the + is in view, and the button under the
      // last card (owner: both ends).
      final position = tester.state<ScrollableState>(list).position;
      position.jumpTo(position.maxScrollExtent);
      await tester.pumpAndSettle();
      expect(bar.hitTestable(), findsOneWidget);
      expect(find.byKey(RoutineBuilderScreen.addEndKey).hitTestable(), findsOneWidget);
      await tester.tap(bar);
      await tester.pumpAndSettle();
      expect(find.byType(RoutineBuilderScreen).hitTestable(), findsNothing, reason: 'the picker is up');
      await tester.pageBack();
      await tester.pumpAndSettle();
      await _save(tester);
      expect(_saved(app), [...all, custom.id]);
    });
  });

  group('Undo', () {
    testWidgets('a removed exercise comes back where it was, rows, rest and edits and all', (tester) async {
      final app = await _open(tester, all.take(3).toList(), size: const Size(390, 1400));
      final second = seedExercises[1].name;
      await chooseSetType(tester, second, 'Set 1', 'Warm-up');
      await setReps(tester, second, '7', row: 1);
      await removeFromBuilder(tester, second);
      await tester.pumpAndSettle();
      expect(builderCard(second), findsNothing);
      expect(find.text('Removed $second'), findsOneWidget);
      // Clear of Save, which sits at the bottom of the body.
      expect(tester.getRect(_snack).bottom, lessThanOrEqualTo(tester.getTopLeft(find.text('Save changes')).dy));

      await tester.tap(find.text('Undo'));
      await tester.pumpAndSettle();
      expect(builderCard(second), findsOneWidget);
      expect(warmupRows(second), 1, reason: 'its rows as they were');
      expect(tester.takeAnnouncements().map((a) => a.message), contains('$second is back'));
      final cards = [for (final e in seedExercises.take(3)) tester.getTopLeft(builderCard(e.name)).dy];
      expect(cards, orderedEquals([...cards]..sort()), reason: 'at its place');

      await _save(tester);
      final items = app.routines.itemsFor(_routine.id);
      expect(items.map((i) => i.exerciseId), all.take(3));
      expect((items[1].warmupSets, items[1].targetSets, items[1].targetReps), (1, 2, 7));
      expect(items[1].id, 'item-1', reason: 'the same item, updated in place');
    });

    testWidgets('left alone, the removal stays; and the Undo goes with the builder', (tester) async {
      final app = await _open(tester, all.take(3).toList(), size: const Size(390, 1400));
      final first = seedExercises.first.name;
      await removeFromBuilder(tester, first);
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 6));
      await tester.pumpAndSettle();
      expect(find.text('Removed $first'), findsNothing);
      expect(builderCard(first), findsNothing);

      final second = seedExercises[1].name;
      await removeFromBuilder(tester, second);
      await tester.pumpAndSettle();
      expect(find.text('Removed $second'), findsOneWidget);
      await _save(tester);
      await tester.pumpAndSettle();
      expect(find.text('Removed $second'), findsNothing, reason: 'it would put it into a routine no longer open');
      expect(_saved(app), [all[2]]);
      expect(tester.takeException(), isNull);
    });

    testWidgets('two removals in a row, then Save: the last Undo goes with the builder too '
        '(UX round 1 review)', (tester) async {
      final app = await _open(tester, all.take(3).toList(), size: const Size(390, 1400));
      final first = seedExercises.first.name;
      final second = seedExercises[1].name;
      await removeFromBuilder(tester, first);
      await removeFromBuilder(tester, second);
      // The first one's snackbar finishes closing while the second shows.
      await tester.pumpAndSettle();
      expect(find.text('Removed $second'), findsOneWidget);
      await _save(tester);
      await tester.pumpAndSettle();
      expect(find.text('Removed $second'), findsNothing);
      expect(find.text('Undo'), findsNothing);
      expect(_saved(app), [all[2]]);
    });

    testWidgets('with a screen reader on, Save with the Undo up takes it away cleanly '
        '(UX round 1 review)', (tester) async {
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(accessibleNavigation: true);
      addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
      final app = await _open(tester, all.take(3).toList(), size: const Size(390, 1400));
      final first = seedExercises.first.name;
      await removeFromBuilder(tester, first);
      await tester.pumpAndSettle();
      expect(find.text('Removed $first'), findsOneWidget);
      await _save(tester);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.text('Removed $first'), findsNothing);
      expect(_saved(app), all.skip(1).take(2));
    });

    testWidgets('closed by Back, not Save: its Undo still goes, after the frame (UX round 1 review)',
        (tester) async {
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(accessibleNavigation: true);
      addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
      await _open(tester, all.take(2).toList(), size: const Size(390, 1400));
      final name = seedExercises.first.name;
      await chooseSetType(tester, name, 'Set 3', 'Remove set');
      expect(find.text('Set 3 of $name removed'), findsOneWidget);
      // The builder goes without its own buttons (its route removed).
      final nav = tester.state<NavigatorState>(find.byType(Navigator).first);
      nav.popUntil((r) => r.isFirst);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.byType(RoutineBuilderScreen), findsNothing);
      expect(find.text('Set 3 of $name removed'), findsNothing);
    });

    testWidgets('a removed set comes back with Undo, above Save', (tester) async {
      await _open(tester, all.take(1).toList());
      final name = seedExercises.first.name;
      await chooseSetType(tester, name, 'Set 3', 'Remove set');
      expect(find.text('Set 3 of $name removed'), findsOneWidget);
      expect(tester.getRect(_snack).bottom, lessThanOrEqualTo(tester.getTopLeft(find.text('Save changes')).dy));
      expect(inCard(name, 'Set 3, normal. Change set type'), findsNothing);
      await tester.tap(find.text('Undo'));
      await tester.pumpAndSettle();
      expect(inCard(name, 'Set 3, normal. Change set type'), findsOneWidget);
    });
  });
}
