import 'dart:math' as math;

import 'package:clock/clock.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../models/routine.dart';
import '../models/workout_session.dart';
import '../screens/workout_launcher.dart';
import '../services/next_workout.dart';
import '../state/history_store.dart';
import '../state/routine_store.dart';
import '../state/up_next_pick.dart' show offeredNext;
import '../theme/app_palette.dart';
import '../theme/app_theme.dart';
import '../theme/layout.dart';
import '../utils/date_grouping.dart';
import 'adaptive.dart';
import 'buttons.dart';
import 'common.dart';
import 'glass.dart';
import 'session_tile.dart';
import '../l10n/l10n.dart';

/// "Log a past workout" for a day the lifter picks (H19): any day up to
/// today (a workout done this morning, typed in tonight: a live one's
/// length would be the minutes spent typing), back to 2000 as History's
/// "Change date" allows. The calendar's empty past days offer it for their
/// own day; the date picker in the first month header reaches days it doesn't
/// show: before its first month, or with nothing logged yet (a lifter
/// switching from a paper log). Then which workout it was ([startPastWorkout]);
/// it is saved on that day when it is finished, as from a day of the calendar.
Future<void> pickPastWorkoutDay(BuildContext context) async {
  final now = clock.now();
  final yesterday = DateTime(now.year, now.month, now.day - 1);
  // The navigator outlives the picker.
  final host = Navigator.of(context).context;
  final day = await showDatePicker(
    context: context,
    initialDate: yesterday,
    firstDate: DateTime(2000),
    lastDate: DateUtils.dateOnly(now),
    currentDate: now,
    helpText: tr('Log a past workout'),
  );
  if (day == null || !host.mounted) return;
  await startPastWorkout(host, day);
}

/// Which workout a past one was, once its [day] is picked (F58, over H19's
/// freeform only): "Freeform workout", then the routines that have
/// exercises, Up next first (a Beginner's program day), so a routine done
/// without the phone is logged as that routine, with its exercises and
/// targets, and counts as its last time. With no such routine there is
/// nothing to ask: freeform. Closing the question starts nothing.
Future<void> startPastWorkout(BuildContext context, DateTime day) async {
  final routines = context.read<RoutineStore>();
  final history = context.read<HistoryStore>();
  final withExercises = {
    for (final r in routines.routines)
      if (routines.itemsFor(r.id).isNotEmpty) r.id,
  };
  if (withExercises.isEmpty) return startWorkout(context, loggedFor: day);
  final next = offeredNext(routines, history, withExercises)?.routine;
  final lastDone = NextWorkout.lastDoneByRoutine(history.sessions);
  final listed = <Routine>[
    if (next != null && withExercises.contains(next.id)) next,
    for (final r in routines.routines)
      if (withExercises.contains(r.id) && r.id != next?.id) r,
  ];
  final today = DateUtils.isSameDay(day, clock.now());
  final chosen = await showAdaptiveChooser<String>(
    context,
    sheet: true,
    title: tr('Which workout was it?'),
    message: today ? tr('Earlier today') : DateFormat.MMMMEEEEd().format(day),
    options: [
      ChooserOption(value: '', label: tr('Freeform workout'), icon: Icons.bolt_rounded),
      for (final r in listed)
        ChooserOption(
          value: r.id,
          label: r.name,
          icon: Icons.fitness_center_rounded,
          detail: [
            if (r.id == next?.id) tr('Up next'),
            lastDoneLabel(lastDone[r.id]),
            plural(routines.itemsFor(r.id).length, 'exercise'),
          ].join(' · '),
        ),
    ],
  );
  if (chosen == null || !context.mounted) return;
  await startWorkout(context, routine: routines.find(chosen), loggedFor: day);
}

