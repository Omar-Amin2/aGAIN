import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../../models/routine.dart';
import '../../models/workout_session.dart';
import '../../services/next_workout.dart';
import '../../services/stats_service.dart';
import '../../services/workout_estimate.dart';
import '../../state/history_store.dart';
import '../../state/library_store.dart';
import '../../state/routine_store.dart';
import '../../state/settings_controller.dart';
import '../../state/training_profile.dart';
import '../../theme/app_palette.dart';
import '../../theme/app_theme.dart';
import '../../screens/routine_builder_screen.dart';
import '../../utils/date_grouping.dart' show calendarDaysBetween;
import '../../utils/units.dart';
import '../glass.dart';
import '../history_calendar.dart' show startPastWorkout;
import '../session/pr_chip.dart' show PrMedal;
import '../session_tile.dart';
import '../training_max_raise_sheet.dart' show CycleDoneHint;
import '../volume_context.dart';
import '../../l10n/l10n.dart';

/// Home's week (workout-ui): a bubble a day, from the lifter's first day of
/// the week, today ringed and the days trained filled. A tap on today or
/// a past day shows it in the [HomeDayCard] below; days still to come
/// can't be picked.
class HomeWeekStrip extends StatelessWidget {
  const HomeWeekStrip({
    super.key,
    required this.days,
    required this.today,
    required this.selected,
    required this.trained,
    required this.onSelect,
  });

  /// The week's seven days, as dates.
  final List<DateTime> days;
  final DateTime today;
  final DateTime selected;

  /// The days with a finished workout.
  final Set<DateTime> trained;
  final ValueChanged<DateTime> onSelect;

  static ValueKey<String> keyFor(DateTime day) => ValueKey('home-day-${day.year}-${day.month}-${day.day}');

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final locale = Localizations.localeOf(context).toString();
    return Row(
      children: [
        for (final d in days)
          Expanded(
            child: () {
              final isToday = d == today;
              final future = d.isAfter(today);
              final done = trained.contains(d);
              final picked = d == selected;
              final weekday = DateFormat.E(locale).format(d);
              final spoken = DateFormat.MMMMEEEEd(locale).format(d);
              final Color fill = done ? p.accent : Colors.transparent;
              final Color number = done
                  ? p.onAccent
                  : future
                  ? p.textDisabled
                  : p.textPrimary;
              return Semantics(
                button: !future,
                selected: picked,
                label: [if (isToday) tr('Today'), spoken, if (done) tr('trained')].join(', '),
                onTap: future ? null : () => onSelect(d),
                excludeSemantics: true,
                child: GestureDetector(
                  key: keyFor(d),
                  behavior: HitTestBehavior.opaque,
                  onTap: future
                      ? null
                      : () {
                          if (d != selected) HapticFeedback.selectionClick();
                          onSelect(d);
                        },
                  child: Column(
                    children: [
                      Text(
                        weekday,
                        maxLines: 1,
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: isToday ? FontWeight.w800 : FontWeight.w600,
                          color: isToday ? p.textPrimary : p.textTertiary,
                        ),
                      ),
                      const SizedBox(height: 6),
                      AnimatedContainer(
                        duration: const Duration(milliseconds: 200),
                        curve: Curves.easeOutCubic,
                        width: 42,
                        height: 42,
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: fill,
                          border: Border.all(
                            color: picked
                                ? p.textPrimary
                                : isToday
                                ? p.selectionEdge
                                : future
                                ? p.glassBorder
                                : p.controlBorder,
                            width: picked ? 2.5 : 1.2,
                          ),
                        ),
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text('${d.day}', style: AppType.numeral(17, color: number)),
                        ),
                      ),
                      const SizedBox(height: 4),
                      // Today's dot, under its bubble.
                      Container(
                        width: 5,
                        height: 5,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: isToday ? p.primary : Colors.transparent,
                        ),
                      ),
                    ],
                  ),
                ),
              );
            }(),
          ),
      ],
    );
  }
}

/// The card under the week: what [day] holds. Today, the routine to do
/// ([next], with "Change" when there are others), or what was done once
/// trained; a past day, the workouts done then, or a rest day with "Log a
/// workout" for one done without the phone.
class HomeDayCard extends StatelessWidget {
  const HomeDayCard({
    super.key,
    required this.day,
    required this.today,
    required this.sessions,
    required this.next,
    this.onChange,
  });

  final DateTime day;
  final DateTime today;

  /// The finished workouts of [day], newest first.
  final List<WorkoutSession> sessions;
  final NextWorkout? next;

  /// "Change" for today's routine; null leaves it out.
  final VoidCallback? onChange;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final isToday = day == today;
    final locale = Localizations.localeOf(context).toString();
    final heading = isToday
        ? tr('Today')
        : calendarDaysBetween(day, today) == 1
        ? tr('Yesterday')
        : DateFormat.EEEE(locale).format(day);
    Widget label(String text, {Color? color}) => Text(
      text.toUpperCase(),
      style: TextStyle(color: color ?? p.textTertiary, fontSize: 12.5, fontWeight: FontWeight.w800, letterSpacing: 1),
    );

