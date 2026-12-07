import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../screens/nutrition_screen.dart' show openNutrition;
import '../screens/training_settings_screen.dart';
import '../services/backup/backup_service.dart';
import '../services/nudge_queue.dart';
import '../state/history_store.dart';
import '../state/nutrition_profile.dart';
import '../state/settings_controller.dart';
import '../state/sync_controller.dart';
import '../state/training_profile.dart';
import '../theme/app_palette.dart';
import '../theme/app_theme.dart';
import 'backup_nudge.dart';
import 'buttons.dart';
import 'glass.dart';
import 'pro_offer_cards.dart';
import '../l10n/l10n.dart';

/// Home's one nudge card (P3's caps, [NudgeQueue]): of the cards that apply
/// now, in priority order, the one the queue allows today.
///
/// 1. "Pick your level" ([Nudge.levelPick], [LevelPickCard]) for an
///    install from before levels, put on Intermediate without being asked.
///    It is one tap to answer, so it goes first.
/// 2. "Back up your workouts" ([Nudge.backup], [BackupNudgeCard]).
/// 3. "Nutrition targets" ([Nudge.nutrition], [NutritionNudgeCard]) after
///    the first workout, when onboarding didn't offer them.
///
/// 4. Pro's one-time sheet after the 3rd workout ([ProMilestoneCard]),
///    within its own caps (`ProOffers`).
///
/// The card shown is recorded as the day's one nudge after its first frame.
/// Nothing shows otherwise.
class HomeNudges extends StatelessWidget {
  const HomeNudges({super.key});

  @override
  Widget build(BuildContext context) {
    final backup = context.read<BackupService>();
    final nudges = context.read<SettingsController>().nudges;
    final workouts = context.select<HistoryStore, int>((h) => h.sessions.length);
    final levelPick = context.select<TrainingProfile, bool>((t) => t.legacyIntroPending);
    // The account's backup, when it works: its last sync. Off, signed out,
    // waiting on the merge-or-erase choice or backing up another phone, it
    // backs nothing up here (and lastSyncedAt outlives a sign-out).
    final cloudAt = context.select<SyncController?, DateTime?>((s) => s == null ||
            const {BackupStatus.off, BackupStatus.needsSignIn, BackupStatus.needsChoice, BackupStatus.otherPhone}
                .contains(s.status)
        ? null
        : s.lastSyncedAt);
    final nutrition = context.select<NutritionProfile, bool>((n) => !n.offered && !n.isSetUp);
    return ListenableBuilder(
      listenable: Listenable.merge([backup.lastBackupAt, backup.fileCoveredAt, backup.nudgeDismissedAt]),
      builder: (context, _) {
        final candidates = [
          if (levelPick) Nudge.levelPick,
          if (backup.shouldNudge(workouts: workouts, cloudBackedUpAt: cloudAt)) Nudge.backup,
          if (nutrition && workouts >= 1) Nudge.nutrition,
        ];
        final shown = nudges.pick(NudgeScreen.home, candidates).firstOrNull;
        // Pro's one-time sheet after the 3rd workout, when none of these
        // shows (it shares their one a day: ProOffers).
        if (shown == null) {
          return ProMilestoneCard.applies(context, workouts: workouts)
              ? ProMilestoneCard(workouts: workouts)
              : const SizedBox.shrink();
        }
        return _RecordShown(
          key: ValueKey(shown),
          nudge: shown,
          child: switch (shown) {
            Nudge.levelPick => const LevelPickCard(),
            Nudge.nutrition => const NutritionNudgeCard(),
            _ => BackupNudgeCard(workouts: workouts),
          },
        );
      },
    );
  }
}

/// Records [nudge] as shown on Home once, after its first frame.
class _RecordShown extends StatefulWidget {
  const _RecordShown({super.key, required this.nudge, required this.child});

  final Nudge nudge;
  final Widget child;

  @override
  State<_RecordShown> createState() => _RecordShownState();
}

class _RecordShownState extends State<_RecordShown> {
  @override
  void initState() {
    super.initState();
    final nudges = context.read<SettingsController>().nudges;
    final nudge = widget.nudge;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      nudges.recordShown(NudgeScreen.home, nudge).catchError(
          (Object e) => debugPrint("Couldn't record the ${nudge.name} nudge: $e"));
    });
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// "Pick your level": the one-time card for an install from before levels.
/// It moved to Intermediate, today's app, on its own (`TrainingProfile
/// .migrateLegacy`), so this asks once. "Choose" opens Training settings;
/// × keeps Intermediate. Either answers it for good, and so does picking a
/// level anywhere else.
class LevelPickCard extends StatelessWidget {
  const LevelPickCard({super.key});

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final training = context.read<TrainingProfile>();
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
                Icon(Icons.tune_rounded, color: p.accentText),
                const SizedBox(width: AppSpacing.sm),
                Expanded(
                  child: Text(tr('Pick your level'),
                      style: TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
                ),
                IconButton(
                  tooltip: tr('Keep Intermediate'),
                  icon: Icon(Icons.close_rounded, color: p.textSecondary),
                  onPressed: training.dismissLegacyIntro,
                ),
              ],
            ),
            Padding(
              padding: const EdgeInsetsDirectional.only(end: AppSpacing.md),
              child: Text(
                tr('You\'re on Intermediate: the app works as it always has. New to lifting? Beginner keeps '
                   'each screen simple and starts you on a plan. Your programs and history don\'t change.'),
                style: TextStyle(color: p.textSecondary),
              ),
            ),
            const SizedBox(height: AppSpacing.md),
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: GlassButton(
                label: tr('Customize workout settings'),
                icon: Icons.tune_rounded,
                // Opened first: answering removes this card (and its
                // context) from Home.
                onPressed: () {
                  unawaited(openTrainingSettings(context));
                  unawaited(training.dismissLegacyIntro());
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// "Nutrition targets": the one-time card for a lifter onboarding went
/// straight past (its Start opens the workout, roadmap §4.5), after their
/// first workout. "Set up" opens the targets; × is "Not now". Either
/// answers it for good, as onboarding's Skip would have
/// ([NutritionProfile.offered]); Measures and Settings keep their card.
class NutritionNudgeCard extends StatelessWidget {
  const NutritionNudgeCard({super.key});

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final nutrition = context.read<NutritionProfile>();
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
                Icon(Icons.restaurant_rounded, color: p.accentText),
                const SizedBox(width: AppSpacing.sm),
                Expanded(
                  child: Text(tr('Nutrition targets'),
                      style: TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
                ),
                IconButton(
                  tooltip: tr('Not now'),
                  icon: Icon(Icons.close_rounded, color: p.textSecondary),
                  onPressed: nutrition.markOffered,
                ),
              ],
            ),
            Padding(
              padding: const EdgeInsetsDirectional.only(end: AppSpacing.md),
              child: Text(
                tr('Daily calories and macros from your measurements.'),
                style: TextStyle(color: p.textSecondary),
              ),
            ),
            const SizedBox(height: AppSpacing.md),
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: GlassButton(
                label: tr('Set up'),
                icon: Icons.restaurant_rounded,
                // Opened first: answering removes this card (and its
                // context) from Home.
                onPressed: () {
                  unawaited(openNutrition(context));
                  unawaited(nutrition.markOffered());
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}
