import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:provider/provider.dart';

import '../../models/exercise.dart';
import '../../models/exercise_tracking.dart';
import '../../models/experience_level.dart';
import '../../models/feature.dart';
import '../../models/set_type.dart';
import '../../models/set_plan.dart';
import '../../models/routine_exercise.dart';
import '../../screens/training_settings_screen.dart' show openTrainingSettings;
import '../../services/prefill_policy.dart';
import '../../services/previous_performance.dart' show SetSlot;
import '../../services/progression_service.dart' show ProgressionService;
import '../../services/supersets.dart';
import '../../state/active_session_controller.dart' show ActiveSessionController;
import '../../state/routine_item_draft.dart';
import '../../state/training_profile.dart';
import '../../theme/app_palette.dart';
import '../../theme/app_theme.dart';
import '../../utils/set_format.dart';
import '../../utils/units.dart';
import '../../utils/validators.dart';
import '../adaptive.dart' show AppIcons;
import '../barbell.dart';
import '../common.dart';
import '../exercise_details_sheet.dart';
import '../exercise_reorder.dart';
import '../feature_gate.dart';
import '../glass.dart';
import '../number_entry.dart';
import '../rest_plan_strip.dart';
import '../superset_tag.dart';
import '../session/session_actions.dart' show toggleExerciseUnit;
import '../session/set_labels.dart' show capitalized, setTypeColor;
import '../session/set_table.dart' show SetTable;
import '../session/set_type_sheet.dart';
import 'progression_sheet.dart';
import 'rep_range.dart';
import 'reps_presets_sheet.dart';
import 'routine_rest.dart';
import '../../l10n/l10n.dart';

/// Tells the lifter something from a card ("Keep at least one working
/// set."), with Undo when given; the screen places it. [of] is the draft
/// the Undo puts back into: the screen drops the Undo when that exercise
/// is removed.
typedef BuilderNotice = void Function(String message, {VoidCallback? undo, RoutineItemDraft? of});

/// One exercise of the routine builder, as the workout's card shows it
/// without ✓ or PREVIOUS (hevy-reference H16): the header, the note, the
/// rest row (H9), then SET · KG · REPS, one row per set, warm-ups first,
/// and "+ Add set".
///
/// - The SET cell opens the set-type sheet (H2's basic one: Warm-up,
///   Normal, Remove set), which is how warm-ups are added and taken away
///   (the old "Warm-up sets" stepper; `warmup_sets` counts the W rows).
///   Swiping a row left removes it, with Undo.
/// - A routine item has one target for all its working sets, so a value
///   tapped on any working row is set for every one of them, and the
///   dialog says so. Warm-up rows show the workout's 40–80% ramp of it.
/// - With `builderAdvanced`, the REPS header chooses a count or a range
///   (Hevy's "Rep Range", S44); a range shows as "8–12" in every row.
///   Without it a stored range still shows, read-only, and the header
///   says what it means and links to Advanced targets in Training
///   settings ([showHiddenRangeSheet]; hidden is not deleted).
/// - Weights show and are typed in [unit], the exercise's own when it has
///   one (`unit_override`, the cable stack in pounds), as its workout
///   card does. The KG header's ⇄ and the ⋮ menu's "Use lb for this
///   exercise" switch it here, before the workout ([toggleExerciseUnit],
///   the workout's own switch): it is the exercise's, every routine and
///   workout of it follows, so it is set at once, not with Save. The
///   targets stay stored in kg, so the same weight reads in the other unit.
/// - With `restControls`, the rest row opens the per-set rest sheet
///   ([showRoutineRestSheet]). Without (Beginners), the routine's rest is
///   the only control, and a card whose rest differs from it says so in a
///   read-only line that can show the values (hidden is not deleted).
/// - With `builderAdvanced`, "Progression: Auto" beside the rest row opens
///   the rule picker and the target RPE ([showProgressionSheet], roadmap
///   §4.3). Without, a rule of the item's own that moves it differently
///   from Auto shows read-only ("Rule: RPE @ 8"), with what it means and
///   the way to Advanced targets ([showHiddenRuleSheet]); both are saved
///   as they were.
class RoutineExerciseCard extends StatelessWidget {
  const RoutineExerciseCard({
    super.key,
    required this.draft,
    required this.exercise,
    required this.unit,
    required this.settingsUnit,
    this.unitFixed = false,
    required this.routineRest,
    this.keepsOwnRest = false,
    required this.onRemove,
    required this.onNotice,
    this.superset,
    this.onAddToSuperset,
    this.onLeaveSuperset,
    this.onReplace,
  });

  final RoutineItemDraft draft;
  final Exercise exercise;

  /// What its weights (and a run's distance) are shown and typed in: the
  /// exercise's own unit, else [settingsUnit].
  final WeightUnit unit;

  /// Settings' unit: switching back to it clears the exercise's own.
  final WeightUnit settingsUnit;

  /// [unit] is the routine's, not this phone's (a coach's client's): the
  /// exercise's own unit can't be switched here.
  final bool unitFixed;

  /// The routine's rest after each set (a Beginner's "Rest between sets"):
  /// a Beginner's card with another rest says it has its own.
  final int routineRest;

  /// A Beginner's exercise whose rest after each set is its own, which
  /// "Rest between sets" leaves as it is, even while the two times match:
  /// its card keeps saying so.
  final bool keepsOwnRest;
  final VoidCallback onRemove;
  final BuilderNotice onNotice;

  /// Its superset (logging.md §15.2): the card's rail and its pill under
  /// the name; null for none.
  final SupersetTag? superset;

  /// The ⋮ menu's "Add to superset" ("Add to Superset A" on a member);
  /// null hides it (no other exercise to pair with).
  final VoidCallback? onAddToSuperset;

  /// The ⋮ menu's "Remove from superset"; null hides it.
  final VoidCallback? onLeaveSuperset;

  /// The ⋮ menu's "Replace exercise", its first entry as the workout
  /// card's; null hides it.
  final VoidCallback? onReplace;

