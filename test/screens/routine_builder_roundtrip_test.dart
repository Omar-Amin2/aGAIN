// The builder shows only sets, reps, weight, warm-ups and rest, but an item
// has more columns (rep range, target RPE, rule, per-set rest, rest before
// the next exercise) and its routine has a place and a program. Opening a
// routine and saving it must leave all of that as it was.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/models/experience_level.dart';
import 'package:workout_tracker/models/program.dart';
import 'package:workout_tracker/models/routine.dart';
import 'package:workout_tracker/models/routine_exercise.dart';
import 'package:workout_tracker/screens/main_shell.dart';
import 'package:workout_tracker/screens/routine_builder_screen.dart';
import 'package:workout_tracker/widgets/glass.dart';

import '../support/fonts.dart';
import '../support/harness.dart';

const _routineId = 'routine-push';

/// Bench press with every optional column set. 41.25 kg shows as "41.3",
/// so saving the shown value would move it.
const _bench = RoutineExercise(
  id: 'item-bench',
  routineId: _routineId,
  exerciseId: 'seed-bench-press',
  targetSets: 4,
  targetReps: 8,
  targetWeight: 41.25,
  orderInRoutine: 0,
  restSeconds: 150,
  targetRepsMax: 12,
  targetRpe: 8.5,
  progression: ProgressionRule.doubleProgression,
  warmupSets: 2,
  setRestOverrides: [null, 180, 120],
  // Off, which a falsy check would lose.
  nextRestSeconds: 0,
);

/// Overhead press with the optional columns at their defaults.
const _press = RoutineExercise(
  id: 'item-press',
  routineId: _routineId,
  exerciseId: 'seed-overhead-press',
  targetSets: 3,
  targetReps: 5,
  targetWeight: 40,
  orderInRoutine: 1,
  restSeconds: 90,
);

/// The app with a "Push" routine (bench, then press) that is day 1 of a
/// program and second in the list, open in the builder.
Future<AppHarness> _openPush(WidgetTester tester, {Map<String, Object> prefs = const {}}) async {
  // Tall enough that both cards are built.
  final app = await pumpApp(tester, prefs: prefs, size: const Size(390, 1300));
  await app.db.db.insert('programs',
      Program(id: 'program', templateId: 'b1', name: 'Starter', startedAt: DateTime(2026)).toMap());
  await app.routines.save(
    Routine(
        id: _routineId,
        name: 'Push',
        createdAt: DateTime(2026),
        programId: 'program',
        programDay: 1),
    [_bench, _press],
  );
  // Saved after Push, so it goes on top and Push moves to position 1.
  await app.routines
      .save(Routine(id: 'routine-legs', name: 'Legs', createdAt: DateTime(2026, 1, 2)), []);
  // As the Routines tab does: the routine as the store loaded it.
  unawaited(openRoutineBuilder(tester.element(find.byType(MainShell)),
      routine: app.routines.find(_routineId)));
  await tester.pumpAndSettle();
  expect(find.byType(RoutineBuilderScreen), findsOneWidget);
  return app;
}

/// The stored rows, keyed by table and then by id.
Future<Map<String, Map<String, Map<String, Object?>>>> _rows(AppHarness app) async => {
      for (final table in ['routines', 'routine_exercises'])
        table: {
          for (final r in await app.db.db.query(table)) r['id'] as String: r,
        },
    };

/// Rows changed since the connection opened: proof that a save wrote.
Future<int> _changes(AppHarness app) async =>
    (await app.db.db.rawQuery('SELECT total_changes() AS n')).single['n'] as int;

/// The Sets, Reps and Weight fields on [exercise]'s card.
Finder _fields(String exercise) => find.descendant(
    of: find.ancestor(of: find.text(exercise), matching: find.byType(GlassPanel)).first,
    matching: find.byType(TextFormField));

Future<void> _save(WidgetTester tester) async {
  await tester.tap(find.text('Save changes'));
  await tester.pumpAndSettle();
  expect(find.byType(RoutineBuilderScreen), findsNothing, reason: 'saved and closed');
}

