import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../app_routes.dart';
import '../../data/onboarding_questions.dart';
import '../../models/experience_level.dart';
import '../../state/settings_controller.dart';
import '../../state/training_profile.dart';
import '../../theme/app_palette.dart';
import '../../theme/app_theme.dart';
import '../../utils/unit_default.dart';
import '../training_settings_screen.dart' show openTrainingSettings;
import '../../widgets/adaptive.dart';
import '../../widgets/glass.dart';
import '../../state/account_controller.dart';
import '../../state/account_return.dart';
import '../../state/history_store.dart';
import '../../state/routine_store.dart';
import '../../widgets/sync_widgets.dart';
import 'plan_preview_page.dart' show kGoHomeLabel;
import 'welcome_back_screen.dart' show finishFromAccount, phoneCounts;
import '../../l10n/l10n.dart';

/// Onboarding's pages: three questions, then the plan.
const kOnboardingSteps = 4;

/// The arguments of `'/onboarding/question'`: which question, and the
/// answers so far (keyed by `OnboardingKeys`).
Map<String, Object> onboardingQuestionArguments(int index, Map<String, Object> answers) => {
  'index': index,
  'answers': answers,
};

/// Welcome's "Get started": the first question, with
/// `TrainingProfile.onboardingStarted` set so a lifter who quits halfway is
/// never taken for an install from before levels (roadmap §4.11). Also
/// what the gate does when the app reopens mid-way: onboarding starts
/// again at question 1.
void startOnboarding(BuildContext context) {
  unawaited(context.read<TrainingProfile>().markOnboardingStarted());
  Navigator.of(
    context,
  ).pushNamed(AppRoutes.onboardingQuestion, arguments: onboardingQuestionArguments(0, const {}));
}

/// "Change answers": back to a fresh question 1, every page after Welcome
/// gone (the Lab 2 restart).
void restartOnboarding(BuildContext context) {
  Navigator.of(context).pushNamedAndRemoveUntil(
    AppRoutes.onboardingQuestion,
    (r) => r.isFirst,
    arguments: onboardingQuestionArguments(0, const {}),
  );
}

/// Skip: past Welcome, on Home, keeping what was [answers]ed (keyed by
/// `OnboardingKeys`): the level, or Intermediate (today's app) when
/// question 1 wasn't, and the days and equipment when they were. No
/// program, no weekly goal, no prompt. The unit is the phone's default
/// (`UnitDefault`, as the plan page offers it) unless one was chosen. A
/// Skip before any answer says which level that is, and where to change it.
Future<void> skipOnboarding(BuildContext context, [Map<String, Object> answers = const {}]) async {
  final nav = Navigator.of(context);
  final messenger = ScaffoldMessenger.of(context);
  final screenReader = MediaQuery.accessibleNavigationOf(context);
  final settings = context.read<SettingsController>();
  final training = context.read<TrainingProfile>();
  final locale = View.of(context).platformDispatcher.locale;
  final answered = ExperienceLevel.fromName(answers[OnboardingKeys.level]);
  final level = answered ?? ExperienceLevel.intermediate;
  try {
    final days = answers[OnboardingKeys.days];
    if (days is int) {
      await training.setDaysPerWeek(days.clamp(TrainingProfile.minDaysPerWeek, TrainingProfile.maxDaysPerWeek));
    }
    final equipment = EquipmentAccess.fromName(answers[OnboardingKeys.equipment]);
    if (equipment != null) await training.setEquipment(equipment);
  } catch (e) {
    // Onboarding still ends; these can be set in Settings.
    debugPrint('Skip: answers not kept ($e)');
  }
  await training.completeOnboarding(level: level);
  nav.popUntil((r) => r.isFirst);
  if (!settings.unitChosen) {
    // Once Home is open: the time zone is a platform call.
    unawaited(UnitDefault.device(locale: locale).then((unit) async {
      if (!settings.unitChosen) await settings.setUnit(unit);
    }).catchError((Object e) => debugPrint('Skip: unit not set ($e)')));
  }
  if (answered != null) return;
  messenger
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(
      content: Text(tr('You\'re on {0}. Change features any time in Settings › Workout.', [level.label])),
      duration: const Duration(seconds: 8),
      // A snack bar with an action otherwise stays until it is swiped away,
      // over Start workout and a workout's Log; a screen reader keeps it.
      persist: screenReader,
      action: SnackBarAction(
        label: tr('Change'),
        onPressed: () {
          if (nav.mounted) openTrainingSettings(nav.context);
        },
      ),
    ));
}

