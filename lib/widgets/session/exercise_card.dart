import 'dart:math' as math;
import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart' show DateFormat;
import 'package:provider/provider.dart';

import '../../config/rest_limits.dart';
import '../../data/form_cues.dart';
import '../../models/exercise.dart';
import '../../models/exercise_tracking.dart';
import '../../models/experience_level.dart';
import '../../models/feature.dart';
import '../../models/routine_exercise.dart';
import '../../models/set_type.dart';
import '../../screens/form_check_screen.dart';
import '../../services/demo_service.dart';
import '../../services/pr_service.dart';
import '../../services/progression_service.dart' show FirstTimeReason;
import '../../services/prefill_policy.dart';
import '../../services/rest_resolver.dart';
import '../../services/supersets.dart';
import '../../state/active_session_controller.dart';
import '../../state/library_store.dart';
import '../../state/settings_controller.dart';
import '../../state/training_profile.dart';
import '../../theme/app_palette.dart';
import '../../theme/app_theme.dart';
import '../../utils/set_format.dart';
import '../../utils/units.dart';
import '../adaptive.dart' show AppIcons;
import '../barbell.dart';
import '../buttons.dart';
import '../common.dart';
import '../exercise_demo.dart';
import '../exercise_details_sheet.dart';
import '../exercise_reorder.dart';
import '../feature_gate.dart';
import '../glass.dart';
import '../rest_plan_strip.dart';
import '../suggestion_chip.dart';
import '../superset_tag.dart';
import '../swap_sheet.dart';
import '../undo_snack.dart';
import 'exercise_menu.dart';
import 'exercise_notes_sheet.dart';
import 'hold_controls.dart';
import 'rest_sheet.dart';
import 'pr_chip.dart';
import 'session_actions.dart';
import 'set_labels.dart';
import 'set_table.dart';
import 'set_type_sheet.dart';
import '../../l10n/l10n.dart';

/// One exercise of the workout: its header (name, rest, target), the set
/// table, "Add set" and, on barbell lifts, the plates. A solid surface,
/// not glass: only chrome is frosted (§7.1), and a blur per card per tap
/// is what made logging janky.
///
/// It rebuilds only when its own exercise changes
/// ([SessionExercise.revision]), through the Selector the list wraps it
/// in.
class SessionExerciseCard extends StatelessWidget {
  const SessionExerciseCard({super.key, required this.item, this.onAddBelow, this.hero = false});
  final SessionExercise item;

  /// The exercise screen's form (workout-ui, owner, Dec 2026): its demo
  /// large at the top, blurring into the set table under it, with the
  /// name, target and ⋯ over the demo; no card around it. Edge to edge:
  /// the screen gives it no side padding, and the table keeps its own.
  final bool hero;

  /// The exercise screen's Add set button.
  static const addSetKey = ValueKey('exercise-add-set');

  /// Picks exercises to go right after this one (the ⋮ menu's "Add
  /// exercise below", H11); null hides it.
  final VoidCallback? onAddBelow;

  /// What the table shows for each row.
  List<SetRowData> _rows(ActiveSessionController c, Exercise ex, WeightUnit unit) {
    final keys = item.rowKeys(unilateral: ex.isUnilateral, weakerSide: ex.weakerSide);
    final focused = identical(c.focusedExercise, item);
    final current = c.currentRowOf(item, exercise: ex);
    return [for (final k in keys) _row(c, ex, k, unit, isCurrent: focused && k == current)];
  }

  SetRowData _row(ActiveSessionController c, Exercise ex, SetRowKey k, WeightUnit unit, {required bool isCurrent}) {
    final entry = item.entryFor(k);
    final slot = item.slotFor(k.setNumber, side: k.side);
    final t = item.target;
    final planned = t != null && slot.setClass == SetClass.work ? t.setPlan?.forSet(slot.ordinal) : null;
    final RowValues values;
    if (entry != null) {
      values = (
        reps: entry.actualReps,
        weightKg: entry.actualWeight,
        seconds: entry.durationSeconds ?? 0,
        metres: entry.distanceM ?? 0,
      );
    } else {
      final seed = c.rowValues(item, k, exercise: ex);
      values = (reps: seed.reps, weightKg: seed.weightKg, seconds: seed.seconds, metres: seed.metres);
    }
    final note = entry == null && planned != null ? _percentNote(t!, slot.ordinal, values.weightKg, unit) : null;
    return SetRowData(
      key: k,
      token: item.rowToken(k.setNumber),
      label: item.labelFor(k.setNumber),
      type: slot.type,
      name: rowName(item, k),
      spokenName: rowName(item, k, spoken: true),
      spokenSet: spokenSetName(item, k.setNumber),
      values: values,
      entry: entry,
      previous: item.previous?.slot(slot.setClass, slot.ordinal, side: k.side),
      isCurrent: isCurrent && entry == null,
      isPr: entry != null && item.prEntryIds.contains(entry.id),
      // The range a working set aims in (Hevy's "6-10" in REPS), so it is
      // in view when the header's line has the suggestion in its place; a
      // set plan's AMRAP set reads "5+" there (P8).
      repsRange: entry == null && slot.type.countsTowardTarget && t != null
          ? (planned != null
                ? (planned.amrap ? '${planned.reps}+' : null)
                : t.hasRange
                ? t.targetRepsLabel
                : null)
          : null,
      amrapReps: planned != null && planned.amrap ? planned.reps : null,
      weightNote: note?.$1,
      weightNoteSpoken: note?.$2,
    );
  }

  /// "85%" under pending working set [k] of [t]'s plan when its load is a
  /// share of the training max, and how a screen reader hears it after the
  /// value; null otherwise. Once the weight is no longer the one planned
  /// (a step, a typed value, PREVIOUS copied in) it is the share the
  /// weight is now, "90%", and a screen reader hears the planned one too
  /// (F251). Compared in kg with the plan as the row was filled in: snapped
  /// to the exercise's [unit].
  static (String, String)? _percentNote(RoutineExercise t, int k, double weightKg, WeightUnit unit) {
    final p = t.setPlan?.forSet(k)?.percent;
    final tm = t.trainingMaxKg;
    if (p == null || tm == null || tm <= 0) return null;
    final plan = '${formatNumber(p)}%';
    final max = unit.format(tm);
    final planned = PrefillPolicy.plannedFor(t, k, unit)?.weightKg;
    if (planned == null || (weightKg - planned).abs() <= PrService.epsilonKg) {
      return (plan, tr(', {0} of the training max, {1}', [plan, max]));
    }
    final now = '${(weightKg / tm * 100).round()}%';
    return (now, tr(', {0} of the training max, {1}, planned {2}', [now, max, plan]));
  }

  Future<void> _pickType(BuildContext context, int setNumber) async {
    // A "+" set says what it asks for (F248).
    final amrap = context.read<ActiveSessionController>().isAmrap(item, (setNumber: setNumber, side: null));
    final choice = await showSetTypeSheet(
      context,
      current: item.typeOf(setNumber),
      setName: setName(item, setNumber),
      amrap: amrap ? true : null,
      amrapFixed: true,
    );
    if (!context.mounted) return;
    switch (choice) {
      case ChangeSetType(:final type):
        await changeSetType(context, item, setNumber, type);
      case RemoveSetChoice():
        removeSetWithUndo(context, item, setNumber);
      // Only the builder offers it (a set plan's AMRAP).
      case ToggleAmrapChoice():
      case null:
        break;
    }
  }

