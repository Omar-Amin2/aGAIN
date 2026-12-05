import 'dart:async';
import 'dart:math' as math;

import 'package:clock/clock.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../config/training_limits.dart';
import '../../models/exercise_tracking.dart';
import '../../models/experience_level.dart';
import '../../models/set_entry.dart';
import '../../services/prefill_policy.dart';
import '../../state/active_session_controller.dart';
import '../../state/library_store.dart';
import '../../state/settings_controller.dart';
import '../../state/training_profile.dart';
import '../../theme/app_palette.dart';
import '../../theme/app_theme.dart';
import '../../theme/layout.dart';
import '../../utils/set_format.dart';
import '../../utils/units.dart';
import '../glass.dart';
import 'effort_row.dart';
import 'hold_controls.dart';
import 'session_actions.dart';
import 'set_keypad.dart';
import 'set_labels.dart';
import 'set_table.dart';
import '../../l10n/l10n.dart';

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
                // On a tablet, no wider than the keypad over it.
                constraints: BoxConstraints(maxWidth: math.min(context.contentMaxWidth, kDockMaxWidth)),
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

/// The set dock (H1): the current row's values as steppers, and "Log set
/// 3" below them, with the effort row for the set just logged on top. It
/// keeps our two-tap ±step; a tap on a value opens the keypad. It stays in
/// place whatever is logged: rows are pre-allocated in the table above, and
/// the effort row is there from the start.
///
/// The steppers follow the exercise's tracking (logging.md §14.2): weight
/// and reps; reps with "+ Add weight" for bodyweight work; the assistance
/// ("−20") and reps; a time (±5 s) for a hold, whose Log row becomes
/// "Start 0:45 hold" ([HoldActions]); a distance and a time, with the pace,
/// for a run.
///
/// Once every planned set is in ([ActiveSessionController.workoutComplete]),
/// Log becomes "Finish workout" ([onFinish]) and the steppers step aside:
/// an extra set is the table's "Add set" (owner, 12 Oct). In a workout
/// built as it goes, once every row is in ([ActiveSessionController
/// .allRowsLogged]), Finish takes Log's place too, with the set after the
/// last a tap above it, as the lock screen's Complete set still logs it
/// (F164).
class SetDock extends StatelessWidget {
  const SetDock({super.key, this.onFinish, this.folded = false});

  /// The header's Finish; null leaves Log as it is.
  final VoidCallback? onFinish;

  /// Folded under the keypad (F24), whatever [SettingsController.compactDock]
  /// says, and never saved: the keypad shows the values and has the RPE
  /// key, and Undo and Log keep their places. Its ⌃ puts the keypad away.
  final bool folded;

  static const finishLabel = 'Finish workout';

  /// A run's time step: a minute. A hold's: 5 s.
  static const cardioTimeStep = 60;
  static const holdTimeStep = 5;

  @override
  Widget build(BuildContext context) {
    final c = context.watch<ActiveSessionController>();
    final e = c.focusedExercise;
    if (e == null) return const SizedBox.shrink();
    final ex = context.watch<LibraryStore>().find(e.exercise.id) ?? e.exercise;
    final settingsUnit = context.select<SettingsController, WeightUnit>((s) => s.workoutUnit);
    final saved = context.select<SettingsController, bool>((s) => s.compactDock);
    final compact = folded || saved;
    // Finding its weight moves on the Easy / Good / Hard picks alone, so
    // the effort row stays in a dock folded by hand while it does (F235).
    final calibrates = context.select<SettingsController, bool>((s) => s.effortScale == EffortScale.simple) &&
        (e.progression?.calibrating ?? false);
    final showEffort = !folded && (!saved || calibrates);
    final unit = ex.unitOverride ?? settingsUnit;
    final tracking = ex.tracking;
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
      spokenSet: spokenSetName(e, row.setNumber),
      values: (reps: values.reps, weightKg: values.weightKg, seconds: values.seconds, metres: values.metres),
      isCurrent: true,
    );

