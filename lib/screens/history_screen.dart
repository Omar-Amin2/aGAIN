import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../services/stats_service.dart';
import '../state/history_store.dart';
import '../state/tips.dart';
import '../state/routine_store.dart';
import '../state/settings_controller.dart';
import '../theme/app_palette.dart';
import '../theme/app_theme.dart';
import '../theme/layout.dart';
import '../utils/date_grouping.dart';
import '../utils/units.dart';
import '../widgets/adaptive.dart';
import '../widgets/buttons.dart';
import '../widgets/common.dart';
import '../widgets/glass_nav_bar.dart';
import '../widgets/history_calendar.dart';
import '../widgets/tip_card.dart';
import '../widgets/session_tile.dart';
import '../widgets/volume_context.dart';
import 'main_shell.dart';
import 'recently_deleted_screen.dart';
import 'routine_builder_screen.dart';
import '../l10n/l10n.dart';

/// How History shows the workouts: a list grouped by day, week or month,
/// or a calendar.
enum HistoryView {
  day('Day'),
  week('Week'),
  month('Month'),
  calendar('Calendar');

  const HistoryView(this._label);
  final String _label;
  String get label => tr(_label);

  /// The list's grouping; null for the calendar.
  HistoryPeriod? get period => switch (this) {
        HistoryView.day => HistoryPeriod.day,
        HistoryView.week => HistoryPeriod.week,
        HistoryView.month => HistoryPeriod.month,
        HistoryView.calendar => null,
      };
}

/// Screen 8: past sessions grouped by day / week / month, or on a calendar
/// with the week streak. An unfinished workout is the workout bar's, above
/// the tab bar (UX round 2). The Progress tab's first page (owner, 17 Oct):
/// its header is the tab's, with History's line and buttons
/// ([subtitleOf], [actionsOf]) while History shows.
class HistoryScreen extends StatefulWidget {
  const HistoryScreen({super.key});

  /// How many workouts are logged, under the Progress tab's title.
  static String? subtitleOf(HistoryStore history) => history.sessions.isEmpty
      ? null
      : tr('{0} workout{1} logged', [history.sessions.length, history.sessions.length == 1 ? '' : 's']);

  /// History's buttons, on the Progress tab's header.
  static List<Widget> actionsOf(BuildContext context, HistoryStore history) => [
        // Not only in Calendar view (F58): a workout done without the
        // phone is logged from any view. The empty state has its own.
        if (history.sessions.isNotEmpty)
          GlassIconButton(
            icon: Icons.edit_calendar_rounded,
            tooltip: tr('Log a past workout'),
            onPressed: () => pickPastWorkoutDay(context),
          ),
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
  HistoryView _view = HistoryView.week;

  /// The views side by side: a swipe goes to the next, as Trends' and
  /// Routines' pages do (owner, 20 Oct).
  late final _pages = PageController(initialPage: _view.index);

  @override
  void dispose() {
    _pages.dispose();
    super.dispose();
  }

  void _show(HistoryView v) {
    setState(() => _view = v);
    if (!_pages.hasClients) return;
    if (MediaQuery.disableAnimationsOf(context)) {
      _pages.jumpToPage(v.index);
    } else {
      _pages.animateToPage(v.index, duration: const Duration(milliseconds: 300), curve: Curves.easeOutCubic);
    }
  }

  @override
  Widget build(BuildContext context) {
    final history = context.watch<HistoryStore>();
    final hasRoutines = context.watch<RoutineStore>().routines.isNotEmpty;

    if (history.sessions.isEmpty) {
      return ListView(
        padding: EdgeInsets.only(top: AppSpacing.sm, bottom: navClearance(context)),
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg),
            child: EmptyState(
              icon: Icons.calendar_month_rounded,
              title: tr('No workouts yet'),
              message: hasRoutines
                  ? tr('Finish a workout and it\'ll appear here, grouped by day, week or month.')
                  : tr('Create your first routine, then log a workout — it\'ll appear here.'),
              actionLabel: hasRoutines ? tr('Go to routines') : tr(kCreateRoutineLabel),
              // It goes there; it doesn't add one.
              actionIcon: hasRoutines ? AppIcons.routines : null,
              onAction: () => hasRoutines
                  ? MainShell.goTo(context, AppTab.routines)
                  : openRoutineBuilder(context),
            ),
          ),
          // Workouts done before the app (a paper log): H19's "Log a past
          // workout", which the calendar offers too once one is logged.
          const Padding(
            padding: EdgeInsets.only(top: AppSpacing.sm),
            child: Center(child: PastWorkoutButton()),
          ),
        ],
      );
    }

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(AppSpacing.lg, AppSpacing.sm, AppSpacing.lg, 0),
          child: GlassSegmented<HistoryView>(
            values: HistoryView.values,
            selected: _view,
            labelOf: (v) => v.label,
            onChanged: _show,
          ),
        ),
        Expanded(
          child: PageView(
            controller: _pages,
            onPageChanged: (i) => setState(() => _view = HistoryView.values[i]),
            children: [for (final v in HistoryView.values) _ViewPage(view: v)],
          ),
        ),
      ],
    );
  }
}

