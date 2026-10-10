import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../../config/rest_limits.dart';
import '../../models/exercise.dart';
import '../../models/experience_level.dart';
import '../../models/feature.dart';
import '../../services/rest_resolver.dart';
import '../../state/active_session_controller.dart';
import '../../state/library_store.dart';
import '../../state/settings_controller.dart';
import '../../theme/app_palette.dart';
import '../../theme/app_theme.dart';
import '../../utils/units.dart';
import '../barbell.dart';
import '../common.dart';
import '../exercise_details_sheet.dart';
import '../feature_gate.dart';
import '../glass.dart';
import '../rest_plan_strip.dart';
import 'exercise_menu.dart';
import 'exercise_notes_sheet.dart';
import 'rest_sheet.dart';
import 'session_actions.dart';
import 'set_labels.dart';
import 'set_table.dart';
import 'set_type_sheet.dart';

/// One exercise of the workout: its header (name, rest, target), the set
/// table, "Add set" and, on barbell lifts, the plates. A solid surface,
/// not glass: only chrome is frosted (§7.1), and a blur per card per tap
/// is what made logging janky.
///
/// It rebuilds only when its own exercise changes
/// ([SessionExercise.revision]), through the Selector the list wraps it
/// in.
class SessionExerciseCard extends StatelessWidget {
  const SessionExerciseCard({super.key, required this.item, this.onAddBelow});
  final SessionExercise item;

  /// Picks exercises to go right after this one (the ⋮ menu's "Add
  /// exercise below", H11); null hides it.
  final VoidCallback? onAddBelow;

  /// What the table shows for each row.
  List<SetRowData> _rows(ActiveSessionController c, Exercise ex) {
    final keys = item.rowKeys(unilateral: ex.isUnilateral, weakerSide: ex.weakerSide);
    final focused = identical(c.focusedExercise, item);
    final current = c.currentRowOf(item, exercise: ex);
    return [
      for (final k in keys) _row(c, ex, k, isCurrent: focused && k == current),
    ];
  }

  SetRowData _row(ActiveSessionController c, Exercise ex, SetRowKey k, {required bool isCurrent}) {
    final entry = item.entryFor(k);
    final slot = item.slotFor(k.setNumber, side: k.side);
    final RowValues values;
    if (entry != null) {
      values = (reps: entry.actualReps, weightKg: entry.actualWeight);
    } else {
      final seed = c.rowValues(item, k, exercise: ex);
      values = (reps: seed.reps, weightKg: seed.weightKg);
    }
    return SetRowData(
      key: k,
      token: item.rowToken(k.setNumber),
      label: item.labelFor(k.setNumber),
      type: slot.type,
      name: rowName(item, k),
      spokenName: rowName(item, k, spoken: true),
      values: values,
      entry: entry,
      previous: item.previous?.slot(slot.setClass, slot.ordinal, side: k.side),
      isCurrent: isCurrent && entry == null,
      isEdited: entry == null && item.editOf(k) != null,
      isPr: entry != null && item.prEntryIds.contains(entry.id),
    );
  }

  Future<void> _pickType(BuildContext context, int setNumber) async {
    final choice = await showSetTypeSheet(
      context,
      current: item.typeOf(setNumber),
      setName: setName(item, setNumber),
    );
    if (!context.mounted) return;
    switch (choice) {
      case ChangeSetType(:final type):
        await changeSetType(context, item, setNumber, type);
      case RemoveSetChoice():
        removeSetWithUndo(context, item, setNumber);
      case null:
        break;
    }
  }

  /// "Best: 65 × 8 (12 Mar)": the heaviest ever for at least [row]'s
  /// reps last time (or its reps now), from the exercise's rep maxes
  /// (`pr_service`).
  String _bestFor(BuildContext context, SetRowData row, WeightUnit unit) {
    final reps = row.previous?.actualReps ?? row.values.reps;
    final best = context.read<ActiveSessionController>().bestSet(
          item,
          minReps: reps,
          side: row.key.side,
        );
    if (best == null) {
      // Still being read (an exercise just added), or the read failed.
      if (!item.recordsReady) return 'Best not available yet';
      return 'No best yet at $reps+ reps';
    }
    return 'Best: ${unit.format(best.weightKg, withUnit: false)} × ${best.reps} '
        '(${DateFormat('d MMM').format(best.date)})';
  }

