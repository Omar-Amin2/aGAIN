import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/app_routes.dart';
import 'package:workout_tracker/models/goal.dart';
import 'package:workout_tracker/models/routine_exercise.dart';
import 'package:workout_tracker/models/set_entry.dart';
import 'package:workout_tracker/models/set_plan.dart';
import 'package:workout_tracker/models/workout_session.dart';
import 'package:workout_tracker/screens/active_session_screen.dart';
import 'package:workout_tracker/screens/main_shell.dart';
import 'package:workout_tracker/screens/workout_summary_screen.dart';
import 'package:workout_tracker/services/routine_change_set.dart';
import 'package:workout_tracker/theme/app_theme.dart';
import 'package:workout_tracker/widgets/buttons.dart';
import 'package:workout_tracker/widgets/session/pr_chip.dart';
import 'package:workout_tracker/widgets/session/set_dock.dart';
import 'package:workout_tracker/widgets/workout_bar.dart';

import '../support/fonts.dart';
import '../support/harness.dart';

/// The workout summary (roadmap P3 item 7), its route, and the finish
/// flow that leads to it.
void main() {
  setUpAll(loadAppFonts);

  final start = FakeClock.defaultStart;

  /// A finished workout [id] of [sets] `(exercise, kg, reps)`, [daysAgo]
  /// days before the default start, or at [at].
  Future<WorkoutSession> finished(AppHarness app, String id, List<(String, double, int)> sets,
      {String? routineId = 'routine-legs', int daysAgo = 0, DateTime? at}) async {
    final date = at ?? start.subtract(Duration(days: daysAgo));
    final session = WorkoutSession(
      id: id,
      date: date,
      durationSeconds: 2700,
      routineId: routineId,
      finishedAt: date.add(const Duration(minutes: 45)),
    );
    await app.sessions.insertSession(session);
    var n = 0;
    final numbers = <String, int>{};
    for (final (exercise, kg, reps) in sets) {
      await app.sessions.insertSet(SetEntry(
        id: '$id-${n++}',
        sessionId: id,
        exerciseId: exercise,
        actualReps: reps,
        actualWeight: kg,
        setNumber: numbers[exercise] = (numbers[exercise] ?? 0) + 1,
        loggedAt: date.add(Duration(minutes: n)),
      ));
    }
    await app.history.load();
    return session;
  }

  /// Opens the summary of [sessionId] over the tabs, as the workout screen
  /// does.
  Future<void> openSummary(WidgetTester tester, String sessionId) async {
    Navigator.of(tester.element(find.byType(MainShell)))
        .pushNamed(AppRoutes.workoutSummary, arguments: WorkoutSummaryScreen.arguments(sessionId))
        .ignore();
    await tester.pumpAndSettle();
  }

  Future<void> finishWorkout(WidgetTester tester) async {
    await tester.tap(find.text('Finish').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Finish').last);
    await tester.pumpAndSettle();
  }

  testWidgets("finishing opens the summary in the workout's place, under its route name", (tester) async {
    final s = await pumpSession(tester);
    for (var i = 0; i < 3; i++) {
      await tester.tap(find.byType(LogSetButton));
      await tester.pump();
    }
    await finishWorkout(tester);

    expect(find.byType(ActiveSessionScreen), findsNothing);
    final route = ModalRoute.of(tester.element(find.byType(WorkoutSummaryScreen)))!;
    expect(route.settings.name, '/workout-summary');
    expect((route.settings.arguments! as Map)['sessionId'], s.controller.session.id);
    expect(find.text('100%'), findsOneWidget);
    expect(find.text('Full session'), findsOneWidget);
    expect(find.text('3 of 3 planned sets done'), findsOneWidget);
    expect(find.text('Workout #1'), findsOneWidget);
    expect(find.text('Legs'), findsOneWidget);
    expect(find.text('Workout saved 💪'), findsNothing, reason: 'the summary replaces the snackbar');

    // Back leaves it, as Done does: the workout is not under it.
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byType(WorkoutSummaryScreen), findsNothing);
    expect(find.byType(MainShell), findsOneWidget);
  });

  testWidgets('Done closes everything above Home (Lab 2 restart)', (tester) async {
    final app = await pumpApp(tester);
    await finished(app, 'today', [('seed-back-squat', 100, 5)], routineId: null);
    final nav = Navigator.of(tester.element(find.byType(MainShell)));
    nav.push(MaterialPageRoute<void>(builder: (_) => const Scaffold(body: Text('In between')))).ignore();
    await tester.pumpAndSettle();
    nav.pushNamed(AppRoutes.workoutSummary, arguments: WorkoutSummaryScreen.arguments('today')).ignore();
    await tester.pumpAndSettle();

    await tester.tap(find.text('Done'));
    await tester.pumpAndSettle();
    expect(find.text('In between'), findsNothing);
    expect(find.byType(MainShell), findsOneWidget);
  });

  testWidgets("a past workout logged after a later one of its routine offers no change set (F58)", (tester) async {
    final app = await pumpApp(tester);
    await app.routines.save(testRoutine, testRoutineItems);
    await finished(app, 'later', [for (var i = 0; i < 3; i++) ('seed-back-squat', 100, 5)], daysAgo: 1);
    await finished(app, 'backfill', [
      for (var i = 0; i < 3; i++) ('seed-back-squat', 100, 5),
      ('seed-bicep-curl', 12.5, 12),
    ], daysAgo: 4);
    await openSummary(tester, 'backfill');
    expect(find.text('Update Legs?'), findsNothing, reason: 'it would rewrite Legs from an older workout');
    await tester.tap(find.text('Done'));
    await tester.pumpAndSettle();
    expect(find.byType(WorkoutSummaryScreen), findsNothing, reason: 'nothing to ask');
  });

  group('a goal met says so (F96)', () {
    final now = DateTime.now();
    const squat = [('seed-back-squat', 100.0, 5)];

    testWidgets("the weekly goal's 4th workout of 4 says so; the 5th doesn't", (tester) async {
      final app = await pumpApp(tester);
      await app.goals.add(type: GoalType.weeklySessionCount, targetValue: 4);
      for (var i = 1; i <= 4; i++) {
        await finished(app, 'w$i', squat, routineId: null, at: now.subtract(Duration(seconds: 6 - i)));
      }
      await openSummary(tester, 'w4');
      expect(find.text('Weekly goal met: 4 of 4 workouts'), findsOneWidget);
      await tester.tap(find.text('Done'));
      await tester.pumpAndSettle();
      await finished(app, 'w5', squat, routineId: null, at: now.subtract(const Duration(seconds: 1)));
      await openSummary(tester, 'w5');
      expect(find.textContaining('goal met'), findsNothing, reason: 'met already');
    });

    testWidgets('a past week\'s workout says which week it met', (tester) async {
      final app = await pumpApp(tester);
      await app.goals.add(type: GoalType.weeklySessionCount, targetValue: 2);
      final then = now.subtract(const Duration(days: 14));
      await finished(app, 'p1', squat, routineId: null, at: then);
      await finished(app, 'p2', squat, routineId: null, at: then.add(const Duration(seconds: 1)));
      await openSummary(tester, 'p2');
      expect(find.textContaining('Goal met for the week of '), findsOneWidget);
    });

    testWidgets('a 1RM goal reached shows on its record, with Set next target; past it, nothing', (tester) async {
      final app = await pumpApp(tester);
      await finished(app, 'old', [('seed-back-squat', 100, 1)],
          routineId: null, at: now.subtract(const Duration(days: 7)));
      await app.goals.add(type: GoalType.targetOneRepMax, targetValue: 110, exerciseId: 'seed-back-squat');
      await finished(app, 'today', squat, routineId: null, at: now.subtract(const Duration(hours: 1)));
      await openSummary(tester, 'today');
      expect(find.text('Goal reached: 110 kg est. 1RM'), findsOneWidget);
      await tester.tap(find.text('Set next target'));
      await tester.pumpAndSettle();
      expect(find.text('Next target'), findsOneWidget);
      // The best is 100 × 5 (116.7 kg est.): 2.5% above, on the 2.5 kg step.
      expect(find.widgetWithText(TextFormField, '120'), findsOneWidget);
      await tester.tap(find.byTooltip('Close'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Done'));
      await tester.pumpAndSettle();

      await finished(app, 'later', [('seed-back-squat', 105, 5)], routineId: null, at: now);
      await openSummary(tester, 'later');
      expect(find.textContaining('Goal reached'), findsNothing, reason: 'reached before');
    });

    testWidgets('fits a 360 dp phone at 200% text with a goal line', (tester) async {
      tester.platformDispatcher.textScaleFactorTestValue = 2.0;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final app = await pumpApp(tester, size: const Size(360, 640));
      await finished(app, 'old', [('seed-back-squat', 100, 1)],
          routineId: null, at: now.subtract(const Duration(days: 7)));
      await app.goals.add(type: GoalType.targetOneRepMax, targetValue: 110, exerciseId: 'seed-back-squat');
      await app.goals.add(type: GoalType.weeklySessionCount, targetValue: 1);
      await finished(app, 'today', squat, routineId: null, at: now);
      await openSummary(tester, 'today');
      await tester.scrollUntilVisible(find.text('Set next target'), 200, scrollable: find.byType(Scrollable).last);
      await tester.scrollUntilVisible(find.textContaining('Weekly goal met'), 200,
          scrollable: find.byType(Scrollable).last);
      expect(tester.takeException(), isNull);
    });
  });

  group('See all sets (F52)', () {
    testWidgets('a typo is fixed from the summary, whose volume and records follow', (tester) async {
      final app = await pumpApp(tester);
      await app.routines.save(testRoutine, testRoutineItems);
      await finished(app, 'last', [for (var i = 0; i < 3; i++) ('seed-back-squat', 100, 5)], daysAgo: 7);
      await finished(app, 'today', [
        ('seed-back-squat', 100, 5),
        ('seed-back-squat', 1000, 5),
        ('seed-back-squat', 100, 5),
      ]);
      await openSummary(tester, 'today');
      expect(find.text('6k'), findsOneWidget, reason: '500 + 5,000 + 500 kg');
      expect(find.text('Personal record'), findsOneWidget);

      // The record row shows what it beat (F261); the sets are under
      // See all sets.
      await tester.tap(find.text('See all sets'));
      await tester.pumpAndSettle();
      // The typo is the record, with History's medal (F53).
      final typo = find.bySemanticsLabel(RegExp(r'^Set 2, personal record'));
      expect(typo, findsOneWidget);
      for (final gone in ['Repeat workout', 'Save as routine', 'Change date', 'Delete workout']) {
        expect(find.text(gone), findsNothing, reason: "$gone: the summary's or History's");
      }
      await tester.tap(typo);
      await tester.pumpAndSettle();
      await tester.enterText(find.widgetWithText(TextFormField, 'Weight (kg)'), '100');
      await tester.tap(find.text('Save set'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Close'));
      await tester.pumpAndSettle();

      expect(find.text('1.5k'), findsOneWidget);
      expect(find.text('Same as last time'), findsOneWidget);
      expect(find.text('Personal record'), findsNothing, reason: '100 kg × 5 is no record');
      expect(app.history.setsFor('today').map((s) => s.actualWeight), [100, 100, 100]);
    });

    testWidgets("a record's sheet offers See all sets too, where the typo is fixed", (tester) async {
      final app = await pumpApp(tester);
      await app.routines.save(testRoutine, testRoutineItems);
      await finished(app, 'last', [for (var i = 0; i < 3; i++) ('seed-back-squat', 100, 5)], daysAgo: 7);
      await finished(app, 'today', [('seed-back-squat', 1000, 5)]);
      await openSummary(tester, 'today');
      final record = find.byType(PrMedal);
      await tester.scrollUntilVisible(record, 200, scrollable: find.byType(Scrollable).last);
      await tester.tap(record);
      await tester.pumpAndSettle();
      expect(find.text('was 100 kg'), findsOneWidget, reason: 'what it beat (F261)');
      final seeAll = find.descendant(of: find.byType(GlassButton), matching: find.text('See all sets')).last;
      expect(tester.getSize(find.ancestor(of: seeAll, matching: find.byType(GlassButton))).height,
          greaterThanOrEqualTo(48));
      await tester.tap(seeAll);
      await tester.pumpAndSettle();
      expect(find.text('was 100 kg'), findsNothing, reason: 'the record sheet closed');
      expect(find.bySemanticsLabel(RegExp(r'^Set 1, personal record')), findsOneWidget, reason: "the workout's sets");
    });

    testWidgets("deleting the workout's only set from there goes Home, with Undo", (tester) async {
      final app = await pumpApp(tester);
      await finished(app, 'today', [('seed-back-squat', 100, 5)], routineId: null);
      await openSummary(tester, 'today');
      await tester.tap(find.text('See all sets'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Set 1'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Delete set'));
      await tester.pumpAndSettle();
      expect(find.byType(WorkoutSummaryScreen), findsNothing);
      expect(find.byType(MainShell), findsOneWidget);
      expect(find.text('Workout moved to Recently deleted.'), findsOneWidget);
      expect(app.history.recentlyDeleted.map((s) => s.id), ['today']);
    });
  });

  testWidgets("the Duration tile opens History's Date and time; the length saved shows (F59)", (tester) async {
    final app = await pumpApp(tester);
    await finished(app, 'w', [('seed-back-squat', 100, 5)], routineId: null, daysAgo: 1);
    await openSummary(tester, 'w');
    final tile = find.bySemanticsLabel('Duration 45 min. Change');
    expect(tile, findsOneWidget);
    expect(tester.getSize(tile).height, greaterThanOrEqualTo(48));
    await tester.tap(tile);
    await tester.pumpAndSettle();
    expect(find.text('Date and time'), findsOneWidget);
    await tester.enterText(find.widgetWithText(TextField, 'Length'), '30');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(find.text('Date and time'), findsNothing);
    expect(app.history.sessionById('w')!.durationSeconds, 30 * 60);
    expect(find.text('30 min'), findsOneWidget, reason: 'the summary shows the new length');
    expect(find.bySemanticsLabel('Duration 30 min. Change'), findsOneWidget);
  });

  group('leaving with ticked routine changes unanswered (F189)', () {
    /// Today's Legs with a curl the routine doesn't have: "Add Dumbbell
    /// Bicep Curl" starts ticked. Its summary, over the tabs.
    Future<AppHarness> withAddedCurl(WidgetTester tester) async {
      final app = await pumpApp(tester);
      await app.routines.save(testRoutine, testRoutineItems);
      await finished(app, 'today', [
        for (var i = 0; i < 3; i++) ('seed-back-squat', 100, 5),
        ('seed-bicep-curl', 12.5, 12),
      ]);
      await openSummary(tester, 'today');
      return app;
    }

    List<String> exercises(AppHarness app) => [for (final i in app.routines.itemsFor('routine-legs')) i.exerciseId];

    testWidgets('Done asks first; closing the question stays, Update saves and goes Home', (tester) async {
      final app = await withAddedCurl(tester);
      await tester.tap(find.text('Done'));
      await tester.pumpAndSettle();
      expect(find.text('Update Legs?'), findsNWidgets(2), reason: "the card's and the question's");
      expect(find.textContaining('Add Dumbbell Bicep Curl'), findsNWidgets(2), reason: "what is ticked, the card's line and the question's");

      await tester.tap(find.byTooltip('Close'));
      await tester.pumpAndSettle();
      expect(find.byType(WorkoutSummaryScreen), findsOneWidget, reason: 'closing it stays');
      expect(exercises(app), ['seed-back-squat']);
      await tester.tap(find.text('Done'));
      await tester.pumpAndSettle();
      await tester.tapAt(const Offset(20, 20)); // the barrier
      await tester.pumpAndSettle();
      expect(find.byType(WorkoutSummaryScreen), findsOneWidget);

      await tester.tap(find.text('Done'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Update routine').last);
      await tester.pumpAndSettle();
      expect(find.byType(WorkoutSummaryScreen), findsNothing);
      expect(find.byType(MainShell), findsOneWidget);
      expect(exercises(app), ['seed-back-squat', 'seed-bicep-curl']);
    });

    testWidgets('Back asks the same; Keep routine as is goes Home with the routine as it was', (tester) async {
      final app = await withAddedCurl(tester);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text('Keep routine as is'), findsNWidgets(2), reason: "the card's and the question's");
      await tester.tap(find.text('Keep routine as is').last);
      await tester.pumpAndSettle();
      expect(find.byType(WorkoutSummaryScreen), findsNothing);
      expect(exercises(app), ['seed-back-squat']);
    });

    testWidgets('nothing ticked, or the card answered: Done just goes Home', (tester) async {
      final app = await withAddedCurl(tester);
      await tester.scrollUntilVisible(find.text('Update Legs?'), 200, scrollable: find.byType(Scrollable).last);
      await tester.tap(find.text('Update Legs?'));
      await tester.pumpAndSettle();
      final curl = find.textContaining('Add Dumbbell Bicep Curl');
      await tester.scrollUntilVisible(curl, 200, scrollable: find.byType(Scrollable).last);
      await tester.tap(curl);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Done'));
      await tester.pumpAndSettle();
      expect(find.byType(WorkoutSummaryScreen), findsNothing, reason: 'nothing ticked: nothing to ask');

      await openSummary(tester, 'today');
      await tester.scrollUntilVisible(find.text('Update routine'), 200, scrollable: find.byType(Scrollable).last);
      await tester.tap(find.text('Update routine'));
      await tester.pumpAndSettle();
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byType(WorkoutSummaryScreen), findsNothing, reason: 'answered on the card');
      expect(exercises(app), ['seed-back-squat', 'seed-bicep-curl']);
    });
  });

  testWidgets('the score is weighted by planned sets, with its band and the scale of every band', (tester) async {
    final app = await pumpApp(tester);
    await app.routines.save(testRoutine, [
      ...testRoutineItems,
      const RoutineExercise(
          id: 'item-press', routineId: 'routine-legs', exerciseId: 'seed-leg-press', targetSets: 1,
          targetReps: 10, targetWeight: 120, orderInRoutine: 1),
    ]);
    // Squat 1 of 3, leg press 1 of 1: (3 × ⅓ + 1 × 1) / 4 = 50%.
    await finished(app, 'today', [('seed-back-squat', 100, 5), ('seed-leg-press', 120, 10)]);
    await openSummary(tester, 'today');
    expect(find.text('50%'), findsOneWidget);
    expect(find.text('Solid session'), findsOneWidget);
    for (final range in ['0–49', '50–74', '75–99', '100']) {
      expect(find.text(range), findsOneWidget, reason: 'the scale, from summary_bands');
    }
    expect(find.bySemanticsLabel('Score 50 percent. Solid session. 2 of 4 planned sets done.'), findsOneWidget);
  });

  testWidgets('a freeform workout has no score; Save as routine plans one and links the workout', (tester) async {
    final app = await pumpApp(tester);
    await finished(app, 'today', [
      ('seed-back-squat', 100, 5),
      ('seed-back-squat', 100, 5),
      ('seed-bicep-curl', 12.5, 12),
    ], routineId: null);
    await openSummary(tester, 'today');

    expect(find.textContaining('%'), findsNothing);
    for (final band in ['Good start: every session counts', 'Solid session', 'On target', 'Full session']) {
      expect(find.text(band), findsNothing);
    }
    expect(find.text('Freeform workout'), findsOneWidget);
    expect(find.textContaining('Update'), findsNothing, reason: 'no routine to change');

    final name = find.widgetWithText(TextField, 'Workout Jan 5');
    expect(name, findsOneWidget, reason: 'named for its day');
    await tester.enterText(name, 'Arms and legs');
    await tester.ensureVisible(find.text('Save routine'));
    await tester.tap(find.text('Save routine'));
    await tester.pumpAndSettle();

    final routine = app.routines.routines.single;
    expect(routine.name, 'Arms and legs');
    expect(app.routines.itemsFor(routine.id).map((i) => (i.exerciseId, i.targetSets, i.targetReps, i.targetWeight)),
        [('seed-back-squat', 2, 5, 100.0), ('seed-bicep-curl', 1, 12, 12.5)]);
    expect(app.history.sessions.single.routineId, routine.id, reason: "now that routine's last workout");
    expect(find.text('Saved as routine “Arms and legs”'), findsOneWidget);

    // Scrolled away and back, it is still saved: never offered twice.
    await tester.drag(find.byType(Scrollable).last, const Offset(0, 2000));
    await tester.pumpAndSettle();
    await tester.drag(find.byType(Scrollable).last, const Offset(0, -2000));
    await tester.pumpAndSettle();
    expect(find.text('Saved as routine “Arms and legs”'), findsOneWidget);
    expect(find.text('Save routine'), findsNothing);
  });

  testWidgets('volume against the last workout of the routine, and one record per exercise with a medal',
      (tester) async {
    final app = await pumpApp(tester);
    await app.routines.save(testRoutine, testRoutineItems);
    await finished(app, 'last', [for (var i = 0; i < 3; i++) ('seed-back-squat', 100, 5)], daysAgo: 7);
    await finished(app, 'today', [
      ('seed-back-squat', 105, 5),
      ('seed-back-squat', 110, 5),
      ('seed-back-squat', 115, 5),
    ]);
    await openSummary(tester, 'today');

    expect(find.text('+10% vs last time'), findsOneWidget);
    expect(find.text('Workout #2'), findsOneWidget);
    await tester.scrollUntilVisible(find.byType(PrMedal), 200, scrollable: find.byType(Scrollable).last);
    expect(find.byType(PrMedal), findsOneWidget, reason: 'one per exercise, however many sets broke it');
    expect(find.text('New best e1RM · 134.2 kg · +2 more'), findsOneWidget);
    expect(find.text('Personal record'), findsOneWidget);
  });

  // F252: a set plan gets no "Next time", so the "+" set is told here.
  testWidgets('a 5/3/1 day lists each "+" set against last time; a miss says to keep the training max',
      (tester) async {
    final app = await pumpApp(tester);
    const week1 = [
      PlannedSet(reps: 5, percent: 65),
      PlannedSet(reps: 5, percent: 75),
      PlannedSet(reps: 5, percent: 85, amrap: true),
    ];
    RoutineExercise lift(String id, int order) => RoutineExercise(
        id: 'item-$id', routineId: 'routine-legs', exerciseId: id, targetSets: 3, targetReps: 5,
        targetWeight: 0, orderInRoutine: order, setPlan: SetPlan(week1), trainingMaxKg: 100);
    await app.routines.save(testRoutine, [lift('seed-back-squat', 0), lift('seed-bench-press', 1)]);
    await finished(app, 'last', [
      for (final (kg, reps) in [(65.0, 5), (75.0, 5), (85.0, 9)]) ('seed-back-squat', kg, reps),
      for (final (kg, reps) in [(65.0, 5), (75.0, 5), (85.0, 6)]) ('seed-bench-press', kg, reps),
    ], daysAgo: 28);
    await finished(app, 'today', [
      for (final (kg, reps) in [(65.0, 5), (75.0, 5), (85.0, 10)]) ('seed-back-squat', kg, reps),
      for (final (kg, reps) in [(65.0, 5), (75.0, 5), (85.0, 3)]) ('seed-bench-press', kg, reps),
    ]);
    await openSummary(tester, 'today');

    final miss = find.text('Short of 5+: keep this training max next cycle');
    await tester.scrollUntilVisible(miss, 200, scrollable: find.byType(Scrollable).last);
    expect(find.text('"+" sets'), findsOneWidget);
    expect(find.text('10 reps on the 5+ set, 1 rep more than last time'), findsOneWidget);
    expect(find.bySemanticsLabel('Barbell Bench Press: Short of 5+: keep this training max next cycle'), findsOneWidget,
        reason: 'one line a screen reader reads');
  });

  testWidgets("the change set is collapsed; Keep routine as is changes nothing", (tester) async {
    final app = await pumpApp(tester);
    await app.routines.save(testRoutine, testRoutineItems);
    await finished(app, 'today', [for (var i = 0; i < 4; i++) ('seed-back-squat', 105, 5)]);
    await openSummary(tester, 'today');

    await tester.scrollUntilVisible(find.text('Update Legs?'), 200, scrollable: find.byType(Scrollable).last);
    expect(find.text('2 changes · 1 selected · Details'), findsOneWidget);
    expect(find.byType(CheckboxListTile), findsNothing, reason: 'collapsed');
    await tester.tap(find.text('Update Legs?'));
    await tester.pumpAndSettle();
    final boxes = tester.widgetList<CheckboxListTile>(find.byType(CheckboxListTile)).toList();
    expect(boxes.map((b) => b.value), [true, false], reason: 'sets logged past the plan on; the weight off');
    expect(find.text('Back Squat: 4 sets (was 3)'), findsOneWidget);
    expect(find.text('Back Squat: 5 × 105 kg (was 5 × 100 kg)'), findsOneWidget);

    await tester.ensureVisible(find.text('Keep routine as is'));
    await tester.tap(find.text('Keep routine as is'));
    await tester.pumpAndSettle();
    expect(find.text('Legs kept as is'), findsOneWidget);
    expect(app.routines.itemsFor('routine-legs').single.toMap(), testRoutineItems.single.toMap());
  });

  group('the answer can be changed (owner: once kept, no way to update)', () {
    Future<AppHarness> open(WidgetTester tester) async {
      final app = await pumpApp(tester);
      await app.routines.save(testRoutine, testRoutineItems);
      await finished(app, 'today', [for (var i = 0; i < 4; i++) ('seed-back-squat', 105, 5)]);
      await openSummary(tester, 'today');
      await tester.scrollUntilVisible(find.text('Update Legs?'), 200, scrollable: find.byType(Scrollable).last);
      return app;
    }

    Future<void> tapButton(WidgetTester tester, String label) async {
      await tester.ensureVisible(find.text(label));
      await tester.tap(find.text(label));
      await tester.pumpAndSettle();
    }

    testWidgets('two buttons of equal weight, under a line of what Update would change', (tester) async {
      await open(tester);
      expect(find.text('Back Squat: 4 sets (was 3)'), findsOneWidget, reason: 'the ticked change, collapsed');
      final update = find.widgetWithText(FilledButton, 'Update routine');
      final keep = find.widgetWithText(FilledButton, 'Keep routine as is');
      expect(update, findsOneWidget);
      expect(keep, findsOneWidget, reason: 'a button, not grey text');
      expect(tester.widget<FilledButton>(keep).style, tester.widget<FilledButton>(update).style);
      expect(tester.getSize(keep).width, tester.getSize(update).width);
    });

    testWidgets('Keep, then "Update it": the routine gets the ticked changes', (tester) async {
      final app = await open(tester);
      await tapButton(tester, 'Keep routine as is');
      expect(find.text('Legs kept as is'), findsOneWidget);
      expect(app.routines.itemsFor('routine-legs').single.targetSets, 3);

      await tapButton(tester, 'Update it');
      expect(find.textContaining('Legs updated'), findsOneWidget);
      expect(app.routines.itemsFor('routine-legs').single.targetSets, 4, reason: 'saved to the routine');
    });

    testWidgets('Update, Undo, then "Update it" again', (tester) async {
      final app = await open(tester);
      await tapButton(tester, 'Update routine');
      expect(app.routines.itemsFor('routine-legs').single.targetSets, 4);

      await tapButton(tester, 'Undo');
      expect(find.text('Legs back as it was'), findsOneWidget);
      expect(app.routines.itemsFor('routine-legs').single.targetSets, 3);

      await tapButton(tester, 'Update it');
      expect(app.routines.itemsFor('routine-legs').single.targetSets, 4);
      expect(find.text('Undo'), findsOneWidget, reason: 'and can be undone again');
    });

    testWidgets('kept with nothing ticked, "Update it" opens the card again to tick some', (tester) async {
      final app = await open(tester);
      await tester.tap(find.text('Update Legs?'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Back Squat: 4 sets (was 3)'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Back Squat: 4 sets (was 3)'));
      await tester.pumpAndSettle();
      await tapButton(tester, 'Keep routine as is');

      await tapButton(tester, 'Update it');
      expect(find.text('Update Legs?'), findsOneWidget);
      expect(app.routines.itemsFor('routine-legs').single.toMap(), testRoutineItems.single.toMap());
    });
  });

  testWidgets('through the named route, the change set carries the rest plan, and a rest change '
      'with nowhere to go says so in the snack (P4)', (tester) async {
    final s = await pumpSession(tester);
    final squat = s.controller.exercises.single;
    s.controller.setRest(squat, 120);
    for (var i = 0; i < 3; i++) {
      await tester.tap(find.byType(LogSetButton));
      await tester.pump();
    }
    await finishWorkout(tester);
    expect(ModalRoute.of(tester.element(find.byType(WorkoutSummaryScreen)))!.settings.name,
        AppRoutes.workoutSummary);

    await tester.scrollUntilVisible(find.text('Update Legs?'), 200, scrollable: find.byType(Scrollable).last);
    await tester.tap(find.text('Update Legs?'));
    await tester.pumpAndSettle();
    expect(find.text('Back Squat: rest 2:00 (was 1:30)'), findsOneWidget,
        reason: "the workout's plan came through the route's arguments");
    // Meanwhile the routine was edited: its squat is a new item.
    await s.app.routines.save(testRoutine, [testRoutineItems.single.copyWith(id: 'item-new')]);

    await tester.ensureVisible(find.text('Update routine'));
    await tester.tap(find.text('Update routine'));
    await tester.pumpAndSettle();
    expect(find.text(RoutineChangeSet.restNotSaved), findsOneWidget);
    expect(s.app.routines.itemsFor('routine-legs').single.restSeconds, 90);
  });

  group('hero numeral: 12% of the screen height, from 56 to 120', () {
    for (final (size, expected) in [
      (const Size(360, 640), 76.8),
      (const Size(360, 420), 56.0),
      (const Size(820, 1180), 120.0),
    ]) {
      testWidgets('${size.width.toInt()} × ${size.height.toInt()}: $expected', (tester) async {
        final app = await pumpApp(tester, size: size);
        await app.routines.save(testRoutine, testRoutineItems);
        await finished(app, 'today', [('seed-back-squat', 100, 5)]);
        await openSummary(tester, 'today');
        final hero = tester.widget<Text>(find.text('33%'));
        expect(hero.style!.fontSize, closeTo(expected, 1e-9));
        expect(hero.style!.fontFamily, AppType.display);
      });
    }
  });

  testWidgets('at 200% text on a 360 × 640 phone nothing overflows', (tester) async {
    tester.platformDispatcher.textScaleFactorTestValue = 2.0;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final app = await pumpApp(tester, size: const Size(360, 640));
    await app.routines.save(testRoutine, testRoutineItems);
    await finished(app, 'last', [('seed-back-squat', 100, 5)], daysAgo: 7);
    await finished(app, 'today', [
      for (var i = 0; i < 4; i++) ('seed-back-squat', 110, 5),
      ('seed-bicep-curl', 12.5, 12),
    ]);
    await openSummary(tester, 'today');
    await tester.scrollUntilVisible(find.text('Update Legs?'), 200, scrollable: find.byType(Scrollable).last);
    await tester.tap(find.text('Update Legs?'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.text('Keep routine as is'), 200, scrollable: find.byType(Scrollable).last);
    expect(tester.takeException(), isNull);
    expect(find.text('Done'), findsOneWidget);
    // Updated, with its Undo under the words.
    await tester.tap(find.text('Update routine'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.bySemanticsLabel('Undo the routine update'), 200,
        scrollable: find.byType(Scrollable).last);
    expect(tester.takeException(), isNull);
  });

  group('the finish flow', () {
    testWidgets('the dialog says how many planned sets were not logged', (tester) async {
      await pumpSession(tester);
      await tester.tap(find.byType(LogSetButton));
      await tester.pump();
      await tester.tap(find.text('Finish').first);
      await tester.pumpAndSettle();
      expect(find.textContaining('2 planned sets not logged.'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();

      for (var i = 0; i < 2; i++) {
        await tester.tap(find.byType(LogSetButton));
        await tester.pump();
      }
      await tester.tap(find.text('Finish').first);
      await tester.pumpAndSettle();
      expect(find.textContaining('planned set'), findsNothing);
      expect(find.text('3 sets, 1.5k kg lifted in total.'), findsOneWidget);
    });

    // Owner feedback, UX round 2, over roadmap P3 item 8's silent discard:
    // the chevron only ever minimises.
    testWidgets('minimising with nothing logged keeps the workout, without asking', (tester) async {
      final s = await pumpSession(tester);
      await tester.tap(find.byTooltip('Minimise workout'));
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
      expect(find.byType(ActiveSessionScreen), findsNothing);
      expect(find.byType(WorkoutSummaryScreen), findsNothing);
      expect(await s.app.sessions.getSession(s.controller.session.id), isNotNull);
      expect(find.byKey(WorkoutInProgressBar.barKey), findsOneWidget);
      expect(find.textContaining('No sets yet'), findsOneWidget);
    });

    testWidgets('Finish with nothing logged discards too: no dialog, no summary', (tester) async {
      final s = await pumpSession(tester);
      await tester.tap(find.text('Finish').first);
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
      expect(find.byType(ActiveSessionScreen), findsNothing);
      expect(find.byType(WorkoutSummaryScreen), findsNothing);
      expect(await s.app.sessions.getSessions(), isEmpty);
    });

    // F196: the keypad's Next walks the table without logging.
    group('Finish with sets filled in but none ticked', () {
      Future<SessionHarness> fillTwo(WidgetTester tester, {Size size = phoneSize}) async {
        final s = await pumpSession(tester, size: size); // Back Squat 3 × 5 at 100 kg
        final squat = s.controller.exercises.single;
        s.controller
          ..updateDraft(squat, weight: 40, row: (setNumber: 1, side: null))
          ..updateDraft(squat, reps: 8, row: (setNumber: 2, side: null));
        await tester.pump();
        expect(s.controller.draftSetCount, 2);
        await tester.tap(find.text('Finish').first);
        await tester.pumpAndSettle();
        return s;
      }

      testWidgets('asks to mark them done; Mark done saves them, as typed, then finishes as usual', (tester) async {
        final s = await fillTwo(tester);
        expect(find.text('No sets marked done'), findsOneWidget);
        expect(find.text("A set is saved once you tap its ✓. Mark the 2 sets you filled in as done?"), findsOneWidget);
        await tester.tap(find.text('Mark done'));
        await tester.pumpAndSettle();
        final stored = await s.app.sessions.getAllSets();
        expect([for (final e in stored) (e.setNumber, e.actualWeight, e.actualReps)], [(1, 40.0, 5), (2, 100.0, 8)]);
        expect(s.rest.isActive, isFalse, reason: 'no rest: the workout is finishing');

        expect(find.text('Finish workout?'), findsOneWidget, reason: 'with the real totals');
        expect(find.textContaining('1 planned set not logged'), findsOneWidget);
        await tester.tap(find.text('Finish').last);
        await tester.pumpAndSettle();
        expect(find.byType(WorkoutSummaryScreen), findsOneWidget);
      });

      testWidgets('Cancel keeps the workout open, every row as typed', (tester) async {
        final s = await fillTwo(tester);
        await tester.tap(find.text('Cancel'));
        await tester.pumpAndSettle();
        expect(find.byType(ActiveSessionScreen), findsOneWidget);
        final squat = s.controller.exercises.single;
        expect(squat.sets, isEmpty);
        expect(s.controller.rowValues(squat, (setNumber: 1, side: null)).weightKg, 40);
        expect(s.controller.rowValues(squat, (setNumber: 2, side: null)).reps, 8);
        expect(await s.app.sessions.getSession(s.controller.session.id), isNotNull);
      });

      testWidgets('the question fits at 200% on a 360 × 640 phone', (tester) async {
        tester.platformDispatcher.textScaleFactorTestValue = 2;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        await fillTwo(tester, size: const Size(360, 640));
        expect(tester.takeException(), isNull);
        expect(find.text('Mark done'), findsOneWidget);
        await tester.tap(find.text('Mark done'));
        await tester.pumpAndSettle();
        expect(find.text('Finish workout?'), findsOneWidget);
      });
    });
  });

  testWidgets('a summary for a workout that is gone just says it was saved', (tester) async {
    await pumpApp(tester);
    await openSummary(tester, 'nothing');
    expect(find.text('Workout saved'), findsOneWidget);
    await tester.tap(find.text('Done'));
    await tester.pumpAndSettle();
    expect(find.byType(MainShell), findsOneWidget);
  });
}
