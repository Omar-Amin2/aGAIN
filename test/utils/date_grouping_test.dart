import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/l10n/l10n.dart';
import 'package:workout_tracker/services/stats_service.dart';
import 'package:workout_tracker/utils/date_grouping.dart';

void main() {
  group('lastDoneLabel', () {
    // Monday 5 October 2026, early evening.
    final now = DateTime(2026, 10, 5, 18);

    test('never done', () => expect(lastDoneLabel(null, now: now), 'Not done yet'));

    test('today and yesterday in words, by calendar day', () {
      expect(lastDoneLabel(DateTime(2026, 10, 5, 7), now: now), 'Last done today');
      // Late last night is yesterday, though under 24 hours ago.
      expect(lastDoneLabel(DateTime(2026, 10, 4, 23, 30), now: now), 'Last done yesterday');
    });

    test('the short weekday within the week', () {
      expect(lastDoneLabel(DateTime(2026, 9, 29, 18), now: now), 'Last done Tue');
      expect(lastDoneLabel(DateTime(2026, 10, 2, 9), now: now), 'Last done Fri');
    });

    test('a date after that, with the year once it differs', () {
      expect(lastDoneLabel(DateTime(2026, 9, 28, 18), now: now), 'Last done Sep 28');
      expect(lastDoneLabel(DateTime(2025, 12, 30), now: now), 'Last done Dec 30, 2025');
    });

    test('a daylight-saving change does not shift the day', () {
      // Clocks change overnight in many zones in late March; the day count
      // is by calendar date either way.
      final afterChange = DateTime(2026, 3, 30, 9);
      expect(lastDoneLabel(DateTime(2026, 3, 29, 9), now: afterChange), 'Last done yesterday');
      expect(lastDoneLabel(DateTime(2026, 3, 28, 9), now: afterChange), 'Last done Sat');
    });
  });

  group('weekStreak', () {
    // Wednesday 7 October 2026.
    final now = DateTime(2026, 10, 7, 18);

    test('none without workouts', () => expect(weekStreak(const [], now: now), 0));

    test('counts Monday-start weeks in a row, ending this week', () {
      expect(
          weekStreak([
            DateTime(2026, 10, 5, 7), // this week (Mon)
            DateTime(2026, 9, 30), // last week (Wed)
            DateTime(2026, 9, 28), // the same week again
            DateTime(2026, 9, 27, 20), // the week before (Sun)
            DateTime(2026, 9, 6), // after a gap: not counted
          ], now: now),
          3);
    });

    test('this week not trained yet keeps last week\'s streak', () {
      expect(weekStreak([DateTime(2026, 10, 1), DateTime(2026, 9, 22)], now: now), 2);
      expect(weekStreak([DateTime(2026, 9, 22)], now: now), 0, reason: 'last week missed');
    });
  });

  test('weeks start at Monday midnight on every day of the year, daylight saving or not', () {
    // Run under a zone with daylight saving (TZ=Africa/Cairo or
    // America/New_York) this checks the changeover weeks; in UTC it passes
    // trivially.
    for (var d = DateTime(2026, 1, 1, 12); d.year == 2026; d = DateTime(d.year, d.month, d.day + 1, 12)) {
      final w = StatsService.startOfWeek(d);
      expect((w.weekday, w.hour, w.minute), (DateTime.monday, 0, 0), reason: '$d');
      expect(d.difference(w).inDays, lessThan(7), reason: '$d');
    }
    // A streak across Egypt's and the US's autumn changeovers.
    final weeks = [for (var i = 0; i < 6; i++) DateTime(2026, 10, 14 + 7 * i, 18)];
    expect(weekStreak(weeks, now: DateTime(2026, 11, 19, 20)), 6);
  });

  group('restDays', () {
    final now = DateTime(2026, 10, 7, 8);

    test('null with no workout', () => expect(restDays(const [], now: now), isNull));

    test('calendar days since the latest workout', () {
      expect(restDays([DateTime(2026, 10, 7, 6)], now: now), 0);
      expect(restDays([DateTime(2026, 10, 6, 23)], now: now), 1, reason: 'last night is yesterday');
      expect(restDays([DateTime(2026, 9, 1), DateTime(2026, 10, 3, 18)], now: now), 4);
    });
  });

  group("dates and times in the locale's own order, on the phone's clock (F185)", () {
    setUpAll(L10n.init);
    tearDown(L10n.reset);
    final d = DateTime(2026, 3, 12, 14, 5);

    test('12- or 24-hour, as the phone is set', () {
      // intl's own 12-hour form, a narrow no-break space before PM.
      expect(clockTime(d, use24h: false), '2:05\u202fPM');
      expect(clockTime(d, use24h: true), '14:05');
    });

    test("a workout's day and start: English as before, Arabic its own order", () {
      expect(workoutDayTime(d, use24h: false), 'Thursday, Mar 12 · 2:05\u202fPM');
      expect(relativeDay(d, now: DateTime(2026, 10, 1)), 'Mar 12');
      L10n.apply(AppLanguage.arabic);
      expect(workoutDayTime(d, use24h: true), startsWith('الخميس، 12 مارس'));
      expect(relativeDay(d, now: DateTime(2026, 10, 1)), '12 مارس', reason: 'the day first, as Arabic writes it');
    });
  });
}