  /// "Best: 65 × 8 (12 Mar)": the heaviest ever for at least [row]'s
  /// reps last time (or its reps now), from the exercise's rep maxes
  /// (`pr_service`).
  String _bestFor(BuildContext context, SetRowData row, WeightUnit unit) {
    final reps = row.previous?.actualReps ?? row.values.reps;
    final best = context.read<ActiveSessionController>().bestSet(item, minReps: reps, side: row.key.side);
    if (best == null) {
      // Still being read (an exercise just added), or the read failed.
      if (!item.recordsReady) return tr('Best not available yet');
      return tr('No best yet at {0}+ reps', [reps]);
    }
    return tr('Best: {0} × {1} ({2})', [
      unit.format(best.weightKg, withUnit: false),
      best.reps,
      DateFormat.MMMd().format(best.date),
    ]);
  }

  /// The ⋮ sheet (H10) and what its choice does. With form cues on, it
  /// opens on "More tips" ([_FormCue]).
  Future<void> _openMenu(BuildContext context, Exercise exercise) async {
    final c = context.read<ActiveSessionController>();
    final settingsUnit = context.read<SettingsController>().workoutUnit;
    final tips = context.featureNow(Feature.formCues) && item.switchedTo == null ? _FormCue.tipsFor(exercise) : null;
    final choice = await showExerciseMenu(
      context,
      item: item,
      canReorder: c.exercises.length > 1,
      canAddWarmups: c.canAddWarmups(item),
      hasNotes: exercise.notes?.trim().isNotEmpty ?? false,
      tips: tips == null ? null : [tips.$1, ...tips.$2],
      hasDemo: hasHowTo(context, exercise),
      supersetLabel: c.supersetCandidates(item).isEmpty
          ? null
          : switch (c.supersetOf(item)) {
              null => tr('Add to superset'),
              final tag => tr('Add to {0}', [tag.label]),
            },
      canLeaveSuperset: c.supersetOf(item) != null,
      switchUnitTo: exercise.tracking.usesWeight
          ? ((exercise.unitOverride ?? settingsUnit) == WeightUnit.kg ? WeightUnit.lb : WeightUnit.kg)
          : null,
      // Not for a card that handed its sets on (as Replace), nor a run.
      unilateral: item.switchedTo != null || exercise.tracking == ExerciseTracking.cardio
          ? null
          : exercise.isUnilateral,
    );
    if (!context.mounted) return;
    switch (choice) {
      case ExerciseMenuChoice.howTo:
        await showExerciseDetails(context, item.exercise);
      case ExerciseMenuChoice.checkForm:
        await FormCheckScreen.open(context, exercise);
      case ExerciseMenuChoice.reorder:
        await showReorderExercises(context, c);
      case ExerciseMenuChoice.replace:
        await _replace(context, exercise);
      case ExerciseMenuChoice.superset:
        await addToSuperset(context, item);
      case ExerciseMenuChoice.leaveSuperset:
        leaveSupersetWithUndo(context, item);
      case ExerciseMenuChoice.addWarmups:
        c.addWarmups(item, exercise: exercise);
      case ExerciseMenuChoice.notes:
        await showExerciseNotes(context, exercise);
      case ExerciseMenuChoice.sides:
        await _toggleSides(context);
      case ExerciseMenuChoice.unit:
        await toggleExerciseUnit(context, exercise, settingsUnit);
      case ExerciseMenuChoice.addBelow:
        onAddBelow?.call();
      case ExerciseMenuChoice.remove:
        _remove(context);
      case null:
        break;
    }
  }

  /// Log each side separately, or both together (F210): the exercise's
  /// single-side setting, with Undo. The table lays out again at once, the
  /// sets already logged on their rows.
  Future<void> _toggleSides(BuildContext context) async {
    final messenger = ScaffoldMessenger.of(context);
    final store = context.read<LibraryStore>();
    // As the store holds it now: the menu's copy may be older.
    final exercise = store.find(item.exercise.id);
    if (exercise == null) return;
    final on = !exercise.isUnilateral;
    final side = exercise.weakerSide;
    final name = exercise.displayName;
    try {
      await store.setUnilateral(exercise.id, on);
    } catch (_) {
      if (context.mounted) showSnack(context, tr("Couldn't save that change. Please try again."));
      return;
    }
    showUndoSnack(
      messenger,
      on ? tr('{0}: each side logged separately', [name]) : tr('{0}: both sides logged together', [name]),
      undo: () => store.setUnilateral(exercise.id, !on, weakerSide: side),
    );
  }

  /// Replace exercise (H10, roadmap §4.9): the swap sheet, then the switch.
  /// Before set 1 the new exercise takes this card's place; after sets it
  /// goes below with the sets left, and the focus goes to it.
  Future<void> _replace(BuildContext context, Exercise exercise) async {
    final c = context.read<ActiveSessionController>();
    final preview = c.switchPreviewOf(item);
    final picked = await showSwapSheet(
      context,
      exercise: exercise,
      preview: preview,
      inWorkout: {for (final e in c.exercises) e.exercise.id},
      routineExercise: item.target != null,
    );
    if (picked == null || !context.mounted) return;
    final error = c.switchExercise(item, picked);
    if (error != null) {
      showSnack(context, error);
      return;
    }
    HapticFeedback.selectionClick();
    final view = View.maybeOf(context);
    if (view == null) return;
    SemanticsService.sendAnnouncement(
      view,
      preview.inPlace
          ? tr('{0} in place of {1}', [picked.displayName, item.exercise.displayName])
          : tr('{0} added below {1} with {2}', [
              picked.displayName,
              item.exercise.displayName,
              plural(preview.moving, 'set'),
            ]),
      Directionality.of(context),
    );
  }

  /// Remove exercise, red in the menu: at once, with Undo (owner feedback,
  /// UX round 1), which puts it back exactly, logged sets and all. No
  /// question first: nothing is lost that Undo can't bring back.
  void _remove(BuildContext context) => removeExerciseWithUndo(context, item);

  /// The suggestion chip for the header's second line (roadmap §4.7 "UI",
  /// §4.8), or null when [item] has no plan, or handed its sets left to
  /// another exercise (nothing is left to suggest for).
  _Coach? _coach(BuildContext context, ActiveSessionController c, Exercise exercise, WeightUnit unit) {
    if (item.switchedTo != null) return null;
    final state = c.suggestionOf(item, exercise: exercise);
    if (state == null) return null;
    // Settings' scale now (build selects it): calibration waits while it isn't Easy / Good / Hard (F235).
    final scale = context.read<SettingsController>().effortScale;
    final copy = SuggestionCopy.of(state, exercise: exercise, unit: unit, scale: scale);
    void use() => _toggle(context, c, applied: true);
    void undo() => _toggle(context, c, applied: false);
    return _Coach(
      copy: copy,
      onWhy: () {
        final library = context.read<LibraryStore>();
        // Read again at the tap: the card may not have rebuilt since.
        final now = c.suggestionOf(item, exercise: exercise);
        if (now == null) return;
        showSuggestionSheet(
          context,
          state: now,
          exercise: exercise,
          unit: unit,
          level: context.read<TrainingProfile>().effectiveLevel,
          scale: context.read<SettingsController>().effortScale,
          nameOf: (id) => library.find(id)?.displayName ?? id,
          onUse: use,
          onUndo: undo,
        );
      },
      onAction: switch (copy.action) {
        SuggestionAction.use => use,
        SuggestionAction.undo => undo,
        null => null,
      },
    );
  }

