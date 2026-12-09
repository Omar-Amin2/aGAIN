import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/models/routine_exercise.dart';
import 'package:workout_tracker/screens/active_session_screen.dart';
import 'package:workout_tracker/screens/form_check_screen.dart';
import 'package:workout_tracker/screens/main_shell.dart';
import 'package:workout_tracker/screens/settings_screen.dart';
import 'package:workout_tracker/screens/workout_launcher.dart';
import 'package:workout_tracker/services/prefill_policy.dart';
import 'package:workout_tracker/services/rest_sounds.dart';
import 'package:workout_tracker/widgets/rest_timer_bar.dart';
import 'package:workout_tracker/widgets/rest_timer_settings.dart';
import 'package:workout_tracker/widgets/session/exercise_card.dart';

import '../support/fonts.dart';
import '../support/harness.dart';
import '../support/workout_bar.dart';

/// Minimising the workout and the end of its list (H11), the card's ⋮ menu
/// (H10), and its note edited in place (H12), on the real screen.
void main() {
  setUpAll(loadAppFonts);

  /// Back Squat 3 × 5, then Leg Press 3 × 10.
  final twoExercises = [
    ...testRoutineItems,
    const RoutineExercise(
      id: 'item-leg-press',
      routineId: 'routine-legs',
      exerciseId: 'seed-leg-press',
      targetSets: 3,
      targetReps: 10,
      targetWeight: 160,
      orderInRoutine: 1,
      restSeconds: 90,
    ),
  ];

  /// The cards' exercise names, top to bottom.
  List<String> cards(WidgetTester tester) => [
        for (final c in tester.widgetList<SessionExerciseCard>(find.byType(SessionExerciseCard)))
          c.item.exercise.name,
      ];

  Future<void> openMenu(WidgetTester tester, String exercise) async {
    await tester.tap(find.byTooltip('Options for $exercise'));
    await tester.pumpAndSettle();
  }

  group('minimise (H11)', () {
    testWidgets('the chevron goes back to the tabs; Resume brings the workout back, rest and clock running',
        (tester) async {
      final time = FakeClock();
      await time.run(() async {
        final s = await pumpSession(tester);
        final c = s.controller;
        await tester.tap(find.text('Log set 1'));
        await tester.pump();
        expect(s.rest.isRunning, isTrue);
        await tester.pump(const Duration(seconds: 20));
        final active = c.activeSeconds;

        await tester.tap(find.byTooltip('Minimise workout'));
        await tester.pumpAndSettle();
        expect(find.byType(ActiveSessionScreen), findsNothing);
        expect(find.byType(MainShell), findsOneWidget);
        expect(workoutBar, findsOneWidget, reason: 'the workout bar, above the tab bar');
        expect(workoutBarText(tester), contains('1 set saved'));
        expect(s.alerts.pending, isNotNull, reason: 'the rest goes on, and its alert');

        await tester.pump(const Duration(seconds: 10));
        await resumeFromBar(tester);
        final screen = tester.widget<ActiveSessionScreen>(find.byType(ActiveSessionScreen));
        expect(screen.controller, same(c), reason: 'the same workout, not rebuilt');
        expect(find.byKey(RestTimerBar.runningKey), findsOneWidget, reason: 'its rest kept counting');
        expect(c.exercises.single.sets, hasLength(1));
        expect(c.activeSeconds, greaterThanOrEqualTo(active + 10), reason: 'the clock ran on');
        expect(find.text('Log set 2'), findsOneWidget);
        s.rest.skip();
      });
    });

    testWidgets('a workout no longer in memory comes back from the database as it was left', (tester) async {
      final s = await pumpSession(tester, items: twoExercises);
      final c = s.controller;
      c.moveExercise(1, 0);
      c.addExercise(s.app.library.find('seed-bicep-curl')!);
      await tester.pump();
      await tester.tap(find.text('Log set 1'));
      await tester.pump();
      s.rest.skip();
      await tester.tap(find.byTooltip('Minimise workout'));
      await tester.pumpAndSettle();

      // Another workout opened ends the one kept (one at a time); it has
      // nothing logged, so Finish discards it. The Start asks first (F174).
      unawaited(startWorkout(tester.element(find.byType(MainShell))));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Start a freeform workout anyway'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Finish'));
      await tester.pumpAndSettle();
      expect(find.byType(ActiveSessionScreen), findsNothing);

      await resumeFromBar(tester);
      final back = tester.widget<ActiveSessionScreen>(find.byType(ActiveSessionScreen)).controller;
      expect(back, isNot(same(c)), reason: 'rebuilt from the database');
      expect(cards(tester), ['Leg Press', 'Back Squat', 'Dumbbell Bicep Curl'],
          reason: 'the order, and the exercise added with nothing logged');
      expect(back.exercises[1].sets, hasLength(1), reason: "the squat's set, logged before minimising");
    });

    testWidgets('Back minimises too; nothing is asked', (tester) async {
      final s = await pumpSession(tester);
      await tester.tap(find.text('Log set 1'));
      await tester.pump();
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byType(ActiveSessionScreen), findsNothing);
      expect(find.byType(AlertDialog), findsNothing);
      expect(s.app.history.inProgress.single.id, s.controller.session.id);
      expect((await s.app.sessions.getSession(s.controller.session.id))!.isFinished, isFalse);
    });

    testWidgets("a minimised workout discarded from the bar is ended, its rest alert with it", (tester) async {
      final s = await pumpSession(tester);
      await tester.tap(find.text('Log set 1'));
      await tester.pump();
      await tester.tap(find.byTooltip('Minimise workout'));
      await tester.pumpAndSettle();
      await discardFromBar(tester);
      expect(workoutBar, findsNothing);
      expect(s.alerts.calls.last, 'cancel');
      expect(await s.app.sessions.getSessions(), isEmpty);
    });

    testWidgets('Workout settings at the end of the list re-fill the rows from the routine targets',
        (tester) async {
      final s = await pumpSession(tester);
      s.controller.updateDraft(s.controller.exercises.single, weight: 120);
      await tester.pump();
      final settings = find.text('Workout settings');
      await tester.scrollUntilVisible(settings, 300, scrollable: find.byType(Scrollable).first);
      await tester.ensureVisible(settings);
      await tester.pumpAndSettle();
      await tester.tap(settings);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Day targets'));
      await tester.pumpAndSettle();
      expect(s.app.settings.prefillFrom, PrefillFrom.routineTarget);
      expect(s.controller.prefillFrom, PrefillFrom.routineTarget, reason: 'this workout at once');
      await tester.tap(find.text('Done'));
      await tester.pumpAndSettle();
      expect(s.controller.draftOf(s.controller.exercises.single).weightKg, 120,
          reason: 'a value the lifter set stays');
    });

    Future<void> openWorkoutSettings(WidgetTester tester) async {
      final settings = find.text('Workout settings');
      await tester.scrollUntilVisible(settings, 300, scrollable: find.byType(Scrollable).first);
      await tester.ensureVisible(settings);
      await tester.pumpAndSettle();
      await tester.tap(settings);
      await tester.pumpAndSettle();
    }

    testWidgets("Alert when rest ends turned on here, notifications never allowed: it says so and when they'll be "
        'asked, and asks nothing', (tester) async {
      // Onboarding's "Buzz me" off: alerts off, nothing asked.
      final s = await pumpSession(tester, firstWorkout: true, prefs: {'settings.restAlerts': false});
      s.alerts.notificationsShown = false;
      await openWorkoutSettings(tester);
      expect(find.textContaining("Notifications aren't allowed yet"), findsNothing, reason: 'alerts off: no line');
      await tester.tap(find.text('Alert when rest ends'));
      await tester.pumpAndSettle();
      expect(s.app.settings.restAlerts, isTrue);
      expect(find.textContaining("You'll be asked at the start of your next workout"), findsOneWidget);
      expect(find.text('Allow'), findsNothing);
      expect(s.alerts.permissionRequests, 0, reason: 'nothing asks over a workout');
    });

    testWidgets('blocked in the phone: the line says so, with Open settings, and reads it again after',
        (tester) async {
      final s = await pumpSession(tester);
      s.alerts.notificationsShown = false;
      await openWorkoutSettings(tester);
      const line = "Blocked in the phone's settings, so rest alerts won't show.";
      expect(find.text(line), findsOneWidget);
      s.alerts.notificationsShown = true;
      await tester.tap(find.text('Open settings'));
      await tester.pumpAndSettle();
      expect(s.alerts.settingsOpened, 1);
      expect(s.alerts.permissionRequests, 0);
      expect(find.text(line), findsNothing, reason: 'read again: allowed now');
      expect(find.text('Notifications are on for this app.'), findsOneWidget);
    });

    testWidgets("Rest timer opens Settings' page over the workout: the sound picked there, Back to the sheet; "
        'the timer off ends the rest once; Alert on asks nothing', (tester) async {
      final s = await pumpSession(tester, firstWorkout: true);
      await tester.tap(find.text('Log set 1'));
      await tester.pump();
      final rest = s.rest;
      expect(rest.isRunning, isTrue);
      await openWorkoutSettings(tester);
      await tester.tap(find.text('Rest timer'));
      await tester.pumpAndSettle();
      expect(find.byType(RestTimerSettings), findsOneWidget);
      expect(find.text("For every workout. This exercise's rest is on its card."), findsOneWidget);

      final sound = find.bySemanticsLabel(RegExp(r'^Sound, .*, change$'));
      await tester.ensureVisible(sound);
      await tester.pumpAndSettle();
      await tester.tap(sound);
      await tester.pumpAndSettle();
      await tester.tap(find.descendant(of: find.byType(RestSoundPicker), matching: find.text('Round bell')));
      await tester.pumpAndSettle();
      expect(s.app.settings.restSound, RestSound.roundBell);
      await tester.tap(find.text('Done'));
      await tester.pumpAndSettle();

      // Alert off and on again: no prompt over the workout.
      final alert = find.text('Alert when rest ends');
      await tester.ensureVisible(alert);
      await tester.pumpAndSettle();
      await tester.tap(alert);
      await tester.pumpAndSettle();
      await tester.tap(alert);
      await tester.pumpAndSettle();
      expect(s.app.settings.restAlerts, isTrue);
      expect(s.alerts.permissionRequests, 0);

      final before = s.alerts.calls.length;
      final timer = find.descendant(of: find.byType(RestTimerSettings), matching: find.text('Rest timer'));
      await tester.ensureVisible(timer);
      await tester.pumpAndSettle();
      await tester.tap(timer);
      await tester.pumpAndSettle();
      expect(rest.isActive, isFalse, reason: 'the rest under way ends');
      expect(s.alerts.calls.sublist(before).where((c) => c == 'cancel'), hasLength(1), reason: 'once');

      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.text('Workout settings'), findsWidgets, reason: 'back on the sheet');
      expect(find.byType(RestTimerSettings), findsNothing);
      expect(find.byType(ActiveSessionScreen), findsOneWidget);
    });
  });

  group('the ⋮ menu (H10)', () {
    testWidgets('Reorder exercises moves a card, and the summary gets the order', (tester) async {
      final s = await pumpSession(tester, items: twoExercises);
      await openMenu(tester, 'Back Squat');
      await tester.tap(find.text('Reorder exercises'));
      await tester.pumpAndSettle();
      expect(find.text('Drag by the handle, or hold a line.'), findsOneWidget);

      final handle = find.byIcon(Icons.drag_handle_rounded).last;
      await tester.timedDrag(handle, const Offset(0, -120), const Duration(milliseconds: 600));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Done'));
      await tester.pumpAndSettle();
      expect(cards(tester), ['Leg Press', 'Back Squat']);
      expect(s.controller.finalPlan.exercises.first.exerciseId, 'seed-leg-press');
    });

    testWidgets('Add warm-up sets puts W W W at the top, from 40% of the working weight', (tester) async {
      await pumpSession(tester);
      await openMenu(tester, 'Back Squat');
      await tester.tap(find.text('Add warm-up sets'));
      await tester.pumpAndSettle();
      expect(find.text('W'), findsNWidgets(3));
      expect(find.text('Log warm-up'), findsOneWidget);
      expect(
        tester.getSemantics(find.bySemanticsLabel('Weight')).getSemanticsData().value,
        '40 kilograms',
      );
      await openMenu(tester, 'Back Squat');
      expect(find.text('Add warm-up sets'), findsNothing, reason: 'the ramp is in');
    });

    testWidgets("Replace and the unit row don't share ⇄; the card's ⋮ is the platform's own (F187)", (tester) async {
      await pumpSession(tester);
      expect(find.descendant(of: find.byTooltip('Options for Back Squat'), matching: find.byIcon(Icons.more_vert_rounded)),
          findsOneWidget, reason: '⋮ on Android');
      await openMenu(tester, 'Back Squat');
      Finder rowIcon(String label) => find.descendant(
          of: find.ancestor(of: find.text(label), matching: find.byType(ListTile)), matching: find.byType(Icon));
      final replace = tester.widget<Icon>(rowIcon('Replace exercise')).icon;
      final unit = tester.widget<Icon>(rowIcon('Use lb for this exercise')).icon;
      expect(replace, isNot(unit));
      expect(unit, Icons.swap_horiz_rounded, reason: "the KG header's ⇄, full size");
    });

    testWidgets("the card's ⋮ is ⋯ on iOS, as a routine's is (F187)", (tester) async {
      await pumpSession(tester);
      expect(find.descendant(of: find.byTooltip('Options for Back Squat'), matching: find.byIcon(Icons.more_horiz_rounded)),
          findsOneWidget);
    }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

    testWidgets('Log each side separately: its own row, right after the note, with Undo; the note is kept (F210)',
        (tester) async {
      final s = await pumpSession(tester);
      await s.app.library.setDetails('seed-back-squat', notes: 'Belt on', isUnilateral: false);
      await tester.pump();
      await openMenu(tester, 'Back Squat');
      final note = tester.getTopLeft(find.text('Exercise notes')).dy;
      expect(tester.getTopLeft(find.text('Log each side separately')).dy, greaterThan(note));
      await tester.tap(find.text('Log each side separately'));
      await tester.pumpAndSettle();
      expect(find.text('Log set 1, left side'), findsOneWidget, reason: 'the table lays out per side at once');
      expect(find.text('Back Squat: each side logged separately'), findsOneWidget);
      final squat = s.app.library.find('seed-back-squat')!;
      expect((squat.isUnilateral, squat.notes), (true, 'Belt on'), reason: 'only the side setting was written');

      await openMenu(tester, 'Back Squat');
      expect(find.text('Log both sides together'), findsOneWidget, reason: 'the row says what it would do now');
      await tester.tapAt(const Offset(10, 10));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Undo'));
      await tester.pumpAndSettle();
      expect(s.app.library.find('seed-back-squat')!.isUnilateral, isFalse);
      expect(find.text('Log set 1'), findsOneWidget);
    });

    testWidgets('Check my form opens FormCheckScreen and keeps the workout running', (tester) async {
      await pumpSession(tester);
      await openMenu(tester, 'Back Squat');
      await tester.tap(find.text('Check my form'));
      await tester.pumpAndSettle();

      expect(find.byType(FormCheckScreen), findsOneWidget);
      expect(find.text('Back Squat'), findsOneWidget);

      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.byType(ActiveSessionScreen), findsOneWidget);
      expect(find.text('Log set 1'), findsOneWidget);
    });

    testWidgets('a note added mid-workout shows on the card and is kept', (tester) async {
      final s = await pumpSession(tester);
      await openMenu(tester, 'Back Squat');
      await tester.tap(find.text('Add a note'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'Safety pins on 6');
      await tester.pump(const Duration(seconds: 1));
      expect(s.app.library.find('seed-back-squat')!.notes, 'Safety pins on 6', reason: 'saved as typed');
      await tester.tap(find.text('Done'));
      await tester.pumpAndSettle();
      expect(find.text('Safety pins on 6'), findsOneWidget, reason: 'the card shows it on one line');

      // A tap on it edits it in place.
      await tester.tap(find.bySemanticsLabel('Notes: Safety pins on 6'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'Safety pins on 5');
      await tester.tap(find.text('Done'));
      await tester.pumpAndSettle();
      expect(find.text('Safety pins on 5'), findsOneWidget);
      expect(s.app.library.find('seed-back-squat')!.notes, 'Safety pins on 5',
          reason: 'saved on close');
    });

    testWidgets('a note cleared mid-workout comes back with Undo (UX round 1)', (tester) async {
      final s = await pumpSession(tester);
      await s.app.library.setDetails('seed-back-squat', notes: 'Safety pins on 6', isUnilateral: false, weakerSide: null);
      await tester.pumpAndSettle();
      await tester.tap(find.bySemanticsLabel('Notes: Safety pins on 6'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), '');
      await tester.tap(find.text('Done'));
      await tester.pumpAndSettle();
      expect(s.app.library.find('seed-back-squat')!.notes ?? '', isEmpty);
      expect(find.text('Cleared the note for Back Squat'), findsOneWidget);
      await tester.tap(find.text('Undo'));
      await tester.pumpAndSettle();
      expect(s.app.library.find('seed-back-squat')!.notes, 'Safety pins on 6');
      expect(find.text('Safety pins on 6'), findsOneWidget, reason: 'the card shows it again');
    });

    testWidgets('Remove exercise and its Undo with a screen reader on throw nothing (UX round 1, verification)',
        (tester) async {
      // Found on the simulator: the cards under the reorder host's
      // expanded Stack made flushSemantics throw (a null geometry) as a
      // middle card went.
      final semantics = tester.ensureSemantics();
      RoutineExercise item(String id, int order) => RoutineExercise(
            id: 'item-$order',
            routineId: 'routine-legs',
            exerciseId: id,
            targetSets: 3,
            targetReps: 10,
            targetWeight: 20,
            orderInRoutine: order,
            restSeconds: 90,
          );
      await pumpSession(tester,
          items: [
            item('seed-back-squat', 0),
            item('seed-leg-press', 1),
            item('fedb-Dumbbell_Lunges', 2),
          ],
          size: const Size(402, 874),
          librarySeed: bundledLibrary);
      await tester.ensureVisible(find.byTooltip('Options for Leg Press'));
      await tester.pumpAndSettle();
      await openMenu(tester, 'Leg Press');
      await tester.tap(find.text('Remove exercise'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(cards(tester), ['Back Squat', 'Dumbbell Lunges']);
      await tester.tap(find.text('Undo'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(cards(tester), ['Back Squat', 'Leg Press', 'Dumbbell Lunges']);
      semantics.dispose();
    });

    testWidgets('Remove exercise goes at once with Undo, which puts it back with its sets', (tester) async {
      final s = await pumpSession(tester, items: twoExercises);
      await tester.tap(find.text('Log set 1'));
      await tester.pump();
      s.rest.skip();
      final logged = await s.app.sessions.getAllSets();
      expect(logged, hasLength(1));
      await openMenu(tester, 'Back Squat');
      await tester.tap(find.text('Remove exercise'));
      await tester.pumpAndSettle();
      // No question first (owner feedback, UX round 1): Undo is the way back.
      expect(find.byType(AlertDialog), findsNothing);
      expect(cards(tester), ['Leg Press']);
      expect(find.text('Removed Back Squat and its 1 logged set'), findsOneWidget);
      // Made real once the Undo goes (UX round 1 review): its set is kept.
      expect(await s.app.sessions.getAllSets(), hasLength(1));

      await tester.tap(find.text('Undo'));
      await tester.pumpAndSettle();
      expect(cards(tester), ['Back Squat', 'Leg Press'], reason: 'back at its place');
      final back = await s.app.sessions.getAllSets();
      expect(back.map((e) => e.toMap()), logged.map((e) => e.toMap()), reason: 'the same set, id and all');
      final squat = s.controller.exercises.first;
      expect(squat.sets.single.id, logged.single.id);
      expect(find.text('Log set 2'), findsOneWidget, reason: 'its table as it was, set 2 next');

      // With nothing logged it goes the same way.
      await openMenu(tester, 'Leg Press');
      await tester.tap(find.text('Remove exercise'));
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
      expect(cards(tester), ['Back Squat']);
      expect(find.text('Removed Leg Press'), findsOneWidget);
      // The snackbar times out: it stays removed.
      await tester.pump(const Duration(seconds: 6));
      await tester.pumpAndSettle();
      expect(find.text('Undo'), findsNothing);
      expect(cards(tester), ['Back Squat']);

      // Its logged sets go once its Undo has.
      await openMenu(tester, 'Back Squat');
      await tester.tap(find.text('Remove exercise'));
      await tester.pumpAndSettle();
      expect(await s.app.sessions.getAllSets(), hasLength(1), reason: 'kept while Undo shows');
      await tester.pump(const Duration(seconds: 6));
      await tester.pumpAndSettle();
      expect(await s.app.sessions.getAllSets(), isEmpty, reason: 'deleted once it went');
    });

    testWidgets('minimised with the Undo up: the removal is made real, so Home reads the workout '
        'without it (UX round 1 review)', (tester) async {
      final s = await pumpSession(tester, items: twoExercises);
      await tester.tap(find.text('Log set 1'));
      await tester.pump();
      s.rest.skip();
      await openMenu(tester, 'Back Squat');
      await tester.tap(find.text('Remove exercise'));
      await tester.pumpAndSettle();
      expect(await s.app.sessions.getAllSets(), hasLength(1));
      await tester.tap(find.byTooltip('Minimise workout'));
      await tester.pumpAndSettle();
      expect(find.text('Removed Back Squat and its 1 logged set'), findsNothing);
      expect(await s.app.sessions.getAllSets(), isEmpty);
      expect(s.app.history.setsFor(s.controller.session.id), isEmpty, reason: 'as Home reads it');
      expect(s.controller.exercises.map((e) => e.exercise.name), ['Leg Press']);
    });

    testWidgets('Add exercise below puts the picked exercise right after the card', (tester) async {
      await pumpSession(tester, items: twoExercises);
      await openMenu(tester, 'Back Squat');
      await tester.tap(find.text('Add exercise below'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).first, 'bicep curl');
      await tester.pumpAndSettle();
      await tester.tap(find.text('Dumbbell Bicep Curl').first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Add 1 exercise'));
      await tester.pumpAndSettle();
      expect(cards(tester), ['Back Squat', 'Dumbbell Bicep Curl', 'Leg Press']);
    });
  });

  testWidgets('the menu, its sheets and the end of the list hold up at 200% on a 360 × 640 phone',
      (tester) async {
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final s = await pumpSession(tester, size: const Size(360, 640), items: twoExercises);
    await s.app.library.setDetails('seed-back-squat',
        notes: 'Safety pins on 6, belt from the second working set', isUnilateral: true);
    await tester.pumpAndSettle();
    expect(find.bySemanticsLabel(RegExp(r'^Notes: Single side')), findsOneWidget);

    Future<void> sheet(String item, String done) async {
      await openMenu(tester, 'Back Squat');
      await tester.tap(find.text(item));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text(done).last);
      await tester.tap(find.text(done).last);
      await tester.pumpAndSettle();
    }

    await sheet('Reorder exercises', 'Done');
    await sheet('Exercise notes', 'Done');
    // The end of the list: most of the screen is the dock at 200%.
    final list = tester.state<ScrollableState>(find.byType(Scrollable).first);
    list.position.jumpTo(list.position.maxScrollExtent);
    await tester.pumpAndSettle();
    final settings = find.text('Workout settings');
    expect(find.text('Discard workout'), findsOneWidget);
    await tester.tap(settings);
    await tester.pumpAndSettle();
    // Its Rest timer page, and back.
    await tester.ensureVisible(find.text('Rest timer'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Rest timer'));
    await tester.pumpAndSettle();
    expect(find.byType(RestTimerSettings), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Done'));
    await tester.tap(find.text('Done'));
    await tester.pumpAndSettle();
    // A RenderFlex overflow anywhere would have failed the test by now.
  });

  testWidgets("Settings' Pre-fill sets from: routine targets fills the next workout from them", (tester) async {
    final s = await pumpSession(tester, beforeStart: (app) async {
      await app.settings.setPrefillFrom(PrefillFrom.lastTime);
    });
    await tester.tap(find.text('Log set 1'));
    await tester.pump();
    s.controller.updateDraft(s.controller.exercises.single, weight: 120);
    await tester.tap(find.text('Log set 2'));
    await tester.pump();
    s.rest.skip();
    await tester.tap(find.text('Finish'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Finish').last);
    await tester.pumpAndSettle();
    await leaveSummary(tester);

    Navigator.of(tester.element(find.byType(MainShell)))
        .push(MaterialPageRoute<void>(builder: (_) => const SettingsGroupScreen(group: SettingsGroup.workout)))
        .ignore();
    await tester.pumpAndSettle();
    final row = find.text('Day targets');
    await tester.scrollUntilVisible(row, 300,
        scrollable: find.byWidgetPredicate((w) => w is Scrollable && w.axisDirection == AxisDirection.down).first);
    await tester.ensureVisible(row);
    await tester.pumpAndSettle();
    await tester.tap(row);
    await tester.pumpAndSettle();
    expect(s.app.settings.prefillFrom, PrefillFrom.routineTarget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();

    unawaited(startWorkout(tester.element(find.byType(MainShell)), routine: testRoutine));
    await tester.pumpAndSettle();
    final c = tester.widget<ActiveSessionScreen>(find.byType(ActiveSessionScreen)).controller;
    expect(c.rowValues(c.exercises.single, (setNumber: 2, side: null)).weightKg, 100,
        reason: "the routine's 100 kg, not last time's 120");
  });
}