  /// The ⋮ sheet (H10) and what its choice does.
  Future<void> _openMenu(BuildContext context, Exercise exercise) async {
    final c = context.read<ActiveSessionController>();
    final choice = await showExerciseMenu(
      context,
      item: item,
      canReorder: c.exercises.length > 1,
      canAddWarmups: c.canAddWarmups(item),
      hasNotes: exercise.notes?.trim().isNotEmpty ?? false,
    );
    if (!context.mounted) return;
    switch (choice) {
      case ExerciseMenuChoice.reorder:
        await showReorderExercises(context, c);
      case ExerciseMenuChoice.addWarmups:
        c.addWarmups(item, exercise: exercise);
      case ExerciseMenuChoice.notes:
        await showExerciseNotes(context, exercise);
      case ExerciseMenuChoice.addBelow:
        onAddBelow?.call();
      case ExerciseMenuChoice.remove:
        await _remove(context);
      case null:
        break;
    }
  }

  /// Remove exercise, red in the menu: asks first when sets would go with
  /// it.
  Future<void> _remove(BuildContext context) async {
    final c = context.read<ActiveSessionController>();
    final logged = item.groups.length;
    if (logged > 0) {
      final ok = await confirmDialog(
        context,
        title: 'Remove ${item.exercise.name}?',
        message: 'Its ${plural(logged, 'logged set')} will be deleted.',
        confirmLabel: 'Remove',
      );
      if (!ok || !context.mounted) return;
    }
    final messenger = ScaffoldMessenger.of(context);
    final error = await c.removeExercise(item);
    if (error != null) messenger.showSnackBar(SnackBar(content: Text(error)));
  }

  @override
  Widget build(BuildContext context) {
    final c = context.read<ActiveSessionController>();
    final unit = context.select<SettingsController, WeightUnit>((s) => s.unit);
    final scale = context.select<SettingsController, EffortScale>((s) => s.effortScale);
    // The live exercise, so notes and single-side edits mid-workout show at
    // once.
    final exercise = context.watch<LibraryStore>().find(item.exercise.id) ?? item.exercise;
    final rows = _rows(c, exercise);
    final t = item.target;
    final current = c.currentRowOf(item, exercise: exercise);
    final barbell = item.exercise.equipmentType == 'Barbell';

    // Solid, not frosted (P2's `GlassPanel(blur: false)`, hevy-reference
    // §7.1): the set table reads on a fixed shade ([AppPalette.cardSurface]),
    // and only the chrome above and below it is glass.
    return GlassPanel(
      blur: false,
      radius: AppRadii.md,
      padding: const EdgeInsets.fromLTRB(AppSpacing.md, AppSpacing.md, AppSpacing.md, AppSpacing.sm),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _CardHeader(
            item: item,
            onDetails: () => showExerciseDetails(context, item.exercise),
            rest: _RestRow(
              item: item,
              exercise: exercise,
              subtitle: t == null
                  ? item.exercise.muscleGroup
                  // A range as the plan page and the builder show it.
                  : '${t.targetSets} × ${t.targetRepsLabel} · ${unit.format(t.targetWeight)}',
            ),
            onMenu: () => _openMenu(context, exercise),
          ),
          // The sticky note on one line, edited in place (H12); with
          // none, the ⋮ menu adds one.
          if (exercise.hasNotes) _NoteLine(exercise: exercise, onTap: () => showExerciseNotes(context, exercise)),
          SetTable(
            rows: rows,
            unit: unit,
            effortScale: scale,
            onSelect: (row) => c.focusRow(item, row, exercise: exercise),
            onLog: (row) => logSet(context, item, row: row),
            onEdit: (row, field) => editRowValue(context, item, row, field, unit),
            onSetType: (n) => _pickType(context, n),
            onRemove: (n) => removeSetWithUndo(context, item, n),
            onCopyPrevious: (row) {
              final prev = row.previous;
              if (prev != null) c.copyToRow(item, row.key, prev, exercise: exercise);
            },
            bestFor: (row) => _bestFor(context, row, unit),
          ),
          _AddSetRow(
            addSet: _AddSetButton(
              exercise: item.exercise.name,
              onTap: () => c.addSet(item, exercise: exercise),
            ),
            plates: barbell
                ? plateSummary(c.rowValues(item, current, exercise: exercise).weightKg, unit)
                : null,
          ),
          if (barbell) _PlatesDrawing(item: item, current: current, exercise: exercise),
        ],
      ),
    );
  }
}

