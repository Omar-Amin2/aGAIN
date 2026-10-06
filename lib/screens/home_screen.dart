import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../models/routine.dart';
import '../models/workout_session.dart';
import '../services/stats_service.dart';
import '../state/history_store.dart';
import '../state/library_store.dart';
import '../state/routine_store.dart';
import '../state/settings_controller.dart';
import '../theme/app_palette.dart';
import '../theme/app_theme.dart';
import '../theme/layout.dart';
import '../utils/date_grouping.dart';
import '../utils/units.dart';
import '../widgets/backup_nudge.dart';
import '../widgets/barbell.dart';
import '../widgets/buttons.dart';
import '../widgets/common.dart';
import '../widgets/glass.dart';
import '../widgets/glass_nav_bar.dart';
import '../widgets/session_tile.dart';
import 'main_shell.dart';
import 'routine_builder_screen.dart';
import 'settings_screen.dart';
import 'workout_launcher.dart';

/// Screen 3: quick-start + recent activity.
class HomeScreen extends StatelessWidget {
  const HomeScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final name = context.select<SettingsController, String>((s) => s.displayName);
    final routines = context.watch<RoutineStore>();
    final history = context.watch<HistoryStore>();
    final unit = context.select<SettingsController, WeightUnit>((s) => s.unit);
    final now = DateTime.now();

    final firstName = name.split(' ').first;
    final featured = _featuredRoutine(routines, history);
    final recent = history.sessions.take(5).toList();
    final weekStart = StatsService.startOfWeek(now,
        firstWeekday: context.select<SettingsController, int>((s) => s.weekStart));
    final thisWeek = history.sessions.where((s) => !s.date.isBefore(weekStart));
    final weekVolume = thisWeek.fold<double>(
        0, (v, s) => v + StatsService.totalVolume(history.setsFor(s.id)));

    final noData = routines.routines.isEmpty &&
        history.sessions.isEmpty &&
        history.inProgress.isEmpty;