  /// The ⋮ sheet (Hevy's, hevy-reference §2.10 and §3.2): Replace exercise,
  /// Add to superset, Remove from superset, the unit, and Remove exercise
  /// in red.
  Future<void> _openMenu(BuildContext context) async {
    final tag = superset;
    // P8's set plan, behind Advanced targets: reps and loads set by set.
    final advanced = context.featureNow(Feature.builderAdvanced);
    final canPlan = advanced && exercise.tracking.usesReps;
    final choice = await showGlassSheet<VoidCallback>(
      context,
      builder: (ctx) {
        final p = ctx.palette;
        Widget row(VoidCallback action, IconData icon, String label, {Color? color}) => Material(
              type: MaterialType.transparency,
              child: ListTile(
                contentPadding: const EdgeInsets.symmetric(horizontal: AppSpacing.sm),
                minTileHeight: 56,
                leading: Icon(icon, color: color ?? p.textPrimary),
                title: Text(label, style: TextStyle(color: color ?? p.textPrimary, fontWeight: FontWeight.w600)),
                onTap: () => Navigator.pop(ctx, action),
              ),
            );
        final other = unit == WeightUnit.kg ? WeightUnit.lb : WeightUnit.kg;
        // Up to seven rows: at large text in landscape they scroll.
        return SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(exercise.displayName, style: Theme.of(ctx).textTheme.titleLarge),
              const SizedBox(height: AppSpacing.sm),
              if (onReplace case final replace?) row(replace, Icons.swap_horiz_rounded, tr('Replace exercise')),
              if (onAddToSuperset case final add?)
                row(add, Icons.link_rounded, tag == null ? tr('Add to superset') : tr('Add to {0}', [tag.label])),
              if (onLeaveSuperset case final leave?) row(leave, Icons.link_off_rounded, tr('Remove from superset')),
              if (canPlan && draft.plan == null)
                row(draft.startPlan, Icons.format_list_numbered_rounded, tr('Plan set by set')),
              if (draft.plan != null && advanced)
                row(draft.clearPlan, Icons.horizontal_rule_rounded, tr('Back to one target')),
              if (exercise.tracking.usesWeight && !unitFixed)
                row(() => toggleExerciseUnit(context, exercise, settingsUnit), Icons.swap_horiz_rounded,
                    tr('Use {0} for this exercise', [other.label])),
              row(onRemove, Icons.delete_outline_rounded, tr('Remove exercise'), color: p.dangerText),
            ],
          ),
        );
      },
    );
    choice?.call();
  }

  @override
  Widget build(BuildContext context) {
    final restControls = context.feature(Feature.restControls);
    final advanced = context.feature(Feature.builderAdvanced);
    final nextFallback = context.select<TrainingProfile, int?>((t) => t.restBeforeNextSeconds);
    // What Auto resolves to follows the level and the opt-in.
    context.select<TrainingProfile, (Object, bool?)>((t) => (t.effectiveLevel, t.suggestOwnRoutines));
    final training = context.read<TrainingProfile>();
    return ListenableBuilder(
      listenable: draft,
      builder: (context, _) => SupersetRail(
        tag: superset,
        child: GlassPanel(
          // Solid, as the workout's cards are (§7.1).
          blur: false,
          radius: AppRadii.md,
          padding: const EdgeInsets.fromLTRB(AppSpacing.md, AppSpacing.md, AppSpacing.md, AppSpacing.sm),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _Header(entry: draft.key, exercise: exercise, superset: superset, onMenu: () => _openMenu(context)),
              if (exercise.hasNotes)
                Padding(
                  padding: const EdgeInsets.only(top: AppSpacing.sm),
                  child: ExerciseNotesSummary(
                    exercise: exercise,
                    onTap: () => showExerciseDetails(context, exercise),
                  ),
                )
              else
                Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: TextButton.icon(
                    style: TextButton.styleFrom(padding: EdgeInsets.zero),
                    onPressed: () => showExerciseDetails(context, exercise),
                    icon: const Icon(Icons.edit_note_rounded, size: 20),
                    label: Text(tr('Add notes or single-side setup')),
                  ),
                ),
              if (restControls || advanced || hasOwnRule(draft, exercise, training))
                // Side by side while both fit, the rule at the end.
                Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    if (restControls) _RestRow(draft: draft, exercise: exercise, nextFallback: nextFallback),
                    // An item no rule moves (planned by time, or by a set
                    // plan) says so instead of offering one.
                    if ((advanced || hasOwnRule(draft, exercise, training)) &&
                        !ProgressionService.movesItem(draft.target))
                      _NoRuleLine(draft: draft, exercise: exercise)
                    else if (advanced)
                      _RuleRow(draft: draft, exercise: exercise)
                    else if (hasOwnRule(draft, exercise, training))
                      _HiddenRule(draft: draft, exercise: exercise),
                  ],
                ),
              if (!restControls && (keepsOwnRest || draft.hasCustomRest(routineRest)))
                _HiddenRestLine(draft: draft, exercise: exercise, nextFallback: nextFallback),
              if (draft.plan != null && (advanced || draft.trainingMaxKg != null))
                _TrainingMaxLine(
                  draft: draft,
                  unit: unit,
                  onTap: advanced ? () => _editTrainingMax(context) : null,
                ),
              _TargetTable(
                draft: draft,
                exercise: exercise,
                unit: unit,
                advanced: advanced,
                onSetType: (row) => _pickType(context, row),
                onRemove: (row) => _removeRow(context, row),
                onWeight: () => _editWeight(context),
                onReps: () => _editReps(context, advanced: advanced),
                onTime: () => _editTime(context),
                onDistance: () => _editDistance(context),
                onPlanWeight: (row) => _editPlanWeight(context, row),
                onPlanReps: (row) => _editPlanReps(context, row),
                onRepsMode: () => _pickRepsMode(context),
                onRangeInfo: () => _explainRange(context),
                onUnitTap: unitFixed ? null : () => toggleExerciseUnit(context, exercise, settingsUnit, offerUndo: true),
              ),
              _AddSetButton(
                exercise: exercise.displayName,
                onTap: draft.sets < RoutineItemDraft.maxSets ? draft.addSet : null,
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// "for all 3 sets", or nothing with one.
  String get _forAll => draft.sets == 1 ? '' : tr(' for all {0} sets', [draft.sets]);

  Future<void> _pickType(BuildContext context, _PlanRow row) async {
    final planned = row.warmup ? null : draft.plan?.forSet(row.index + 1);
    final choice = await showSetTypeSheet(
      context,
      current: row.warmup ? SetType.warmup : SetType.normal,
      setName: row.name,
      // A routine plans warm-ups and working sets; drop and failure sets
      // are the workout's (H2's basic sheet).
      full: false,
      amrap: planned?.amrap,
    );
    if (!context.mounted) return;
    if (choice is ToggleAmrapChoice && planned != null) {
      draft.setPlannedSet(
          row.index, PlannedSet(reps: planned.reps, percent: planned.percent, amrap: !planned.amrap));
      return;
    }
    final String? problem = switch (choice) {
      ChangeSetType(type: SetType.warmup) when !row.warmup => draft.toWarmup(row.index),
      ChangeSetType(type: SetType.normal) when row.warmup => draft.toWorking(row.index),
      RemoveSetChoice() => _removeRow(context, row),
      _ => null,
    };
    if (problem != null) onNotice(problem);
  }

  /// Takes [row] out, offering Undo; or says why not.
  String? _removeRow(BuildContext context, _PlanRow row) {
    final before = draft.rows;
    if (row.warmup) {
      draft.removeWarmup(row.index);
    } else {
      final problem = draft.removeSet(row.index);
      if (problem != null) return problem;
    }
    onNotice(tr('{0} of {1} removed', [capitalized(row.name), exercise.displayName]),
        undo: () => draft.restoreRows(before), of: draft);
    return null;
  }

  Future<void> _editWeight(BuildContext context) async {
    final initial = unit.fromKg(draft.weightKg);
    final value = await showNumberEntry(
      context,
      title: tr('Weight{0}', [_forAll]),
      initial: initial,
      kind: NumberKind.decimal,
      min: 0,
      max: Validators.maxWeight,
      suffix: unit.label,
    );
    // The untouched value comes back as it was: converting it would drift
    // in pounds.
    if (value == null || value == initial) return;
    draft.setWeight(unit.toKg(value.toDouble()));
  }

  /// A hold's or a run's time for every working set (logging.md §14.3).
  Future<void> _editTime(BuildContext context) async {
    final cardio = exercise.tracking == ExerciseTracking.cardio;
    final value = await showNumberEntry(
      context,
      title: tr('Time{0}', [_forAll]),
      initial: draft.seconds ?? 0,
      kind: NumberKind.duration,
      // A run may go by its distance alone.
      min: cardio && draft.metres != null ? 0 : 1,
      max: cardio ? ExerciseTracking.maxDurationSeconds : ActiveSessionController.maxHoldSeconds,
    );
    if (value != null) draft.setSeconds(value.toInt());
  }

  /// A run's distance for every working set, in km or mi.
  Future<void> _editDistance(BuildContext context) async {
    final value = await showNumberEntry(
      context,
      title: tr('Distance{0}', [_forAll]),
      initial: distanceIn(draft.metres ?? 0, unit),
      kind: NumberKind.decimal,
      // A run may go by its time alone.
      min: 0,
      max: distanceIn(ExerciseTracking.maxDistanceM, unit),
      suffix: distanceUnitLabel(unit),
    );
    if (value == null) return;
    if (value == 0 && draft.seconds == null) {
      onNotice(tr('Keep a time or a distance for {0}.', [exercise.displayName]));
      return;
    }
    draft.setMetres(value == 0 ? null : metersFrom(value.toDouble(), unit));
  }

  /// A plan's working set: its share of the training max when there is
  /// one ("% of training max"), else the item's weight for every set.
  Future<void> _editPlanWeight(BuildContext context, _PlanRow row) async {
    final planned = draft.plan?.forSet(row.index + 1);
    if (planned == null) return;
    if (draft.trainingMaxKg == null) return _editWeight(context);
    final value = await showNumberEntry(
      context,
      title: tr('{0}: % of training max', [capitalized(row.name)]),
      initial: planned.percent ?? 0,
      kind: NumberKind.decimal,
      min: 0,
      max: SetPlan.maxPercent,
      suffix: '%',
    );
    if (value == null) return;
    draft.setPlannedSet(row.index,
        PlannedSet(reps: planned.reps, percent: value == 0 ? null : value.toDouble(), amrap: planned.amrap));
  }

  /// A plan's working set's own reps.
  Future<void> _editPlanReps(BuildContext context, _PlanRow row) async {
    final planned = draft.plan?.forSet(row.index + 1);
    if (planned == null) return;
    final value = await showNumberEntry(
      context,
      title: planned.amrap ? tr('{0}: at least how many reps', [capitalized(row.name)]) : tr('Reps, {0}', [row.name]),
      initial: planned.reps,
      kind: NumberKind.integer,
      min: 1,
      max: Validators.maxCount,
    );
    if (value == null) return;
    draft.setPlannedSet(row.index, PlannedSet(reps: value.toInt(), percent: planned.percent, amrap: planned.amrap));
  }

  /// What the plan's percentages are of. 0 clears it (the sets then go by
  /// the item's weight).
  Future<void> _editTrainingMax(BuildContext context) async {
    final now = draft.trainingMaxKg;
    final value = await showNumberEntry(
      context,
      title: tr('Training max, {0}', [exercise.displayName]),
      initial: now == null ? 0 : unit.fromKg(now),
      kind: NumberKind.decimal,
      min: 0,
      max: Validators.maxWeight,
      suffix: unit.label,
    );
    if (value == null || (now != null && value == unit.fromKg(now))) return;
    draft.setTrainingMax(value == 0 ? null : unit.toKg(value.toDouble()));
  }

  /// The reps cell: the presets sheet (owner, 12 Oct), then what it chose.
  Future<void> _editReps(BuildContext context, {required bool advanced}) async {
    final pick = await showRepsPresetSheet(
      context,
      title: tr('Reps{0}', [_forAll]),
      exerciseName: exercise.displayName,
      reps: draft.reps,
      repsMax: draft.hasRange ? draft.repsMax : null,
      advanced: advanced,
      canPlan: exercise.tracking.usesReps && draft.plan == null,
    );
    if (!context.mounted) return;
    switch (pick) {
      // A Beginner's hidden range keeps its top, as typed reps do.
      case RepsCount(:final reps):
        advanced ? draft.setRange(reps, null) : draft.setReps(reps);
      case RepsRange(:final from, :final to):
        draft.setRange(from, to);
      case RepsSchemePick(:final scheme):
        draft.applyScheme(
            sets: scheme.sets, reps: scheme.reps, repsMax: scheme.repsMax, perSet: scheme.perSet);
      case RepsPerSet():
        draft.startPlan();
      case RepsOtherRange():
        await _editRange(context);
      case RepsTyped():
        await _typeReps(context, advanced: advanced);
      // The builder stays open underneath, edits and all; with ranges on,
      // the sheet opens again with them.
      case RepsOpenSettings():
        await openTrainingSettings(context, focus: Feature.builderAdvanced);
        if (context.mounted && context.featureNow(Feature.builderAdvanced)) {
          await _editReps(context, advanced: true);
        }
      case null:
        break;
    }
  }

  Future<void> _typeReps(BuildContext context, {required bool advanced}) async {
    if (advanced && draft.hasRange) return _editRange(context);
    final value = await showNumberEntry(
      context,
      title: tr('Reps{0}', [_forAll]),
      initial: draft.reps,
      kind: NumberKind.integer,
      min: 1,
      max: Validators.maxCount,
    );
    if (value != null) draft.setReps(value.toInt());
  }

  Future<void> _editRange(BuildContext context) async {
    final reps = draft.reps;
    final range = await showRepRangeEntry(
      context,
      title: tr('Rep range{0}', [_forAll]),
      from: reps,
      to: draft.hasRange ? draft.repsMax! : math.min(reps + 4, Validators.maxCount),
    );
    if (range != null) draft.setRange(range.from, range.to);
  }

  /// A range the lifter can't edit here (no `builderAdvanced`): what it
  /// means, and the way to Advanced targets. The builder stays open
  /// underneath, edits and all.
  Future<void> _explainRange(BuildContext context) async {
    final open = await showHiddenRangeSheet(
      context,
      exerciseName: exercise.displayName,
      from: draft.reps,
      to: draft.repsMax!,
    );
    if (open == true && context.mounted) {
      await openTrainingSettings(context, focus: Feature.builderAdvanced);
    }
  }

  Future<void> _pickRepsMode(BuildContext context) async {
    final mode = await showRepsModeSheet(
      context,
      current: draft.hasRange ? RepsMode.range : RepsMode.fixed,
      exerciseName: exercise.displayName,
    );
    if (!context.mounted) return;
    switch (mode) {
      case RepsMode.range:
        await _editRange(context);
      case RepsMode.fixed:
        draft.setRange(draft.reps, null);
      case null:
        break;
    }
  }
}

/// The drag handle, the thumbnail (the exercise's details), the name with
/// its muscle, equipment and superset pill, and ⋮ (Replace exercise, Add to
/// superset, Remove from superset, Remove exercise: Hevy's builder,
/// hevy-reference §2.10). A
/// drag on the handle, or a long press anywhere on the header, moves the
/// card ([ExerciseReorderHost]).
class _Header extends StatelessWidget {
  const _Header({required this.entry, required this.exercise, required this.superset, required this.onMenu});

  /// The card's place among the screen's [ReorderEntry]s.
  final Key entry;
  final Exercise exercise;
  final SupersetTag? superset;
  final VoidCallback onMenu;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return ReorderGrip(
      entry: entry,
      child: _row(context, p),
    );
  }

  Widget _row(BuildContext context, AppPalette p) {
    return Row(
      children: [
        ReorderHandle(entry: entry, name: exercise.displayName),
        // It opens the details (demo, machine photo), as the workout card's.
        Semantics(
          button: true,
          label: tr('Details for {0}', [exercise.displayName]),
          excludeSemantics: true,
          onTap: () => showExerciseDetails(context, exercise),
          child: GestureDetector(
            onTap: () => showExerciseDetails(context, exercise),
            child: ExerciseThumb(exercise: exercise, showCameraBadge: true),
          ),
        ),
        const SizedBox(width: AppSpacing.md),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Two lines once text is scaled at all, as the workout card's (F223).
              Text(exercise.displayName,
                  maxLines: MediaQuery.textScalerOf(context).scale(1) > 1.0 ? 2 : 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
              const SizedBox(height: 3),
              // Wraps at large text rather than overflowing.
              Wrap(
                spacing: 10,
                runSpacing: 2,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  if (superset case final tag?) SupersetPill(tag: tag),
                  MuscleTag(exercise.muscleGroup),
                  Text(exercise.displayEquipment, style: TextStyle(color: p.textTertiary, fontSize: 13)),
                ],
              ),
            ],
          ),
        ),
        IconButton(
          tooltip: tr('Options for {0}', [exercise.displayName]),
          constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
          icon: Icon(AppIcons.more, color: p.textSecondary),
          onPressed: onMenu,
        ),
      ],
    );
  }
}

