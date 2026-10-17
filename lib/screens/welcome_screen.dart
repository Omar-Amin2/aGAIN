import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../config/app_info.dart';
import '../state/account_controller.dart';
import '../state/history_store.dart';
import '../state/routine_store.dart';
import '../state/settings_controller.dart';
import '../state/training_profile.dart';
import '../theme/app_palette.dart';
import '../theme/app_theme.dart';
import '../utils/unit_default.dart';
import '../widgets/barbell.dart';
import '../widgets/buttons.dart';
import '../widgets/glass.dart';
import '../widgets/sync_widgets.dart';
import 'backup_screen.dart' show kRestorePrompt, openRestoreChoice;
import 'import/workout_import_screen.dart' show kImportPrompt, openWorkoutImport;
import 'onboarding/onboarding_frame.dart';
import '../l10n/l10n.dart';

/// Screen 1: first-run landing. No account needed: "Start training" opens
/// three questions and a plan (`screens/onboarding/`), and Skip on any of
/// them goes straight to the app. "Coming from Strong or Hevy?" opens the
/// import first, and "Restore from a backup" offers the account or a file
/// (P7, F146): a file's restore finishes onboarding, so the app opens on the
/// tabs after it, and so does signing in to an account whose workouts come
/// down. An empty account leaves Welcome as it was. Back from an import, a
/// line above "Start training" says what came in and what is next.
class WelcomeScreen extends StatefulWidget {
  const WelcomeScreen({super.key});

  @override
  State<WelcomeScreen> createState() => _WelcomeScreenState();
}

class _WelcomeScreenState extends State<WelcomeScreen> {
  bool _finishing = false;

  /// Welcome has seen the account signed out: a sign-in now is the lifter's
  /// own, from "Restore from a backup". One still signed in after "Erase
  /// all data" downloads the account again under Welcome (the erase dialog
  /// says so) and leaves Welcome as the erase's confirmation.
  bool _sawSignedOut = false;

  /// Past Welcome with the account's workouts: the phone's unit (settings
  /// don't sync), and Home asks the level ([TrainingProfile
  /// .completeOnboardingFromAccount]).
  Future<void> _finishFromAccount() async {
    if (_finishing) return;
    _finishing = true;
    final training = context.read<TrainingProfile>();
    final settings = context.read<SettingsController>();
    final locale = View.of(context).platformDispatcher.locale;
    if (!training.isOnboarded) await training.completeOnboardingFromAccount();
    // After: this screen is gone by now, and the platform's time zone can
    // take a moment.
    if (!settings.unitChosen) await settings.setUnit(await UnitDefault.device(locale: locale));
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final t = Theme.of(context).textTheme;
    // Counted from History, so an Undo in the import takes it back.
    final imported = context.select<HistoryStore, int>(
        (h) => h.sessions.where((s) => s.isImported && !s.isDeleted).length);
    final status = context.select<AccountController?, AccountStatus?>((a) => a?.status);
    final signedIn = status == AccountStatus.signedIn;
    if (status != null && status != AccountStatus.starting && !signedIn) _sawSignedOut = true;
    final sync = maybeSync(context);
    final hasData = context.select<RoutineStore, bool>((r) => r.routines.isNotEmpty) ||
        context.select<HistoryStore, bool>((h) => h.sessions.isNotEmpty);
    // The account's first download is done, and it brought workouts or
    // routines: they are this lifter's, so Welcome is behind them.
    final downloaded = signedIn && sync != null && sync.attachCount > 0 && !sync.firstSyncPending;
    if (downloaded && hasData && _sawSignedOut && !_finishing) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _finishFromAccount();
      });
    }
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
                  // Signed in from "Restore from a backup": where the download
                  // stands, so Start training doesn't race it (and make
                  // what the account then merges in twice).
                  Text(
                    signedIn && sync != null
                        ? syncStatusLine(sync)
                        : tr('No account needed. Your workouts stay on this phone.'),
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
                    onPressed: () => openRestoreChoice(context),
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
