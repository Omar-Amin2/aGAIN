import 'package:clock/clock.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../db/repositories/session_repository.dart';
import '../models/workout_session.dart';
import '../services/routine_sections.dart';
import '../services/stats_service.dart';
import '../state/history_store.dart';
import '../state/routine_folders.dart';
import '../state/routine_sections_store.dart';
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
/// startup purge removes them after that. Routines deleted in that time
/// too, in their own section (F193): a routine takes longer to build again
/// than its Undo's 5 s.
class RecentlyDeletedScreen extends StatelessWidget {
  const RecentlyDeletedScreen({super.key});

  static final _days = SessionRepository.deletedRetention.inDays;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final deleted = context.watch<HistoryStore>().recentlyDeleted;
    final routines = context.watch<RoutineStore>().recentlyDeleted;
    return GlassScaffold(
      appBar: AppBar(title: Text(tr('Recently deleted'))),
      body: ListView(
        padding: const EdgeInsets.only(top: AppSpacing.sm, bottom: AppSpacing.xxl),
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg),
            child: deleted.isEmpty && routines.isEmpty
                ? EmptyState(
                    icon: Icons.delete_outline_rounded,
                    title: tr('Nothing here'),
                    message: tr('Workouts and routines you delete stay here for {0} days, so you can put them back.', [_days]),
                  )
                : routines.isNotEmpty
                    ? Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Padding(
                            padding: const EdgeInsets.symmetric(horizontal: AppSpacing.cardInset),
                            child: Text(
                              tr('Deleted workouts and routines stay here for {0} days, then they are removed for good. Restore one to put it back.', [_days]),
                              style: TextStyle(color: p.textSecondary),
                            ),
                          ),
                          if (deleted.isNotEmpty) ...[
                            SectionLabel(tr('Workouts')),
                            AdaptiveColumns(
                              minItemWidth: 360,
                              runSpacing: AppSpacing.md,
                              children: [for (final s in deleted) _DeletedTile(session: s)],
                            ),
                          ],
                          SectionLabel(tr('Routines')),
                          AdaptiveColumns(
                            minItemWidth: 360,
                            runSpacing: AppSpacing.md,
                            children: [for (final r in routines) _DeletedRoutineTile(routine: r)],
                          ),
                        ],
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
    final when = DateFormat.yMMMEd().format(session.date);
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

/// A routine in Recently deleted: its name, what it held, when it goes,
/// Restore and Delete for good.
class _DeletedRoutineTile extends StatelessWidget {
  const _DeletedRoutineTile({required this.routine});
  final DeletedRoutine routine;

  Future<void> _restore(BuildContext context) async {
    final store = context.read<RoutineStore>();
    final history = context.read<HistoryStore>();
    final messenger = ScaffoldMessenger.of(context);
    final folders = RoutineFolders(store, context.read<RoutineSectionsStore>()).names.toSet();
    try {
      final (back, workouts) = await store.restoreDeleted(routine, folders: folders);
      await history.reread(workouts);
      // Where it went: its folder, its program, or My routines.
      final where = back?.folder ?? store.findProgram(back?.programId)?.name ?? tr(RoutineSection.mineTitle);
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(tr('{0} is back in {1}.', [routine.name, where]))));
    } catch (e) {
      debugPrint('Routine ${routine.id} not restored: $e');
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(tr('Couldn\'t bring back {0}. Try again.', [routine.name]))));
    }
  }

  Future<void> _deleteNow(BuildContext context) async {
    // The workouts logged with it, still in History: the routine holds
    // none, so the line is there only when some are.
    final logged = context.read<HistoryStore>().sessions.any(
        (s) => routine.removed.sessions.containsKey(s.id) && s.isFinished && !s.isDeleted);
    final ok = await confirmDialog(
      context,
      title: tr('Delete for good?'),
      message: logged
          ? tr('This routine is gone for good. Workouts you logged with it stay in History.')
          : tr('This routine is gone for good.'),
      confirmLabel: tr('Delete'),
    );
    if (!ok || !context.mounted) return;
    await context.read<RoutineStore>().forgetDeleted(routine);
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return GlassPanel(
      radius: AppRadii.md,
      padding: const EdgeInsets.all(AppSpacing.cardInset),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(routine.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15)),
          const SizedBox(height: 2),
          Text(
            [
              plural(routine.exerciseCount, 'exercise'),
              if (routine.deletedByAiApp)
                tr('Deleted by an AI app')
              else if (routine.deletedBy != null)
                tr('Deleted on another device'),
              _DeletedTile._countdown(routine.deletedAt, clock.now()),
            ].join(' · '),
            style: TextStyle(color: p.textSecondary, fontSize: 12.5),
          ),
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
                tooltip: tr('Delete {0} for good', [routine.name]),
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