void main() {
  // Real glyph widths: with the test font the cards' tag rows overflow.
  setUpAll(loadAppFonts);

  testWidgets('opening and saving a routine leaves every row exactly as it was', (tester) async {
    final app = await _openPush(tester);
    final before = await _rows(app);
    expect(before['routine_exercises']!['item-bench'], _bench.toMap(), reason: 'the fixture');
    expect(before['routines']![_routineId],
        containsPair('position', 1), reason: 'second in the list');
    expect(find.text('41.3'), findsOneWidget, reason: 'the weight is rounded on screen');
    final changes = await _changes(app);

    await _save(tester);
    expect(await _changes(app), greaterThan(changes), reason: 'the save wrote the rows');
    expect(await _rows(app), before);
  });

  testWidgets('editing sets, reps and weight keeps the columns the builder does not show',
      (tester) async {
    final app = await _openPush(tester);
    final before = await _rows(app);
    final bench = _fields('Barbell Bench Press');
    await tester.enterText(bench.at(0), '3');
    await tester.enterText(bench.at(1), '10');
    await tester.enterText(bench.at(2), '45');
    await tester.pump();

    await _save(tester);
    final after = await _rows(app);
    expect(after['routine_exercises']!['item-bench'], {
      ...before['routine_exercises']!['item-bench']!,
      'target_sets': 3,
      'target_reps': 10,
      'target_weight': 45.0,
      // The rest after set 3 is now the rest before the next exercise.
      'set_rest_seconds': '[null,180]',
    });
    expect(after['routine_exercises']!['item-press'], before['routine_exercises']!['item-press']);
    expect(after['routines'], before['routines']);
  });

  testWidgets('reps typed past the top of a range make it a fixed target', (tester) async {
    final app = await _openPush(tester);
    final before = await _rows(app);
    await tester.enterText(_fields('Barbell Bench Press').at(1), '15');
    await tester.pump();

    // Without this the CHECK (max ≥ reps) would refuse the save.
    await _save(tester);
    expect((await _rows(app))['routine_exercises']!['item-bench'], {
      ...before['routine_exercises']!['item-bench']!,
      'target_reps': 15,
      'target_reps_max': null,
    });
  });

  testWidgets('a removed exercise is deleted and the one kept keeps its id and columns',
      (tester) async {
    final app = await _openPush(tester);
    final before = await _rows(app);
    await tester.tap(find.descendant(
        of: find.ancestor(of: find.text('Barbell Bench Press'), matching: find.byType(GlassPanel))
            .first,
        matching: find.byTooltip('Remove')));
    await tester.pumpAndSettle();

    await _save(tester);
    expect((await _rows(app))['routine_exercises'], {
      'item-press': {...before['routine_exercises']!['item-press']!, 'order_in_routine': 0},
    });
  });

  testWidgets('the warm-up stepper runs 0 to 10 and saves only that column', (tester) async {
    final app = await _openPush(tester);
    final before = await _rows(app);
    Finder button(String action, String exercise) => find.ancestor(
        of: find.byTooltip('$action for $exercise'), matching: find.byType(IconButton));
    String count(String exercise) => tester
        .getSemantics(find.bySemanticsLabel('Warm-up sets for $exercise'))
        .getSemanticsData()
        .value;

    expect(count('Barbell Bench Press'), '2', reason: 'loaded from the routine');
    expect(find.text('40% · 80% of the working weight'), findsOneWidget);
    expect(count('Overhead Press'), '0');
    expect(tester.widget<IconButton>(button('Fewer warm-up sets', 'Overhead Press')).onPressed,
        isNull, reason: 'no fewer than 0');

    for (var i = 0; i < 9; i++) {
      await tester.tap(button('More warm-up sets', 'Barbell Bench Press'));
      await tester.pump();
    }
    expect(count('Barbell Bench Press'), '10');
    expect(tester.widget<IconButton>(button('More warm-up sets', 'Barbell Bench Press')).onPressed,
        isNull, reason: 'no more than 10, the column\'s CHECK');
    await tester.tap(button('Fewer warm-up sets', 'Barbell Bench Press'));
    await tester.tap(button('More warm-up sets', 'Overhead Press'));
    await tester.pump();
    expect(find.text('60% of the working weight'), findsOneWidget, reason: 'one warm-up');

    await _save(tester);
    final after = await _rows(app);
    expect(after['routine_exercises']!['item-bench'],
        {...before['routine_exercises']!['item-bench']!, 'warmup_sets': 9});
    expect(after['routine_exercises']!['item-press'],
        {...before['routine_exercises']!['item-press']!, 'warmup_sets': 1});
  });

  testWidgets('in pounds, a weight left alone keeps its exact kilograms', (tester) async {
    final app = await _openPush(tester, prefs: {'settings.unit': 'lb'});
    final before = await _rows(app);
    // 41.25 kg is 90.94 lb and 40 kg is 88.18 lb: both shown rounded.
    expect(find.text('90.9'), findsOneWidget);
    await tester.enterText(_fields('Overhead Press').at(2), '95');
    await tester.pump();

    await _save(tester);
    final after = await _rows(app);
    expect(after['routine_exercises']!['item-bench'], before['routine_exercises']!['item-bench']);
    expect(after['routine_exercises']!['item-press']!['target_weight'],
        closeTo(95 / 2.2046226218, 1e-9));
  });
}
