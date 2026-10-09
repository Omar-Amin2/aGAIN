// An exercise added to a workout with nothing to go by starts at the
// lifter's level's defaults (roadmap §4.4): 10 reps (8 for Advanced), at the
// equipment's start weight for a Beginner and at 0 otherwise. History still
// comes first.
import 'package:flutter_test/flutter_test.dart';

import '../support/harness.dart';
import '../support/workouts.dart';

void main() {
  /// The draft of [exerciseId] once it is added to a freeform workout.
  Future<(int, double)> added(WidgetTester tester, String exerciseId,
      {Map<String, Object> prefs = const {}, bool history = false}) async {
    final s = await pumpSession(tester, freeform: true, prefs: prefs, beforeStart: (app) async {
      if (history) await logExercises(app, [exerciseId], ago: const Duration(days: 3));
    });
    s.controller.addExercise(s.app.library.find(exerciseId)!);
    await tester.pumpAndSettle();
    final e = s.controller.exercises.single;
    return (e.draftReps, e.draftWeight);
  }

  testWidgets('Intermediate (no level chosen): 10 reps at 0, as before levels', (tester) async {
    expect(await added(tester, 'seed-back-squat'), (10, 0.0));
  });

  testWidgets('Advanced: 8 reps at 0', (tester) async {
    expect(await added(tester, 'seed-back-squat', prefs: {'training.level': 'advanced'}), (8, 0.0));
  });

  testWidgets("Beginner: 10 reps at the equipment's start weight", (tester) async {
    expect(await added(tester, 'seed-back-squat', prefs: {'training.level': 'beginner'}), (10, 20.0),
        reason: 'the empty bar');
  });

  testWidgets('Beginner in lb: the 45 lb bar', (tester) async {
    final (reps, kg) =
        await added(tester, 'seed-back-squat', prefs: {'training.level': 'beginner', 'settings.unit': 'lb'});
    expect(reps, 10);
    expect(kg, closeTo(20.41, 0.01));
    expect(find.text('45'), findsWidgets, reason: 'shown as 45 lb');
  });

  testWidgets("history still wins over the level's start", (tester) async {
    expect(
        await added(tester, 'seed-back-squat', prefs: {'training.level': 'beginner'}, history: true),
        (8, 40.0),
        reason: 'the last set anywhere (8 × 40 kg), not 10 × 20');
  });
}
