// The merge of main (P5b) into p8ui: one volume everywhere (logging.md
// §17.4). P8's volume rules count bodyweight work at the body weight of the
// workout's day, assisted work as that body weight less the help, and a
// weight logged per dumbbell twice. P8 wired them into Home, History and
// Trends; the workout's own running total (`ActiveSessionController
// .totalVolume`) and the summary's volume (`WorkoutSummary`) were P5b's
// files and counted reps × weight until this merge. Here one workout of
// each kind is logged through the app and every place shows the same
// number: the workout's header and its finish dialog, the summary, History's
// tile and week line, Home's week and Trends' total.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/models/body_measurement.dart';
import 'package:workout_tracker/models/routine.dart';
import 'package:workout_tracker/models/routine_exercise.dart';
import 'package:workout_tracker/screens/main_shell.dart';
import 'package:workout_tracker/screens/workout_summary_screen.dart';
import 'package:workout_tracker/widgets/common.dart';
import 'package:workout_tracker/widgets/session/set_dock.dart';
import 'package:workout_tracker/widgets/session_tile.dart';

import '../support/harness.dart';

/// One exercise of each way volume is counted, as the library stores it.
class _Case {
  const _Case(this.name, this.row, {required this.reps, required this.kg, required this.volume, required this.plain});

  final String name;
  final Map<String, Object?> row;
  final int reps;

  /// What the set logs: added weight, help, or per dumbbell.
  final double kg;

  /// What the set counts with a 70 kg weigh-in, by the rules.
  final int volume;

  /// What reps × weight alone made of it (before this merge, in the workout
  /// and on the summary).
  final int plain;

  String get id => row['id']! as String;
}

const _cases = [
  _Case(
    'bodyweight: pull-ups at 1.0 of the body weight plus a 5 kg belt',
    {
      'id': 'pullup', 'name': 'Pull-up', 'muscle_group': 'Back', 'equipment_type': 'Bodyweight',
      'is_custom': 1, 'tracking': 'bodyweight', 'bodyweight_factor': 1.0,
    },
    reps: 5,
    kg: 5,
    volume: 375, // (70 + 5) × 5
    plain: 25,
  ),
  _Case(
    'assisted: the body weight less 30 kg of help',
    {
      'id': 'assisted', 'name': 'Assisted Pull-up', 'muscle_group': 'Back', 'equipment_type': 'Machine',
      'is_custom': 1, 'tracking': 'assisted', 'bodyweight_factor': 1.0,
    },
    reps: 5,
    kg: 30,
    volume: 200, // (70 − 30) × 5
    plain: 150,
  ),
  _Case(
    'per dumbbell: 15 kg in each hand counts twice',
    {
      'id': 'dbpress', 'name': 'Dumbbell Press', 'muscle_group': 'Chest', 'equipment_type': 'Dumbbell',
      'is_custom': 1, 'tracking': 'weightReps', 'load_count': 2,
    },
    reps: 10,
    kg: 15,
    volume: 300, // 15 × 10 × 2
    plain: 150,
  ),
];

final _routine = Routine(id: 'r-volume', name: 'Volume day', createdAt: DateTime(2026));

RoutineExercise _item(_Case c) => RoutineExercise(
      id: 'item-${c.id}',
      routineId: _routine.id,
      exerciseId: c.id,
      targetSets: 1,
      targetReps: c.reps,
      targetWeight: c.kg,
      orderInRoutine: 0,
      restSeconds: 60,
    );

String _homeOrTrendsValue(WidgetTester tester) => tester
    .widget<StatTile>(find.ancestor(of: find.text('kg lifted'), matching: find.byType(StatTile)).first)
    .value;

Future<void> _goTo(WidgetTester tester, AppTab tab) async {
  MainShell.goTo(
      tester.element(find.descendant(of: find.byType(MainShell), matching: find.byType(Scaffold)).first), tab);
  await tester.pumpAndSettle();
}

void main() {
  for (final c in _cases) {
    testWidgets('${c.name}: the workout, its summary, History, Home and Trends show the same volume',
        (tester) async {
      final s = await pumpSession(
        tester,
        routine: _routine,
        items: [_item(c)],
        // No suggestion moves the logged weight: an Intermediate's own
        // routine before the question is answered.
        prefs: {'training.level': 'intermediate'},
        seed: (db) => db.insert('exercises', c.row),
        beforeStart: (app) => app.body.add(
            kind: MeasurementKind.weight,
            value: 70,
            measuredAt: DateTime.now().subtract(const Duration(days: 2))),
      );
      expect(find.text('1 set, ${c.volume} kg'), findsNothing, reason: 'nothing logged yet');
      await tester.tap(find.byType(LogSetButton));
      await tester.pumpAndSettle();
      expect(s.controller.exercises.single.sets.single.actualWeight, c.kg);
      expect(s.controller.totalVolume, c.volume);
      expect(find.text('1 set, ${c.volume} kg'), findsOneWidget, reason: "the workout's header");
      expect(find.text('1 set, ${c.plain} kg'), findsNothing, reason: 'reps × weight alone');
      s.rest.skip();
      await tester.pump();

      await tester.tap(find.text('Finish').first);
      await tester.pumpAndSettle();
      expect(find.text('1 set, ${c.volume} kg lifted in total.'), findsOneWidget, reason: 'the finish dialog');
      await tester.tap(find.text('Finish').last);
      await tester.pumpAndSettle();

      expect(find.byType(WorkoutSummaryScreen), findsOneWidget);
      expect(find.descendant(of: find.byType(WorkoutSummaryScreen), matching: find.text('${c.volume}')),
          findsOneWidget, reason: "the summary's Volume (kg)");
      await leaveSummary(tester);

      expect(_homeOrTrendsValue(tester), '${c.volume}', reason: "Home's week");
      await _goTo(tester, AppTab.history);
      expect(find.descendant(of: find.byType(SessionTile), matching: find.text('${c.volume} kg')), findsOneWidget,
          reason: "History's tile");
      expect(find.textContaining('1 workout · ${c.volume} kg'), findsOneWidget, reason: "History's week line");
      await _goTo(tester, AppTab.trends);
      expect(_homeOrTrendsValue(tester), '${c.volume}', reason: "Trends' total");
    });
  }

  testWidgets("a weigh-in logged mid-workout moves the workout's total as it moves History's", (tester) async {
    final c = _cases.first;
    final s = await pumpSession(
      tester,
      routine: _routine,
      items: [_item(c)],
      prefs: {'training.level': 'intermediate'},
      seed: (db) => db.insert('exercises', c.row),
      beforeStart: (app) => app.body.add(
          kind: MeasurementKind.weight, value: 70, measuredAt: DateTime.now().subtract(const Duration(days: 2))),
    );
    await tester.tap(find.byType(LogSetButton));
    await tester.pumpAndSettle();
    s.rest.skip();
    await tester.pump();
    expect(find.text('1 set, 375 kg'), findsOneWidget);

    await s.app.body.add(kind: MeasurementKind.weight, value: 80, measuredAt: DateTime.now());
    await tester.pumpAndSettle();
    expect(find.text('1 set, 425 kg'), findsOneWidget, reason: '(80 + 5) × 5, worked out when read');
  });
}