  /// The chip's Use or Undo, with a tick and a word for screen readers.
  void _toggle(BuildContext context, ActiveSessionController c, {required bool applied}) {
    applied ? c.applySuggestion(item) : c.undoSuggestion(item);
    HapticFeedback.selectionClick();
    final view = View.maybeOf(context);
    if (view == null) return;
    SemanticsService.sendAnnouncement(
      view,
      applied
          ? tr('{0}: suggestion in use', [item.exercise.displayName])
          : tr('{0}: back to last time\'s numbers', [item.exercise.displayName]),
      Directionality.of(context),
    );
  }

  /// Whether a bodyweight exercise's or a hold's optional weight has its
  /// column: once the lifter opened it, or any row (or last time) has one.
  static bool showsWeight(SessionExercise item, List<SetRowData> rows, Exercise ex) =>
      !ex.tracking.weightIsOptional ||
      item.addedWeightShown ||
      rows.any((r) => r.values.weightKg > PrService.epsilonKg || (r.previous?.actualWeight ?? 0) > PrService.epsilonKg);

  /// "TM 100 kg": what a set plan's percentages are of, or null for a plan
  /// without a training max. The card keeps it when the whole target
  /// doesn't fit, as it is nowhere else in the workout (F250).
  static String? trainingMaxLine(RoutineExercise t, WeightUnit unit) {
    final tm = t.trainingMaxKg;
    return t.setPlan?.usesTrainingMax == true && tm != null ? tr('TM {0}', [unit.format(tm)]) : null;
  }

  /// "3 × 8 · 60 kg", "3 × 12", "3 × 0:45", "1 × 5 km · 30:00": the
  /// routine's target as the card's second line shows it.
  static String targetLine(SessionExercise item, RoutineExercise t, Exercise ex, WeightUnit unit) {
    final sets = item.plannedSets ?? t.targetSets;
    // A set plan (P8's 5/3/1 and GZCLP): its reps set by set, and what its
    // percentages are of. In Arabic, "5+" stays "5+" (F257).
    if (t.setPlan case final plan?) {
      return [
        plan.shownRepsSummary,
        trainingMaxLine(t, unit) ?? (t.targetWeight > PrService.epsilonKg ? unit.format(t.targetWeight) : null),
      ].nonNulls.join(' · ');
    }
    final weighted = t.targetWeight > PrService.epsilonKg;
    if (!ex.tracking.usesReps || t.targetReps == 0) {
      return '$sets × ${[if ((t.targetDistanceM ?? 0) > 0) formatDistance(t.targetDistanceM!, unit), if ((t.targetDurationSeconds ?? 0) > 0) formatClock(t.targetDurationSeconds!), if (weighted && ex.tracking.usesWeight) '+${unit.format(t.targetWeight)}'].join(' · ')}';
    }
    return switch (ex.tracking) {
      ExerciseTracking.weightReps => '$sets × ${t.targetRepsLabel} · ${unit.format(t.targetWeight)}',
      ExerciseTracking.assisted when weighted => '$sets × ${t.targetRepsLabel} · −${unit.format(t.targetWeight)}',
      _ when weighted => '$sets × ${t.targetRepsLabel} · +${unit.format(t.targetWeight)}',
      _ => '$sets × ${t.targetRepsLabel}',
    };
  }