/// History's calendar (Hevy H19): a month grid per month, newest first,
/// back to the first workout, then the week streak and days since the last
/// workout in a compact stats card. Workout days are filled circles that open the
/// workout (or, with several, a list of them); today is outlined. A day
/// without a workout, up to today (F58), offers "Log a past workout": a
/// workout saved on that day when it is finished (H19); the month header's
/// date picker offers older days outside the visible months. Weeks start on
/// [firstWeekday], from Settings' "Week starts on" choice.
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
        AdaptiveColumns(
          // Seven 48 dp days.
          minItemWidth: 7 * 48,
          runSpacing: AppSpacing.md,
          children: [
            for (var i = 0; i < months.length; i++)
              _Month(
                month: months[i],
                byDay: byDay,
                today: DateUtils.dateOnly(now),
                firstWeekday: widget.firstWeekday,
                offersOlderDates: i == 0,
              ),
          ],
        ),
        if (shown < total) ...[
          const SizedBox(height: AppSpacing.md),
          Center(
            child: AdaptiveTextButton(
              label: tr('Show earlier months'),
              onPressed: () =>
                  setState(() => _months += HistoryCalendar.monthsPerPage),
            ),
          ),
        ],
        const SizedBox(height: AppSpacing.md),
        _HistoryStatsCard(streak: streak, rest: rest),
      ],
    );
  }
}

class _HistoryStatsCard extends StatelessWidget {
  const _HistoryStatsCard({required this.streak, required this.rest});

  final int streak;
  final int? rest;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return GlassPanel(
      key: const ValueKey('history-stats'),
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.cardInset,
        vertical: AppSpacing.sm,
      ),
      radius: AppRadii.md,
      child: Row(
        children: [
          Expanded(
            child: _HistoryStat(
              icon: Icons.local_fire_department_rounded,
              value: '$streak',
              label: streak == 1 ? tr('week in a row') : tr('weeks in a row'),
            ),
          ),
          Container(width: 1, height: 34, color: p.glassBorder),
          Expanded(
            child: _HistoryStat(
              icon: Icons.bedtime_rounded,
              value: rest == 0 ? tr('Today') : '${rest ?? 0}',
              label: rest == 0
                  ? tr('trained today')
                  : (rest == 1 ? tr('rest day') : tr('rest days')),
            ),
          ),
        ],
      ),
    );
  }
}

class _HistoryStat extends StatelessWidget {
  const _HistoryStat({
    required this.icon,
    required this.value,
    required this.label,
  });

