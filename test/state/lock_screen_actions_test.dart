import 'dart:async';
import 'dart:convert';

import 'package:clock/clock.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart' show Database;
import 'package:workout_tracker/db/repositories/session_repository.dart';
import 'package:workout_tracker/models/routine_exercise.dart';
import 'package:workout_tracker/models/set_entry.dart';
import 'package:workout_tracker/models/exercise.dart' show Side;
import 'package:workout_tracker/models/workout_session.dart';
import 'package:workout_tracker/screens/active_session_screen.dart';
import 'package:workout_tracker/screens/main_shell.dart';
import 'package:workout_tracker/screens/workout_launcher.dart';
import 'package:workout_tracker/state/active_session_controller.dart';
import 'package:workout_tracker/services/rest_action_bridge.dart';
import 'package:workout_tracker/services/rest_alert_service.dart';
import 'package:workout_tracker/state/rest_store.dart';
import 'package:workout_tracker/state/rest_timer_controller.dart';
import 'package:workout_tracker/widgets/session/pr_toast.dart';

import '../support/fake_notifications.dart';
import '../support/harness.dart';
import '../support/workout_menu.dart';

/// The lock screen's rest buttons reaching the workout (roadmap P7):
/// Complete set, +15 and Skip on the countdown act through `LiveWorkout` on
/// the workout on screen or minimised; a stale tap (another rest, another
/// workout) is dropped; taps kept while the app was closed are replayed
/// when the workout opens, the set logged when it was tapped.
void main() {
  void lifecycle(WidgetTester tester, List<AppLifecycleState> states) {
    for (final state in states) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }
  }

  const leave = [AppLifecycleState.inactive, AppLifecycleState.hidden, AppLifecycleState.paused];
  const comeBack = [AppLifecycleState.hidden, AppLifecycleState.inactive, AppLifecycleState.resumed];

  Future<List<SetEntry>> stored(SessionHarness s) =>
      s.app.sessions.getSetsForSession(s.controller.session.id);

  /// An open freeform workout `open` the app was killed in: Back Squat set
  /// 1 logged [setAgo] ago, started [startedAgo] ago, last active
  /// [activeAgo] ago (FakeClock's time).
  Future<void> Function(Database db) openWorkout({
    Duration startedAgo = const Duration(minutes: 10),
    Duration setAgo = const Duration(minutes: 1),
    Duration? activeAgo,
  }) =>
      (db) async {
        final now = FakeClock.defaultStart;
        final repo = SessionRepository(db);
        await repo.insertSession(WorkoutSession(
          id: 'open',
          date: now.subtract(startedAgo),
          durationSeconds: 0,
          lastActiveAt: activeAgo == null ? null : now.subtract(activeAgo),
        ));
        await repo.insertSet(SetEntry(
            id: 'set-1',
            sessionId: 'open',
            exerciseId: 'seed-back-squat',
            actualReps: 5,
            actualWeight: 100,
            setNumber: 1,
            loggedAt: now.subtract(setAgo)));
      };

  /// Back Squat's rest after set 1, as a killed run left it.
  String restLeft({required DateTime endsAt, int totalSeconds = 90}) => jsonEncode(RestSnapshot(
        sessionId: 'open',
        phase: RestPhase.running,
        totalSeconds: totalSeconds,
        endsAt: endsAt,
        title: 'Back Squat',
        next: 'Back Squat · Set 2 · 5 × 100 kg',
      ).toJson());

  /// Opens the workout `open` from Home, as the lifter does after a kill;
  /// its screen's rest timer.
  Future<RestTimerController> reopen(WidgetTester tester, AppHarness app) async {
    unawaited(resumeWorkout(tester.element(find.byType(MainShell)), app.history.inProgress.single));
    await tester.pumpAndSettle();
    final screen = find.byType(ActiveSessionScreen);
    return tester
        .element(find.descendant(of: screen, matching: find.byType(Scaffold)).first)
        .read<RestTimerController>();
  }

  ActiveSessionController shown(WidgetTester tester) =>
      tester.widget<ActiveSessionScreen>(find.byType(ActiveSessionScreen)).controller;

  testWidgets('the countdown offers Complete set, +15 and Skip, for this rest', (tester) async {
    final s = await pumpSession(tester);
    await tester.tap(find.text('Log set 1'));
    await tester.pump();
    lifecycle(tester, leave);
    final ongoing = s.alerts.ongoing!;
    expect([for (final (kind, label) in ongoing.actions) '${kind.id}:$label'],
        ['complete:Complete set', 'plus15:+15', 'skip:Skip']);
    expect(ongoing.target!.sessionId, s.controller.session.id);
    expect(ongoing.target!.generation, s.rest.generation);
    expect(ongoing.target!.endsAt, s.rest.endsAt);
    expect(ongoing.body, 'Next: Back Squat · Set 2 · 5 × 100 kg');
    // iOS's alert: Complete set, for the same rest.
    expect(s.alerts.end!.canComplete, isTrue);
    expect(s.alerts.end!.target, ongoing.target);
    lifecycle(tester, comeBack);
    s.rest.skip();
  });

  testWidgets('Complete set logs the next set as shown and starts its rest, with the app away', (tester) async {
    final s = await pumpSession(tester);
    await tester.tap(find.text('Log set 1'));
    await tester.pump();
    lifecycle(tester, leave);
    final before = s.rest.generation;

    s.alerts.tapOngoing(RestActionKind.complete);
    await tester.pump();
    final squat = s.controller.exercises.single;
    expect(squat.sets.map((e) => e.setNumber), [1, 2]);
    expect((squat.sets.last.actualReps, squat.sets.last.actualWeight), (5, 100.0));
    expect(await stored(s), hasLength(2), reason: 'written by the main isolate, as the dock writes');
    expect(s.rest.isRunning, isTrue);
    expect(s.rest.generation, greaterThan(before));
    // The countdown follows: the new rest, for set 3.
    expect(s.alerts.ongoing!.body, 'Next: Back Squat · Set 3 · 5 × 100 kg');
    expect(s.alerts.ongoing!.target!.generation, s.rest.generation);
    expect(s.alerts.end!.inApp, isFalse, reason: 'still away: the heads-up channel');

    lifecycle(tester, comeBack);
    await tester.pump();
    expect(find.text('Log set 3'), findsOneWidget);
    s.rest.skip();
  });

  testWidgets('a record logged with Complete set is celebrated once the lifter is back, not while away (F264)',
      (tester) async {
    final haptics = <String>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'HapticFeedback.vibrate') haptics.add(call.arguments as String);
      return null;
    });
    addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));
    final s = await pumpSession(tester, beforeStart: (app) async {
      final date = FakeClock.defaultStart.subtract(const Duration(days: 7));
      await app.sessions.insertSession(WorkoutSession(
          id: 'last-week', date: date, durationSeconds: 3600, finishedAt: date.add(const Duration(hours: 1))));
      await app.sessions.insertSet(SetEntry(
          id: 'last-week-1',
          sessionId: 'last-week',
          exerciseId: 'seed-back-squat',
          actualReps: 5,
          actualWeight: 100,
          setNumber: 1,
          loggedAt: date));
      await app.history.load();
    });
    final squat = s.controller.exercises.single;
    await tester.tap(find.text('Log set 1'));
    await tester.pump();
    s.controller.updateDraft(squat, weight: 105);
    lifecycle(tester, leave);
    tester.takeAnnouncements();
    haptics.clear();

    s.alerts.tapOngoing(RestActionKind.complete);
    await tester.pump();
    expect(squat.prEntryIds, contains(squat.sets.last.id), reason: '105 × 5 beats 100 × 5');
    expect(find.byType(PrToast), findsNothing);
    expect(haptics, isNot(contains('HapticFeedbackType.heavyImpact')));

    lifecycle(tester, comeBack);
    await tester.pump();
    expect(find.byType(PrToast), findsOneWidget);
    expect(haptics, contains('HapticFeedbackType.heavyImpact'));
    expect(tester.takeAnnouncements().map((a) => a.message),
        contains(startsWith('Personal record, Back Squat: best estimated one-rep max')));

    // Once: leaving and coming back again celebrates nothing more. (The
    // toast's clock starts on the frame after the app came back.)
    for (var i = 0; i < 4; i++) {
      await tester.pump(PrToast.hold);
    }
    await tester.pump();
    expect(find.byType(PrToast), findsNothing);
    haptics.clear();
    lifecycle(tester, leave);
    lifecycle(tester, comeBack);
    await tester.pump();
    expect(find.byType(PrToast), findsNothing);
    expect(haptics, isNot(contains('HapticFeedbackType.heavyImpact')));
    s.rest.skip();
  });

  // A superset (logging.md §15.4): Back Squat then Leg Press, a set of
  // each, then the leg press rests its own 2:00.
  const squatA = RoutineExercise(
      id: 'item-squat', routineId: 'routine-legs', exerciseId: 'seed-back-squat', targetSets: 3, targetReps: 5,
      targetWeight: 100, orderInRoutine: 0, restSeconds: 90, supersetGroup: 0);
  const pressA = RoutineExercise(
      id: 'item-press', routineId: 'routine-legs', exerciseId: 'seed-leg-press', targetSets: 3, targetReps: 10,
      targetWeight: 160, orderInRoutine: 1, restSeconds: 120, supersetGroup: 0);

  testWidgets("in a superset, Complete set on the round's first member starts no rest: the next member is next; "
      "on the member that ends the round, that member's own rest runs", (tester) async {
    final s = await pumpSession(tester, items: const [squatA, pressA]);
    final c = s.controller;
    final [squat, press] = c.exercises;
    await tester.tap(find.text('Log set 1'));
    await tester.pump();
    expect(s.rest.isRunning, isFalse, reason: 'straight on to the leg press');
    await tester.tap(find.text('Log set 1'));
    await tester.pump();
    // The round's end: the leg press's own rest, the squat next.
    expect(s.rest.totalSeconds, 120);
    lifecycle(tester, leave);
    expect(s.alerts.ongoing!.body, 'Next: Back Squat · Set 2 · 5 × 100 kg');

    s.alerts.tapOngoing(RestActionKind.complete);
    await tester.pump();
    expect(squat.sets.map((e) => e.setNumber), [1, 2]);
    expect(squat.sets.last.supersetGroup, isNotNull);
    final written = await stored(s);
    expect(written.where((e) => e.exerciseId == 'seed-back-squat').map((e) => e.supersetGroup),
        everyElement(squat.supersetGroup), reason: 'logged in its superset');
    expect(s.rest.isActive, isFalse, reason: 'no rest before the leg press: the countdown it ended is gone');
    // The workout takes its place, as the iOS card shows it between rests.
    final between = s.alerts.ongoing!;
    expect((between.isWorkout, between.title), (true, 'Leg Press'));
    expect(between.body, contains('10 × 160 kg'), reason: 'the set that is next, as the iOS card says it');
    expect([for (final (kind, _) in between.actions) kind], [RestActionKind.complete]);
    expect(between.target!.generation, s.rest.generation, reason: 'for the set logged since');
    expect(s.app.settings.rest.loadSnapshot(), isNull, reason: 'the stored rest ended with it');
    expect(identical(c.focusedExercise, press), isTrue);

    // A rest started by hand before the leg press: Complete set logs it, the
    // round's end, and the leg press rests its own.
    lifecycle(tester, comeBack);
    await tester.pump();
    await tapWorkoutMenu(tester, 'Start rest');
    await tester.pump();
    lifecycle(tester, leave);
    expect(s.alerts.ongoing!.body, 'Next: Leg Press · Set 2 · 10 × 160 kg');
    s.alerts.tapOngoing(RestActionKind.complete);
    await tester.pump();
    expect(press.sets.map((e) => e.setNumber), [1, 2]);
    expect(s.rest.isRunning, isTrue);
    expect(s.rest.totalSeconds, 120, reason: "the leg press's own rest");
    expect(s.alerts.ongoing!.body, 'Next: Back Squat · Set 3 · 5 × 100 kg');
    expect(identical(c.focusedExercise, squat), isTrue, reason: 'back to the first member');
    lifecycle(tester, comeBack);
    s.rest.skip();
  });

  testWidgets("after a kill, in a superset: a kept Complete set on the round's first member is replayed with no "
      'rest, and the rest it ended stays ended', (tester) async {
    final time = FakeClock();
    await time.run(() async {
      final now = FakeClock.defaultStart;
      final ends = now.add(const Duration(seconds: 30));
      final tapped = now.subtract(const Duration(seconds: 5));
      final complete = RestAction(
        kind: RestActionKind.complete,
        target: RestActionTarget(sessionId: 'open', generation: 7, endsAt: ends),
        at: tapped,
      );
      final app = await pumpApp(tester, prefs: {
        RestStore.activeKey: jsonEncode(RestSnapshot(
          sessionId: 'open',
          phase: RestPhase.running,
          totalSeconds: 120,
          endsAt: ends,
          title: 'Leg Press',
          next: 'Back Squat · Set 2 · 5 × 100 kg',
        ).toJson()),
        RestStore.generationKey: 7,
        RestStore.actionQueueKey: [jsonEncode(complete.toJson())],
      }, seed: (db) async {
        // A freeform superset, from its sets alone: a squat then a leg
        // press, the round ending on the leg press.
        final repo = SessionRepository(db);
        await repo.insertSession(
            WorkoutSession(id: 'open', date: now.subtract(const Duration(minutes: 10)), durationSeconds: 0));
        await repo.insertSet(SetEntry(
            id: 'squat-1', sessionId: 'open', exerciseId: 'seed-back-squat', actualReps: 5, actualWeight: 100,
            setNumber: 1, supersetGroup: 0, loggedAt: now.subtract(const Duration(minutes: 3))));
        await repo.insertSet(SetEntry(
            id: 'press-1', sessionId: 'open', exerciseId: 'seed-leg-press', actualReps: 10, actualWeight: 160,
            setNumber: 1, supersetGroup: 0, loggedAt: now.subtract(const Duration(minutes: 2))));
      });
      final rest = await reopen(tester, app);
      final c = shown(tester);
      final [squat, press] = c.exercises;
      expect(c.supersetOf(squat)?.label, 'Superset A');
      expect(squat.sets.map((e) => e.setNumber), [1, 2]);
      expect(squat.sets.last.loggedAt, tapped, reason: 'logged when it was tapped');
      final stored = await app.sessions.getSetsForSession('open');
      expect(stored.firstWhere((e) => e.setNumber == 2).supersetGroup, squat.supersetGroup);
      expect(rest.isActive, isFalse, reason: 'no rest before the next member');
      expect(app.settings.rest.loadSnapshot(), isNull);
      expect(app.alerts.ongoing, isNull);
      expect(identical(c.focusedExercise, press), isTrue, reason: 'the leg press is next');
      expect(find.text('Logged 1 set from the lock screen.'), findsWidgets);
    });
  });

  testWidgets('+15 counts each tap once, however often it arrives, even two on one countdown; Skip ends the rest',
      (tester) async {
    final s = await pumpSession(tester);
    await tester.tap(find.text('Log set 1'));
    await tester.pump();
    lifecycle(tester, leave);
    final end = s.rest.endsAt!;
    final tapped = DateTime.now();

    final tap = s.alerts.tapOngoing(RestActionKind.plus15, at: tapped);
    final shown = tap.target;
    await tester.pump();
    expect(s.rest.endsAt, end.add(const Duration(seconds: 15)));
    expect(s.alerts.ongoing!.target!.endsAt, s.rest.endsAt, reason: 'the countdown shows the new end');
    // The same tap again (the port and the queue both had it): applied once.
    s.alerts.tap(tap);
    await tester.pump();
    expect(s.rest.endsAt, end.add(const Duration(seconds: 15)));
    // A second tap on the countdown as it was, before it was posted again
    // (the plugin hands quick taps over together): 15 s more.
    s.alerts.tap(
        RestAction(kind: RestActionKind.plus15, target: shown, at: tapped.add(const Duration(milliseconds: 300))));
    await tester.pump();
    expect(s.rest.endsAt, end.add(const Duration(seconds: 30)));
    // A tap on the updated countdown adds 15 more.
    s.alerts.tapOngoing(RestActionKind.plus15, at: tapped.add(const Duration(seconds: 2)));
    await tester.pump();
    expect(s.rest.endsAt, end.add(const Duration(seconds: 45)));

    s.alerts.tapOngoing(RestActionKind.skip);
    await tester.pump();
    expect(s.rest.isActive, isFalse);
    expect(s.alerts.end, isNull);
    expect(s.alerts.ongoing!.isWorkout, isTrue, reason: 'the workout between rests, with its clock');
    expect(s.controller.exercises.single.sets, hasLength(1), reason: 'Skip logs nothing');
    lifecycle(tester, comeBack);
  });

  testWidgets('a single-side set is completed whole: both sides, then the rest after both', (tester) async {
    final s = await pumpSession(tester);
    await s.app.library.setDetails('seed-back-squat', isUnilateral: true, weakerSide: Side.right);
    await tester.pump();
    for (final side in ['right', 'left']) {
      await tester.tap(find.text('Log set 1, $side side'));
      await tester.pump();
    }
    expect(s.rest.isRunning, isTrue);
    lifecycle(tester, leave);
    // Named as what the tap logs (F240).
    expect(s.alerts.ongoing!.body, 'Next: Back Squat · Set 2, both sides · 5 × 100 kg');

    s.alerts.tapOngoing(RestActionKind.complete);
    await tester.pump();
    await tester.pump();
    final squat = s.controller.exercises.single;
    expect([for (final e in squat.sets) (e.setNumber, e.side)],
        [(1, Side.right), (1, Side.left), (2, Side.right), (2, Side.left)]);
    expect(await stored(s), hasLength(4));
    expect(s.rest.isRunning, isTrue, reason: 'the rest after both sides, still on the lock screen');
    expect(s.alerts.ongoing!.body, 'Next: Back Squat · Set 3, both sides · 5 × 100 kg');
    lifecycle(tester, comeBack);
    s.rest.skip();
  });

  testWidgets("a single-side set's Complete set keeps the rest after both sides for the app away, and All sets "
      'done after the last', (tester) async {
    final s = await pumpSession(tester);
    await s.app.library.setDetails('seed-back-squat', isUnilateral: true, weakerSide: Side.right);
    await tester.pump();
    for (final side in ['right', 'left']) {
      await tester.tap(find.text('Log set 1, $side side'));
      await tester.pump();
    }
    expect(s.rest.isRunning, isTrue);
    expect(s.app.settings.rest.loadSnapshot()!.after, (seconds: 90, workoutDone: false),
        reason: "set 2 is logged whole: its rest, not a first side's none");
    s.rest.skip();
    await tester.pump();
    for (final side in ['right', 'left']) {
      await tester.tap(find.text('Log set 2, $side side'));
      await tester.pump();
    }
    expect(s.rest.isRunning, isTrue);
    expect(s.app.settings.rest.loadSnapshot()!.after, (seconds: null, workoutDone: true), reason: 'set 3 is the last');
    s.rest.skip();
  });

  testWidgets('between sides, or with a side that would be refused, it names one side and logs only that one',
      (tester) async {
    final s = await pumpSession(tester);
    await s.app.library.setDetails('seed-back-squat', isUnilateral: true, weakerSide: Side.right);
    await tester.pump();
    final squat = s.controller.exercises.single;
    // The right side logged in the app; a rest started by hand before the left.
    await tester.tap(find.text('Log set 1, right side'));
    await tester.pump();
    await tapWorkoutMenu(tester, 'Start rest');
    await tester.pump();
    lifecycle(tester, leave);
    expect(s.alerts.ongoing!.body, 'Next: Back Squat · Set 1, left side · 5 × 100 kg');
    s.alerts.tapOngoing(RestActionKind.complete);
    await tester.pump();
    await tester.pump();
    expect([for (final e in squat.sets) (e.setNumber, e.side)], [(1, Side.right), (1, Side.left)]);
    lifecycle(tester, comeBack);
    s.rest.skip();
    await tester.pump();

    // Set 2's left side has 0 reps typed: Complete set can't log it, so it
    // isn't promised.
    s.controller.updateDraft(squat, reps: 0, row: (setNumber: 2, side: Side.left));
    await tapWorkoutMenu(tester, 'Start rest');
    await tester.pump();
    lifecycle(tester, leave);
    expect(s.alerts.ongoing!.body, 'Next: Back Squat · Set 2, right side · 5 × 100 kg');
    s.alerts.tapOngoing(RestActionKind.complete);
    await tester.pump();
    await tester.pump();
    expect([for (final e in squat.sets) (e.setNumber, e.side)],
        [(1, Side.right), (1, Side.left), (2, Side.right)]);
    lifecycle(tester, comeBack);
    s.rest.skip();
  });

  testWidgets('a stale tap is dropped: the set was logged in the app, or it is another workout', (tester) async {
    final s = await pumpSession(tester);
    await tester.tap(find.text('Log set 1'));
    await tester.pump();
    lifecycle(tester, leave);
    final old = s.alerts.ongoing!.target!;
    lifecycle(tester, comeBack);
    await tester.pump();
    // Set 2 logged in the app: a new rest.
    await tester.tap(find.text('Log set 2'));
    await tester.pump();
    lifecycle(tester, leave);

    for (final kind in RestActionKind.values) {
      s.alerts.tap(RestAction(kind: kind, target: old, at: DateTime.now()));
    }
    await tester.pump();
    expect(s.controller.exercises.single.sets, hasLength(2), reason: 'no set 3 from the old countdown');
    expect(s.rest.isRunning, isTrue, reason: "the old Skip doesn't end the new rest");

    final current = s.alerts.ongoing!.target!;
    final elsewhere = RestActionTarget(sessionId: 'another', generation: current.generation, endsAt: current.endsAt);
    s.alerts.tap(RestAction(kind: RestActionKind.complete, target: elsewhere, at: DateTime.now()));
    await tester.pump();
    expect(s.controller.exercises.single.sets, hasLength(2));
    expect(await s.app.settings.rest.loadQueuedActions(), isEmpty,
        reason: 'a workout that is not open is not kept for');
    lifecycle(tester, comeBack);
    s.rest.skip();
  });

  testWidgets('after the last set nothing is completed: a rest by hand offers no Complete set', (tester) async {
    final s = await pumpSession(tester);
    for (var set = 1; set <= 3; set++) {
      await tester.tap(find.text('Log set $set'));
      await tester.pump();
    }
    await tapWorkoutMenu(tester, 'Start rest');
    await tester.pump();
    lifecycle(tester, leave);
    expect([for (final (kind, _) in s.alerts.ongoing!.actions) kind], [RestActionKind.plus15, RestActionKind.skip]);
    expect(s.alerts.end!.canComplete, isFalse);
    // A Complete set tap for this rest anyway (a hand-edited payload): nothing.
    s.alerts.tap(RestAction(kind: RestActionKind.complete, target: s.alerts.ongoing!.target!, at: DateTime.now()));
    await tester.pump();
    expect(s.controller.exercises.single.sets, hasLength(3));
    lifecycle(tester, comeBack);
    s.rest.skip();
  });

  testWidgets('in overtime the countdown keeps Complete set, drops +15 and reads Done', (tester) async {
    await FakeClock().run(() async {
      final s = await pumpSession(tester);
      await tester.tap(find.text('Log set 1'));
      await tester.pump();
      lifecycle(tester, leave);
      await tester.pump(const Duration(seconds: 91));
      expect(s.rest.isOvertime, isTrue);
      expect([for (final (kind, label) in s.alerts.ongoing!.actions) '${kind.id}:$label'],
          ['complete:Complete set', 'skip:Done']);
      s.alerts.tapOngoing(RestActionKind.complete);
      await tester.pump();
      expect(s.controller.exercises.single.sets, hasLength(2));
      expect(s.rest.isRunning, isTrue, reason: 'set 2 starts its own rest');
      lifecycle(tester, comeBack);
      s.rest.skip();
    });
  });

  testWidgets('a minimised workout takes the taps too, and Home shows the set', (tester) async {
    final s = await pumpSession(tester);
    await tester.tap(find.text('Log set 1'));
    await tester.pump();
    final rest = s.rest;
    await tester.tap(find.byTooltip('Minimise workout'));
    await tester.pumpAndSettle();
    expect(find.byType(ActiveSessionScreen), findsNothing);
    lifecycle(tester, leave);

    s.alerts.tapOngoing(RestActionKind.complete);
    await tester.pumpAndSettle();
    expect(s.controller.exercises.single.sets, hasLength(2));
    expect(rest.isRunning, isTrue);
    expect(s.app.history.setsFor(s.controller.session.id), hasLength(2), reason: 'the workout bar reads it back');

    lifecycle(tester, comeBack);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Resume'));
    await tester.pumpAndSettle();
    expect(find.text('Log set 3'), findsOneWidget);
    rest.skip();
  });

  testWidgets("a tap kept while the workout wasn't in memory is replayed when it opens", (tester) async {
    final s = await pumpSession(tester);
    await tester.tap(find.text('Log set 1'));
    await tester.pump();
    await tester.tap(find.byTooltip('Minimise workout'));
    await tester.pumpAndSettle();
    final store = s.app.settings.rest;
    lifecycle(tester, leave);
    // As the background isolate keeps it when the app doesn't answer.
    final tapped = clock.now().subtract(const Duration(seconds: 20));
    await store.queueAction(RestAction(kind: RestActionKind.complete, target: s.alerts.ongoing!.target!, at: tapped));
    lifecycle(tester, comeBack);
    await tester.pumpAndSettle();

    await tester.tap(find.text('Resume'));
    await tester.pump();
    await tester.pump();
    final squat = s.controller.exercises.single;
    expect(squat.sets, hasLength(2));
    expect(squat.sets.last.loggedAt!.millisecondsSinceEpoch, tapped.millisecondsSinceEpoch,
        reason: 'logged when it was tapped, not when it was replayed');
    expect(await store.loadQueuedActions(), isEmpty);
    await tester.pump(const Duration(milliseconds: 100));
    // On every scaffold under the messenger (the tabs' too, under the
    // workout).
    expect(find.text('Logged 1 set from the lock screen.'), findsWidgets);
    expect(s.rest.isRunning, isTrue);
    expect(s.rest.remainingSeconds, inInclusiveRange(69, 70), reason: 'its rest runs from the tap');
    s.rest.skip();
  });

  testWidgets('after a kill: a kept Complete set is replayed into the reopened workout; a stale one is dropped',
      (tester) async {
    final time = FakeClock();
    await time.run(() async {
      final started = FakeClock.defaultStart.subtract(const Duration(minutes: 10));
      final ends = FakeClock.defaultStart.add(const Duration(seconds: 30));
      final target = RestActionTarget(sessionId: 'open', generation: 7, endsAt: ends);
      final tapped = FakeClock.defaultStart.subtract(const Duration(seconds: 5));
      RestAction tap(RestActionKind kind, {int generation = 7}) => RestAction(
            kind: kind,
            target: RestActionTarget(sessionId: 'open', generation: generation, endsAt: ends),
            at: tapped,
          );
      final app = await pumpApp(tester, prefs: {
        RestStore.activeKey: jsonEncode(RestSnapshot(
          sessionId: 'open',
          phase: RestPhase.running,
          totalSeconds: 90,
          endsAt: ends,
          title: 'Back Squat',
          next: 'Back Squat · Set 2 · 5 × 100 kg',
        ).toJson()),
        RestStore.generationKey: target.generation,
        // What the background isolate kept, in order: a stale +15 from an
        // earlier rest, then Complete set on this one.
        RestStore.actionQueueKey: [
          jsonEncode(tap(RestActionKind.plus15, generation: 6).toJson()),
          jsonEncode(tap(RestActionKind.complete).toJson()),
        ],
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
            loggedAt: FakeClock.defaultStart.subtract(const Duration(minutes: 1))));
      });
      unawaited(resumeWorkout(tester.element(find.byType(MainShell)), app.history.inProgress.single));
      await tester.pumpAndSettle();
      final screen = find.byType(ActiveSessionScreen);
      final c = tester.widget<ActiveSessionScreen>(screen).controller;
      final rest =
          tester.element(find.descendant(of: screen, matching: find.byType(Scaffold)).first).read<RestTimerController>();
      final sets = c.exercises.single.sets;
      expect(sets.map((e) => e.setNumber), [1, 2]);
      expect(sets.last.loggedAt, tapped);
      expect(await app.sessions.getSetsForSession('open'), hasLength(2));
      expect(await app.settings.rest.loadQueuedActions(), isEmpty);
      expect(find.text('Logged 1 set from the lock screen.'), findsWidgets);
      // Set 2's rest, from the tap: less the 5 s since.
      expect(rest.isRunning, isTrue);
      expect(rest.remainingSeconds, inInclusiveRange(rest.totalSeconds - 5, rest.totalSeconds - 4));
      expect(rest.generation, greaterThan(7));
      rest.skip();
    });
  });

  testWidgets('after a kill: +15 twice from the lock screen moves the rest 30 s, once, by the time it is reopened',
      (tester) async {
    await FakeClock().run(() async {
      final started = FakeClock.defaultStart.subtract(const Duration(minutes: 10));
      final ends = FakeClock.defaultStart.add(const Duration(seconds: 60));
      final app = await pumpApp(tester, prefs: {
        RestStore.activeKey: jsonEncode(RestSnapshot(
          sessionId: 'open',
          phase: RestPhase.running,
          totalSeconds: 90,
          endsAt: ends,
          title: 'Back Squat',
          next: 'Back Squat · Set 2 · 5 × 100 kg',
        ).toJson()),
        RestStore.generationKey: 7,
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
            loggedAt: FakeClock.defaultStart.subtract(const Duration(seconds: 30))));
      });
      // What the background isolate does for each tap while the app is
      // dead: keep it, then follow it on the lock screen.
      final store = app.settings.rest;
      final os = FakeNotificationsGateway();
      var shown = RestActionTarget(sessionId: 'open', generation: 7, endsAt: ends);
      for (var i = 0; i < 2; i++) {
        final tap = RestAction(
            kind: RestActionKind.plus15, target: shown, at: FakeClock.defaultStart.add(Duration(seconds: i)));
        await store.queueAction(tap);
        await restActionFallback(tap, store: store, alerts: RestAlertService(os));
        shown = RestActionTarget.decode(os.ongoingPayloads[RestAlertService.ongoingId])!;
      }
      final later = ends.add(const Duration(seconds: 30));
      expect(os.pending[RestAlertService.endId], later, reason: 'the alarm already moved');

      unawaited(resumeWorkout(tester.element(find.byType(MainShell)), app.history.inProgress.single));
      await tester.pumpAndSettle();
      final screen = find.byType(ActiveSessionScreen);
      final rest =
          tester.element(find.descendant(of: screen, matching: find.byType(Scaffold)).first).read<RestTimerController>();
      expect(rest.isRunning, isTrue);
      expect(rest.endsAt, later, reason: 'the replay found both taps taken and added nothing');
      expect(rest.totalSeconds, 120);
      expect(await app.settings.rest.loadQueuedActions(), isEmpty);
      expect(find.textContaining('from the lock screen'), findsNothing, reason: 'no set was logged');
      rest.skip();
    });
  });

  testWidgets("launch drops kept taps of a workout that isn't open any more", (tester) async {
    final keep = RestAction(
      kind: RestActionKind.complete,
      target: const RestActionTarget(sessionId: 'open', generation: 3),
      at: DateTime(2026, 1, 5, 17),
    );
    final gone = RestAction(
      kind: RestActionKind.skip,
      target: const RestActionTarget(sessionId: 'gone', generation: 3),
      at: DateTime(2026, 1, 5, 17),
    );
    final app = await pumpApp(tester, prefs: {
      RestStore.actionQueueKey: [jsonEncode(keep.toJson()), 'not json', jsonEncode(gone.toJson())],
    });
    await restColdStart(alerts: app.alerts, store: app.settings.rest, openSessions: {'open'});
    expect(await app.settings.rest.loadQueuedActions(), [keep]);
    expect(app.prefs.getStringList(RestStore.actionQueueKey), hasLength(1), reason: 'the unreadable one goes too');
  });

  testWidgets('after a kill: a kept Skip ends the rest the reopened workout restores', (tester) async {
    await FakeClock().run(() async {
      final ends = FakeClock.defaultStart.add(const Duration(seconds: 60));
      final skip = RestAction(
        kind: RestActionKind.skip,
        target: RestActionTarget(sessionId: 'open', generation: 7, endsAt: ends),
        at: FakeClock.defaultStart.subtract(const Duration(seconds: 5)),
      );
      final app = await pumpApp(tester, prefs: {
        RestStore.activeKey: restLeft(endsAt: ends),
        RestStore.generationKey: 7,
        RestStore.actionQueueKey: [jsonEncode(skip.toJson())],
      }, seed: openWorkout());
      final rest = await reopen(tester, app);
      expect(rest.isActive, isFalse, reason: "it doesn't come back running");
      expect(app.alerts.end, isNull, reason: 'its alarm goes');
      expect(app.alerts.ongoing, isNull);
      expect(app.settings.rest.loadSnapshot(), isNull);
      expect(await app.settings.rest.loadQueuedActions(), isEmpty);
      expect(shown(tester).exercises.single.sets, hasLength(1), reason: 'Skip logs nothing');
      expect(find.textContaining('from the lock screen'), findsNothing);
    });
  });

  testWidgets('after a kill: a Complete set tapped longer ago than its rest is logged then, and no rest runs',
      (tester) async {
    await FakeClock().run(() async {
      // A long rest (12 min, ending in 30 s), its Complete set tapped 10
      // minutes ago: set 2's own rest would have run out long since.
      final ends = FakeClock.defaultStart.add(const Duration(seconds: 30));
      final tapped = FakeClock.defaultStart.subtract(const Duration(minutes: 10));
      final complete = RestAction(
        kind: RestActionKind.complete,
        target: RestActionTarget(
            sessionId: 'open', generation: 7, endsAt: ends, next: 'Back Squat · Set 2 · 5 × 100 kg'),
        at: tapped,
      );
      final app = await pumpApp(tester, prefs: {
        RestStore.activeKey: restLeft(endsAt: ends, totalSeconds: 720),
        RestStore.generationKey: 7,
        RestStore.actionQueueKey: [jsonEncode(complete.toJson())],
      }, seed: openWorkout(startedAgo: const Duration(minutes: 20), setAgo: const Duration(minutes: 11, seconds: 30)));
      final rest = await reopen(tester, app);
      final sets = shown(tester).exercises.single.sets;
      expect(sets.map((e) => e.setNumber), [1, 2]);
      expect(sets.last.loggedAt, tapped, reason: 'logged when it was tapped');
      expect(rest.isActive, isFalse, reason: "the 12-minute rest it ended is over, and set 2's ran out");
      expect(app.alerts.end, isNull);
      expect(app.alerts.ongoing, isNull);
      expect(app.settings.rest.loadSnapshot(), isNull);
      expect(find.text('Logged 1 set from the lock screen.'), findsWidgets);
    });
  });

  testWidgets('a set completed on the lock screen counts as activity: no time away is left out for it',
      (tester) async {
    await FakeClock().run(() async {
      // Last active 35 minutes ago (more than SessionClock.awayLimit), the
      // app killed, then Complete set on the lock screen 10 minutes ago.
      final tapped = FakeClock.defaultStart.subtract(const Duration(minutes: 10));
      final complete = RestAction(
        kind: RestActionKind.complete,
        target: const RestActionTarget(sessionId: 'open', generation: 7, next: 'Back Squat · Set 2 · 5 × 100 kg'),
        at: tapped,
      );
      final app = await pumpApp(tester, prefs: {
        RestStore.generationKey: 7,
        RestStore.actionQueueKey: [jsonEncode(complete.toJson())],
      }, seed: openWorkout(
        startedAgo: const Duration(minutes: 40),
        setAgo: const Duration(minutes: 36),
        activeAgo: const Duration(minutes: 35),
      ));
      await reopen(tester, app);
      final c = shown(tester);
      expect(c.exercises.single.sets, hasLength(2));
      expect(find.textContaining('Paused while you were away'), findsNothing,
          reason: 'the replay ran first: 10 minutes since the set, under the 30-minute limit');
      expect(c.pausedSecondsNow, 0);
      expect((await app.sessions.getSession('open'))!.pausedSeconds, 0);
    });
  });

  testWidgets('a tap the background isolate kept after launch read the preferences is still replayed',
      (tester) async {
    final s = await pumpSession(tester);
    await tester.tap(find.text('Log set 1'));
    await tester.pump();
    await tester.tap(find.byTooltip('Minimise workout'));
    await tester.pumpAndSettle();
    lifecycle(tester, leave);
    // The background isolate's own copy of the preferences writes the tap
    // to the phone; this isolate's copy, read at launch, never sees it.
    final tapped = DateTime.now().subtract(const Duration(seconds: 10));
    final kept = RestAction(kind: RestActionKind.complete, target: s.alerts.ongoing!.target!, at: tapped);
    await SharedPreferencesStorePlatform.instance
        .setValue('StringList', 'flutter.${RestStore.actionQueueKey}', [jsonEncode(kept.toJson())]);
    expect(s.app.prefs.getStringList(RestStore.actionQueueKey), isNull, reason: "this isolate's copy is stale");
    // A tap this isolate keeps meanwhile (for a workout not in memory)
    // doesn't write the other one away.
    final other = RestAction(
        kind: RestActionKind.skip, target: const RestActionTarget(sessionId: 'another', generation: 1), at: tapped);
    await s.app.settings.rest.queueAction(other);
    expect(await s.app.settings.rest.loadQueuedActions(), [kept, other]);
    lifecycle(tester, comeBack);
    await tester.pumpAndSettle();

    await tester.tap(find.text('Resume'));
    await tester.pump();
    await tester.pump();
    expect(s.controller.exercises.single.sets, hasLength(2));
    expect(s.controller.exercises.single.sets.last.loggedAt!.millisecondsSinceEpoch, tapped.millisecondsSinceEpoch);
    expect(await s.app.settings.rest.loadQueuedActions(), [other], reason: "the other workout's tap stays for it");
    s.rest.skip();
  });

  testWidgets('the countdown names the set the workout shows now; Complete set logs that one, an older tap nothing',
      (tester) async {
    final s = await pumpSession(tester);
    await tester.tap(find.text('Log set 1'));
    await tester.pump();
    lifecycle(tester, leave);
    final before = s.alerts.ongoing!.target!;
    expect(before.next, 'Back Squat · Set 2 · 5 × 100 kg');
    lifecycle(tester, comeBack);
    await tester.pump();

    // During the rest: a set added at the end (it is current now), its
    // weight raised.
    final squat = s.controller.exercises.single;
    s.controller.addSet(squat);
    s.controller.updateDraft(squat, weight: 102.5);
    await tester.pump();
    final now = s.controller.nextUpLabel(s.app.settings.unit)!;
    expect(now, startsWith('Back Squat · Set 4'));
    expect(now, endsWith('102.5 kg'));
    lifecycle(tester, leave);
    expect(s.alerts.ongoing!.body, 'Next: $now', reason: 'not the set 2 the rest started with');
    expect(s.alerts.end!.body, 'Next: $now');
    expect(s.alerts.ongoing!.target!.generation, before.generation, reason: 'the same rest');

    // A tap on the countdown as it was before (reaching the app late): not
    // logged, since it named another set.
    s.alerts.tap(RestAction(kind: RestActionKind.complete, target: before, at: DateTime.now()));
    await tester.pump();
    expect(squat.sets, hasLength(1));

    s.alerts.tapOngoing(RestActionKind.complete);
    await tester.pump();
    expect([for (final e in squat.sets) (e.setNumber, e.actualWeight)], [(1, 100.0), (4, 102.5)]);
    lifecycle(tester, comeBack);
    s.rest.skip();
  });

  testWidgets('Complete set on the last set, with the app away: "All sets done" takes the countdown\'s place, '
      'with the workout\'s clock, until the app is back',
      (tester) async {
    final s = await pumpSession(tester);
    for (var set = 1; set <= 2; set++) {
      await tester.tap(find.text('Log set $set'));
      await tester.pump();
    }
    lifecycle(tester, leave);
    s.alerts.tapOngoing(RestActionKind.complete);
    await tester.pump();
    await tester.pump();
    expect(s.controller.exercises.single.sets, hasLength(3));
    expect(s.rest.isActive, isFalse, reason: 'no rest after the last set');
    final done = s.alerts.ongoing!;
    expect((done.isWorkout, done.title, done.body), (true, 'All sets done', 'Open AGAIN to finish the workout.'));
    expect(done.clockStart, s.controller.activeSince, reason: 'the workout\'s clock, as the iOS card shows it');
    expect(done.actions, isEmpty, reason: 'no set left to complete');
    expect(s.alerts.ongoingCalls.last, 'workout All sets done');
    expect(s.alerts.end, isNull);
    lifecycle(tester, comeBack);
    await tester.pump();
    expect(s.alerts.ongoing, isNull, reason: 'gone with the app in front');
  });
}
