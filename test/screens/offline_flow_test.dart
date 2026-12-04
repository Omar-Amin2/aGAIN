import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/screens/active_session_screen.dart';
import 'package:workout_tracker/screens/history_screen.dart';
import 'package:workout_tracker/screens/main_shell.dart';
import 'package:workout_tracker/screens/trends_screen.dart';

import '../support/harness.dart';
import '../support/history.dart';

void main() {
  // The P0 airplane-mode check. The harness has no network: every demo
  // download fails, and nothing else may reach out.
  testWidgets('offline: start, log, finish, then History and Trends show the workout',
      (tester) async {
    final s = await pumpSession(tester);
    await tester.tap(find.text('Log set 1'));
    await tester.pump();
    await tester.tap(find.text('Log set 2'));
    await tester.pump();

    await tester.tap(find.text('Finish'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Finish').last);
    await tester.pumpAndSettle();
    expect(find.byType(ActiveSessionScreen), findsNothing);
    expect(s.app.history.sessions, hasLength(1));
    await leaveSummary(tester);

    await openProgress(tester, ProgressSegment.history);
    expect(find.byType(HistoryScreen), findsOneWidget);
      await tapCalendarWorkoutDay(tester, s.app.history.sessions.single.date);
      expect(find.text('Legs'), findsOneWidget);
      expect(find.textContaining('2 sets'), findsOneWidget);
      await tester.tapAt(const Offset(10, 10));
      await tester.pumpAndSettle();

    await openProgress(tester, ProgressSegment.trends);
    expect(find.byType(TrendsScreen), findsOneWidget);
    expect(find.text('Trends need a workout'), findsNothing);
    expect(find.text('Workouts'), findsOneWidget);
    await tester.tap(find.text('Lifts'));
    await tester.pumpAndSettle();
    expect(find.text('Back Squat'), findsWidgets, reason: 'its PR row and the chart\'s picker');
    expect(tester.takeException(), isNull);
  });
}
