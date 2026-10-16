import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../app_routes.dart';
import '../../models/experience_level.dart';
import '../../state/training_profile.dart';
import '../../theme/app_theme.dart';
import '../../widgets/adaptive.dart';
import '../../widgets/glass.dart';
import '../../l10n/l10n.dart';

/// Onboarding's pages: three questions, then the plan.
const kOnboardingSteps = 4;

/// The arguments of `'/onboarding/question'`: which question, and the
/// answers so far (keyed by `OnboardingKeys`).
Map<String, Object> onboardingQuestionArguments(int index, Map<String, Object> answers) => {
  'index': index,
  'answers': answers,
};

/// Welcome's "Start training": the first question, with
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

/// Skip: today's app (Intermediate), no program, past Welcome, on Home.
Future<void> skipOnboarding(BuildContext context) async {
  final nav = Navigator.of(context);
  await context.read<TrainingProfile>().completeOnboarding(level: ExperienceLevel.intermediate);
  nav.popUntil((r) => r.isFirst);
}

/// An onboarding page: back, the step's progress bar and Skip on top,
/// [children] scrolling below and [bottom] pinned under them.
class OnboardingFrame extends StatelessWidget {
  const OnboardingFrame({super.key, required this.step, required this.children, this.bottom});

  /// 0 for question 1; [kOnboardingSteps] − 1 for the plan.
  final int step;
  final List<Widget> children;
  final Widget? bottom;

  /// The column on a tablet: wide enough for the equipment grid's three
  /// columns, narrow enough to read.
  static const maxWidth = 720.0;

  @override
  Widget build(BuildContext context) {
    final label = tr('Step {0} of {1}', [step + 1, kOnboardingSteps]);
    return GlassScaffold(
      maxWidth: maxWidth,
      appBar: AppBar(
        title: Text(label),
        actions: [
          Padding(
            padding: const EdgeInsetsDirectional.only(end: AppSpacing.sm),
            child: AdaptiveTextButton(label: tr('Skip'), onPressed: () => skipOnboarding(context)),
          ),
        ],
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(4),
          child: LinearProgressIndicator(
            value: (step + 1) / kOnboardingSteps,
            semanticsLabel: label,
          ),
        ),
      ),
      // A short page: built whole, so every answer and button is there for
      // a screen reader from the start.
      body: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(
          AppSpacing.gutter,
          AppSpacing.lg,
          AppSpacing.gutter,
          AppSpacing.xxl,
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: children),
      ),
      bottom: bottom,
    );
  }
}