/// The card's rest row (hevy-reference H9) as the workout's card has it:
/// "Rest 2:00", "Rest 2:00 · 2 custom" or "Rest off" in accent, a 48 dp
/// text button that opens the per-set rest sheet.
class _RestRow extends StatelessWidget {
  const _RestRow({required this.draft, required this.exercise, required this.nextFallback});
  final RoutineItemDraft draft;
  final Exercise exercise;
  final int? nextFallback;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final text = restSummary(draft.rest, draft.sets);
    void open() => showRoutineRestSheet(context, draft, exerciseName: exercise.displayName, nextFallback: nextFallback);
    return _LineButton(
      icon: Icons.hourglass_bottom_rounded,
      text: text,
      semanticLabel: tr('{0}, change', [text.replaceAll(' · ', ', ')]),
      onTap: open,
      color: p.accentText,
      iconColor: p.accent,
    );
  }
}

/// One of the card's accent text buttons under the header (H9's rest row,
/// the Progression row): an icon and one line, 48 dp tall.
class _LineButton extends StatelessWidget {
  const _LineButton({
    required this.icon,
    required this.text,
    required this.semanticLabel,
    required this.onTap,
    required this.color,
    required this.iconColor,
  });

  final IconData icon;
  final String text;
  final String semanticLabel;
  final VoidCallback onTap;
  final Color color;
  final Color iconColor;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: semanticLabel,
      onTap: onTap,
      excludeSemantics: true,
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(AppRadii.sm),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 48, minWidth: 48),
            child: Padding(
              padding: const EdgeInsetsDirectional.only(end: 6),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(icon, size: 15, color: iconColor),
                  const SizedBox(width: 4),
                  Flexible(
                    child: Text(
                      text,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontWeight: FontWeight.w600, fontSize: 13, color: color),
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

/// "Progression: Auto" (`builderAdvanced`, roadmap §4.3; levels doc §9.4):
/// the item's rule and its target RPE ("RPE @ 8"); a tap opens the picker.
class _RuleRow extends StatelessWidget {
  const _RuleRow({required this.draft, required this.exercise});
  final RoutineItemDraft draft;
  final Exercise exercise;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return _LineButton(
      icon: Icons.trending_up_rounded,
      text: tr('Progression: {0}', [progressionSummary(draft.rule, draft.targetRpe)]),
      semanticLabel: tr('Progression for {0}: {1}, change', [exercise.displayName, spokenProgression(draft.rule, draft.targetRpe)]),
      onTap: () => showProgressionSheet(context, draft, exercise: exercise),
      color: p.accentText,
      iconColor: p.accent,
    );
  }
}

/// In place of the Progression row for an item no rule moves
/// (`ProgressionService.movesItem`): "Progression: follows its set plan"
/// (P8's 5/3/1 or GZCLP, whose loads the plan sets) or "Progression: none
/// for timed sets yet" (planned by time or distance, which progression
/// doesn't move until the tracking UI). Read-only: a rule picked here would
/// never suggest anything.
class _NoRuleLine extends StatelessWidget {
  const _NoRuleLine({required this.draft, required this.exercise});
  final RoutineItemDraft draft;
  final Exercise exercise;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final why = draft.target.setPlan != null ? tr('follows its set plan') : tr('none for timed sets yet');
    return Semantics(
      label: tr('Progression for {0}: {1}', [exercise.displayName, why]),
      excludeSemantics: true,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 48),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.trending_flat_rounded, size: 15, color: p.textSecondary),
            const SizedBox(width: 4),
            Flexible(
              child: Text(
                tr('Progression: {0}', [why]),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontWeight: FontWeight.w600, fontSize: 13, color: p.textSecondary),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Without `builderAdvanced` (a Beginner's builder), a rule of the item's
/// own that moves it differently from Auto: "Rule: RPE @ 8", read-only
/// (roadmap §4.9's builder, §4.11), and a tap says what it means and how to
/// change it ([showHiddenRuleSheet]). The target RPE shows with a rule
/// that goes by it.
class _HiddenRule extends StatelessWidget {
  const _HiddenRule({required this.draft, required this.exercise});
  final RoutineItemDraft draft;
  final Exercise exercise;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final rule = draft.rule!;
    final rpe = rule == ProgressionRule.rpe || rule == ProgressionRule.topSet ? draft.targetRpe : null;
    Future<void> open() async {
      final change = await showHiddenRuleSheet(context,
          exerciseName: exercise.displayName, rule: rule, targetRpe: draft.targetRpe);
      if (change == true && context.mounted) {
        await openTrainingSettings(context, focus: Feature.builderAdvanced);
      }
    }

    return Semantics(
      button: true,
      label: tr('Rule for {0}: {1}. About this rule', [exercise.displayName, spokenProgression(rule, rpe)]),
      onTap: open,
      excludeSemantics: true,
      child: InkWell(
        onTap: open,
        borderRadius: BorderRadius.circular(AppRadii.pill),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 48),
          child: Center(
            widthFactor: 1,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              decoration: BoxDecoration(
                color: p.glassFill,
                borderRadius: BorderRadius.circular(AppRadii.pill),
                border: Border.all(color: p.glassBorder),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Flexible(
                    child: Text(
                      tr('Rule: {0}', [progressionSummary(rule, rpe)]),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: p.textSecondary, fontSize: 13, fontWeight: FontWeight.w600),
                    ),
                  ),
                  const SizedBox(width: 4),
                  Icon(Icons.info_outline_rounded, size: 14, color: p.textSecondary),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A Beginner's line for an exercise whose rest isn't the routine's
/// (roadmap §3.8): "Custom rest on this exercise · Show", which shows its
/// boxes read-only and a link to the Rest controls switch in Training
/// settings. Saving keeps them as they are.
class _HiddenRestLine extends StatelessWidget {
  const _HiddenRestLine({required this.draft, required this.exercise, required this.nextFallback});
  final RoutineItemDraft draft;
  final Exercise exercise;
  final int? nextFallback;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return ValueListenableBuilder<bool>(
      valueListenable: draft.restShown,
      builder: (context, shown, _) {
        void toggle() => draft.restShown.value = !shown;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Icon(Icons.hourglass_bottom_rounded, size: 15, color: p.textSecondary),
                const SizedBox(width: 4),
                Expanded(
                  child: Text(tr('Custom rest on this exercise'),
                      style: TextStyle(color: p.textSecondary, fontSize: 13, fontWeight: FontWeight.w600)),
                ),
                Semantics(
                  button: true,
                  expanded: shown,
                  label: tr('{0} the custom rest on {1}', [shown ? tr('Hide') : tr('Show'), exercise.displayName]),
                  onTap: toggle,
                  excludeSemantics: true,
                  child: TextButton(onPressed: toggle, child: Text(shown ? tr('Hide') : tr('Show'))),
                ),
              ],
            ),
            if (shown) ...[
              RestPlanStrip(plan: draft.rest, sets: draft.sets, nextFallback: nextFallback),
              const SizedBox(height: AppSpacing.xs),
              Text(tr('These stay as they are when you save.'),
                  style: TextStyle(color: p.textSecondary, fontSize: 12.5)),
              // The way to edit them (roadmap §4.1 rule 3's "Show" link):
              // Training settings, on the Rest controls switch. The builder
              // stays open underneath, edits and all.
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: Semantics(
                  button: true,
                  label: tr('Change rest per exercise in Training settings'),
                  onTap: () => openTrainingSettings(context, focus: Feature.restControls),
                  excludeSemantics: true,
                  child: TextButton(
                    onPressed: () => openTrainingSettings(context, focus: Feature.restControls),
                    child: Text(tr('Change in Training settings')),
                  ),
                ),
              ),
            ],
          ],
        );
      },
    );
  }
}

