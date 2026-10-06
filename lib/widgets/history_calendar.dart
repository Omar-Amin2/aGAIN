import 'dart:math' as math;

import 'package:clock/clock.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../models/workout_session.dart';
import '../theme/app_palette.dart';
import '../theme/app_theme.dart';
import '../theme/layout.dart';
import '../utils/date_grouping.dart';
import '../utils/units.dart';
import 'adaptive.dart';
import 'common.dart';
import 'glass.dart';
import 'session_tile.dart';

/// History's Calendar view (Hevy H19): the week streak and the days since
/// the last workout, then a month grid per month, newest first, back to
/// the first workout. Workout days are filled circles that open the
/// workout (or, with several, a list of them); today is outlined. Weeks
/// start on [firstWeekday], as History's Week view does (Settings' "Week
/// starts on").
class HistoryCalendar extends StatefulWidget {
  const HistoryCalendar({super.key, required this.sessions, this.firstWeekday = DateTime.monday});

  /// Finished workouts, any order.
  final List<WorkoutSession> sessions;

  /// The [DateTime.weekday] in the first column and that starts a streak's
  /// week.
  final int firstWeekday;

  /// Months shown at first, and added by each "Show earlier months".
  static const monthsPerPage = 6;

  /// The fill of a workout day and the numeral on it: the selection colour
  /// (accent on graphite, its text shade on chalk), with whichever of white
  /// or ink contrasts more with it (Material's brightness estimate puts
  /// white on Garage's green, about 3:1). `test/theme/contrast_test.dart`
  /// checks the pair.
  static (Color fill, Color text) workoutDayColors(AppPalette p) {
    final fill = p.selectionEdge;
    const ink = Color(0xFF1E2124);
    double ratio(Color a, Color b) {
      final (la, lb) = (a.computeLuminance(), b.computeLuminance());
      return (math.max(la, lb) + 0.05) / (math.min(la, lb) + 0.05);
    }

    return (fill, ratio(Colors.white, fill) >= ratio(ink, fill) ? Colors.white : ink);
  }

  @override
  State<HistoryCalendar> createState() => _HistoryCalendarState();
}

class _HistoryCalendarState extends State<HistoryCalendar> {
  int _months = HistoryCalendar.monthsPerPage;

  @override
  Widget build(BuildContext context) {
    final now = clock.now();
    final dates = [for (final s in widget.sessions) s.date];
    final streak = weekStreak(dates, now: now, firstWeekday: widget.firstWeekday);
    final rest = restDays(dates, now: now);

    final byDay = <DateTime, List<WorkoutSession>>{};
    for (final s in widget.sessions) {
      byDay.putIfAbsent(DateUtils.dateOnly(s.date), () => []).add(s);
    }
    for (final list in byDay.values) {
      list.sort((a, b) => a.date.compareTo(b.date));
    }

    // Every month from this one back to the first workout's.
    final thisMonth = DateTime(now.year, now.month);
    final first = dates.isEmpty ? thisMonth : dates.reduce((a, b) => a.isBefore(b) ? a : b);
    final total = (thisMonth.year - first.year) * 12 + thisMonth.month - first.month + 1;
    final shown = total.clamp(1, _months);
    final months = [for (var i = 0; i < shown; i++) DateTime(thisMonth.year, thisMonth.month - i)];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: StatTile(
                label: streak == 1 ? 'week in a row' : 'weeks in a row',
                value: '$streak',
                icon: Icons.local_fire_department_rounded,
              ),
            ),
            const SizedBox(width: AppSpacing.sm),
            Expanded(
              child: StatTile(
                label: rest == 0 ? 'trained today' : (rest == 1 ? 'rest day' : 'rest days'),
                value: rest == 0 ? 'Today' : '${rest ?? 0}',
                icon: Icons.bedtime_rounded,
              ),
            ),
          ],
        ),
        const SizedBox(height: AppSpacing.md),
        AdaptiveColumns(
          // Seven 48 dp days.
          minItemWidth: 7 * 48,
          runSpacing: AppSpacing.md,
          children: [
            for (final m in months)
              _Month(
                month: m,
                byDay: byDay,
                today: DateUtils.dateOnly(now),
                firstWeekday: widget.firstWeekday,
              ),
          ],
        ),
        if (shown < total) ...[
          const SizedBox(height: AppSpacing.md),
          Center(
            child: AdaptiveTextButton(
              label: 'Show earlier months',
              onPressed: () => setState(() => _months += HistoryCalendar.monthsPerPage),
            ),
          ),
        ],
      ],
    );
  }
}

/// One month: its name and workout count, the weekday initials, and the
/// days in seven columns from [firstWeekday].
class _Month extends StatelessWidget {
  const _Month({
    required this.month,
    required this.byDay,
    required this.today,
    required this.firstWeekday,
  });

