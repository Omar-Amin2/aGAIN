import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../services/nutrition_calculator.dart';
import '../state/settings_controller.dart';
import '../theme/app_palette.dart';
import '../theme/app_theme.dart';
import '../theme/layout.dart';
import '../utils/units.dart';
import '../widgets/adaptive.dart';
import '../widgets/buttons.dart';
import '../widgets/common.dart';
import '../widgets/glass.dart';
import '../l10n/l10n.dart';
import 'nutrition_screen.dart' show NutritionTargetsSummary;

/// Shows the targets just saved over Nutrition targets' form, which stays
/// under it. True from Done (close both), null from Edit details or Back
/// (the form again, as it was filled in).
Future<bool?> showNutritionResults(
  BuildContext context, {
  required NutritionTargets targets,
  required NutritionInputs inputs,
  required bool customCalories,
  required bool customProtein,
}) => Navigator.of(context).push(
  MaterialPageRoute<bool>(
    builder: (_) => NutritionResultsScreen(
      targets: targets,
      inputs: inputs,
      customCalories: customCalories,
      customProtein: customProtein,
    ),
  ),
);

/// What Save on Nutrition targets leads to (owner, 18 Oct: after Save the
/// lifter was taken out and didn't know where their calories and macros
/// were): the calories, protein, carbs and fat, a few lines on how they
/// were worked out, Done, and Edit details. Done says where they are kept:
/// Home's card ([NutritionHomeCard]), Measures and Settings.
class NutritionResultsScreen extends StatelessWidget {
  const NutritionResultsScreen({
    super.key,
    required this.targets,
    required this.inputs,
    required this.customCalories,
    required this.customProtein,
  });

  final NutritionTargets targets;

  /// What [targets] were worked out from, for the lines on how.
  final NutritionInputs inputs;

  /// Whether the calories and the protein were set by hand ("Set my own").
  final bool customCalories;
  final bool customProtein;

  @override
  Widget build(BuildContext context) {
    final unit = context.select<SettingsController, WeightUnit>((s) => s.unit);
    return GlassScaffold(
      appBar: AppBar(title: Text(tr('Your daily targets'))),
      // Not a lazy list: Done and Edit details stay built below the fold.
      body: SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(
          AppSpacing.lg,
          AppSpacing.md,
          AppSpacing.lg,
          AppSpacing.xl + MediaQuery.paddingOf(context).bottom,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            GlassPanel(
              strong: true,
              child: NutritionTargetsSummary(targets: targets, goal: inputs.goal),
            ),
            SectionLabel(tr('How these were worked out')),
            GlassPanel(
              contentMaxWidth: kFormMaxWidth,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final line in howLines(
                    targets,
                    inputs,
                    unit: unit,
                    customCalories: customCalories,
                    customProtein: customProtein,
                  )) ...[Text(line), const SizedBox(height: AppSpacing.sm)],
                  Text(
                    tr(
                      'An estimate to start from, not medical advice. If your weight doesn\'t move as planned after 2–3 weeks, adjust by 100–200 kcal.',
                    ),
                    style: context.secondaryText,
                  ),
                ],
              ),
            ),
            const SizedBox(height: AppSpacing.md),
            Text(
              tr('You\'ll find them on Home, in Measures and in Settings.'),
              style: context.secondaryText,
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: AppSpacing.lg),
            PrimaryButton(label: tr('Done'), onPressed: () => Navigator.of(context).pop(true)),
            const SizedBox(height: AppSpacing.sm),
            Center(
              child: AdaptiveTextButton(label: tr('Edit details'), onPressed: () => Navigator.of(context).pop()),
            ),
          ],
        ),
      ),
    );
  }

  /// How [targets] came about: the energy burnt a day, what the goal does
  /// to it, the protein, then fat and carbs. Whole sentences each, never
  /// joined from parts (Arabic orders them differently).
  @visibleForTesting
  static List<String> howLines(
    NutritionTargets targets,
    NutritionInputs inputs, {
    required WeightUnit unit,
    required bool customCalories,
    required bool customProtein,
  }) {
    final maintenance = NumberFormat.decimalPattern().format(targets.maintenanceCalories);
    final calories = NumberFormat.decimalPattern().format(targets.calories);
    final reference = NutritionCalculator.referenceWeightKg(inputs.weightKg, inputs.heightCm);
    // Grams per kg, or per lb with lb: 1.8 g/kg is 0.8 g/lb.
    final perUnit = formatNumber(inputs.goal.proteinPerKg * unit.toKg(1));
    return [
      targets.usedBodyFat
          ? tr('From your lean mass and how active you are, you burn about {0} kcal a day.', [maintenance])
          : tr('From your age, height, weight and how active you are, you burn about {0} kcal a day.', [maintenance]),
      if (customCalories)
        tr('Your calories are the ones you set.')
      else if (targets.atMinimum)
        tr('{0} kcal is the lowest target to set without a professional\'s advice.', [calories])
      else
        switch (inputs.goal) {
          NutritionGoal.lose => tr('To lose fat, your target is 20% under that.'),
          NutritionGoal.maintain => tr('To maintain, your target is that.'),
          NutritionGoal.gain => tr('To build muscle, your target is 10% over that.'),
        },
      if (customProtein)
        tr('Protein is the amount you set.')
      else if (reference < inputs.weightKg)
        tr('Protein is {0} g for each {1} of a healthy weight for your height.', [perUnit, unit.label])
      else
        tr('Protein is {0} g for each {1} of your body weight.', [perUnit, unit.label]),
      tr('Fat is about a quarter of the calories, and carbs make up the rest.'),
    ];
  }
}
