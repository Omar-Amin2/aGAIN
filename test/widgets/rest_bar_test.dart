import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/models/routine_exercise.dart';
import 'package:workout_tracker/screens/active_session_screen.dart';
import 'package:workout_tracker/screens/workout_summary_screen.dart';
import 'package:workout_tracker/widgets/rest_timer_bar.dart';
import 'package:workout_tracker/widgets/session/set_dock.dart';

import '../support/fonts.dart';
import '../support/harness.dart';
import '../support/workout_menu.dart';

/// The rest panel above the set dock (roadmap §3.9, hevy-reference H7): no
/// panel while idle or with timers off (the header's ⏱ starts a rest), the
/// countdown with −15 / +15 / Skip and "Keep" under its top-edge progress
/// line, overtime, "All sets done", the header's progress line, and Hevy's
/// one-line form over a keyboard or by choice ("Compact rest bar").
void main() {
  setUpAll(loadAppFonts);

  const small = Size(360, 640);

  final running = find.byKey(RestTimerBar.runningKey);
  final overtime = find.byKey(RestTimerBar.overtimeKey);
  final workoutDone = find.byKey(RestTimerBar.workoutDoneKey);
  final compact = find.byKey(RestTimerBar.compactKey);

  /// Back Squat 3 × 5: 1:30 after each set, 2:30 after set 2.
  final squatWithOverride = [
    testRoutineItems.single.copyWith(setRestOverrides: [null, 150]),
  ];

  /// Back Squat 4 × 5 at 1:30.
  final fourSets = [testRoutineItems.single.copyWith(targetSets: 4)];

  /// The header's progress line's height: 0 while not counting down.
  double progressLine(WidgetTester tester) => tester.getSize(find.byKey(RestProgressLine.headerKey)).height;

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
    await tapWorkoutMenu(tester, 'Start rest');
    await tester.pump();
    expect(running, findsOneWidget);
    expect(s.rest.totalSeconds, 150);
    expect(s.alerts.calls.last, 'schedule 150s Back Squat');
    expect(find.text('2:30'), findsOneWidget, reason: 'the countdown');
    s.rest.skip();
  });

  testWidgets("running: the top edge's progress line, the countdown, what comes next, and −15 / +15 / Skip",
      (tester) async {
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
    // H7: a 3 dp accent line along the panel's top edge, drawn over the
    // glass's edge (no height of its own), and a numeral(40) countdown.
    final edge = find.byKey(RestTimerBar.edgeLineKey);
    final glass = tester.getRect(find.byType(DockSurface));
    expect(tester.getRect(edge).top, glass.top, reason: 'on the top edge');
    expect(tester.getSize(edge).height, RestTimerBar.edgeLineHeight);
    final full = tester.getSize(find.descendant(of: edge, matching: find.byType(ColoredBox))).width;
    expect(full, closeTo(glass.width, 1), reason: 'all of it left, at the start');
    expect(tester.getTopLeft(find.byType(RestTimerBar)).dy, tester.getRect(find.byKey(DockGrabber.handleKey)).bottom,
        reason: 'the panel is under the line and the grabber');
    expect(tester.widget<Text>(find.text('1:30')).style!.fontSize, 40);
    expect(tester.getSize(find.byType(RestTimerBar)).height, RestTimerBar.minHeight);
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
    s.rest.adjust(15);
    await tester.pump(const Duration(seconds: 45));
    expect(tester.getSize(find.descendant(of: edge, matching: find.byType(ColoredBox))).width,
        closeTo(glass.width / 2, 1), reason: 'half the rest left');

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

  testWidgets("timers off: a set rests nothing and no panel shows; the header's ⏱ starts the fallback 1:30",
      (tester) async {
    final s = await pumpSession(tester,
        items: [testRoutineItems.single.copyWith(restSeconds: 150)],
        prefs: {'settings.restTimersEnabled': false});
    await tester.tap(find.text('Log set 1'));
    await tester.pump();
    expect(s.rest.isActive, isFalse);
    expect(find.byType(RestTimerBar), findsNothing, reason: "H7: the header's ⏱ only");

    // RestLimits.fallback, not the exercise's 2:30.
    await tapWorkoutMenu(tester, 'Start rest');
    await tester.pump();
    expect(running, findsOneWidget);
    expect(s.rest.totalSeconds, 90);
    await tester.tap(find.bySemanticsLabel('Skip rest'));
    await tester.pump();
    expect(find.byType(RestTimerBar), findsNothing);
  });

  testWidgets("timers off with nothing in focus: the header's ⏱ starts the fallback too", (tester) async {
    final s = await pumpSession(tester, freeform: true, prefs: {'settings.restTimersEnabled': false});
    expect(s.controller.focusedExercise, isNull);
    s.rest.defaultSeconds = 200;
    await tapWorkoutMenu(tester, 'Start rest');
    await tester.pump();
    expect(s.rest.totalSeconds, 90, reason: "RestLimits.fallback, not the lifter's rest");
    s.rest.skip();
  });

  testWidgets("the header's ⏱ always starts a rest, even where the rest that applies is Off", (tester) async {
    // An exercise resting Off, and a default rest of Off from an older
    // build (Settings no longer offers it).
    final s = await pumpSession(tester,
        items: [testRoutineItems.single.copyWith(restSeconds: 0)],
        prefs: {'training.restCompoundSeconds': 0, 'training.restOtherSeconds': 0});
    expect(s.rest.defaultSeconds, 0);
    await tapWorkoutMenu(tester, 'Start rest');
    await tester.pump();
    expect(running, findsOneWidget);
    expect(s.rest.totalSeconds, 90, reason: 'RestLimits.fallback');
    s.rest.skip();
  });

  testWidgets('the final set: no rest, "All sets done" and Finish', (tester) async {
    await FakeClock().run(() async {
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

      // One Finish (owner, 12 Oct): the dock's Log has become it, not "Log set 4".
      expect(find.descendant(of: workoutDone, matching: find.text('Finish')), findsNothing);
      expect(find.text('Log set 4'), findsNothing);
      // Every set is in: no question, the summary has the totals.
      await tester.pump(ActiveSessionScreen.dockFinishGuard);
      await tester.tap(find.text('Finish workout'));
      await tester.pumpAndSettle();
      expect(find.text('Finish workout?'), findsNothing);
      expect(find.byType(WorkoutSummaryScreen), findsOneWidget);
      expect(s.app.history.sessions.single.isFinished, isTrue);
    });
  });

  group("the dock's Finish workout", () {
    Future<SessionHarness> allLogged(WidgetTester tester) async {
      final s = await pumpSession(tester);
      for (var n = 1; n <= 3; n++) {
        await tester.tap(find.text('Log set $n'));
        await tester.pump();
        s.rest.skip();
        await tester.pump();
      }
      expect(find.text('Finish workout'), findsOneWidget);
      return s;
    }

    testWidgets('a double tap on the last set\'s Log logs it and leaves the workout open', (tester) async {
      await FakeClock().run(() async {
        final s = await pumpSession(tester);
        for (var n = 1; n <= 2; n++) {
          await tester.tap(find.text('Log set $n'));
          await tester.pump();
          s.rest.skip();
          await tester.pump();
        }
        await tester.tap(find.text('Log set 3'));
        await tester.pump();
        await tester.tap(find.byType(LogSetButton));
        await tester.pumpAndSettle();
        expect(find.byType(ActiveSessionScreen), findsOneWidget);
        expect(find.text('Finish workout'), findsOneWidget);
        expect(s.controller.exercises.single.sets, hasLength(3));
      });
    });

    testWidgets("the header's Finish still asks, every set in or not", (tester) async {
      await FakeClock().run(() async {
        await allLogged(tester);
        await tester.pump(ActiveSessionScreen.dockFinishGuard);
        await tester.tap(find.text('Finish'));
        await tester.pumpAndSettle();
        expect(find.text('Finish workout?'), findsOneWidget);
      });
    });

    testWidgets('with a screen reader it still asks', (tester) async {
      tester.platformDispatcher.accessibilityFeaturesTestValue = const FakeAccessibilityFeatures(accessibleNavigation: true);
      addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
      await FakeClock().run(() async {
        await allLogged(tester);
        await tester.pump(ActiveSessionScreen.dockFinishGuard);
        await tester.tap(find.text('Finish workout'));
        await tester.pumpAndSettle();
        expect(find.text('Finish workout?'), findsOneWidget);
      });
    });

    testWidgets('a freeform workout with every row in: Finish, the next set above it, and the rest goes on (F164)',
        (tester) async {
      final s = await pumpSession(tester, freeform: true);
      s.controller.addExercise(s.app.library.find('seed-back-squat')!);
      await tester.pumpAndSettle();
      for (var n = 1; n <= 3; n++) {
        await tester.tap(find.text('Log set $n'));
        await tester.pump();
      }
      expect(find.text('Finish workout'), findsOneWidget);
      expect(s.rest.isRunning, isTrue, reason: 'the next exercise may be added yet');
      expect(workoutDone, findsNothing);

      // The set after the last is a tap away; Finish asks, as the workout
      // may go on.
      await tester.tap(find.text('Log set 4 · Back Squat'));
      await tester.pump();
      expect(s.controller.exercises.single.sets, hasLength(4));
      await tester.tap(find.text('Finish workout'));
      await tester.pumpAndSettle();
      expect(find.text('Finish workout?'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();

      // An exercise added brings Log back.
      s.controller.addExercise(s.app.library.find('seed-bicep-curl')!);
      await tester.pumpAndSettle();
      expect(find.text('Finish workout'), findsNothing);
      expect(find.text('Log set 1'), findsOneWidget);
      s.rest.skip();
    });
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
    final semantics = tester.ensureSemantics();
    final s = await pumpSession(tester, items: squatWithOverride);
    final squat = s.controller.exercises.single;
    await tester.tap(find.text('Log set 1'));
    await tester.pump();
    expect(find.textContaining('Keep'), findsNothing, reason: 'nothing changed yet');

    await tester.tap(find.bySemanticsLabel('15 seconds less rest'));
    await tester.pump();
    expect(find.text('Keep 1:15'), findsOneWidget);
    // A screen reader keeps the countdown and what comes next beside Keep.
    expect(find.bySemanticsLabel('Resting, 1 minute 15 seconds left. Next: Back Squat · Set 2 · 5 × 100 kg'),
        findsOneWidget);
    expect(
      tester.getSemantics(find.bySemanticsLabel('Keep 1:15 for this workout')),
      isSemantics(label: 'Keep 1:15 for this workout', isButton: true, hasTapAction: true),
    );
    await tester.pump(const Duration(seconds: 5));
    expect(find.bySemanticsLabel(RegExp(r'^Resting, 1 minute 10 seconds left\.')), findsOneWidget,
        reason: 'and it counts down');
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
    semantics.dispose();
  });

  testWidgets("while resting the header's ⏱ changes this rest: the picker, then Keep offers it to the plan",
      (tester) async {
    final s = await pumpSession(tester, items: squatWithOverride);
    final squat = s.controller.exercises.single;
    await tester.tap(find.text('Log set 1'));
    await tester.pump();
    final generation = s.rest.generation;
    await tapWorkoutMenu(tester, 'Change this rest');
    await tester.pumpAndSettle();
    expect(find.text('This rest'), findsOneWidget);
    await tester.tap(find.widgetWithText(ChoiceChip, '3:00'));
    await tester.pumpAndSettle();
    expect((s.rest.totalSeconds, s.rest.generation), (180, generation), reason: 'the same rest, 3:00 long');
    expect(s.rest.endsAt, s.rest.startedAt!.add(const Duration(seconds: 180)));
    expect(squat.restSeconds, 90, reason: 'this rest only');
    await tester.tap(find.text('Keep 3:00'));
    await tester.pump();
    expect(squat.restSeconds, 180, reason: 'kept, as after a ±15');
    s.rest.skip();
    await tester.pump();
    await tester.tap(find.byKey(workoutMenuKey));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('Start rest'), findsOneWidget, reason: 'idle: the menu starts a rest again');
  });

  testWidgets('Skip by hand can be undone: the rest comes back to its own end, Keep and all, for 5 s',
      (tester) async {
    final s = await pumpSession(tester, items: squatWithOverride);
    final line = find.byKey(RestSkippedLine.lineKey);
    await tester.tap(find.text('Log set 1'));
    await tester.pump();
    await tester.tap(find.bySemanticsLabel('15 seconds more rest'));
    await tester.pump();
    final end = s.rest.endsAt;
    await tester.pump(const Duration(seconds: 20));
    await tester.tap(find.bySemanticsLabel('Skip rest'));
    await tester.pump();
    expect(find.byType(RestTimerBar), findsNothing, reason: 'no panel while idle (H7)');
    expect(line, findsOneWidget);
    expect(find.text('Rest skipped · 1:25 left'), findsOneWidget);
    expect(progressLine(tester), 0);

    await tester.pump(const Duration(seconds: 2));
    await tester.tap(find.text('Undo'));
    await tester.pump();
    expect(running, findsOneWidget);
    expect(line, findsNothing);
    expect(s.rest.endsAt, end, reason: 'its own end: the time it ran on is not handed back');
    expect(find.text('Keep 1:45'), findsOneWidget, reason: 'the +15 is still there to keep');
    expect(s.alerts.end?.endsAt, end, reason: 'its alert again');

    // Its time runs out: the line goes and the rest stays skipped.
    await tester.tap(find.bySemanticsLabel('Skip rest'));
    await tester.pump();
    expect(line, findsOneWidget);
    await tester.pump(const Duration(seconds: 5));
    await tester.pump();
    expect(line, findsNothing);
    expect(s.rest.isActive, isFalse);

    // A set logged while it shows: gone, the new set's rest instead.
    await tester.tap(find.text('Log set 2'));
    await tester.pump();
    await tester.tap(find.bySemanticsLabel('Skip rest'));
    await tester.pump();
    expect(line, findsOneWidget);
    await tester.tap(find.text('Log set 3'));
    await tester.pump();
    expect(line, findsNothing);
    s.rest.skip();
  });

  testWidgets('with a screen reader on, the Undo stays until used; Done in overtime offers none', (tester) async {
    final semantics = tester.ensureSemantics();
    tester.platformDispatcher.accessibilityFeaturesTestValue = FakeAccessibilityFeatures.allOn;
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    final s = await pumpSession(tester, items: fourSets);
    await tester.tap(find.text('Log set 1'));
    await tester.pump();
    await tester.tap(find.bySemanticsLabel('Skip rest'));
    await tester.pump(const Duration(seconds: 10));
    expect(find.byKey(RestSkippedLine.lineKey), findsOneWidget);
    expect(find.bySemanticsLabel(RegExp(r'^Undo the skip: ')), findsOneWidget);
    s.rest.dismissSkipped();
    await tester.pump();

    await tester.tap(find.text('Log set 2'));
    await tester.pump(const Duration(seconds: 91));
    expect(overtime, findsOneWidget);
    await tester.tap(find.bySemanticsLabel('Done resting'));
    await tester.pump();
    expect(s.rest.isActive, isFalse);
    expect(find.byKey(RestSkippedLine.lineKey), findsNothing, reason: 'the rest was over anyway');
    semantics.dispose();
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

  for (final state in ['running', 'Keep', 'overtime', 'all sets done', 'compact']) {
    testWidgets('nothing overflows at text scale 2.0 on a 360×640 phone: $state', (tester) async {
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final time = FakeClock();
      await time.run(() async {
        final s = await pumpSession(tester,
            size: small, prefs: {if (state == 'compact') 'settings.compactRestBar': true});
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
          case 'compact':
            await tester.tap(find.byType(LogSetButton));
            await tester.pump();
            expect(compact, findsOneWidget);
        }
        // Grown with the text, never under its least height.
        final panel = find.byType(RestTimerBar);
        expect(tester.getSize(panel).height,
            greaterThanOrEqualTo(state == 'compact' ? 48 : RestTimerBar.minHeight));
        expect(tester.getRect(find.byType(DockSurface)).bottom, lessThanOrEqualTo(small.height));
        s.rest.skip();
        // A RenderFlex overflow would have failed the test by now.
      });
    });
  }

  testWidgets('"Compact rest bar" in Workout settings: every rest is one line, no keyboard needed',
      (tester) async {
    final s = await pumpSession(tester);
    await tester.scrollUntilVisible(find.text('Workout settings'), 300, scrollable: find.byType(Scrollable).first);
    await tester.tap(find.text('Workout settings'));
    await tester.pumpAndSettle();
    final toggle = find.widgetWithText(SwitchListTile, 'Compact rest bar');
    await tester.scrollUntilVisible(toggle, 100, scrollable: find.byType(Scrollable).last);
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    expect(s.app.prefs.getBool('settings.compactRestBar'), isTrue);
    await tester.tap(find.text('Done'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Log set 1'));
    await tester.pump();
    expect(compact, findsOneWidget);
    expect(running, findsNothing);
    expect(find.text('01:30'), findsOneWidget);
    expect(tester.getSize(compact).height, lessThan(RestTimerBar.minHeight), reason: 'one line, under the panel');
    expect(tester.getRect(compact).bottom, lessThanOrEqualTo(tester.getTopLeft(find.byType(SetDock)).dy),
        reason: 'above the dock, which stays in use');
    expect(find.byType(LogSetButton).hitTestable(), findsOneWidget);
    expect(find.byKey(RestTimerBar.edgeLineKey), findsNothing);
    expect(progressLine(tester), RestProgressLine.height, reason: "the header's line has the progress");
    await tester.tap(find.bySemanticsLabel('Skip rest'));
    await tester.pump();
    expect(find.byType(RestTimerBar), findsNothing);

    // "All sets done" isn't a rest: its own form.
    for (var n = 2; n <= 3; n++) {
      await tester.tap(find.text('Log set $n'));
      await tester.pump();
      s.rest.skip();
      await tester.pump();
    }
    expect(workoutDone, findsOneWidget);
  });

  testWidgets('with a text keyboard up, the rest is one line above it: 02:11 and Skip',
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
    expect(line.height, lessThan(RestTimerBar.minHeight), reason: 'one line');
    expect(line.bottom, lessThanOrEqualTo(small.height - 300), reason: 'above the keys');
    expect(find.byType(LogSetButton).hitTestable(), findsNothing, reason: 'the dock waits behind the keys');
    // No ±15 on the line (workout-ui): the time changes in the rest sheet.
    expect(find.bySemanticsLabel('15 seconds more rest'), findsNothing);
    s.rest.adjust(15);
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
