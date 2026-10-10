import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../models/workout_session.dart';
import '../screens/workout_launcher.dart';
import '../services/stats_service.dart';
import '../state/history_store.dart';
import '../state/workout_hooks.dart';
import '../theme/app_palette.dart';
import '../theme/app_theme.dart';
import '../utils/date_grouping.dart';
import '../utils/units.dart';
import 'buttons.dart';
import 'common.dart';
import 'glass.dart';
import 'session_tile.dart';

/// A workout left unfinished (e.g. the app was closed), with Resume and
/// Discard. On Home, and at the top of History while the tab's badge
/// says one is waiting.
///
/// A workout another phone is logging (its writer isn't this phone,
/// [WorkoutHooks.isWrittenHere]) shows read-only instead: "In progress on
/// another phone", with its sets so far and "Continue here", which makes
/// this phone its writer (the other phone closes it at its next sync) and
/// opens it (money.md §3.6).
class ResumeBanner extends StatelessWidget {
  const ResumeBanner({super.key, required this.session});
  final WorkoutSession session;

  static String _started(DateTime d) {
    final r = relativeDay(d);
    return (r == 'Today' || r == 'Yesterday') ? r.toLowerCase() : 'on $r';
  }

  static WorkoutHooks _hooks(BuildContext context) {
    try {
      return Provider.of<WorkoutHooks>(context, listen: false);
    } on ProviderNotFoundException {
      return WorkoutHooks.none;
    }
  }

  Future<void> _continueHere(BuildContext context) async {
    final history = context.read<HistoryStore>();
    final hooks = _hooks(context);
    final ok = await confirmDialog(
      context,
      title: 'Continue here?',
      message: 'This phone takes over the workout. The other phone closes it the next time '
          'it syncs, and its sets are kept.',
      confirmLabel: 'Continue here',
      destructive: false,
    );
    if (!ok || !context.mounted) return;
    try {
      await hooks.continueHere(session.id);
      await history.applyFinished(session.id);
    } catch (e) {
      debugPrint('Continue here failed: $e');
      if (context.mounted) showSnack(context, 'Couldn\'t take over the workout. Try again.');
      return;
    }
    final now = history.sessionById(session.id);
    if (now != null && context.mounted) await resumeWorkout(context, now);
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final sets = context.watch<HistoryStore>().setsFor(session.id);
    if (!_hooks(context).isWrittenHere(session)) return _elsewhere(context, StatsService.loggedCount(sets));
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
            '${sessionTitle(context, session)}, started ${_started(session.date)} '
            'at ${DateFormat.jm().format(session.date)}. '
            // Warm-ups too: Resume brings every one back.
            '${plural(StatsService.loggedCount(sets), 'set')} saved.',
            style: TextStyle(color: p.textSecondary),
          ),
          const SizedBox(height: AppSpacing.md),
          Row(
            children: [
              Expanded(
                child: PrimaryButton(
                  label: 'Resume',
                  icon: Icons.play_arrow_rounded,
                  height: 48,
                  onPressed: () => resumeWorkout(context, session),
                ),
              ),
              const SizedBox(width: AppSpacing.md),
              Expanded(
                child: GlassButton(
                  label: 'Discard',
                  expand: true,
                  height: 48,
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

  /// Another phone's workout in progress: what it holds so far, and
  /// "Continue here". Nothing here changes it until then.
  Widget _elsewhere(BuildContext context, int setCount) {
    final p = context.palette;
    return Semantics(
      container: true,
      child: GlassPanel(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Icon(Icons.devices_rounded, color: p.textSecondary),
                const SizedBox(width: AppSpacing.sm),
                Expanded(
                  child: Text('In progress on another phone',
                      style: AppType.title(20, color: p.textPrimary)),
                ),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              '${sessionTitle(context, session)}, started ${_started(session.date)} '
              'at ${DateFormat.jm().format(session.date)}. '
              '${plural(setCount, 'set')} so far.',
              style: TextStyle(color: p.textSecondary),
            ),
            const SizedBox(height: AppSpacing.md),
            GlassButton(
              label: 'Continue here',
              icon: Icons.phone_android_rounded,
              expand: true,
              height: 48,
              onPressed: () => _continueHere(context),
            ),
          ],
        ),
      ),
    );
  }
}
