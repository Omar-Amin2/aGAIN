import 'package:flutter/material.dart';

import '../../config/rest_limits.dart';
import '../../state/routine_item_draft.dart';
import '../../theme/app_palette.dart';
import '../../theme/app_theme.dart';
import '../../utils/units.dart';
import '../buttons.dart';
import '../common.dart';
import '../glass.dart';
import '../rest_plan_strip.dart';
import '../../l10n/l10n.dart';

/// The builder card's rest sheet, "Rest for Bench Press" (roadmap §3.8 in
/// a sheet, as hevy-reference H9 and H16 have the card's rest row open
/// one): the rest after each set (a stepper and the quick picks), then
/// the boxes for the rest after each set on its own and "→ Next"
/// ([RestPlanStrip]). Every change goes into [draft] at once, and the
/// boxes follow it: editing box 1 moves every box without a value of its
/// own.
///
/// Closing it puts the builder's list back where it was (review C6), as
/// the workout's sheet does.
Future<void> showRoutineRestSheet(
  BuildContext context,
  RoutineItemDraft draft, {
  required String exerciseName,
  required int? nextFallback,
}) async {
  final position = Scrollable.maybeOf(context)?.position;
  final offset = position != null && position.hasPixels ? position.pixels : null;
  await showGlassSheet<void>(
    context,
    builder: (_) => _RoutineRestSheet(draft: draft, exerciseName: exerciseName, nextFallback: nextFallback),
  );
  if (position == null || offset == null || !position.hasPixels || position.pixels == offset) return;
  position.jumpTo(offset.clamp(position.minScrollExtent, position.maxScrollExtent));
}

/// "Use app setting (Same as sets)", or with Settings' own value: what
/// "→ Next" goes back to.
String appNextLabel(int? nextFallback) =>
    tr('Use app setting ({0})', [nextFallback == null ? tr('Same as sets') : restText(nextFallback)]);

class _RoutineRestSheet extends StatelessWidget {
  const _RoutineRestSheet({required this.draft, required this.exerciseName, required this.nextFallback});

  final RoutineItemDraft draft;
  final String exerciseName;

  /// Settings' rest before the next exercise; null is "Same as sets".
  final int? nextFallback;

