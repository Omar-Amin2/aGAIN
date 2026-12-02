// The workout's focus view (tester feedback, 17 Nov): one exercise at a
// time, a strip to step between them, the header's button to see them all.
// Every other workout test keeps the list view (test/flutter_test_config).
import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/models/routine_exercise.dart';
import 'package:workout_tracker/screens/active_session_screen.dart';
import 'package:workout_tracker/state/settings_controller.dart';
import 'package:workout_tracker/widgets/session/exercise_card.dart';
import 'package:workout_tracker/widgets/session/focus_strip.dart';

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

void main() {
  setUpAll(loadAppFonts);

  Future<SessionHarness> start(WidgetTester tester) => pumpSession(tester,
      items: _items, prefs: {SettingsController.workoutViewKey: WorkoutView.focus.name});

  testWidgets('shows one exercise, steps with the arrows, and the dock follows', (tester) async {
    final s = await start(tester);
    expect(_shown(tester), ['Back Squat']);
    expect(find.text('Exercise 1 of 2'), findsOneWidget);
    // In focus the header has no "+": Add is under the card.
    expect(find.byKey(ActiveSessionScreen.addHeaderKey), findsNothing);
    expect(find.byKey(ActiveSessionScreen.addEndKey), findsOneWidget);

    await tester.tap(find.byKey(FocusStrip.nextKey));
    await tester.pumpAndSettle();
    expect(_shown(tester), ['Barbell Bench Press']);
    expect(find.text('Exercise 2 of 2'), findsOneWidget);
    expect(s.controller.focusedExercise!.exercise.name, 'Barbell Bench Press');

    await tester.tap(find.byKey(FocusStrip.previousKey));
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

  testWidgets("the header's button switches to every exercise and back, and it is remembered", (tester) async {
    final s = await start(tester);
    await tester.tap(find.byKey(ActiveSessionScreen.viewToggleKey));
    await tester.pumpAndSettle();
    expect(_shown(tester), ['Back Squat', 'Barbell Bench Press']);
    expect(find.byType(FocusStrip), findsNothing);
    expect(s.app.settings.workoutView, WorkoutView.list);

    // The way back is at the end of the list, out of the way.
    await tester.ensureVisible(find.byKey(ActiveSessionScreen.viewToggleKey));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(ActiveSessionScreen.viewToggleKey));
    await tester.pumpAndSettle();
    expect(_shown(tester), ['Back Squat']);
    expect(s.app.settings.workoutView, WorkoutView.focus);
  });
}