/// One of History's views, its own list, kept while swiped away so each
/// keeps its place.
class _ViewPage extends StatefulWidget {
  const _ViewPage({required this.view});
  final HistoryView view;

  @override
  State<_ViewPage> createState() => _ViewPageState();
}

class _ViewPageState extends State<_ViewPage> with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final history = context.watch<HistoryStore>();
    final unit = context.select<SettingsController, WeightUnit>((s) => s.unit);
    final rules = context.watchVolumeRules();
    final weekStart = context.select<SettingsController, int>((s) => s.weekStart);
    final period = widget.view.period;
    final groups = period == null
        ? const <SessionGroup>[]
        : groupSessions(history.sessions, period, firstWeekday: weekStart);

    return ListView(
      padding: EdgeInsets.only(bottom: navClearance(context)),
      children: [
        if (period == null)
          const TipSlot(
            candidates: [Tip.pastDay],
            padding: EdgeInsets.fromLTRB(AppSpacing.lg, AppSpacing.lg, AppSpacing.lg, 0),
          ),
        if (period == null)
          LayoutBuilder(
            // Each day is a 48 dp target: on a 360 dp phone that takes a
            // narrower margin than the list's.
            builder: (context, c) => Padding(
              padding: EdgeInsets.fromLTRB(
                  _calendarGutter(c.maxWidth), AppSpacing.lg, _calendarGutter(c.maxWidth), 0),
              child: HistoryCalendar(sessions: history.sessions, firstWeekday: weekStart),
            ),
          )
        else
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final g in groups) ...[
                  Padding(
                    padding: const EdgeInsets.fromLTRB(
                        AppSpacing.cardInset, AppSpacing.xl, AppSpacing.cardInset, AppSpacing.sm),
                    child: _WeekHeading(
                      label: g.label,
                      totals: tr('{0} workout{1} · {2} {3}', [g.sessions.length, g.sessions.length == 1 ? '' : 's', formatCompact(unit.fromKg(g.sessions.fold(0.0, (v, s) => v + StatsService.totalVolume(history.setsFor(s.id), rules: rules, on: s.date)))), unit.label]),
                    ),
                  ),
                  AdaptiveColumns(
                    minItemWidth: 360,
                    runSpacing: 0,
                    children: [
                      for (final s in g.sessions)
                        SessionTile(session: s, showDay: period != HistoryPeriod.day),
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

/// The calendar's side margin in [width]: the list's, unless a month in one
/// column would then make its days narrower than 48 dp.
double _calendarGutter(double width) =>
    (width - 2 * AppSpacing.lg) / 7 >= 48 ? AppSpacing.lg : AppSpacing.sm;

/// A week's (or month's) heading: its name, then its workouts and volume on
/// the same line, or under it at large text, where the two no longer fit
/// side by side on a phone (found at 200% on a 360 dp phone at the merge of
/// main into ux1).
class _WeekHeading extends StatelessWidget {
  const _WeekHeading({required this.label, required this.totals});
  final String label;
  final String totals;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final name = Text(label, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700));
    final line = Text(totals, style: TextStyle(color: p.textTertiary, fontSize: 12.5));
    if (isLargeText(context)) {
      return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [name, line]);
    }
    return Row(children: [Expanded(child: name), line]);
  }
}