  Future<void> _edit(BuildContext context, RestSlot slot) async {
    final plan = draft.rest;
    final k = slot.set;
    // A way back only for a box with a value of its own.
    final String? reset = switch (k) {
      null when plan.nextSeconds != null => appNextLabel(nextFallback),
      final int set when set >= 2 && plan.overrideFor(set) != null =>
        tr('Same as set 1 ({0})', [restText(plan.defaultSeconds)]),
      _ => null,
    };
    final pick = await showRestPicker(
      context,
      title: switch (k) {
        null => tr('Rest before the next exercise'),
        1 => tr('Rest after each set'),
        _ => tr('Rest after set {0}', [k]),
      },
      subtitle: switch (k) {
        null => tr('After the last set of {0}, and any extra sets.', [exerciseName]),
        1 => tr('Sets without a rest of their own take this one.'),
        _ => tr('Only after set {0} of {1}.', [k, exerciseName]),
      },
      seconds: RestPlanStrip.valueOf(slot, plan, nextFallback: nextFallback),
      resetLabel: reset,
    );
    if (pick == null) return;
    switch (k) {
      case null:
        draft.setNextRest(pick.seconds);
      case 1:
        if (pick.seconds case final s?) draft.setDefaultRest(s);
      default:
        draft.setSetRest(k, pick.seconds);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    Widget heading(String text) => Padding(
          padding: const EdgeInsets.only(bottom: AppSpacing.sm),
          child: Text(text, style: const TextStyle(fontWeight: FontWeight.w600)),
        );
    // Rebuilt on every change, so the boxes follow the stepper and the
    // number of sets.
    return ListenableBuilder(
      listenable: draft,
      builder: (context, _) {
        final plan = draft.rest;
        return SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(tr('Rest for {0}', [exerciseName]), style: Theme.of(context).textTheme.titleLarge),
              const SizedBox(height: 4),
              Text(tr('Starts by itself after each set you log.'), style: context.secondaryText),
              const SizedBox(height: AppSpacing.lg),
              heading(tr('Every set')),
              Center(
                child: RestStepper(
                  seconds: plan.defaultSeconds,
                  size: 40,
                  allowOff: true,
                  subject: exerciseName,
                  onChanged: draft.setDefaultRest,
                ),
              ),
              const SizedBox(height: AppSpacing.sm),
              RestPresetChips(selected: plan.defaultSeconds, onPick: draft.setDefaultRest),
              const SizedBox(height: AppSpacing.lg),
              heading(tr('After each set')),
              RestPlanStrip(
                plan: plan,
                sets: draft.sets,
                nextFallback: nextFallback,
                onTap: (slot) => _edit(context, slot),
              ),
              const SizedBox(height: AppSpacing.md),
              Text(
                tr('Set 1 sets the rest for every set. Tap another set to change only that one.'),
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

/// The routine's own rest, under the list (roadmap §3.8, fixing the
/// builder's old toggle above it):
///
/// - with rest controls (Intermediate and Advanced), "Rest for new
///   exercises 1:30 [stepper]" and "Apply to all", which sets the rest
///   after each set of every exercise after asking, and keeps every
///   per-set value;
/// - without (Beginners), "Rest between sets", which sets the rest after
///   each set of every exercise resting the routine's time as it moves.
///   The [ownRest] exercises with a time of their own (a starter program's
///   1:00 on the crunch) keep it, and it never touches a per-set value.
///
/// [bigLiftSeconds] is Settings' rest for big lifts while new exercises
/// still follow Settings and it differs from [seconds] (new big lifts
/// then rest that); null otherwise.
class RoutineRestPanel extends StatelessWidget {
  const RoutineRestPanel({
    super.key,
    required this.seconds,
    required this.beginner,
    required this.exercises,
    required this.onChanged,
    this.ownRest = 0,
    this.onApplyAll,
    this.bigLiftSeconds,
  });

  final int seconds;
  final bool beginner;

  /// Exercises in the routine (Apply to all's count).
  final int exercises;

  /// A Beginner's exercises that keep a rest of their own when
  /// "Rest between sets" moves.
  final int ownRest;
  final ValueChanged<int> onChanged;

  /// Intermediate and Advanced only.
  final VoidCallback? onApplyAll;
  final int? bigLiftSeconds;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final big = bigLiftSeconds;
    final title = Text(beginner ? tr('Rest between sets') : tr('Rest for new exercises'),
        style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 15));
    final detail = big != null
        ? tr('Big lifts get {0}, from Settings.', [formatDuration(big)])
        : !beginner
            ? null
            : switch (ownRest) {
                0 => tr('After each set of every exercise in this routine.'),
                1 => tr('After each set. 1 exercise keeps its own rest.'),
                final n => tr('After each set. {0} exercises keep their own rest.', [n]),
              };
    final stepper = RestStepper(
      seconds: seconds,
      subject: beginner ? tr('this routine') : tr('new exercises'),
      onChanged: onChanged,
    );
    final label = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        title,
        if (detail != null) ...[
          const SizedBox(height: 2),
          Text(detail, style: TextStyle(color: p.textSecondary, fontSize: 12.5)),
        ],
      ],
    );
    final apply = onApplyAll == null
        ? null
        : TextButton(
            onPressed: exercises > 0 ? onApplyAll : null,
            child: Text(tr('Apply to all')),
          );
    return GlassPanel(
      radius: AppRadii.md,
      padding: const EdgeInsetsDirectional.fromSTEB(
          AppSpacing.cardInset, AppSpacing.sm, AppSpacing.sm, AppSpacing.sm),
      child: isLargeText(context)
          // At large text the label takes the line, and the controls wrap
          // under it.
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                label,
                Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [stepper, ?apply],
                ),
              ],
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(children: [Expanded(child: label), stepper]),
                if (apply != null) Align(alignment: AlignmentDirectional.centerEnd, child: apply),
              ],
            ),
    );
  }
}

/// The confirmation Apply to all asks for: "Apply 1:30 to 5 exercises?"
/// (roadmap §3.8).
String applyAllTitle(int seconds, int exercises) => seconds <= RestLimits.off
    ? tr('Turn rest off for {0}?', [plural(exercises, 'exercise')])
    : tr('Apply {0} to {1}?', [formatDuration(seconds), plural(exercises, 'exercise')]);

/// Where an existing routine's own rest starts ([RoutineRestPanel]): the
/// rest after each set most of [rests] (its exercises, in order) share.
/// On a tie, [settingsDefault] if it is one of them, otherwise the first
/// exercise's of them (design/rest.md §5.2). Null for no exercises.
int? routineRestOf(List<int> rests, {required int settingsDefault}) {
  if (rests.isEmpty) return null;
  final counts = <int, int>{};
  for (final r in rests) {
    counts[r] = (counts[r] ?? 0) + 1;
  }
  final most = counts.values.reduce((a, b) => a > b ? a : b);
  final tied = {for (final e in counts.entries) if (e.value == most) e.key};
  if (tied.contains(settingsDefault)) return settingsDefault;
  return rests.firstWhere(tied.contains);
}