  @override
  Widget build(BuildContext context) {
    final c = context.read<ActiveSessionController>();
    final settingsUnit = context.select<SettingsController, WeightUnit>((s) => s.workoutUnit);
    final scale = context.select<SettingsController, EffortScale>((s) => s.effortScale);
    final cues = context.feature(Feature.formCues);
    // The live exercise, so notes and single-side edits mid-workout show at
    // once.
    final exercise = context.watch<LibraryStore>().find(item.exercise.id) ?? item.exercise;
    // The exercise's own unit (its KG header), else Settings'.
    final unit = exercise.unitOverride ?? settingsUnit;
    final rows = _rows(c, exercise, unit);
    final t = item.target;
    final library = context.read<LibraryStore>();
    final switchedTo = item.switchedTo;
    final current = c.currentRowOf(item, exercise: exercise);
    final barbell = item.exercise.equipmentType == 'Barbell';
    // Never done anywhere: no last time and no newest set, once known (an
    // exercise just added is still being read).
    final firstTime = item.previousReady && item.previous == null && item.lastAnywhere == null;
    final cue = cues && switchedTo == null ? _FormCue.tipsFor(exercise) : null;
    // A demo (a pack's too) or steps, as the page's How to goes by.
    final banner = cues && switchedTo == null && firstTime && hasHowTo(context, exercise);

    // In a superset: its group's rail down the card's edge and its pill
    // under the name (hevy-reference §2.3, H10), the letter on both.
    final superset = c.supersetOf(item);
    final suggested = _coach(context, c, exercise, unit);
    // The exercise screen leaves out "Pick a weight for 8 reps" (owner,
    // Dec 2026): the demo and the target say it; a real suggestion stays.
    final firstTimeHint = c.suggestionOf(item, exercise: exercise)?.suggestion.reason is FirstTimeReason;
    final coach = hero && firstTimeHint ? null : suggested;
    final rest = _RestRow(
      item: item,
      exercise: exercise,
      subtitle: switchedTo != null
          // Closed by "Replace exercise": what took over.
          ? tr('Switched to {0}', [library.find(switchedTo)?.displayName ?? tr('another exercise')])
          : t == null
          ? item.exercise.displayMuscle
          // A range as the plan page and the builder show it.
          : targetLine(item, t, exercise, unit),
      shortSubtitle: switchedTo == null && t != null ? trainingMaxLine(t, unit) : null,
      coach: coach,
      switched: switchedTo != null,
    );

    Widget table({required double headerTop}) => SetTable(
      // Right under the cue, whose line spacing parts them.
      headerTopPadding: headerTop,
      rows: rows,
      unit: unit,
      tracking: exercise.tracking,
      showWeight: showsWeight(item, rows, exercise),
      // No ⇄ on the KG header (workout-ui): an icon nobody could
      // read; the card's ⋯ switches the unit by name.
      liveTime: (row) => c.holds.isRunning(item, row.key) ? HoldClock(item: item) : null,
      effortScale: scale,
      onSelect: (row) => c.focusRow(item, row, exercise: exercise),
      onLog: (row) => logSet(context, item, row: row),
      onEdit: (row, field) => editRowValue(context, item, row, field),
      onSetType: (n) => _pickType(context, n),
      onRecords: (row) => showPrSheet(
        context,
        exerciseName: exercise.displayName,
        setName: capitalized(row.spokenName.split(',').first),
        hits: c.recordsOf(item, row.entry!.id),
        unit: unit,
        estimates: context.featureNow(Feature.strengthCharts),
        onSetType: context.featureNow(Feature.setTypePicker) ? () => _pickType(context, row.key.setNumber) : null,
      ),
      onRemove: (n) => removeSetWithUndo(context, item, n),
      onUnlog: (row) {
        final entry = row.entry;
        if (entry != null) unlogSet(context, item, entry.id);
      },
      onCopyPrevious: (row) {
        final prev = row.previous;
        if (prev != null) c.copyToRow(item, row.key, prev, exercise: exercise);
      },
      bestFor: (row) => _bestFor(context, row, unit),
    );
    Widget addSetRow() => _AddSetRow(
      addSet: _AddSetButton(
        exercise: item.exercise.displayName,
        onTap: () => c.addSet(item, exercise: exercise),
      ),
      plates: barbell ? plateSummary(c.rowValues(item, current, exercise: exercise).weightKg, unit) : null,
    );

    if (hero) {
      final p = context.palette;
      Widget inset(Widget child) => Padding(
        padding: const EdgeInsets.symmetric(horizontal: AppSpacing.gutter),
        child: child,
      );
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _Hero(
            item: item,
            exercise: exercise,
            rest: rest,
            onDetails: () => showExerciseDetails(context, item.exercise),
            onMenu: () => _openMenu(context, exercise),
          ),
          if (exercise.hasNotes)
            inset(_NoteLine(exercise: exercise, onTap: () => showExerciseNotes(context, exercise))),
          if (cue != null) inset(_FormCue(cue: cue.$1)),
          // The sets in a box of their own, rounded and edged (owner, Dec
          // 2026), so the table reads as one thing under the demo.
          inset(
            Container(
              margin: const EdgeInsets.only(top: AppSpacing.sm),
              decoration: BoxDecoration(
                color: p.cardSurface,
                borderRadius: BorderRadius.circular(AppRadii.md),
                border: Border.all(color: p.controlBorder, width: 1.2),
              ),
              clipBehavior: Clip.antiAlias,
              padding: const EdgeInsets.only(bottom: AppSpacing.xs),
              child: table(headerTop: AppSpacing.sm),
            ),
          ),
          // A real button here (owner, Dec 2026); no plates line: the demo
          // and the weight say what to load.
          inset(
            Padding(
              padding: const EdgeInsets.only(top: AppSpacing.md),
              child: GlassButton(
                key: SessionExerciseCard.addSetKey,
                label: tr('Add set'),
                icon: Icons.add_rounded,
                expand: true,
                onPressed: () => c.addSet(item, exercise: exercise),
              ),
            ),
          ),
        ],
      );
    }

    // Solid, not frosted (P2's `GlassPanel(blur: false)`, hevy-reference
    // §7.1): the set table reads on a fixed shade ([AppPalette.cardSurface]),
    // and only the chrome above and below it is glass.
    return SupersetRail(
      tag: superset,
      child: GlassPanel(
        blur: false,
        radius: AppRadii.md,
        padding: const EdgeInsets.fromLTRB(AppSpacing.md, AppSpacing.md, AppSpacing.md, AppSpacing.sm),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _CardHeader(
              item: item,
              onDetails: () => showExerciseDetails(context, item.exercise),
              rest: superset == null ? rest : _SupersetLine(tag: superset, crowded: coach != null, child: rest),
              onMenu: () => _openMenu(context, exercise),
            ),
            // The sticky note on one line, edited in place (H12); with
            // none, the ⋮ menu adds one.
            if (exercise.hasNotes) _NoteLine(exercise: exercise, onTap: () => showExerciseNotes(context, exercise)),
            // Beginners' form cue (`Feature.formCues`): one line, the rest
            // under "More tips" in the ⋮ sheet; and on an exercise never
            // done, the way to its demo. Never opened for them.
            // Not on a card another exercise took over from: it is done.
            if (cue != null) _FormCue(cue: cue.$1),
            if (banner) _FirstTimeBanner(exercise: exercise, onTap: () => showExerciseDetails(context, item.exercise)),
            table(headerTop: cue != null && !banner ? 0 : SetTable.defaultHeaderTopPadding),
            addSetRow(),
            if (barbell) _PlatesDrawing(item: item, current: current, exercise: exercise, unit: unit),
          ],
        ),
      ),
    );
  }
}

/// The exercise screen's top (workout-ui): the demo, big, playing the
/// movement; it blurs and darkens toward the bottom, where the name, the
/// target and the rest sit over it, and runs into the set table under it.
/// ⋯ and the sets done ("1/3") sit at its top end. With no demo (a custom
/// exercise, or no [DemoService]), the exercise's picture or pictogram.
class _Hero extends StatelessWidget {
  const _Hero({
    required this.item,
    required this.exercise,
    required this.rest,
    required this.onDetails,
    required this.onMenu,
  });

  final SessionExercise item;
  final Exercise exercise;
  final Widget rest;
  final VoidCallback onDetails;
  final VoidCallback onMenu;

  static const maxHeight = 300.0;
  static const minHeight = 200.0;

