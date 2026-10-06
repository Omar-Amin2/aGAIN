// The workout summary's score band by level (roadmap §4.3, derived): an
// Advanced lifter's planned light days and deloads aren't judged, so their
// summary has no score or band; Beginners and Intermediates keep both.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/app_routes.dart';
import 'package:workout_tracker/models/set_entry.dart';
import 'package:workout_tracker/models/workout_session.dart';
import 'package:workout_tracker/screens/main_shell.dart';
import 'package:workout_tracker/screens/workout_summary_screen.dart';

import '../support/harness.dart';

void main() {
  /// The summary of a workout of [testRoutine] with one of its three sets.
  Future<void> summaryAt(WidgetTester tester, String? level) async {
    final app = await pumpApp(tester, prefs: {'training.level': ?level});
    await app.routines.save(testRoutine, testRoutineItems);
    final date = FakeClock.defaultStart;
    await app.sessions.insertSession(WorkoutSession(
        id: 'today', date: date, durationSeconds: 2700, routineId: testRoutine.id,
        finishedAt: date.add(const Duration(minutes: 45))));
    await app.sessions.insertSet(const SetEntry(
        id: 'today-1', sessionId: 'today', exerciseId: 'seed-back-squat', actualReps: 5,
        actualWeight: 100, setNumber: 1));
    await app.history.load();
    Navigator.of(tester.element(find.byType(MainShell)))
        .pushNamed(AppRoutes.workoutSummary, arguments: WorkoutSummaryScreen.arguments('today'))
        .ignore();
    await tester.pumpAndSettle();
    expect(find.byType(WorkoutSummaryScreen), findsOneWidget);
  }

  for (final level in [null, 'beginner', 'intermediate']) {
    testWidgets('${level ?? 'no level chosen'}: the score and its band', (tester) async {
      await summaryAt(tester, level);
      expect(find.text('33%'), findsOneWidget);
      expect(find.text('Good start: every session counts'), findsOneWidget);
      expect(find.text('0–49'), findsOneWidget);
    });
  }

  testWidgets('Advanced: no score and no band; the rest of the summary stays', (tester) async {
    await summaryAt(tester, 'advanced');
    expect(find.textContaining('%'), findsNothing);
    expect(find.text('Good start: every session counts'), findsNothing);
    expect(find.text('0–49'), findsNothing);
    expect(find.text('Legs'), findsOneWidget);
    expect(find.text('Workout #1'), findsOneWidget);
    expect(find.text('Done'), findsOneWidget);
  });
}
