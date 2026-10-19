import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../models/exercise.dart';
import '../../models/experience_level.dart';
import '../../services/progression_service.dart';
import '../../state/pro_controller.dart';
import '../../state/routine_item_draft.dart';
import '../../state/training_profile.dart';
import '../../theme/app_palette.dart';
import '../../theme/app_theme.dart';
import '../../utils/units.dart';
import '../buttons.dart';
import '../common.dart';
import '../../l10n/l10n.dart';

/// What the builder calls an item's rule (levels doc §9.4's picker): Auto
/// is no rule of its own, the lifter's level's when it runs.
String progressionRuleName(ProgressionRule? rule) => switch (rule) {
      null => tr('Auto'),
      ProgressionRule.linear => tr('Linear'),
      ProgressionRule.doubleProgression => tr('Rep range'),
      ProgressionRule.rpe => tr('RPE'),
      ProgressionRule.topSet => tr('Top set'),
      ProgressionRule.none => tr('Off'),
    };

/// What [rule] does, in a sentence.
String progressionRuleDetail(ProgressionRule rule) => switch (rule) {
      ProgressionRule.linear => tr('Adds weight each workout you get every rep.'),
      ProgressionRule.doubleProgression => tr('Adds reps up to the top of the range, then weight.'),
      ProgressionRule.rpe => tr('Moves the weight by how hard your hardest set felt.'),
      ProgressionRule.topSet => tr('Your first set is a heavy top set, moved by how hard it felt; the sets after it are back-off sets, a little lighter.'),
      ProgressionRule.none => tr('No suggestions for this exercise.'),
    };

/// The rule and the target RPE on one line: "RPE @ 8", "Auto".
String progressionSummary(ProgressionRule? rule, double? targetRpe) =>
    targetRpe == null ? progressionRuleName(rule) : '${progressionRuleName(rule)} @ ${formatNumber(targetRpe)}';

/// [progressionSummary] for a screen reader: "RPE, target RPE 8".
String spokenProgression(ProgressionRule? rule, double? targetRpe) => targetRpe == null
    ? progressionRuleName(rule)
    : tr('{0}, target RPE {1}', [progressionRuleName(rule), formatNumber(targetRpe)]);

/// The rule [draft] follows with no rule of its own, at the lifter's level
/// now (`ProgressionService.resolveRule`, §4.4).
ProgressionRule autoRuleOf(RoutineItemDraft draft, Exercise exercise, TrainingProfile training) =>
    ProgressionService.resolveRule(
      item: draft.target.copyWith(progression: () => null),
      exercise: exercise,
      level: training.effectiveLevel,
      suggestOwnRoutines: training.suggestOwnRoutines,
    );

/// Whether [draft]'s rule moves it differently from Auto: what a card that
/// can't change it (no `builderAdvanced`) still shows, read-only.
bool hasOwnRule(RoutineItemDraft draft, Exercise exercise, TrainingProfile training) {
  final rule = draft.rule;
  return rule != null && rule != autoRuleOf(draft, exercise, training);
}

/// The target RPEs the sheet offers: 5 to 10 in half steps.
const targetRpeChoices = [5.0, 5.5, 6.0, 6.5, 7.0, 7.5, 8.0, 8.5, 9.0, 9.5, 10.0];

/// The builder card's Progression sheet (roadmap §4.3's `builderAdvanced`,
/// levels doc §9.4): how [exercise]'s targets move, Auto (the lifter's
/// level's rule), Linear, Rep range, RPE, Top set or Off, and its target
/// RPE, none or 5 to 10 in half steps. Every change goes into [draft] at
/// once, as the rest sheet's do.
///
/// Top set is Pro's (roadmap §5.1, periodized blocks), and the builder never
/// shows Pro (§5.3): it is offered, with no word of Pro, to a lifter who can
/// use Pro's features (`ProController.earlyAccessUsable`: everyone until
/// Pro is on sale, then Pro), and kept on an item saved with it, whoever
/// opens it (when Pro ends it carries on as it was; switched off, it isn't
/// offered back).
Future<void> showProgressionSheet(BuildContext context, RoutineItemDraft draft, {required Exercise exercise}) =>
    showGlassSheet<void>(
      context,
      builder: (_) => _ProgressionSheet(draft: draft, exercise: exercise),
    );