/// One row of the [_TargetTable].
class _PlanRow {
  const _PlanRow({
    required this.token,
    required this.warmup,
    required this.index,
    required this.label,
    required this.name,
  });

  final Object token;
  final bool warmup;

  /// Its place among the warm-ups, or among the working sets (0-based).
  final int index;

  /// What the SET cell shows: W, or the working set's number.
  final String label;

  /// "warm-up 2", "set 3".
  final String name;
}

/// SET · KG · REPS (H16): the workout's table without PREVIOUS or ✓, one
/// 48 dp row per set, warm-ups first, striped as the workout's are.
class _TargetTable extends StatelessWidget {
  const _TargetTable({
    required this.draft,
    required this.exercise,
    required this.unit,
    required this.advanced,
    required this.onSetType,
    required this.onRemove,
    required this.onWeight,
    required this.onReps,
    required this.onRepsMode,
    required this.onRangeInfo,
    required this.onTime,
    required this.onDistance,
    required this.onPlanWeight,
    required this.onPlanReps,
    required this.onUnitTap,
  });

  final RoutineItemDraft draft;

  /// The KG header's ⇄: the exercise's weights in the other unit; none
  /// when the unit is fixed.
  final VoidCallback? onUnitTap;

  /// A set plan's own set: its load and its reps.
  final ValueChanged<_PlanRow> onPlanWeight;
  final ValueChanged<_PlanRow> onPlanReps;
  final Exercise exercise;
  final WeightUnit unit;

