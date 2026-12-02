import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/models/exercise.dart';
import 'package:workout_tracker/screens/active_session_screen.dart';
import 'package:workout_tracker/screens/main_shell.dart';
import 'package:workout_tracker/screens/workout_launcher.dart';
import 'package:workout_tracker/state/rest_store.dart';
import 'package:workout_tracker/widgets/common.dart';

import '../support/fonts.dart';
import '../support/harness.dart';
import '../support/workout_bar.dart';

void main() {
  // Real glyph widths, for the layout check.
  setUpAll(loadAppFonts);

  Future<List<double?>> storedRpes(SessionHarness s) async =>
      [for (final e in await s.app.sessions.getAllSets()) e.rpe];

  testWidgets('the effort row rates the set about to be logged, and the one just logged until its rest ends',
      (tester) async {
    final s = await pumpSession(tester);
    // Before Log, like the reps and weight (owner, 12 Oct).
    expect(find.text('How hard? RPE · set 1'), findsOneWidget);
    await tester.tap(find.bySemanticsLabel('RPE for set 1: 7'));
    await tester.pump();
    await tester.tap(find.text('Log set 1'));
    await tester.pump();
    expect(await storedRpes(s), [7], reason: 'the pick goes in with the set');

    // Right after Log it still rates the set just done.
    expect(find.text('How hard? RPE · set 1'), findsOneWidget);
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
    expect(find.text('How hard? RPE · set 2'), findsOneWidget);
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

  group('rating mid-rest, once Undo has gone (F25)', () {
    const set2 = (setNumber: 2, side: null);

    testWidgets('30 s into the rest it rates the set just done, not the next one', (tester) async {
      await FakeClock().run(() async {
        final s = await pumpSession(tester);
        final c = s.controller;
        await tester.tap(find.text('Log set 1'));
        await tester.pump();
        await tester.pump(const Duration(seconds: 30));
        expect(c.undoable, isNull, reason: 'past the 10 s Undo window');
        expect(s.rest.isRunning, isTrue);
        expect(find.text('How hard? RPE · set 1'), findsOneWidget);
        await tester.tap(find.bySemanticsLabel('RPE for set 1: 8'));
        await tester.pump();
        expect(await storedRpes(s), [8]);
        expect(c.pendingRating(c.exercises.single, set2), isNull);

        // Once the countdown has run out it is the next set's pick.
        await tester.pump(const Duration(seconds: 61));
        expect(s.rest.isRunning, isFalse);
        expect(find.text('How hard? RPE · set 2'), findsOneWidget);
        s.rest.skip();
      });
    });

    testWidgets("in the rest's overtime it pre-rates the next set, so rate-then-Log still works", (tester) async {
      await FakeClock().run(() async {
        final s = await pumpSession(tester);
        await tester.tap(find.text('Log set 1'));
        await tester.pump();
        await tester.pump(const Duration(seconds: 91));
        expect(s.rest.isActive, isTrue, reason: 'overtime');
        await tester.tap(find.bySemanticsLabel('RPE for set 2: 8'));
        await tester.pump();
        await tester.tap(find.text('Log set 2'));
        await tester.pump();
        expect(await storedRpes(s), [null, 8]);
        s.rest.skip();
      });
    });

    testWidgets('with no rest running, a tap after the Undo window pre-rates the next set, as before',
        (tester) async {
      await FakeClock().run(() async {
        final s = await pumpSession(tester, prefs: {RestStore.timersEnabledKey: false});
        final c = s.controller;
        await tester.tap(find.text('Log set 1'));
        await tester.pump();
        expect(s.rest.isActive, isFalse);
        await tester.pump(const Duration(seconds: 11));
        expect(find.text('How hard? RPE · set 2'), findsOneWidget);
        await tester.tap(find.bySemanticsLabel('RPE for set 2: 8'));
        await tester.pump();
        expect(await storedRpes(s), [null]);
        expect(c.pendingRating(c.exercises.single, set2)?.rpe, 8);
      });
    });

    testWidgets('another row picked mid-rest takes the rating; a weight stepped for the next set does not',
        (tester) async {
      await FakeClock().run(() async {
        final s = await pumpSession(tester);
        final c = s.controller;
        final e = c.exercises.single;
        await tester.tap(find.text('Log set 1'));
        await tester.pump();
        await tester.pump(const Duration(seconds: 30));
        // "Log, + 2.5 kg for the next set, then rate" still rates set 1.
        await tester.tap(find.bySemanticsLabel('Increase Weight (kg)'));
        await tester.pump();
        expect(find.text('How hard? RPE · set 1'), findsOneWidget);
        await tester.tap(find.bySemanticsLabel('RPE for set 1: 9'));
        await tester.pump();
        expect(await storedRpes(s), [9]);

        c.focusRow(e, (setNumber: 3, side: null));
        await tester.pump();
        expect(find.text('How hard? RPE · set 3'), findsOneWidget, reason: 'the lifter moved on');
        await tester.tap(find.bySemanticsLabel('RPE for set 3: 7'));
        await tester.pump();
        expect(await storedRpes(s), [9]);
        expect(c.pendingRating(e, (setNumber: 3, side: null))?.rpe, 7);
        s.rest.skip();
      });
    });
  });

  testWidgets('the effort row fits a 360 dp phone at text scale 1.3, single-side', (tester) async {
    tester.platformDispatcher.textScaleFactorTestValue = 1.3;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final s = await pumpSession(tester, size: const Size(360, 640));
    await s.app.library.setDetails('seed-back-squat', isUnilateral: true, weakerSide: Side.right);
    await tester.pump();

    await tester.tap(find.text('Log set 1, right side'));
    await tester.pump();
    // The left side takes the rating when logged (F242).
    expect(find.text('How hard? RPE · set 1, both sides'), findsOneWidget);
    for (final r in ['6', '7', '8', '9', '10']) {
      final size = tester.getSize(find.bySemanticsLabel('RPE for set 1, both sides: $r'));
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

  testWidgets('a failed discard brings the workout back on the bar, and discarding again works',
      (tester) async {
    late FlakySessionRepository repo;
    final s = await pumpSession(tester, sessionRepository: (db) => repo = FlakySessionRepository(db));
    await tester.tap(find.text('Log set 1'));
    await tester.pump();
    s.rest.skip();

    repo.failDelete = true;
    await discardFromList(tester);
    expect(find.text('Couldn\'t discard the workout. Try again.'), findsOneWidget);
    expect(find.byType(ActiveSessionScreen), findsNothing);
    expect(workoutBar, findsOneWidget, reason: 'the workout is still open, on the bar');
    expect(await s.app.sessions.getAllSets(), hasLength(1), reason: 'nothing was deleted');

    repo.failDelete = false;
    await discardFromBar(tester);
    expect(workoutBar, findsNothing);
    expect(await s.app.sessions.getSessions(), isEmpty);
  });

  testWidgets('Discard at the end of the list asks first, then deletes the workout', (tester) async {
    final s = await pumpSession(tester);
    await tester.tap(find.text('Log set 1'));
    await tester.pump();

    await discardFromList(tester, confirm: false);
    expect(find.text('Discard Legs?'), findsOneWidget, reason: "the bar's question");
    expect(find.text('Its 1 logged set will be deleted.'), findsOneWidget);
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
