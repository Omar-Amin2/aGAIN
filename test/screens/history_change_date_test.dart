// History › session detail › "Date and time" (F59, it was "Change date"):
// the date picker moves a finished workout to another day, keeping its time
// of day and length; the time it started and its length can be set too.
import 'package:clock/clock.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/intl.dart';
import 'package:workout_tracker/models/set_entry.dart';
import 'package:workout_tracker/models/workout_session.dart';
import 'package:workout_tracker/screens/main_shell.dart';
import 'package:workout_tracker/services/health_exporter.dart';
import 'package:workout_tracker/utils/date_grouping.dart' show movedSessionStart;
import 'package:workout_tracker/widgets/adaptive.dart';
import '../support/harness.dart';

import '../support/history.dart';

DateTime get _today => DateUtils.dateOnly(DateTime.now());

DateTime _daysAgo(int days, int hour, [int minute = 0, int second = 0]) =>
    DateTime(_today.year, _today.month, _today.day - days, hour, minute, second);

/// A finished freeform workout from [start], [minutes] long (or [seconds]),
/// with one set logged 5 minutes in. History reloads.
Future<void> _log(AppHarness app, DateTime start, {int minutes = 50, int? seconds}) async {
  await app.sessions.insertSession(WorkoutSession(id: 'w', date: start, durationSeconds: 0));
  await app.sessions.insertSet(SetEntry(
    id: 'w-1',
    sessionId: 'w',
    exerciseId: 'seed-back-squat',
    actualReps: 5,
    actualWeight: 100,
    setNumber: 1,
    loggedAt: start.add(const Duration(minutes: 5)),
  ));
  final length = seconds ?? minutes * 60;
  await app.sessions.finishSession('w', length, start.add(Duration(seconds: length)));
  await app.history.load();
}

/// Opens History and the workout's detail sheet.
Future<void> _openDetail(WidgetTester tester, DateTime day) async {
  MainShell.openProgress(
      tester.element(find.descendant(of: find.byType(MainShell), matching: find.byType(Scaffold)).first),
      ProgressSegment.history);
  await tester.pumpAndSettle();
  await tapCalendarWorkoutDay(tester, day);
}

/// Opens "Date and time".
Future<void> _openTiming(WidgetTester tester) async {
  await tester.tap(find.widgetWithText(AdaptiveTextButton, 'Date and time'));
  await tester.pumpAndSettle();
}

Future<void> _save(WidgetTester tester) async {
  await tester.tap(find.text('Save'));
  await tester.pumpAndSettle();
}

/// Opens "Date and time", taps its Date, types [day] into the picker's text
/// field, and Saves.
Future<void> _pick(WidgetTester tester, DateTime day, {bool confirm = true}) async {
  await _openTiming(tester);
  await _pickDay(tester, day, confirm: confirm);
  await _save(tester);
}

Future<void> _pickDay(WidgetTester tester, DateTime day, {bool confirm = true}) async {
  await tester.tap(find.text('Date'));
  await tester.pumpAndSettle();
  expect(find.text('Workout date'), findsOneWidget);
  await tester.tap(find.byTooltip('Switch to input'));
  await tester.pumpAndSettle();
  await tester.enterText(find.descendant(of: find.byType(DatePickerDialog), matching: find.byType(TextField)),
      DateFormat('MM/dd/yyyy').format(day));
  await tester.tap(find.text(confirm ? 'OK' : 'Cancel'));
  await tester.pumpAndSettle();
}

String _when(DateTime d) =>
    '${DateFormat.EEEE().format(d)}, ${DateFormat.MMMd().format(d)} · ${DateFormat.jm().format(d)}'; // F185

