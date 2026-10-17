import 'package:intl/intl.dart';

import '../models/workout_session.dart';
import '../services/stats_service.dart';
import '../l10n/l10n.dart';

enum HistoryPeriod { day, week, month }

class SessionGroup {
  const SessionGroup(this.key, this.label, this.sessions);
  final DateTime key;
  final String label;
  final List<WorkoutSession> sessions;
}

/// Groups sessions (any order) into day / week / month buckets, newest
/// bucket first, sessions newest first within a bucket. Weeks start on
/// [firstWeekday] (Settings' "Week starts on").
List<SessionGroup> groupSessions(
  List<WorkoutSession> sessions,
  HistoryPeriod period, {
  DateTime? now,
  int firstWeekday = DateTime.monday,
}) {
  final today = now ?? DateTime.now();
  DateTime keyOf(DateTime d) => switch (period) {
        HistoryPeriod.day => DateTime(d.year, d.month, d.day),
        HistoryPeriod.week => StatsService.startOfWeek(d, firstWeekday: firstWeekday),
        HistoryPeriod.month => DateTime(d.year, d.month),
      };

  final map = <DateTime, List<WorkoutSession>>{};
  for (final s in sessions) {
    map.putIfAbsent(keyOf(s.date), () => []).add(s);
  }
  final keys = map.keys.toList()..sort((a, b) => b.compareTo(a));
  return [
    for (final k in keys)
      SessionGroup(
        k,
        _label(k, period, today, firstWeekday),
        map[k]!..sort((a, b) => b.date.compareTo(a.date)),
      ),
  ];
}

String _label(DateTime k, HistoryPeriod period, DateTime now, int firstWeekday) {
  switch (period) {
    case HistoryPeriod.day:
      final today = DateTime(now.year, now.month, now.day);
      final diff = today.difference(k).inDays;
      if (diff == 0) return tr('Today');
      if (diff == 1) return tr('Yesterday');
      // The locale's skeletons, so Arabic gets its own order (F185).
      return (k.year == now.year ? DateFormat.MMMEd() : DateFormat.yMMMEd()).format(k);
    case HistoryPeriod.week:
      final thisWeek = StatsService.startOfWeek(now, firstWeekday: firstWeekday);
      if (k == thisWeek) return tr('This week');
      if (k == DateTime(thisWeek.year, thisWeek.month, thisWeek.day - 7)) return tr('Last week');
      return tr('Week of {0}', [(k.year == now.year ? DateFormat.MMMd() : DateFormat.yMMMd()).format(k)]);
    case HistoryPeriod.month:
      if (k.year == now.year && k.month == now.month) return tr('This month');
      return DateFormat.yMMMM().format(k);
  }
}

/// "9:41 AM", or "09:41" on a phone set to a 24-hour clock ([use24h]:
/// `MediaQuery.alwaysUse24HourFormatOf`, as the Duration sheet reads it),
/// in the locale's own form (F185). Every DateFormat is built per call: one
/// kept would keep the locale it was made in after a language change.
String clockTime(DateTime d, {required bool use24h}) => (use24h ? DateFormat.Hm() : DateFormat.jm()).format(d);

/// "Wednesday, Mar 12 · 9:41 AM": a workout's day and start, as its detail
/// and summary head it. intl has no skeleton for the whole weekday with a
/// short month, so the two are joined by the locale's comma.
String workoutDayTime(DateTime d, {required bool use24h}) =>
    '${DateFormat.EEEE().format(d)}$listComma${DateFormat.MMMd().format(d)} · ${clockTime(d, use24h: use24h)}';

String relativeDay(DateTime d, {DateTime? now}) {
  final n = now ?? DateTime.now();
  final today = DateTime(n.year, n.month, n.day);
  final day = DateTime(d.year, d.month, d.day);
  final diff = today.difference(day).inDays;
  if (diff == 0) return tr('Today');
  if (diff == 1) return tr('Yesterday');
  if (diff < 7) return DateFormat.EEEE().format(d);
  return (d.year == n.year ? DateFormat.MMMd() : DateFormat.yMMMd()).format(d);
}

/// When a routine was last done, as its card says it: "Last done today",
/// "Last done yesterday", "Last done Tue" within the week, "Last done
/// Mar 3" before that, and "Not done yet" for null.
String lastDoneLabel(DateTime? d, {DateTime? now}) {
  if (d == null) return tr('Not done yet');
  final n = now ?? DateTime.now();
  final when = switch (calendarDaysBetween(d, n)) {
    <= 0 => tr('today'),
    1 => tr('yesterday'),
    < 7 => DateFormat.E().format(d),
    _ => (d.year == n.year ? DateFormat.MMMd() : DateFormat.yMMMd()).format(d),
  };
  return tr('Last done {0}', [when]);
}

/// Calendar days from [from] to [to] (both as dates), counted in UTC so a
/// daylight-saving change can't make a day 23 hours long.
int calendarDaysBetween(DateTime from, DateTime to) =>
    DateTime.utc(to.year, to.month, to.day).difference(DateTime.utc(from.year, from.month, from.day)).inDays;

/// Weeks in a row (starting on [firstWeekday], as History's weeks) with at
/// least one workout on [dates], ending with this week. This week joins the
/// streak once trained; until then the streak runs to last week, so the
/// first morning of a week doesn't read 0.
int weekStreak(Iterable<DateTime> dates,
    {required DateTime now, int firstWeekday = DateTime.monday}) {
  final weeks = {for (final d in dates) StatsService.startOfWeek(d, firstWeekday: firstWeekday)};
  DateTime before(DateTime w) => DateTime(w.year, w.month, w.day - 7);
  var week = StatsService.startOfWeek(now, firstWeekday: firstWeekday);
  if (!weeks.contains(week)) week = before(week);
  var n = 0;
  while (weeks.contains(week)) {
    n++;
    week = before(week);
  }
  return n;
}

/// Whole days since the latest of [dates]: 0 when trained today, null
/// with no workout at all.
int? restDays(Iterable<DateTime> dates, {required DateTime now}) {
  DateTime? last;
  for (final d in dates) {
    if (last == null || d.isAfter(last)) last = d;
  }
  if (last == null) return null;
  final days = calendarDaysBetween(last, now);
  return days < 0 ? 0 : days;
}

/// Where [session] starts once moved to [day]: the same time of day, so
/// the move changes only the date (its length is kept by the caller). A
/// workout can't end in the future, so moved to today at a time still to
/// come it ends [now] instead. History's "Date and time" with only the
/// date changed, and a past workout logged from the calendar when it is
/// finished (H19), at the time of day the lifter gave.
DateTime movedSessionStart(WorkoutSession session, DateTime day, {required DateTime now}) {
  final d = session.date;
  final start =
      DateTime(day.year, day.month, day.day, d.hour, d.minute, d.second, d.millisecond);
  final latest = now.subtract(Duration(seconds: session.durationSeconds));
  return start.isAfter(latest) ? latest : start;
}