    // The equipment's smallest real change: a 2 kg rack, a 5 kg pin, the
    // bar's 2.5 kg ([TrainingLimits.workoutStep]).
    final steps = context.select<TrainingProfile, StepPrefs>((t) => t.steps);
    double heavier(double kg) => TrainingLimits.nudge(ex, unit, kg, 1, prefs: steps);
    double lighter(double kg) => TrainingLimits.nudge(ex, unit, kg, -1, prefs: steps);

    // Read at the tap, so two taps before a rebuild step twice.
    DraftSeed now() => c.draftOf(e, exercise: ex);

    String spoken(double kg) => spokenWeight(unit.format(kg, withUnit: false), unit);
    final w = values.weightKg;
    final r = values.reps;

    Widget weightStepper() {
      final (label, sign) = switch (tracking) {
        ExerciseTracking.assisted => (tr('Assistance'), w > 0 ? '−' : ''),
        ExerciseTracking.weightReps => (tr('Weight'), ''),
        _ => (tr('Added'), w > 0 ? '+' : ''),
      };
      return DockStepper(
        label: '$label (${unit.label})',
        unitLabel: tracking == ExerciseTracking.weightReps ? unit.label : '${label.toLowerCase()} ${unit.label}',
        value: '$sign${unit.format(w, withUnit: false)}',
        semanticLabel: label,
        semanticValue: spoken(w),
        increasedValue: spoken(heavier(w)),
        decreasedValue: w > 0 ? spoken(lighter(w)) : null,
        onTapValue: () => editRowValue(context, e, data, SetField.weight),
        onMinus: w > 0 ? () => c.updateDraft(e, weight: lighter(now().weightKg), exercise: ex) : null,
        onPlus: () => c.updateDraft(e, weight: heavier(now().weightKg), exercise: ex),
      );
    }

    // A set plan's "+" set: its reps are the fewest, as many as possible
    // (F248). Its "+" names the reps planned, as the table's "3/5+" does;
    // the reps typed are what was done.
    final plus = c.amrapRepsOf(e, row);
    Widget repsStepper() => DockStepper(
          label: tr('Reps'),
          unitLabel: plus != null ? tr('{0}+ reps', [plus]) : tr('reps'),
          value: '$r',
          semanticLabel: tr('Reps'),
          semanticValue: plus != null ? tr('{0}, at least {1}, as many as possible', [r, plus]) : '$r',
          increasedValue: '${r + 1}',
          decreasedValue: r > 1 ? '${r - 1}' : null,
          onTapValue: () => editRowValue(context, e, data, SetField.reps),
          onMinus: r > 1
              ? () {
                  final reps = now().reps;
                  if (reps > 1) c.updateDraft(e, reps: reps - 1, exercise: ex);
                }
              : null,
          onPlus: () => c.updateDraft(e, reps: now().reps + 1, exercise: ex),
        );

    Widget timeStepper() {
      final step = tracking == ExerciseTracking.cardio ? cardioTimeStep : holdTimeStep;
      final t = values.seconds;
      final pace = formatPace(t, values.metres, unit);
      return DockStepper(
        label: tr('Time'),
        unitLabel: pace ?? tr('time'),
        value: formatClock(t),
        semanticLabel: tr('Time'),
        semanticValue: '${spokenTime(t)}${pace == null ? '' : spokenPace(pace)}',
        increasedValue: spokenTime(t + step),
        decreasedValue: t > step ? spokenTime(t - step) : null,
        onTapValue: () => editRowValue(context, e, data, SetField.time),
        onMinus: t > step
            ? () {
                final secs = now().seconds;
                if (secs > step) c.updateDraft(e, seconds: secs - step, exercise: ex);
              }
            : null,
        onPlus: () => c.updateDraft(e, seconds: now().seconds + step, exercise: ex),
      );
    }

    Widget distanceStepper() {
      final m = values.metres;
      final d = distanceIn(m, unit);
      final du = distanceUnitLabel(unit);
      double moved(double metres, int by) => metersFrom(math.max(0, ((distanceIn(metres, unit) + by * 0.1) * 10).round() / 10), unit);
      String say(double metres) => spokenDistance(metres, unit);
      return DockStepper(
        label: tr('Distance ({0})', [du]),
        unitLabel: du,
        value: formatDistanceValue(m, unit),
        semanticLabel: tr('Distance'),
        semanticValue: say(m),
        increasedValue: say(moved(m, 1)),
        decreasedValue: d > 0 ? say(moved(m, -1)) : null,
        onTapValue: () => editRowValue(context, e, data, SetField.distance),
        onMinus: d > 0 ? () => c.updateDraft(e, metres: moved(now().metres, -1), exercise: ex) : null,
        onPlus: () => c.updateDraft(e, metres: moved(now().metres, 1), exercise: ex),
      );
    }

