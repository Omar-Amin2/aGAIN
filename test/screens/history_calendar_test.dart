// History › Calendar (Hevy H19): the week streak and rest days, a month
// grid per month with workout days filled, and a workout day opening its
// workout (or a list of them).
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/intl.dart';
import 'package:workout_tracker/models/set_entry.dart';
import 'package:workout_tracker/models/workout_session.dart';
import 'package:workout_tracker/screens/active_session_screen.dart';
import 'package:workout_tracker/screens/history_screen.dart';
import 'package:workout_tracker/screens/main_shell.dart';
import 'package:workout_tracker/utils/date_grouping.dart';
import 'package:workout_tracker/widgets/history_calendar.dart';
import 'package:workout_tracker/widgets/session_tile.dart';

import '../support/fonts.dart';
import '../support/harness.dart';

DateTime get _today => DateUtils.dateOnly(DateTime.now());

var _n = 0;

/// A finished one-set workout [daysAgo] days back at [hour].
Future<void> _log(AppHarness app, int daysAgo, {int hour = 9}) async {
  final id = 'cal-${_n++}';
  final start = DateTime(_today.year, _today.month, _today.day - daysAgo, hour);
  await app.sessions.insertSession(WorkoutSession(id: id, date: start, durationSeconds: 0));
  await app.sessions.insertSet(SetEntry(
    id: '$id-1',
    sessionId: id,
    exerciseId: 'seed-back-squat',
    actualReps: 5,
    actualWeight: 100,
    setNumber: 1,
    loggedAt: start.add(const Duration(minutes: 5)),
  ));
  await app.sessions.finishSession(id, 3000, start.add(const Duration(minutes: 50)));
}

Future<void> _openCalendar(WidgetTester tester, AppHarness app) async {
  await app.history.load();
  MainShell.openProgress(
      tester.element(find.descendant(of: find.byType(MainShell), matching: find.byType(Scaffold)).first),
      ProgressSegment.history,
  );
  await tester.pumpAndSettle();
  expect(find.byType(HistoryCalendar), findsOneWidget);
}

/// The workout day [day] as a screen reader finds it.
Finder _day(DateTime day) =>
    find.bySemanticsLabel(RegExp('^${RegExp.escape(DateFormat.MMMMEEEEd().format(day))}(, today)?, '));

