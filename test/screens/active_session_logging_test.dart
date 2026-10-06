import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/db/repositories/session_repository.dart';
import 'package:workout_tracker/models/exercise.dart';
import 'package:workout_tracker/models/set_entry.dart';
import 'package:workout_tracker/models/workout_session.dart';
import 'package:workout_tracker/screens/active_session_screen.dart';
import 'package:workout_tracker/screens/main_shell.dart';
import 'package:workout_tracker/screens/workout_launcher.dart';
import 'package:workout_tracker/widgets/common.dart';

import '../support/fonts.dart';
import '../support/harness.dart';

void main() {
  // Real glyph widths, for the layout check.
  setUpAll(loadAppFonts);

  Future<List<double?>> storedRpes(SessionHarness s) async =>
      [for (final e in await s.app.sessions.getAllSets()) e.rpe];

  testWidgets('the effort row is there from the start and rates the set just logged',
      (tester) async {
    final s = await pumpSession(tester);
    expect(find.text('Rate after logging'), findsOneWidget, reason: 'nothing to rate yet');
    expect(
      tester.getSemantics(find.bySemanticsLabel('RPE for the next set: 8')),
      isSemantics(isButton: true, hasEnabledState: true, isEnabled: false),
      reason: 'disabled until a set is logged',
    );

    await tester.tap(find.text('Log set 1'));
    await tester.pump();
    expect(find.text('Effort · set 1'), findsOneWidget);
    await tester.tap(find.bySemanticsLabel('RPE for set 1: 8'));
    await tester.pump();
    expect(await storedRpes(s), [8]);
    expect(
      tester.getSemantics(find.bySemanticsLabel('RPE for set 1: 8')),
      isSemantics(isButton: true, isSelected: true, hasSelectedState: true, isEnabled: true,
          hasEnabledState: true, hasTapAction: true),
    );

    await tester.tap(find.text('Log set 2'));
    await tester.pump();
    expect(find.text('Effort · set 2'), findsOneWidget);
    expect(await storedRpes(s), [8, null], reason: 'the rating stayed on set 1');

    // Tapping the selected chip clears it.
    await tester.tap(find.bySemanticsLabel('RPE for set 2: 9'));
    await tester.pump();
    await tester.tap(find.bySemanticsLabel('RPE for set 2: 9'));
    await tester.pump();
    expect(await storedRpes(s), [8, null]);

    await tester.tap(find.byTooltip('What is RPE?'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Tap a number right after a set to rate it'), findsOneWidget);
  });

  testWidgets('the effort row fits a 360 dp phone at text scale 1.3, single-side', (tester) async {
    tester.platformDispatcher.textScaleFactorTestValue = 1.3;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final s = await pumpSession(tester, size: const Size(360, 640));
    await s.app.library.setDetails('seed-back-squat', isUnilateral: true, weakerSide: Side.right);
    await tester.pump();

    await tester.tap(find.text('Log set 1, right side'));
    await tester.pump();
    expect(find.text('Effort · set 1, right side'), findsOneWidget);
    for (final r in ['6', '7', '8', '9', '10']) {
      final size = tester.getSize(find.bySemanticsLabel('RPE for set 1, right side: $r'));
      expect(size.height, greaterThanOrEqualTo(48), reason: 'chip $r is $size');
      expect(size.width, greaterThanOrEqualTo(44), reason: 'chip $r is $size');
    }
    expect(tester.getSize(find.bySemanticsLabel('Half a point higher')).width,
        greaterThanOrEqualTo(44));
    expect(tester.getSize(find.byTooltip('What is RPE?')).height, greaterThanOrEqualTo(48));
    // A RenderFlex overflow would have failed the test by now.
  });

  testWidgets('a double tap while the set is saving logs one set and one rest', (tester) async {
    late FlakySessionRepository repo;
    final s = await pumpSession(tester, sessionRepository: (db) => repo = FlakySessionRepository(db));
    repo.insertGate = Completer<void>();

    // Two taps in one frame, then one more before the write is done.
    await tester.tap(find.text('Log set 1'));
    await tester.tap(find.text('Log set 1'));
    await tester.pump();
    await tester.tap(find.text('Log set 2'));
    await tester.pump();
    repo.insertGate!.complete();
    await tester.pump();

    expect(await s.app.sessions.getAllSets(), hasLength(1));
    expect(s.controller.exercises.single.sets, hasLength(1));
    expect(s.alerts.calls, ['schedule 90s Back Squat']);
    expect(find.text('Log set 2'), findsOneWidget);
  });

  testWidgets('a failed save keeps Finish usable', (tester) async {
    late FlakySessionRepository repo;
    final s = await pumpSession(tester, sessionRepository: (db) => repo = FlakySessionRepository(db));
    await tester.tap(find.text('Log set 1'));
    await tester.pump();

    repo.failFinish = true;
    await tester.tap(find.text('Finish'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Finish').last);
    await tester.pumpAndSettle();
    expect(find.text('Couldn\'t save. Your sets are safe, try again.'), findsOneWidget);
    expect(find.byType(ActiveSessionScreen), findsOneWidget, reason: 'the workout stays open');

    repo.failFinish = false;
    await tester.tap(find.text('Finish'));
    await tester.pumpAndSettle();
    expect(find.text('Finish workout?'), findsOneWidget, reason: 'Finish responds again');
    await tester.tap(find.text('Finish').last);
    await tester.pumpAndSettle();
    expect(find.byType(ActiveSessionScreen), findsNothing);
    expect(s.app.history.sessions.single.isFinished, isTrue);
  });

  testWidgets('while the workout saves nothing responds, and the screen still closes',
      (tester) async {
    late FlakySessionRepository repo;
    final s = await pumpSession(tester, sessionRepository: (db) => repo = FlakySessionRepository(db));
    await tester.tap(find.text('Log set 1'));
    await tester.pump();

    repo.finishGate = Completer<void>();
    await tester.tap(find.text('Finish'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Finish').last);
    // The Finish spinner never settles; step frames by hand.
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.byType(CircularProgressIndicator), findsOneWidget, reason: 'saving');

    await tester.tap(find.byTooltip('Minimise workout'), warnIfMissed: false);
    await tester.tap(find.text('Log set 2'), warnIfMissed: false);
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.byType(ActiveSessionScreen), findsOneWidget, reason: 'not minimised while saving');
    expect(s.controller.exercises.single.sets, hasLength(1), reason: 'no set logged meanwhile');

    // Something already over the screen when the save lands closes with it.
    unawaited(showGlassSheet<void>(tester.element(find.text('Back Squat').first),
        builder: (_) => const Text('Over the workout')));
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('Over the workout'), findsOneWidget);

    repo.finishGate!.complete();
    await tester.pumpAndSettle();
    expect(find.text('Over the workout'), findsNothing);
    expect(find.byType(ActiveSessionScreen), findsNothing, reason: 'no dead end');
    await leaveSummary(tester);
    expect(s.app.history.sessions.single.isFinished, isTrue);
  });

  testWidgets('a failed discard keeps the workout open, and discarding again works',
      (tester) async {
    late FlakySessionRepository repo;
    final s = await pumpSession(tester, sessionRepository: (db) => repo = FlakySessionRepository(db));
    await tester.tap(find.text('Log set 1'));
    await tester.pump();

    Future<void> discard() => discardFromList(tester);

    repo.failDelete = true;
    await discard();
    expect(find.text('Couldn\'t discard the workout. Please try again.'), findsOneWidget);
    expect(find.byType(ActiveSessionScreen), findsOneWidget, reason: 'the workout stays open');
    expect(await s.app.sessions.getAllSets(), hasLength(1), reason: 'nothing was deleted');

    repo.failDelete = false;
    await discard();
    expect(find.byType(ActiveSessionScreen), findsNothing);
    expect(await s.app.sessions.getSessions(), isEmpty);
  });

  testWidgets('Discard at the end of the list asks first, then deletes the workout', (tester) async {
    final s = await pumpSession(tester);
    await tester.tap(find.text('Log set 1'));
    await tester.pump();

    await discardFromList(tester, confirm: false);
    expect(find.text('Discard this workout?'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(find.byType(ActiveSessionScreen), findsOneWidget, reason: 'Cancel keeps it');
    expect(await s.app.sessions.getAllSets(), hasLength(1));

    await discardFromList(tester);
    expect(find.byType(ActiveSessionScreen), findsNothing);
    expect(await s.app.sessions.getSessions(), isEmpty);
    expect(s.app.history.inProgress, isEmpty);
  });

  testWidgets('a second tap on Start while the first is opening starts nothing', (tester) async {
    final app = await pumpApp(tester);
    await app.routines.save(testRoutine, testRoutineItems);
    final shell = tester.element(find.byType(MainShell));
    unawaited(startWorkout(shell, routine: testRoutine));
    unawaited(startWorkout(shell, routine: testRoutine));
    unawaited(startWorkout(shell));
    await tester.pumpAndSettle();
    expect(find.byType(ActiveSessionScreen), findsOneWidget);
    expect(await app.sessions.getSessions(), hasLength(1), reason: 'one workout, not three');

    // Once that one is up and gone, Start works again.
    await tester.tap(find.text('Finish'));
    await tester.pumpAndSettle();
    unawaited(startWorkout(tester.element(find.byType(MainShell)), routine: testRoutine));
    await tester.pumpAndSettle();
    expect(find.byType(ActiveSessionScreen), findsOneWidget);
  });

  testWidgets('notification permission is asked once, before the first workout opens',
      (tester) async {
    final app = await pumpApp(tester);
    await app.routines.save(testRoutine, testRoutineItems);
    app.alerts.permissionGate = Completer<void>();

    unawaited(startWorkout(tester.element(find.byType(MainShell)), routine: testRoutine));
    await tester.pump();
    expect(app.alerts.permissionRequests, 1);
    expect(find.byType(ActiveSessionScreen), findsNothing, reason: 'asked before the session');
    expect(await app.sessions.getSessions(), isEmpty, reason: 'the prompt is not workout time');

    app.alerts.permissionGate!.complete();
    await tester.pumpAndSettle();
    expect(find.byType(ActiveSessionScreen), findsOneWidget);
    expect(app.settings.restPermissionAsked, isTrue);
    expect(app.prefs.getBool('rest.permissionAsked'), isTrue);

    // Logging and resting never prompt.
    await tester.tap(find.text('Log set 1'));
    await tester.pump();
    expect(app.alerts.calls, ['schedule 90s Back Squat']);
    await tester.tap(find.text('Finish'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Finish').last);
    await tester.pumpAndSettle();
    await leaveSummary(tester);

    // The next workout opens straight away.
    unawaited(startWorkout(tester.element(find.byType(MainShell)), routine: testRoutine));
    await tester.pumpAndSettle();
    expect(find.byType(ActiveSessionScreen), findsOneWidget);
    expect(app.alerts.permissionRequests, 1);
  });

  testWidgets('resuming a workout from an older build asks once, before it opens',
      (tester) async {
    // Interrupted before this build's prompt existed: alerts on, never asked.
    final started = DateTime(2026, 1, 5, 18);
    final app = await pumpApp(tester, seed: (db) async {
      final repo = SessionRepository(db);
      await repo.insertSession(WorkoutSession(id: 'open', date: started, durationSeconds: 0));
      await repo.insertSet(const SetEntry(
          id: 'set-1',
          sessionId: 'open',
          exerciseId: 'seed-back-squat',
          actualReps: 5,
          actualWeight: 100,
          setNumber: 1));
    });
    final open = app.history.inProgress.single;
    app.alerts.permissionGate = Completer<void>();

    unawaited(resumeWorkout(tester.element(find.byType(MainShell)), open));
    await tester.pump();
    expect(app.alerts.permissionRequests, 1);
    expect(find.byType(ActiveSessionScreen), findsNothing, reason: 'asked before it opens');

    app.alerts.permissionGate!.complete();
    await tester.pumpAndSettle();
    expect(find.byType(ActiveSessionScreen), findsOneWidget);
    expect(find.text('Log set 2'), findsOneWidget, reason: 'it carries on from set 1');
    expect(app.prefs.getBool('rest.permissionAsked'), isTrue);

    // Leave it unfinished, then resume again: no second prompt.
    Navigator.of(tester.element(find.text('Log set 2'))).pop();
    await tester.pumpAndSettle();
    expect(find.byType(ActiveSessionScreen), findsNothing);
    unawaited(resumeWorkout(tester.element(find.byType(MainShell)), open));
    await tester.pumpAndSettle();
    expect(find.byType(ActiveSessionScreen), findsOneWidget);
    expect(app.alerts.permissionRequests, 1);
  });

  testWidgets('with rest alerts off, the first workout doesn\'t ask', (tester) async {
    final s = await pumpSession(tester, prefs: {'settings.restAlerts': false});
    expect(s.alerts.permissionRequests, 0);
    expect(s.app.settings.restPermissionAsked, isFalse, reason: 'asked once alerts are on');
  });

  testWidgets('the alerts switch is read when each rest starts', (tester) async {
    final s = await pumpSession(tester);
    await s.app.settings.setRestAlerts(false);
    await tester.tap(find.text('Log set 1'));
    await tester.pump();
    expect(s.alerts.calls, isEmpty);

    s.rest.skip();
    await s.app.settings.setRestAlerts(true);
    await tester.tap(find.text('Log set 2'));
    await tester.pump();
    expect(s.alerts.calls, ['schedule 90s Back Squat']);
  });
}