    final Widget body;
    if (sessions.isNotEmpty) {
      body = Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(child: label(heading)),
              Icon(Icons.check_circle_rounded, size: 18, color: p.successText),
              const SizedBox(width: 4),
              Text(
                tr('Done'),
                style: TextStyle(color: p.successText, fontWeight: FontWeight.w800, fontSize: 13),
              ),
            ],
          ),
          for (final s in sessions) _DoneWorkout(session: s),
        ],
      );
    } else if (isToday && next != null) {
      body = _Planned(
        next: next!,
        heading: label(tr('Today'), color: p.accentText),
        onChange: onChange,
      );
    } else if (isToday) {
      body = Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          label(heading),
          const SizedBox(height: AppSpacing.sm),
          Text(tr('Nothing planned'), style: AppType.title(30, color: p.textPrimary)),
          const SizedBox(height: AppSpacing.xs),
          Text(tr('Start any workout below, or save a routine.'), style: context.secondaryText),
        ],
      );
    } else {
      body = Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          label(heading),
          const SizedBox(height: AppSpacing.sm),
          Text(tr('Rest day'), style: AppType.title(30, color: p.textSecondary)),
          const SizedBox(height: AppSpacing.xs),
          TextButton.icon(
            style: TextButton.styleFrom(padding: EdgeInsets.zero, minimumSize: const Size(48, 48)),
            onPressed: () => startPastWorkout(context, day),
            icon: const Icon(Icons.add_rounded, size: 18),
            label: Text(tr('Log a workout for this day')),
          ),
        ],
      );
    }
    final keyed = KeyedSubtree(key: ValueKey(day), child: body);
    // The day is Home's one card (owner, Dec 2026); the numbers and the
    // muscles under it sit on the page.
    return GlassPanel(
      padding: const EdgeInsets.all(AppSpacing.cardInset),
      // With reduced motion the day simply changes.
      child: MediaQuery.disableAnimationsOf(context)
          ? keyed
          : AnimatedSize(
              duration: const Duration(milliseconds: 220),
              curve: Curves.easeOutCubic,
              alignment: Alignment.topCenter,
              child: AnimatedSwitcher(
                duration: const Duration(milliseconds: 180),
                layoutBuilder: (current, previous) =>
                    Stack(alignment: Alignment.topLeft, children: [...previous, ?current]),
                child: keyed,
              ),
            ),
    );
  }
}

/// Today's routine: its program day, its name large, one line of facts.
/// A tap opens the routine; the Start button under the card starts.
class _Planned extends StatelessWidget {
  const _Planned({required this.next, required this.heading, this.onChange});
  final NextWorkout next;
  final Widget heading;
  final VoidCallback? onChange;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final routine = next.routine;
    final store = context.watch<RoutineStore>();
    final items = store.itemsFor(routine.id);
    final library = context.watch<LibraryStore>();
    final training = context.watch<TrainingProfile>();
    final estimate = WorkoutEstimate.labelFor(items, library: library, training: training);
    final program = store.findProgram(routine.programId);
    final days = program == null || !program.isActive ? const <Routine>[] : store.routinesIn(program.id);
    final index = days.indexWhere((r) => r.id == routine.id);
    final facts = [
      if (next.needsExercises) tr('No exercises yet') else plural(items.length, 'exercise'),
      ?estimate,
    ].join(' · ');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(child: heading),
            if (onChange != null)
              TextButton(
                style: TextButton.styleFrom(
                  minimumSize: const Size(48, 48),
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                ),
                onPressed: onChange,
                child: Text(tr('Change')),
              ),
          ],
        ),
        CycleDoneHint(routine: routine),
        Semantics(
          button: true,
          hint: tr('Opens the routine'),
          child: InkWell(
            borderRadius: BorderRadius.circular(AppRadii.sm),
            onTap: () => openRoutineBuilder(context, routine: routine),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 2),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (program != null && index >= 0)
                    Text(
                      tr('{0} · routine {1} of {2}', [program.name, index + 1, days.length]),
                      style: TextStyle(color: p.accentText, fontSize: 13, fontWeight: FontWeight.w600),
                    ),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Expanded(
                        child: Text(
                          routine.name,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          textScaler: MediaQuery.textScalerOf(context).clamp(maxScaleFactor: 1.3),
                          style: AppType.title(36, color: p.textPrimary),
                        ),
                      ),
                      Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: Icon(Icons.chevron_right_rounded, color: p.textSecondary),
                      ),
                    ],
                  ),
                  const SizedBox(height: 2),
                  Text(facts, style: context.secondaryText.copyWith(fontSize: 15)),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// A finished workout on the day card: its name large, then length, sets