  final IconData icon;
  final String value;
  final String label;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        Icon(icon, size: 18, color: p.textTertiary),
        const SizedBox(width: AppSpacing.sm),
        Flexible(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                value,
                style: AppType.numeral(22, color: p.textPrimary),
                maxLines: 1,
              ),
              Text(
                label,
                style: TextStyle(color: p.textSecondary, fontSize: 11),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ],
          ),
        ),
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
    required this.offersOlderDates,
  });

  final DateTime month;
  final Map<DateTime, List<WorkoutSession>> byDay;
  final DateTime today;
  final int firstWeekday;
  final bool offersOlderDates;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final days = DateUtils.getDaysInMonth(month.year, month.month);
    final lead = (month.weekday - firstWeekday) % 7;
    final workouts = [
      for (var d = 1; d <= days; d++) ...?byDay[DateTime(month.year, month.month, d)],
    ].length;
    final title = DateFormat.yMMMM().format(month);
    // From the first weekday, in the date picker's narrow names (indexed
    // from Sunday): S M T W T F S, and Arabic's ح ن ث ر خ ج س. Not the
    // short name's first letter, which in Arabic is the article's alef on
    // all seven ("الأحد", "الاثنين"…).
    final names = MaterialLocalizations.of(context).narrowWeekdays;
    final initials = [for (var i = 0; i < 7; i++) names[(firstWeekday + i) % 7]];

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
                    AppSpacing.cardInset,
                    AppSpacing.sm,
                    AppSpacing.cardInset,
                    AppSpacing.sm,
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(title,
                            style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
                      ),
                      Text(workouts == 0 ? tr('No workouts') : plural(workouts, 'workout'),
                          style: TextStyle(color: p.textSecondary, fontSize: 12.5)),
                      if (offersOlderDates)
                        IconButton(
                          tooltip: tr('Choose an earlier date'),
                          visualDensity: VisualDensity.compact,
                          iconSize: 20,
                          onPressed: () => pickPastWorkoutDay(context),
                          icon: const Icon(Icons.event_outlined),
                        ),
                    ],
                  ),
                ),
              ),
            ),
            GlassPanel(
              padding: const EdgeInsets.symmetric(vertical: AppSpacing.sm),
              child: Column(
                children: [
                  if (offersOlderDates)
                    Padding(
                      padding: const EdgeInsetsDirectional.fromSTEB(
                        AppSpacing.cardInset,
                        0,
                        AppSpacing.cardInset,
                        AppSpacing.xs,
                      ),
                      child: Align(
                        alignment: AlignmentDirectional.centerStart,
                        child: Text(
                          tr('Tap a date to log a workout'),
                          style: TextStyle(
                            color: p.textTertiary,
                            fontSize: 11.5,
                          ),
                        ),
                      ),
                    ),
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
                                    color: p.textSecondary, fontSize: 12, fontWeight: FontWeight.w600,
                              ),
                            ),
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

  /// "Log a past workout" for this day (H19): a sheet naming the day, and
  /// its button asks which workout it was ([startPastWorkout]), saved on
  /// that day. Today's says it is for one done earlier today (F58): one
  /// being done now is started as usual, with its rest timers.
  void _offerPastWorkout(BuildContext context, {required bool isToday}) {
    // The navigator outlives the sheet.
    final host = Navigator.of(context).context;
    showGlassSheet<void>(
      context,
      builder: (ctx) => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(DateFormat.MMMMEEEEd().format(day), style: Theme.of(ctx).textTheme.titleLarge),
          const SizedBox(height: 4),
          Text(
              isToday
                  ? tr('No workout logged yet today. Log one done earlier: you say how long it took when you finish.')
                  : tr('No workout logged on this day. Log one you did then: it\'s saved on this day when you finish.'),
              style: ctx.secondaryText),
          const SizedBox(height: AppSpacing.lg),
          PrimaryButton(
            label: tr('Log a past workout'),
            icon: Icons.edit_calendar_rounded,
            onPressed: () {
              Navigator.pop(ctx);
              startPastWorkout(host, day);
            },
          ),
        ],
      ),
    );
  }

  /// The day's workout, or a list of its workouts to pick from. The list
  /// closes before the workout's sheet opens: under it, the list would
  /// cover a Delete's Undo snackbar and keep listing a workout deleted or
  /// moved to another day.
  Future<void> _open(BuildContext context) async {
    if (sessions.length == 1) {
      await showSessionDetail(context, sessions.single);
      return;
    }
    // The navigator outlives the sheet.
    final host = Navigator.of(context).context;
    final picked = await showGlassSheet<WorkoutSession>(
      context,
      builder: (ctx) => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(DateFormat.MMMMEEEEd().format(day), style: Theme.of(ctx).textTheme.titleLarge),
          const SizedBox(height: AppSpacing.md),
          for (final s in sessions) SessionTile(session: s, showDay: false, onTap: () => Navigator.pop(ctx, s)),
        ],
      ),
    );
    if (picked != null && host.mounted) await showSessionDetail(host, picked);
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final isToday = day == today;
    final number = Text('${day.day}');
    final ring = isToday ? Border.all(color: p.selectionEdge, width: 2) : null;

    if (sessions.isEmpty) {
      final plain = Center(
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
      );
      // The days to come: nothing to open, and a screen reader skips them.
      if (day.isAfter(today)) return ExcludeSemantics(child: plain);
      // A past day without a workout, or today (one done earlier, typed in
      // later: F58): one can be logged on it (H19).
      return Semantics(
        button: true,
        label: isToday
            ? tr('{0}, today, no workout', [DateFormat.MMMMEEEEd().format(day)])
            : tr('{0}, no workout', [DateFormat.MMMMEEEEd().format(day)]),
        onTapHint: tr('log a past workout'),
        onTap: () => _offerPastWorkout(context, isToday: isToday),
        excludeSemantics: true,
        child: Material(
          type: MaterialType.transparency,
          child: InkResponse(onTap: () => _offerPastWorkout(context, isToday: isToday), radius: 24, child: plain),
        ),
      );
    }

    final (fill, text) = HistoryCalendar.workoutDayColors(p);
    final count = sessions.length == 1 ? tr('workout') : plural(sessions.length, 'workout');
    return Semantics(
      button: true,
      label: isToday
          ? tr('{0}, today, {1}', [DateFormat.MMMMEEEEd().format(day), count])
          : tr('{0}, {1}', [DateFormat.MMMMEEEEd().format(day), count]),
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
