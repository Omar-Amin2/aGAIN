import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/screens/active_session_screen.dart';

import '../support/harness.dart';

void main() {
  testWidgets('log a set, rest counts down, finish saves the workout', (tester) async {
    final clock = FakeClock();
    await clock.run(() async {
      final s = await pumpSession(tester);
      expect(find.text('Legs'), findsOneWidget);
      expect(find.text('Back Squat'), findsOneWidget);
      expect(find.text('0/3'), findsOneWidget);

      await tester.tap(find.text('Log set 1'));
      await tester.pump();
      expect(find.text('1/3'), findsOneWidget);
      expect(find.text('Log set 2'), findsOneWidget);
      final stored = await s.app.sessions.getAllSets();
      expect(stored.map((e) => (e.setNumber, e.actualReps, e.actualWeight)), [(1, 5, 100.0)]);

      // Rest starts from the routine's 1:30 and the alert is handed to the
      // RestAlerts the app provides.
      expect(s.alerts.calls, ['schedule 90s Back Squat']);
      expect(find.text('Resting'), findsOneWidget);
      expect(find.text('1:30'), findsOneWidget);
      await tester.pump(const Duration(seconds: 30));
      expect(find.text('1:00'), findsOneWidget);
      await tester.pump(const Duration(seconds: 60));
      expect(s.rest.isRunning, isFalse);
      expect(find.text('Resting'), findsNothing);

      // Twenty minutes pass with the phone locked, then Finish.
      clock.advance(const Duration(minutes: 20));
      await tester.tap(find.text('Finish'));
      await tester.pumpAndSettle();
      expect(find.text('Finish workout?'), findsOneWidget);
      await tester.tap(find.text('Finish').last);
      await tester.pumpAndSettle();

      expect(find.byType(ActiveSessionScreen), findsNothing);
      expect(find.text('Workout saved 💪'), findsOneWidget);
      final session = s.app.history.sessions.single;
      expect(session.isFinished, isTrue);
      expect(session.date.difference(FakeClock.defaultStart), lessThan(const Duration(seconds: 1)),
          reason: 'the session starts on the fake clock');
      expect(Duration(seconds: session.durationSeconds).inMinutes, 21,
          reason: '1:30 of rest plus the 20 minutes away');
    });
  });

  testWidgets('discarding mid-rest cancels the pending alert', (tester) async {
    final s = await pumpSession(tester);
    await tester.tap(find.text('Log set 1'));
    await tester.pump();
    expect(s.alerts.pending, const Duration(seconds: 90));

    await tester.tap(find.byTooltip('Leave workout'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Discard workout'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Discard'));
    await tester.pumpAndSettle();

    expect(find.byType(ActiveSessionScreen), findsNothing);
    expect(s.alerts.calls.last, 'cancel');
    expect(s.alerts.pending, isNull);
    expect(await s.app.sessions.getSessions(), isEmpty);
  });

  testWidgets('with rest alerts off in Settings, nothing is scheduled', (tester) async {
    final s = await pumpSession(tester, prefs: {'settings.restAlerts': false});
    await tester.tap(find.text('Log set 1'));
    await tester.pump();
    expect(s.rest.isRunning, isTrue, reason: 'the in-app timer still runs');
    expect(s.alerts.calls, isEmpty);
  });

  testWidgets('a freeform workout starts empty and offers Add exercise', (tester) async {
    final s = await pumpSession(tester, freeform: true);
    expect(s.controller.isFreeform, isTrue);
    expect(find.text('Freeform workout'), findsWidgets);
    expect(find.widgetWithText(GestureDetector, 'Add exercise'), findsWidgets);
  });

  testWidgets("the rest panel's own Start uses the lifter's rest for other exercises",
      (tester) async {
    final s = await pumpSession(tester, prefs: {'training.restOtherSeconds': 75});
    expect(s.rest.defaultSeconds, 75);
    expect(find.text('1:15'), findsOneWidget);
  });
}