  /// Short enough that the hero, three or four sets and Add set fit above
  /// the dock on a phone without scrolling (owner, Dec 2026); the screen
  /// still scrolls for more sets, a small phone or large text.
  static double heightFor(Size screen) =>
      math.min(screen.width * 0.75, screen.height * 0.3).clamp(minHeight, maxHeight);

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final t = item.target;
    final demos = Provider.of<DemoService?>(context, listen: false);
    final screen = MediaQuery.sizeOf(context);
    final width = screen.width;
    final height = heightFor(screen);
    // Still until tapped, then it plays the movement (owner, Dec 2026).
    final Widget picture = demos != null && hasDemoMedia(context, exercise)
        ? ExerciseDemo(exercise: exercise, showSteps: false, bare: true, startPaused: true)
        : ExerciseThumb(exercise: exercise, size: height, width: width, excludeFromSemantics: true);
    // Blurred harder the lower it is, in bands under a fade to the
    // background, so the set table starts where the picture ends.
    Widget band(double fraction, double sigma) => Positioned(
      left: 0,
      right: 0,
      bottom: 0,
      height: height * fraction,
      child: IgnorePointer(
        child: ClipRect(
          child: BackdropFilter(
            filter: ImageFilter.blur(sigmaX: sigma, sigmaY: sigma),
            child: const SizedBox.expand(),
          ),
        ),
      ),
    );
    final name = exercise.displayName;
    return SizedBox(
      height: height,
      child: Stack(
        fit: StackFit.expand,
        children: [
          ColoredBox(color: p.glassFillStrong, child: picture),
          // Many thin steps rather than three, so no band's edge shows.
          for (final (f, sigma) in const [
            (0.56, 0.8),
            (0.5, 1.6),
            (0.44, 2.6),
            (0.38, 3.8),
            (0.32, 5.2),
            (0.26, 7.0),
            (0.2, 9.0),
            (0.14, 12.0),
          ])
            band(f, sigma),
          IgnorePointer(
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    p.base.withValues(alpha: 0),
                    p.base.withValues(alpha: 0),
                    p.base.withValues(alpha: 0.75),
                    p.base,
                  ],
                  stops: const [0, 0.42, 0.8, 1],
                ),
              ),
            ),
          ),
          PositionedDirectional(
            start: AppSpacing.gutter,
            end: AppSpacing.gutter,
            bottom: 0,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Semantics(
                  button: true,
                  label: tr('Details for {0}', [name]),
                  onTap: onDetails,
                  excludeSemantics: true,
                  child: GestureDetector(
                    onTap: onDetails,
                    child: Text(
                      name,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      textScaler: MediaQuery.textScalerOf(context).clamp(maxScaleFactor: 1.3),
                      style: AppType.title(32, color: p.textPrimary),
                    ),
                  ),
                ),
                rest,
              ],
            ),
          ),
          PositionedDirectional(
            top: AppSpacing.sm,
            end: AppSpacing.sm,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (t != null)
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(AppRadii.pill),
                      color: item.targetMet ? p.success.withValues(alpha: 0.85) : Colors.black.withValues(alpha: 0.55),
                    ),
                    child: Text(
                      '${item.completedSets}/${item.plannedSets ?? t.targetSets}',
                      style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13, color: Colors.white),
                    ),
                  ),
                const SizedBox(width: AppSpacing.xs),
                MergeSemantics(
                  child: Semantics(
                    customSemanticsActions: ReorderActions.of(context, ObjectKey(item)),
                    child: GlassIconButton(
                      icon: AppIcons.more,
                      tooltip: tr('Options for {0}', [name]),
                      onPressed: onMenu,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// The thumbnail, then the name with the target badge, then the rest row
/// (H9) with the target (or muscle), and ⋮ at the end: 69 dp for all of
/// it. The rest row keeps to the header rather than a line of its own
/// under it: that line would cost a set row on every card (§7.6).
///
/// A long press on it moves the card (Hevy's, [ExerciseReorderHost]); its
/// ⋮ carries Move up and Move down for a screen reader.
class _CardHeader extends StatelessWidget {
  const _CardHeader({required this.item, required this.rest, required this.onDetails, required this.onMenu});

  final SessionExercise item;

  /// The second line: the rest row and the target ([_RestRow]).
  final Widget rest;
  final VoidCallback onDetails;

  /// Opens the ⋮ sheet (H10).
  final VoidCallback onMenu;

  @override
  Widget build(BuildContext context) {
    final entry = ObjectKey(item);
    return ReorderGrip(entry: entry, child: _row(context, entry));
  }

  Widget _row(BuildContext context, Key entry) {
    final p = context.palette;
    final t = item.target;
    // Above 100% text the name gets two lines: at 115% "Incline Dumbbell
    // Press" and "Incline Dumbbell Flyes" both cut to "Incline Dumbbe…"
    // (F223). 100% keeps one, for the §7.6 rows. At large text the n/N
    // pill goes under ⋮ (Hevy's "Bench Press 2/4 ⋮", hevy-reference.md
    // §2.3), not on the rest line, which fits its own width; the header is
    // taller than the two anyway, and the pill fits ⋮'s width.
    final nameLines = MediaQuery.textScalerOf(context).scale(1) > 1.0 ? 2 : 1;
    final pillUnderMenu = isLargeText(context);
    final pill = t == null
        ? null
        : Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 1),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(AppRadii.pill),
              color: item.targetMet ? p.success.withValues(alpha: 0.2) : p.glassFill,
              border: Border.all(color: item.targetMet ? p.success : p.glassBorder),
            ),
            child: Text(
              '${item.completedSets}/${item.plannedSets ?? t.targetSets}',
              style: TextStyle(
                fontWeight: FontWeight.w700,
                fontSize: 13,
                color: item.targetMet ? p.successText : p.textPrimary,
              ),
            ),
          );
    // One node: the options button, with the card's Move actions.
    final menu = MergeSemantics(
      child: Semantics(
        customSemanticsActions: ReorderActions.of(context, entry),
        child: IconButton(
          tooltip: tr('Options for {0}', [item.exercise.displayName]),
          constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
          icon: Icon(AppIcons.more, color: p.textSecondary),
          onPressed: onMenu,
        ),
      ),
    );
    return Row(
      children: [
        Semantics(
          button: true,
          label: tr('Details for {0}', [item.exercise.displayName]),
          onTap: onDetails,
          excludeSemantics: true,
          child: GestureDetector(
            onTap: onDetails,
            // 48 dp, the minimum tap target.
            child: ExerciseThumb(exercise: item.exercise, showCameraBadge: true),
          ),
        ),
        const SizedBox(width: AppSpacing.md),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: ExerciseNameLink(
                      item.exercise,
                      maxLines: nameLines,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16),
                    ),
                  ),
                  if (pill != null && !pillUnderMenu) ...[const SizedBox(width: AppSpacing.xs), pill],
                ],
              ),
              rest,
            ],
          ),
        ),
        if (pill != null && pillUnderMenu)
          // ⋮'s 48 dp, so the rest line and its chip keep their width.
          Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              menu,
              SizedBox(
                width: 48,
                child: FittedBox(fit: BoxFit.scaleDown, child: pill),
              ),
            ],
          )
        else
          menu,
      ],
    );
  }
}

/// The header's second line of a superset's card: its pill ("Superset A",
/// hevy-reference §2.3: under the name), then the rest row in the room
/// left. No line of its own, which would cost a set row on every card of
/// the group (§7.6): the pill is the letter alone ("A") where the whole
/// word would crowd the rest row ([crowded]: a suggestion chip shares the
/// line too). A screen reader hears the group's name either way.
class _SupersetLine extends StatelessWidget {
  const _SupersetLine({required this.tag, required this.crowded, required this.child});

  final SupersetTag tag;
  final bool crowded;
  final Widget child;

  /// What the rest row keeps beside the whole pill: its control and a
  /// little of the target, or with a chip its narrower forms.
  static const _restRoom = 110.0;
  static const _restRoomWithChip = 190.0;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final room = crowded ? _restRoomWithChip : _restRoom;
      final full = SupersetPill.widthOf(context, tag);
      final short = constraints.maxWidth - full - AppSpacing.sm < room;
      return Row(
        children: [
          SupersetPill(tag: tag, short: short),
          const SizedBox(width: AppSpacing.sm),
          Expanded(child: child),
        ],
      );
    },
  );
}

/// How wide [text] is on one line in [style], at the screen's text scale.
double _textWidth(BuildContext context, String text, TextStyle style) {
  final painter = TextPainter(
    text: TextSpan(text: text, style: DefaultTextStyle.of(context).style.merge(style)),
    textDirection: Directionality.of(context),
    textScaler: MediaQuery.textScalerOf(context),
    maxLines: 1,
  )..layout();
  final width = painter.width;
  painter.dispose();
  return width;
}

