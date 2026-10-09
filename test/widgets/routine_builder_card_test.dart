import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/models/routine.dart';
import 'package:workout_tracker/models/routine_exercise.dart';
import 'package:workout_tracker/screens/main_shell.dart';
import 'package:workout_tracker/screens/routine_builder_screen.dart';
import 'package:workout_tracker/widgets/buttons.dart';

import '../support/builder.dart';
import '../support/fonts.dart';
import '../support/harness.dart';

/// The routine builder's card as the workout's card (hevy-reference H16):
/// SET · KG · REPS rows, warm-ups through the set-type sheet (H2) with the
/// workout's ramp, one target for every working set, swipe to remove with
/// Undo, and the REPS header's rep range behind `builderAdvanced`.
void main() {
  setUpAll(loadAppFonts);

  const routineId = 'routine-push';
  const bench = 'Barbell Bench Press';
  const curl = 'Dumbbell Bicep Curl';

  /// Bench 3 × 8 at 60 kg with [warmups] warm-ups.
  RoutineExercise benchItem({int warmups = 0, int? repsMax}) => RoutineExercise(
        id: 'item-bench',
        routineId: routineId,
        exerciseId: 'seed-bench-press',
        targetSets: 3,
        targetReps: 8,
        targetRepsMax: repsMax,
        targetWeight: 60,
        orderInRoutine: 0,
        warmupSets: warmups,
      );

  Future<AppHarness> open(WidgetTester tester, List<RoutineExercise> items,
      {Map<String, Object> prefs = const {}}) async {
    final app = await pumpApp(tester, prefs: prefs, size: const Size(390, 1600));
    await app.routines.save(Routine(id: routineId, name: 'Push', createdAt: DateTime(2026)), items);
    unawaited(openRoutineBuilder(tester.element(find.byType(MainShell)), routine: app.routines.find(routineId)));
    await tester.pumpAndSettle();
    return app;
  }

  Future<Map<String, Object?>> stored(AppHarness app, String id) async =>
      (await app.db.db.query('routine_exercises', where: 'id = ?', whereArgs: [id])).single;

  Future<void> save(WidgetTester tester) async {
    await tester.tap(find.text('Save changes'));
    await tester.pumpAndSettle();
    expect(find.byType(RoutineBuilderScreen), findsNothing);
  }

  Finder inBench(String text) => find.descendant(of: builderCard(bench), matching: find.text(text));

  testWidgets('SET · KG · REPS: warm-ups first with the workout\'s 40–80% ramp, then the working '
      'sets', (tester) async {
    final semantics = tester.ensureSemantics();
    await open(tester, [benchItem(warmups: 3)]);
    expect(warmupRows(bench), 3);
    for (final header in ['SET', 'KG', 'REPS']) {
      expect(inBench(header), findsOneWidget);
    }
    expect(find.text('PREVIOUS'), findsNothing, reason: 'the logger\'s card without PREVIOUS or ✓');
    // 40% of 60 is 24, which rounds to 25; 60% is 35 (36 rounded); 80% 47.5.
    expect(
      tester.getSemantics(inCard(bench, RegExp('^Warm-up 1,'))),
      isSemantics(label: 'Warm-up 1, 40% of the working weight: 25 kilograms for 10 reps'),
    );
    expect(inCard(bench, 'Warm-up 2, 60% of the working weight: 35 kilograms for 5 reps'), findsOneWidget);
    expect(inCard(bench, 'Warm-up 3, 80% of the working weight: 47.5 kilograms for 3 reps'), findsOneWidget);
    for (var k = 1; k <= 3; k++) {
      expect(
        tester.getSemantics(inCard(bench, 'Set $k weight')),
        isSemantics(label: 'Set $k weight', value: '60 kilograms', isButton: true, hasTapAction: true),
      );
      expect(inCard(bench, 'Set $k, normal. Change set type'), findsOneWidget);
    }
    expect(inCard(bench, 'Warm-up 1. Change set type'), findsOneWidget);
    semantics.dispose();
  });

  testWidgets('warm-up rows come from the set-type sheet and save as warmup_sets', (tester) async {
    final app = await open(tester, [benchItem()]);
    expect(warmupRows(bench), 0);

    // Hevy's way: add a set, make it a warm-up (the basic sheet: no drop
    // or failure sets in a routine).
    await addSet(tester, bench);
    await tapInCard(tester, bench, 'Set 4, normal. Change set type');
    expect(find.text('Set type'), findsOneWidget);
    expect(find.text('Drop set'), findsNothing);
    expect(find.text('Failure'), findsNothing);
    await tester.tap(find.text('Warm-up'));
    await tester.pumpAndSettle();
    expect(warmupRows(bench), 1);
    expect(inBench('60%'), findsOneWidget, reason: 'one warm-up is the ramp\'s middle');
    await addSet(tester, bench);
    await chooseSetType(tester, bench, 'Set 4', 'Warm-up');
    expect(warmupRows(bench), 2);
    expect(inBench('40%'), findsOneWidget);
    expect(inBench('80%'), findsOneWidget);
    await save(tester);
    var saved = await stored(app, 'item-bench');
    expect(saved['warmup_sets'], 2);
    expect(saved['target_sets'], 3);

    // A warm-up removed from its sheet.
    unawaited(openRoutineBuilder(tester.element(find.byType(MainShell)), routine: app.routines.find(routineId)));
    await tester.pumpAndSettle();
    await chooseSetType(tester, bench, 'Warm-up 2', 'Remove set');
    expect(warmupRows(bench), 1);
    await save(tester);
    saved = await stored(app, 'item-bench');
    expect(saved['warmup_sets'], 1);
    expect(saved['target_sets'], 3);
  });

  testWidgets('a value set on any working row is every working set\'s, and moves the ramp',
      (tester) async {
    final app = await open(tester, [benchItem(warmups: 1)]);
    await tapInCard(tester, bench, 'Set 3 weight');
    expect(find.text('Weight for all 3 sets'), findsOneWidget);
    await enterNumber(tester, '62.5');
    expect(inBench('62.5'), findsNWidgets(3));
    expect(inBench('37.5'), findsOneWidget, reason: '60% of 62.5, rounded to the plates');
    await tapInCard(tester, bench, 'Set 2 reps');
    expect(find.text('Reps for all 3 sets'), findsOneWidget);
    await enterNumber(tester, '6');
    expect(inBench('6'), findsNWidgets(3));
    // Untouched in a dialog: nothing changes.
    await tapInCard(tester, bench, 'Set 1 weight');
    await tester.tap(find.text('Set'));
    await tester.pumpAndSettle();

    await save(tester);
    final saved = await stored(app, 'item-bench');
    expect(saved['target_weight'], 62.5);
    expect(saved['target_reps'], 6);
  });

  testWidgets('swiping a set away offers Undo; the only working set stays', (tester) async {
    final app = await open(tester, [benchItem()]);
    await tester.drag(inCard(bench, 'Set 3, normal. Change set type'), const Offset(-500, 0));
    await tester.pumpAndSettle();
    expect(inCard(bench, 'Set 3, normal. Change set type'), findsNothing);
    expect(find.text('Set 3 of $bench removed'), findsOneWidget);
    // The snackbar sits above Save, not over it.
    final snack = find.descendant(of: find.byType(SnackBar), matching: find.byType(Material)).first;
    expect(tester.getRect(snack).bottom, lessThanOrEqualTo(tester.getRect(find.byType(PrimaryButton)).top));
    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();
    expect(inCard(bench, 'Set 3, normal. Change set type'), findsOneWidget);

    for (final k in [3, 2]) {
      await tester.drag(inCard(bench, 'Set $k, normal. Change set type'), const Offset(-500, 0));
      await tester.pumpAndSettle();
    }
    await tester.drag(inCard(bench, 'Set 1, normal. Change set type'), const Offset(-500, 0));
    await tester.pumpAndSettle();
    expect(inCard(bench, 'Set 1, normal. Change set type'), findsOneWidget, reason: 'it doesn\'t swipe');
    ScaffoldMessenger.of(tester.element(find.byType(RoutineBuilderScreen))).hideCurrentSnackBar();
    await tester.pumpAndSettle();
    await save(tester);
    expect((await stored(app, 'item-bench'))['target_sets'], 1);
  });

  testWidgets('removing the exercise takes its set\'s Undo away; a late Undo does nothing', (tester) async {
    await open(tester, [benchItem(), benchItem().copyWith(id: 'item-curl', exerciseId: 'seed-bicep-curl', orderInRoutine: 1)]);
    await chooseSetType(tester, bench, 'Set 2', 'Remove set');
    expect(find.text('Set 2 of $bench removed'), findsOneWidget);
    // The snackbar's action, kept to tap after the exercise is gone.
    final undo = tester.widget<SnackBarAction>(find.byType(SnackBarAction));

    await tester.tap(find.descendant(of: builderCard(bench), matching: find.byTooltip('Remove')));
    await tester.pumpAndSettle();
    expect(builderCard(bench), findsNothing);
    expect(find.text('Undo'), findsNothing, reason: 'its exercise is gone');
    undo.onPressed();
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull, reason: 'nothing touches the removed draft');

    // Another exercise's removal leaves a set's Undo alone.
    await chooseSetType(tester, curl, 'Set 3', 'Remove set');
    expect(find.text('Undo'), findsOneWidget);
    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();
    expect(inCard(curl, 'Set 3, normal. Change set type'), findsOneWidget);
  });

  testWidgets('with builderAdvanced the REPS header chooses a rep range, which every row shows',
      (tester) async {
    final semantics = tester.ensureSemantics();
    final app = await open(tester, [benchItem()]);
    expect(
      tester.getSemantics(inCard(bench, 'Reps or a rep range for $bench')),
      isSemantics(label: 'Reps or a rep range for $bench', isButton: true, hasTapAction: true),
    );
    await tapInCard(tester, bench, 'Reps or a rep range for $bench');
    expect(find.text('Rep range'), findsOneWidget);
    await tester.tap(find.text('Rep range'));
    await tester.pumpAndSettle();
    expect(find.text('Rep range for all 3 sets'), findsOneWidget);
    final fields = find.descendant(of: find.byType(AlertDialog), matching: find.byType(TextField));
    expect(tester.widget<TextField>(fields.last).controller!.text, '12', reason: 'a top to start from');
    // The top must be above the bottom.
    await tester.enterText(fields.last, '6');
    await tester.tap(find.text('Set'));
    await tester.pumpAndSettle();
    expect(find.text('More than 8'), findsOneWidget);
    await tester.enterText(fields.last, '10');
    await tester.tap(find.text('Set'));
    await tester.pumpAndSettle();
    expect(inBench('8–10'), findsNWidgets(3));
    await save(tester);
    var saved = await stored(app, 'item-bench');
    expect(saved['target_reps'], 8);
    expect(saved['target_reps_max'], 10);

    // Back to one count.
    unawaited(openRoutineBuilder(tester.element(find.byType(MainShell)), routine: app.routines.find(routineId)));
    await tester.pumpAndSettle();
    await tapInCard(tester, bench, 'Reps or a rep range for $bench');
    await tester.tap(find.text('Reps').last);
    await tester.pumpAndSettle();
    expect(inBench('8'), findsNWidgets(3));
    await save(tester);
    saved = await stored(app, 'item-bench');
    expect(saved['target_reps_max'], isNull);
    semantics.dispose();
  });

  testWidgets('without builderAdvanced the REPS header is a label and a range shows read-only',
      (tester) async {
    final app = await open(tester, [benchItem(repsMax: 12)], prefs: {'training.level': 'beginner'});
    expect(inCard(bench, 'Reps or a rep range for $bench'), findsNothing);
    expect(inBench('8–12'), findsNWidgets(3), reason: 'hidden is not deleted');
    await save(tester);
    expect((await stored(app, 'item-bench'))['target_reps_max'], 12);
  });

  testWidgets('the flag, not the level, decides: a Beginner with builderAdvanced on gets the header',
      (tester) async {
    await open(tester, [benchItem()],
        prefs: {'training.level': 'beginner', 'training.flag.builderAdvanced': true});
    expect(inCard(bench, 'Reps or a rep range for $bench'), findsOneWidget);
    expect(find.text('Rest between sets'), findsOneWidget, reason: 'restControls is still off');
  });

  testWidgets('a new exercise starts at 3 × 10 at 0, no warm-ups', (tester) async {
    final app = await open(tester, [benchItem()]);
    await tester.tap(find.text('Add exercises'));
    await tester.pumpAndSettle();
    await tester.tap(find.text(curl));
    await tester.pump();
    await tester.tap(find.text('Add 1 exercise'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(builderCard(curl));
    expect(find.descendant(of: builderCard(curl), matching: find.text('10')), findsNWidgets(3));
    expect(warmupRows(curl), 0);
    expect(find.descendant(of: builderCard(curl), matching: find.text('Rest 1:30')), findsOneWidget);
    await save(tester);
    final items = app.routines.itemsFor(routineId);
    expect(items.last.exerciseId, 'seed-bicep-curl');
    expect([items.last.targetSets, items.last.targetReps, items.last.targetWeight], [3, 10, 0]);
    expect(items.last.id, isNot(''), reason: 'a new id');
  });

  testWidgets('every control on the cards meets the tap-target and label guidelines',
      (tester) async {
    await open(tester, [benchItem(warmups: 2, repsMax: 12)]);
    await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
    await expectLater(tester, meetsGuideline(iOSTapTargetGuideline));
    await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
  });
}