    // "+ Add weight" on a bodyweight set or a hold, until it is opened or
    // a row has a weight (logging.md §14.2).
    final weightShown = !tracking.weightIsOptional || e.addedWeightShown || w > 0;
    Widget optionalWeight() => weightShown
        ? weightStepper()
        : AddWeightButton(
            onPressed: () => c.showAddedWeight(e),
          );

    final (Widget first, Widget second) = switch (tracking) {
      ExerciseTracking.weightReps => (weightStepper(), repsStepper()),
      ExerciseTracking.bodyweight => (repsStepper(), optionalWeight()),
      ExerciseTracking.assisted => (weightStepper(), repsStepper()),
      ExerciseTracking.duration => (timeStepper(), optionalWeight()),
      ExerciseTracking.cardio => (distanceStepper(), timeStepper()),
    };

    final fold = DockFoldButton(
      compact: compact,
      onPressed: () {
        if (folded) SetKeypad.hide();
        if (!folded || saved) context.read<SettingsController>().setCompactDock(!saved);
      },
    );
    // Folded, Log says what it will log: the steppers that showed it are
    // away (a hold's Log already names its time). Not while the keypad over
    // it holds digits typed into this row: Log saves those first.
    final summary = compact && tracking != ExerciseTracking.duration && !SetKeypad.typingInto(e, row)
        ? setSummary(
            SetEntry(
              id: '',
              sessionId: '',
              exerciseId: ex.id,
              actualReps: tracking.usesReps ? plus ?? r : 0,
              actualWeight: w,
              setNumber: row.setNumber,
              durationSeconds: tracking.usesDuration ? values.seconds : null,
              distanceM: tracking.usesDistance ? values.metres : null,
            ),
            ex,
            unit)
        : null;
    // A "+" set's reps planned, with their "+": "85 kg × 5+", or "5+ reps"
    // where only reps are named (an unweighted bodyweight or assisted set).
    final shownSummary = summary == null || plus == null || !tracking.usesReps
        ? summary
        : tracking == ExerciseTracking.weightReps || w > 0
            ? '$summary+'
            : tr('{0}+ reps', [plus]);

    final finish = onFinish;
    final done = c.workoutComplete;
    if (finish != null && (done || c.allRowsLogged)) {
      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (showEffort) ...[const EffortRow(), const SizedBox(height: 6)],
          if (!done) ...[
            TextButton.icon(
              onPressed: () => logSet(context, e),
              style: TextButton.styleFrom(minimumSize: const Size.fromHeight(48)),
              icon: const Icon(Icons.add_rounded),
              label: Text('${tr('Log {0}', [name])} · ${e.exercise.displayName}',
                  maxLines: 1, overflow: TextOverflow.ellipsis),
            ),
            const SizedBox(height: 6),
          ],
          IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const _UndoSlot(),
                const SizedBox(width: AppSpacing.sm),
                Expanded(
                  child: LogSetButton(
                    label: finishLabel,
                    exercise: tr('Every set is logged'),
                    icon: Icons.flag_rounded,
                    onPressed: finish,
                  ),
                ),
                const SizedBox(width: AppSpacing.sm),
                fold,
              ],
            ),
          ),
        ],
      );
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (showEffort) ...[
          const EffortRow(),
          SizedBox(height: compact ? 6 : AppSpacing.xs),
        ],
        if (!compact) ...[
          Row(
            children: [
              Expanded(child: first),
              const SizedBox(width: AppSpacing.sm),
              Expanded(child: second),
            ],
          ),
          const SizedBox(height: 6),
        ],
        // Undo keeps its place before the first log too (disabled), and
        // the fold its own, so Log never moves or changes width.
        if (tracking == ExerciseTracking.duration)
          HoldActions(item: e, rowName: name, targetSeconds: values.seconds, undo: const _UndoSlot(), fold: fold)
        else
          IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const _UndoSlot(),
                const SizedBox(width: AppSpacing.sm),
                Expanded(
                  child: LogSetButton(
                    label: tr('Log {0}', [name]),
                    exercise: shownSummary == null
                        ? e.exercise.displayName
                        : '$shownSummary · ${e.exercise.displayName}',
                    onPressed: () => logSet(context, e),
                  ),
                ),
                const SizedBox(width: AppSpacing.sm),
                fold,
              ],
            ),
          ),
      ],
    );
  }
}

