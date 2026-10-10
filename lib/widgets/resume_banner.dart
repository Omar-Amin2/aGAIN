import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../models/workout_session.dart';
import '../screens/workout_launcher.dart';
import '../services/stats_service.dart';
import '../state/history_store.dart';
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
class ResumeBanner extends StatelessWidget {
  const ResumeBanner({super.key, required this.session});
  final WorkoutSession session;

  static String _started(DateTime d) {
    final r = relativeDay(d);
    return (r == 'Today' || r == 'Yesterday') ? r.toLowerCase() : 'on $r';
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final history = context.watch<HistoryStore>();
    final sets = history.setsFor(session.id);
    // Kept at launch for a set the lock screen took while the app was
    // closed (`RestStore.workoutsAwaitingSet`), with none stored yet.
    final saved = history.awaitsLockScreenSet(session.id)
        ? 'Your set from the lock screen is logged when you resume.'
        // Warm-ups too: Resume brings every one back.
        : '${plural(StatsService.loggedCount(sets), 'set')} saved.';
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
            'at ${DateFormat.jm().format(session.date)}. $saved',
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
}
