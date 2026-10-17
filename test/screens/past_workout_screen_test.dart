// History › Calendar's "Log a past workout" (hevy-reference H19): an empty
// past day is a button that offers it; the workout reads as that day's
// while it is put together, and once finished it is saved on that day, as
// long as the lifter says it took. Today and the days to come offer
// nothing. Any other past day is offered through a date picker: above the
// calendar (a day before its first month) and under History's empty state
// (nothing logged yet: a lifter switching from a paper log).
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

  testWidgets("its finish asks when it started too: yesterday's 6 pm workout logged this morning (F59)",
      (tester) async {
    final app = await pumpApp(tester);
    final day = today().subtract(const Duration(days: 1));
    unawaited(startWorkout(tester.element(find.byType(MainShell)), loggedFor: day));
    await tester.pumpAndSettle();
    final c = tester.widget<ActiveSessionScreen>(find.byType(ActiveSessionScreen)).controller;
    final squat = c.addExercise(app.library.find('seed-back-squat')!);
    expect(await c.logNext(squat)!.saved, isNull);
    await tester.pumpAndSettle();
    // The Duration sheet leaves it to the finish: its rules are today's.
    await tester.tap(find.bySemanticsLabel(RegExp(r'\. Duration')));
    await tester.pumpAndSettle();
    expect(find.text('Duration'), findsOneWidget);
    expect(find.text('Started at'), findsNothing);
    await tester.tap(find.byTooltip('Close'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Finish').first);
    await tester.pumpAndSettle();

    // Offered at the time logging began, to change.
    final began = MaterialLocalizations.of(tester.element(find.text('Started at')))
        .formatTimeOfDay(TimeOfDay.fromDateTime(c.startedAt));
    expect(find.bySemanticsLabel('Started at $began. Change'), findsOneWidget);
    await tester.tap(find.text('Started at'));
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.keyboard_outlined));
    await tester.pumpAndSettle();
    final fields = find.descendant(of: find.byType(TimePickerDialog), matching: find.byType(TextField));
    await tester.enterText(fields.at(0), '6');
    await tester.enterText(fields.at(1), '00');
    await tester.tap(find.text('PM'));
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextField, 'Length'), '60');
    await tester.tap(find.text('Finish').last);
    await tester.pumpAndSettle();

    final saved = app.history.sessions.firstWhere((s) => s.id == c.session.id);
    expect(saved.date, DateTime(day.year, day.month, day.day, 18));
    expect(saved.durationSeconds, 3600);
  });

  testWidgets('a paper log typed in without a ✓: Mark done saves the sets, then it asks how long it took (F196)',
      (tester) async {
    final app = await pumpApp(tester);
    final day = today().subtract(const Duration(days: 2));
    unawaited(startWorkout(tester.element(find.byType(MainShell)), loggedFor: day));
    await tester.pumpAndSettle();
    final c = tester.widget<ActiveSessionScreen>(find.byType(ActiveSessionScreen)).controller;
    final squat = c.addExercise(app.library.find('seed-back-squat')!);
    c.updateDraft(squat, weight: 60, row: (setNumber: 1, side: null));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Finish').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Mark done'));
    await tester.pumpAndSettle();
    expect(find.text('How long did it take?'), findsOneWidget);
    expect((await app.sessions.getAllSets()).single.actualWeight, 60);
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
    // The picker starts on yesterday: the last day it offers.
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    final c = tester.widget<ActiveSessionScreen>(find.byType(ActiveSessionScreen)).controller;
    expect(c.loggedFor, today().subtract(const Duration(days: 1)));
    expect(c.isFreeform, isTrue);
    expect(app.history.sessions, isEmpty);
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