/// The thumbnail, then the name with the target badge, then the rest row
/// (H9) with the target (or muscle), and ⋮ at the end: 69 dp for all of
/// it. The rest row keeps to the header rather than a line of its own
/// under it: that line would cost a set row on every card (§7.6).
class _CardHeader extends StatelessWidget {
  const _CardHeader({
    required this.item,
    required this.rest,
    required this.onDetails,
    required this.onMenu,
  });

  final SessionExercise item;

  /// The second line: the rest row and the target ([_RestRow]).
  final Widget rest;
  final VoidCallback onDetails;

  /// Opens the ⋮ sheet (H10).
  final VoidCallback onMenu;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final t = item.target;
    return Row(
      children: [
        Semantics(
          button: true,
          label: 'Details for ${item.exercise.name}',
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
                    child: ExerciseNameLink(item.exercise,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
                  ),
                  if (t != null) ...[
                    const SizedBox(width: AppSpacing.xs),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 1),
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(AppRadii.pill),
                        color: item.targetMet ? p.success.withValues(alpha: 0.2) : p.glassFill,
                        border: Border.all(color: item.targetMet ? p.success : p.glassBorder),
                      ),
                      child: Text('${item.completedSets}/${t.targetSets}',
                          style: TextStyle(
                              fontWeight: FontWeight.w700,
                              fontSize: 13,
                              color: item.targetMet ? p.successText : p.textPrimary)),
                    ),
                  ],
                ],
              ),
              rest,
            ],
          ),
        ),
        IconButton(
          tooltip: 'Options for ${item.exercise.name}',
          constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
          icon: Icon(Icons.more_vert_rounded, color: p.textSecondary),
          onPressed: onMenu,
        ),
      ],
    );
  }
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
        side == null ? 'Single side: both sides each set' : 'Single side: ${side.label.toLowerCase()} first',
      if (notes != null && notes.isNotEmpty) notes.replaceAll(RegExp(r'\s*\n\s*'), ' · '),
    ];
    final text = parts.join(' · ');
    return Semantics(
      button: true,
      label: 'Notes: $text',
      onTapHint: 'edit the notes',
      onTap: onTap,
      excludeSemantics: true,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(AppRadii.sm),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 48),
          child: Row(
            children: [
              Icon(exercise.isUnilateral ? Icons.swap_horiz_rounded : Icons.sticky_note_2_outlined,
                  size: 16, color: p.accent),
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
/// of its own ([ActiveSessionController.previewRest], the resolver the bar
/// and the header's ⏱ use, so the screen shows one value). A tap opens the
/// rest sheet ([showSessionRestSheet]).
///
/// It is the header's second line, with the target ([subtitle]) after it
/// when both fit whole: the rest is the control, and the target is in the
/// rows below anyway, so on a narrow phone it gives way. A line of its own
/// under the header would cost a set row on every card (§7.6).
///
/// Beginners (`Feature.restControls` off) see the same line as plain text,
/// so the rest that will run is never hidden (H9; roadmap §3.14 hid it).
///
/// It works its line out on every change to the workout, not only its own
/// card's: "the workout is done" and the next set depend on the others.
class _RestRow extends StatelessWidget {
  const _RestRow({required this.item, required this.exercise, required this.subtitle});
  final SessionExercise item;
  final Exercise exercise;

  /// The target ("3 × 5 · 100 kg", or "3 × 8–12 · 40 kg" for a rep
  /// range), or the muscle for an exercise without one.
  final String subtitle;

  /// The ⏳ and its gap before the text, and the padding after it.
  static const _iconWidth = 15.0 + 4;
  static const _endPadding = 6.0;

  /// [item]'s line, [short] without "Rest" for large text.
  static String label(ActiveSessionController c, SessionExercise item, Exercise exercise, {bool short = false}) {
    final base = restSummary(item.rest, item.workingRows(), short: short);
    final next = c.previewRest(item, exercise: exercise);
    final own = switch (next.source) {
      RestSource.setOverride || RestSource.beforeNext || RestSource.warmup => next.seconds,
      // An Off of its own, the rest after each set being on.
      RestSource.off when item.restSeconds > RestLimits.off => RestLimits.off,
      _ => null,
    };
    if (own == null || own == item.restSeconds) return base;
    final value = short ? restText(own) : (own == RestLimits.off ? 'Rest off' : 'Rest ${restText(own)}');
    return '$value · next set';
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
    final text = context.select<ActiveSessionController, String>(
        (c) => label(c, item, exercise, short: short));
    final spoken = context.select<ActiveSessionController, String>(
        (c) => label(c, item, exercise).replaceAll(' · ', ', '));
    final textStyle = TextStyle(
      fontWeight: FontWeight.w600,
      fontSize: 13,
      color: editable ? p.accentText : p.textSecondary,
    );
    final targetStyle = TextStyle(color: p.textSecondary, fontSize: 12.5);
    final row = ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 48),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.hourglass_bottom_rounded, size: 15, color: editable ? p.accent : p.textSecondary),
          const SizedBox(width: 4),
          Flexible(child: Text(text, maxLines: 1, overflow: TextOverflow.ellipsis, style: textStyle)),
        ],
      ),
    );
    void open() => showSessionRestSheet(context, item);
    final Widget control = !editable
        ? Semantics(label: spoken, excludeSemantics: true, child: row)
        : Semantics(
            button: true,
            label: '$spoken, change',
            onTap: open,
            excludeSemantics: true,
            child: Material(
              type: MaterialType.transparency,
              child: InkWell(
                onTap: open,
                borderRadius: BorderRadius.circular(AppRadii.sm),
                child: Padding(
                  padding: const EdgeInsets.only(right: _endPadding),
                  child: ConstrainedBox(constraints: const BoxConstraints(minWidth: 48), child: row),
                ),
              ),
            ),
          );
    return LayoutBuilder(builder: (context, constraints) {
      final restWidth = _iconWidth + _textWidth(context, text, textStyle) + (editable ? _endPadding : 0);
      final fits =
          restWidth + AppSpacing.sm + _textWidth(context, subtitle, targetStyle) <= constraints.maxWidth;
      if (!fits) return Row(children: [Flexible(child: control)]);
      return Row(
        children: [
          // Its own width (bounded, for the text inside), the target after.
          ConstrainedBox(constraints: BoxConstraints(maxWidth: constraints.maxWidth), child: control),
          const SizedBox(width: AppSpacing.sm),
          Expanded(child: Text(subtitle, maxLines: 1, overflow: TextOverflow.ellipsis, style: targetStyle)),
        ],
      );
    });
  }
}

