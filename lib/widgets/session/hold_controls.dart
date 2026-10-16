import 'package:clock/clock.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../state/active_session_controller.dart';
import '../../theme/app_palette.dart';
import '../../theme/app_theme.dart';
import '../../utils/set_format.dart';
import 'session_actions.dart';
import 'set_keypad.dart';
import 'set_table.dart';
import 'set_dock.dart';
import '../../l10n/l10n.dart';

/// A running hold's time against its target, "0:23 / 0:45", redrawn each
/// second (logging.md §14.2): the TIME cell of the row it runs on, so it is
/// in view on its card while the lifter logs another exercise (§14.6).
class HoldClock extends StatelessWidget {
  const HoldClock({super.key, required this.item, this.large = false});

  final SessionExercise item;

  /// The dock's size rather than the table cell's.
  final bool large;

  @override
  Widget build(BuildContext context) {
    final holds = context.read<ActiveSessionController>().holds;
    return ListenableBuilder(
      listenable: holds,
      builder: (context, _) {
        final p = context.palette;
        final run = holds.runOf(item);
        if (run == null) return const SizedBox.shrink();
        final held = run.elapsedSeconds(clock.now());
        final reached = run.targetReached;
        final color = reached ? p.successText : p.textPrimary;
        return Semantics(
          liveRegion: false,
          label: tr('Holding'),
          value: run.isPaused
              ? tr('{0} of {1}, paused', [spokenTime(held), spokenTime(run.targetSeconds)])
              : tr('{0} of {1}', [spokenTime(held), spokenTime(run.targetSeconds)]),
          excludeSemantics: true,
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Text.rich(
              TextSpan(children: [
                TextSpan(
                  text: formatClock(held),
                  style: large
                      ? AppType.numeral(28, color: color)
                      : SetTable.valueStyle(color),
                ),
                TextSpan(
                  text: ' / ${formatClock(run.targetSeconds)}',
                  style: TextStyle(
                    fontSize: large ? 15 : 12,
                    fontWeight: FontWeight.w600,
                    color: p.textSecondary,
                  ),
                ),
              ]),
              maxLines: 1,
              style: const TextStyle(fontFeatures: [FontFeature.tabularFigures()]),
            ),
          ),
        );
      },
    );
  }
}

/// The dock's bottom row for a hold (logging.md §14.2): before it starts,
/// "Start 0:45 hold" and a smaller "Log without timer" that logs the time
/// set; while it runs, Cancel and Done, which logs the time held. The two
/// smaller ones are icons (⏱̸ and ✕, named in full for a screen reader
/// and in a tooltip), so Log keeps room for its words beside Undo and the
/// dock's fold.
class HoldActions extends StatelessWidget {
  const HoldActions({
    super.key,
    required this.item,
    required this.rowName,
    required this.targetSeconds,
    required this.undo,
    this.fold,
  });

  final SessionExercise item;

  /// "set 2", for the buttons' names.
  final String rowName;

  /// What the hold aims at: the row's time.
  final int targetSeconds;

  /// The dock's Undo slot, kept in place.
  final Widget undo;

  /// The dock's ⌄ / ⌃ ([DockFoldButton]), after Log.
  final Widget? fold;

  @override
  Widget build(BuildContext context) {
    final c = context.watch<ActiveSessionController>();
    return ListenableBuilder(
      listenable: c.holds,
      builder: (context, _) {
        final run = c.holds.runOf(item);
        final running = run != null;
        return IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              undo,
              const SizedBox(width: AppSpacing.sm),
              _SecondaryButton(
                label: running ? tr('Cancel') : tr('Log without timer'),
                icon: running ? Icons.close_rounded : Icons.timer_off_outlined,
                semanticLabel: running ? tr('Cancel the hold of {0}', [rowName]) : tr('Log {0} without timer', [rowName]),
                onPressed: running
                    ? () {
                        c.cancelHold(item);
                        HapticFeedback.selectionClick();
                      }
                    : () => logSet(context, item),
              ),
              const SizedBox(width: AppSpacing.sm),
              Expanded(
                child: LogSetButton(
                  // The time held, in view when the card has scrolled away.
                  label: running
                      ? tr('Done · {0}', [formatClock(run.elapsedSeconds(clock.now()))])
                      : tr('Start {0} hold', [formatClock(targetSeconds)]),
                  exercise: item.exercise.displayName,
                  icon: running ? Icons.check_rounded : Icons.timer_outlined,
                  onPressed: running ? () => finishHold(context, item) : () => startHold(context, item),
                ),
              ),
              if (fold != null) ...[const SizedBox(width: AppSpacing.sm), fold!],
            ],
          ),
        );
      },
    );
  }
}

/// "Start 0:45 hold": the timer runs on the row's card.
void startHold(BuildContext context, SessionExercise item) {
  // A time typed on the keypad is the hold's target (F24).
  if (!SetKeypad.commitTyped()) return;
  final c = context.read<ActiveSessionController>();
  if (c.startHold(item) == null) return;
  HapticFeedback.selectionClick();
}

/// Done: logs the time held on the row the hold ran on, which starts the
/// rest as a logged set does.
Future<void> finishHold(BuildContext context, SessionExercise item) async {
  final c = context.read<ActiveSessionController>();
  final row = c.stopHold(item);
  if (row == null) return;
  await logSet(context, item, row: row);
}

class _SecondaryButton extends StatelessWidget {
  const _SecondaryButton({
    required this.label,
    required this.icon,
    required this.semanticLabel,
    required this.onPressed,
  });

  /// The tooltip: "Log without timer", "Cancel".
  final String label;
  final IconData icon;
  final String semanticLabel;
  final VoidCallback onPressed;

  /// Undo's width.
  static const width = UndoLogButton.width;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final br = BorderRadius.circular(AppRadii.md);
    return Tooltip(
      message: label,
      excludeFromSemantics: true,
      child: Semantics(
        button: true,
        label: semanticLabel,
        onTap: onPressed,
        excludeSemantics: true,
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            borderRadius: br,
            onTap: onPressed,
            // As tall as Log, so the dock keeps one height before, during
            // and after a hold.
            child: Container(
              width: width,
              constraints: const BoxConstraints(minHeight: LogSetButton.height),
              decoration: BoxDecoration(
                color: p.glassFill,
                borderRadius: br,
                border: Border.all(color: p.controlBorder),
              ),
              child: Icon(icon, color: p.textPrimary),
            ),
          ),
        ),
      ),
    );
  }
}
