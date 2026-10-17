// History › Calendar's "Log a past workout" (hevy-reference H19): an empty
// past day is a button that offers it; the workout reads as that day's
// while it is put together, and once finished it is saved on that day, as
// long as the lifter says it took. Today and the days to come offer
// nothing on the calendar. Any other day up to today is offered through a
// date picker: above the calendar (a day before its first month), in
// History's header and under its empty state (nothing logged yet: a lifter
// switching from a paper log). With routines, it asks which workout it was
// (F58).
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/intl.dart';
import 'package:workout_tracker/screens/active_session_screen.dart';
import 'package:workout_tracker/screens/main_shell.dart';
import 'package:workout_tracker/screens/workout_launcher.dart';
import 'package:workout_tracker/screens/workout_summary_screen.dart';
import 'package:workout_tracker/widgets/history_calendar.dart';

import '../support/fonts.dart';
import '../support/harness.dart';
import '../support/workouts.dart';

void main() {
  setUpAll(loadAppFonts);

  DateTime today() => DateUtils.dateOnly(DateTime.now());

  Future<void> openCalendar(WidgetTester tester) async {
    MainShell.goTo(
        tester.element(find.descendant(of: find.byType(MainShell), matching: find.byType(Scaffold)).first),
        AppTab.history);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Calendar'));
    await tester.pumpAndSettle();
    expect(find.byType(HistoryCalendar), findsOneWidget);
  }

  Finder emptyDay(DateTime day) => find.bySemanticsLabel('${DateFormat.MMMMEEEEd().format(day)}, no workout');

  testWidgets('an empty past day offers "Log a past workout": done now, saved on that day', (tester) async {
    final semantics = tester.ensureSemantics();
    final app = await pumpApp(tester);
    await logFinished(app, null, ago: const Duration(days: 10));
    await openCalendar(tester);

    final day = today().subtract(const Duration(days: 5));
    await tester.ensureVisible(emptyDay(day));
    await tester.pumpAndSettle();
    expect(tester.getSemantics(emptyDay(day)), isSemantics(isButton: true, hasTapAction: true));
    expect(emptyDay(today()), findsNothing, reason: 'today: a workout is started as usual');
    await tester.tap(emptyDay(day));
    await tester.pumpAndSettle();
    expect(find.text(DateFormat.MMMMEEEEd().format(day)), findsOneWidget);
    // The sheet's, over the calendar's own.
    await tester.tap(find.text('Log a past workout').last);
    await tester.pumpAndSettle();

    final screen = find.byType(ActiveSessionScreen);
    expect(screen, findsOneWidget);
    final c = tester.widget<ActiveSessionScreen>(screen).controller;
    expect(c.loggedFor, day);
    expect(find.text('Workout on ${DateFormat.MMMd().format(day)}'), findsOneWidget);
    expect(find.text('Past workout'), findsOneWidget);
    expect(find.textContaining(DateFormat.MMMMEEEEd().format(day)), findsOneWidget,
        reason: 'the empty list says which day it is saved on');

    final squat = c.addExercise(app.library.find('seed-back-squat')!);
    c.updateDraft(squat, reps: 5, weight: 100);
    expect(await c.logNext(squat)!.saved, isNull);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Finish').first);
    await tester.pumpAndSettle();
    // How long it took: worked out from its sets and rests, to change.
    expect(find.text('How long did it take?'), findsOneWidget);
    final length = find.widgetWithText(TextField, 'Length');
    expect(tester.widget<TextField>(length).controller!.text, '${c.estimatedLength.inMinutes}');
    await tester.enterText(length, '45');
    await tester.tap(find.byTooltip('5 minutes more'));
    await tester.pump();
    await tester.tap(find.text('Finish').last);
    await tester.pumpAndSettle();

    expect(find.byType(WorkoutSummaryScreen), findsOneWidget);
    final saved = app.history.sessions.firstWhere((s) => s.id == c.session.id);
    expect(DateUtils.isSameDay(saved.date, day), isTrue, reason: 'saved on the day it was logged for');
    expect(saved.durationSeconds, 50 * 60, reason: 'as long as the lifter said');
    expect(find.textContaining(DateFormat('EEEE, MMM d').format(day)), findsOneWidget, reason: 'the summary says so');
    semantics.dispose();
  });

  testWidgets('the finish question fits at 200% on a 360 dp phone, and its X keeps the past workout open',
      (tester) async {
    final semantics = tester.ensureSemantics();
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final app = await pumpApp(tester, size: const Size(360, 640));
    final day = today().subtract(const Duration(days: 2));
    unawaited(startWorkout(tester.element(find.byType(MainShell)), loggedFor: day));
    await tester.pumpAndSettle();
    final c = tester.widget<ActiveSessionScreen>(find.byType(ActiveSessionScreen)).controller;
    final squat = c.addExercise(app.library.find('seed-back-squat')!);
    expect(await c.logNext(squat)!.saved, isNull);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Finish').first);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    for (final g in [androidTapTargetGuideline, labeledTapTargetGuideline, textContrastGuideline]) {
      await expectLater(tester, meetsGuideline(g));
    }
    await tester.tap(find.byTooltip('Close'));
    await tester.pumpAndSettle();
    expect(find.byType(ActiveSessionScreen), findsOneWidget);
    expect((await app.sessions.getSession(c.session.id))!.isFinished, isFalse);
    semantics.dispose();
  });

  testWidgets("with nothing logged yet, History's empty state offers Log a past workout, for a day picked",
      (tester) async {
    final app = await pumpApp(tester);
    MainShell.goTo(
        tester.element(find.descendant(of: find.byType(MainShell), matching: find.byType(Scaffold)).first),
        AppTab.history);
    await tester.pumpAndSettle();
    expect(find.text('No workouts yet'), findsOneWidget);
    await tester.tap(find.text('Log a past workout'));
    await tester.pumpAndSettle();
    // The picker starts on yesterday; today is the last day it offers.
    expect(tester.widget<DatePickerDialog>(find.byType(DatePickerDialog)).lastDate, today());
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    final c = tester.widget<ActiveSessionScreen>(find.byType(ActiveSessionScreen)).controller;
    expect(c.loggedFor, today().subtract(const Duration(days: 1)));
    expect(c.isFreeform, isTrue);
    expect(app.history.sessions, isEmpty);
  });

  testWidgets('a routine done without the phone is logged as that routine (F58)', (tester) async {
    final app = await pumpApp(tester);
    await app.routines.save(testRoutine, testRoutineItems);
    await logFinished(app, null, ago: const Duration(days: 10));
    await openCalendar(tester);
    final day = today().subtract(const Duration(days: 5));
    await tester.ensureVisible(emptyDay(day));
    await tester.pumpAndSettle();
    await tester.tap(emptyDay(day));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Log a past workout').last);
    await tester.pumpAndSettle();

    expect(find.text('Which workout was it?'), findsOneWidget);
    expect(find.text('Freeform workout'), findsOneWidget);
    await tester.tap(find.text('Legs'));
    await tester.pumpAndSettle();
    final c = tester.widget<ActiveSessionScreen>(find.byType(ActiveSessionScreen)).controller;
    expect((c.loggedFor, c.session.routineId), (day, testRoutine.id));
    expect(c.exercises.map((e) => e.exercise.id), ['seed-back-squat'], reason: "the routine's exercises");
    expect(find.text('Legs · ${DateFormat.MMMd().format(day)}'), findsOneWidget);
  });

  testWidgets("from History's header in any view, for earlier today; closing the question starts nothing",
      (tester) async {
    final app = await pumpApp(tester);
    await app.routines.save(testRoutine, testRoutineItems);
    await logFinished(app, null, ago: const Duration(days: 3));
    MainShell.goTo(
        tester.element(find.descendant(of: find.byType(MainShell), matching: find.byType(Scaffold)).first),
        AppTab.history);
    await tester.pumpAndSettle();
    expect(find.byType(HistoryCalendar), findsNothing, reason: 'the Week view');

    Future<void> pickToday() async {
      await tester.tap(find.byTooltip('Log a past workout'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Switch to input'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).last, DateFormat.yMd().format(today()));
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();
    }

    await pickToday();
    expect(find.text('Earlier today'), findsOneWidget, reason: "the question's day");
    await tester.tap(find.byTooltip('Close'));
    await tester.pumpAndSettle();
    expect(find.byType(ActiveSessionScreen), findsNothing);

    await pickToday();
    await tester.tap(find.text('Freeform workout').last); // the question's, over History's tile
    await tester.pumpAndSettle();
    final c = tester.widget<ActiveSessionScreen>(find.byType(ActiveSessionScreen)).controller;
    expect((c.loggedFor, c.isFreeform), (today(), true));
    expect(find.text('Earlier today'), findsOneWidget, reason: "the workout's header");
  });

  testWidgets('above the calendar, Log a past workout reaches a day before its first month', (tester) async {
    final app = await pumpApp(tester);
    await logFinished(app, null, ago: const Duration(days: 3));
    await openCalendar(tester);
    expect(find.text('Show earlier months'), findsNothing, reason: 'the calendar starts at the first workout');
    final before = DateTime(2025, 1, 15);
    await tester.tap(find.text('Log a past workout'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Switch to input'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, DateFormat.yMd().format(before));
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    final c = tester.widget<ActiveSessionScreen>(find.byType(ActiveSessionScreen)).controller;
    expect(c.loggedFor, before);
  });

  testWidgets('at 360 dp and 130% text every past day is a 48 dp labelled target', (tester) async {
    final semantics = tester.ensureSemantics();
    tester.platformDispatcher.textScaleFactorTestValue = 1.3;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final app = await pumpApp(tester, size: const Size(360, 640));
    await logFinished(app, null, ago: const Duration(days: 10));
    await openCalendar(tester);
    expect(tester.takeException(), isNull);
    final day = today().subtract(const Duration(days: 5));
    await tester.ensureVisible(emptyDay(day));
    await tester.pumpAndSettle();
    expect(tester.getSize(emptyDay(day)).width, greaterThanOrEqualTo(48));
    for (final g in [androidTapTargetGuideline, labeledTapTargetGuideline]) {
      await expectLater(tester, meetsGuideline(g));
    }
    semantics.dispose();
  });
}
