// The builder shows sets, reps (and the range), weight, warm-ups and rest,
// but an item has more columns (target RPE, rule, superset, and schema v6's
// set plan, training max, time and distance) and its routine has a place
// and a program. Opening a routine and saving it must leave all of that as
// it was. (routine_builder_v6_roundtrip_test.dart adds a newer build's plan
// and a hold.)

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/models/experience_level.dart';
import 'package:workout_tracker/models/program.dart';
import 'package:workout_tracker/models/routine.dart';
import 'package:workout_tracker/models/routine_exercise.dart';
import 'package:workout_tracker/models/set_plan.dart';
import 'package:workout_tracker/screens/main_shell.dart';
import 'package:workout_tracker/screens/routine_builder_screen.dart';
import 'package:workout_tracker/widgets/glass.dart';

import '../support/builder.dart';
import '../support/fonts.dart';
import '../support/harness.dart';

const _routineId = 'routine-push';

/// Bench press with every optional column set. 41.25 kg shows as "41.3",
/// so saving the shown value would move it. The v6 columns (an AMRAP set
/// plan on a training max, a target time and distance: a valid row, if an
/// odd one) are the merge of main into p8's.
final _bench = RoutineExercise(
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
  setRestOverrides: const [null, 180, 120],
  // Off, which a falsy check would lose.
  nextRestSeconds: 0,
  supersetGroup: 0,
  setPlan: SetPlan(const [
    PlannedSet(reps: 8, percent: 60),
    PlannedSet(reps: 8, percent: 65),
    PlannedSet(reps: 8, percent: 70),
    PlannedSet(reps: 8, percent: 75, amrap: true),
  ]),
  trainingMaxKg: 70,
  targetDurationSeconds: 40,
  targetDistanceM: 20,
);

/// Overhead press with the optional columns at their defaults, but for
/// the superset it is in with the bench.
const _press = RoutineExercise(
  id: 'item-press',
  routineId: _routineId,
  exerciseId: 'seed-overhead-press',
  targetSets: 3,
  targetReps: 5,
  targetWeight: 40,
  orderInRoutine: 1,
  restSeconds: 90,
  supersetGroup: 0,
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
    expect(before['routine_exercises']!['item-bench'], containsPair('set_plan', contains('"amrap":true')));
    expect(before['routines']![_routineId],
        containsPair('position', 1), reason: 'second in the list');
    expect(find.text('41.3'), findsNWidgets(4), reason: 'the weight is rounded on screen, every set');
    final changes = await _changes(app);

    await _save(tester);
    expect(await _changes(app), greaterThan(changes), reason: 'the save wrote the rows');
    expect(await _rows(app), before);
  });

  testWidgets('editing sets, reps and weight keeps the columns the builder does not show',
      (tester) async {
    final app = await _openPush(tester);
    final before = await _rows(app);
    const bench = 'Barbell Bench Press';
    await chooseSetType(tester, bench, 'Set 4', 'Remove set');
    // A range (builderAdvanced): its bottom goes from 8 to 10.
    await tapInCard(tester, bench, 'Set 1 reps');
    expect(find.text('Rep range for all 3 sets'), findsOneWidget);
    final range = find.descendant(of: find.byType(AlertDialog), matching: find.byType(TextField));
    await tester.enterText(range.first, '10');
    await tester.tap(find.text('Set'));
    await tester.pumpAndSettle();
    await setWeight(tester, bench, '45');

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
    // The routine's own columns are as they were. Its sync version moved on:
    // the items are part of the routine's document (schema v7).
    Map<String, Object?> unstamped(Map<String, Object?> r) => {...r}..remove('updated_at');
    expect(after['routines']!.map((id, r) => MapEntry(id, unstamped(r))),
        before['routines']!.map((id, r) => MapEntry(id, unstamped(r))));
    expect(after['routines']![_routineId]!['updated_at'] as int,
        greaterThan(before['routines']![_routineId]!['updated_at'] as int));
  });

  testWidgets('reps typed past the top of a range make it a fixed target', (tester) async {
    // Without builderAdvanced the range shows read-only, and the cell asks
    // for the reps alone.
    final app = await _openPush(tester, prefs: {'training.level': 'beginner'});
    final before = await _rows(app);
    expect(find.text('8–12'), findsNWidgets(4), reason: 'hidden is not deleted');
    await setReps(tester, 'Barbell Bench Press', '15');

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

  testWidgets('warm-ups come and go through the set-type sheet, 0 to 10, and save only '
      'warmup_sets', (tester) async {
    final app = await _openPush(tester);
    final before = await _rows(app);
    const bench = 'Barbell Bench Press';
    const press = 'Overhead Press';

    expect(warmupRows(bench), 2, reason: 'loaded from the routine');
    expect(find.descendant(of: builderCard(bench), matching: find.text('40%')), findsOneWidget);
    expect(find.descendant(of: builderCard(bench), matching: find.text('80%')), findsOneWidget);
    expect(warmupRows(press), 0);

    // A set added, then made a warm-up: one more warm-up, the same sets.
    for (var i = 0; i < 8; i++) {
      await addSet(tester, bench);
      await chooseSetType(tester, bench, 'Set 5', 'Warm-up');
    }
    expect(warmupRows(bench), 10);
    // No more than 10, the column's CHECK.
    await addSet(tester, bench);
    await chooseSetType(tester, bench, 'Set 5', 'Warm-up');
    expect(find.text('At most 10 warm-up sets.'), findsOneWidget);
    expect(warmupRows(bench), 10);
    await chooseSetType(tester, bench, 'Set 5', 'Remove set');
    // A warm-up back to a working set, then that set taken out.
    await chooseSetType(tester, bench, 'Warm-up 1', 'Normal');
    expect(warmupRows(bench), 9);
    await chooseSetType(tester, bench, 'Set 5', 'Remove set');

    await addSet(tester, press);
    await chooseSetType(tester, press, 'Set 4', 'Warm-up');
    expect(warmupRows(press), 1);
    expect(find.descendant(of: builderCard(press), matching: find.text('60%')), findsOneWidget,
        reason: 'one warm-up');
    // The last working set can't become a warm-up or go.
    await chooseSetType(tester, press, 'Set 3', 'Remove set');
    await chooseSetType(tester, press, 'Set 2', 'Remove set');
    await chooseSetType(tester, press, 'Set 1', 'Warm-up');
    expect(find.text('Keep at least one working set.'), findsOneWidget);
    await chooseSetType(tester, press, 'Set 1', 'Remove set');
    expect(find.text('Keep at least one working set.'), findsOneWidget);
    await addSet(tester, press, times: 2);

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
    expect(find.text('90.9'), findsNWidgets(4));
    expect(find.text('88.2'), findsNWidgets(3));
    await setWeight(tester, 'Overhead Press', '95');

    await _save(tester);
    final after = await _rows(app);
    expect(after['routine_exercises']!['item-bench'], before['routine_exercises']!['item-bench']);
    expect(after['routine_exercises']!['item-press']!['target_weight'],
        closeTo(95 / 2.2046226218, 1e-9));
  });
}
