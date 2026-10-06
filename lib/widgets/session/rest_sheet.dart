import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../models/rest_plan.dart';
import '../../state/active_session_controller.dart';
import '../../theme/app_palette.dart';
import '../../theme/app_theme.dart';
import '../buttons.dart';
import '../common.dart';
import '../rest_plan_strip.dart';

/// The card's rest sheet, "Rest for Bench Press" (roadmap §3.9, H9): the
/// rest after each set (a stepper and the quick picks), then, for a
/// routine exercise, the rest after each set on its own ([RestPlanStrip],
/// the sets done off and the next one highlighted) and "→ Next". Every
/// change goes into this workout's rest plan at once (kept in
/// `rest.sessionPlan.<id>`, so it outlives the app being closed); the
/// finish offers to save it to the routine.
///
/// Closing it puts the list back where it was (review C6: Hevy makes the
/// lifter scroll back to the exercise after setting a timer).
Future<void> showSessionRestSheet(BuildContext context, SessionExercise item) async {
  final c = context.read<ActiveSessionController>();
  final position = Scrollable.maybeOf(context)?.position;
  final offset = position != null && position.hasPixels ? position.pixels : null;
  await showGlassSheet<void>(
    context,
    builder: (_) => ChangeNotifierProvider.value(value: c, child: _RestSheet(item: item)),
  );
  if (position == null || offset == null || !position.hasPixels || position.pixels == offset) return;
  position.jumpTo(offset.clamp(position.minScrollExtent, position.maxScrollExtent));
}

class _RestSheet extends StatelessWidget {
  const _RestSheet({required this.item});
  final SessionExercise item;

  /// What the picker's reset does for [slot], and what it says: back to
  /// the routine's value when this workout changed it, else to the value
  /// the box falls back to without one. Null when there is nothing to go
  /// back to.
  ///
  /// This workout's plan starts as a copy of the routine's, and an empty
  /// box goes back to the routine's value, so "Same as set 1" for a box
  /// the routine sets is written as set 1's value.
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
      return (label: 'As in $routineName (${restText(was)})', write: was);
    }
    if (k == null) {
      final own = plan.nextSeconds;
      final theirs = routine?.nextSeconds;
      final app = nextFallback ?? def;
      if (own == null) return null;
      if (theirs != null && own != theirs) {
        return (label: 'As in $routineName (${restText(theirs)})', write: null);
      }
      if (theirs != null) return (label: 'Use app setting (${restText(app)})', write: app);
      return (label: 'Use app setting', write: null);
    }
    final own = plan.overrideFor(k);
    final theirs = routine?.overrideFor(k);
    if (own == null) return null;
    if (theirs != null && own != theirs) {
      return (label: 'As in $routineName (${restText(theirs)})', write: null);
    }
    if (theirs != null) return (label: 'Same as set 1 (${restText(def)})', write: def);
    return (label: 'Same as set 1 (${restText(def)})', write: null);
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
        null => 'Rest before the next exercise',
        1 => 'Rest after each set',
        _ => 'Rest after set $k',
      },
      subtitle: switch (k) {
        null => 'After the last set of ${item.exercise.name}, and any extra sets.',
        1 => 'Sets without a rest of their own take this one.',
        _ => 'Only after set $k of ${item.exercise.name}.',
      },
      seconds: RestPlanStrip.valueOf(slot, plan, inherited: routine, nextFallback: nextFallback),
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
          Text('Rest for ${item.exercise.name}', style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: 4),
          Text('Starts by itself after each set you log.', style: context.secondaryText),
          const SizedBox(height: AppSpacing.lg),
          heading('Every set'),
          Center(
            child: RestStepper(
              seconds: item.restSeconds,
              size: 40,
              allowOff: true,
              subject: item.exercise.name,
              onChanged: (v) => c.setRest(item, v),
            ),
          ),
          const SizedBox(height: AppSpacing.sm),
          RestPresetChips(selected: item.restSeconds, onPick: (v) => c.setRest(item, v)),
          // Exercises added today rest the same after every set (the
          // resolver's rule 8), so only routine exercises get the boxes.
          if (routine) ...[
            const SizedBox(height: AppSpacing.lg),
            heading('After each set'),
            RestPlanStrip(
              plan: item.rest,
              inherited: item.routineRest,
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
                ? 'Applies to this workout. You can save it to ${c.title} when you finish.'
                : 'Applies to this workout.',
            style: TextStyle(color: p.textSecondary, fontSize: 13),
          ),
          const SizedBox(height: AppSpacing.lg),
          PrimaryButton(label: 'Done', onPressed: () => Navigator.pop(context)),
        ],
      ),
    );
  }
}
