import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../config/app_info.dart';
import '../state/history_store.dart';
import '../theme/app_palette.dart';
import '../theme/app_theme.dart';
import '../widgets/barbell.dart';
import '../widgets/buttons.dart';
import '../widgets/glass.dart';
import 'backup_screen.dart' show kRestorePrompt, openBackupScreen;
import 'import/workout_import_screen.dart' show kImportPrompt, openWorkoutImport;
import 'onboarding/onboarding_frame.dart';
import '../l10n/l10n.dart';

/// Screen 1: first-run landing. No account: "Start training" opens three
/// questions and a plan (`screens/onboarding/`), and Skip on any of them
/// goes straight to the app. "Coming from Strong or Hevy?" opens the import
/// first, and "Restore from a backup" the backup screen (P7): a restore
/// finishes onboarding, so the app opens on the tabs after it. Back from an
/// import, a line above "Start training" says what came in and what is
/// next.
class WelcomeScreen extends StatelessWidget {
  const WelcomeScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final t = Theme.of(context).textTheme;
    // Counted from History, so an Undo in the import takes it back.
    final imported = context.select<HistoryStore, int>(
        (h) => h.sessions.where((s) => s.isImported && !s.isDeleted).length);
    return GlassScaffold(
      body: LayoutBuilder(
        builder: (context, c) => SingleChildScrollView(
          padding: const EdgeInsets.all(AppSpacing.xl),
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: c.maxHeight - AppSpacing.xl * 2),
            child: IntrinsicHeight(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Spacer(),
                  const BarbellHero(height: 96),
                  const SizedBox(height: AppSpacing.xl),
                  Text(AppInfo.name,
                      style: AppType.title(64, color: p.textPrimary)
                          .copyWith(height: 0.92)),
                  const SizedBox(height: AppSpacing.md),
                  Text(
                    tr('Plan routines, log every set in a tap, and see your strength climb.'),
                    style: t.bodyLarge?.copyWith(color: p.textSecondary),
                  ),
                  const SizedBox(height: AppSpacing.xxl),
                  GlassPanel(
                    child: Column(
                      children: [
                        _Feature(PlateColors.red, tr('Build routines'),
                            tr('Set target sets, reps and weight for every exercise.')),
                        SizedBox(height: AppSpacing.lg),
                        _Feature(PlateColors.blue, tr('Log fast'),
                            tr('Sets are pre-filled, and a rest timer runs between them.')),
                        SizedBox(height: AppSpacing.lg),
                        _Feature(PlateColors.yellow, tr('See progress'),
                            tr('Weight lifted, personal records and estimated one-rep max.')),
                      ],
                    ),
                  ),
                  const Spacer(),
                  const SizedBox(height: AppSpacing.xl),
                  if (imported > 0) ...[
                    Semantics(
                      liveRegion: true,
                      child: Text(
                        tr('{0} imported. Next: a few questions to set up the app.', [plural(imported, 'workout')]),
                        textAlign: TextAlign.center,
                        style: t.bodyMedium?.copyWith(color: p.accentText, fontWeight: FontWeight.w600),
                      ),
                    ),
                    const SizedBox(height: AppSpacing.md),
                  ],
                  PrimaryButton(
                    label: tr('Start training'),
                    // The questions open over this screen; once they are
                    // done, AppGate swaps it for the tabs.
                    onPressed: () => startOnboarding(context),
                  ),
                  const SizedBox(height: AppSpacing.md),
                  Text(
                    tr('No account needed. Your workouts stay on this phone.'),
                    textAlign: TextAlign.center,
                    style: t.bodyMedium?.copyWith(color: p.textSecondary),
                  ),
                  // Switching from another app: bring the history first.
                  TextButton(
                    onPressed: () => openWorkoutImport(context),
                    child: Text(tr(kImportPrompt), textAlign: TextAlign.center),
                  ),
                  // A new phone, or the app installed again.
                  TextButton(
                    onPressed: () => openBackupScreen(context, restoreFirst: true),
                    child: Text(tr(kRestorePrompt), textAlign: TextAlign.center),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _Feature extends StatelessWidget {
  const _Feature(this.color, this.title, this.body);
  final Color color;
  final String title;
  final String body;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // A plate seen edge-on.
        Container(
          width: 8,
          height: 40,
          decoration: BoxDecoration(
            color: color,
            borderRadius: BorderRadius.circular(3),
          ),
        ),
        const SizedBox(width: AppSpacing.md),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title,
                  style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
              const SizedBox(height: 2),
              Text(body, style: TextStyle(color: p.textSecondary, fontSize: 14)),
            ],
          ),
        ),
      ],
    );
  }
}
