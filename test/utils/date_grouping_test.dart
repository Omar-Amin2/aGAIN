import 'package:flutter_test/flutter_test.dart';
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

  group('restDays', () {
    final now = DateTime(2026, 10, 7, 8);

    test('null with no workout', () => expect(restDays(const [], now: now), isNull));

    test('calendar days since the latest workout', () {
      expect(restDays([DateTime(2026, 10, 7, 6)], now: now), 0);
      expect(restDays([DateTime(2026, 10, 6, 23)], now: now), 1, reason: 'last night is yesterday');
      expect(restDays([DateTime(2026, 9, 1), DateTime(2026, 10, 3, 18)], now: now), 4);
    });
  });
}