  /// A hold's or a run's time and distance (logging.md §14.3).
  final VoidCallback onTime;
  final VoidCallback onDistance;

  /// `builderAdvanced`: the REPS header chooses a count or a range.
  final bool advanced;
  final ValueChanged<_PlanRow> onSetType;
  final String? Function(_PlanRow row) onRemove;
  final VoidCallback onWeight;
  final VoidCallback onReps;
  final VoidCallback onRepsMode;

  /// Without [advanced], what the REPS header does for a stored range.
  final VoidCallback onRangeInfo;

  @override
  Widget build(BuildContext context) {
    final warmups = draft.warmupTokens;
    final work = draft.workTokens;
    final rows = [
      for (var i = 0; i < warmups.length; i++)
        _PlanRow(token: warmups[i], warmup: true, index: i, label: tr('W'), name: tr('warm-up {0}', [i + 1])),
      for (var i = 0; i < work.length; i++)
        _PlanRow(token: work[i], warmup: false, index: i, label: '${i + 1}', name: tr('set {0}', [i + 1])),
    ];
    // The workout's ramp for these targets (the same rule as its rows').
    final target = draft.target;
    final ramp = PrefillPolicy.warmupRamp(warmups.length);
    final floorKg = ActiveSessionController.emptyBarKg(exercise, unit);
    DraftSeed warmup(int i) => PrefillPolicy.seedFor(
          slot: SetSlot(setNumber: i + 1, type: SetType.warmup, ordinal: i + 1),
          target: target,
          plannedWarmups: warmups.length,
          unit: unit,
          prefillFrom: PrefillFrom.routineTarget,
          floorKg: floorKg,
        );
    return Padding(
      padding: const EdgeInsets.only(top: AppSpacing.xs),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _HeaderRow(
            unit: unit,
            exercise: exercise.displayName,
            onUnitTap: exercise.tracking.usesWeight ? onUnitTap : null,
            tracking: exercise.tracking,
            // A set plan says each set's reps: no range over it.
            onRepsMode: advanced && exercise.tracking.usesReps && draft.plan == null ? onRepsMode : null,
            onRangeInfo: !advanced && draft.hasRange ? onRangeInfo : null,
          ),
          if (!exercise.tracking.usesReps)
            for (var i = 0; i < rows.length; i++)
              _TimedRow(
                key: ObjectKey(rows[i].token),
                row: rows[i],
                striped: i.isOdd,
                canRemove: rows[i].warmup || draft.sets > 1,
                table: this,
                warmupKg: rows[i].warmup ? warmup(i).weightKg : null,
              )
          else
          for (var i = 0; i < rows.length; i++)
            if (!rows[i].warmup && target.setPlan?.forSet(rows[i].index + 1) != null)
              _planRow(rows[i], i.isOdd, target)
            else
            _Row(
              key: ObjectKey(rows[i].token),
              row: rows[i],
              striped: i.isOdd,
              canRemove: rows[i].warmup || draft.sets > 1,
              weight: rows[i].warmup
                  ? unit.format(warmup(i).weightKg, withUnit: false)
                  : unit.format(draft.weightKg, withUnit: false),
              reps: rows[i].warmup ? '${warmup(i).reps}' : draft.repsLabel,
              share: rows[i].warmup ? ramp[i] : null,
              unit: unit,
              table: this,
            ),
        ],
      ),
    );
  }
}

