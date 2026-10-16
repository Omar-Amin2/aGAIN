import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../models/rest_plan.dart';
import '../../state/active_session_controller.dart';
import '../../state/rest_timer_controller.dart';
import '../../theme/app_palette.dart';
import '../../theme/app_theme.dart';
import '../buttons.dart';
import '../common.dart';
import '../rest_plan_strip.dart';
import '../../l10n/l10n.dart';

/// The card's rest sheet, "Rest for Bench Press" (roadmap §3.9, H9): the
/// rest after each set (a stepper and the quick picks), then, for a
/// routine exercise, the rest after each set on its own ([RestPlanStrip],
/// the sets done off and the next one highlighted) and "→ Next". Every
/// change goes into this workout's rest plan at once (kept in
/// `rest.sessionPlan.<id>`, so it outlives the app being closed); the
/// finish offers to save it to the routine.
///
/// Closing it puts the list back where it was (review C6: Hevy makes the
/// lifter scroll back to the exercise after setting a timer), and moves the
/// rest under way when an edit changed the value it came from (a set of
/// this exercise logged it, and the sheet's "Every set" or box decides it):
/// once, as the sheet closes, with a snack saying so. Not for a rest that
/// was skipped, or started again, while the sheet was open (the lock
/// screen's buttons), nor for another exercise's.
Future<void> showSessionRestSheet(BuildContext context, SessionExercise item) async {
  final c = context.read<ActiveSessionController>();
  final rest = context.read<RestTimerController?>();
  final position = Scrollable.maybeOf(context)?.position;
  final offset = position != null && position.hasPixels ? position.pixels : null;
  final generation = rest?.generation;
  final decision = rest?.decision;
  final before = c.restNowFor(item, decision);
  await showGlassSheet<void>(
    context,
    builder: (_) => ChangeNotifierProvider.value(value: c, child: _RestSheet(item: item)),
  );
  final after = c.restNowFor(item, decision);
  if (rest != null &&
      after != null &&
      after != before &&
      rest.isActive &&
      rest.generation == generation &&
      identical(rest.subject, item)) {
    rest.retime(after, kept: true);
    if (context.mounted) {
      showSnack(
          context,
          after == 0
              ? tr('No rest now for {0}.', [item.exercise.displayName])
              : tr('This rest is now {0} too.', [restText(after)]));
    }
  }
  if (position == null || offset == null || !position.hasPixels || position.pixels == offset) return;
  position.jumpTo(offset.clamp(position.minScrollExtent, position.maxScrollExtent));
}

class _RestSheet extends StatelessWidget {
  const _RestSheet({required this.item});
  final SessionExercise item;

  /// What the picker's reset does for [slot], and what it says: back to
  /// the routine's value when this workout changed it, else no value of
  /// its own (set 1's, or Settings' for "→ Next"). Null when there is
  /// nothing to go back to.
  ///
  /// This workout's plan starts as a copy of the routine's, and an empty
  /// box follows set 1 or Settings (the resolver's rules 6 and 7), so
  /// "Same as set 1" and "Use app setting" write no value: the box follows
  /// later changes to "Every set" or Settings, and saved back to the
  /// routine it is a NULL there too. "As in Push" writes the routine's.
  static ({String label, int? write})? _reset(
    RestSlot slot,
    RestPlan plan,
    RestPlan? routine, {
    required int? nextFallback,
    required String routineName,
  }) {
    final k = slot.set;
    final def = plan.defaultSeconds;
    if (k == 1) {
      final was = routine?.defaultSeconds;
      if (was == null || was == def) return null;
      return (label: tr('As in {0} ({1})', [routineName, restText(was)]), write: was);
    }
    final own = k == null ? plan.nextSeconds : plan.overrideFor(k);
    final theirs = k == null ? routine?.nextSeconds : routine?.overrideFor(k);
    if (theirs != null && own != theirs) {
      return (label: tr('As in {0} ({1})', [routineName, restText(theirs)]), write: theirs);
    }
    if (own == null) return null;
    if (k == null) return (label: tr('Use app setting ({0})', [restText(nextFallback ?? def)]), write: null);
    return (label: tr('Same as set 1 ({0})', [restText(def)]), write: null);
  }

  Future<void> _edit(BuildContext context, ActiveSessionController c, RestSlot slot) async {
    final plan = item.rest;
    final routine = item.routineRest;
    final nextFallback = c.restSettings.beforeNextSeconds;
    final reset = _reset(slot, plan, routine, nextFallback: nextFallback, routineName: c.title);
    final k = slot.set;
    final pick = await showRestPicker(
      context,
      title: switch (k) {
        null => tr('Rest before the next exercise'),
        1 => tr('Rest after each set'),
        _ => tr('Rest after set {0}', [k]),
      },
      subtitle: switch (k) {
        null => tr('After the last set of {0}, and any extra sets.', [item.exercise.displayName]),
        1 => tr('Sets without a rest of their own take this one.'),
        _ => tr('Only after set {0} of {1}.', [k, item.exercise.displayName]),
      },
      seconds: RestPlanStrip.valueOf(slot, plan, nextFallback: nextFallback),
      resetLabel: reset?.label,
    );
    if (pick == null) return;
    final seconds = pick.isReset ? reset?.write : pick.seconds;
    switch (k) {
      case null:
        c.setNextRest(item, seconds);
      case 1:
        if (seconds != null) c.setRest(item, seconds);
      default:
        c.setSetRest(item, k, seconds);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    // Rebuilt on every change, so the boxes follow the stepper.
    final c = context.watch<ActiveSessionController>();
    final routine = item.target != null;
    final sets = item.workingRows();
    Widget heading(String text) => Padding(
          padding: const EdgeInsets.only(bottom: AppSpacing.sm),
          child: Text(text, style: const TextStyle(fontWeight: FontWeight.w600)),
        );
    return SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(tr('Rest for {0}', [item.exercise.displayName]), style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: 4),
          Text(tr('Starts by itself after each set you log.'), style: context.secondaryText),
          const SizedBox(height: AppSpacing.lg),
          heading(tr('Every set')),
          Center(
            child: RestStepper(
              seconds: item.restSeconds,
              size: 40,
              allowOff: true,
              subject: item.exercise.displayName,
              onChanged: (v) => c.setRest(item, v),
            ),
          ),
          const SizedBox(height: AppSpacing.sm),
          RestPresetChips(selected: item.restSeconds, onPick: (v) => c.setRest(item, v)),
          // Exercises added today rest the same after every set (the
          // resolver's rule 8), so only routine exercises get the boxes.
          if (routine) ...[
            const SizedBox(height: AppSpacing.lg),
            heading(tr('After each set')),
            RestPlanStrip(
              plan: item.rest,
              sets: sets,
              nextFallback: c.restSettings.beforeNextSeconds,
              done: item.completedSets,
              showNext: true,
              onTap: (slot) => _edit(context, c, slot),
            ),
          ],
          const SizedBox(height: AppSpacing.md),
          Text(
            routine && !c.isFreeform
                ? tr('Applies to this workout. You can save it to {0} when you finish.', [c.title])
                : tr('Applies to this workout.'),
            style: TextStyle(color: p.textSecondary, fontSize: 13),
          ),
          const SizedBox(height: AppSpacing.lg),
          PrimaryButton(label: tr('Done'), onPressed: () => Navigator.pop(context)),
        ],
      ),
    );
  }
}
