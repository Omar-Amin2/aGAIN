// "Replace exercise" on the workout screen (hevy-reference H10, §2.10;
// roadmap §4.9's "Switch exercise"): second in the card's ⋮ menu, its sheet
// lists the movement's swaps the lifter's equipment allows, then "Search all
// exercises" (the library, one pick); before set 1 the pick takes the card's
// place, and the finish offers it to the routine.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/config/timed_sets.dart';
import 'package:workout_tracker/models/experience_level.dart';
import 'package:workout_tracker/models/routine_exercise.dart';
import 'package:workout_tracker/screens/exercise_library_screen.dart';
import 'package:workout_tracker/widgets/session/exercise_card.dart';

import '../support/fonts.dart';
import '../support/harness.dart';

/// Leg Press 3 × 10 at 160 kg, then Barbell Bench Press 3 × 5 at 80 kg.
const _items = [
  RoutineExercise(
    id: 'item-leg-press',
    routineId: 'routine-legs',
    exerciseId: 'seed-leg-press',
    targetSets: 3,
    targetReps: 10,
    targetWeight: 160,
    orderInRoutine: 0,
    restSeconds: 150,
    progression: ProgressionRule.doubleProgression,
  ),
  RoutineExercise(
    id: 'item-bench',
    routineId: 'routine-legs',
    exerciseId: 'seed-bench-press',
    targetSets: 3,
    targetReps: 5,
    targetWeight: 80,
    orderInRoutine: 1,
  ),
];