extension on _TargetTable {
  /// A working set of a set plan: its load (with its share of the training
  /// max under it) and its reps ("5+"), each its own to change.
  Widget _planRow(_PlanRow row, bool striped, RoutineExercise target) {
    final planned = PrefillPolicy.plannedFor(target, row.index + 1, unit)!;
    final percent = target.setPlan!.forSet(row.index + 1)!.percent;
    return _Row(
      key: ObjectKey(row.token),
      row: row,
      striped: striped,
      canRemove: draft.sets > 1,
      weight: unit.format(planned.weightKg, withUnit: false),
      weightCaption: planned.fromMax ? '${formatNumber(percent!)}%' : null,
      reps: planned.amrap ? '${planned.reps}+' : '${planned.reps}',
      share: null,
      unit: unit,
      table: this,
      onWeightTap: () => onPlanWeight(row),
      onRepsTap: () => onPlanReps(row),
    );
  }
}

/// "Training max 100 kg" over a set plan's table (P8): what its
/// percentages are of, changed by a tap behind Advanced targets.
class _TrainingMaxLine extends StatelessWidget {
  const _TrainingMaxLine({required this.draft, required this.unit, this.onTap});

  final RoutineItemDraft draft;
  final WeightUnit unit;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final tm = draft.trainingMaxKg;
    final text = tm == null ? tr('Training max: none') : tr('Training max {0}', [unit.format(tm)]);
    return Semantics(
      button: onTap != null,
      label: text,
      onTap: onTap,
      onTapHint: onTap == null ? null : tr('change it'),
      excludeSemantics: true,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(AppRadii.sm),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 48),
          child: Row(
            children: [
              Icon(Icons.trending_up_rounded, size: 18, color: p.textSecondary),
              const SizedBox(width: AppSpacing.sm),
              Expanded(child: Text(text, style: TextStyle(color: p.textPrimary, fontWeight: FontWeight.w600))),
              if (onTap != null) Text(tm == null ? tr('Add') : tr('Change'), style: TextStyle(color: p.accentText, fontWeight: FontWeight.w700)),
            ],
          ),
        ),
      ),
    );
  }
}

class _HeaderRow extends StatelessWidget {
  const _HeaderRow({
    required this.unit,
    required this.exercise,
    required this.onRepsMode,
    required this.onRangeInfo,
    this.onUnitTap,
    this.tracking = ExerciseTracking.weightReps,
  });
  final WeightUnit unit;
  final String exercise;

