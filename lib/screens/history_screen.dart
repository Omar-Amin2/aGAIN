import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../services/stats_service.dart';
import '../state/history_store.dart';
import '../state/routine_store.dart';
import '../state/settings_controller.dart';
import '../theme/app_palette.dart';
import '../theme/app_theme.dart';
import '../theme/layout.dart';
import '../utils/date_grouping.dart';
import '../utils/units.dart';
import '../widgets/buttons.dart';
import '../widgets/common.dart';
import '../widgets/glass_nav_bar.dart';
import '../widgets/session_tile.dart';
import 'main_shell.dart';
import 'recently_deleted_screen.dart';
import 'routine_builder_screen.dart';

/// Screen 8: past sessions grouped by day / week / month.
class HistoryScreen extends StatefulWidget {
  const HistoryScreen({super.key});

  @override
  State<HistoryScreen> createState() => _HistoryScreenState();
}

class _HistoryScreenState extends State<HistoryScreen> {
  HistoryPeriod _period = HistoryPeriod.week;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final history = context.watch<HistoryStore>();
    final hasRoutines = context.watch<RoutineStore>().routines.isNotEmpty;
    final unit = context.select<SettingsController, WeightUnit>((s) => s.unit);
    final weekStart = context.select<SettingsController, int>((s) => s.weekStart);
    final groups = groupSessions(history.sessions, _period, firstWeekday: weekStart);

    return ListView(
      padding: EdgeInsets.only(bottom: navClearance(context)),
      children: [
        ScreenHeader(
          title: 'History',
          subtitle: history.sessions.isEmpty
              ? null
              : '${history.sessions.length} workout${history.sessions.length == 1 ? '' : 's'} logged',
          actions: [
            if (history.recentlyDeleted.isNotEmpty)
              GlassIconButton(
                icon: Icons.restore_from_trash_outlined,
                tooltip: 'Recently deleted',
                onPressed: () => openRecentlyDeleted(context),
              ),
          ],
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg),
          child: history.sessions.isEmpty
              ? EmptyState(
                  icon: Icons.calendar_month_rounded,
                  title: 'No workouts yet',
                  message: hasRoutines
                      ? 'Finish a workout and it\'ll appear here, grouped by day, week or month.'
                      : 'Create your first routine, then log a workout — it\'ll appear here.',
                  actionLabel: hasRoutines ? 'Go to routines' : 'Create a routine',
                  onAction: () => hasRoutines
                      ? MainShell.goTo(context, AppTab.routines)
                      : openRoutineBuilder(context),
                )
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    GlassSegmented<HistoryPeriod>(
                      values: HistoryPeriod.values,
                      selected: _period,
                      labelOf: (v) => switch (v) {
                        HistoryPeriod.day => 'Day',
                        HistoryPeriod.week => 'Week',
                        HistoryPeriod.month => 'Month',
                      },
                      onChanged: (v) => setState(() => _period = v),
                    ),
                    for (final g in groups) ...[
                      Padding(
                        padding: const EdgeInsets.fromLTRB(
                            AppSpacing.cardInset, AppSpacing.xl, AppSpacing.cardInset, AppSpacing.sm),
                        child: Row(
                          children: [
                            Expanded(
                              child: Text(g.label,
                                  style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
                            ),
                            Text(
                              '${g.sessions.length} workout${g.sessions.length == 1 ? '' : 's'} · '
                              '${formatCompact(unit.fromKg(g.sessions.fold(0.0, (v, s) => v + StatsService.totalVolume(history.setsFor(s.id)))))} ${unit.label}',
                              style: TextStyle(color: p.textTertiary, fontSize: 12.5),
                            ),
                          ],
                        ),
                      ),
                      AdaptiveColumns(
                        minItemWidth: 360,
                        runSpacing: 0,
                        children: [
                          for (final s in g.sessions)
                            SessionTile(session: s, showDay: _period != HistoryPeriod.day),
                        ],
                      ),
                    ],
                  ],
                ),
        ),
      ],
    );
  }
}
