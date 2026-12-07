import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../state/history_store.dart';
import '../state/settings_controller.dart';
import '../theme/app_palette.dart';
import '../theme/app_theme.dart';
import '../widgets/buttons.dart';
import '../widgets/glass_nav_bar.dart';
import '../widgets/history_calendar.dart';
import 'recently_deleted_screen.dart';
import '../l10n/l10n.dart';

/// The Progress tab's workout history: one calendar, with month expansion
/// back through the lifter's records. Its header is the tab's, with
/// History's workout count and Recently Deleted action.
class HistoryScreen extends StatefulWidget {
  const HistoryScreen({super.key});

  /// How many workouts are logged, under the Progress tab's title.
  static String? subtitleOf(HistoryStore history) => history.sessions.isEmpty
      ? null
      : tr('{0} workout{1} logged', [history.sessions.length, history.sessions.length == 1 ? '' : 's']);

  /// History's header action: Recently Deleted, when there is something to restore.
  static List<Widget> actionsOf(BuildContext context, HistoryStore history) => [
        if (history.recentlyDeleted.isNotEmpty)
          GlassIconButton(
            icon: Icons.restore_from_trash_outlined,
            tooltip: tr('Recently deleted'),
            onPressed: () => openRecentlyDeleted(context),
          ),
      ];

  @override
  State<HistoryScreen> createState() => _HistoryScreenState();
}

class _HistoryScreenState extends State<HistoryScreen> {
  @override
  Widget build(BuildContext context) {
    final history = context.watch<HistoryStore>();
    final weekStart = context.select<SettingsController, int>(
      (s) => s.weekStart,
    );

    return ListView(
      padding: EdgeInsets.only(
        top: AppSpacing.xs,
        bottom: navClearance(context),
      ),
      children: [
        if (history.sessions.isEmpty)
          Padding(
            padding: const EdgeInsetsDirectional.fromSTEB(
              AppSpacing.lg,
              0,
              AppSpacing.lg,
              AppSpacing.xs,
            ),
            child: Text(
              tr('No workouts yet'),
              style: TextStyle(
                color: context.palette.textSecondary,
                fontSize: 13,
              ),
            ),
          ),
        LayoutBuilder(
          builder: (context, c) => Padding(
            padding: EdgeInsets.fromLTRB(
              _calendarGutter(c.maxWidth),
              AppSpacing.xs,
              _calendarGutter(c.maxWidth),
              0,
            ),
            child: HistoryCalendar(
              sessions: history.sessions,
              firstWeekday: weekStart,
            ),
          ),
        ),
      ],
    );
  }
}

/// The calendar's side margin in [width]: the list's, unless a month in one
/// column would then make its days narrower than 48 dp.
double _calendarGutter(double width) =>
    (width - 2 * AppSpacing.lg) / 7 >= 48 ? AppSpacing.lg : AppSpacing.sm;
