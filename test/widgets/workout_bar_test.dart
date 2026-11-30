// The workout-in-progress bar (owner feedback, UX round 2; hevy-reference
// §1.4, H11): "when I start a workout and press the button on the top left
// which closes the workout there is no continue". The chevron only ever
// minimises, a workout with nothing logged too, and the bar above the tab
// bar on every tab is the way back (and to discard it), in place of Home's
// and History's banners.
import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';
import 'package:workout_tracker/db/repositories/session_repository.dart';
import 'package:workout_tracker/models/routine.dart';
import 'package:workout_tracker/models/set_entry.dart';
import 'package:workout_tracker/models/set_type.dart';
import 'package:workout_tracker/models/workout_session.dart';
import 'package:workout_tracker/screens/active_session_screen.dart';
import 'package:workout_tracker/screens/body_screen.dart';
import 'package:workout_tracker/screens/exercise_detail_screen.dart';
import 'package:workout_tracker/screens/exercise_library_view.dart';
import 'package:workout_tracker/screens/history_screen.dart';
import 'package:workout_tracker/screens/home_screen.dart';
import 'package:workout_tracker/screens/main_shell.dart';
import 'package:workout_tracker/screens/routines_screen.dart';
import 'package:workout_tracker/screens/settings_screen.dart';
import 'package:workout_tracker/screens/trends_screen.dart';
import 'package:workout_tracker/screens/workout_launcher.dart';
import 'package:workout_tracker/services/nudge_queue.dart';
import 'package:workout_tracker/services/routine_change_set.dart';
import 'package:workout_tracker/state/active_session_controller.dart';
import 'package:workout_tracker/state/live_workout.dart';
import 'package:workout_tracker/state/rest_store.dart';
import 'package:workout_tracker/state/rest_timer_controller.dart';
import 'package:workout_tracker/state/session_layout_store.dart';
import 'package:workout_tracker/state/settings_controller.dart';
import 'package:workout_tracker/theme/app_palette.dart';
import 'package:workout_tracker/widgets/glass_nav_bar.dart';
import 'package:workout_tracker/widgets/glass_sheet.dart';
import 'package:workout_tracker/widgets/rest_timer_bar.dart';
import 'package:workout_tracker/widgets/session/set_dock.dart';
import 'package:workout_tracker/widgets/workout_bar.dart';
import 'package:workout_tracker/widgets/history_calendar.dart';

import '../support/contrast.dart';
import '../support/fonts.dart';
import '../support/harness.dart';
import '../support/navigation.dart';
import '../support/workout_bar.dart';
import '../support/workouts.dart';

