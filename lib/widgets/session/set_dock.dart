import 'dart:async';

import 'package:clock/clock.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../models/set_entry.dart';
import '../../state/active_session_controller.dart';
import '../../state/library_store.dart';
import '../../state/settings_controller.dart';
import '../../theme/app_palette.dart';
import '../../theme/app_theme.dart';
import '../../theme/layout.dart';
import '../../utils/units.dart';
import '../glass.dart';
import 'effort_row.dart';
import 'session_actions.dart';
import 'set_labels.dart';
import 'set_table.dart';

/// The glass slab docked at the bottom of the workout (H1, §7.6): chrome,
/// so it is the one glass surface the set table scrolls under. It holds
/// the rest panel while resting and the [SetDock]; each brings its own gap
/// from the top edge.
class DockSurface extends StatelessWidget {
  const DockSurface({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return ClipRect(
      child: BackdropFilter(
        filter: glassFilter(),
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: p.cardSurface.withValues(alpha: 0.92),
            border: Border(top: BorderSide(color: p.glassBorder)),
          ),
          child: SafeArea(
            top: false,
            minimum: const EdgeInsets.only(bottom: AppSpacing.sm),
            child: Center(
              heightFactor: 1,
              child: ConstrainedBox(
                constraints: BoxConstraints(maxWidth: context.contentMaxWidth),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: AppSpacing.gutter),
                  child: child,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The set dock (H1): the current row's weight and reps as steppers, and
/// "Log set 3" below them, with the effort row for the set just logged on
/// top. It replaces Hevy's keypad and keeps our two-tap ±step. It stays in
/// place whatever is logged: rows are pre-allocated in the table above, and
/// the effort row is there from the start.
class SetDock extends StatelessWidget {
  const SetDock({super.key});

  @override
  Widget build(BuildContext context) {
    final c = context.watch<ActiveSessionController>();
    final e = c.focusedExercise;
    if (e == null) return const SizedBox.shrink();
    final ex = context.watch<LibraryStore>().find(e.exercise.id) ?? e.exercise;
    final unit = context.select<SettingsController, WeightUnit>((s) => s.unit);
    final row = c.currentRowOf(e, exercise: ex);
    final values = c.rowValues(e, row, exercise: ex);
    final name = rowName(e, row);
    final data = SetRowData(
      key: row,
      token: e,
      label: e.labelFor(row.setNumber),
      type: e.typeOf(row.setNumber),
      name: name,
      spokenName: rowName(e, row, spoken: true),
      values: (reps: values.reps, weightKg: values.weightKg),
      isCurrent: true,
    );

    double heavier(double kg) => unit.toKg(unit.fromKg(kg) + unit.step);
    double lighter(double kg) {
      final next = unit.fromKg(kg) - unit.step;
      return next <= 0 ? 0 : unit.toKg(next);
    }

    // Read at the tap, so two taps before a rebuild step twice.
    double weightNow() => c.draftOf(e, exercise: ex).weightKg;
    int repsNow() => c.draftOf(e, exercise: ex).reps;

    final unitName = unit == WeightUnit.kg ? 'kilograms' : 'pounds';
    String spoken(double kg) => '${unit.format(kg, withUnit: false)} $unitName';
    final w = values.weightKg;
    final r = values.reps;

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const EffortRow(),
        const SizedBox(height: AppSpacing.xs),
        Row(
          children: [
            Expanded(
              child: DockStepper(
                label: 'Weight (${unit.label})',
                unitLabel: unit.label,
                value: unit.format(w, withUnit: false),
                semanticLabel: 'Weight',
                semanticValue: spoken(w),
                increasedValue: spoken(heavier(w)),
                decreasedValue: w > 0 ? spoken(lighter(w)) : null,
                onTapValue: () => editRowValue(context, e, data, SetField.weight, unit),
                onMinus:
                    w > 0 ? () => c.updateDraft(e, weight: lighter(weightNow()), exercise: ex) : null,
                onPlus: () => c.updateDraft(e, weight: heavier(weightNow()), exercise: ex),
              ),
            ),
            const SizedBox(width: AppSpacing.sm),
            Expanded(
              child: DockStepper(
                label: 'Reps',
                unitLabel: 'reps',
                value: '$r',
                semanticLabel: 'Reps',
                semanticValue: '$r',
                increasedValue: '${r + 1}',
                decreasedValue: r > 1 ? '${r - 1}' : null,
                onTapValue: () => editRowValue(context, e, data, SetField.reps, unit),
                onMinus: r > 1
                    ? () {
                        final now = repsNow();
                        if (now > 1) c.updateDraft(e, reps: now - 1, exercise: ex);
                      }
                    : null,
                onPlus: () => c.updateDraft(e, reps: repsNow() + 1, exercise: ex),
              ),
            ),
          ],
        ),
        const SizedBox(height: 6),
        // Undo keeps its place before the first log too (disabled), so Log
        // never moves or changes width.
        IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const _UndoSlot(),
              const SizedBox(width: AppSpacing.sm),
              Expanded(
                child: LogSetButton(
                  label: 'Log $name',
                  exercise: e.exercise.name,
                  onPressed: () => logSet(context, e),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

}

/// The dock's Undo for the set just logged ([ActiveSessionController
/// .undoable]): on for [ActiveSessionController.undoWindow] after a log,
/// then off again, so it never reaches back to a set logged long ago.
class _UndoSlot extends StatefulWidget {
  const _UndoSlot();

  @override
  State<_UndoSlot> createState() => _UndoSlotState();
}

class _UndoSlotState extends State<_UndoSlot> {
  /// Turns the button off when the window closes; nothing else rebuilds
  /// the dock then.
  Timer? _expiry;

  @override
  void dispose() {
    _expiry?.cancel();
    super.dispose();
  }

  /// What Undo would take back: "set 2", or "set 2 of Back Squat" once the
  /// focus is on another exercise.
  static String _undoName(ActiveSessionController c, ({SessionExercise exercise, SetEntry entry}) last) {
    final name = rowName(last.exercise, (setNumber: last.entry.setNumber, side: last.entry.side));
    return identical(last.exercise, c.focusedExercise)
        ? name
        : '$name of ${last.exercise.exercise.name}';
  }

  @override
  Widget build(BuildContext context) {
    final c = context.watch<ActiveSessionController>();
    final last = c.undoable;
    _expiry?.cancel();
    _expiry = null;
    final ends = c.undoExpiresAt;
    if (ends != null) {
      _expiry = Timer(ends.difference(clock.now()) + const Duration(milliseconds: 20), () {
        if (mounted) setState(() {});
      });
    }
    return UndoLogButton(
      setName: last == null ? null : _undoName(c, last),
      onPressed: last == null ? null : () => undoLastLog(context),
    );
  }
}

/// Takes back the set logged last (H1): the deliberate way back from a
/// stray ✓, which is not a toggle. Tonal, beside the red Log, and as tall.
class UndoLogButton extends StatelessWidget {
  const UndoLogButton({super.key, required this.setName, required this.onPressed});

  /// The set it would undo ("set 2"); null when nothing is logged.
  final String? setName;
  final VoidCallback? onPressed;

  static const width = 52.0;

  /// As tall as Log.
  static const height = LogSetButton.height;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final enabled = onPressed != null;
    final label = setName == null ? 'Undo' : 'Undo $setName';
    final br = BorderRadius.circular(AppRadii.md);
    return Tooltip(
      message: label,
      excludeFromSemantics: true,
      child: Semantics(
        button: true,
        enabled: enabled,
        label: label,
        onTap: onPressed,
        excludeSemantics: true,
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            borderRadius: br,
            onTap: onPressed,
            child: Container(
              width: width,
              constraints: const BoxConstraints(minHeight: height),
              decoration: BoxDecoration(
                color: p.glassFill,
                borderRadius: br,
                border: Border.all(color: enabled ? p.controlBorder : p.glassBorder),
              ),
              child: Icon(Icons.undo_rounded, color: enabled ? p.textPrimary : p.textDisabled),
            ),
          ),
        ),
      ),
    );
  }
}

/// "Log set 3" with the exercise it is for underneath, so the dock says
/// which card it serves once the focus moves on. The screen's one solid
/// red: the header's Finish is tonal.
class LogSetButton extends StatelessWidget {
  const LogSetButton({
    super.key,
    required this.label,
    required this.exercise,
    required this.onPressed,
  });

  final String label;
  final String exercise;
  final VoidCallback onPressed;

  /// Its least height, the lower lip included: within the §7.6 dock budget
  /// and above the 48 dp target.
  static const height = 50.0;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final br = BorderRadius.circular(AppRadii.md);
    return Semantics(
      button: true,
      label: '$label, $exercise',
      onTap: onPressed,
      excludeSemantics: true,
      child: Container(
        constraints: const BoxConstraints(minHeight: height),
        decoration: BoxDecoration(
          borderRadius: br,
          color: p.primary,
          // Darker lower lip, like the rim of a rubber plate.
          border: Border(
            bottom: BorderSide(
              color: Color.alphaBlend(const Color(0x40000000), p.primary),
              width: 3,
            ),
          ),
        ),
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            borderRadius: br,
            onTap: onPressed,
            splashColor: p.onPrimary.withValues(alpha: 0.2),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 3),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(Icons.check_rounded, color: p.onPrimary, size: 22),
                  const SizedBox(width: 8),
                  Flexible(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        // Two lines at large text before anything is cut:
                        // "right side" is part of what to do.
                        Text(
                          label,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          textAlign: TextAlign.center,
                          style: TextStyle(
                              color: p.onPrimary, fontWeight: FontWeight.w700, fontSize: 17),
                        ),
                        Text(
                          exercise,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                              color: p.onPrimary, fontWeight: FontWeight.w500, fontSize: 12.5),
                        ),
                      ],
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

/// − value + for the set dock. The value reads as one adjustable node:
/// swipe up or down to step, double tap to type.
class DockStepper extends StatelessWidget {
  const DockStepper({
    super.key,
    required this.label,
    required this.unitLabel,
    required this.value,
    required this.semanticLabel,
    required this.semanticValue,
    required this.increasedValue,
    required this.decreasedValue,
    required this.onMinus,
    required this.onPlus,
    this.onTapValue,
  });

  /// Names the ± buttons: "Increase Weight (kg)".
  final String label;

  /// Under the value: "kg", "reps".
  final String unitLabel;
  final String value;

  /// What a screen reader calls the stepper ("Weight") and its value as
  /// spoken ("55 kilograms").
  final String semanticLabel;
  final String semanticValue;

  /// The value after [onPlus] / [onMinus], so a screen reader can announce
  /// it when the user swipes up or down; null when that step is disabled.
  final String? increasedValue;
  final String? decreasedValue;
  final VoidCallback? onMinus;
  final VoidCallback? onPlus;

  /// Opens the number dialog to type a value.
  final VoidCallback? onTapValue;

  /// ± hit area: the 48 dp target, so the dock fits §7.6's budget on a
  /// 360 × 640 phone (two steppers side by side, 48 dp each way).
  static const buttonSize = Size(48, 48);

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    // Off at 0 kg or 1 rep: read as a dimmed button, not one that does
    // nothing.
    Widget btn(IconData icon, VoidCallback? onTap, String tip) => Semantics(
          button: true,
          enabled: onTap != null,
          label: tip,
          child: InkResponse(
            onTap: onTap,
            radius: 26,
            child: SizedBox.fromSize(
              size: buttonSize,
              child: Icon(icon, color: onTap == null ? p.textDisabled : p.textPrimary),
            ),
          ),
        );
    return Container(
      decoration: BoxDecoration(
        color: p.glassFill,
        borderRadius: BorderRadius.circular(AppRadii.sm),
        border: Border.all(color: p.controlBorder),
      ),
      child: Row(
        children: [
          btn(Icons.remove_rounded, onMinus, 'Decrease $label'),
          Expanded(
            child: Semantics(
              container: true,
              excludeSemantics: true,
              label: semanticLabel,
              value: semanticValue,
              increasedValue: onPlus == null ? null : increasedValue,
              decreasedValue: onMinus == null ? null : decreasedValue,
              onTap: onTapValue,
              onTapHint: onTapValue == null ? null : 'type a number',
              onIncrease: onPlus,
              onDecrease: onMinus,
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: onTapValue,
                child: ConstrainedBox(
                  constraints: BoxConstraints(minHeight: buttonSize.height),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text(
                          value,
                          maxLines: 1,
                          style: AppType.numeral(28, color: p.textPrimary).copyWith(
                            decoration: onTapValue != null ? TextDecoration.underline : null,
                            decorationColor: p.textTertiary,
                            decorationStyle: TextDecorationStyle.dotted,
                          ),
                        ),
                      ),
                      Text(unitLabel,
                          maxLines: 1,
                          style: TextStyle(color: p.textSecondary, fontSize: 11.5, height: 1.2)),
                    ],
                  ),
                ),
              ),
            ),
          ),
          btn(Icons.add_rounded, onPlus, 'Increase $label'),
        ],
      ),
    );
  }
}
