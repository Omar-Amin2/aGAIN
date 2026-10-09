import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:workout_tracker/models/experience_level.dart';
import 'package:workout_tracker/models/goal.dart';
import 'package:workout_tracker/models/set_entry.dart';
import 'package:workout_tracker/models/workout_session.dart';
import 'package:workout_tracker/services/prefill_policy.dart';
import 'package:workout_tracker/services/rest_sounds.dart';
import 'package:workout_tracker/services/stats_service.dart';
import 'package:workout_tracker/state/settings_controller.dart';
import 'package:workout_tracker/utils/date_grouping.dart';
import 'package:workout_tracker/utils/week_start.dart';

void main() {
  const sat = DateTime.saturday, sun = DateTime.sunday, mon = DateTime.monday;

  group('startOfWeek', () {
    test('Monday stays the default', () {
      // Wednesday 30 Sep 2026.
      expect(StatsService.startOfWeek(DateTime(2026, 9, 30, 18)), DateTime(2026, 9, 28));
      expect(StatsService.startOfWeek(DateTime(2026, 9, 28)), DateTime(2026, 9, 28));
      expect(StatsService.startOfWeek(DateTime(2026, 10, 4, 23, 59)), DateTime(2026, 9, 28));
    });

    test('Saturday and Sunday starts', () {
      final friday = DateTime(2026, 10, 2, 20); // the last day of a Saturday week
      final saturday = DateTime(2026, 10, 3, 7);
      expect(StatsService.startOfWeek(friday, firstWeekday: sat), DateTime(2026, 9, 26));
      expect(StatsService.startOfWeek(saturday, firstWeekday: sat), DateTime(2026, 10, 3));
      expect(StatsService.startOfWeek(saturday, firstWeekday: sun), DateTime(2026, 9, 27));
      expect(StatsService.startOfWeek(DateTime(2026, 10, 4), firstWeekday: sun),
          DateTime(2026, 10, 4));
    });

    test('is always midnight on the first weekday, within the 7 days before', () {
      // Every day of two years, whatever this machine's daylight saving rules.
      for (var day = DateTime(2026); day.year < 2028; day = DateTime(day.year, day.month, day.day + 1)) {
        final d = day.add(const Duration(hours: 13, minutes: 7));
        for (final first in WeekStart.options) {
          final start = StatsService.startOfWeek(d, firstWeekday: first);
          expect((start.hour, start.minute, start.weekday), (0, 0, first), reason: '$d $first');
          expect(start.isAfter(d), isFalse);
          expect(d.difference(start), lessThan(const Duration(days: 7, hours: 2)));
        }
      }
    });
  });

  WorkoutSession at(String id, DateTime d) => WorkoutSession(id: id, date: d, durationSeconds: 60);
  SetEntry set(String session) => SetEntry(
      id: session, sessionId: session, exerciseId: 'x', actualReps: 10, actualWeight: 10,
      setNumber: 1);

  group('a Saturday week', () {
    final sessions = [
      at('fri', DateTime(2026, 10, 2, 19)), // the week of Sat 26 Sep
      at('sat', DateTime(2026, 10, 3, 9)), // starts the week of Sat 3 Oct
      at('thu', DateTime(2026, 10, 8, 18)), // same week as sat
    ];
    final sets = {for (final s in sessions) s.id: [set(s.id)]};
    final now = DateTime(2026, 10, 8, 20); // Thursday

    test('buckets weekly volume Saturday to Friday', () {
      final weeks = StatsService.weeklyVolume(
          sessions: sessions, setsBySession: sets, now: now, weeks: 2, firstWeekday: sat);
      expect(weeks.map((w) => w.weekStart), [DateTime(2026, 9, 26), DateTime(2026, 10, 3)]);
      expect(weeks.map((w) => w.sessions), [1, 2]);
      expect(weeks.map((w) => w.volume), [100, 200]);

      final monday = StatsService.weeklyVolume(
          sessions: sessions, setsBySession: sets, now: now, weeks: 2);
      expect(monday.map((w) => w.sessions), [2, 1], reason: 'Fri and Sat share a Monday week');
    });

    test('groups History and labels this week and last week', () {
      final groups = groupSessions(sessions, HistoryPeriod.week, now: now, firstWeekday: sat);
      expect(groups.map((g) => g.key), [DateTime(2026, 10, 3), DateTime(2026, 9, 26)]);
      expect(groups.map((g) => g.label), ['This week', 'Last week']);
      expect(groups.first.sessions.map((s) => s.id), ['thu', 'sat']);
    });

    test('counts toward this week\'s goal from Saturday', () {
      final progress = StatsService.goalProgress(
          goal: const Goal(id: 'g', type: GoalType.weeklySessionCount, targetValue: 3),
          sessions: sessions,
          setsBySession: sets,
          now: now,
          firstWeekday: sat);
      expect(progress.current, 2);
      expect(StatsService.sessionsInWeekOf(sessions, now, firstWeekday: sun), 1,
          reason: 'a Sunday week leaves out Saturday');
    });
  });

  group("Saturday weeks across Egypt's clock changes", () {
    // Egypt moves its clocks at midnight: forward on Fri 24 Apr 2026, back
    // on Fri 30 Oct. Run with TZ=Africa/Cairo to check them (elsewhere these
    // pass trivially): counting back in 24-hour steps put Fri 30 Oct's week
    // at 01:00 on Sat 24 Oct, a week of its own. P2 counted calendar days for
    // Monday weeks; this is the same with main's week-start setting.
    test("every hour around each change starts its week at Saturday midnight", () {
      for (final (from, to) in [
        (DateTime(2026, 4, 11), DateTime(2026, 5, 9)),
        (DateTime(2026, 10, 17), DateTime(2026, 11, 14)),
      ]) {
        for (var day = from; day.isBefore(to); day = DateTime(day.year, day.month, day.day + 1)) {
          for (final hour in [0, 1, 12, 23]) {
            final d = DateTime(day.year, day.month, day.day, hour, 30);
            final start = StatsService.startOfWeek(d, firstWeekday: sat);
            final back = (day.weekday - sat) % 7;
            expect(start, DateTime(day.year, day.month, day.day - back), reason: '$d');
            expect((start.hour, start.minute, start.weekday), (0, 0, sat), reason: '$d');
          }
        }
      }
    });

    test('History, the weekly chart, the weekly goal and the streak each see one week', () {
      // Sat 24 to Fri 30 Oct 2026: the clocks go back as Friday begins.
      final sessions = [
        at('before', DateTime(2026, 10, 23, 23, 59)), // the week of Sat 17 Oct
        at('sat', DateTime(2026, 10, 24, 0, 30)),
        at('thu', DateTime(2026, 10, 29, 22, 30)),
        at('fri', DateTime(2026, 10, 30, 0, 30)),
        at('fri-late', DateTime(2026, 10, 30, 23, 59)),
        at('next', DateTime(2026, 10, 31)), // starts the week of Sat 31 Oct
      ];
      final sets = {for (final s in sessions) s.id: [set(s.id)]};
      final now = DateTime(2026, 10, 31, 12);

      final groups = groupSessions(sessions, HistoryPeriod.week, now: now, firstWeekday: sat);
      expect(groups.map((g) => g.key),
          [DateTime(2026, 10, 31), DateTime(2026, 10, 24), DateTime(2026, 10, 17)]);
      expect(groups.map((g) => g.label).take(2), ['This week', 'Last week']);
      expect({for (final s in groups[1].sessions) s.id}, {'sat', 'thu', 'fri', 'fri-late'});

      final weeks = StatsService.weeklyVolume(
          sessions: sessions, setsBySession: sets, now: now, weeks: 3, firstWeekday: sat);
      expect(weeks.map((w) => w.weekStart),
          [DateTime(2026, 10, 17), DateTime(2026, 10, 24), DateTime(2026, 10, 31)]);
      expect(weeks.map((w) => w.sessions), [1, 4, 1]);

      expect(StatsService.sessionsInWeekOf(sessions, DateTime(2026, 10, 30, 23), firstWeekday: sat),
          4);
      expect(weekStreak([for (final s in sessions) s.date], now: now, firstWeekday: sat), 3);
      expect(weekStreak([for (final s in sessions) s.date], now: now), 2,
          reason: 'Monday weeks: 19 and 26 Oct');
    });
  });

  group('the default', () {
    test("Egypt's time zone means Saturday, whatever the locale", () {
      expect(WeekStart.defaultFor(timeZone: 'Africa/Cairo', region: 'US'), sat);
      expect(WeekStart.defaultFor(timeZone: 'Africa/Cairo'), sat);
    });

    test("otherwise the locale's region decides, and Monday is the fallback", () {
      expect(WeekStart.defaultFor(region: 'EG'), sat);
      expect(WeekStart.defaultFor(region: 'ae'), sat);
      expect(WeekStart.defaultFor(timeZone: 'America/New_York', region: 'US'), sun);
      expect(WeekStart.defaultFor(region: 'SA'), sun);
      expect(WeekStart.defaultFor(timeZone: 'Europe/London', region: 'GB'), mon);
      expect(WeekStart.defaultFor(region: 'DE'), mon);
      expect(WeekStart.defaultFor(), mon);
      expect(WeekStart.defaultFor(region: ''), mon);
    });
  });

  group('SettingsController.weekStart', () {
    test('uses the default until one is picked, then stores it', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final settings = SettingsController(prefs, defaultWeekStart: sat);
      expect(settings.weekStart, sat);
      expect(SettingsController(prefs).weekStart, mon, reason: 'Monday without a default');

      await settings.setWeekStart(sun);
      expect(settings.weekStart, sun);
      expect(prefs.getInt('settings.weekStart'), sun);
      expect(SettingsController(prefs, defaultWeekStart: sat).weekStart, sun);
      expect(() => settings.setWeekStart(DateTime.wednesday), throwsArgumentError);
    });

    test('a stored day it does not offer falls back to the default', () async {
      SharedPreferences.setMockInitialValues({'settings.weekStart': DateTime.thursday});
      final prefs = await SharedPreferences.getInstance();
      expect(SettingsController(prefs, defaultWeekStart: sun).weekStart, sun);
      expect(SettingsController(prefs, defaultWeekStart: DateTime.friday).weekStart, mon);
    });

    test('reload reads every preference again', () async {
      SharedPreferences.setMockInitialValues({
        'settings.weekStart': sun,
        'settings.unit': 'lb',
        'profile.displayName': 'Mona',
        // P3's, read in the same place.
        'settings.prefillFrom': 'routineTarget',
        'settings.effortScale': 'rir',
        'session.platesExpanded': true,
        // P4's switches, fields there too.
        'settings.restTimersEnabled': false,
        'settings.restLockScreen': false,
        'settings.keepScreenAwake': false,
        'settings.compactRestBar': true,
        // P7's sound and vibration.
        'settings.restSound': 'plates',
        'settings.restVibrate': false,
      });
      final prefs = await SharedPreferences.getInstance();
      final settings = SettingsController(prefs, defaultWeekStart: sat);
      expect((settings.prefillFrom, settings.effortScale, settings.platesExpanded),
          (PrefillFrom.routineTarget, EffortScale.rir, true));
      expect((settings.restTimersEnabled, settings.restLockScreen), (false, false));
      expect((settings.keepScreenAwake, settings.compactRestBar), (false, true));
      expect((settings.restSound, settings.restVibrate), (RestSound.plates, false));
      var notified = 0;
      settings.addListener(() => notified++);
      await prefs.clear();
      settings.reload();
      expect((settings.weekStart, settings.unit.name, settings.displayName), (sat, 'kg', ''));
      expect((settings.prefillFrom, settings.effortScale, settings.platesExpanded),
          (PrefillFrom.lastTime, EffortScale.rpe, false));
      expect((settings.restTimersEnabled, settings.restLockScreen), (true, true));
      expect((settings.keepScreenAwake, settings.compactRestBar), (true, false));
      expect((settings.restSound, settings.restVibrate), (RestSound.phone, true));
      expect(notified, 1);
    });
  });
}
