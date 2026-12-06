// The workout's focus view (workout-ui, Dec 2026): it opens on the
// exercise to do, one at a time; ‹ goes to the overview, every exercise
// as a row, and a row (or Continue) opens one. The ⋯ menu switches to
// every card at once. Every other workout test keeps the list view
// (test/flutter_test_config).
import 'package:flutter/gestures.dart' show kLongPressTimeout;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/models/routine_exercise.dart';
import 'package:workout_tracker/state/settings_controller.dart';
import 'package:workout_tracker/widgets/session/exercise_card.dart';
import 'package:workout_tracker/widgets/session/workout_overview.dart';

import '../support/fonts.dart';
import '../support/harness.dart';

const _items = [
  RoutineExercise(
    id: 'item-squat',
    routineId: 'routine-legs',
    exerciseId: 'seed-back-squat',
    targetSets: 1,
    targetReps: 5,
    targetWeight: 100,
    orderInRoutine: 0,
    restSeconds: 0,
  ),
  RoutineExercise(
    id: 'item-bench',
    routineId: 'routine-legs',
    exerciseId: 'seed-bench-press',
    targetSets: 2,
    targetReps: 8,
    targetWeight: 60,
    orderInRoutine: 1,
    restSeconds: 0,
  ),
];

List<String> _shown(WidgetTester tester) => [
      for (final c in tester.widgetList<SessionExerciseCard>(find.byType(SessionExerciseCard, skipOffstage: false)))
        c.item.exercise.name,
    ];

const _back = ValueKey('workout-back-to-overview');
const _menu = ValueKey('workout-menu');

void main() {
  setUpAll(loadAppFonts);

  Future<SessionHarness> start(WidgetTester tester) => pumpSession(tester,
      items: _items, prefs: {SettingsController.workoutViewKey: WorkoutView.focus.name});

  testWidgets('opens on the first exercise; ‹ shows the overview, a row opens another', (tester) async {
    final s = await start(tester);
    expect(_shown(tester), ['Back Squat']);
    expect(find.byType(WorkoutOverview), findsNothing);

    await tester.tap(find.byKey(_back));
    await tester.pumpAndSettle();
    expect(_shown(tester), isEmpty, reason: 'the overview has rows, not set tables');
    expect(find.byKey(WorkoutOverview.rowKey(0)), findsOneWidget);
    expect(find.byKey(WorkoutOverview.rowKey(1)), findsOneWidget);
    expect(find.text('Continue: Back Squat'), findsOneWidget);

    await tester.tap(find.byKey(WorkoutOverview.rowKey(1)));
    await tester.pumpAndSettle();
    expect(_shown(tester), ['Barbell Bench Press']);
    expect(s.controller.focusedExercise!.exercise.name, 'Barbell Bench Press');
  });

  testWidgets('Back on an exercise goes to the overview, Continue goes back in', (tester) async {
    await start(tester);
    final back = tester.state<NavigatorState>(find.byType(Navigator).first);
    await back.maybePop();
    await tester.pumpAndSettle();
    expect(find.byType(WorkoutOverview), findsOneWidget);

    await tester.tap(find.byKey(OverviewContinueButton.continueKey));
    await tester.pumpAndSettle();
    expect(_shown(tester), ['Back Squat']);
  });

  testWidgets("logging an exercise's last set moves the view to the next", (tester) async {
    await start(tester);
    expect(_shown(tester), ['Back Squat']);
    await tester.tap(find.bySemanticsLabel('Mark set 1 done').first);
    await tester.pumpAndSettle();
    expect(_shown(tester), ['Barbell Bench Press']);
  });

  testWidgets('the ⋯ menu switches to every exercise and back, and it is remembered', (tester) async {
    final s = await start(tester);
    await tester.tap(find.byKey(_menu));
    await tester.pumpAndSettle();
    await tester.tap(find.descendant(of: find.byType(BottomSheet), matching: find.text('Show all exercises')));
    await tester.pumpAndSettle();
    expect(_shown(tester), ['Back Squat', 'Barbell Bench Press']);
    expect(find.byKey(_back), findsNothing);
    expect(s.app.settings.workoutView, WorkoutView.list);

    await tester.tap(find.byKey(_menu));
    await tester.pumpAndSettle();
    await tester.tap(find.descendant(of: find.byType(BottomSheet), matching: find.text('Show one exercise at a time')));
    await tester.pumpAndSettle();
    expect(_shown(tester), ['Back Squat']);
    expect(s.app.settings.workoutView, WorkoutView.focus);
  });

  testWidgets('a swipe from the edge goes back to the overview; a short one springs back', (tester) async {
    await start(tester);
    final edge = find.byKey(const ValueKey('workout-edge-swipe'));
    await tester.timedDrag(edge, const Offset(40, 0), const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
    expect(_shown(tester), ['Back Squat'], reason: 'too short and too slow: it springs back');

    await tester.fling(edge, const Offset(300, 0), 1500);
    await tester.pumpAndSettle();
    expect(find.byType(WorkoutOverview), findsOneWidget);
  });

  testWidgets('a held overview row drags into a new order', (tester) async {
    final s = await start(tester);
    await tester.tap(find.byKey(_back));
    await tester.pumpAndSettle();

    final gesture = await tester.startGesture(tester.getCenter(find.byKey(WorkoutOverview.rowKey(1))));
    await tester.pump(kLongPressTimeout + const Duration(milliseconds: 50));
    await tester.pump();
    for (var i = 0; i < 10; i++) {
      await gesture.moveBy(const Offset(0, -20));
      await tester.pump(const Duration(milliseconds: 16));
    }
    await gesture.up();
    await tester.pumpAndSettle();

    expect([for (final e in s.controller.exercises) e.exercise.name], ['Barbell Bench Press', 'Back Squat']);
    expect(find.byType(WorkoutOverview), findsOneWidget, reason: 'it stays on the overview');
  });
}