class _ProgressionSheet extends StatelessWidget {
  const _ProgressionSheet({required this.draft, required this.exercise});
  final RoutineItemDraft draft;
  final Exercise exercise;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final training = context.watch<TrainingProfile>();
    // The RPE and Top set rules are Pro (owner, 19 Oct, the money plan):
    // offered with Pro, or free until it goes on sale, and kept by an item
    // that already has one. No word of Pro here (roadmap §5.3); the Pro
    // screen lists them. Rep range stays free: it's a Beginner's
    // default for anything but a barbell.
    final proRules = context.select<ProController, bool>((c) => c.earlyAccessUsable);
    final topSet = proRules || draft.base.progression == ProgressionRule.topSet;
    final rpeRule = proRules || draft.base.progression == ProgressionRule.rpe;
    return ListenableBuilder(
      listenable: draft,
      builder: (context, _) {
        final auto = autoRuleOf(draft, exercise, training);
        final autoDetail = auto == ProgressionRule.none
            ? tr('Your level\'s choice: no suggestions on routines you make.')
            : tr('Your level\'s choice: {0}. {1}', [progressionRuleName(auto), progressionRuleDetail(auto)]);
        Widget option(ProgressionRule? rule, String detail) => _RuleOption(
              title: progressionRuleName(rule),
              detail: detail,
              checked: draft.rule == rule,
              onTap: () => draft.setRule(rule),
            );
        final rpe = draft.targetRpe;
        return SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(tr('Progression'), style: Theme.of(context).textTheme.titleLarge),
              const SizedBox(height: 2),
              Text(exercise.displayName, style: context.secondaryText),
              const SizedBox(height: AppSpacing.md),
              option(null, autoDetail),
              for (final rule in [
                ProgressionRule.linear,
                ProgressionRule.doubleProgression,
                if (rpeRule) ProgressionRule.rpe,
                if (topSet) ProgressionRule.topSet,
                ProgressionRule.none,
              ])
                option(rule, progressionRuleDetail(rule)),
              const SizedBox(height: AppSpacing.lg),
              Semantics(
                header: true,
                child: Text(tr('Target RPE'), style: TextStyle(fontWeight: FontWeight.w600)),
              ),
              const SizedBox(height: AppSpacing.sm),
              Wrap(
                spacing: AppSpacing.sm,
                runSpacing: AppSpacing.xs,
                children: [
                  for (final v in [null, ...targetRpeChoices])
                    Semantics(
                      label: v == null ? tr('No target RPE') : tr('Target RPE {0}', [formatNumber(v)]),
                      excludeSemantics: true,
                      inMutuallyExclusiveGroup: true,
                      selected: rpe == v,
                      button: true,
                      onTap: () => draft.setTargetRpe(v),
                      child: GlassChip(
                        label: v == null ? tr('None') : formatNumber(v),
                        selected: rpe == v,
                        onTap: () => draft.setTargetRpe(v),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: AppSpacing.sm),
              Text(
                switch ((rpeRule, topSet)) {
                  (true, true) => tr('RPE aims for it, and so does Top set\'s first set (8 with none). Rep range adds weight only when your sets felt this hard or easier (9 with none).'),
                  (true, false) => tr('RPE aims for it (8 with none). Rep range adds weight only when your sets felt this hard or easier (9 with none).'),
                  (false, true) => tr('Top set\'s first set aims for it (8 with none). Rep range adds weight only when your sets felt this hard or easier (9 with none).'),
                  (false, false) => tr('Rep range adds weight only when your sets felt this hard or easier (9 with none).'),
                },
                style: TextStyle(color: p.textSecondary, fontSize: 13),
              ),
              const SizedBox(height: AppSpacing.lg),
              PrimaryButton(label: tr('Done'), onPressed: () => Navigator.pop(context)),
            ],
          ),
        );
      },
    );
  }
}

/// One rule, a radio row (one rule per exercise), 56 dp or more.
class _RuleOption extends StatelessWidget {
  const _RuleOption({required this.title, required this.detail, required this.checked, required this.onTap});
  final String title;
  final String detail;
  final bool checked;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Semantics(
      inMutuallyExclusiveGroup: true,
      checked: checked,
      button: true,
      label: '$title. $detail',
      onTap: onTap,
      excludeSemantics: true,
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          borderRadius: BorderRadius.circular(AppRadii.sm),
          onTap: onTap,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 56),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: AppSpacing.sm),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(title,
                            style: TextStyle(fontSize: 16, fontWeight: checked ? FontWeight.w700 : FontWeight.w500)),
                        const SizedBox(height: 2),
                        Text(detail, style: TextStyle(color: p.textSecondary, fontSize: 13)),
                      ],
                    ),
                  ),
                  if (checked) Icon(Icons.check_rounded, color: p.selectionEdge),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// What a card's read-only rule opens without `builderAdvanced` (a
/// Beginner's default; roadmap §4.1 rule 3, §4.11 "Beginner opens a routine
/// with … an RPE rule": read-only, saved unchanged): what the rule does,
/// that saving keeps it, and "Change in Training settings". True when the
/// lifter chose the link (the caller opens Training settings on Advanced
/// targets); null when dismissed.
Future<bool?> showHiddenRuleSheet(
  BuildContext context, {
  required String exerciseName,
  required ProgressionRule rule,
  required double? targetRpe,
}) {
  return showGlassSheet<bool>(
    context,
    builder: (ctx) {
      final p = ctx.palette;
      final uses = rule == ProgressionRule.rpe || rule == ProgressionRule.topSet;
      return SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(tr('Progression'), style: Theme.of(ctx).textTheme.titleLarge),
            const SizedBox(height: 2),
            Text(exerciseName, style: ctx.secondaryText),
            const SizedBox(height: AppSpacing.md),
            Text(
              '${progressionRuleName(rule)}: ${progressionRuleDetail(rule)}'
              '${uses && targetRpe != null ? tr(' It aims for RPE {0}.', [formatNumber(targetRpe)]) : ''}',
              style: const TextStyle(fontSize: 15),
            ),
            const SizedBox(height: AppSpacing.sm),
            Text(tr('It stays as it is when you save.'), style: TextStyle(color: p.textSecondary, fontSize: 14)),
            const SizedBox(height: AppSpacing.sm),
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: Semantics(
                button: true,
                label: tr('Change progression rules in Training settings'),
                onTap: () => Navigator.pop(ctx, true),
                excludeSemantics: true,
                child: TextButton(
                  onPressed: () => Navigator.pop(ctx, true),
                  child: Text(tr('Change in Training settings')),
                ),
              ),
            ),
          ],
        ),
      );
    },
  );
}
