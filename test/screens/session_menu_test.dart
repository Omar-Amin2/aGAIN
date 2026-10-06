import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/models/routine_exercise.dart';
import 'package:workout_tracker/screens/active_session_screen.dart';
import 'package:workout_tracker/screens/main_shell.dart';
import 'package:workout_tracker/screens/settings_screen.dart';
import 'package:workout_tracker/screens/workout_launcher.dart';
import 'package:workout_tracker/services/prefill_policy.dart';
import 'package:workout_tracker/widgets/rest_timer_bar.dart';
import 'package:workout_tracker/widgets/session/exercise_card.dart';

import '../support/fonts.dart';
import '../support/harness.dart';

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
        expect(find.text('Unfinished workout'), findsOneWidget, reason: "Home's banner");
        expect(find.textContaining('1 set saved'), findsOneWidget);
        expect(s.alerts.pending, isNotNull, reason: 'the rest goes on, and its alert');

        await tester.pump(const Duration(seconds: 10));
        await tester.tap(find.text('Resume'));
        await tester.pumpAndSettle();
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
      // nothing logged, so Finish discards it.
      unawaited(startWorkout(tester.element(find.byType(MainShell))));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Finish'));
      await tester.pumpAndSettle();
      expect(find.byType(ActiveSessionScreen), findsNothing);

      await tester.tap(find.text('Resume'));
      await tester.pumpAndSettle();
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

    testWidgets('a minimised workout discarded from Home is ended, its rest alert with it', (tester) async {
      final s = await pumpSession(tester);
      await tester.tap(find.text('Log set 1'));
      await tester.pump();
      await tester.tap(find.byTooltip('Minimise workout'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Discard'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Discard').last);
      await tester.pumpAndSettle();
      expect(find.text('Unfinished workout'), findsNothing);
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
      await tester.tap(find.text('Routine targets'));
      await tester.pumpAndSettle();
      expect(s.app.settings.prefillFrom, PrefillFrom.routineTarget);
      expect(s.controller.prefillFrom, PrefillFrom.routineTarget, reason: 'this workout at once');
      await tester.tap(find.text('Done'));
      await tester.pumpAndSettle();
      expect(s.controller.draftOf(s.controller.exercises.single).weightKg, 120,
          reason: 'a value the lifter set stays');
    });
  });

  group('the ⋮ menu (H10)', () {
    testWidgets('Reorder exercises moves a card, and the summary gets the order', (tester) async {
      final s = await pumpSession(tester, items: twoExercises);
      await openMenu(tester, 'Back Squat');
      await tester.tap(find.text('Reorder exercises'));
      await tester.pumpAndSettle();
      expect(find.text('Drag by the handle.'), findsOneWidget);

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

    testWidgets('Remove exercise asks first when it has sets, then deletes them', (tester) async {
      final s = await pumpSession(tester, items: twoExercises);
      await tester.tap(find.text('Log set 1'));
      await tester.pump();
      s.rest.skip();
      await openMenu(tester, 'Back Squat');
      await tester.tap(find.text('Remove exercise'));
      await tester.pumpAndSettle();
      expect(find.text('Remove Back Squat?'), findsOneWidget);
      expect(find.text('Its 1 logged set will be deleted.'), findsOneWidget);
      await tester.tap(find.text('Remove'));
      await tester.pumpAndSettle();
      expect(cards(tester), ['Leg Press']);
      expect(await s.app.sessions.getAllSets(), isEmpty);

      // With nothing logged, no question.
      await openMenu(tester, 'Leg Press');
      await tester.tap(find.text('Remove exercise'));
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
      expect(cards(tester), isEmpty);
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
        .push(MaterialPageRoute<void>(builder: (_) => const SettingsScreen()))
        .ignore();
    await tester.pumpAndSettle();
    final row = find.text('Routine targets');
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
