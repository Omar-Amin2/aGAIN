import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/models/routine.dart';
import 'package:workout_tracker/models/routine_exercise.dart';
import 'package:workout_tracker/screens/main_shell.dart';
import 'package:workout_tracker/screens/routine_builder_screen.dart';
import 'package:workout_tracker/widgets/rest_plan_strip.dart';

import '../support/builder.dart';
import '../support/fonts.dart';
import '../support/harness.dart';

/// The routine builder's rest (roadmap §3.8 with hevy-reference H9 and
/// H16): the card's rest row and the per-set sheet it opens, the routine's
/// own rest under the list with Apply to all, and a Beginner's single
/// "Rest between sets". Every bullet of §3.17's builder list, plus "→ Next"
/// and its reset.
void main() {
  setUpAll(loadAppFonts);

  const routineId = 'routine-push';
  const bench = 'Barbell Bench Press';
  const press = 'Overhead Press';
  const pushdown = 'Tricep Pushdown';

  RoutineExercise item(
    String exerciseId, {
    int order = 0,
    int sets = 3,
    int rest = 90,
    List<int?> overrides = const [],
    int? next,
  }) =>
      RoutineExercise(
        id: 'item-$exerciseId',
        routineId: routineId,
        exerciseId: exerciseId,
        targetSets: sets,
        targetReps: 8,
        targetWeight: 60,
        orderInRoutine: order,
        restSeconds: rest,
        setRestOverrides: overrides,
        nextRestSeconds: next,
      );

  /// Push saved with [items] and open in the builder.
  Future<AppHarness> open(WidgetTester tester, List<RoutineExercise> items,
      {Map<String, Object> prefs = const {}}) async {
    // Tall enough that the cards and the routine's rest are all built.
    final app = await pumpApp(tester, prefs: prefs, size: const Size(390, 2400));
    await app.routines.save(Routine(id: routineId, name: 'Push', createdAt: DateTime(2026)), items);
    unawaited(openRoutineBuilder(tester.element(find.byType(MainShell)), routine: app.routines.find(routineId)));
    await tester.pumpAndSettle();
    expect(find.byType(RoutineBuilderScreen), findsOneWidget);
    return app;
  }

  /// The stored items, by id.
  Future<Map<String, Map<String, Object?>>> rows(AppHarness app) async => {
        for (final r in await app.db.db.query('routine_exercises')) r['id'] as String: r,
      };

  Future<void> save(WidgetTester tester) async {
    await tester.tap(find.text('Save changes'));
    await tester.pumpAndSettle();
    expect(find.byType(RoutineBuilderScreen), findsNothing, reason: 'saved and closed');
  }

  List<String> boxNames(WidgetTester tester) => [for (final b in restBoxes(tester)) b.label];
  List<int> boxValues(WidgetTester tester) => [for (final b in restBoxes(tester)) b.seconds];
  List<RestBoxStyle> boxStyles(WidgetTester tester) => [for (final b in restBoxes(tester)) b.style];

  /// Taps the box named [name] ("after 3", "Next") in the open sheet.
  Future<void> tapBox(WidgetTester tester, String name) async {
    await tester.tap(find.byWidgetPredicate((w) => w is RestBox && w.label == name));
    await tester.pumpAndSettle();
  }

  /// In the open picker, the quick pick [label].
  Future<void> pick(WidgetTester tester, String label) async {
    await tester.tap(find.widgetWithText(ChoiceChip, label).last);
    await tester.pumpAndSettle();
  }

  testWidgets('Sets 3 → 5 gives 4 boxes plus Next, and the boxes follow the sets', (tester) async {
    await open(tester, [item('seed-bench-press')]);
    expect(find.text('Rest 1:30'), findsOneWidget, reason: 'the rest row (H9)');
    await openRestSheet(tester, bench);
    expect(boxNames(tester), ['after 1', 'after 2', 'Next']);
    await closeRestSheet(tester);

    await addSet(tester, bench, times: 2);
    await openRestSheet(tester, bench);
    expect(boxNames(tester), ['after 1', 'after 2', 'after 3', 'after 4', 'Next']);
    await closeRestSheet(tester);

    // One set: the box is the rest after every set (and any extra).
    for (final n in [5, 4, 3, 2]) {
      await chooseSetType(tester, bench, 'Set $n', 'Remove set');
    }
    await openRestSheet(tester, bench);
    expect(boxNames(tester), ['Every set', 'Next']);
    expect(restBoxLabels(tester).first, 'Rest after every set, 1 minute 30 seconds, the default');
  });

  testWidgets('editing set 1 updates every ghost box, and not a box with its own value',
      (tester) async {
    await open(tester, [item('seed-bench-press', sets: 4, overrides: [null, null, 180])]);
    await openRestSheet(tester, bench);
    expect(boxValues(tester), [90, 90, 180, 90]);
    expect(boxStyles(tester),
        [RestBoxStyle.standard, RestBoxStyle.ghost, RestBoxStyle.custom, RestBoxStyle.ghost]);

    await tapBox(tester, 'after 1');
    expect(find.text('Rest after each set'), findsOneWidget);
    expect(find.textContaining('Same as set 1'), findsNothing, reason: 'box 1 is the default');
    await pick(tester, '2:00');
    expect(boxValues(tester), [120, 120, 180, 120], reason: 'the ghosts follow at once');
    expect(boxStyles(tester),
        [RestBoxStyle.standard, RestBoxStyle.ghost, RestBoxStyle.custom, RestBoxStyle.ghost]);

    // The sheet's own stepper is box 1 too.
    await tester.tap(find.byTooltip('Longer rest for $bench'));
    await tester.pump();
    expect(boxValues(tester), [135, 135, 180, 135]);
    await closeRestSheet(tester);
    expect(find.text('Rest 2:15 · 1 custom'), findsOneWidget);
  });

  testWidgets('editing set 3 marks only that box custom, even at box 1\'s value, and "Same as '
      'set 1" takes it back', (tester) async {
    final app = await open(tester, [item('seed-bench-press', sets: 4, rest: 120)]);
    await openRestSheet(tester, bench);
    await tapBox(tester, 'after 3');
    expect(find.text('Rest after set 3'), findsOneWidget);
    expect(find.text('Only after set 3 of $bench.'), findsOneWidget);
    expect(find.textContaining('Same as set 1'), findsNothing, reason: 'nothing to go back to yet');
    // Done with the stepper left at 2:00: the lifter chose it for set 3.
    await tester.tap(find.text('Done').last);
    await tester.pumpAndSettle();
    expect(boxStyles(tester),
        [RestBoxStyle.standard, RestBoxStyle.ghost, RestBoxStyle.custom, RestBoxStyle.ghost]);
    expect(restBoxLabels(tester)[2], 'Rest after set 3, 2 minutes, custom');
    expect(restBoxLabels(tester)[1], 'Rest after set 2, 2 minutes, same as set 1');

    // Box 1 moves; set 3 keeps its 2:00.
    await tapBox(tester, 'after 1');
    await pick(tester, '1:30');
    expect(boxValues(tester), [90, 90, 120, 90]);
    await closeRestSheet(tester);
    expect(find.text('Rest 1:30 · 1 custom'), findsOneWidget);
    await save(tester);
    expect((await rows(app))['item-seed-bench-press']!['set_rest_seconds'], '[null,null,120]');

    // Back to box 1's value.
    unawaited(openRoutineBuilder(tester.element(find.byType(MainShell)), routine: app.routines.find(routineId)));
    await tester.pumpAndSettle();
    await openRestSheet(tester, bench);
    await tapBox(tester, 'after 3');
    await tester.tap(find.text('Same as set 1 (1:30)'));
    await tester.pumpAndSettle();
    expect(boxStyles(tester)[2], RestBoxStyle.ghost);
    await closeRestSheet(tester);
    await save(tester);
    expect((await rows(app))['item-seed-bench-press']!['set_rest_seconds'], isNull);
  });

  testWidgets('4 → 2 → 4 sets brings the override back; saving at 2 drops it', (tester) async {
    final app = await open(tester, [item('seed-bench-press', sets: 4, overrides: [null, null, 180])]);
    expect(find.text('Rest 1:30 · 1 custom'), findsOneWidget);

    await chooseSetType(tester, bench, 'Set 4', 'Remove set');
    await chooseSetType(tester, bench, 'Set 3', 'Remove set');
    expect(find.text('Rest 1:30'), findsOneWidget, reason: 'set 3 is gone, and its rest with it');
    await openRestSheet(tester, bench);
    expect(boxNames(tester), ['after 1', 'Next']);
    await closeRestSheet(tester);

    await addSet(tester, bench, times: 2);
    expect(find.text('Rest 1:30 · 1 custom'), findsOneWidget, reason: 'kept until saved');
    await openRestSheet(tester, bench);
    expect(boxValues(tester), [90, 90, 180, 90]);
    expect(boxStyles(tester)[2], RestBoxStyle.custom);
    await closeRestSheet(tester);

    await chooseSetType(tester, bench, 'Set 4', 'Remove set');
    await chooseSetType(tester, bench, 'Set 3', 'Remove set');
    await save(tester);
    final saved = (await rows(app))['item-seed-bench-press']!;
    expect(saved['target_sets'], 2);
    expect(saved['set_rest_seconds'], isNull, reason: 'past the last set: dropped on save');
  });

  testWidgets('saving a 90/120/180 routine unchanged keeps every value', (tester) async {
    final app = await open(tester, [
      item('seed-bench-press', sets: 4, overrides: [null, 150, 180], next: 0),
      item('seed-overhead-press', order: 1, rest: 120, next: 240),
      item('seed-tricep-pushdown', order: 2, rest: 180),
    ]);
    final before = await rows(app);
    expect(find.text('Rest 1:30 · 2 custom'), findsOneWidget);
    expect(find.text('Rest 2:00'), findsOneWidget);
    expect(find.text('Rest 3:00'), findsOneWidget);
    // Opening a sheet and closing it changes nothing either.
    await openRestSheet(tester, pushdown);
    await closeRestSheet(tester);

    await save(tester);
    expect(await rows(app), before);
  });

  testWidgets('Apply to all sets the rest after each set and keeps every per-set value',
      (tester) async {
    final app = await open(tester, [
      item('seed-bench-press', sets: 4, rest: 120, overrides: [null, null, 180], next: 150),
      item('seed-overhead-press', order: 1),
    ]);
    // 2:00 and 1:30 tie: the routine's rest starts at Settings' (1:30).
    expect(find.text('Rest for new exercises'), findsOneWidget);
    expect(find.text('1:30'), findsOneWidget);
    await tester.tap(find.byTooltip('Shorter rest for new exercises'));
    await tester.pump();
    await tester.tap(find.byTooltip('Shorter rest for new exercises'));
    await tester.pump();
    expect(find.text('1:00'), findsOneWidget);

    await tester.tap(find.text('Apply to all'));
    await tester.pumpAndSettle();
    expect(find.text('Apply 1:00 to 2 exercises?'), findsOneWidget);
    expect(find.text('Custom per-set times are kept.'), findsOneWidget);
    await tester.tap(find.text('Apply'));
    await tester.pumpAndSettle();
    expect(find.text('Rest 1:00 · 1 custom'), findsOneWidget);
    expect(find.text('Rest 1:00'), findsOneWidget);
    await openRestSheet(tester, bench);
    expect(boxValues(tester), [60, 60, 180, 150]);
    expect(boxStyles(tester).last, RestBoxStyle.custom, reason: '→ Next keeps its own too');
    await closeRestSheet(tester);

    await save(tester);
    final saved = await rows(app);
    expect(saved['item-seed-bench-press'], containsPair('rest_seconds', 60));
    expect(saved['item-seed-bench-press'], containsPair('set_rest_seconds', '[null,null,180]'));
    expect(saved['item-seed-bench-press'], containsPair('next_rest_seconds', 150));
    expect(saved['item-seed-overhead-press'], containsPair('rest_seconds', 60));
  });

  testWidgets('a Beginner sees only the routine stepper and saves hidden overrides unchanged',
      (tester) async {
    final semantics = tester.ensureSemantics();
    final app = await open(tester, [
      item('seed-bench-press', sets: 4, rest: 120, overrides: [null, null, 180], next: 150),
      item('seed-overhead-press', order: 1),
      item('seed-tricep-pushdown', order: 2),
    ], prefs: {'training.level': 'beginner'});
    final before = await rows(app);

    expect(find.text('Rest between sets'), findsOneWidget);
    expect(find.text('1:30'), findsOneWidget, reason: 'the time most exercises share');
    expect(find.text('Rest for new exercises'), findsNothing);
    expect(find.text('Apply to all'), findsNothing);
    expect(find.textContaining(RegExp(r'^Rest \d')), findsNothing, reason: 'no rest rows on the cards');
    expect(find.bySemanticsLabel(RegExp(r', change$')), findsNothing);

    // Hidden is not deleted: the bench says it has its own, the others don't.
    expect(find.descendant(of: builderCard(bench), matching: find.text('Custom rest on this exercise')),
        findsOneWidget);
    expect(find.text('Custom rest on this exercise'), findsOneWidget);
    await tester.tap(find.bySemanticsLabel('Show the custom rest on $bench'));
    await tester.pumpAndSettle();
    expect(boxValues(tester), [120, 120, 180, 150]);
    expect(
      tester.getSemantics(find.bySemanticsLabel('Rest after set 3, 3 minutes, custom')),
      isSemantics(label: 'Rest after set 3, 3 minutes, custom', isButton: false, hasTapAction: false),
      reason: 'shown, not editable',
    );
    await tester.tap(find.byWidgetPredicate((w) => w is RestBox && w.label == 'after 3'));
    await tester.pumpAndSettle();
    expect(find.text('Rest after set 3'), findsNothing, reason: 'no picker');
    await tester.tap(find.text('Hide'));
    await tester.pumpAndSettle();
    expect(find.byType(RestBox), findsNothing);

    await save(tester);
    expect(await rows(app), before);
    semantics.dispose();
  });

  // The P4/P5 merge's review: an exercise with a rest of its own (the
  // press's 1:30 here, a starter program's 1:00 on the crunch) keeps it, as
  // its "Custom rest on this exercise" says; P4 moved it with the others.
  testWidgets('a Beginner\'s "Rest between sets" moves every exercise on the routine\'s rest, never '
      'a per-set value or an exercise\'s own rest', (tester) async {
    final app = await open(tester, [
      item('seed-bench-press', sets: 4, rest: 120, overrides: [null, null, 180], next: 150),
      item('seed-overhead-press', order: 1),
      item('seed-back-squat', order: 2, rest: 120),
    ], prefs: {'training.level': 'beginner'});
    // Two of three rest 2:00, so that is the routine's.
    expect(find.text('2:00'), findsOneWidget);
    expect(find.text('Custom rest on this exercise'), findsNWidgets(2),
        reason: 'the bench has per-set values, the press rests 1:30');
    expect(find.descendant(of: builderCard(press), matching: find.text('Custom rest on this exercise')),
        findsOneWidget);

    expect(find.text('After each set. 1 exercise keeps its own rest.'), findsOneWidget);

    for (var i = 0; i < 2; i++) {
      await tester.tap(find.byTooltip('Longer rest for this routine'));
      await tester.pump();
    }
    expect(find.text('2:30'), findsOneWidget);
    expect(find.text('Custom rest on this exercise'), findsNWidgets(2),
        reason: 'the bench still has its set 3 and → Next; the press keeps its 1:30');
    expect(find.descendant(of: builderCard(bench), matching: find.text('Custom rest on this exercise')),
        findsOneWidget);

    await save(tester);
    final saved = await rows(app);
    for (final id in ['item-seed-bench-press', 'item-seed-back-squat']) {
      expect(saved[id], containsPair('rest_seconds', 150), reason: id);
    }
    expect(saved['item-seed-overhead-press'], containsPair('rest_seconds', 90), reason: 'its own');
    expect(saved['item-seed-bench-press'], containsPair('set_rest_seconds', '[null,null,180]'));
    expect(saved['item-seed-bench-press'], containsPair('next_rest_seconds', 150));
  });

  testWidgets('→ Next: a value of its own, then back to Settings with "Use app setting"',
      (tester) async {
    final app = await open(tester, [item('seed-bench-press')]);
    await openRestSheet(tester, bench);
    expect(restBoxLabels(tester).last, 'Rest before the next exercise, 1 minute 30 seconds, from Settings');

    await tapBox(tester, 'Next');
    expect(find.text('Rest before the next exercise'), findsOneWidget);
    expect(find.textContaining('Use app setting'), findsNothing, reason: 'it already follows Settings');
    await pick(tester, '3:00');
    expect(boxValues(tester).last, 180);
    expect(boxStyles(tester).last, RestBoxStyle.custom);

    await tapBox(tester, 'Next');
    await tester.tap(find.text('Use app setting (Same as sets)'));
    await tester.pumpAndSettle();
    expect(boxValues(tester).last, 90);
    expect(boxStyles(tester).last, RestBoxStyle.ghost);
    await closeRestSheet(tester);
    await save(tester);
    expect((await rows(app))['item-seed-bench-press']!['next_rest_seconds'], isNull);
  });

  testWidgets('→ Next follows Settings\' "Before next exercise" while it has no value',
      (tester) async {
    final app = await open(tester, [item('seed-bench-press', next: 120)],
        prefs: {'training.restBeforeNextSeconds': 0});
    await openRestSheet(tester, bench);
    expect(boxValues(tester).last, 120);
    await tapBox(tester, 'Next');
    await tester.tap(find.text('Use app setting (Off)'));
    await tester.pumpAndSettle();
    expect(restBoxLabels(tester).last, 'Rest before the next exercise, off, from Settings');
    await closeRestSheet(tester);
    await save(tester);
    expect((await rows(app))['item-seed-bench-press']!['next_rest_seconds'], isNull);
  });

  testWidgets('closing the sheet puts the list back where it was', (tester) async {
    await open(tester, [
      for (var i = 0; i < 3; i++) item(['seed-bench-press', 'seed-overhead-press', 'seed-tricep-pushdown'][i], order: i),
    ]);
    tester.view.physicalSize = const Size(390, 844) * 3;
    await tester.pumpAndSettle();
    final list = tester.state<ScrollableState>(find
        .descendant(of: find.byKey(RoutineBuilderScreen.listKey), matching: find.byType(Scrollable))
        .first);
    await tester.ensureVisible(inCard(press, RegExp(r'^Rest .*, change$')));
    await tester.pumpAndSettle();
    final offset = list.position.pixels;
    expect(offset, greaterThan(0));
    await openRestSheet(tester, press);
    list.position.jumpTo(0);
    await closeRestSheet(tester);
    expect(list.position.pixels, offset);
  });
}