/// An onboarding page: back, the step's progress bar and Skip on top,
/// [children] scrolling below and [bottom] pinned under them.
class OnboardingFrame extends StatelessWidget {
  const OnboardingFrame({
    super.key,
    required this.step,
    required this.children,
    this.bottom,
    this.onSkip,
    this.skipEnabled = true,
  });

  /// 0 for question 1; [kOnboardingSteps] − 1 for the plan.
  final int step;
  final List<Widget> children;
  final Widget? bottom;

  /// What Skip does; null is [skipOnboarding] with nothing answered. Each
  /// page passes its own, so Skip keeps its answers.
  final Future<void> Function()? onSkip;

  /// False while the page is busy (its plan installing): Skip waits.
  final bool skipEnabled;

  /// The column on a tablet: wide enough for the equipment grid's three
  /// columns, narrow enough to read.
  static const maxWidth = 720.0;

  @override
  Widget build(BuildContext context) {
    return GlassScaffold(
      maxWidth: maxWidth,
      appBar: AppBar(
        // A thin bar for where the lifter is (owner, 21 Oct: lighter than a
        // "Step 1 of 4" title); a screen reader still hears the step.
        title: OnboardingProgress(step: step),
        actions: [
          Padding(
            padding: const EdgeInsetsDirectional.only(end: AppSpacing.sm),
            child: AdaptiveTextButton(
              label: tr('Skip'),
              onPressed: skipEnabled ? () => (onSkip ?? () => skipOnboarding(context))() : null,
            ),
          ),
        ],
      ),
      // A short page: built whole, so every answer and button is there for
      // a screen reader from the start.
      body: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(
          AppSpacing.gutter,
          AppSpacing.sm,
          AppSpacing.gutter,
          AppSpacing.lg,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [const _WorkoutsBackBar(), ...children],
        ),
      ),
      bottom: bottom,
    );
  }
}

/// Onboarding's progress: one segment per page, those reached in plate
/// yellow, read out as "Step 2 of 4".
class OnboardingProgress extends StatelessWidget {
  const OnboardingProgress({super.key, required this.step});

  /// 0 for question 1.
  final int step;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Semantics(
      label: tr('Step {0} of {1}', [step + 1, kOnboardingSteps]),
      excludeSemantics: true,
      child: Row(
        children: [
          for (var i = 0; i < kOnboardingSteps; i++) ...[
            if (i > 0) const SizedBox(width: 4),
            Expanded(
              child: Container(
                height: 4,
                decoration: BoxDecoration(
                  color: i <= step ? PlateColors.yellow : p.controlBorder,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// Gone on without the account's download (Welcome back's Continue without
/// it), its workouts came down meanwhile: one bar on top of the page, to
/// Home with them, no plan installed.
class _WorkoutsBackBar extends StatelessWidget {
  const _WorkoutsBackBar();

  @override
  Widget build(BuildContext context) {
    final back = context.watch<AccountReturn>();
    final signedIn = context.select<AccountController?, bool>((a) => a?.status == AccountStatus.signedIn);
    if (!back.continuedWithout || !signedIn) return const SizedBox.shrink();
    final sync = maybeSync(context);
    context.watch<RoutineStore>();
    context.watch<HistoryStore>();
    final counts = phoneCounts(context);
    final down = sync != null && sync.attachCount > 0 && !sync.firstSyncPending && !sync.isSyncing;
    if (!down || !back.accountBrought(routines: counts.routines, workouts: counts.workouts)) {
      return const SizedBox.shrink();
    }
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.md),
      child: GlassPanel(
        child: Row(
          children: [
            Expanded(
              child: Semantics(
                liveRegion: true,
                child: Text(tr('Your workouts are back'), style: const TextStyle(fontWeight: FontWeight.w700)),
              ),
            ),
            AdaptiveTextButton(label: tr(kGoHomeLabel), onPressed: () => finishFromAccount(context)),
          ],
        ),
      ),
    );
  }
}
