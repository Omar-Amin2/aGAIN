import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../screens/backup_screen.dart';
import '../services/backup/backup_service.dart';
import '../theme/app_palette.dart';
import '../theme/app_theme.dart';
import 'buttons.dart';
import 'glass.dart';
import '../l10n/l10n.dart';

/// Home's suggestion to save a backup file (logging.md §12.4), for
/// [workouts] workouts that live only on the phone. × closes it for 30
/// days. It never blocks anything.
///
/// When it shows is `HomeNudges`' call: once there are 10 workouts and none
/// has been in a backup for 30 days ([BackupService.shouldNudge]: a file
/// this phone made or was restored from, or the account's working Back up
/// & sync), on a day P3's `NudgeQueue` allows ([Nudge.backup]).
class BackupNudgeCard extends StatelessWidget {
  const BackupNudgeCard({super.key, required this.workouts});

  final int workouts;

  @override
  Widget build(BuildContext context) {
    final backup = context.read<BackupService>();
    final p = context.palette;
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.md),
      child: GlassPanel(
        padding: const EdgeInsetsDirectional.fromSTEB(
            AppSpacing.cardInset, AppSpacing.sm, AppSpacing.xs, AppSpacing.cardInset),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Icon(Icons.backup_outlined, color: p.accentText),
                const SizedBox(width: AppSpacing.sm),
                Expanded(
                  child: Text(tr('Back up your workouts'),
                      style: TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
                ),
                IconButton(
                  tooltip: tr('Not now'),
                  icon: Icon(Icons.close_rounded, color: p.textSecondary),
                  onPressed: backup.dismissNudge,
                ),
              ],
            ),
            Padding(
              padding: const EdgeInsetsDirectional.only(end: AppSpacing.md),
              child: Text(
                tr('{0} live only on this phone. Save one backup file to Drive or Files, and a new phone gets them all back.', [plural(workouts, 'workout')]),
                style: TextStyle(color: p.textSecondary),
              ),
            ),
            const SizedBox(height: AppSpacing.md),
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: GlassButton(
                label: tr('Back up'),
                icon: Icons.save_alt_rounded,
                onPressed: () => openBackupScreen(context),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