    return ListView(
      padding: EdgeInsets.only(bottom: navClearance(context)),
      children: [
        ScreenHeader(
          title: firstName.isEmpty ? 'Hello' : 'Hi, $firstName',
          subtitle: DateFormat('EEEE, MMMM d').format(now),
          actions: [
            Semantics(
              button: true,
              label: 'Profile and settings',
              child: GestureDetector(
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute(builder: (_) => const SettingsScreen()),
                ),
                child: UserAvatar(name: name),
              ),
            ),
          ],
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final open in history.inProgress) ...[
                _ResumeBanner(session: open),
                const SizedBox(height: AppSpacing.md),
              ],
              const BackupNudge(),
              if (noData) ...[
                EmptyState(
                  icon: Icons.fitness_center_rounded,
                  title: 'Let\'s build your first routine',
                  message:
                      'Group the exercises you do together, set your targets, '
                      'and start logging in a tap.',
                  actionLabel: 'Create a routine',
                  onAction: () => openRoutineBuilder(context),
                ),
                const SizedBox(height: AppSpacing.md),
                GlassButton(
                  label: 'Or start a freeform workout',
                  icon: Icons.bolt_rounded,
                  expand: true,
                  onPressed: () => startWorkout(context),
                ),
              ] else
                // Tablets: plan on the left, recent activity on the right.
                AdaptiveSplit(
                  breakpoint: 820,
                  startFlex: 5,
                  endFlex: 4,
                  start: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (featured != null)
                        _QuickStartCard(routine: featured)
                      else
                        EmptyState(
                          icon: Icons.list_alt_rounded,
                          title: 'No routines yet',
                          message: 'Save your go-to workouts as routines to start them in one tap.',
                          actionLabel: 'Create a routine',
                          onAction: () => openRoutineBuilder(context),
                        ),
                      const SizedBox(height: AppSpacing.md),
                      Row(
                        children: [
                          Expanded(
                            child: GlassButton(
                              label: 'Freeform',
                              icon: Icons.bolt_rounded,
                              expand: true,
                              onPressed: () => startWorkout(context),
                            ),
                          ),
                          const SizedBox(width: AppSpacing.md),
                          Expanded(
                            child: GlassButton(
                              label: 'All routines',
                              icon: Icons.list_alt_rounded,
                              expand: true,
                              onPressed: () => MainShell.goTo(context, AppTab.routines),
                            ),
                          ),
                        ],
                      ),
                      const SectionLabel('This week'),
                      Row(
                        children: [
                          Expanded(
                            child: StatTile(
                              label: 'Workouts',
                              value: '${thisWeek.length}',
                              icon: Icons.event_available_rounded,
                            ),
                          ),
                          const SizedBox(width: AppSpacing.md),
                          Expanded(
                            child: StatTile(
                              label: '${unit.label} lifted',
                              value: formatCompact(unit.fromKg(weekVolume)),
                              icon: Icons.stacked_bar_chart_rounded,
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                  end: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      SectionLabel(
                        'Recent activity',
                        trailing: recent.isEmpty
                            ? null
                            : GestureDetector(
                                onTap: () => MainShell.goTo(context, AppTab.history),
                                child: Text('See all',
                                    style: TextStyle(color: p.accentText, fontWeight: FontWeight.w600)),
                              ),
                      ),
                      if (recent.isEmpty)
                        GlassPanel(
                          child: Text(
                            'No workouts logged yet. Start one above — it\'ll show up here.',
                            style: TextStyle(color: p.textSecondary),
                          ),
                        )
                      else
                        for (final s in recent) SessionTile(session: s),
                    ],
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }

  /// Routine used most recently, falling back to the first in the routine list.
  Routine? _featuredRoutine(RoutineStore routines, HistoryStore history) {
    for (final s in history.sessions) {
      final r = routines.find(s.routineId);
      if (r != null) return r;
    }
    return routines.routines.isEmpty ? null : routines.routines.first;
  }
}

class _QuickStartCard extends StatelessWidget {
  const _QuickStartCard({required this.routine});
  final Routine routine;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final items = context.watch<RoutineStore>().itemsFor(routine.id);
    final library = context.watch<LibraryStore>();
    final history = context.watch<HistoryStore>();
    final groups = items
        .map((i) => library.find(i.exerciseId)?.muscleGroup)
        .whereType<String>()
        .toSet();
    final lastDone = history.sessions.where((s) => s.routineId == routine.id).firstOrNull;

    return GlassPanel(
      padding: const EdgeInsets.all(AppSpacing.cardInset),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(routine.name,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: AppType.title(40, color: p.textPrimary)),
          const SizedBox(height: AppSpacing.sm),
          Text(
            '${items.length} exercise${items.length == 1 ? '' : 's'}'
            '${lastDone == null ? ', not done yet' : ', last done ${_lastDoneLabel(lastDone.date)}'}',
            style: TextStyle(color: p.textSecondary),
          ),
          if (groups.isNotEmpty) ...[
            const SizedBox(height: AppSpacing.md),
            Wrap(
              spacing: 14,
              runSpacing: 6,
              children: [for (final g in groups) MuscleTag(g)],
            ),
          ],
          const SizedBox(height: AppSpacing.lg),
          PrimaryButton(
            label: 'Start workout',
            icon: Icons.play_arrow_rounded,
            onPressed: items.isEmpty ? null : () => startWorkout(context, routine: routine),
          ),
        ],
      ),
    );
  }
}

String _lastDoneLabel(DateTime d) {
  final r = relativeDay(d);
  return (r == 'Today' || r == 'Yesterday') ? r.toLowerCase() : 'on $r';
}

/// Shown when a workout was left unfinished (e.g. the app was closed).
class _ResumeBanner extends StatelessWidget {
  const _ResumeBanner({required this.session});
  final WorkoutSession session;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final sets = context.watch<HistoryStore>().setsFor(session.id);
    return GlassPanel(
      borderColor: p.accent.withValues(alpha: 0.6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(Icons.pause_circle_filled_rounded, color: p.accent),
              const SizedBox(width: AppSpacing.sm),
              Expanded(
                child: Text('Unfinished workout',
                    style: AppType.title(22, color: p.textPrimary)),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            '${sessionTitle(context, session)}, started ${_lastDoneLabel(session.date)} '
            'at ${DateFormat.jm().format(session.date)}. '
            '${plural(StatsService.setCount(sets), 'set')} saved.',
            style: TextStyle(color: p.textSecondary),
          ),
          const SizedBox(height: AppSpacing.md),
          Row(
            children: [
              Expanded(
                child: PrimaryButton(
                  label: 'Resume',
                  icon: Icons.play_arrow_rounded,
                  height: 46,
                  onPressed: () => resumeWorkout(context, session),
                ),
              ),
              const SizedBox(width: AppSpacing.md),
              Expanded(
                child: GlassButton(
                  label: 'Discard',
                  expand: true,
                  height: 46,
                  color: p.dangerText,
                  onPressed: () async {
                    final ok = await confirmDialog(
                      context,
                      title: 'Discard this workout?',
                      message: 'Its logged sets will be deleted.',
                      confirmLabel: 'Discard',
                    );
                    if (ok && context.mounted) {
                      await context.read<HistoryStore>().deleteSession(session.id);
                    }
                  },
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
