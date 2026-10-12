// The builder round trip (routine_builder_roundtrip_test.dart) for the
// columns items gained later: the superset group (v5) and schema v6's set
// plan, training max and timed targets. The builder shows none of them, and
// since v6 `RoutineRepository.save` writes every column from the model, so
// a builder path that made a new item instead of copying the one it opened
// would erase a 5/3/1 plan. Written by P8 while p4 rebuilt the builder's
// cards; the merge of main into p8 drives P4's rebuilt card (H16) here and
// also folds these fields into the P4 test's fixture (docs/plan/decisions.md,
// "Merge: main into p8").

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/models/routine.dart';
import 'package:workout_tracker/models/routine_exercise.dart';
import 'package:workout_tracker/models/set_plan.dart';
import 'package:workout_tracker/screens/main_shell.dart';
import 'package:workout_tracker/screens/routine_builder_screen.dart';

import '../support/builder.dart';
import '../support/fonts.dart';
import '../support/harness.dart';

const _routineId = 'routine-531';

/// Week 1 of 5/3/1 on a 100 kg training max, with a target time on it too
/// (a valid row, if an odd one), in a superset with the press.
final _squat = RoutineExercise(
  id: 'item-squat',
  routineId: _routineId,
  exerciseId: 'seed-back-squat',
  targetSets: 3,
  targetReps: 5,
  targetWeight: 65,
  orderInRoutine: 0,
  restSeconds: 180,
  supersetGroup: 0,
  setPlan: SetPlan(const [
    PlannedSet(reps: 5, percent: 65),
    PlannedSet(reps: 5, percent: 75),
    PlannedSet(reps: 5, percent: 85, amrap: true),
  ]),
  trainingMaxKg: 100,
  targetDurationSeconds: 40,
  targetDistanceM: 20,
);

const _press = RoutineExercise(
  id: 'item-press',
  routineId: _routineId,
  exerciseId: 'seed-overhead-press',
  targetSets: 3,
  targetReps: 5,
  targetWeight: 40,
  orderInRoutine: 1,
  restSeconds: 180,
  supersetGroup: 0,
);

/// A plan from a newer build: a key this build doesn't know.
const _newerPlan = '[{"reps":3,"pct":90,"amrap":true,"tempo":"31X1"}]';

/// A hold as a newer build (or a restored backup) plans it: no reps, 45 s,
/// on a custom exercise tracked by time. The builder can't show a time
/// until `TimedSets` is on, so it must keep it.
const _plank = RoutineExercise(
  id: 'item-plank',
  routineId: _routineId,
  exerciseId: 'custom-plank',
  targetSets: 3,
  targetReps: 0,
  targetWeight: 0,
  orderInRoutine: 2,
  restSeconds: 60,
  targetDurationSeconds: 45,
);

Future<AppHarness> _open(WidgetTester tester) async {
  final app = await pumpApp(tester, size: const Size(390, 1900));
  await app.db.db.insert('exercises', {
    'id': 'custom-plank', 'name': 'Plank Hold', 'muscle_group': 'Core',
    'equipment_type': 'Bodyweight', 'is_custom': 1, 'tracking': 'duration',
  });
  await app.library.load();
  await app.routines.save(Routine(id: _routineId, name: '5/3/1 Lower', createdAt: DateTime(2026)),
      [_squat, _press, _plank]);
  await app.db.db.update('routine_exercises', {'set_plan': _newerPlan},
      where: 'id = ?', whereArgs: ['item-press']);
  await app.routines.load();
  unawaited(openRoutineBuilder(tester.element(find.byType(MainShell)),
      routine: app.routines.find(_routineId)));
  await tester.pumpAndSettle();
  expect(find.byType(RoutineBuilderScreen), findsOneWidget);
  return app;
}

Future<Map<String, Map<String, Object?>>> _items(AppHarness app) async => {
      for (final r in await app.db.db.query('routine_exercises')) r['id'] as String: r,
    };

Future<void> _save(WidgetTester tester) async {
  await tester.tap(find.text('Save changes'));
  await tester.pumpAndSettle();
  expect(find.byType(RoutineBuilderScreen), findsNothing, reason: 'saved and closed');
}

void main() {
  setUpAll(loadAppFonts);

  testWidgets('opening and saving keeps the set plan, training max, timed targets and superset',
      (tester) async {
    final app = await _open(tester);
    final before = await _items(app);
    expect(before['item-squat'], _squat.toMap(), reason: 'the fixture');
    expect(before['item-plank'], _plank.toMap());
    expect(before['item-squat']!['set_plan'],
        '[{"reps":5,"pct":65},{"reps":5,"pct":75},{"reps":5,"pct":85,"amrap":true}]');
    expect(before['item-press']!['set_plan'], _newerPlan);

    await _save(tester);
    expect(await _items(app), before);
  });

  testWidgets("p8d: a set plan's cells edit their own set; the rest of the row stays", (tester) async {
    final app = await _open(tester);
    final before = await _items(app);
    // A plan's REPS and KG cells are each set's own (P8): set 1's reps, and
    // its share of the 100 kg training max.
    final card = builderCard('Back Squat');
    expect(find.descendant(of: card, matching: find.text('Training max 100 kg')), findsOneWidget);
    expect(find.descendant(of: card, matching: find.text('85%')), findsOneWidget);
    expect(find.descendant(of: card, matching: find.text('5+')), findsOneWidget, reason: 'the AMRAP set');
    await setReps(tester, 'Back Squat', '3');
    await setWeight(tester, 'Back Squat', '70');
    expect(find.descendant(of: card, matching: find.text('70')), findsOneWidget, reason: '70% of 100 kg, set 1 only');
    expect(find.descendant(of: card, matching: find.text('75')), findsOneWidget);

    await _save(tester);
    final after = await _items(app);
    expect(after['item-squat'], {
      ...before['item-squat']!,
      'target_reps': 3,
      'set_plan': '[{"reps":3,"pct":70},{"reps":5,"pct":75},{"reps":5,"pct":85,"amrap":true}]',
    });
    expect(after['item-press'], before['item-press'], reason: "the newer build's plan too");
    expect(after['item-plank'], before['item-plank'], reason: 'the hold too');
  });

  testWidgets("a hold's time survives an edit of its weight and sets: no reps is still valid",
      (tester) async {
    final app = await _open(tester);
    final before = await _items(app);
    // p8b: a hold's card has +KG and TIME, no REPS.
    await tapInCard(tester, 'Plank Hold', 'Set 1 added weight');
    await enterNumber(tester, '10');
    await addSet(tester, 'Plank Hold');

    await _save(tester);
    expect((await _items(app))['item-plank'], {
      ...before['item-plank']!,
      'target_sets': 4,
      'target_weight': 10.0,
    }, reason: 'reps 0 with its 45 s meets the metric CHECK');
  });

  testWidgets("p8b: a hold's card plans its time, typed as 1:30", (tester) async {
    final app = await _open(tester);
    final before = await _items(app);
    final card = builderCard('Plank Hold');
    expect(find.descendant(of: card, matching: find.text('TIME')), findsOneWidget);
    expect(find.descendant(of: card, matching: find.text('REPS')), findsNothing);
    expect(find.descendant(of: card, matching: find.text('0:45')), findsNWidgets(3), reason: 'every working set');
    await tapInCard(tester, 'Plank Hold', 'Set 2 time');
    await enterNumber(tester, '1:30');
    expect(find.descendant(of: card, matching: find.text('1:30')), findsNWidgets(3));

    await _save(tester);
    expect((await _items(app))['item-plank'], {...before['item-plank']!, 'target_duration_seconds': 90});
  });
}