  final DateTime month;
  final Map<DateTime, List<WorkoutSession>> byDay;
  final DateTime today;
  final int firstWeekday;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final days = DateUtils.getDaysInMonth(month.year, month.month);
    final lead = (month.weekday - firstWeekday) % 7;
    final workouts = [
      for (var d = 1; d <= days; d++) ...?byDay[DateTime(month.year, month.month, d)],
    ].length;
    final title = DateFormat.yMMMM().format(month);
    // From the first weekday: Jan 5 2026 was a Monday.
    final initials = [
      for (var i = 0; i < 7; i++)
        DateFormat.E().format(DateTime(2026, 1, 5 + (firstWeekday - DateTime.monday) + i))[0],
    ];

    // A month alone on a wide window stops at a calendar's width.
    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 520),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Semantics(
              header: true,
              child: MergeSemantics(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(
                      AppSpacing.cardInset, AppSpacing.sm, AppSpacing.cardInset, AppSpacing.sm),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(title,
                            style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
                      ),
                      Text(workouts == 0 ? 'No workouts' : plural(workouts, 'workout'),
                          style: TextStyle(color: p.textSecondary, fontSize: 12.5)),
                    ],
                  ),
                ),
              ),
            ),
            GlassPanel(
              padding: const EdgeInsets.symmetric(vertical: AppSpacing.sm),
              child: Column(
                children: [
                  // Each workout day's label says its date; the initials would
                  // only be noise to a screen reader.
                  ExcludeSemantics(
                    child: Row(
                      children: [
                        for (final d in initials)
                          Expanded(
                            child: Text(d,
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                    color: p.textSecondary, fontSize: 12, fontWeight: FontWeight.w600)),
                          ),
                      ],
                    ),
                  ),
                  const SizedBox(height: AppSpacing.xs),
                  GridView.count(
                    crossAxisCount: 7,
                    shrinkWrap: true,
                    physics: const NeverScrollableScrollPhysics(),
                    padding: EdgeInsets.zero,
                    children: [
                      for (var i = 0; i < lead; i++) const SizedBox.shrink(),
                      for (var d = 1; d <= days; d++)
                        _Day(
                          day: DateTime(month.year, month.month, d),
                          sessions: byDay[DateTime(month.year, month.month, d)] ?? const [],
                          today: today,
                        ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Day extends StatelessWidget {
  const _Day({required this.day, required this.sessions, required this.today});

  final DateTime day;
  final List<WorkoutSession> sessions;
  final DateTime today;

  void _open(BuildContext context) {
    if (sessions.length == 1) {
      showSessionDetail(context, sessions.single);
      return;
    }
    showGlassSheet<void>(
      context,
      builder: (ctx) => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(DateFormat.MMMMEEEEd().format(day), style: Theme.of(ctx).textTheme.titleLarge),
          const SizedBox(height: AppSpacing.md),
          for (final s in sessions) SessionTile(session: s, showDay: false),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final isToday = day == today;
    final number = Text('${day.day}');
    final ring = isToday ? Border.all(color: p.selectionEdge, width: 2) : null;

    if (sessions.isEmpty) {
      // Not a target: nothing to open. A screen reader hears the month's
      // count and each workout day instead of thirty plain numbers.
      return ExcludeSemantics(
        child: Center(
          child: Container(
            width: 40,
            height: 40,
            alignment: Alignment.center,
            decoration: BoxDecoration(shape: BoxShape.circle, border: ring),
            child: DefaultTextStyle.merge(
              style: TextStyle(
                color: day.isAfter(today) ? p.textTertiary : p.textSecondary,
                fontWeight: isToday ? FontWeight.w700 : FontWeight.w500,
              ),
              child: number,
            ),
          ),
        ),
      );
    }

    final (fill, text) = HistoryCalendar.workoutDayColors(p);
    final count = sessions.length == 1 ? 'workout' : plural(sessions.length, 'workout');
    return Semantics(
      button: true,
      label: '${DateFormat.MMMMEEEEd().format(day)}${isToday ? ', today' : ''}, $count',
      onTap: () => _open(context),
      excludeSemantics: true,
      child: Material(
        type: MaterialType.transparency,
        child: InkResponse(
          onTap: () => _open(context),
          radius: 24,
          child: Center(
            child: Container(
              width: 40,
              height: 40,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: fill,
                // Today's ring sits outside the fill.
                border: isToday ? Border.all(color: p.textPrimary, width: 2) : null,
              ),
              child: DefaultTextStyle.merge(
                style: TextStyle(color: text, fontWeight: FontWeight.w700),
                child: number,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