void main() {
  setUpAll(loadAppFonts);

  LiveWorkout live(WidgetTester tester) =>
      tester.element(find.byType(MainShell, skipOffstage: false)).read<LiveWorkout>();

  Future<void> minimise(WidgetTester tester) async {
    await tester.tap(find.byTooltip('Minimise workout'));
    await tester.pumpAndSettle();
    expect(find.byType(ActiveSessionScreen), findsNothing);
  }

  /// Logs set 1 on the workout screen: its 1:30 rest starts.
  Future<void> logSet(WidgetTester tester) async {
    await tester.tap(find.text('Log set 1'));
    await tester.pump();
  }

  Future<void> openTab(WidgetTester tester, String tab) async {
    // History, Trends and Measures are the Progress tab's pages.
    final page = ProgressSegment.values.asNameMap()[tab.toLowerCase()];
    if (page != null) return openProgress(tester, page);
    await tester.tap(find.descendant(of: find.byType(GlassNavBar), matching: find.text(tab)));
    await tester.pumpAndSettle();
  }

  /// An open workout [id] started [ago], with one set, as when the app was
  /// closed on it.
  Future<void> leftOpen(AppHarness app, String id, {required Duration ago, String? name}) async {
    final started = DateTime.now().subtract(ago);
    await app.sessions.insertSession(WorkoutSession(id: id, date: started, durationSeconds: 0, name: name));
    await app.sessions.insertSet(SetEntry(
        id: '$id-1', sessionId: id, exerciseId: 'seed-back-squat', actualReps: 5, actualWeight: 100, setNumber: 1,
      ),
    );
    await app.history.load();
  }

  /// [id]'s saved tables (`SessionLayoutStore`): Back Squat with two rows,
  /// for a past day when [loggedFor].
  Map<String, Object> tables(String id, {DateTime? loggedFor}) => {
        SessionLayoutStore.keyFor(id): jsonEncode(SessionPlan(const [
          PlannedExercise(exerciseId: 'seed-back-squat', rows: [SetType.normal, SetType.normal], restSeconds: 90),
        ], loggedFor: loggedFor)
            .toJson()),
      };

  group('where it shows', () {
    testWidgets('on every tab while a workout is minimised; never over the workout screen', (tester) async {
      final s = await pumpSession(tester);
      await logSet(tester);
      s.rest.skip();
      await minimise(tester);
      for (final (tab, screen) in [
        ('Home', HomeScreen),
        ('Routines', RoutinesScreen),
        ('History', HistoryScreen),
        ('Trends', TrendsScreen),
        ('Measures', BodyScreen),
        ('Home', HomeScreen),
      ]) {
        await openTab(tester, tab);
        expect(find.byType(screen), findsOneWidget);
        expect(workoutBar.hitTestable(), findsOneWidget, reason: 'on $tab');
        expect(workoutBarText(tester), contains('1 set saved'), reason: 'on $tab');
      }

      // Settings (from the drawer) covers the tabs; back on them, it is there.
      await openSettings(tester);
      expect(find.byType(SettingsScreen), findsOneWidget);
      expect(workoutBar, findsNothing);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(workoutBar.hitTestable(), findsOneWidget);

      await resumeFromBar(tester);
      expect(find.byType(ActiveSessionScreen), findsOneWidget);
      expect(workoutBar, findsNothing, reason: 'not on the workout screen');
      expect(live(tester).kept, isNull);
    });

    testWidgets("the owner's case: Start on a Routines card, then the chevron with nothing logged: the bar is "
        'right there on Routines, "No sets yet" and the first-time line; it opens the same workout', (tester) async {
      final app = await pumpApp(tester, prefs: {RestStore.permissionAskedKey: true});
      await app.routines.save(testRoutine, testRoutineItems);
      await openTab(tester, 'Routines');
      await tester.tap(find.descendant(of: find.byType(RoutinesScreen), matching: find.byTooltip('Start workout'),
          ),
        );
      await tester.pumpAndSettle();
      final c = tester.widget<ActiveSessionScreen>(find.byType(ActiveSessionScreen)).controller;
      expect(c.hasEntries, isFalse);
      await minimise(tester);
      expect(find.byType(RoutinesScreen), findsOneWidget, reason: 'where it was started: no tab to switch to');
      expect(workoutBar.hitTestable(), findsOneWidget);
      expect(find.descendant(of: workoutBar, matching: find.text('Legs')), findsOneWidget);
      expect(workoutBarText(tester), contains('No sets yet'));
      expect(find.descendant(of: workoutBar, matching: find.text(WorkoutInProgressBar.hint)), findsOneWidget);
      expect(await app.sessions.getSession(c.session.id), isNotNull, reason: 'not closed for good');
      await resumeFromBar(tester);
      expect(tester.widget<ActiveSessionScreen>(find.byType(ActiveSessionScreen)).controller, same(c));
    });

    testWidgets('Routines › Exercises has it too; focusing the library search (the keyboard up) hides it until '
        'the keyboard goes', (tester) async {
      await pumpSession(tester);
      await minimise(tester);
      await openTab(tester, 'Routines');
      await tester.tap(find.widgetWithText(Tab, 'Exercises'));
      await tester.pumpAndSettle();
      expect(find.byType(ExerciseLibraryView), findsOneWidget);
      expect(workoutBar.hitTestable(), findsOneWidget);
      final search = find.descendant(of: find.byType(ExerciseLibraryView), matching: find.byType(TextField)).first;
      await tester.tap(search);
      tester.view.viewInsets = const FakeViewPadding(bottom: 300 * 3);
      addTearDown(tester.view.resetViewInsets);
      await tester.pumpAndSettle();
      expect(workoutBar, findsNothing);
      await tester.enterText(search, 'squat');
      await tester.pumpAndSettle();
      expect(search.hitTestable(), findsOneWidget, reason: 'the search stays in view');
      expect(workoutBar, findsNothing);
      tester.view.resetViewInsets();
      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pumpAndSettle();
      expect(workoutBar.hitTestable(), findsOneWidget);
    });

    testWidgets("a workout started over another screen (an exercise page's History › Repeat workout): the chevron "
        'goes back to the tabs, where the bar is', (tester) async {
      final app = await pumpApp(tester, prefs: {RestStore.permissionAskedKey: true});
      await logFinished(app, null, ago: const Duration(days: 2));
      unawaited(openExerciseDetail(tester.element(find.byType(MainShell)), app.library.find('seed-back-squat')!,
          tab: ExerciseDetailTab.history,
          ),
        );
      await tester.pumpAndSettle();
      await tester.tap(find.text('100 kg × 5'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Repeat workout'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Repeat workout'));
      await tester.pumpAndSettle();
      final c = tester.widget<ActiveSessionScreen>(find.byType(ActiveSessionScreen)).controller;
      await minimise(tester);
      expect(find.byType(ExerciseDetailScreen), findsNothing, reason: 'the tabs, not the exercise page (no bar there)');
      expect(find.byType(HomeScreen), findsOneWidget);
      expect(workoutBar.hitTestable(), findsOneWidget);
      expect(live(tester).kept, same(c));
    });

    testWidgets("while the minimise is still closing the workout screen the bar waits, so a tap can't open a "
        'second screen on the workout; once it has gone the bar opens it', (tester) async {
      final s = await pumpSession(tester);
      await logSet(tester);
      s.rest.skip();
      await tester.tap(find.byTooltip('Minimise workout'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 120));
      expect(find.byType(ActiveSessionScreen, skipOffstage: false), findsOneWidget, reason: 'still closing');
      expect(live(tester).kept, same(s.controller));
      expect(workoutBar.hitTestable(), findsNothing);
      // A resume asked for meanwhile (a tap on Home's spot, a stale frame):
      // nothing opens on the closing workout.
      unawaited(resumeWorkout(tester.element(find.byType(MainShell, skipOffstage: false)), s.controller.session,
          ),
        );
      await tester.pumpAndSettle();
      expect(find.byType(ActiveSessionScreen), findsNothing);
      expect(live(tester).onScreen, isFalse);
      expect(live(tester).kept, same(s.controller));
      expect(workoutBar.hitTestable(), findsOneWidget);

      await resumeFromBar(tester);
      expect(find.byType(ActiveSessionScreen), findsOneWidget);
      expect(live(tester).onScreenId, s.controller.session.id);
      expect(live(tester).kept, isNull);
    });

    testWidgets('a workout screen on its way out never detaches the one opened since on the same workout',
        (tester) async {
      final s = await pumpSession(tester);
      final keeper = LiveWorkout(s.app.history);
      addTearDown(keeper.dispose);
      final closing = Object();
      final opened = Object();
      unawaited(keeper.attach(s.controller, s.rest, screen: closing));
      unawaited(keeper.attach(s.controller, s.rest, screen: opened));
      keeper.detach(s.controller, screen: closing);
      expect(keeper.onScreenId, s.controller.session.id, reason: 'the open one is still followed');
      keeper.detach(s.controller, screen: opened);
      expect(keeper.onScreen, isFalse);
      await tester.pump();
    });

    testWidgets('a workout left open when the app was closed shows too, and Resume rebuilds it', (tester) async {
      final app = await pumpApp(tester);
      await leftOpen(app, 'open', ago: const Duration(minutes: 20));
      await tester.pumpAndSettle();
      expect(workoutBar, findsOneWidget);
      expect(workoutBarText(tester), allOf(matches(RegExp(r'^(19|20):\d\d · ')), contains('1 set saved')),
          reason: 'its 20 minutes, within the away limit');
      // Started today, unless the test runs in the first 20 minutes after
      // midnight: then it did start yesterday.
      final now = DateTime.now();
      final today = DateUtils.isSameDay(now.subtract(const Duration(minutes: 20)), now);
      expect(workoutBarText(tester), today ? isNot(contains('Started')) : contains('Started yesterday'));
      await resumeFromBar(tester);
      final c = tester.widget<ActiveSessionScreen>(find.byType(ActiveSessionScreen)).controller;
      expect(c.session.id, 'open');
      expect(c.exercises.single.sets, hasLength(1));
      expect(workoutBar, findsNothing);

      // Minimised now: the bar has it in memory.
      await minimise(tester);
      expect(live(tester).kept, same(c));
      expect(workoutBar, findsOneWidget);
    });

    testWidgets('two open workouts: the newest shows; once it is discarded, the other', (tester) async {
      final app = await pumpApp(tester);
      await leftOpen(app, 'older', ago: const Duration(days: 1), name: 'Pull');
      await leftOpen(app, 'newer', ago: const Duration(minutes: 30), name: 'Push');
      await tester.pumpAndSettle();
      expect(find.descendant(of: workoutBar, matching: find.text('Push')), findsOneWidget);
      await discardFromBar(tester);
      expect(find.descendant(of: workoutBar, matching: find.text('Pull')), findsOneWidget);
      expect(workoutBarText(tester), contains('Started yesterday'));
      expect([for (final s in app.history.inProgress) s.id], ['older']);
    });

    testWidgets('a workout put together with nothing logged comes back after the app was closed on it; one '
        'with nothing in it is tidied away', (tester) async {
      final now = DateTime.now();
      final app = await pumpApp(tester, prefs: tables('put'), seed: (db) async {
        final repo = SessionRepository(db);
        // Past the prune's hour of grace (P9: SessionRepository.emptySessionGrace).
        await repo.insertSession(
            WorkoutSession(id: 'put', date: now.subtract(const Duration(minutes: 70)), durationSeconds: 0,
              ),
            );
        await repo.insertSession(
            WorkoutSession(id: 'bare', date: now.subtract(const Duration(minutes: 80)), durationSeconds: 0,
              ),
            );
      });
      expect(await app.sessions.getSession('put'), isNotNull, reason: 'its exercises are kept');
      expect(await app.sessions.getSession('bare'), isNull, reason: 'nothing in it, as before');
      expect([for (final s in app.history.inProgress) s.id], ['put']);
      await tester.pumpAndSettle();
      expect(find.descendant(of: workoutBar, matching: find.text('Freeform workout')), findsOneWidget);
      expect(workoutBarText(tester), contains('No sets yet'));

      await resumeFromBar(tester);
      final c = tester.widget<ActiveSessionScreen>(find.byType(ActiveSessionScreen)).controller;
      expect(c.session.id, 'put');
      expect([for (final e in c.exercises) e.exercise.id], ['seed-back-squat'], reason: 'as it was put together');
      await minimise(tester);
      expect(workoutBar, findsOneWidget);
      await discardFromBar(tester);
      expect(await app.sessions.getSession('put'), isNull);
      expect(app.history.inProgress, isEmpty);
    });

    testWidgets("a past workout left open is named as its header names it: \"Workout on Oct 3\"", (tester) async {
      final app = await pumpApp(tester, prefs: tables('past', loggedFor: DateTime(2026, 10, 3)));
      await leftOpen(app, 'past', ago: const Duration(minutes: 15));
      await tester.pumpAndSettle();
      expect(find.descendant(of: workoutBar, matching: find.text('Workout on Oct 3')), findsOneWidget);
      await tester.tap(find.byKey(WorkoutInProgressBar.discardKey));
      await tester.pumpAndSettle();
      expect(find.text('Discard Workout on Oct 3?'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      await resumeFromBar(tester);
      expect(find.descendant(of: find.byType(ActiveSessionScreen), matching: find.text('Workout on Oct 3')),
          findsOneWidget, reason: 'the same name on the workout');
    });

    testWidgets('hides while the keyboard is up', (tester) async {
      final s = await pumpSession(tester);
      await logSet(tester);
      s.rest.skip();
      await minimise(tester);
      expect(workoutBar, findsOneWidget);
      tester.view.viewInsets = const FakeViewPadding(bottom: 300 * 3);
      addTearDown(tester.view.resetViewInsets);
      await tester.pumpAndSettle();
      expect(workoutBar, findsNothing);
      tester.view.resetViewInsets();
      await tester.pumpAndSettle();
      expect(workoutBar, findsOneWidget);
    });
  });

  group('what it shows', () {
    testWidgets("the rest counting down, then over; the clock ticking; Resume opens the workout as it was, "
        'its rest still running', (tester) async {
      await FakeClock().run(() async {
        final s = await pumpSession(tester);
        final c = s.controller;
        await logSet(tester);
        final rest = s.rest;
        expect(rest.isRunning, isTrue);
        await tester.pump(const Duration(seconds: 20));
        await minimise(tester);
        final first = workoutBarText(tester);
        // The bar comes once the workout screen has gone: a moment more.
        expect(first, matches(RegExp(r'Rest 1:(10|09)')), reason: '1:30, less the 20 s: $first');
        expect(first, contains('1 set saved'));

        await tester.pump(const Duration(seconds: 10));
        await tester.pump();
        expect(workoutBarText(tester), matches(RegExp(r'Rest (1:00|0:59)')), reason: workoutBarText(tester));
        expect(workoutBarText(tester), startsWith('0:3'), reason: 'the clock: ${workoutBarText(tester)}');

        await resumeFromBar(tester);
        final screen = tester.widget<ActiveSessionScreen>(find.byType(ActiveSessionScreen));
        expect(screen.controller, same(c), reason: 'the same workout, not rebuilt');
        expect(s.rest, same(rest), reason: 'the rest it was minimised with');
        expect(find.byKey(RestTimerBar.runningKey), findsOneWidget);
        expect(rest.remainingSeconds, inInclusiveRange(55, 60));

        await minimise(tester);
        await tester.pump(const Duration(seconds: 70));
        await tester.pump();
        expect(workoutBarText(tester), contains('Rest over'));
        rest.skip();
        await tester.pump();
        expect(workoutBarText(tester), isNot(contains('Rest')));
      });
    });

    testWidgets('a paused workout shows paused, its clock stopped', (tester) async {
      await FakeClock().run(() async {
        final s = await pumpSession(tester);
        await logSet(tester);
        s.rest.skip();
        await tester.pump(const Duration(seconds: 45));
        s.controller.pause();
        await minimise(tester);
        final before = workoutBarText(tester);
        expect(before, startsWith('Paused 0:4'), reason: before);
        await tester.pump(const Duration(minutes: 2));
        expect(workoutBarText(tester), before, reason: 'stopped');
      });
    });

    testWidgets('past 30 minutes with nothing done it reads paused, as the workout will count it', (tester) async {
      final time = FakeClock();
      await time.run(() async {
        final s = await pumpSession(tester);
        await logSet(tester);
        s.rest.skip();
        await tester.pump(const Duration(minutes: 5));
        await minimise(tester);
        expect(workoutBarText(tester), startsWith('5:0'));
        await tester.pump(const Duration(minutes: 20));
        expect(workoutBarText(tester), startsWith('25:0'), reason: 'within the away limit it counts');
        time.advance(const Duration(minutes: 20));
        await tester.pump(const Duration(seconds: 1));
        expect(workoutBarText(tester), startsWith('Paused 5:0'), reason: 'the 40 minutes away left out');

        await resumeFromBar(tester);
        expect(find.textContaining('Paused while you were away'), findsOneWidget);
        expect(s.controller.activeSeconds, lessThan(6 * 60));
      });
    });

    testWidgets('a workout with nothing logged is kept: "No sets yet", and Resume finds it as it was',
        (tester) async {
      final s = await pumpSession(tester);
      final c = s.controller;
      await minimise(tester);
      expect(workoutBar, findsOneWidget);
      expect(workoutBarText(tester), contains('No sets yet'));
      expect(await s.app.sessions.getSession(c.session.id), isNotNull, reason: 'not discarded');
      expect(live(tester).kept, same(c));

      await resumeFromBar(tester);
      expect(tester.widget<ActiveSessionScreen>(find.byType(ActiveSessionScreen)).controller, same(c));
      expect(find.text('Log set 1'), findsOneWidget);
    });

    ScrollPosition listPosition(WidgetTester tester) => tester
        .state<ScrollableState>(find.descendant(of: find.byType(ListView), matching: find.byType(Scrollable),
          ),
        )
        .position;

    testWidgets("Resume opens where the lifter was: the fifth exercise's current row in view above the dock, "
        'not the top of the list', (tester) async {
      const ids = [
        'seed-back-squat',
        'seed-leg-press',
        'seed-bench-press',
        'seed-lat-pulldown',
        'seed-overhead-press',
        'seed-bicep-curl',
      ];
      final s = await pumpSession(tester, size: const Size(360, 640), items: [
        for (final (i, id) in ids.indexed)
          testRoutineItems.single.copyWith(id: 'item-$i', exerciseId: id, targetSets: 3, orderInRoutine: i),
      ]);
      final c = s.controller;
      c.logRow(c.exercises.first, (setNumber: 1, side: null));
      c.focusRow(c.exercises[4], (setNumber: 1, side: null));
      await tester.pumpAndSettle();
      await minimise(tester);
      await resumeFromBar(tester);
      expect(listPosition(tester).pixels, greaterThan(0));
      final row = find.descendant(
          of: find.byKey(GlobalObjectKey(c.exercises[4])), matching: find.bySemanticsLabel('Mark set 1 done'));
      final rect = tester.getRect(row);
      final list = tester.getRect(find.byType(ListView));
      expect(rect.top, greaterThanOrEqualTo(list.top), reason: 'below the header');
      expect(rect.bottom, lessThanOrEqualTo(tester.getTopLeft(find.byType(DockSurface)).dy), reason: 'above the dock');
    });

    testWidgets('an empty workout kept on its first exercise opens at the top, the rest-alert card in view',
        (tester) async {
      await pumpSession(tester, firstWorkout: true);
      expect(find.textContaining('Hear when rest is over'), findsOneWidget);
      await minimise(tester);
      await resumeFromBar(tester);
      expect(listPosition(tester).pixels, 0);
      expect(find.textContaining('Hear when rest is over'), findsOneWidget);
    });
  });

  group('the first minimise', () {
    testWidgets('adds "Your workout keeps going. Tap to return." once, until that workout opens', (tester) async {
      final s = await pumpSession(tester);
      expect(s.app.prefs.getBool(NudgeQueue.kWorkoutBarHint), isNull);
      await minimise(tester);
      expect(find.text(WorkoutInProgressBar.hint), findsOneWidget);
      expect(s.app.prefs.getBool(NudgeQueue.kWorkoutBarHint), isTrue);
      await openTab(tester, 'History');
      expect(find.text(WorkoutInProgressBar.hint), findsOneWidget, reason: 'still that minimise');

      await resumeFromBar(tester);
      await minimise(tester);
      expect(workoutBar, findsOneWidget);
      expect(find.text(WorkoutInProgressBar.hint), findsNothing, reason: 'shown once');
    });
  });

  group('Discard', () {
    testWidgets('asks in a glass sheet with its X; the X and Cancel keep the workout', (tester) async {
      final s = await pumpSession(tester);
      await logSet(tester);
      s.rest.skip();
      await minimise(tester);
      await tester.tap(find.byKey(WorkoutInProgressBar.discardKey));
      await tester.pumpAndSettle();
      expect(find.byType(DiscardWorkoutSheet), findsOneWidget);
      expect(find.text('Discard Legs?'), findsOneWidget);
      expect(find.text('Its 1 logged set will be deleted.'), findsOneWidget);
      await tester.tap(find.byType(SheetCloseButton));
      await tester.pumpAndSettle();
      expect(find.byType(DiscardWorkoutSheet), findsNothing);
      expect(workoutBar, findsOneWidget);

      await tester.tap(find.byKey(WorkoutInProgressBar.discardKey));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(workoutBar, findsOneWidget);
      expect(s.app.history.inProgress, hasLength(1));
    });

    testWidgets('the bar goes at once with Undo; Undo brings it back, its rest running again', (tester) async {
      await FakeClock().run(() async {
        final s = await pumpSession(tester);
        final c = s.controller;
        await logSet(tester);
        final rest = s.rest;
        await minimise(tester);
        await discardFromBar(tester, commit: false);
        expect(workoutBar, findsNothing);
        expect(find.text('Discarded Legs.'), findsOneWidget);
        expect(rest.isPaused, isTrue, reason: 'no alert for a workout on its way out');
        expect(s.alerts.pending, isNull);
        expect(await s.app.sessions.getSession(c.session.id), isNotNull, reason: 'not yet');

        await tester.tap(find.text('Undo'));
        await tester.pumpAndSettle();
        expect(workoutBar, findsOneWidget);
        expect(rest.isRunning && !rest.isPaused, isTrue);
        expect(s.alerts.pending, isNotNull);
        expect(live(tester).kept, same(c));
        await waitOutUndo(tester);
        expect(await s.app.sessions.getSession(c.session.id), isNotNull, reason: 'Undo kept it');

        await resumeFromBar(tester);
        expect(tester.widget<ActiveSessionScreen>(find.byType(ActiveSessionScreen)).controller, same(c));
        s.rest.skip();
      });
    });

    testWidgets('once the Undo runs out the workout is deleted, its rest and tables with it', (tester) async {
      final s = await pumpSession(tester);
      final id = s.controller.session.id;
      await logSet(tester);
      await minimise(tester);
      await discardFromBar(tester);
      expect(workoutBar, findsNothing);
      expect(await s.app.sessions.getSession(id), isNull);
      expect(await s.app.sessions.getSetsForSession(id), isEmpty);
      expect(s.app.history.inProgress, isEmpty);
      expect(live(tester).kept, isNull);
      expect(s.app.settings.sessionLayouts.load(id), isNull);
      expect(s.alerts.calls.last, 'cancel');
    });

    testWidgets('a workout left open when the app was closed: deleted, and a rest launch kept for it stops',
        (tester) async {
      final ends = DateTime.now().add(const Duration(minutes: 1));
      final app = await pumpApp(tester, prefs: {
        RestStore.activeKey:
            jsonEncode(RestSnapshot(sessionId: 'open', phase: RestPhase.running, totalSeconds: 90, endsAt: ends,
              ),
            ),
      });
      await leftOpen(app, 'open', ago: const Duration(minutes: 10));
      await tester.pumpAndSettle();
      await discardFromBar(tester);
      expect(workoutBar, findsNothing);
      expect(await app.sessions.getSession('open'), isNull);
      expect(app.history.inProgress, isEmpty);
      expect(app.prefs.getString(RestStore.activeKey), isNull, reason: 'its rest went with it');
      expect(app.alerts.pending, isNull);
    });

    testWidgets("another workout's rest left by an earlier run stays", (tester) async {
      final ends = DateTime.now().add(const Duration(minutes: 1));
      final app = await pumpApp(tester, prefs: {
        RestStore.activeKey:
            jsonEncode(RestSnapshot(sessionId: 'other', phase: RestPhase.running, totalSeconds: 90, endsAt: ends,
            ),
          ),
      });
      await leftOpen(app, 'open', ago: const Duration(minutes: 10));
      await tester.pumpAndSettle();
      await discardFromBar(tester);
      expect(app.prefs.getString(RestStore.activeKey), isNotNull);
    });

    testWidgets("a left-open workout deleted, then a preference failing to clear: it is still gone, not shown "
        'again as if it were there', (tester) async {
      final app = await pumpApp(tester, prefs: tables('open'));
      await leftOpen(app, 'open', ago: const Duration(minutes: 10));
      await tester.pumpAndSettle();
      final inner = SharedPreferencesStorePlatform.instance;
      SharedPreferencesStorePlatform.instance = _FailingRemoves(inner, 'session.order.');
      addTearDown(() => SharedPreferencesStorePlatform.instance = inner);
      await discardFromBar(tester);
      expect(await app.sessions.getSession('open'), isNull);
      expect(app.history.inProgress, isEmpty);
      expect(workoutBar, findsNothing);
      expect(find.text('Couldn\'t discard the workout. Try again.'), findsNothing);
    });

    testWidgets('an empty workout asks too, and goes', (tester) async {
      final s = await pumpSession(tester);
      await minimise(tester);
      await tester.tap(find.byKey(WorkoutInProgressBar.discardKey));
      await tester.pumpAndSettle();
      expect(find.text('Nothing is logged in it yet.'), findsOneWidget);
      await tester.tap(find.text('Discard workout'));
      await tester.pumpAndSettle();
      await waitOutUndo(tester);
      expect(workoutBar, findsNothing);
      expect(await s.app.sessions.getSession(s.controller.session.id), isNull);
    });
  });

  group('finishing or discarding on the workout screen', () {
    testWidgets('Finish takes the bar away', (tester) async {
      final s = await pumpSession(tester);
      await logSet(tester);
      s.rest.skip();
      await minimise(tester);
      await resumeFromBar(tester);
      await tester.tap(find.text('Finish').first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Finish').last);
      await tester.pumpAndSettle();
      await leaveSummary(tester);
      expect(workoutBar, findsNothing);
    });

    testWidgets("the list's Discard workout takes it away", (tester) async {
      final s = await pumpSession(tester);
      await logSet(tester);
      s.rest.skip();
      await minimise(tester);
      await resumeFromBar(tester);
      await discardFromList(tester);
      expect(find.byType(MainShell), findsOneWidget);
      expect(workoutBar, findsNothing);
    });

    testWidgets("the list's Discard asks as the bar's does, and has its Undo: the workout comes back on the bar, "
        'its rest running again', (tester) async {
      await FakeClock().run(() async {
        final s = await pumpSession(tester);
        final c = s.controller;
        await logSet(tester);
        final rest = s.rest;
        await discardFromList(tester, confirm: false);
        expect(find.text('Discard Legs?'), findsOneWidget);
        await tester.tap(find.text('Discard workout').last);
        await tester.pumpAndSettle();
        expect(find.byType(ActiveSessionScreen), findsNothing, reason: 'back to the tabs');
        expect(workoutBar, findsNothing, reason: 'never shown on its way out');
        expect(find.text('Discarded Legs.'), findsOneWidget);
        expect(rest.isPaused, isTrue);
        expect(await s.app.sessions.getSession(c.session.id), isNotNull, reason: 'not yet');

        await tester.tap(find.text('Undo'));
        await tester.pumpAndSettle();
        expect(workoutBar, findsOneWidget);
        expect(rest.isRunning && !rest.isPaused, isTrue);
        expect(live(tester).kept, same(c));
        await waitOutUndo(tester);
        expect(await s.app.sessions.getSession(c.session.id), isNotNull, reason: 'Undo kept it');
        await resumeFromBar(tester);
        expect(tester.widget<ActiveSessionScreen>(find.byType(ActiveSessionScreen)).controller, same(c));
        s.rest.skip();
      });
    });
  });

  group('layout', () {
    testWidgets("never covers a list's end: History's last workout scrolls clear of it", (tester) async {
      final app = await pumpApp(tester);
      for (var d = 1; d <= 8; d++) {
        await logFinished(app, null, ago: Duration(days: d));
      }
      await leftOpen(app, 'open', ago: const Duration(minutes: 5));
      await openTab(tester, 'History');
      final list = find.descendant(of: find.byType(HistoryScreen), matching: find.byType(Scrollable)).first;
      await tester.fling(list, const Offset(0, -4000), 3000);
      await tester.pumpAndSettle();
      final last = tester.getRect(find.byType(HistoryCalendar));
        expect(
          last.bottom, lessThanOrEqualTo(tester.getRect(workoutBar).top),
          reason: 'the calendar ends clear of the workout bar',
        );
      expect(tester.getRect(workoutBar).bottom, lessThanOrEqualTo(tester.getRect(find.byType(GlassNavBar)).top));
    });

    testWidgets("Android's floating Create sits above it", (tester) async {
      final s = await pumpSession(tester);
      await logSet(tester);
      s.rest.skip();
      await minimise(tester);
      await openTab(tester, 'Routines');
      final fab = find.byType(FloatingActionButton);
      expect(fab, findsOneWidget);
      expect(tester.getRect(fab).bottom, lessThanOrEqualTo(tester.getRect(workoutBar).top));
    });

    testWidgets('at 200% on a 360 × 640 phone: nothing overflows, 48 dp targets, the name whole', (tester) async {
      tester.platformDispatcher.textScaleFactorTestValue = 2.0;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final s = await pumpSession(tester, size: const Size(360, 640));
      await logSet(tester);
      s.rest.skip();
      await minimise(tester);
      // A RenderFlex overflow would have failed the test by now.
      expect(workoutBar, findsOneWidget);
      final bar = tester.getRect(workoutBar);
      expect(bar.height, greaterThanOrEqualTo(56));
      // Two short lines, the name and one line of details; the first-time
      // line is said once in a snackbar instead of a row in the bar.
      expect(bar.height, lessThanOrEqualTo(110), reason: '${bar.height}');
      final details = tester.renderObject<RenderParagraph>(
          find.descendant(of: find.byKey(WorkoutInProgressBar.detailsKey), matching: find.byType(RichText),
          ),
        );
      expect(details.maxLines, 1);
      expect(find.descendant(of: workoutBar, matching: find.text(WorkoutInProgressBar.hint)), findsNothing);
      expect(find.widgetWithText(SnackBar, WorkoutInProgressBar.hintSnack), findsOneWidget);
      expect(s.app.prefs.getBool(NudgeQueue.kWorkoutBarHint), isTrue);
      expect(bar.bottom, lessThanOrEqualTo(tester.getRect(find.byType(GlassNavBar)).top));
      final discard = tester.getSize(find.byKey(WorkoutInProgressBar.discardKey));
      expect(discard.width, greaterThanOrEqualTo(48));
      expect(discard.height, greaterThanOrEqualTo(48));
      final name = find.descendant(of: workoutBar, matching: find.text('Legs'));
      expect(tester.renderObject<RenderParagraph>(name).didExceedMaxLines, isFalse);
      await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
      await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
      for (final tab in ['Routines', 'History', 'Trends']) {
        await openTab(tester, tab);
        expect(workoutBar, findsOneWidget, reason: tab);
      }
    });

    testWidgets('with reduced motion it comes and goes without an animation', (tester) async {
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(disableAnimations: true);
      addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
      await pumpSession(tester);
      await minimise(tester);
      final switcher = find.ancestor(of: workoutBar, matching: find.byType(AnimatedSwitcher)).first;
      expect(tester.widget<AnimatedSwitcher>(switcher).duration, Duration.zero);
    });

    testWidgets('without it, a short size and fade', (tester) async {
      await pumpSession(tester);
      await minimise(tester);
      final switcher = find.ancestor(of: workoutBar, matching: find.byType(AnimatedSwitcher)).first;
      expect(tester.widget<AnimatedSwitcher>(switcher).duration, greaterThan(Duration.zero));
    });
  });

  group('screen readers', () {
    testWidgets('one button to resume, read with the name, time and sets; Discard is labelled', (tester) async {
      final semantics = tester.ensureSemantics();
      await FakeClock().run(() async {
        final s = await pumpSession(tester, prefs: {NudgeQueue.kWorkoutBarHint: true});
        await logSet(tester);
        s.rest.skip();
        await tester.pump(const Duration(minutes: 12));
        await minimise(tester);
        final node = find.semantics.byLabel('Workout in progress, Legs, 12 minutes, 1 set saved');
        expect(node, findsOne);
        expect(node.evaluate().single, isSemantics(isButton: true, hasTapAction: true, onTapHint: 'resume',
            ),
          );
        expect(tester.getSemantics(find.byKey(WorkoutInProgressBar.discardKey)),
            isSemantics(tooltip: 'Discard workout', isButton: true, hasTapAction: true,
            ),
          );

        // Its double tap resumes.
        tester.semantics.tap(node);
        await tester.pumpAndSettle();
        expect(find.byType(ActiveSessionScreen), findsOneWidget);
        expect(tester.widget<ActiveSessionScreen>(find.byType(ActiveSessionScreen)).controller, same(s.controller));
      });
      semantics.dispose();
    });

    testWidgets('it says when the workout is resting, and paused', (tester) async {
      final semantics = tester.ensureSemantics();
      await FakeClock().run(() async {
        await pumpSession(tester, prefs: {NudgeQueue.kWorkoutBarHint: true});
        await logSet(tester);
        await minimise(tester);
        expect(find.semantics.byLabel(RegExp(r'^Workout in progress, Legs, under a minute, resting, 1 minute \d+ seconds left, 1 set saved$',
            ),
          ),
            findsOne);
        live(tester).kept!.pause();
        await tester.pump();
        expect(find.semantics.byLabel(RegExp(r'^Workout in progress, Legs, under a minute, paused, 1 set saved$',
            ),
          ),
            findsOne);
        live(tester).keptRest!.skip();
      });
      semantics.dispose();
    });

    testWidgets('on iOS VoiceOver also hears "Double tap to resume"', (tester) async {
      final semantics = tester.ensureSemantics();
      await pumpSession(tester, prefs: {NudgeQueue.kWorkoutBarHint: true});
      await minimise(tester);
      final node = find.semantics.byLabel(RegExp(r'^Workout in progress, Legs, '));
      expect(node.evaluate().single, isSemantics(hint: 'Double tap to resume', isButton: true));
      semantics.dispose();
    }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

    testWidgets('the first-time line is read too', (tester) async {
      final semantics = tester.ensureSemantics();
      await pumpSession(tester);
      await minimise(tester);
      expect(find.semantics.byLabel(RegExp('Your workout keeps going. Tap to return.\$')), findsOne);
      semantics.dispose();
    });
  });

  group('text contrast (4.5:1) in every palette, dark and light', () {
    for (final palette in [...AppPalettes.all, ...AppPalettes.chalk]) {
      testWidgets('${palette.name} (${palette.brightness.name})', (tester) async {
        await FakeClock().run(() async {
          final s = await pumpSession(tester, prefs: {
            'settings.theme': palette.id,
            SettingsController.themeModeKey: palette.brightness.name,
          });
          await logSet(tester);
          await minimise(tester);
          expect(tester.element(workoutBar).palette.id, palette.id);
          expect(workoutBarText(tester), contains('Rest'));
          // Its words at 4.5:1 (the hint's line among them), its glyphs
          // at 3:1, on every surface the palette paints.
          final words = find.descendant(
              of: workoutBar,
              matching: find.byElementPredicate(
                  (e) => e.widget is RichText && e.findAncestorWidgetOfExactType<Icon>() == null,
            ),
          );
          expectReadableText(tester, words, palette);
          for (final icon in find.descendant(of: workoutBar, matching: find.byType(Icon)).evaluate()) {
            final color = (icon.widget as Icon).color ?? IconTheme.of(icon).color!;
            for (final surface in surfaces(palette).entries) {
              expect(contrast(color, surface.value), greaterThanOrEqualTo(3),
                  reason: '${(icon.widget as Icon).icon} on ${surface.key}');
            }
          }
          s.controller.pause();
          await tester.pump();
          expect(workoutBarText(tester), startsWith('Paused'));
          expectReadableText(tester, words, palette);
          live(tester).keptRest!.skip();
        });
      });
    }
  });

  group('a Start while a workout is open asks first (F174)', () {
    Future<void> startFromShell(WidgetTester tester, {Routine? routine}) async {
      unawaited(startWorkout(tester.element(find.byType(MainShell)), routine: routine));
      await tester.pumpAndSettle();
    }

    ActiveSessionController onScreen(WidgetTester tester) =>
        tester.widget<ActiveSessionScreen>(find.byType(ActiveSessionScreen)).controller;

    testWidgets('Start anyway opens the new one; the open one stays in the bar, as before', (tester) async {
      final s = await pumpSession(tester);
      await logSet(tester);
      s.rest.skip();
      await minimise(tester);
      await startFromShell(tester);
      expect(find.byType(StillOpenSheet), findsOneWidget);
      expect(find.text('Legs is still open'), findsOneWidget);
      expect(find.text('1 set saved'), findsOneWidget);
      expect(find.text('Legs stays open in the bar.'), findsOneWidget);
      await tester.tap(find.text('Start a freeform workout anyway'));
      await tester.pumpAndSettle();
      expect(onScreen(tester), isNot(same(s.controller)));
      await minimise(tester);
      expect(find.descendant(of: workoutBar, matching: find.text('Freeform workout')), findsOneWidget,
          reason: 'the one minimised last');
      expect(s.app.history.inProgress.map((w) => w.id), contains(s.controller.session.id));
    });

    testWidgets('Resume gives back the same workout, its rest still running', (tester) async {
      final s = await pumpSession(tester);
      await logSet(tester);
      await minimise(tester);
      final rest = live(tester).keptRest!;
      expect(rest.isRunning, isTrue);
      // The same routine: a second one would be "new".
      await startFromShell(tester, routine: testRoutine);
      expect(find.text('Start a new Legs'), findsOneWidget);
      await tester.tap(find.text('Resume Legs'));
      await tester.pumpAndSettle();
      expect(onScreen(tester), same(s.controller));
      expect(rest.isRunning, isTrue);
      expect(s.app.history.inProgress, hasLength(1), reason: 'no second workout');
      rest.skip();
    });

    testWidgets('Cancel starts nothing', (tester) async {
      final s = await pumpSession(tester);
      s.rest.skip();
      await minimise(tester);
      await startFromShell(tester);
      expect(find.text('No sets yet'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(find.byType(ActiveSessionScreen), findsNothing);
      expect(live(tester).kept, same(s.controller));
      expect(workoutBar, findsOneWidget);
    });

    testWidgets('Discard and start: the open one goes, with Undo, and the new one opens', (tester) async {
      final s = await pumpSession(tester);
      await logSet(tester);
      s.rest.skip();
      await minimise(tester);
      final old = s.controller.session.id;
      await startFromShell(tester);
      await tester.tap(find.text('Discard Legs and start'));
      await tester.pumpAndSettle();
      expect(onScreen(tester), isNot(same(s.controller)));
      expect(find.text('Discarded Legs.'), findsOneWidget);
      await waitOutUndo(tester);
      expect(await s.app.sessions.getSession(old), isNull);
      expect(s.app.history.inProgress.map((w) => w.id), isNot(contains(old)));
    });

    testWidgets('a workout left open when the app closed asks too, saying when it began', (tester) async {
      final app = await pumpApp(tester);
      await leftOpen(app, 'old', ago: const Duration(days: 1), name: 'Push');
      await tester.pumpAndSettle();
      await startFromShell(tester);
      expect(find.byType(StillOpenSheet), findsOneWidget);
      expect(find.text('1 set saved · Started yesterday'), findsOneWidget);
      await tester.tap(find.text('Resume Push'));
      await tester.pumpAndSettle();
      expect(onScreen(tester).session.id, 'old');
    });

    testWidgets("another phone's workout never stops a Start", (tester) async {
      await pumpApp(tester, seed: (db) async {
        final repo = SessionRepository(db);
        await repo.insertSession(WorkoutSession(
          id: 'elsewhere',
          date: DateTime.now().subtract(const Duration(minutes: 20)),
          durationSeconds: 0,
          name: 'Legs',
          deviceId: 'install-other',
        ));
        await repo.insertSet(const SetEntry(
            id: 'elsewhere-1',
            sessionId: 'elsewhere',
            exerciseId: 'seed-back-squat',
            actualReps: 5,
            actualWeight: 100,
            setNumber: 1,
            ),
          );
      });
      expect(find.text('In progress on another phone'), findsOneWidget);
      await startFromShell(tester);
      expect(find.byType(StillOpenSheet), findsNothing);
      expect(find.byType(ActiveSessionScreen), findsOneWidget);
    });

    testWidgets('the sheet fits a 360 × 640 phone at 200% text', (tester) async {
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final s = await pumpSession(tester, size: const Size(360, 640));
      s.rest.skip();
      await minimise(tester);
      await startFromShell(tester);
      expect(find.byType(StillOpenSheet), findsOneWidget);
      await tester.ensureVisible(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    }, variant: const TargetPlatformVariant({TargetPlatform.android, TargetPlatform.iOS}));
  });
}

/// The preferences' store with removals of keys under [prefix] failing,
/// as a full disk would.
class _FailingRemoves extends SharedPreferencesStorePlatform {
  _FailingRemoves(this._inner, this._prefix);

  final SharedPreferencesStorePlatform _inner;
  final String _prefix;

  @override
  Future<bool> remove(String key) =>
      key.contains(_prefix) ? Future.error(StateError('disk full')) : _inner.remove(key);

  @override
  Future<bool> setValue(String valueType, String key, Object value) => _inner.setValue(valueType, key, value);

  @override
  Future<bool> clear() => _inner.clear();

  @override
  Future<Map<String, Object>> getAll() => _inner.getAll();
}
