import 'package:intl/intl.dart';

import '../models/workout_session.dart';
import '../services/stats_service.dart';

enum HistoryPeriod { day, week, month }

class SessionGroup {
  const SessionGroup(this.key, this.label, this.sessions);
  final DateTime key;
  final String label;
  final List<WorkoutSession> sessions;
}

/// Groups sessions (any order) into day / week (Mon-start) / month buckets,
/// newest bucket first, sessions newest first within a bucket.
List<SessionGroup> groupSessions(
  List<WorkoutSession> sessions,
  HistoryPeriod period, {
  DateTime? now,
}) {
  final today = now ?? DateTime.now();
  DateTime keyOf(DateTime d) => switch (period) {
        HistoryPeriod.day => DateTime(d.year, d.month, d.day),
        HistoryPeriod.week => StatsService.startOfWeek(d),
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
        _label(k, period, today),
        map[k]!..sort((a, b) => b.date.compareTo(a.date)),
      ),
  ];
}

String _label(DateTime k, HistoryPeriod period, DateTime now) {
  switch (period) {
    case HistoryPeriod.day:
      final today = DateTime(now.year, now.month, now.day);
      final diff = today.difference(k).inDays;
      if (diff == 0) return 'Today';
      if (diff == 1) return 'Yesterday';
      return DateFormat(k.year == now.year ? 'EEE, MMM d' : 'EEE, MMM d, y').format(k);
    case HistoryPeriod.week:
      final thisWeek = StatsService.startOfWeek(now);
      if (k == thisWeek) return 'This week';
      if (thisWeek.difference(k).inDays == 7) return 'Last week';
      return 'Week of ${DateFormat(k.year == now.year ? 'MMM d' : 'MMM d, y').format(k)}';
    case HistoryPeriod.month:
      if (k.year == now.year && k.month == now.month) return 'This month';
      return DateFormat('MMMM y').format(k);
  }
}

String relativeDay(DateTime d, {DateTime? now}) {
  final n = now ?? DateTime.now();
  final today = DateTime(n.year, n.month, n.day);
  final day = DateTime(d.year, d.month, d.day);
  final diff = today.difference(day).inDays;
  if (diff == 0) return 'Today';
  if (diff == 1) return 'Yesterday';
  if (diff < 7) return DateFormat('EEEE').format(d);
  return DateFormat(d.year == n.year ? 'MMM d' : 'MMM d, y').format(d);
}

/// When a routine was last done, as its card says it: "Last done today",
/// "Last done yesterday", "Last done Tue" within the week, "Last done
/// Mar 3" before that, and "Not done yet" for null.
String lastDoneLabel(DateTime? d, {DateTime? now}) {
  if (d == null) return 'Not done yet';
  final n = now ?? DateTime.now();
  // Calendar days, counted in UTC so a daylight-saving change can't make a
  // day 23 hours long.
  final diff =
      DateTime.utc(n.year, n.month, n.day).difference(DateTime.utc(d.year, d.month, d.day)).inDays;
  final when = switch (diff) {
    <= 0 => 'today',
    1 => 'yesterday',
    < 7 => DateFormat.E().format(d),
    _ => DateFormat(d.year == n.year ? 'MMM d' : 'MMM d, y').format(d),
  };
  return 'Last done $when';
}

/// Calendar days from [from] to [to] (both as dates), counted in UTC so a
/// daylight-saving change can't make a day 23 hours long.
int _daysBetween(DateTime from, DateTime to) =>
    DateTime.utc(to.year, to.month, to.day).difference(DateTime.utc(from.year, from.month, from.day)).inDays;

/// Weeks in a row (Monday start, as History's weeks) with at least one
/// workout on [dates], ending with this week. This week joins the streak
/// once trained; until then the streak runs to last week, so a Monday
/// morning doesn't read 0.
int weekStreak(Iterable<DateTime> dates, {required DateTime now}) {
  final weeks = {for (final d in dates) StatsService.startOfWeek(d)};
  DateTime before(DateTime w) => DateTime(w.year, w.month, w.day - 7);
  var week = StatsService.startOfWeek(now);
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
  final days = _daysBetween(last, now);
  return days < 0 ? 0 : days;
}