void main() {
  setUpAll(loadAppFonts);

  testWidgets(
    'empty History still shows the calendar and its in-calendar logging action', (tester) async {
      await pumpApp(tester);
      MainShell.openProgress(
        tester.element(
          find
              .descendant(
                of: find.byType(MainShell),
                matching: find.byType(Scaffold),
              )
              .first,
        ),
        ProgressSegment.history,
      );
      await tester.pumpAndSettle();

      expect(find.byType(HistoryCalendar), findsOneWidget);
      expect(find.text('No workouts yet'), findsOneWidget);
      expect(find.text('Tap a date to log a workout'), findsOneWidget);
      expect(
        find.byTooltip('Choose an earlier date'),
        findsOneWidget,
        reason: 'older dates remain reachable from the calendar',
      );
      expect(
        find.text('Log a past workout'), findsNothing,
        reason: 'the yellow action only appears after selecting a date',
      );
      expect(
        find.text('Create a routine'),
        findsNothing,
        reason: 'routine creation stays in the Routines section',
      );
    },
  );

  testWidgets('Calendar is the only History view', (tester) async {
    final app = await pumpApp(tester);
    await _log(app, 1);
    await app.history.load();
    MainShell.openProgress(
      tester.element(
        find
            .descendant(
              of: find.byType(MainShell),
              matching: find.byType(Scaffold),
            )
            .first,
      ),
      ProgressSegment.history,
    );
    await tester.pumpAndSettle();
    expect(find.byType(HistoryCalendar), findsOneWidget);
    expect(find.byType(PageView), findsNothing);
    for (final label in ['Day', 'Week', 'Month']) {
      expect(
        find.text(label),
        findsNothing,
        reason: '$label selector is removed',
      );
    }
  });

  testWidgets('Calendar is primary; compact streak and rest stats follow it', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    final app = await pumpApp(tester);
    await _log(app, 3);
    await _openCalendar(tester, app);

    final dates = [for (final s in app.history.sessions) s.date];
    final streak = weekStreak(dates, now: DateTime.now());
    final stats = find.byKey(const ValueKey('history-stats'));
    expect(
      find.descendant(of: stats, matching: find.text('$streak')),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: stats,
        matching: find.text(streak == 1 ? 'week in a row' : 'weeks in a row'),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(of: stats, matching: find.text('3')),
      findsOneWidget,
      reason: 'three days since the workout',
    );
    expect(
      find.descendant(of: stats, matching: find.text('rest days')),
      findsOneWidget,
    );
    final month = find.text(DateFormat.yMMMM().format(_today));
    expect(month, findsOneWidget);
    expect(tester.getTopLeft(month).dy, lessThan(tester.getTopLeft(stats).dy));

    final day = DateTime(_today.year, _today.month, _today.day - 3);
    expect(_day(day), findsOneWidget, reason: 'the workout day is a labelled button');
    expect(tester.getSemantics(_day(day)), isSemantics(isButton: true, hasTapAction: true));
    semantics.dispose();
  });

  testWidgets('a workout day opens its workout; a day with two lists them', (tester) async {
    final semantics = tester.ensureSemantics();
    final app = await pumpApp(tester);
    await _log(app, 1);
    await _log(app, 0, hour: 6);
    await _log(app, 0, hour: 7);
    await _openCalendar(tester, app);
    expect(find.text('Today'), findsOneWidget, reason: 'trained today: no rest days');

    await tester.tap(_day(_today.subtract(const Duration(days: 1))));
    await tester.pumpAndSettle();
    expect(find.text('Date and time'), findsOneWidget, reason: 'the workout\'s own sheet');
    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();

    expect(find.bySemanticsLabel(RegExp(r', today, 2 workouts$')), findsOneWidget);
    await tester.tap(_day(_today));
    await tester.pumpAndSettle();
    expect(find.text(DateFormat.MMMMEEEEd().format(_today)), findsOneWidget);
    expect(find.byType(SessionTile), findsNWidgets(2));
    await tester.tap(find.byType(SessionTile).first);
    await tester.pumpAndSettle();
    expect(find.text('Date and time'), findsOneWidget);
    semantics.dispose();
  });

  testWidgets("a workout deleted from a day's list leaves its Undo in reach, and the list closed", (tester) async {
    final app = await pumpApp(tester);
    await _log(app, 1, hour: 6);
    await _log(app, 1, hour: 7);
    await _openCalendar(tester, app);
    await tester.tap(_day(_today.subtract(const Duration(days: 1))));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(SessionTile).first);
    await tester.pumpAndSettle();
    expect(find.byType(SessionTile), findsNothing, reason: 'the day\'s list closed for the workout\'s sheet');
    await tester.ensureVisible(find.text('Delete workout'));
    await tester.tap(find.text('Delete workout'));
    await tester.pumpAndSettle();
    expect(app.history.sessions, hasLength(1));
    expect(find.byType(BottomSheet), findsNothing, reason: 'no sheet left over the snackbar');
    await tester.tap(find.text('Undo').hitTestable());
    await tester.pumpAndSettle();
    expect(app.history.sessions, hasLength(2));
  });

  testWidgets('months go back to the first workout, six at a time', (tester) async {
    final app = await pumpApp(tester);
    await _log(app, 0);
    await _log(app, 300); // about ten months back
    await _openCalendar(tester, app);
    final firstMonth = DateTime(_today.year, _today.month, _today.day - 300);
    final months = (_today.year - firstMonth.year) * 12 + _today.month - firstMonth.month + 1;

    Finder header(DateTime m) => find.text(DateFormat.yMMMM().format(m));
    final oldest = find.text(DateFormat.yMMMM().format(firstMonth));
    expect(oldest, findsNothing);
    final list = find.descendant(of: find.byType(HistoryScreen), matching: find.byType(Scrollable)).first;
    await tester.scrollUntilVisible(find.text('Show earlier months'), 300, scrollable: list);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Show earlier months'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(oldest, 300, scrollable: list);
    await tester.pumpAndSettle();
    expect(oldest, findsOneWidget);
    expect(find.text('Show earlier months'), findsNothing, reason: 'all $months months shown');
    expect(header(DateTime(firstMonth.year, firstMonth.month - 1)), findsNothing,
        reason: 'nothing before the first workout');
  });

  for (final size in [const Size(360, 640), phoneSize, const Size(1024, 768)]) {
    testWidgets('at ${size.width.toInt()} dp every workout day is a 48 dp target', (tester) async {
      final semantics = tester.ensureSemantics();
      tester.platformDispatcher.textScaleFactorTestValue = size.width == 360 ? 1.3 : 1;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final app = await pumpApp(tester, size: size);
      for (final d in [0, 2, 4, 9, 16]) {
        await _log(app, d);
      }
      await _openCalendar(tester, app);
      expect(tester.takeException(), isNull);
      final day = _day(_today);
      expect(tester.getSize(day).width, greaterThanOrEqualTo(48));
      for (final g in [androidTapTargetGuideline, labeledTapTargetGuideline]) {
        await expectLater(tester, meetsGuideline(g));
      }
      semantics.dispose();
    });
  }

  for (final (first, name) in [(DateTime.monday, 'Monday'), (DateTime.saturday, 'Saturday')]) {
    testWidgets('with weeks starting on $name, the months and the streak start on $name',
        (tester) async {
      final app = await pumpApp(tester, prefs: {'settings.weekStart': first});
      expect(app.settings.weekStart, first);
      await _log(app, 0);
      await _openCalendar(tester, app);
      expect(tester.widget<HistoryCalendar>(find.byType(HistoryCalendar)).firstWeekday, first);

      // This month's first day sits in the column of its weekday, counted
      // from the first weekday.
      final month = DateTime(_today.year, _today.month);
      final grid = find.byType(GridView).first;
      final one = find.descendant(of: grid, matching: find.text('1')).first;
      final column = ((tester.getCenter(one).dx - tester.getTopLeft(grid).dx) /
              (tester.getSize(grid).width / 7))
          .floor();
      expect(column, (month.weekday - first) % 7);

      // The weekday initials above the grid start from it too.
      final names = MaterialLocalizations.of(tester.element(find.byType(HistoryCalendar))).narrowWeekdays;
      final initials = [for (var i = 0; i < 7; i++) names[(first + i) % 7]];
      expect(initials.first, first == DateTime.monday ? 'M' : 'S');
      final row = find.ancestor(of: find.text(initials[1]).first, matching: find.byType(Row)).first;
      expect([for (final t in tester.widgetList<Text>(find.descendant(of: row, matching: find.byType(Text)))) t.data],
          initials);

      final dates = [for (final s in app.history.sessions) s.date];
        final streak = weekStreak(
          dates,
          now: DateTime.now(),
          firstWeekday: first,
        );
        final stats = find.byKey(const ValueKey('history-stats'));
        expect(
          find.descendant(of: stats, matching: find.text(streak == 1 ? 'week in a row' : 'weeks in a row',
            ),
          ),
          findsOneWidget,
        );
    });
  }

  testWidgets('History has no alternate list selectors', (tester) async {
    final app = await pumpApp(tester);
    await _log(app, 1);
    await _openCalendar(tester, app);
    for (final label in ['Day', 'Week', 'Month']) {
      expect(find.text(label), findsNothing);
  }
    expect(
      find.byType(SessionTile),
      findsNothing,
      reason: 'workouts open from their calendar dates',
    );
    expect(
      find.text('Log a past workout'),
      findsNothing,
      reason: 'there is no standalone action outside a selected date sheet',
    );
});

  testWidgets(
    'choose an earlier date opens the existing picker and carries that date into logging',
    (tester) async {
      final app = await pumpApp(tester);
      await app.routines.save(testRoutine, testRoutineItems);
      await _openCalendar(tester, app);
      await tester.tap(find.byTooltip('Choose an earlier date'));
      await tester.pumpAndSettle();
      expect(find.byType(DatePickerDialog), findsOneWidget);
      final picker = tester.widget<DatePickerDialog>(
        find.byType(DatePickerDialog),
      );
      expect(picker.lastDate, DateUtils.dateOnly(DateTime.now()));
      await tester.tap(find.byTooltip('Switch to input'));
      await tester.pumpAndSettle();
      final older = DateTime(_today.year - 1, 1, 15);
      await tester.enterText(
        find.byType(TextField).last,
        DateFormat.yMd().format(older),
      );
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Freeform workout'));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<ActiveSessionScreen>(find.byType(ActiveSessionScreen))
            .controller
            .loggedFor,
        older,
      );
    },
  );
}