/// The exercise's sticky note on one line (H12, §7.6): the single-side
/// setup first, then the note. A tap edits it.
class _NoteLine extends StatelessWidget {
  const _NoteLine({required this.exercise, required this.onTap});
  final Exercise exercise;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final notes = exercise.notes?.trim();
    final side = exercise.weakerSide;
    final parts = [
      if (exercise.isUnilateral)
        side == null
            ? tr('Single side: both sides each set')
            : tr('Single side: {0} first', [side.label.toLowerCase()]),
      if (notes != null && notes.isNotEmpty) notes.replaceAll(RegExp(r'\s*\n\s*'), ' · '),
    ];
    final text = parts.join(' · ');
    return Semantics(
      button: true,
      label: tr('Notes: {0}', [text]),
      onTapHint: tr('edit the notes'),
      onTap: onTap,
      excludeSemantics: true,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(AppRadii.sm),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 48),
          child: Row(
            children: [
              Icon(
                exercise.isUnilateral ? Icons.swap_horiz_rounded : Icons.sticky_note_2_outlined,
                size: 16,
                color: p.accent,
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  text,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: p.textSecondary, fontSize: 13),
                ),
              ),
              Icon(Icons.edit_outlined, size: 16, color: p.textSecondary),
            ],
          ),
        ),
      ),
    );
  }
}

/// The card's rest row (hevy-reference H9), Hevy's "⏱ Rest Timer: 1min
/// 30s" as an accent text button: "Rest 2:00", "Rest 2:00 · 2 custom",
/// "Rest off", or "Rest 3:00 · next set" when the next set rests a value
/// of its own, or "Rest 2:00 · after round" on a superset's member whose
/// next set goes straight on to the next member
/// ([ActiveSessionController.previewRest], the resolver the bar
/// and the header's ⏱ use, so the screen shows one value). A tap opens the
/// rest sheet ([showSessionRestSheet]).
///
/// It is the header's second line, with the target ([subtitle]) after it
/// when both fit whole: the rest is the control, and the target is in the
/// rows below anyway, so on a narrow phone it gives way. A line of its own
/// under the header would cost a set row on every card (§7.6). A set plan's
/// training max is in no row, so it gives way to [shortSubtitle] ("TM 100
/// kg") first, and at large text, where nothing fits beside the rest, takes
/// a line of its own (F250).
///
/// Beginners (`Feature.restControls` off) see the same line as plain text,
/// so the rest that will run is never hidden (H9; roadmap §3.14 hid it).
///
/// It works its line out on every change to the workout, not only its own
/// card's: "the workout is done" and the next set depend on the others.
///
/// With a progression plan, the suggestion chip ([coach]) takes the
/// target's place, and never gives way: in full beside the rest row when
/// it fits, else without its icon, else on two short lines (a 360 dp
/// phone: [ChipForm.stacked], in the line's 48 dp), and only then its
/// short form; the rest row gives up its word "Rest" before the chip
/// gives up words. Only when even that is too wide (large text) does the
/// chip take a line of its own. The target's rep range is then in the
/// REPS column instead ([SetRowData.repsRange]).
///
/// On a card that handed its sets left to another exercise ("Replace
/// exercise" after sets, [switched]) the subtitle says so, and it is the
/// rest row that gives way, to its time alone.
class _RestRow extends StatelessWidget {
  const _RestRow({
    required this.item,
    required this.exercise,
    required this.subtitle,
    this.shortSubtitle,
    this.coach,
    this.switched = false,
  });
  final SessionExercise item;
  final Exercise exercise;

  /// The target ("3 × 5 · 100 kg", or "3 × 8–12 · 40 kg" for a rep
  /// range), the muscle for an exercise without one, or "Switched to Hack
  /// Squat" ([switched]).
  final String subtitle;

  /// What of [subtitle] must stay when it doesn't fit whole: a set plan's
  /// training max; null when it can go.
  final String? shortSubtitle;

  /// The suggestion chip; null without a plan.
  final _Coach? coach;

  /// The card handed its sets left to another exercise: [subtitle] says
  /// which, and keeps its place.
  final bool switched;

  /// The ⏳ and its gap before the text, and the padding after it.
  static const _iconWidth = 15.0 + 4;
  static const _endPadding = 6.0;

