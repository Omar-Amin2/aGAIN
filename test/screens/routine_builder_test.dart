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

/// Items for [exerciseIds] in order, 3 × 10 at 20 kg, resting [rests] (90 s
/// each by default).
List<RoutineExercise> _items(List<String> exerciseIds, {List<int>? rests}) => [
      for (var i = 0; i < exerciseIds.length; i++)
        RoutineExercise(
          id: 'item-$i',
          routineId: _routine.id,
          exerciseId: exerciseIds[i],
          targetSets: 3,
          targetReps: 10,
          targetWeight: 20,
          orderInRoutine: i,
          restSeconds: rests?[i] ?? 90,
        ),
    ];

/// Saves [_routine] with [items] and opens it in the builder.
Future<AppHarness> _openBuilder(WidgetTester tester, List<RoutineExercise> items,
    {Size size = phoneSize}) async {
  final app = await pumpApp(tester, size: size);
  await app.routines.save(_routine, items);
  unawaited(openRoutineBuilder(tester.element(find.byType(MainShell)), routine: _routine));
  await tester.pumpAndSettle();
  expect(find.byType(RoutineBuilderScreen), findsOneWidget);
  return app;
}

/// Opens the builder on a new routine.
Future<AppHarness> _openNew(WidgetTester tester, {Map<String, Object> prefs = const {}}) async {
  final app = await pumpApp(tester, prefs: prefs, size: const Size(390, 1300));
  unawaited(openRoutineBuilder(tester.element(find.byType(MainShell))));
  await tester.pumpAndSettle();
  return app;
}

/// Picks [names] in the library and adds them to the routine.
Future<void> _add(WidgetTester tester, List<String> names) async {
  await tester.tap(find.text('Add exercises'));
  await tester.pumpAndSettle();
  for (final n in names) {
    await tester.tap(find.text(n));
    await tester.pump();
  }
  await tester.tap(find.text('Add ${names.length} exercise${names.length == 1 ? '' : 's'}'));
  await tester.pumpAndSettle();
}

final _list = find.descendant(
    of: find.byKey(RoutineBuilderScreen.listKey), matching: find.byType(Scrollable)).first;