/// Hevy's grey "+ Add set" pill, under the table.
class _AddSetButton extends StatelessWidget {
  const _AddSetButton({required this.exercise, required this.onTap});
  final String exercise;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Semantics(
      button: true,
      label: 'Add set to $exercise',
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
                  Icon(Icons.add_rounded, size: 18, color: p.textPrimary),
                  const SizedBox(width: 4),
                  const Flexible(
                    child: Text('Add set',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontWeight: FontWeight.w600)),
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
    return LayoutBuilder(builder: (context, constraints) {
      const gap = AppSpacing.sm;
      final half = (constraints.maxWidth - gap) / 2;
      final painter = TextPainter(
        // The style the Text gets: the inherited font, then the line's own.
        text: TextSpan(
          text: summary,
          style: DefaultTextStyle.of(context).style.merge(_PlatesToggle.textStyle(context)),
        ),
        textDirection: Directionality.of(context),
        textScaler: MediaQuery.textScalerOf(context),
      )..layout(maxWidth: math.max(half - _platesChrome, 1));
      final besideFits = painter.computeLineMetrics().length <= 2;
      painter.dispose();
      final toggle = _PlatesToggle(summary: summary);
      if (!besideFits) {
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [addSet, toggle],
        );
      }
      return Row(
        children: [
          Expanded(child: addSet),
          const SizedBox(width: gap),
          Expanded(child: toggle),
        ],
      );
    });
  }
}

/// The plates for the card's current row on one line ("20 + 2×25"); tap
/// to draw them on the bar. The choice is remembered.
class _PlatesToggle extends StatelessWidget {
  const _PlatesToggle({required this.summary});
  final String summary;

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
      label: 'Plates: $summary',
      hint: expanded ? 'Hide the bar' : 'Show the bar',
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
              Icon(Icons.fitness_center_rounded, size: 16, color: p.accent),
              const SizedBox(width: 6),
              Expanded(child: Text(summary, style: textStyle(context))),
              Icon(expanded ? Icons.expand_less_rounded : Icons.expand_more_rounded,
                  size: 20, color: p.textSecondary),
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
  const _PlatesDrawing({required this.item, required this.current, required this.exercise});
  final SessionExercise item;
  final SetRowKey current;
  final Exercise exercise;

  @override
  Widget build(BuildContext context) {
    final expanded = context.select<SettingsController, bool>((s) => s.platesExpanded);
    if (!expanded) return const SizedBox.shrink();
    final unit = context.select<SettingsController, WeightUnit>((s) => s.unit);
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