/// "+ Add weight" where a bodyweight set's or a hold's weight stepper
/// goes (logging.md §14.2): most sets have none, so it starts folded.
class AddWeightButton extends StatelessWidget {
  const AddWeightButton({super.key, required this.onPressed});
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final br = BorderRadius.circular(AppRadii.sm);
    return Semantics(
      button: true,
      label: tr('Add weight'),
      excludeSemantics: true,
      onTap: onPressed,
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          borderRadius: br,
          onTap: onPressed,
          child: Container(
            // As tall as the stepper beside it (48 dp and its border).
            constraints: BoxConstraints(minHeight: DockStepper.buttonSize.height + 2),
            decoration: BoxDecoration(
              borderRadius: br,
              border: Border.all(color: p.controlBorder),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(Icons.add_rounded, color: p.accentText, size: 20),
                const SizedBox(width: 4),
                Flexible(
                  child: Text(tr('Add weight'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: p.accentText, fontWeight: FontWeight.w600)),
                ),
              ],
            ),
          ),
        ),
      ),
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
        : tr('{0} of {1}', [name, last.exercise.exercise.displayName]);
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

/// The dock's ⌄ / ⌃ (owner, 12 Oct): folds the effort row and the
/// steppers away, leaving the Log row, or opens them again
/// ([SettingsController.compactDock], remembered). At the Log row's end in
/// both states, as tall as Log, so it is always in the same place.
class DockFoldButton extends StatelessWidget {
  const DockFoldButton({super.key, required this.compact, required this.onPressed});

  /// Folded: the button opens the dock.
  final bool compact;
  final VoidCallback onPressed;

  static const width = 48.0;
  static const foldLabel = 'Hide steppers and effort';
  static const openLabel = 'Show steppers and effort';

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final label = compact ? tr(openLabel) : tr(foldLabel);
    final br = BorderRadius.circular(AppRadii.md);
    return Tooltip(
      message: label,
      excludeFromSemantics: true,
      child: Semantics(
        button: true,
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
              constraints: const BoxConstraints(minHeight: LogSetButton.height),
              decoration: BoxDecoration(
                color: p.glassFill,
                borderRadius: br,
                border: Border.all(color: p.controlBorder),
              ),
              child: Icon(compact ? Icons.keyboard_arrow_up_rounded : Icons.keyboard_arrow_down_rounded,
                  color: p.textPrimary),
            ),
          ),
        ),
      ),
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
    final label = setName == null ? tr('Undo') : tr('Undo {0}', [setName]);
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
    this.icon = Icons.check_rounded,
  });

  final String label;
  final String exercise;
  final VoidCallback onPressed;

  /// Before the label: ✓, or a timer for "Start 0:45 hold".
  final IconData icon;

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
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 3),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(icon, color: p.onPrimary, size: 22),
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
          btn(Icons.remove_rounded, onMinus, tr('Decrease {0}', [label])),
          Expanded(
            child: Semantics(
              container: true,
              excludeSemantics: true,
              label: semanticLabel,
              value: semanticValue,
              increasedValue: onPlus == null ? null : increasedValue,
              decreasedValue: onMinus == null ? null : decreasedValue,
              onTap: onTapValue,
              onTapHint: onTapValue == null ? null : tr('type a number'),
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
                          style: AppType.numeral(28, color: p.textPrimary),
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
          btn(Icons.add_rounded, onPlus, tr('Increase {0}', [label])),
        ],
      ),
    );
  }
}