  /// Which columns: +KG / −KG for added weight and assistance, TIME for a
  /// hold, KM and TIME for a run.
  final ExerciseTracking tracking;

  /// Opens the REPS header's sheet (Reps or Rep range).
  final VoidCallback? onRepsMode;

  /// Without [onRepsMode], for a range shown read-only: what it means and
  /// the way to change it. Both null keep the header a label.
  final VoidCallback? onRangeInfo;

  /// The KG header's tap, as the workout's (`SetTable.onUnitTap`): the
  /// exercise's weights in the other unit. Eyes only; the ⋮ menu has the
  /// full-size switch. Null leaves it a label.
  final VoidCallback? onUnitTap;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final style = TextStyle(
      color: p.textSecondary,
      fontSize: 11.5,
      fontWeight: FontWeight.w700,
      letterSpacing: 0.6,
    );
    Widget label(String text) => FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(text, maxLines: 1, style: style),
        );
    final mode = onRepsMode;
    final info = onRangeInfo;
    final (VoidCallback, String, Widget)? reps = mode != null
        ? (
            mode,
            tr('Reps or a rep range for {0}', [exercise]),
            Icon(Icons.arrow_drop_down_rounded, size: 18, color: p.textSecondary),
          )
        : info != null
            ? (
                info,
                tr('About the rep range for {0}', [exercise]),
                Padding(
                  padding: const EdgeInsetsDirectional.only(start: 3),
                  child: Icon(Icons.info_outline_rounded, size: 14, color: p.textSecondary),
                ),
              )
            : null;
    final kg = unit.label.toUpperCase();
    final first = switch (tracking) {
      ExerciseTracking.weightReps => kg,
      ExerciseTracking.assisted => '−$kg',
      ExerciseTracking.cardio => distanceUnitLabel(unit).toUpperCase(),
      _ => '+$kg',
    };
    // With Hevy's ⇄ before it, as the workout's header (hevy-reference
    // §2.3); a run's distance has no switch.
    final unitTap = tracking == ExerciseTracking.cardio ? null : onUnitTap;
    final Widget weightLabel = unitTap == null
        ? Center(child: label(first))
        : GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: unitTap,
            child: Center(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  Icon(Icons.swap_horiz_rounded, size: 13, color: p.textSecondary),
                  const SizedBox(width: 2),
                  Text(first, maxLines: 1, style: style),
                ]),
              ),
            ),
          );
    if (!tracking.usesReps) {
      return ExcludeSemantics(
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Row(
            children: [
              SizedBox(width: SetTable.setWidth, child: Center(child: label(tr('SET')))),
              Expanded(child: weightLabel),
              Expanded(child: Center(child: label(tr('TIME')))),
            ],
          ),
        ),
      );
    }
    return Row(
      children: [
        // The rows carry their own labels; these are for eyes only.
        ExcludeSemantics(child: SizedBox(width: SetTable.setWidth, child: Center(child: label(tr('SET'))))),
        Expanded(child: ExcludeSemantics(child: weightLabel)),
        Expanded(
          child: reps == null
              ? ExcludeSemantics(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    child: Center(child: label(tr('REPS'))),
                  ),
                )
              : Semantics(
                  button: true,
                  label: reps.$2,
                  onTap: reps.$1,
                  excludeSemantics: true,
                  child: InkWell(
                    onTap: reps.$1,
                    borderRadius: BorderRadius.circular(AppRadii.sm),
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(minHeight: 48),
                      child: Center(
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [Flexible(child: label(tr('REPS'))), reps.$3],
                        ),
                      ),
                    ),
                  ),
                ),
        ),
      ],
    );
  }
}

/// One set: its SET cell, then its weight and reps. Swiping it left
/// removes it (not the only working set).
class _Row extends StatelessWidget {
  const _Row({
    super.key,
    required this.row,
    required this.striped,
    required this.canRemove,
    required this.weight,
    required this.reps,
    required this.share,
    required this.unit,
    required this.table,
    this.weightCaption,
    this.onWeightTap,
    this.onRepsTap,
  });

  final _PlanRow row;
  final bool striped;
  final bool canRemove;
  final String weight;
  final String reps;

  /// Under the weight: a plan set's share of the training max ("85%").
  final String? weightCaption;

  /// A plan set's own taps; null for the item's (every set's).
  final VoidCallback? onWeightTap;
  final VoidCallback? onRepsTap;

