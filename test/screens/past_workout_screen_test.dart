// History › Calendar's "Log a past workout" (hevy-reference H19): an empty
// past day is a button that offers it; the workout reads as that day's
// while it is put together, and once finished it is saved on that day, as
// long as the lifter says it took. Today's empty cell offers one done
// earlier today (F58); the days to come offer nothing on the calendar.
// Any other day up to today is offered through a date picker in the
// calendar's month header. With routines, it asks which workout it was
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
    MainShell.openProgress(
        tester.element(find.descendant(of: find.byType(MainShell), matching: find.byType(Scaffold)).first),
        ProgressSegment.history,
    );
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
    expect(emptyDay(today()), findsNothing, reason: "today's empty cell says it is today");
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

  testWidgets("today's empty cell logs one done earlier today, with today's own copy (F58)", (tester) async {
    final semantics = tester.ensureSemantics();
    final app = await pumpApp(tester);
    await app.routines.save(testRoutine, testRoutineItems);
    await logFinished(app, null, ago: const Duration(days: 10));
    await openCalendar(tester);

    final todayCell = find.bySemanticsLabel('${DateFormat.MMMMEEEEd().format(today())}, today, no workout');
    await tester.ensureVisible(todayCell);
    await tester.pumpAndSettle();
    expect(tester.getSemantics(todayCell), isSemantics(isButton: true, hasTapAction: true));
    await tester.tap(todayCell);
    await tester.pumpAndSettle();
    expect(find.textContaining('No workout logged yet today'), findsOneWidget);
    expect(find.textContaining('No workout logged on this day'), findsNothing);
    await tester.tap(find.text('Log a past workout').last);
    await tester.pumpAndSettle();

    expect(find.text('Earlier today'), findsOneWidget, reason: "the question's day");
    await tester.tap(find.text('Freeform workout').last);
    await tester.pumpAndSettle();
    final c = tester.widget<ActiveSessionScreen>(find.byType(ActiveSessionScreen)).controller;
    expect((c.loggedFor, c.isFreeform), (today(), true), reason: 'a past workout, not a live one');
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

  // As its summary, History and Trends measure it (F266): one dated before
  // the squat's first workout is that exercise's baseline.
  for (final (daysAgo, record) in [(2, true), (10, false)]) {
    testWidgets(
        'logged for $daysAgo days ago, its sets are measured against the workouts before it only: '
        '${record ? 'a record' : 'no record'} over 5 days ago\'s 100 × 5', (tester) async {
      final app = await pumpApp(tester);
      await logFinished(app, null, ago: const Duration(days: 5)); // 100 × 5
      unawaited(startWorkout(tester.element(find.byType(MainShell)),
          loggedFor: today().subtract(Duration(days: daysAgo)),
          ),
        );
      await tester.pumpAndSettle();
      final c = tester.widget<ActiveSessionScreen>(find.byType(ActiveSessionScreen)).controller;
      final squat = c.addExercise(app.library.find('seed-back-squat')!);
      await tester.pumpAndSettle();
      c.updateDraft(squat, reps: 5, weight: 105);
      final outcome = c.logNext(squat)!;
      expect(await outcome.saved, isNull);
      await tester.pumpAndSettle();
      expect((outcome.records.isNotEmpty, squat.prEntryIds.isNotEmpty), (record, record));
    });
  }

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

  testWidgets(
    "with nothing logged yet, the calendar offers Log a past workout, for a day picked",
      (tester) async {
    final app = await pumpApp(tester);
    MainShell.openProgress(
        tester.element(find.descendant(of: find.byType(MainShell), matching: find.byType(Scaffold)).first),
        ProgressSegment.history);
    await tester.pumpAndSettle();
    expect(find.text('No workouts yet'), findsOneWidget);
    await tester.tap(find.byTooltip('Choose an earlier date'));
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

  testWidgets(
    "from the calendar action, for earlier today; closing the question starts nothing",
      (tester) async {
    final app = await pumpApp(tester);
    await app.routines.save(testRoutine, testRoutineItems);
    await logFinished(app, null, ago: const Duration(days: 3));
    MainShell.openProgress(
        tester.element(find.descendant(of: find.byType(MainShell), matching: find.byType(Scaffold)).first),
        ProgressSegment.history);
    await tester.pumpAndSettle();
    expect(find.byType(HistoryCalendar),
        findsOneWidget, reason: 'the calendar is the only History view',
      );

    Future<void> pickToday() async {
        final action = find.descendant(
          of: find.byType(HistoryCalendar),
          matching: find.byTooltip('Choose an earlier date'),
        );
        await tester.ensureVisible(action);
        await tester.tap(action);
        await tester.pumpAndSettle();
        await tester.tap(find.byTooltip('Switch to input'));
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byType(TextField).last,
          DateFormat.yMd().format(today()),
        );
      await tester.tap(find.text('OK'));
        await tester.pumpAndSettle();
      }

      await pickToday();
      expect(
        find.text('Earlier today'),
        findsOneWidget,
        reason: "the question's day",
      );
      await tester.tap(find.byTooltip('Close'));
      await tester.pumpAndSettle();
      expect(find.byType(ActiveSessionScreen), findsNothing);

      await pickToday();
      await tester.tap(
        find.text('Freeform workout').last,
      ); // the question's, over History's tile
    await tester.pumpAndSettle();
    final c = tester.widget<ActiveSessionScreen>(find.byType(ActiveSessionScreen)).controller;
    expect((c.loggedFor, c.isFreeform), (today(), true));
    expect(find.text('Earlier today'), findsOneWidget, reason: "the workout's header");
  });

  testWidgets('the calendar action reaches a day before its first month', (
    tester,
  ) async {
    final app = await pumpApp(tester);
    await logFinished(app, null, ago: const Duration(days: 3));
    await openCalendar(tester);
    expect(find.text('Show earlier months'), findsNothing, reason: 'the calendar starts at the first workout');
    final before = DateTime(today().year - 1, 1, 15);
    await tester.tap(find.descendant(
        of: find.byType(HistoryCalendar),
        matching: find.byTooltip('Choose an earlier date'),
      ),
    );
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
