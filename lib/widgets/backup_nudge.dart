import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../screens/backup_screen.dart';
import '../services/backup/backup_service.dart';
import '../services/nudge_queue.dart';
import '../state/history_store.dart';
import '../state/settings_controller.dart';
import '../theme/app_palette.dart';
import '../theme/app_theme.dart';
import '../utils/units.dart';
import 'buttons.dart';
import 'glass.dart';

/// Home's suggestion to save a backup file (logging.md §12.4): shown once
/// there are 10 workouts and none has been in a backup file for 30 days
/// ([BackupService.shouldNudge]), and closed for 30 days with ×. It never
/// blocks anything. Nothing shows otherwise.
///
/// It is [Nudge.backup] in P3's [NudgeQueue]: it waits for a day on which
/// no other nudge (or Pro's unasked-for tile) has shown, and once it shows
/// it is that day's one.
class BackupNudge extends StatefulWidget {
  const BackupNudge({super.key});

  @override
  State<BackupNudge> createState() => _BackupNudgeState();
}

class _BackupNudgeState extends State<BackupNudge> {
  /// Whether this card's showing is recorded with the queue yet.
  bool _recorded = false;

  void _recordShown(NudgeQueue nudges) {
    if (_recorded) return;
    _recorded = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      nudges.recordShown(NudgeScreen.home, Nudge.backup).catchError(
          (Object e) => debugPrint('Couldn\'t record the backup nudge: $e'));
    });
  }

  @override
  Widget build(BuildContext context) {
    final backup = context.read<BackupService>();
    final nudges = context.read<SettingsController>().nudges;
    final workouts = context.select<HistoryStore, int>((h) => h.sessions.length);
    return ListenableBuilder(
      listenable: Listenable.merge([backup.lastBackupAt, backup.nudgeDismissedAt]),
      builder: (context, _) {
        if (!backup.shouldNudge(workouts: workouts) ||
            !nudges.mayShow(NudgeScreen.home, Nudge.backup)) {
          return const SizedBox.shrink();
        }
        _recordShown(nudges);
        final p = context.palette;
        return Padding(
          padding: const EdgeInsets.only(bottom: AppSpacing.md),
          child: GlassPanel(
            padding: const EdgeInsets.fromLTRB(
                AppSpacing.cardInset, AppSpacing.sm, AppSpacing.xs, AppSpacing.cardInset),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Icon(Icons.backup_outlined, color: p.accentText),
                    const SizedBox(width: AppSpacing.sm),
                    const Expanded(
                      child: Text('Back up your workouts',
                          style: TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
                    ),
                    IconButton(
                      tooltip: 'Not now',
                      icon: Icon(Icons.close_rounded, color: p.textSecondary),
                      onPressed: backup.dismissNudge,
                    ),
                  ],
                ),
                Padding(
                  padding: const EdgeInsets.only(right: AppSpacing.md),
                  child: Text(
                    '${plural(workouts, 'workout')} live only on this phone. Save one backup '
                    'file to Drive or Files, and a new phone gets them all back.',
                    style: TextStyle(color: p.textSecondary),
                  ),
                ),
                const SizedBox(height: AppSpacing.md),
                Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: GlassButton(
                    label: 'Back up',
                    icon: Icons.save_alt_rounded,
                    onPressed: () => openBackupScreen(context),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}