void main() {
  setUpAll(loadAppFonts);

  List<String> cards(WidgetTester tester) => [
        for (final c in tester.widgetList<SessionExerciseCard>(find.byType(SessionExerciseCard)))
          c.item.exercise.name,
      ];

  Future<void> openReplace(WidgetTester tester, String exercise) async {
    await tester.tap(find.byTooltip('Options for $exercise'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Replace exercise'));
    await tester.pumpAndSettle();
  }

  testWidgets("second in the ⋮ menu, as Hevy has it", (tester) async {
    await pumpSession(tester, items: _items);
    await tester.tap(find.byTooltip('Options for Leg Press'));
    await tester.pumpAndSettle();
    final ys = [
      for (final label in ['Reorder exercises', 'Replace exercise', 'Add warm-up sets', 'Add a note'])
        tester.getTopLeft(find.text(label)).dy,
    ];
    expect(ys, orderedEquals([...ys]..sort()));
  });

  testWidgets('a card that handed its sets on has no Replace: the one that took over does', (tester) async {
    final s = await pumpSession(tester, items: _items);
    final c = s.controller;
    final lp = c.exercises.first;
    expect(await c.logRow(lp, (setNumber: 1, side: null))!.saved, isNull);
    expect(c.switchExercise(lp, s.app.library.find('seed-back-squat')!), isNull);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Options for Leg Press'));
    await tester.pumpAndSettle();
    expect(find.text('Reorder exercises'), findsOneWidget);
    expect(find.text('Replace exercise'), findsNothing);
    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Options for Back Squat'));
    await tester.pumpAndSettle();
    expect(find.text('Replace exercise'), findsOneWidget);
  });

  testWidgets("the movement's swaps the lifter's equipment allows; a pick takes the card's place",
      (tester) async {
    final s = await pumpSession(tester,
        items: _items, librarySeed: bundledLibrary, prefs: {'training.equipment': 'dumbbells'});
    await openReplace(tester, 'Leg Press');
    expect(find.text('Replace Leg Press'), findsOneWidget);
    expect(find.text('Its sets, rest and targets carry over to the new exercise.'), findsOneWidget);
    expect(find.text('Same movement · Squat · with dumbbells'), findsOneWidget);
    for (final name in ['Goblet Squat', 'Dumbbell Squat', 'Bodyweight Squat']) {
      expect(find.text(name), findsOneWidget, reason: name);
    }
    expect(find.text('Hack Squat'), findsNothing, reason: 'a machine: not with dumbbells');
    expect(find.text('Back Squat'), findsNothing);
    expect(find.text('When you finish, you choose whether the routine keeps the new exercise.'), findsOneWidget);

    await tester.tap(find.text('Goblet Squat'));
    await tester.pumpAndSettle();
    expect(cards(tester), ['Goblet Squat', 'Barbell Bench Press']);
    final goblet = s.controller.exercises.first;
    expect(goblet.itemId, 'item-leg-press');
    expect((goblet.target!.targetSets, goblet.target!.targetReps, goblet.target!.targetWeight), (3, 10, 0.0),
        reason: "the item's sets and reps at the goblet's own weight (none yet), not 160 kg");
    expect(goblet.progression?.item.exerciseId, 'fedb-Goblet_Squat', reason: 'its own plan: a first time');
    expect(find.text('Log set 1'), findsOneWidget, reason: 'the dock is on it');
  });

  // The merge of main into p5b: P8's tracking. The abs group's Plank is a
  // hold, logged by time, which the workout can't log yet (`TimedSets`
  // off): offered for a crunch's "3 × 12" it would be done as reps, so it
  // stays out of the list until the workout logs time.
  testWidgets("a hold isn't offered for a reps exercise while the workout logs reps only", (tester) async {
    TimedSets.enabled = false;
    addTearDown(() => TimedSets.enabled = true);
    const crunch = RoutineExercise(
      id: 'item-crunch',
      routineId: 'routine-legs',
      exerciseId: 'seed-cable-crunch',
      targetSets: 3,
      targetReps: 12,
      targetWeight: 25,
      orderInRoutine: 0,
      restSeconds: 60,
    );
    await pumpSession(tester, items: const [crunch], librarySeed: bundledLibrary);
    await openReplace(tester, 'Cable Crunch');
    expect(find.text('Same movement · Abs'), findsOneWidget);
    for (final name in ['Dead Bug', 'Crunches', 'Reverse Crunch']) {
      expect(find.text(name), findsOneWidget, reason: name);
    }
    expect(find.text('Plank'), findsNothing);
    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();

    // Once the workout logs time, it is offered (planned at 30 s).
    TimedSets.enabled = true;
    await openReplace(tester, 'Cable Crunch');
    expect(find.text('Plank'), findsOneWidget);
    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();
  });

  testWidgets('with no like-for-like swap the sheet says so; "Search all exercises" picks one', (tester) async {
    final s = await pumpSession(tester, items: _items, librarySeed: bundledLibrary);
    await openReplace(tester, 'Barbell Bench Press');
    // A gym: every chest press but the bench itself.
    expect(find.text('Same movement · Chest press'), findsOneWidget);
    expect(find.text('Machine Bench Press'), findsOneWidget);

    await tester.ensureVisible(find.text('Search all exercises'));
    await tester.tap(find.text('Search all exercises'));
    await tester.pumpAndSettle();
    expect(find.byType(ExerciseLibraryScreen), findsOneWidget);
    expect(find.text('Replace Barbell Bench Press'), findsOneWidget, reason: "the picker's title");
    expect(find.text('Select an exercise'), findsOneWidget);

    // One at a time: a second pick takes the first one's place.
    await tester.enterText(find.byType(TextField).first, 'hack squat');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Hack Squat').first);
    await tester.pumpAndSettle();
    expect(find.text('Replace with Hack Squat'), findsOneWidget);
    await tester.enterText(find.byType(TextField).first, 'dumbbell bench press');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Dumbbell Bench Press').first);
    await tester.pumpAndSettle();
    expect(find.text('Replace with Dumbbell Bench Press'), findsOneWidget);
    await tester.tap(find.text('Replace with Dumbbell Bench Press'));
    await tester.pumpAndSettle();
    expect(cards(tester), ['Leg Press', 'Dumbbell Bench Press']);
    expect(s.controller.exercises[1].itemId, 'item-bench');
  });

  testWidgets('an exercise in no swap group says so, and leaves the search', (tester) async {
    await pumpSession(tester,
        items: [_items.first.copyWith(id: 'item-shrug', exerciseId: 'fedb-Barbell_Shrug')],
        librarySeed: bundledLibrary);
    await openReplace(tester, 'Barbell Shrug');
    expect(find.text('No like-for-like swap for Barbell Shrug yet.'), findsOneWidget);
    expect(find.textContaining('Same movement'), findsNothing);
    expect(find.text('Search all exercises'), findsOneWidget);
  });

  testWidgets('with no equipment, a movement with only gym swaps says so', (tester) async {
    await pumpSession(tester,
        items: [_items.first.copyWith(id: 'item-superman', exerciseId: 'fedb-Superman')],
        librarySeed: bundledLibrary,
        prefs: {'training.equipment': 'none'});
    await openReplace(tester, 'Superman');
    expect(find.text('Same movement · Back extension · without equipment'), findsOneWidget);
    expect(find.text('Nothing else for this movement without equipment.'), findsOneWidget);
  });

  testWidgets('the sheet meets the tap-target and label guidelines and holds at 200% on a 360 dp phone',
      (tester) async {
    final semantics = tester.ensureSemantics();
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await pumpSession(tester, items: _items, librarySeed: bundledLibrary, size: const Size(360, 640));
    await openReplace(tester, 'Leg Press');
    expect(find.text('Replace Leg Press'), findsOneWidget);
    for (final g in [androidTapTargetGuideline, labeledTapTargetGuideline]) {
      await expectLater(tester, meetsGuideline(g), reason: g.description);
    }
    await tester.ensureVisible(find.text('Search all exercises'));
    await tester.pumpAndSettle();
    // A RenderFlex overflow would have failed the test by now.
    semantics.dispose();
  });
}
