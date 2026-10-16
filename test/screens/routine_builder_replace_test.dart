// The routine builder's "Replace exercise" (its card's ⋮, first as on the
// workout card: hevy-reference §2.10, §3.2): the same-movement sheet, then
// the pick in the card's place, its rows, warm-ups, rest, superset and rule
// kept, at the new exercise's own weight, with Undo.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/models/experience_level.dart';
import 'package:workout_tracker/models/routine.dart';
import 'package:workout_tracker/models/routine_exercise.dart';
import 'package:workout_tracker/screens/main_shell.dart';
import 'package:workout_tracker/screens/routine_builder_screen.dart';

import '../support/builder.dart';
import '../support/fonts.dart';
import '../support/harness.dart';
import '../support/workouts.dart';

final _routine = Routine(id: 'r', name: 'Push', createdAt: DateTime(2026));

Future<AppHarness> _open(WidgetTester tester, List<RoutineExercise> items) async {
  final app = await pumpApp(tester, size: const Size(390, 1300), librarySeed: bundledLibrary);
  await app.routines.save(_routine, items);
  unawaited(openRoutineBuilder(tester.element(find.byType(MainShell)), routine: _routine));
  await tester.pumpAndSettle();
  return app;
}

Future<void> _openReplace(WidgetTester tester, String exercise) async {
  final options = find.descendant(of: builderCard(exercise), matching: find.byTooltip('Options for $exercise'));
  await tester.ensureVisible(options);
  await tester.pumpAndSettle();
  await tester.tap(options);
  await tester.pumpAndSettle();
  await tester.tap(find.text('Replace exercise'));
  await tester.pumpAndSettle();
}

Future<void> _pick(WidgetTester tester, String exercise) async {
  final row = find.widgetWithText(ListTile, exercise);
  await tester.ensureVisible(row);
  await tester.pumpAndSettle();
  await tester.tap(row);
  await tester.pumpAndSettle();
}

void main() {
  setUpAll(loadAppFonts);

  testWidgets("Replace keeps the card's place, id, sets, warm-ups, rest, superset and rule, at the new "
      "exercise's own weight; Undo puts the old one back", (tester) async {
    final app = await _open(tester, const [
      RoutineExercise(
        id: 'bench',
        routineId: 'r',
        exerciseId: 'seed-bench-press',
        targetSets: 4,
        targetReps: 8,
        targetWeight: 100,
        orderInRoutine: 0,
        restSeconds: 120,
        warmupSets: 2,
        setRestOverrides: [null, 150],
        nextRestSeconds: 240,
        supersetGroup: 0,
        progression: ProgressionRule.linear,
      ),
      RoutineExercise(
        id: 'ohp',
        routineId: 'r',
        exerciseId: 'seed-overhead-press',
        targetSets: 3,
        targetReps: 10,
        targetWeight: 40,
        orderInRoutine: 1,
        supersetGroup: 0,
      ),
      RoutineExercise(
        id: 'machine',
        routineId: 'r',
        exerciseId: 'seed-chest-press-machine',
        targetSets: 3,
        targetReps: 12,
        targetWeight: 50,
        orderInRoutine: 2,
      ),
    ]);
    // Its last top set: what the new exercise starts at, as Add gives it.
    await logExercises(app, ['fedb-Dumbbell_Bench_Press'], ago: const Duration(days: 2));

    await _openReplace(tester, 'Barbell Bench Press');
    expect(find.text('Replace Barbell Bench Press'), findsOneWidget);
    expect(find.text('Its sets, rest and targets carry over to the new exercise.'), findsOneWidget);
    expect(find.textContaining('When you finish'), findsNothing, reason: 'no finish asks in the builder');
    expect(find.text('In this routine'), findsOneWidget, reason: 'the machine press, greyed');
    await _pick(tester, 'Dumbbell Bench Press');
    expect(find.text('Dumbbell Bench Press in place of Barbell Bench Press'), findsOneWidget);
    expect(builderCard('Barbell Bench Press'), findsNothing);

    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();
    expect(builderCard('Barbell Bench Press'), findsOneWidget);
    expect(builderCard('Dumbbell Bench Press'), findsNothing);

    await _openReplace(tester, 'Barbell Bench Press');
    await _pick(tester, 'Dumbbell Bench Press');
    await tester.tap(find.text('Save changes'));
    await tester.pumpAndSettle();
    expect(find.byType(RoutineBuilderScreen), findsNothing);

    final items = app.routines.itemsFor('r');
    expect(items.map((i) => i.exerciseId),
        ['fedb-Dumbbell_Bench_Press', 'seed-overhead-press', 'seed-chest-press-machine'], reason: 'in its place');
    final dumbbell = items.first;
    expect(dumbbell.id, 'bench', reason: 'the same item, updated in place');
    expect(dumbbell.targetSets, 4);
    expect(dumbbell.warmupSets, 2);
    expect(dumbbell.targetReps, 8);
    expect(dumbbell.restSeconds, 120);
    expect(dumbbell.setRestOverrides, [null, 150]);
    expect(dumbbell.nextRestSeconds, 240);
    expect(dumbbell.progression, ProgressionRule.linear);
    expect(dumbbell.supersetGroup, isNotNull);
    expect(dumbbell.supersetGroup, items[1].supersetGroup, reason: 'still in its superset');
    expect(dumbbell.targetWeight, 40, reason: "its own last top set, never the barbell's 100 kg");
  });

  testWidgets('a reps item replaced by a hold aims at a time', (tester) async {
    final app = await _open(tester, const [
      RoutineExercise(
        id: 'crunch',
        routineId: 'r',
        exerciseId: 'seed-cable-crunch',
        targetSets: 3,
        targetReps: 12,
        targetWeight: 30,
        orderInRoutine: 0,
      ),
    ]);
    await _openReplace(tester, 'Cable Crunch');
    await _pick(tester, 'Plank');
    await tester.tap(find.text('Save changes'));
    await tester.pumpAndSettle();
    final plank = app.routines.itemsFor('r').single;
    expect(plank.id, 'crunch');
    expect(plank.exerciseId, 'fedb-Plank');
    expect(plank.targetSets, 3);
    expect(plank.targetReps, 0);
    expect(plank.targetDurationSeconds, greaterThan(0));
  });
}
