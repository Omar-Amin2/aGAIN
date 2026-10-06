import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/models/routine_exercise.dart';
import 'package:workout_tracker/widgets/rest_timer_bar.dart';
import 'package:workout_tracker/widgets/session/set_dock.dart';

import '../support/fonts.dart';
import '../support/harness.dart';

/// The rest panel above the set dock (roadmap §3.9, hevy-reference H7): no
/// panel while idle (the header's ⏱ starts a rest), the countdown with
/// −15 / +15 / Skip and "Keep", overtime, "All sets done", timers off, the
/// header's progress line, and Hevy's one-line form over a keyboard.
void main() {
  setUpAll(loadAppFonts);

  const small = Size(360, 640);

  final running = find.byKey(RestTimerBar.runningKey);
  final overtime = find.byKey(RestTimerBar.overtimeKey);
  final workoutDone = find.byKey(RestTimerBar.workoutDoneKey);
  final timersOff = find.byKey(RestTimerBar.timersOffKey);
  final compact = find.byKey(RestTimerBar.compactKey);

  /// Back Squat 3 × 5: 1:30 after each set, 2:30 after set 2.
  final squatWithOverride = [
    testRoutineItems.single.copyWith(setRestOverrides: [null, 150]),
  ];

  /// Back Squat 4 × 5 at 1:30.
  final fourSets = [testRoutineItems.single.copyWith(targetSets: 4)];

  double progressLine(WidgetTester tester) => tester.getSize(find.byType(RestProgressLine)).height;

  testWidgets("idle shows no panel, and the header's ⏱ starts previewRest(focus)", (tester) async {
    final s = await pumpSession(tester, items: squatWithOverride);
    expect(find.byType(RestTimerBar), findsNothing, reason: 'nothing to say while idle (H7)');
    expect(progressLine(tester), 0);

    await tester.tap(find.text('Log set 1'));
    await tester.pump();
    expect(running, findsOneWidget);
    expect(progressLine(tester), RestProgressLine.height, reason: "the header's line while resting");
    await tester.tap(find.bySemanticsLabel('Skip rest'));
    await tester.pump();
    expect(find.byType(RestTimerBar), findsNothing);
    expect(progressLine(tester), 0);

    // Set 2 is next, with its own 2:30: what the ⏱ starts, as the card's
    // rest row says.
    final focus = s.controller.focus!;
    expect(s.controller.previewRest(focus).seconds, 150);
    expect(find.text('Rest 2:30 · next set'), findsOneWidget);
    await tester.tap(find.byTooltip('Start rest'));
    await tester.pump();
    expect(running, findsOneWidget);
    expect(s.rest.totalSeconds, 150);
    expect(s.alerts.calls.last, 'schedule 150s Back Squat');
    expect(find.text('2:30'), findsOneWidget, reason: 'the countdown');
    s.rest.skip();
  });

  testWidgets('running: the ring, the countdown, what comes next, and −15 / +15 / Skip', (tester) async {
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
    expect(find.descendant(of: running, matching: find.byType(RestRing)), findsOneWidget);
    expect(tester.getSize(find.byType(RestRing)), const Size.square(RestRing.size));
    // The same exercise next: its set and load, the name left to the dock.
    expect(find.text('Next: Set 2 · 5 × 100 kg'), findsOneWidget);
    expect(
      find.bySemanticsLabel('Resting, 1 minute 30 seconds left. Next: Back Squat · Set 2 · 5 × 100 kg'),
      findsOneWidget,
      reason: 'a screen reader hears all of it',
    );

    await tester.tap(find.bySemanticsLabel('15 seconds more rest'));
    await tester.pump();
    expect(s.rest.remainingSeconds, 105);
    await tester.tap(find.bySemanticsLabel('15 seconds less rest'));
    await tester.tap(find.bySemanticsLabel('15 seconds less rest'));
    await tester.pump();
    expect(s.rest.remainingSeconds, 75);

    // The last squat: the next set is another exercise's, named.
    s.rest.skip();
    await tester.tap(find.text('Log set 2'));
    await tester.pump();
    s.rest.skip();
    await tester.tap(find.text('Log set 3'));
    await tester.pump();
    expect(find.text('Next: Leg Press · Set 1 · 10 × 160 kg'), findsOneWidget);
    s.rest.skip();
  });

  testWidgets('timers off: a set rests nothing, and "Rest timer off" offers Start 1:30 for five minutes',
      (tester) async {
    final time = FakeClock();
    await time.run(() async {
      final s = await pumpSession(tester, prefs: {'settings.restTimersEnabled': false});
      expect(find.byType(RestTimerBar), findsNothing, reason: 'nothing logged yet');

      await tester.tap(find.text('Log set 1'));
      await tester.pump();
      expect(s.rest.isActive, isFalse);
      expect(timersOff, findsOneWidget);
      expect(find.text('Rest timer off'), findsOneWidget);
      await tester.tap(find.text('Start 1:30'));
      await tester.pump();
      expect(running, findsOneWidget);
      expect(s.rest.totalSeconds, 90);
      await tester.tap(find.bySemanticsLabel('Skip rest'));
      await tester.pump();
      expect(timersOff, findsOneWidget, reason: 'still the note, the set being recent');

      await tester.pump(const Duration(minutes: 5));
      expect(find.byType(RestTimerBar), findsNothing, reason: 'gone when a rest would be');
      // The header's ⏱ still starts the fallback.
      await tester.tap(find.byTooltip('Start rest'));
      await tester.pump();
      expect(s.rest.totalSeconds, 90);
      s.rest.skip();
    });
  });

  testWidgets('the final set: no rest, "All sets done" and Finish', (tester) async {
    final s = await pumpSession(tester);
    for (var n = 1; n <= 3; n++) {
      await tester.tap(find.text('Log set $n'));
      await tester.pump();
    }
    expect(s.rest.isActive, isFalse);
    expect(workoutDone, findsOneWidget);
    expect(find.text('All sets done'), findsOneWidget);

    // An exercise added after makes it false again (§3.15).
    s.controller.addExercise(s.app.library.find('seed-leg-press')!);
    await tester.pump();
    expect(workoutDone, findsNothing);
    await s.controller.removeExercise(s.controller.exercises.last);
    await tester.pump();
    expect(workoutDone, findsOneWidget);

    await tester.tap(find.descendant(of: workoutDone, matching: find.text('Finish')));
    await tester.pumpAndSettle();
    expect(find.text('Finish workout?'), findsOneWidget, reason: "the header's Finish");
  });

  testWidgets('overtime: green "Go · set 2" counting up with Done; the next set or five minutes clear it',
      (tester) async {
    final time = FakeClock();
    await time.run(() async {
      final s = await pumpSession(tester, items: fourSets);
      await tester.tap(find.text('Log set 1'));
      await tester.pump(const Duration(seconds: 102));
      expect(s.rest.isOvertime, isTrue);
      expect(overtime, findsOneWidget);
      expect(find.text('Go · Back Squat set 2'), findsOneWidget);
      expect(find.text('+0:12'), findsOneWidget);
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('+0:13'), findsOneWidget, reason: 'it counts up');
      expect(progressLine(tester), 0, reason: 'the line is for the countdown');
      await tester.tap(find.bySemanticsLabel('Done resting'));
      await tester.pump();
      expect(find.byType(RestTimerBar), findsNothing);

      // The next set ends it, starting its own rest.
      await tester.tap(find.text('Log set 2'));
      await tester.pump(const Duration(seconds: 95));
      expect(overtime, findsOneWidget);
      await tester.tap(find.text('Log set 3'));
      await tester.pump();
      expect(overtime, findsNothing);
      expect(running, findsOneWidget);

      // Left alone, five minutes past zero.
      await tester.pump(const Duration(seconds: 90));
      expect(overtime, findsOneWidget);
      await tester.pump(const Duration(minutes: 5));
      expect(find.byType(RestTimerBar), findsNothing);
    });
  });

  testWidgets('after −15 or +15, "Keep" writes the rest that ran into this workout\'s plan', (tester) async {
    final s = await pumpSession(tester, items: squatWithOverride);
    final squat = s.controller.exercises.single;
    await tester.tap(find.text('Log set 1'));
    await tester.pump();
    expect(find.textContaining('Keep'), findsNothing, reason: 'nothing changed yet');

    await tester.tap(find.bySemanticsLabel('15 seconds less rest'));
    await tester.pump();
    expect(find.text('Keep 1:15'), findsOneWidget);
    await tester.tap(find.text('Keep 1:15'));
    await tester.pump();
    expect(find.text('Back Squat rest is 1:15 for this workout.'), findsOneWidget);
    expect(squat.restSeconds, 75, reason: 'the rest after each set, which ran');
    expect(find.textContaining('Keep'), findsNothing, reason: 'kept');
    expect(running, findsOneWidget, reason: 'the rest runs on');

    // Set 2 rests its own 2:30: Keep writes that one.
    s.rest.skip();
    await tester.tap(find.text('Log set 2'));
    await tester.pump();
    expect(s.rest.totalSeconds, 150);
    await tester.tap(find.bySemanticsLabel('15 seconds more rest'));
    await tester.pump();
    await tester.tap(find.text('Keep 2:45'));
    await tester.pump();
    expect(find.text('Back Squat rest after set 2 is 2:45 for this workout.'), findsOneWidget);
    expect(squat.rest.overrideFor(2), 165);
    expect(squat.restSeconds, 75);
    expect(s.app.routines.itemsFor(testRoutine.id).single.rest.overrideFor(2), 150,
        reason: 'the routine changes only from the summary');
    s.rest.skip();
  });

  testWidgets("a Beginner's ±15 changes this rest only: no Keep", (tester) async {
    final s = await pumpSession(tester, prefs: {'training.level': 'beginner'});
    await tester.tap(find.text('Log set 1'));
    await tester.pump();
    await tester.tap(find.bySemanticsLabel('15 seconds less rest'));
    await tester.pump();
    expect(find.textContaining('Keep'), findsNothing);
    expect(find.bySemanticsLabel('Skip rest'), findsOneWidget, reason: '±15 and Skip stay (§3.14)');
    expect(s.controller.exercises.single.restSeconds, 90);
    s.rest.skip();
  });

  // At 390 dp: on a 360 dp phone the effort row's seven RPE chips are
  // 47 dp wide (P3 keeps them at 44 dp at least); the panel's own buttons
  // are 48 dp there too (checked below and in session_layout_test).
  testWidgets('every state meets the tap-target and label guidelines', (tester) async {
    final semantics = tester.ensureSemantics();
    final time = FakeClock();
    await time.run(() async {
      final s = await pumpSession(tester);
      Future<void> check(String state) async {
        for (final g in [androidTapTargetGuideline, iOSTapTargetGuideline, labeledTapTargetGuideline]) {
          await expectLater(tester, meetsGuideline(g), reason: '$state: ${g.description}');
        }
      }

      await tester.tap(find.text('Log set 1'));
      await tester.pump();
      await tester.tap(find.bySemanticsLabel('15 seconds less rest'));
      await tester.pump();
      expect(find.text('Keep 1:15'), findsOneWidget);
      await check('running, with Keep');
      for (final label in ['15 seconds less rest', '15 seconds more rest', 'Skip rest']) {
        final size = tester.getSize(find.bySemanticsLabel(label));
        expect(size.width >= 48 && size.height >= 48, isTrue, reason: '$label is $size');
      }
      await tester.pump(const Duration(seconds: 80));
      expect(overtime, findsOneWidget);
      await check('overtime');
      await tester.tap(find.text('Log set 2'));
      await tester.pump();
      s.rest.skip();
      await tester.tap(find.text('Log set 3'));
      await tester.pump();
      expect(workoutDone, findsOneWidget);
      await check('all sets done');
    });
    semantics.dispose();
  });

  testWidgets('the app going away shows the lock-screen countdown; coming back hides it', (tester) async {
    final s = await pumpSession(tester);
    await tester.tap(find.text('Log set 1'));
    await tester.pump();
    expect(s.alerts.ongoing, isNull, reason: 'in front, the panel is the countdown');
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    expect(s.alerts.ongoing?.title, 'Resting · Back Squat');
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    expect(s.alerts.ongoing, isNull);
    expect(s.alerts.ongoingCalls, ['show 90s Resting · Back Squat', 'hide']);
    s.rest.skip();
  });

  testWidgets('at zero in front: three heavy pulses and "Rest over" for a screen reader', (tester) async {
    final haptics = <String>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'HapticFeedback.vibrate') haptics.add(call.arguments as String);
      return null;
    });
    addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));
    final time = FakeClock();
    await time.run(() async {
      await pumpSession(tester);
      await tester.tap(find.text('Log set 1'));
      await tester.pump();
      tester.takeAnnouncements();
      haptics.clear();
      await tester.pump(const Duration(seconds: 90));
      await tester.pump(const Duration(seconds: 1));
      expect(haptics.where((h) => h == 'HapticFeedbackType.heavyImpact'), hasLength(3));
      expect(tester.takeAnnouncements().map((a) => a.message),
          contains('Rest over. Next: Back Squat · Set 2 · 5 × 100 kg'));
    });
  });

  for (final state in ['running', 'Keep', 'overtime', 'all sets done', 'timers off']) {
    testWidgets('nothing overflows at text scale 2.0 on a 360×640 phone: $state', (tester) async {
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final time = FakeClock();
      await time.run(() async {
        final s = await pumpSession(tester,
            size: small, prefs: {if (state == 'timers off') 'settings.restTimersEnabled': false});
        switch (state) {
          case 'running':
            await tester.tap(find.byType(LogSetButton));
            await tester.pump();
            expect(running, findsOneWidget);
          case 'Keep':
            await tester.tap(find.byType(LogSetButton));
            await tester.pump();
            await tester.tap(find.bySemanticsLabel('15 seconds more rest'));
            await tester.pump();
            expect(find.text('Keep 1:45'), findsOneWidget);
          case 'overtime':
            await tester.tap(find.byType(LogSetButton));
            await tester.pump(const Duration(seconds: 100));
            expect(overtime, findsOneWidget);
          case 'all sets done':
            for (var n = 0; n < 3; n++) {
              s.controller.logRow(s.controller.exercises.single, (setNumber: n + 1, side: null));
              await tester.pump();
            }
            s.rest.skip();
            await tester.pump();
            expect(workoutDone, findsOneWidget);
          case 'timers off':
            await tester.tap(find.byType(LogSetButton));
            await tester.pump();
            expect(timersOff, findsOneWidget);
        }
        // Grown with the text, never under its least height.
        final panel = find.byType(RestTimerBar);
        expect(tester.getSize(panel).height, greaterThanOrEqualTo(RestTimerBar.minHeight));
        expect(tester.getRect(find.byType(DockSurface)).bottom, lessThanOrEqualTo(small.height));
        s.rest.skip();
        // A RenderFlex overflow would have failed the test by now.
      });
    });
  }

  testWidgets('with a text keyboard up, the rest is one line above it: −15 · 02:11 · +15 · Skip',
      (tester) async {
    final s = await pumpSession(tester, size: small);
    await tester.tap(find.text('Log set 1'));
    await tester.pump();
    expect(compact, findsNothing);

    tester.view.viewInsets = const FakeViewPadding(bottom: 300 * 3);
    addTearDown(tester.view.resetViewInsets);
    await tester.pump();
    expect(compact, findsOneWidget);
    expect(running, findsNothing);
    expect(find.text('01:30'), findsOneWidget);
    final line = tester.getRect(compact);
    expect(line.height, lessThanOrEqualTo(56), reason: 'one 48 dp line');
    expect(line.bottom, lessThanOrEqualTo(small.height - 300), reason: 'above the keys');
    expect(find.byType(LogSetButton).hitTestable(), findsNothing, reason: 'the dock waits behind the keys');
    await tester.tap(find.bySemanticsLabel('15 seconds more rest'));
    await tester.pump();
    expect(find.text('01:45'), findsOneWidget);

    // Past zero: Go and Done.
    s.rest.adjust(-100);
    s.rest.start(1);
    await tester.pump(const Duration(seconds: 3));
    expect(s.rest.isOvertime, isTrue);
    expect(find.text('Go · +0:02'), findsOneWidget);
    await tester.tap(find.bySemanticsLabel('Done resting'));
    await tester.pump();
    expect(compact, findsNothing, reason: 'nothing over the keys when not resting');

    tester.view.resetViewInsets();
    await tester.pump();
    expect(find.byType(LogSetButton).hitTestable(), findsOneWidget, reason: 'the dock is back, where it was');
  });
}
