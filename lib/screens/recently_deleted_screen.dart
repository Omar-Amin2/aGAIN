import 'package:clock/clock.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../db/repositories/session_repository.dart';
import '../models/workout_session.dart';
import '../services/stats_service.dart';
import '../state/history_store.dart';
import '../state/routine_store.dart';
import '../theme/app_palette.dart';
import '../theme/app_theme.dart';
import '../theme/layout.dart';
import '../utils/units.dart';
import '../widgets/buttons.dart';
import '../widgets/common.dart';
import '../widgets/glass.dart';
import '../widgets/session_tile.dart';
import '../l10n/l10n.dart';

/// Opens History › Recently deleted.
Future<void> openRecentlyDeleted(BuildContext context) => Navigator.of(context)
    .push(MaterialPageRoute<void>(builder: (_) => const RecentlyDeletedScreen()));

/// Workouts deleted from History in the last 30 days, each with Restore. The
/// startup purge removes them after that.
class RecentlyDeletedScreen extends StatelessWidget {
  const RecentlyDeletedScreen({super.key});

  static final _days = SessionRepository.deletedRetention.inDays;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final deleted = context.watch<HistoryStore>().recentlyDeleted;
    return GlassScaffold(
      appBar: AppBar(title: Text(tr('Recently deleted'))),
      body: ListView(
        padding: const EdgeInsets.only(top: AppSpacing.sm, bottom: AppSpacing.xxl),
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg),
            child: deleted.isEmpty
                ? EmptyState(
                    icon: Icons.delete_outline_rounded,
                    title: tr('Nothing here'),
                    message: tr('Workouts you delete from History stay here for {0} days, so you can put them back.', [_days]),
                  )
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Padding(
                        padding: const EdgeInsets.fromLTRB(
                            AppSpacing.cardInset, 0, AppSpacing.cardInset, AppSpacing.md),
                        child: Text(
                          tr('Deleted workouts stay here for {0} days, then they are removed for good. Restore one to put it back in History and Trends.', [_days]),
                          style: TextStyle(color: p.textSecondary),
                        ),
                      ),
                      AdaptiveColumns(
                        minItemWidth: 360,
                        runSpacing: AppSpacing.md,
                        children: [for (final s in deleted) _DeletedTile(session: s)],
                      ),
                    ],
                  ),
          ),
        ],
      ),
    );
  }
}

class _DeletedTile extends StatelessWidget {
  const _DeletedTile({required this.session});
  final WorkoutSession session;

  /// "Removed in 12 days" (or tomorrow), counted from when it was deleted.
  static String _countdown(DateTime deletedAt, DateTime now) {
    final left = deletedAt.add(SessionRepository.deletedRetention).difference(now);
    final days = (left.inMinutes / Duration.minutesPerDay).ceil();
    if (days <= 1) return tr('Removed within a day');
    return tr('Removed in {0} days', [days]);
  }

  Future<void> _restore(BuildContext context) async {
    final history = context.read<HistoryStore>();
    final messenger = ScaffoldMessenger.of(context);
    final title = sessionTitle(context, session);
    await history.restoreSession(session.id);
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(tr('{0} is back in History.', [title]))));
  }

  Future<void> _deleteNow(BuildContext context) async {
    final ok = await confirmDialog(
      context,
      title: tr('Delete for good?'),
      message: tr('This workout and its sets are removed now. This can\'t be undone.'),
      confirmLabel: tr('Delete'),
    );
    if (!ok || !context.mounted) return;
    await context.read<HistoryStore>().deleteForever(session.id);
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    context.watch<RoutineStore>();
    final sets = context.watch<HistoryStore>().setsFor(session.id);
    final title = sessionTitle(context, session);
    final when = DateFormat('EEE, MMM d, y').format(session.date);
    return GlassPanel(
      radius: AppRadii.md,
      padding: const EdgeInsets.all(AppSpacing.cardInset),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15)),
          const SizedBox(height: 2),
          Text(
            '$when · ${formatWorkoutLength(session.durationSeconds)} · '
            '${plural(StatsService.setCount(sets), 'set')}',
            style: TextStyle(color: p.textSecondary, fontSize: 12.5),
          ),
          if (session.deletedAt != null)
            Text(_countdown(session.deletedAt!, clock.now()),
                style: TextStyle(color: p.textSecondary, fontSize: 12.5)),
          const SizedBox(height: AppSpacing.md),
          Row(
            children: [
              Expanded(
                child: GlassButton(
                  label: tr('Restore'),
                  icon: Icons.restore_rounded,
                  expand: true,
                  onPressed: () => _restore(context),
                ),
              ),
              const SizedBox(width: AppSpacing.sm),
              GlassIconButton(
                icon: Icons.delete_forever_outlined,
                tooltip: tr('Delete {0} for good', [title]),
                color: p.dangerText,
                onPressed: () => _deleteNow(context),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
