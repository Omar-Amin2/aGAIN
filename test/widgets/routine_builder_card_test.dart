import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/models/experience_level.dart';
import 'package:workout_tracker/models/routine.dart';
import 'package:workout_tracker/models/routine_exercise.dart';
import 'package:workout_tracker/models/set_plan.dart';
import 'package:workout_tracker/screens/main_shell.dart';
import 'package:workout_tracker/screens/routine_builder_screen.dart';
import 'package:workout_tracker/screens/training_settings_screen.dart';
import 'package:workout_tracker/widgets/buttons.dart';
import 'package:workout_tracker/widgets/pro_gate.dart' show ProBadge;

import '../support/builder.dart';
import '../support/fonts.dart';
import '../support/harness.dart';
import '../support/workouts.dart';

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
      {Map<String, Object> prefs = const {}, bool proOnSale = false}) async {
    final app = await pumpApp(tester, prefs: prefs, size: const Size(390, 1600), proOnSale: proOnSale);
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
    expect(find.text('Reps for all 3 sets'), findsOneWidget, reason: 'the presets sheet');
    await tester.tap(find.text('Type a number'));
    await tester.pumpAndSettle();
    expect(find.text('Reps for all 3 sets'), findsOneWidget, reason: 'the number dialog');
    await enterNumber(tester, '6');
    expect(inBench('6'), findsNWidgets(3));
    // Untouched in a dialog: nothing changes.
    await tapInCard(tester, bench, 'Set 1 weight');
    await tester.tap(find.descendant(of: find.byType(AlertDialog), matching: find.text('Save')));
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

  testWidgets('removing the exercise replaces its set\'s Undo with its own; a late set Undo does nothing', (tester) async {
    await open(tester, [benchItem(), benchItem().copyWith(id: 'item-curl', exerciseId: 'seed-bicep-curl', orderInRoutine: 1)]);
    await chooseSetType(tester, bench, 'Set 2', 'Remove set');
    expect(find.text('Set 2 of $bench removed'), findsOneWidget);
    // The snackbar's action, kept to tap after the exercise is gone.
    final undo = tester.widget<SnackBarAction>(find.byType(SnackBarAction));

    await removeFromBuilder(tester, bench);
    await tester.pumpAndSettle();
    expect(builderCard(bench), findsNothing);
    expect(find.text('Set 2 of $bench removed'), findsNothing, reason: 'its exercise is gone');
    expect(find.text('Removed $bench'), findsOneWidget, reason: 'the exercise has an Undo of its own');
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
    await tester.tap(find.descendant(of: find.byType(AlertDialog), matching: find.text('Save')));
    await tester.pumpAndSettle();
    expect(find.text('More than 8'), findsOneWidget);
    await tester.enterText(fields.last, '10');
    await tester.tap(find.descendant(of: find.byType(AlertDialog), matching: find.text('Save')));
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

  testWidgets('without builderAdvanced the REPS header offers no range and a range shows read-only',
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

  /// Adds [name] to the open builder through the picker (the bar's "+").
  Future<void> addExercise(WidgetTester tester, String name) async {
    await tapBuilderAdd(tester);
    // Under Recent too, once it was done.
    await tester.tap(find.text(name).first);
    await tester.pump();
    await tester.tap(find.text('Add 1 exercise'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(builderCard(name));
  }

  Finder inCurl(String text) => find.descendant(of: builderCard(curl), matching: find.text(text));

  // New items follow the level (roadmap §4.4, `TrainingDefaults.newItem`
  // through `newRoutineItem`); P4 had 3 × 10 at 0 for everyone.
  testWidgets('a new exercise starts at the level\'s targets: Intermediate 3 × 8–12, the weight '
      'left at 0, no warm-ups', (tester) async {
    final app = await open(tester, [benchItem()]);
    await addExercise(tester, curl);
    expect(inCurl('8–12'), findsNWidgets(3), reason: 'not a big lift: 8–12');
    expect(inCurl('0'), findsNWidgets(3), reason: 'no history: 0, for the lifter to type over');
    expect(warmupRows(curl), 0);
    expect(inCurl('Rest 1:30'), findsOneWidget, reason: "Intermediate's rest for other exercises");
    await save(tester);
    final items = app.routines.itemsFor(routineId);
    expect(items.last.exerciseId, 'seed-bicep-curl');
    expect([items.last.targetSets, items.last.targetReps, items.last.targetRepsMax, items.last.targetWeight],
        [3, 8, 12, 0]);
    expect(items.last.id, isNot(''), reason: 'a new id');
  });

  testWidgets("a Beginner's new exercise is 3 × 10 at the equipment's start weight", (tester) async {
    final app = await open(tester, [benchItem()], prefs: {'training.level': 'beginner'});
    await addExercise(tester, curl);
    expect(inCurl('10'), findsNWidgets(3));
    expect(inCurl('5'), findsNWidgets(3), reason: 'a dumbbell starts at 5 kg');
    await save(tester);
    final last = app.routines.itemsFor(routineId).last;
    expect([last.targetSets, last.targetReps, last.targetRepsMax, last.targetWeight], [3, 10, null, 5]);
  });

  testWidgets('an Advanced big lift is 3 × 5–8 @ RPE 8 at the last top set', (tester) async {
    final app = await pumpApp(tester, prefs: {'training.level': 'advanced'}, size: const Size(390, 1600));
    // Last time: 8 × 40 kg (logExercises' set).
    await logExercises(app, ['seed-back-squat'], ago: const Duration(days: 2));
    await app.routines.save(Routine(id: routineId, name: 'Push', createdAt: DateTime(2026)), [benchItem()]);
    unawaited(openRoutineBuilder(tester.element(find.byType(MainShell)), routine: app.routines.find(routineId)));
    await tester.pumpAndSettle();
    await addExercise(tester, 'Back Squat');
    final squatCard = builderCard('Back Squat');
    expect(find.descendant(of: squatCard, matching: find.text('5–8')), findsNWidgets(3));
    expect(find.descendant(of: squatCard, matching: find.text('40')), findsNWidgets(3));
    expect(find.descendant(of: squatCard, matching: find.text('Rest 1:30')), findsOneWidget,
        reason: "an existing routine's own rest goes to new exercises (P4's panel), not Settings'");
    await save(tester);
    final last = app.routines.itemsFor(routineId).last;
    expect([last.targetReps, last.targetRepsMax, last.targetRpe, last.targetWeight], [5, 8, 8.0, 40]);
  });

  // The flag, not the level, shapes a new item: without Advanced targets
  // the builder can't set or clear a range, so it starts as a fixed count.
  testWidgets('Advanced targets off at Intermediate: a new exercise is a fixed count, and typed reps '
      'stay one count', (tester) async {
    final app = await open(tester, [benchItem()], prefs: {'training.flag.builderAdvanced': false});
    await addExercise(tester, curl);
    expect(inCurl('8'), findsNWidgets(3), reason: "8–12's bottom");
    expect(inCurl('8–12'), findsNothing);
    expect(inCard(curl, 'Reps or a rep range for $curl'), findsNothing);
    expect(inCard(curl, 'About the rep range for $curl'), findsNothing, reason: 'no range to explain');
    await setReps(tester, curl, '10');
    expect(inCurl('10'), findsNWidgets(3));
    await save(tester);
    final last = app.routines.itemsFor(routineId).last;
    expect([last.targetReps, last.targetRepsMax, last.targetRpe], [10, null, null]);
  });

  testWidgets('Advanced targets off at Advanced: a big lift is 3 × 5 with no hidden target RPE',
      (tester) async {
    final app = await open(tester, [benchItem()],
        prefs: {'training.level': 'advanced', 'training.flag.builderAdvanced': false});
    await addExercise(tester, 'Back Squat');
    expect(find.descendant(of: builderCard('Back Squat'), matching: find.text('5')), findsNWidgets(3));
    await save(tester);
    final last = app.routines.itemsFor(routineId).last;
    expect([last.targetReps, last.targetRepsMax, last.targetRpe], [5, null, null]);
  });

  testWidgets('every control on the cards meets the tap-target and label guidelines',
      (tester) async {
    await open(tester, [benchItem(warmups: 2, repsMax: 12)]);
    await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
    await expectLater(tester, meetsGuideline(iOSTapTargetGuideline));
    await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
  });

  testWidgets("a Beginner's read-only range: the REPS header says what it means and meets the "
      'guidelines', (tester) async {
    final semantics = tester.ensureSemantics();
    await open(tester, [benchItem(repsMax: 12)], prefs: {'training.level': 'beginner'});
    expect(inCard(bench, 'Reps or a rep range for $bench'), findsNothing);
    await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
    await expectLater(tester, meetsGuideline(iOSTapTargetGuideline));
    await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
    await tapInCard(tester, bench, 'About the rep range for $bench');
    expect(find.text('Each set aims for 8–12 reps: add reps up to 12, then add weight.'), findsOneWidget);
    expect(find.text('Change in Training settings'), findsOneWidget);
    await tester.tapAt(const Offset(195, 40));
    await tester.pumpAndSettle();
    expect(find.text('Change in Training settings'), findsNothing, reason: 'dismissed, nothing changed');
    expect(inBench('8–12'), findsNWidgets(3));
    semantics.dispose();
  });

  group('progression (roadmap §4.3 builderAdvanced, levels doc §9.4)', () {
    testWidgets('the Progression row opens the rule picker and the target RPE; Auto saves no rule',
        (tester) async {
      final app = await open(tester, [benchItem()]);
      expect(inCard(bench, 'Progression for $bench: Auto, change'), findsOneWidget);
      await tapInCard(tester, bench, 'Progression for $bench: Auto, change');
      expect(find.text('Progression'), findsOneWidget);
      expect(find.text("Your level's choice: no suggestions on routines you make."), findsOneWidget,
          reason: 'an Intermediate who has not turned suggestions on');
      for (final rule in ['Linear', 'Rep range', 'RPE', 'Off']) {
        expect(find.text(rule), findsOneWidget, reason: rule);
      }
      expect(find.text('Top set'), findsOneWidget, reason: "Pro's, offered to everyone until Pro is on sale");

      await tester.tap(find.text('RPE'));
      await tester.pump();
      await tester.tap(find.bySemanticsLabel('Target RPE 8.5'));
      await tester.pump();
      await tester.tap(find.text('Done'));
      await tester.pumpAndSettle();
      expect(find.text('Progression: RPE @ 8.5'), findsOneWidget);
      await save(tester);
      var saved = await stored(app, 'item-bench');
      expect((saved['progression'], saved['target_rpe']), ('rpe', 8.5));

      unawaited(openRoutineBuilder(tester.element(find.byType(MainShell)), routine: app.routines.find(routineId)));
      await tester.pumpAndSettle();
      await tapInCard(tester, bench, RegExp(r'^Progression for'));
      await tester.tap(find.text('Auto'));
      await tester.pump();
      await tester.tap(find.bySemanticsLabel('No target RPE'));
      await tester.pump();
      await tester.tap(find.text('Done'));
      await tester.pumpAndSettle();
      expect(find.text('Progression: Auto'), findsOneWidget);
      await save(tester);
      saved = await stored(app, 'item-bench');
      expect((saved['progression'], saved['target_rpe']), (null, null));
    });

    // C5: Top set is Pro's, and the builder never shows Pro (roadmap §5.3):
    // offered to a lifter who can use Pro's features, kept on an item saved
    // with it whoever opens it, and no word of Pro either way.
    testWidgets('on sale, Top set and RPE: not offered to a free lifter, kept where chosen, offered with Pro',
        (tester) async {
      final app = await open(
          tester,
          [
            benchItem(),
            benchItem().copyWith(id: 'item-top', exerciseId: 'seed-back-squat', orderInRoutine: 1,
                progression: () => ProgressionRule.topSet),
          ],
          proOnSale: true);
      await tapInCard(tester, bench, RegExp(r'^Progression for'));
      // The RPE rule joined Top set as Pro (owner, 19 Oct); Rep range stays.
      expect(find.text('Rep range'), findsOneWidget);
      expect(find.text('RPE'), findsNothing, reason: 'free, once Pro is on sale');
      expect(find.text('Top set'), findsNothing, reason: 'free, once Pro is on sale');
      expect(find.byType(ProBadge), findsNothing);
      expect(find.text('PRO'), findsNothing, reason: 'no upsell in the builder');
      await tester.tap(find.text('Done'));
      await tester.pumpAndSettle();

      // Saved with it: there, checked, and it can go and come back.
      expect(find.text('Progression: Top set'), findsOneWidget);
      await tapInCard(tester, 'Back Squat', RegExp(r'^Progression for'));
      expect(find.text('Top set'), findsOneWidget);
      await tester.tap(find.text('Rep range'));
      await tester.pump();
      await tester.tap(find.text('Top set'));
      await tester.pump();
      await tester.tap(find.text('Done'));
      await tester.pumpAndSettle();
      await save(tester);
      expect((await stored(app, 'item-top'))['progression'], 'top_set');

      app.billing.grantLifetime();
      await app.pro.refresh();
      unawaited(openRoutineBuilder(tester.element(find.byType(MainShell)), routine: app.routines.find(routineId)));
      await tester.pumpAndSettle();
      await tapInCard(tester, bench, RegExp(r'^Progression for'));
      await tester.tap(find.text('Top set'));
      await tester.pump();
      expect(find.text('Your first set is a heavy top set, moved by how hard it felt; the sets after it are back-off sets, '
          'a little lighter.'), findsOneWidget);
      await tester.tap(find.text('Done'));
      await tester.pumpAndSettle();
      await save(tester);
      expect((await stored(app, 'item-bench'))['progression'], 'top_set');
    });

    testWidgets('on sale, an item saved with RPE keeps it for a free lifter; Pro offers it on every item',
        (tester) async {
      final app = await open(
          tester,
          [
            benchItem(),
            benchItem().copyWith(id: 'item-rpe', exerciseId: 'seed-back-squat', orderInRoutine: 1,
                progression: () => ProgressionRule.rpe),
          ],
          proOnSale: true);
      await tapInCard(tester, 'Back Squat', RegExp(r'^Progression for'));
      expect(find.text('RPE'), findsOneWidget, reason: 'kept where it was chosen');
      await tester.tap(find.text('Done'));
      await tester.pumpAndSettle();

      app.billing.grantLifetime();
      await app.pro.refresh();
      await tester.pumpAndSettle();
      await tapInCard(tester, bench, RegExp(r'^Progression for'));
      expect(find.text('RPE'), findsOneWidget, reason: 'with Pro');
    });

    testWidgets("Auto says what the level picks: a Beginner's barbell lift is linear", (tester) async {
      await open(tester, [benchItem()], prefs: {'training.level': 'beginner', 'training.flag.builderAdvanced': true});
      await tapInCard(tester, bench, RegExp(r'^Progression for'));
      expect(find.text("Your level's choice: Linear. Adds weight each workout you get every rep."), findsOneWidget);
    });

    testWidgets(
        "a Beginner's rule of its own shows read-only, links to Advanced targets, and saves unchanged; "
        "the level's own rule and a hidden target RPE show nothing and save unchanged", (tester) async {
      final semantics = tester.ensureSemantics();
      final app = await open(
        tester,
        [
          benchItem().copyWith(progression: () => ProgressionRule.rpe, targetRpe: () => 8),
          RoutineExercise(
            id: 'item-curl',
            routineId: routineId,
            exerciseId: 'seed-bicep-curl',
            targetSets: 2,
            targetReps: 10,
            targetRepsMax: 15,
            targetWeight: 5,
            orderInRoutine: 1,
            targetRpe: 7.5,
            // A dumbbell lift: what a Beginner's level picks anyway.
            progression: ProgressionRule.doubleProgression,
          ),
        ],
        prefs: {'training.level': 'beginner'},
      );
      expect(find.textContaining('Progression:'), findsNothing, reason: 'no picker without builderAdvanced');
      expect(find.descendant(of: builderCard(bench), matching: find.text('Rule: RPE @ 8')), findsOneWidget);
      expect(find.descendant(of: builderCard(curl), matching: find.textContaining('Rule:')), findsNothing);
      await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
      await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));

      await tapInCard(tester, bench, 'Rule for $bench: RPE, target RPE 8. About this rule');
      expect(find.text('RPE: Moves the weight by how hard your hardest set felt. It aims for RPE 8.'), findsOneWidget);
      expect(find.text('It stays as it is when you save.'), findsOneWidget);
      await tester.tap(find.text('Change in Training settings'));
      await tester.pumpAndSettle();
      expect(find.byType(TrainingSettingsScreen), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byType(RoutineBuilderScreen), findsOneWidget, reason: 'the builder stays open underneath');

      // An edit elsewhere, then save: the hidden values come back as they were.
      await setReps(tester, bench, '6');
      await save(tester);
      final b = await stored(app, 'item-bench');
      expect((b['progression'], b['target_rpe'], b['target_reps']), ('rpe', 8.0, 6));
      final c = await stored(app, 'item-curl');
      expect((c['progression'], c['target_rpe'], c['target_reps_max']), ('double', 7.5, 15));
      semantics.dispose();
    });

    // The merge of main into p5b, review fixes: progression moves neither
    // an item with a set plan (P8's 5/3/1) nor one planned by time, so the
    // card says so instead of offering a rule that would never suggest.
    testWidgets('an item with a set plan, or planned by time, says why it has no rule; the others keep the row',
        (tester) async {
      final semantics = tester.ensureSemantics();
      final app = await open(tester, [
        benchItem().copyWith(
            progression: () => ProgressionRule.linear,
            setPlan: () => SetPlan(const [
                  PlannedSet(reps: 5, percent: 65),
                  PlannedSet(reps: 5, percent: 75),
                  PlannedSet(reps: 5, percent: 85, amrap: true),
                ]),
            trainingMaxKg: () => 100),
        const RoutineExercise(
          id: 'item-crunch',
          routineId: routineId,
          exerciseId: 'seed-cable-crunch',
          targetSets: 3,
          targetReps: 0,
          targetWeight: 0,
          orderInRoutine: 1,
          targetDurationSeconds: 45,
        ),
        const RoutineExercise(
          id: 'item-curl',
          routineId: routineId,
          exerciseId: 'seed-bicep-curl',
          targetSets: 2,
          targetReps: 10,
          targetWeight: 5,
          orderInRoutine: 2,
        ),
      ]);
      const crunch = 'Cable Crunch';
      expect(find.descendant(of: builderCard(bench), matching: find.text('Progression: follows its set plan')),
          findsOneWidget);
      expect(find.bySemanticsLabel('Progression for $bench: follows its set plan'), findsOneWidget);
      expect(inCard(bench, RegExp(r'^Progression for .*, change$')), findsNothing, reason: 'nothing to pick');
      expect(find.descendant(of: builderCard(crunch), matching: find.text('Progression: none for timed sets yet')),
          findsOneWidget);
      expect(inCard(curl, 'Progression for $curl: Auto, change'), findsOneWidget);
      await save(tester);
      final b = await stored(app, 'item-bench');
      expect((b['progression'], b['training_max_kg']), ('linear', 100.0), reason: 'kept as stored');
      expect(b['set_plan'], isNotNull);
      semantics.dispose();
    });
  });
}