void main() {
  test('a moved workout keeps its time of day; it never ends in the future', () {
    final session = WorkoutSession(
        id: 'w', date: DateTime(2026, 3, 2, 18, 30, 15, 250), durationSeconds: 3600);
    final now = DateTime(2026, 3, 10, 12);
    expect(movedSessionStart(session, DateTime(2026, 2, 27), now: now),
        DateTime(2026, 2, 27, 18, 30, 15, 250));
    // Today at 18:30 would end at 19:30, still to come at noon: it ends now.
    expect(movedSessionStart(session, DateTime(2026, 3, 10), now: now), DateTime(2026, 3, 10, 11));
    // Earlier today is fine.
    expect(movedSessionStart(session, DateTime(2026, 3, 10), now: DateTime(2026, 3, 10, 21)),
        DateTime(2026, 3, 10, 18, 30, 15, 250));
  });

  testWidgets('Date and time moves the workout, its end and its sets to the day picked',
      (tester) async {
    final app = await pumpApp(tester);
    final start = _daysAgo(3, 10, 15, 30);
    await _log(app, start);
    await _openDetail(tester, app.history.sessions.single.date);
    expect(find.text('${_when(start)} · 50 min'), findsOneWidget);

    // Today is the last day on offer: a workout can't be moved ahead.
    await _openTiming(tester);
    await tester.tap(find.text('Date'));
    await tester.pumpAndSettle();
    final picker = tester.widget<DatePickerDialog>(find.byType(DatePickerDialog));
    expect((picker.initialDate, picker.lastDate), (DateUtils.dateOnly(start), _today));
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    await _save(tester);

    final day = _daysAgo(10, 0);
    await _pick(tester, day);
    final moved = app.history.sessions.single;
    final expected = DateTime(day.year, day.month, day.day, 10, 15, 30);
    expect(moved.date, expected);
    expect(moved.durationSeconds, 50 * 60);
    expect(moved.finishedAt, expected.add(const Duration(minutes: 50)));
    expect(app.history.setsFor('w').single.loggedAt, expected.add(const Duration(minutes: 5)),
        reason: 'the set moves with its workout');

    // The open sheet follows the stored workout.
    expect(find.text('${_when(expected)} · 50 min'), findsOneWidget);
    expect(find.text('${_when(start)} · 50 min'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('cancelling the picker, or picking the same day, changes nothing', (tester) async {
    final app = await pumpApp(tester);
    final start = _daysAgo(2, 7, 45);
    await _log(app, start);
    await _openDetail(tester, app.history.sessions.single.date);

    await _pick(tester, _daysAgo(5, 0), confirm: false);
    expect(app.history.sessions.single.date, start);
    await _pick(tester, DateUtils.dateOnly(start));
    expect(app.history.sessions.single.date, start);
  });

  testWidgets('moved to today at an hour still to come, it ends now instead', (tester) async {
    final app = await pumpApp(tester);
    // Yesterday at 23:30; today at 23:30 would end after midnight tonight.
    await _log(app, _daysAgo(1, 23, 30), minutes: 60);
    await _openDetail(tester, app.history.sessions.single.date);

    // The app reads `clock`, which follows the test's fake time.
    final before = clock.now();
    await _pick(tester, _today);
    final after = clock.now();
    final moved = app.history.sessions.single;
    expect(moved.durationSeconds, 3600);
    expect(moved.finishedAt!.isAfter(after), isFalse, reason: 'ends no later than now');
    expect(moved.finishedAt!.isBefore(before.subtract(const Duration(seconds: 1))), isFalse);
  });

  testWidgets('a move that fails to save says so and keeps the workout where it was',
      (tester) async {
    late FlakySessionRepository repo;
    final app = await pumpApp(tester, sessionRepository: (db) => repo = FlakySessionRepository(db));
    final start = _daysAgo(3, 18);
    await _log(app, start);
    repo.failTiming = true;
    await _openDetail(tester, app.history.sessions.single.date);

    await _pick(tester, _daysAgo(6, 0));
    expect(tester.takeException(), isNull);
    const failed = 'Couldn\'t save that change. Please try again.';
    expect(find.text(failed), findsOneWidget, reason: 'in the sheet, still open');
    expect(app.history.sessions.single.date, start);

    repo.failTiming = false;
    await _save(tester);
    expect(find.text(failed), findsNothing);
    expect(app.history.sessions.single.date, _daysAgo(6, 18));
  });

  /// Types [hour]:[minute] into the time picker "Started at" opens.
  Future<void> pickTime(WidgetTester tester, int hour, int minute) async {
    await tester.tap(find.text('Started at'));
    await tester.pumpAndSettle();
    expect(find.text('Workout started at'), findsOneWidget);
    await tester.tap(find.byIcon(Icons.keyboard_outlined));
    await tester.pumpAndSettle();
    final fields = find.descendant(of: find.byType(TimePickerDialog), matching: find.byType(TextField));
    await tester.enterText(fields.at(0), '${hour > 12 ? hour - 12 : hour}');
    await tester.enterText(fields.at(1), '$minute'.padLeft(2, '0'));
    await tester.tap(find.text(hour >= 12 ? 'PM' : 'AM'));
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
  }

  testWidgets("the time it started and its length are set there too; a date moved alone keeps 47:23 (F59)",
      (tester) async {
    final app = await pumpApp(tester);
    final start = _daysAgo(2, 8, 4);
    await _log(app, start, seconds: 47 * 60 + 23);
    await _openDetail(tester, app.history.sessions.single.date);

    // Logged at 8 in the morning, done at 6 in the evening.
    await _openTiming(tester);
    await pickTime(tester, 18, 0);
    await _save(tester);
    var s = app.history.sessions.single;
    expect(s.date, _daysAgo(2, 18));
    expect(s.durationSeconds, 47 * 60 + 23, reason: 'the length untouched');
    expect(app.history.setsFor('w').single.loggedAt, _daysAgo(2, 18, 5), reason: 'the set moves with it');

    // A date moved alone keeps the seconds of its length, for Trends.
    await _pick(tester, _daysAgo(4, 0));
    s = app.history.sessions.single;
    expect((s.date, s.durationSeconds), (_daysAgo(4, 18), 47 * 60 + 23));

    // The length, with its stepper: 47 is on the 5-minute grid at 45, +5 is 50.
    await _openTiming(tester);
    await tester.tap(find.byTooltip('5 minutes more'));
    await _save(tester);
    s = app.history.sessions.single;
    expect((s.date, s.durationSeconds), (_daysAgo(4, 18), 50 * 60));
    expect(s.finishedAt, _daysAgo(4, 18, 50));
    expect(tester.takeException(), isNull);
  });

  testWidgets('a time picked that would end after now is turned down, not changed for the lifter (F59)',
      (tester) async {
    final app = await pumpApp(tester);
    final start = _daysAgo(0, 0, 10);
    await _log(app, start, minutes: 30);
    await _openDetail(tester, app.history.sessions.single.date);
    await _openTiming(tester);
    await pickTime(tester, 23, 59);
    await _save(tester);
    expect(find.text('It would end after now. Pick an earlier time or a shorter length.'), findsOneWidget);
    expect(app.history.sessions.single.date, start);
  });

  testWidgets("Date and time moves the workout's Apple Health copy too (F273)", (tester) async {
    final health = FakeHealthExporter();
    final app = await pumpApp(tester, health: health, prefs: {HealthExport.enabledKey: true});
    final start = _daysAgo(3, 10, 15, 30);
    await _log(app, start);
    // As finishing it sent it.
    health.saved.add(HealthWorkout.of(app.history.sessions.single, title: 'Freeform workout',
        ),
      );
    await _openDetail(tester, app.history.sessions.single.date);
    await _pick(tester, _daysAgo(10, 0));

    final moved = app.history.sessions.single;
    final copy = health.replaced.single;
    expect((copy.id, copy.start, copy.end), (moved.id, moved.date, moved.date.add(const Duration(minutes: 50))));
  });

  testWidgets('with Health off, or the workout never sent, nothing moves there', (tester) async {
    final health = FakeHealthExporter();
    final app = await pumpApp(tester, health: health);
    await _log(app, _daysAgo(3, 10));
    health.saved.add(HealthWorkout.of(app.history.sessions.single, title: 'Freeform workout',
        ),
      );
    await _openDetail(tester, app.history.sessions.single.date);
    await _pick(tester, _daysAgo(10, 0));
    expect(health.replaced, isEmpty, reason: 'the switch is off');
  });
}
