// The P1 round trip (routine_builder_roundtrip_test.dart) for the columns
// items gained later: the superset group (v5) and schema v6's set plan,
// training max and timed targets. The builder shows none of them, and since
// v6 `RoutineRepository.save` writes every column from the model, so a
// builder path that made a new item instead of copying the one it opened
// would erase a 5/3/1 plan. Kept apart from the P1 test while p4 rebuilds
// the builder's cards; the merge folds these fields into its fixture
// (docs/plan/decisions.md, P8 data, review fixes).

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/models/routine.dart';
import 'package:workout_tracker/models/routine_exercise.dart';
import 'package:workout_tracker/models/set_plan.dart';
import 'package:workout_tracker/screens/main_shell.dart';
import 'package:workout_tracker/screens/routine_builder_screen.dart';
import 'package:workout_tracker/widgets/glass.dart';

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

Future<AppHarness> _open(WidgetTester tester) async {
  final app = await pumpApp(tester, size: const Size(390, 1300));
  await app.routines.save(
      Routine(id: _routineId, name: '5/3/1 Lower', createdAt: DateTime(2026)), [_squat, _press]);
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
    expect(before['item-squat']!['set_plan'],
        '[{"reps":5,"pct":65},{"reps":5,"pct":75},{"reps":5,"pct":85,"amrap":true}]');
    expect(before['item-press']!['set_plan'], _newerPlan);

    await _save(tester);
    expect(await _items(app), before);
  });

  testWidgets('editing reps and weight changes only those columns', (tester) async {
    final app = await _open(tester);
    final before = await _items(app);
    final squat = find.descendant(
        of: find.ancestor(of: find.text('Back Squat'), matching: find.byType(GlassPanel)).first,
        matching: find.byType(TextFormField));
    await tester.enterText(squat.at(1), '3');
    await tester.enterText(squat.at(2), '70');
    await tester.pump();

    await _save(tester);
    final after = await _items(app);
    expect(after['item-squat'],
        {...before['item-squat']!, 'target_reps': 3, 'target_weight': 70.0});
    expect(after['item-press'], before['item-press'], reason: "the newer build's plan too");
  });
}
