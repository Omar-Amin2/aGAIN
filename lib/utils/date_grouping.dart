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
      if (diff == 0) return 'Today';
      if (diff == 1) return 'Yesterday';
      return DateFormat(k.year == now.year ? 'EEE, MMM d' : 'EEE, MMM d, y').format(k);
    case HistoryPeriod.week:
      final thisWeek = StatsService.startOfWeek(now, firstWeekday: firstWeekday);
      if (k == thisWeek) return 'This week';
      if (k == DateTime(thisWeek.year, thisWeek.month, thisWeek.day - 7)) return 'Last week';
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
