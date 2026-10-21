import 'dart:ui' show PlatformDispatcher;

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../state/account_controller.dart';
import '../state/history_store.dart';
import '../state/routine_store.dart';
import '../state/settings_controller.dart';
import '../state/training_profile.dart';
import '../theme/app_palette.dart';
import '../theme/app_theme.dart';
import '../utils/unit_default.dart';
import '../widgets/app_wordmark.dart';
import '../widgets/buttons.dart';
import '../widgets/glass.dart';
import '../widgets/sync_widgets.dart';
import 'backup_screen.dart' show openRestoreChoice;
import 'import/workout_import_screen.dart' show openWorkoutImport;
import 'onboarding/onboarding_frame.dart';
import '../l10n/l10n.dart';

/// Screen 1: first-run landing. No account needed: "Get started" opens
/// three questions and a plan (`screens/onboarding/`), and Skip on any of
/// them goes straight to the app. "Coming from Strong or Hevy?" opens the
/// import first, and "Restore from a backup" offers the account or a file
/// (P7, F146): a file's restore finishes onboarding, so the app opens on the
/// tabs after it, and so does signing in to an account whose workouts come
/// down. An empty account leaves Welcome as it was. Back from an import, a
/// line above "Get started" says what came in and what is next.
///
/// The other language is a link at the top (F225): the questions, and the
/// names the plan's routines are saved under, come in the language of that
/// moment, and Settings › Appearance is past them.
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
    // The two ways in, and what stands above them: pinned under the
    // points whenever the screen is tall enough, so they are never below a
    // scroll; on a short screen at large text, at the end of it.
    final ways = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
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
        // Signed in: where the download stands, so Get started doesn't
        // race it (and make what the account then merges in twice).
        if (signedIn && sync != null) ...[
          Text(syncStatusLine(sync), textAlign: TextAlign.center, style: t.bodyMedium?.copyWith(color: p.textSecondary)),
          const SizedBox(height: AppSpacing.md),
        ],
        PrimaryButton(
          label: tr(kGetStartedLabel),
          // The questions open over this screen; once they are done,
          // AppGate swaps it for the tabs.
          onPressed: () => startOnboarding(context),
        ),
        const SizedBox(height: AppSpacing.sm),
        // As plain to find as Get started (owner, 21 Oct: with an account
        // the app treated him as new).
        GlassButton(
          label: tr(kHaveAccountLabel),
          expand: true,
          height: 54,
          // Its sheet offers the account or a backup file (P7, F146).
          onPressed: () => openRestoreChoice(context),
        ),
        // Switching from another app: bring the history first.
        TextButton(
          onPressed: () => openWorkoutImport(context),
          child: Text(tr(kWelcomeImportLabel), textAlign: TextAlign.center),
        ),
      ],
    );
    final pin = MediaQuery.sizeOf(context).height >= _pinFrom;
    return GlassScaffold(
      body: LayoutBuilder(builder: (context, c) {
        return SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(AppSpacing.xl, AppSpacing.md, AppSpacing.xl, AppSpacing.md),
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: c.maxHeight - AppSpacing.md * 2),
            child: IntrinsicHeight(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Align(alignment: AlignmentDirectional.centerEnd, child: _LanguageLink()),
                  const Spacer(),
                  // The icon's wordmark, coming in once (owner, 20 Oct: "some
                  // cool animation when the app first opens"): over while the
                  // lifter reads, and nothing waits on it. Smaller only where
                  // it wouldn't fit (large text on a small phone).
                  const Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: AppWordmark(size: 64, height: 0.92, animate: true),
                    ),
                  ),
                  const SizedBox(height: AppSpacing.sm),
                  Text(
                    tr('Lift. Log it. Come back stronger.'),
                    style: t.titleMedium?.copyWith(color: p.textSecondary),
                  ),
                  const SizedBox(height: AppSpacing.lg),
                  // What the app is good at, one line each, no box (owner,
                  // 21 Oct: one calm screen).
                  _Point(PlateColors.red, tr("Every set in one tap, last time's numbers ready")),
                  _Point(PlateColors.blue, tr('A rest timer on your lock screen')),
                  _Point(PlateColors.yellow, tr('See every lift get stronger')),
                  _Point(PlateColors.green, tr('Free, no ads, works offline')),
                  const Spacer(),
                  if (!pin) ...[const SizedBox(height: AppSpacing.xl), ways],
                ],
              ),
            ),
          ),
        );
      }),
      bottom: pin
          ? Padding(padding: const EdgeInsets.fromLTRB(AppSpacing.xl, 0, AppSpacing.xl, AppSpacing.md), child: ways)
          : null,
    );
  }
}

/// Welcome's main button.
const kGetStartedLabel = 'Get started';

/// Welcome's link to the Strong / Hevy import.
const kWelcomeImportLabel = 'Coming from Strong or Hevy? Bring your history';

/// Welcome's way back in for a lifter with an account.
const kHaveAccountLabel = 'I already have an account';

/// The screen height from which the ways in are pinned under the points
/// (a small phone is 667).
const _pinFrom = 600.0;

/// "العربية" in English, "English" in Arabic: the other language, in its
/// own words so it can be found from either. Settings › Appearance has
/// the same switch.
class _LanguageLink extends StatelessWidget {
  const _LanguageLink();

  @override
  Widget build(BuildContext context) {
    final toArabic = !L10n.isArabic;
    return TextButton.icon(
      icon: const Icon(Icons.language_rounded),
      // Read out in Arabic on an English phone too (the span's locale).
      label: Text.rich(TextSpan(
          text: toArabic ? 'العربية' : 'English', locale: toArabic ? const Locale('ar') : const Locale('en'))),
      onPressed: () {
        // Back to the phone's own language is "System", so a lifter who
        // tries the other one and comes back still follows the phone.
        final phoneArabic = PlatformDispatcher.instance.locale.languageCode == 'ar';
        context.read<SettingsController>().setLanguage(toArabic == phoneArabic
            ? AppLanguage.system
            : toArabic
                ? AppLanguage.arabic
                : AppLanguage.english);
      },
    );
  }
}

class _Point extends StatelessWidget {
  const _Point(this.color, this.text);
  final Color color;
  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        children: [
          // A plate seen edge-on.
          Container(
            width: 6,
            height: 24,
            decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(2)),
          ),
          const SizedBox(width: AppSpacing.md),
          Expanded(child: Text(text, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w500))),
        ],
      ),
    );
  }
}