  /// [item]'s line, [short] without "Rest" for large text.
  static String label(ActiveSessionController c, SessionExercise item, Exercise exercise, {bool short = false}) {
    final base = restSummary(item.rest, item.workingRows(), short: short);
    final next = c.previewRest(item, exercise: exercise);
    // A superset's member mid-round: no rest after its set, the next member
    // comes straight after; its rest is for a round that ends on it.
    if (next.source == RestSource.supersetNext) return short ? base : tr('{0} · after round', [base]);
    final own = switch (next.source) {
      RestSource.setOverride || RestSource.beforeNext || RestSource.warmup => next.seconds,
      // An Off of its own, the rest after each set being on.
      RestSource.off when item.restSeconds > RestLimits.off => RestLimits.off,
      _ => null,
    };
    if (own == null || own == item.restSeconds) return base;
    final value = short ? restText(own) : (own == RestLimits.off ? tr('Rest off') : tr('Rest {0}', [restText(own)]));
    return tr('{0} · next set', [value]);
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final editable = context.feature(Feature.restControls);
    // Timers on or off changes what the next set rests.
    context.select<SettingsController, bool>((s) => s.restTimersEnabled);
    // The time alone at large text, so it never cuts off (the ⏳ says
    // what it is).
    final short = MediaQuery.textScalerOf(context).scale(10) > 13;
    final text = context.select<ActiveSessionController, String>((c) => label(c, item, exercise, short: short));
    final shortText = context.select<ActiveSessionController, String>((c) => label(c, item, exercise, short: true));
    final spoken = context.select<ActiveSessionController, String>(
      (c) => label(c, item, exercise).replaceAll(' · ', ', '),
    );
    final textStyle = TextStyle(
      fontWeight: FontWeight.w600,
      fontSize: 13,
      // Neutral (workout-ui): yellow marks where you are, and the rest is
      // a setting, still a button.
      color: p.textSecondary,
    );
    final targetStyle = TextStyle(color: p.textSecondary, fontSize: 12.5);
    Widget control(String text) {
      final row = ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 48),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.hourglass_bottom_rounded, size: 15, color: p.textSecondary),
            const SizedBox(width: 4),
            Flexible(
              child: Text(text, maxLines: 1, overflow: TextOverflow.ellipsis, style: textStyle),
            ),
          ],
        ),
      );
      void open() => showSessionRestSheet(context, item);
      return !editable
          ? Semantics(label: spoken, excludeSemantics: true, child: row)
          : Semantics(
              button: true,
              label: tr('{0}, change', [spoken]),
              onTap: open,
              excludeSemantics: true,
              child: Material(
                type: MaterialType.transparency,
                child: InkWell(
                  onTap: open,
                  borderRadius: BorderRadius.circular(AppRadii.sm),
                  child: Padding(
                    padding: const EdgeInsetsDirectional.only(end: _endPadding),
                    child: ConstrainedBox(constraints: const BoxConstraints(minWidth: 48), child: row),
                  ),
                ),
              ),
            );
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final max = constraints.maxWidth;
        // As [control] lays it out: a control is at least 48 dp wide, plus
        // its end padding.
        double restWidth(String t) {
          final row = _iconWidth + _textWidth(context, t, textStyle);
          return editable ? math.max(48, row) + _endPadding : row;
        }

        if (switched) {
          final whole = restWidth(text) + AppSpacing.sm + _textWidth(context, subtitle, targetStyle) <= max;
          return Row(
            children: [
              control(whole ? text : shortText),
              const SizedBox(width: AppSpacing.sm),
              Expanded(
                child: Text(subtitle, maxLines: 1, overflow: TextOverflow.ellipsis, style: targetStyle),
              ),
            ],
          );
        }
        final coach = this.coach;
        if (coach != null) {
          // The first arrangement that fits on the one line: the target
          // after the chip while there is room (a tablet), then the chip
          // alone, its words on one line, a suggestion to try as its plan
          // alone (never split over two lines), other words on two (a
          // phone), then short; the rest row's time alone before the chip's
          // words get fewer, and its time without "· next set" before a
          // suggestion's numbers go (the rest bar names the value as it runs,
          // and a screen reader still hears the whole row).
          final timeText = shortText.split(' · ').first;
          final targetWidth = AppSpacing.sm + _textWidth(context, subtitle, targetStyle);
          for (final (rest, form, target) in [
            (text, ChipForm.full, true),
            (text, ChipForm.plain, true),
            (text, ChipForm.full, false),
            (text, ChipForm.plain, false),
            (shortText, ChipForm.full, false),
            (shortText, ChipForm.plain, false),
            (text, ChipForm.compact, false),
            (shortText, ChipForm.compact, false),
            (timeText, ChipForm.compact, false),
            (text, ChipForm.stacked, false),
            (shortText, ChipForm.stacked, false),
            (text, ChipForm.short, false),
            (shortText, ChipForm.short, false),
            (timeText, ChipForm.short, false),
          ]) {
            final chip = coach.width(context, form);
            if (chip == null) continue;
            final used = restWidth(rest) + AppSpacing.sm + chip + (target ? targetWidth : 0);
            if (used > max) continue;
            return Row(
              children: [
                control(rest),
                const SizedBox(width: AppSpacing.sm),
                coach.build(form),
                if (target) ...[
                  const SizedBox(width: AppSpacing.sm),
                  Expanded(
                    child: Text(subtitle, maxLines: 1, overflow: TextOverflow.ellipsis, style: targetStyle),
                  ),
                ],
              ],
            );
          }
          final alone =
              [
                ChipForm.full,
                ChipForm.plain,
                ChipForm.compact,
                ChipForm.stacked,
              ].where((f) => (coach.width(context, f) ?? double.infinity) <= max).firstOrNull ??
              ChipForm.short;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(children: [Flexible(child: control(text))]),
              Row(children: [Flexible(child: coach.build(alone))]),
            ],
          );
        }
        bool fits(String s) => restWidth(text) + AppSpacing.sm + _textWidth(context, s, targetStyle) <= max;
        final kept = shortSubtitle;
        final beside = fits(subtitle)
            ? subtitle
            : kept != null && fits(kept)
            ? kept
            : null;
        if (beside == null) {
          if (kept == null || !isLargeText(context)) return Row(children: [Flexible(child: control(text))]);
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(children: [Flexible(child: control(text))]),
              Text(kept, maxLines: 1, overflow: TextOverflow.ellipsis, style: targetStyle),
            ],
          );
        }
        return Row(
          children: [
            // Its own width (bounded, for the text inside), the target after.
            ConstrainedBox(
              constraints: BoxConstraints(maxWidth: max),
              child: control(text),
            ),
            const SizedBox(width: AppSpacing.sm),
            Expanded(
              child: Text(beside, maxLines: 1, overflow: TextOverflow.ellipsis, style: targetStyle),
            ),
          ],
        );
      },
    );
  }
}

/// The suggestion chip as the header's second line places it.
class _Coach {
  const _Coach({required this.copy, required this.onWhy, this.onAction});
  final SuggestionCopy copy;
  final VoidCallback onWhy;
  final VoidCallback? onAction;

  /// Its width in [form] ([SuggestionChip.widthOf]); null when it has no
  /// such form, or it wouldn't fit the line's height.
  double? width(BuildContext context, ChipForm form) => SuggestionChip.widthOf(context, copy, form);

  Widget build(ChipForm form) => SuggestionChip(copy: copy, form: form, onWhy: onWhy, onAction: onAction);
}

/// A Beginner's form cue (`Feature.formCues`, roadmap §4.3): the first cue
/// on one line under the header (the library's first instruction for an
/// exercise with none of its own). The other tips and the demo are under
/// "More tips" in the card's ⋮ sheet, so nothing here is a tap target and
/// the line can be short: it goes up into the whitespace under the
/// header's 48 dp line ([_PullUp]), and with the set table's labels right
/// under it the card is a few dp taller, not a set row (hevy-reference
/// §7.6: 5 rows idle, 4 resting at 360 × 640).
class _FormCue extends StatelessWidget {
  const _FormCue({required this.cue});
  final String cue;

  static const _fontSize = 13.0;
  static const _height = 1.2;

  /// The cue line and the tips under "More tips" for [e]; null when it has
  /// none.
  static (String, List<String>)? tipsFor(Exercise e) {
    final own = FormCues.tipsFor(e.id);
    final all = [
      for (final t in own.isNotEmpty ? own : e.displayInstructions)
        if (t.trim().isNotEmpty) t.trim(),
    ];
    if (all.isEmpty) return null;
    return (all.first, all.skip(1).take(4).toList());
  }