  /// A warm-up's share of the working weight (0.4); null for a working
  /// set.
  final double? share;
  final WeightUnit unit;
  final _TargetTable table;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final name = capitalized(row.name);
    final unitName = spokenWeightUnit(unit);
    final content = ColoredBox(
      color: SetTable.rowColor(p, logged: false, striped: striped),
      child: Row(
        children: [
          SizedBox(width: SetTable.setWidth, child: _setCell(context)),
          if (share case final share?)
            Expanded(
              flex: 2,
              child: Semantics(
                container: true,
                label: tr('{0}, {1}% of the working weight: {2} {3} for {4} reps', [name, (share * 100).round(), weight, unitName, reps]),
                excludeSemantics: true,
                child: Row(
                  children: [
                    Expanded(child: _value(context, weight, strong: false, caption: '${(share * 100).round()}%')),
                    Expanded(child: _value(context, reps, strong: false)),
                  ],
                ),
              ),
            )
          else ...[
            Expanded(
              child: _button(
                label: tr('{0} weight', [name]),
                value: weightCaption == null
                    ? spokenWeight(weight, unit)
                    : tr('{0} {1}, {2} of the training max', [weight, unitName, weightCaption]),
                onTap: onWeightTap ?? table.onWeight,
                child: _value(context, weight, strong: true, caption: weightCaption),
              ),
            ),
            Expanded(
              child: _button(
                label: tr('{0} reps', [name]),
                value: reps.endsWith('+') ? tr('{0} or more', [reps.substring(0, reps.length - 1)]) : reps,
                onTap: onRepsTap ?? table.onReps,
                child: _value(context, reps, strong: true),
              ),
            ),
          ],
        ],
      ),
    );
    if (!canRemove) return content;
    return Dismissible(
      key: ObjectKey(row.token),
      direction: DismissDirection.endToStart,
      background: Container(
        alignment: AlignmentDirectional.centerEnd,
        padding: const EdgeInsetsDirectional.only(end: 16),
        color: p.danger.withValues(alpha: 0.3),
        child: Icon(Icons.delete_outline_rounded, color: p.dangerText),
      ),
      onDismissed: (_) => table.onRemove(row),
      child: Semantics(
        container: true,
        customSemanticsActions: {
          CustomSemanticsAction(label: tr('Delete {0}', [row.name])): () => table.onRemove(row),
        },
        child: content,
      ),
    );
  }

  Widget _setCell(BuildContext context) {
    final p = context.palette;
    final name = capitalized(row.name);
    void open() => table.onSetType(row);
    return Semantics(
      container: true,
      button: true,
      label: tr('{0}. Change set type', [row.warmup ? name : tr('{0}, normal', [name])]),
      onTap: open,
      excludeSemantics: true,
      child: InkWell(
        onTap: open,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: SetTable.rowHeight),
          child: Center(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                row.label,
                maxLines: 1,
                style: AppType.numeral(
                  20,
                  color: row.warmup ? setTypeColor(SetType.warmup, p) : p.textPrimary,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// A value cell's text: the plan's own values in full, a warm-up's
  /// (worked out from them) in secondary, with its share under it.
  Widget _value(BuildContext context, String text, {required bool strong, String? caption}) {
    final p = context.palette;
    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: SetTable.rowHeight),
      child: Center(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4),
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  text,
                  maxLines: 1,
                  // A plan's "5+" reads "5+" in Arabic too, not "+5" (F257).
                  textDirection: text.endsWith('+') ? TextDirection.ltr : null,
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: strong ? FontWeight.w600 : FontWeight.w400,
                    color: strong ? p.textPrimary : p.textSecondary,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
                if (caption != null)
                  Text(
                    caption,
                    maxLines: 1,
                    style: TextStyle(
                      fontSize: 11.5,
                      height: 1.1,
                      fontWeight: FontWeight.w600,
                      color: p.textSecondary,
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _button({
    required String label,
    required String value,
    required VoidCallback onTap,
    required Widget child,
  }) =>
      Semantics(
        container: true,
        button: true,
        label: label,
        value: value,
        onTap: onTap,
        onTapHint: tr('change it for every set'),
        excludeSemantics: true,
        child: InkWell(onTap: onTap, child: child),
      );
}

/// One set of a hold or a run (logging.md §14.3): its SET cell, then the
/// added weight (a hold) or the distance (a run), then the time. Every
/// working set shares the item's targets; a warm-up shows them in
/// secondary, at the ramp's weight.
class _TimedRow extends StatelessWidget {
  const _TimedRow({
    super.key,
    required this.row,
    required this.striped,
    required this.canRemove,
    required this.table,
    this.warmupKg,
  });

  final _PlanRow row;
  final bool striped;
  final bool canRemove;
  final _TargetTable table;

  /// A warm-up's weight from the ramp; null for a working set.
  final double? warmupKg;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final draft = table.draft;
    final unit = table.unit;
    final cardio = table.exercise.tracking == ExerciseTracking.cardio;
    final name = capitalized(row.name);
    final seconds = draft.seconds;
    final metres = draft.metres;
    final time = seconds == null ? '–' : formatClock(seconds);
    final first = cardio
        ? (metres == null ? '–' : formatDistanceValue(metres, unit))
        : unit.format(warmupKg ?? draft.weightKg, withUnit: false);
    final firstSpoken = cardio
        ? (metres == null ? tr('none') : '$first ${spokenDistanceUnit(unit)}')
        : tr('{0} {1} added', [first, spokenWeightUnit(unit)]);
    final timeSpoken = seconds == null ? tr('none') : spokenTime(seconds);
    final warm = row.warmup;
    // Reuses the reps table's cells, so both read alike.
    final cells = _Row(
      row: row,
      striped: striped,
      canRemove: false,
      weight: first,
      reps: time,
      share: null,
      unit: unit,
      table: table,
    );
    final content = ColoredBox(
      color: SetTable.rowColor(p, logged: false, striped: striped),
      child: Row(
        children: [
          SizedBox(width: SetTable.setWidth, child: cells._setCell(context)),
          if (warm)
            Expanded(
              flex: 2,
              child: Semantics(
                container: true,
                label: tr('{0}: {1}, {2}', [name, firstSpoken, timeSpoken]),
                excludeSemantics: true,
                child: Row(
                  children: [
                    Expanded(child: cells._value(context, first, strong: false)),
                    Expanded(child: cells._value(context, time, strong: false)),
                  ],
                ),
              ),
            )
          else ...[
            Expanded(
              child: cells._button(
                label: cardio ? tr('{0} distance', [name]) : tr('{0} added weight', [name]),
                value: firstSpoken,
                onTap: cardio ? table.onDistance : table.onWeight,
                child: cells._value(context, first, strong: true),
              ),
            ),
            Expanded(
              child: cells._button(
                label: tr('{0} time', [name]),
                value: timeSpoken,
                onTap: table.onTime,
                child: cells._value(context, time, strong: true),
              ),
            ),
          ],
        ],
      ),
    );
    if (!canRemove) return content;
    return Dismissible(
      key: ObjectKey(row.token),
      direction: DismissDirection.endToStart,
      background: Container(
        alignment: AlignmentDirectional.centerEnd,
        padding: const EdgeInsetsDirectional.only(end: 16),
        color: p.danger.withValues(alpha: 0.3),
        child: Icon(Icons.delete_outline_rounded, color: p.dangerText),
      ),
      onDismissed: (_) => table.onRemove(row),
      child: Semantics(
        container: true,
        customSemanticsActions: {
          CustomSemanticsAction(label: tr('Delete {0}', [row.name])): () => table.onRemove(row),
        },
        child: content,
      ),
    );
  }
}

/// Hevy's grey "+ Add set" pill under the table, as the workout's card
/// has it.
class _AddSetButton extends StatelessWidget {
  const _AddSetButton({required this.exercise, required this.onTap});
  final String exercise;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final enabled = onTap != null;
    final color = enabled ? p.textPrimary : p.textDisabled;
    return Semantics(
      button: true,
      enabled: enabled,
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
              decoration: BoxDecoration(
                color: p.glassFillStrong,
                borderRadius: BorderRadius.circular(AppRadii.pill),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.add_rounded, size: 18, color: color),
                  const SizedBox(width: 4),
                  Flexible(
                    child: Text(tr('Add set'),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontWeight: FontWeight.w600, color: color)),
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