void main() {
  // Real glyph widths: with the test font the cards' tag rows overflow.
  setUpAll(loadAppFonts);

  testWidgets('a value out of range is refused in its dialog, and a card scrolled off screen '
      'still saves', (tester) async {
    // All ten seed exercises: the last cards are far below the first screen.
    final app = await _openBuilder(tester, _items([for (final e in seedExercises) e.id]));
    const last = 'Cable Crunch';
    expect(seedExercises.last.name, last);

    await tester.scrollUntilVisible(inCard(last, 'Add set to $last'), 300, scrollable: _list);
    await tapInCard(tester, last, 'Set 1 weight');
    expect(find.text('Weight for all 3 sets'), findsOneWidget, reason: 'the target is every set\'s');
    await enterNumber(tester, '5000');
    expect(find.text('Too large'), findsOneWidget, reason: 'the dialog keeps it from the card');
    await enterNumber(tester, '45');
    expect(find.byType(AlertDialog), findsNothing);
    await addSet(tester, last);
    // The lifter scrolls back up: the card is no longer built.
    tester.state<ScrollableState>(_list).position.jumpTo(0);
    await tester.pumpAndSettle();
    expect(find.text(last), findsNothing, reason: 'the card is no longer built');

    await tester.tap(find.text('Save changes'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.byType(RoutineBuilderScreen), findsNothing);
    final saved = app.routines.itemsFor(_routine.id);
    expect(saved.map((i) => i.targetSets), [...List.filled(9, 3), 4]);
    expect(saved.map((i) => i.targetWeight), [...List.filled(9, 20.0), 45.0]);
  });

  testWidgets('an empty name scrolled off screen is named and brought back into view',
      (tester) async {
    await _openBuilder(tester, _items([for (final e in seedExercises) e.id]));
    await tester.enterText(find.widgetWithText(TextFormField, 'Full body'), '');
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pump();
    await tester.scrollUntilVisible(find.text('Cable Crunch'), 300, scrollable: _list);
    final position = tester.state<ScrollableState>(_list).position;
    expect(position.pixels, greaterThan(1000));

    await tester.tap(find.text('Save changes'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('Give the routine a name.'), findsOneWidget);
    expect(position.pixels, 0);
    expect(find.text('Name is required').hitTestable(), findsOneWidget);
    expect(find.byType(RoutineBuilderScreen), findsOneWidget);
  });

  testWidgets("each exercise keeps its own rest: no One for all / Per exercise mode", (tester) async {
    // Tall enough that all three cards are on screen.
    final app = await _openBuilder(tester,
        _items(['seed-bench-press', 'seed-overhead-press', 'seed-tricep-pushdown'],
            rests: [90, 120, 180]),
        size: const Size(390, 1300));
    // The old toggle rewrote each exercise's rest when it was switched.
    expect(find.text('One for all'), findsNothing);
    expect(find.text('Per exercise'), findsNothing);
    for (final t in ['Rest 1:30', 'Rest 2:00', 'Rest 3:00']) {
      expect(find.text(t), findsOneWidget);
    }
    // The routine's own rest, under the list, starts at the time most of
    // them share; a tie goes to Settings' (1:30).
    await tester.scrollUntilVisible(find.text('Rest for new exercises'), 300, scrollable: _list);
    expect(find.text('1:30'), findsOneWidget);

    await tester.tap(find.text('Save changes'));
    await tester.pumpAndSettle();
    expect(find.byType(RoutineBuilderScreen), findsNothing);
    expect(app.routines.itemsFor(_routine.id).map((i) => i.restSeconds), [90, 120, 180]);
  });

  testWidgets('the routine\'s rest goes to new exercises, and Apply to all sets every one after '
      'asking', (tester) async {
    final app = await _openBuilder(
        tester, _items(['seed-bench-press', 'seed-overhead-press'], rests: [120, 120]),
        size: const Size(390, 1300));
    await tester.scrollUntilVisible(find.text('Rest for new exercises'), 300, scrollable: _list);
    expect(find.text('2:00'), findsOneWidget, reason: 'the time they share');

    await tester.tap(find.byTooltip('Longer rest for new exercises'));
    await tester.pump();
    expect(find.text('2:15'), findsOneWidget);
    expect(find.text('Rest 2:00'), findsNWidgets(2), reason: 'the stepper alone changes no exercise');

    // Cancelled: nothing changes.
    await tester.tap(find.text('Apply to all'));
    await tester.pumpAndSettle();
    expect(find.text('Apply 2:15 to 2 exercises?'), findsOneWidget);
    expect(find.text('Custom per-set times are kept.'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(find.text('Rest 2:00'), findsNWidgets(2));

    await tester.tap(find.text('Apply to all'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Apply'));
    await tester.pumpAndSettle();
    expect(find.text('Rest 2:15'), findsNWidgets(2));

    await _add(tester, ['Back Squat']);
    expect(find.text('Rest 2:15'), findsNWidgets(3), reason: 'a new exercise takes the routine\'s');

    await tester.tap(find.text('Save changes'));
    await tester.pumpAndSettle();
    expect(app.routines.itemsFor(_routine.id).map((i) => i.restSeconds), [135, 135, 135]);
  });

  testWidgets('a new routine rests by the lifter\'s defaults: 2:00 for big lifts, 1:30 others',
      (tester) async {
    final app = await _openNew(tester);
    // The two defaults differ: the panel shows the time for other
    // exercises and says what big lifts get.
    expect(find.text('Rest for new exercises'), findsOneWidget);
    expect(find.text('1:30'), findsOneWidget);
    expect(find.text('Big lifts get 2:00, from Settings.'), findsOneWidget);
    await _add(tester, ['Back Squat', 'Dumbbell Bicep Curl']);
    expect(find.text('Rest 2:00'), findsOneWidget);
    expect(find.text('Rest 1:30'), findsOneWidget);

    await tester.enterText(find.widgetWithText(TextFormField, 'Routine name'), 'Full body');
    await tester.tap(find.text('Save routine'));
    await tester.pumpAndSettle();
    expect(find.byType(RoutineBuilderScreen), findsNothing);
    final saved = app.routines.routines.single;
    expect({for (final i in app.routines.itemsFor(saved.id)) i.exerciseId: i.restSeconds},
        {'seed-back-squat': 120, 'seed-bicep-curl': 90});
  });

  testWidgets('with one rest for every exercise, a new routine uses it for all', (tester) async {
    final app = await _openNew(tester,
        prefs: {'training.restCompoundSeconds': 150, 'training.restOtherSeconds': 150});
    expect(find.text('2:30'), findsOneWidget);
    expect(find.textContaining('Big lifts'), findsNothing, reason: 'they rest the same');
    await _add(tester, ['Back Squat', 'Dumbbell Bicep Curl']);
    expect(find.text('Rest 2:30'), findsNWidgets(2));

    await tester.enterText(find.widgetWithText(TextFormField, 'Routine name'), 'Full body');
    await tester.tap(find.text('Save routine'));
    await tester.pumpAndSettle();
    final saved = app.routines.routines.single;
    expect(app.routines.itemsFor(saved.id).map((i) => i.restSeconds), [150, 150]);
  });

  testWidgets('once the routine\'s rest is set, new big lifts take it too', (tester) async {
    final app = await _openNew(tester);
    await tester.tap(find.byTooltip('Shorter rest for new exercises'));
    await tester.pump();
    expect(find.text('1:15'), findsOneWidget);
    expect(find.textContaining('Big lifts'), findsNothing, reason: 'the lifter chose one time');
    await _add(tester, ['Back Squat', 'Dumbbell Bicep Curl']);
    expect(find.text('Rest 1:15'), findsNWidgets(2));

    await tester.enterText(find.widgetWithText(TextFormField, 'Routine name'), 'Full body');
    await tester.tap(find.text('Save routine'));
    await tester.pumpAndSettle();
    final saved = app.routines.routines.single;
    expect(app.routines.itemsFor(saved.id).map((i) => i.restSeconds), [75, 75]);
  });
}