  /// How far the line goes up into the header at [scaler]: what the
  /// header's 48 dp line leaves under its words, even the chip's two lines
  /// of them, less 3 dp to keep the two apart. None at large text.
  static double pullUp(TextScaler scaler) => math
      .max(0.0, (SuggestionChip.lineHeight - 2 * scaler.scale(_fontSize) * SuggestionChip.stackedLineHeight) / 2 - 3)
      .floorToDouble();

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Semantics(
      label: tr('Form tip: {0}', [cue]),
      excludeSemantics: true,
      child: _PullUp(
        by: pullUp(MediaQuery.textScalerOf(context)),
        child: Row(
          children: [
            Icon(Icons.lightbulb_outline_rounded, size: 14, color: p.accent),
            const SizedBox(width: 6),
            Expanded(
              child: Text(
                cue,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: p.textPrimary, fontSize: _fontSize, height: _height),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Lays its child out as it comes, but takes [by] less height and paints
/// it that much higher: into the whitespace at the bottom of the widget
/// above. For a child with nothing to tap: what it paints above its own
/// box takes no hits.
class _PullUp extends SingleChildRenderObjectWidget {
  const _PullUp({required this.by, required super.child});
  final double by;

  @override
  _RenderPullUp createRenderObject(BuildContext context) => _RenderPullUp(by);

  @override
  void updateRenderObject(BuildContext context, _RenderPullUp renderObject) => renderObject.by = by;
}

class _RenderPullUp extends RenderShiftedBox {
  _RenderPullUp(this._by) : super(null);

  double _by;
  set by(double value) {
    if (value == _by) return;
    _by = value;
    markNeedsLayout();
  }

  BoxConstraints _childConstraints(BoxConstraints c) => BoxConstraints(minWidth: c.minWidth, maxWidth: c.maxWidth);

  Size _sizeFor(BoxConstraints c, Size child) => c.constrain(Size(child.width, math.max(0, child.height - _by)));

  @override
  double computeMinIntrinsicHeight(double width) => math.max(0, super.computeMinIntrinsicHeight(width) - _by);

  @override
  double computeMaxIntrinsicHeight(double width) => math.max(0, super.computeMaxIntrinsicHeight(width) - _by);

  @override
  Size computeDryLayout(BoxConstraints constraints) {
    final c = child;
    if (c == null) return constraints.smallest;
    return _sizeFor(constraints, c.getDryLayout(_childConstraints(constraints)));
  }

  @override
  void performLayout() {
    final c = child;
    if (c == null) {
      size = constraints.smallest;
      return;
    }
    c.layout(_childConstraints(constraints), parentUsesSize: true);
    (c.parentData! as BoxParentData).offset = Offset(0, -math.min(_by, c.size.height));
    size = _sizeFor(constraints, c.size);
  }
}

/// "First time? See how it's done" on an exercise never done (roadmap §4.3
/// `Feature.formCues`): a tap opens its details, with the demo. Never
/// opened by itself.
class _FirstTimeBanner extends StatelessWidget {
  const _FirstTimeBanner({required this.exercise, required this.onTap});
  final Exercise exercise;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Semantics(
      button: true,
      label: tr('First time? See how {0} is done', [exercise.displayName]),
      onTap: onTap,
      excludeSemantics: true,
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(AppRadii.sm),
          child: Container(
            constraints: const BoxConstraints(minHeight: 48),
            padding: const EdgeInsets.symmetric(horizontal: AppSpacing.sm),
            decoration: BoxDecoration(
              color: p.accent.withValues(alpha: 0.1),
              borderRadius: BorderRadius.circular(AppRadii.sm),
            ),
            child: Row(
              children: [
                Icon(Icons.play_circle_outline_rounded, size: 18, color: p.accent),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    tr('First time? See how it\'s done'),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: p.accentText, fontSize: 13, fontWeight: FontWeight.w600),
                  ),
                ),
                Icon(Icons.chevron_right_rounded, size: 20, color: p.textSecondary),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// "+ Add set" under the table, as a quiet text link.
class _AddSetButton extends StatelessWidget {
  const _AddSetButton({required this.exercise, required this.onTap});
  final String exercise;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Semantics(
      button: true,
      label: tr('Add set to {0}', [exercise]),
      onTap: onTap,
      excludeSemantics: true,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(AppRadii.pill),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 48),
          child: Center(
            child: Container(
              constraints: const BoxConstraints(minHeight: 36),
              alignment: Alignment.center,
              padding: const EdgeInsets.symmetric(horizontal: 12),
              // A text link, no fill (workout-ui): Log is the screen's one
              // solid button, and a pill nearly its size competed with it.
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.add_rounded, size: 18, color: p.textSecondary),
                  const SizedBox(width: 4),
                  Flexible(
                    child: Text(
                      tr('Add set'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontWeight: FontWeight.w600, color: p.textSecondary),
                    ),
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

/// "+ Add set" with, on barbell lifts, the plates beside it. When the
/// plates need more than two lines there (a heavy load, a narrow phone,
/// large text) they take a full-width line of their own instead: a lifter
/// loading the bar needs every plate, so they never cut off.
class _AddSetRow extends StatelessWidget {
  const _AddSetRow({required this.addSet, required this.plates});
  final Widget addSet;

  /// The plates on one line ([plateSummary]); null for anything but a
  /// barbell.
  final String? plates;

  /// Room the plates line spends on its icons and gaps.
  static const _platesChrome = 16 + 6 + 20.0;

  @override
  Widget build(BuildContext context) {
    final summary = plates;
    if (summary == null) return addSet;
    return LayoutBuilder(
      builder: (context, constraints) {
        const gap = AppSpacing.sm;
        final half = (constraints.maxWidth - gap) / 2;
        final painter = TextPainter(
          // The style the Text gets: the inherited font, then the line's own.
          text: TextSpan(
            text: _PlatesToggle.shown(summary),
            style: DefaultTextStyle.of(context).style.merge(_PlatesToggle.textStyle(context)),
          ),
          textDirection: Directionality.of(context),
          textScaler: MediaQuery.textScalerOf(context),
        )..layout(maxWidth: math.max(half - _platesChrome, 1));
        final besideFits = painter.computeLineMetrics().length <= 2;
        painter.dispose();
        final toggle = _PlatesToggle(summary: summary);
        if (!besideFits) {
          return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [addSet, toggle]);
        }
        return Row(
          children: [
            Expanded(child: addSet),
            const SizedBox(width: gap),
            Expanded(child: toggle),
          ],
        );
      },
    );
  }
}

/// The plates for the card's current row on one line ("20 + 2×25"); tap
/// to draw them on the bar. The choice is remembered.
class _PlatesToggle extends StatelessWidget {
  const _PlatesToggle({required this.summary});
  final String summary;

  /// "Plates: 20 + 2×25" (workout-ui): the sum alone didn't say what it was.
  static String shown(String summary) => tr('Plates: {0}', [summary]);

  static TextStyle textStyle(BuildContext context) => TextStyle(
    color: context.palette.textSecondary,
    fontSize: 12.5,
    fontFeatures: const [FontFeature.tabularFigures()],
  );

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final settings = context.read<SettingsController>();
    final expanded = context.select<SettingsController, bool>((s) => s.platesExpanded);
    void toggle() => settings.setPlatesExpanded(!expanded);
    return Semantics(
      button: true,
      label: tr('Plates: {0}', [summary]),
      hint: expanded ? tr('Hide the bar') : tr('Show the bar'),
      expanded: expanded,
      onTap: toggle,
      excludeSemantics: true,
      child: InkWell(
        onTap: toggle,
        borderRadius: BorderRadius.circular(AppRadii.sm),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 48),
          child: Row(
            children: [
              Icon(Icons.fitness_center_rounded, size: 16, color: p.textSecondary),
              const SizedBox(width: 6),
              Expanded(child: Text(shown(summary), style: textStyle(context))),
              Icon(expanded ? Icons.expand_less_rounded : Icons.expand_more_rounded, size: 20, color: p.textSecondary),
            ],
          ),
        ),
      ),
    );
  }
}

/// The loaded bar for the card's current row, when the lifter chose to
/// see it.
class _PlatesDrawing extends StatelessWidget {
  const _PlatesDrawing({required this.item, required this.current, required this.exercise, required this.unit});
  final SessionExercise item;
  final SetRowKey current;
  final Exercise exercise;

  /// The card's unit, the exercise's own if it has one: the plates line's.
  final WeightUnit unit;

  @override
  Widget build(BuildContext context) {
    final expanded = context.select<SettingsController, bool>((s) => s.platesExpanded);
    if (!expanded) return const SizedBox.shrink();
    final c = context.read<ActiveSessionController>();
    return Padding(
      padding: const EdgeInsets.only(top: AppSpacing.xs, bottom: AppSpacing.sm),
      child: BarbellLoadout(
        weightKg: c.rowValues(item, current, exercise: exercise).weightKg,
        unit: unit,
        height: 58,
      ),
    );
  }
}
