import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:workout_tracker/db/repositories/session_repository.dart';
import 'package:workout_tracker/models/routine_exercise.dart';
import 'package:workout_tracker/models/set_entry.dart';
import 'package:workout_tracker/models/workout_session.dart';
import 'package:workout_tracker/screens/active_session_screen.dart';
import 'package:workout_tracker/screens/main_shell.dart';
import 'package:workout_tracker/screens/workout_launcher.dart';
import 'package:workout_tracker/services/nudge_queue.dart';
import 'package:workout_tracker/state/rest_store.dart';
import 'package:workout_tracker/state/rest_timer_controller.dart';
import 'package:workout_tracker/widgets/rest_timer_bar.dart';

import '../support/harness.dart';
import '../support/workout_menu.dart';

/// The rest engine wired into the workout screen (roadmap §3.9, §3.13):
/// one resolver for the chip and the ⏱, the lifecycle through the screen's
/// observer, Settings read live, the workout's Pause, and a rest that
/// survives the app being killed.
void main() {
  /// Back Squat 3 × 5: 1:30 after each set, 2:30 after set 2.
  final squatWithOverride = [
    testRoutineItems.single.copyWith(setRestOverrides: [null, 150]),
  ];

  void lifecycle(WidgetTester tester, List<AppLifecycleState> states) {
    for (final state in states) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }
  }

  const leave = [AppLifecycleState.inactive, AppLifecycleState.hidden, AppLifecycleState.paused];
  const comeBack = [AppLifecycleState.hidden, AppLifecycleState.inactive, AppLifecycleState.resumed];

  testWidgets("idle shows no panel; the header's ⏱ starts previewRest(focus), as the chip shows", (tester) async {
    final s = await pumpSession(tester, items: squatWithOverride);
    await tester.tap(find.text('Log set 1'));
    await tester.pump();
    expect(s.alerts.calls, ['schedule 90s Back Squat']);
    s.rest.skip();
    await tester.pump();
    expect(find.byKey(RestTimerBar.runningKey), findsNothing, reason: 'no idle panel (H7)');

    // Set 2 is next: its own 2:30.
    expect(find.text('Rest 2:30 · next set'), findsOneWidget, reason: 'the rest row shows the next rest');
    await tapWorkoutMenu(tester, 'Start rest');
    await tester.pump();
    expect(find.byKey(RestTimerBar.runningKey), findsOneWidget);
    expect(s.rest.totalSeconds, 150);
    expect(s.alerts.calls.last, 'schedule 150s Back Squat');
    expect(s.alerts.exactRequests, 0, reason: 'logging and resting never open Alarms & reminders');
    expect(s.alerts.permissionRequests, 0, reason: 'only the card before the first set asks');
    s.rest.skip();
  });

  testWidgets('no rest after the final set of the workout', (tester) async {
    final s = await pumpSession(tester);
    for (var n = 1; n <= 3; n++) {
      await tester.tap(find.text('Log set $n'));
      await tester.pump(const Duration(seconds: 1));
    }
    expect(s.controller.workoutComplete, isTrue);
    expect(s.rest.isActive, isFalse);
    expect(s.alerts.calls.last, 'cancel', reason: "set 2's rest ends with the last set");
  });

  testWidgets('leaving the app moves the alert to the heads-up channel and shows the countdown; back hides it',
      (tester) async {
    final s = await pumpSession(tester);
    await tester.tap(find.text('Log set 1'));
    await tester.pump();
    expect(s.alerts.ongoing, isNull);

    lifecycle(tester, leave);
    expect(s.alerts.end!.inApp, isFalse);
    expect(s.alerts.ongoing!.title, 'Resting · Back Squat');
    expect(s.alerts.ongoing!.body, 'Next: Back Squat · Set 2 · 5 × 100 kg');

    lifecycle(tester, comeBack);
    await tester.pump();
    expect(s.alerts.end!.inApp, isTrue);
    expect(s.alerts.ongoing, isNull);
    expect(s.alerts.ongoingCalls, ['show 90s Resting · Back Squat', 'hide']);
    s.rest.skip();
  });

  testWidgets('a rest that ran out while away comes back in overtime; a late alert asks for the card',
      (tester) async {
    final time = FakeClock();
    await time.run(() async {
      final s = await pumpSession(tester);
      s.alerts.late = true;
      await tester.tap(find.text('Log set 1'));
      await tester.pump();
      lifecycle(tester, leave);
      // Locked: nothing runs.
      time.advance(const Duration(minutes: 2));
      lifecycle(tester, comeBack);
      await tester.pump();
      expect(s.rest.isOvertime, isTrue);
      expect(s.alerts.lateChecks, hasLength(1));
      await tester.pump();
      expect(s.app.prefs.getBool(RestStore.lateAlertSeenKey), isTrue);
      expect(s.app.settings.nudges.isRequested(Nudge.lateRestAlerts), isTrue);
      expect(s.alerts.end, isNull);
      s.rest.skip();
    });
  });

  testWidgets('Settings are read live: alerts off cancels, timers off ends the rest', (tester) async {
    final s = await pumpSession(tester);
    await tester.tap(find.text('Log set 1'));
    await tester.pump();
    await s.app.settings.setRestAlerts(false);
    expect(s.alerts.calls, ['schedule 90s Back Squat', 'cancel']);
    expect(s.rest.isRunning, isTrue, reason: 'the rest runs on in the app');
    await s.app.settings.setRestAlerts(true);
    expect(s.alerts.calls.last, 'schedule 90s Back Squat');

    await s.app.settings.setRestTimersEnabled(false);
    expect(s.rest.isActive, isFalse);
    expect(s.alerts.calls.last, 'cancel');

    // With timers off a set starts no rest; the ⏱ starts the fallback.
    await tester.tap(find.text('Log set 2'));
    await tester.pump();
    expect(s.rest.isActive, isFalse);
    await tapWorkoutMenu(tester, 'Start rest');
    await tester.pump();
    expect(s.rest.totalSeconds, 90);
    s.rest.skip();
  });

  testWidgets('the lock-screen switch is read live', (tester) async {
    final s = await pumpSession(tester, prefs: {'settings.restLockScreen': false});
    await tester.tap(find.text('Log set 1'));
    await tester.pump();
    lifecycle(tester, leave);
    expect(s.alerts.ongoing, isNull);
    await s.app.settings.setRestLockScreen(true);
    expect(s.alerts.ongoing, isNotNull);
    lifecycle(tester, comeBack);
    s.rest.skip();
  });

  testWidgets("the workout's Pause pauses the rest; Resume carries it on", (tester) async {
    final time = FakeClock();
    await time.run(() async {
      final s = await pumpSession(tester);
      await tester.tap(find.text('Log set 1'));
      await tester.pump(const Duration(seconds: 30));
      s.controller.pause();
      await tester.pump();
      expect(s.rest.isPaused, isTrue);
      expect(s.alerts.end, isNull);
      await tester.pump(const Duration(minutes: 2));
      expect(s.rest.remainingSeconds, 60);
      s.controller.resumeFromPause();
      await tester.pump();
      expect(s.rest.isPaused, isFalse);
      expect(s.alerts.pending, const Duration(seconds: 60));
      s.rest.skip();
    });
  });

  testWidgets('making the current row a drop set skips the rest under way', (tester) async {
    final s = await pumpSession(tester);
    await tester.tap(find.text('Log set 1'));
    await tester.pump();
    expect(s.rest.isRunning, isTrue);
    await tester.tap(find.bySemanticsLabel('Set 2, normal. Change set type'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Drop set'));
    await tester.pumpAndSettle();
    expect(s.rest.isActive, isFalse);
  });

  testWidgets('a rest the app was killed in comes back when the workout is reopened', (tester) async {
    final time = FakeClock();
    await time.run(() async {
      final started = FakeClock.defaultStart.subtract(const Duration(minutes: 5));
      final ends = FakeClock.defaultStart.add(const Duration(seconds: 40));
      final app = await pumpApp(tester, prefs: {
        RestStore.activeKey: jsonEncode(RestSnapshot(
          sessionId: 'open',
          phase: RestPhase.running,
          totalSeconds: 90,
          endsAt: ends,
          title: 'Back Squat',
          next: 'Back Squat · Set 2 · 5 × 100 kg',
        ).toJson()),
        RestStore.sessionPlanKey('open'): jsonEncode(
          const SessionRestPlan(warmupSeconds: 45).toJson(),
        ),
      }, seed: (db) async {
        final repo = SessionRepository(db);
        await repo.insertSession(WorkoutSession(id: 'open', date: started, durationSeconds: 0));
        await repo.insertSet(SetEntry(
            id: 'set-1',
            sessionId: 'open',
            exerciseId: 'seed-back-squat',
            actualReps: 5,
            actualWeight: 100,
            setNumber: 1,
            loggedAt: FakeClock.defaultStart.subtract(const Duration(seconds: 50))));
      });
      unawaited(resumeWorkout(tester.element(find.byType(MainShell)), app.history.inProgress.single));
      await tester.pumpAndSettle();
      final screen = find.byType(ActiveSessionScreen);
      expect(screen, findsOneWidget);
      final rest = tester.element(find.descendant(of: screen, matching: find.byType(Scaffold)).first)
          .read<RestTimerController>();
      expect(rest.isRunning, isTrue);
      expect(rest.remainingSeconds, inInclusiveRange(39, 40));
      expect(app.alerts.calls, ['schedule 40s Back Squat']);
      expect(tester.widget<ActiveSessionScreen>(screen).controller.warmupRestEdit, 45,
          reason: "the workout's rest edits come back too");
      rest.skip();
    });
  });

  testWidgets('minimised, the kept rest still hears the app leave and come back', (tester) async {
    final s = await pumpSession(tester, items: [
      ...testRoutineItems,
      const RoutineExercise(
        id: 'item-press',
        routineId: 'routine-legs',
        exerciseId: 'seed-leg-press',
        targetSets: 3,
        targetReps: 10,
        targetWeight: 160,
        orderInRoutine: 1,
        restSeconds: 90,
      ),
    ]);
    await tester.tap(find.text('Log set 1'));
    await tester.pump();
    final rest = s.rest;
    await tester.tap(find.byTooltip('Minimise workout'));
    await tester.pumpAndSettle();
    expect(find.byType(ActiveSessionScreen), findsNothing);

    lifecycle(tester, leave);
    expect(s.alerts.ongoing, isNotNull);
    expect(s.alerts.end!.inApp, isFalse);
    lifecycle(tester, comeBack);
    expect(s.alerts.ongoing, isNull);
    rest.skip();
  });
}