/// and volume, with the medal when it set a record. A tap opens it.
class _DoneWorkout extends StatelessWidget {
  const _DoneWorkout({required this.session});
  final WorkoutSession session;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final history = context.watch<HistoryStore>();
    final unit = context.select<SettingsController, WeightUnit>((s) => s.unit);
    final sets = history.setsFor(session.id);
    final volume = StatsService.totalVolume(sets, rules: context.watchVolumeRules(), on: session.date);
    final records = sessionRecordCount(context, session);
    final facts = [
      formatWorkoutLength(session.durationSeconds),
      plural(StatsService.loggedCount(sets), 'set'),
      if (volume > 0) '${formatCompact(unit.fromKg(volume))} ${unit.label}',
    ].join(' · ');
    return Semantics(
      button: true,
      hint: tr('Opens the workout'),
      child: InkWell(
        borderRadius: BorderRadius.circular(AppRadii.sm),
        onTap: () => showSessionDetail(context, session),
        child: Padding(
          padding: const EdgeInsets.only(top: AppSpacing.sm),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      sessionTitle(context, session),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      textScaler: MediaQuery.textScalerOf(context).clamp(maxScaleFactor: 1.3),
                      style: AppType.title(30, color: p.textPrimary),
                    ),
                    const SizedBox(height: 2),
                    Text(facts, style: context.secondaryText.copyWith(fontSize: 15)),
                    if (records > 0) ...[
                      const SizedBox(height: 6),
                      Row(
                        children: [
                          const PrMedal(size: 18),
                          const SizedBox(width: 6),
                          Text(
                            records == 1 ? tr('Personal record') : tr('{0} personal records', [records]),
                            style: TextStyle(color: p.recordText, fontWeight: FontWeight.w700, fontSize: 13),
                          ),
                        ],
                      ),
                    ],
                  ],
                ),
              ),
              Icon(Icons.chevron_right_rounded, color: p.textSecondary),
            ],
          ),
        ),
      ),
    );
  }
}

/// Three numbers under Start (workout-ui): the week streak, this week's
/// workouts (against the weekly goal when there is one), and this week's
/// volume. Each opens Trends.
class HomeStats extends StatelessWidget {
  const HomeStats({
    super.key,
    required this.streak,
    required this.workouts,
    required this.goal,
    required this.volume,
    required this.unit,
    required this.onOpen,
  });

  final int streak;
  final int workouts;

  /// The weekly goal in workouts; null without one.
  final int? goal;
  final double volume;
  final WeightUnit unit;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    // With a goal, the numbers open Trends › Goals, and say so.
    final hint = goal == null ? null : tr('Opens your goals');
    Widget tile(String value, String caption, String spoken, {IconData? icon, bool met = false}) => Expanded(
      child: _StatTile(value: value, caption: caption, spoken: spoken, hint: hint, icon: icon, met: met, onTap: onOpen),
    );
    final week = goal == null ? '$workouts' : '$workouts/$goal';
    final p = context.palette;
    final rule = Divider(height: 1, thickness: 1, color: p.glassBorder);
    final split = VerticalDivider(
      width: 1,
      thickness: 1,
      indent: AppSpacing.md,
      endIndent: AppSpacing.md,
      color: p.glassBorder,
    );
    // One band of numbers between hairlines, not three tiles (owner, Dec
    // 2026), as a training log's summary line reads.
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        rule,
        IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              tile(
                '$streak',
                streak == 1 ? tr('week streak') : tr('weeks streak'),
                tr('Week streak: {0}', [streak]),
                icon: Icons.local_fire_department_rounded,
              ),
              split,
              tile(
                week,
                tr('this week'),
                goal == null
                    ? tr('This week: {0}', [plural(workouts, 'workout')])
                    : tr(workouts >= goal! ? 'This week: {0}, goal met' : 'This week: {0}', [
                        tr('{0} of {1}', [workouts, plural(goal!, 'workout')]),
                      ]),
                met: goal != null && workouts >= goal!,
              ),
              split,
              tile(
                formatCompact(unit.fromKg(volume)),
                tr('{0} lifted', [unit.label]),
                tr('Lifted this week: {0} {1}', [formatCompact(unit.fromKg(volume)), unit.label]),
              ),
            ],
          ),
        ),
        rule,
      ],
    );
  }
}

class _StatTile extends StatelessWidget {
  const _StatTile({
    required this.value,
    required this.caption,
    required this.spoken,
    required this.onTap,
    this.hint,
    this.icon,
    this.met = false,
  });

  final String value;
  final String caption;
  final String spoken;
  final String? hint;
  final IconData? icon;
  final bool met;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Semantics(
      button: true,
      label: spoken,
      hint: hint,
      onTap: onTap,
      excludeSemantics: true,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: AppSpacing.cardInset, vertical: AppSpacing.md),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Row(
                children: [
                  Flexible(
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: AlignmentDirectional.centerStart,
                      child: Text(
                        value,
                        maxLines: 1,
                        style: AppType.numeral(30, color: met ? p.successText : p.textPrimary),
                      ),
                    ),
                  ),
                  if (icon != null) ...[const SizedBox(width: 2), Icon(icon, size: 20, color: p.accentLarge)],
                ],
              ),
              const SizedBox(height: 2),
              Text(
                caption,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: p.textSecondary, fontSize: 12.5, fontWeight: FontWeight.w600, height: 1.2),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
