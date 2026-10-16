import 'dart:async';

import 'package:clock/clock.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../models/experience_level.dart';
import '../../state/active_session_controller.dart';
import '../../state/settings_controller.dart';
import '../../theme/app_palette.dart';
import '../common.dart';
import '../effort_picker.dart';
import 'set_labels.dart';
import '../../l10n/l10n.dart';

/// The set dock's effort row (P3 item 3; owner, 12 Oct): rates the set
/// about to be logged, like its reps and weight, in the scale chosen in
/// Settings (`settings.effortScale`), labelled "Effort · set 2". Log takes
/// the pick with the set ([ActiveSessionController.ratePending]). For the
/// Undo window after a log it rates that set, so rating right after Log
/// still lands on the set just done; with nothing left to log it rates the
/// set logged last. It keeps one height, so logging never moves the Log
/// button. Hidden with the scale off.
class EffortRow extends StatefulWidget {
  const EffortRow({super.key});

  @override
  State<EffortRow> createState() => _EffortRowState();
}

class _EffortRowState extends State<EffortRow> {
  Timer? _timer;

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scale = context.select<SettingsController, EffortScale>((s) => s.effortScale);
    if (scale == EffortScale.off) return const SizedBox.shrink();
    final c = context.watch<ActiveSessionController>();
    final p = context.palette;
    final focused = c.focusedExercise;
    final row = focused == null ? null : c.currentRowOf(focused);
    // Moves on to the next set when the Undo window closes.
    _timer?.cancel();
    final until = c.undoExpiresAt;
    if (until != null) {
      _timer = Timer(until.difference(clock.now()) + const Duration(milliseconds: 50), () {
        if (mounted) setState(() {});
      });
    }
    final justLogged = c.undoable;
    final upcoming =
        justLogged == null && focused != null && row != null && !c.workoutComplete && !focused.isLogged(row);
    final last = justLogged ?? c.lastLogged;
    final String caption;
    final String chipName;
    final double? rpe;
    final Effort? effort;
    final bool enabled;
    if (upcoming) {
      final pick = c.pendingRating(focused, row);
      caption = tr('Effort · {0}', [rowName(focused, row)]);
      chipName = rowName(focused, row, spoken: true);
      rpe = pick?.rpe;
      effort = pick?.effort;
      enabled = true;
    } else if (last != null) {
      final logged = (setNumber: last.entry.setNumber, side: last.entry.side);
      final shown = rowName(last.exercise, logged);
      chipName = rowName(last.exercise, logged, spoken: true);
      // Named by exercise once the focus has moved on to another one.
      caption = identical(last.exercise, focused)
          ? tr('Effort · {0}', [shown])
          : tr('Effort · {0}, {1}', [last.exercise.exercise.displayName, shown]);
      rpe = last.entry.rpe;
      effort = last.entry.effort;
      enabled = true;
    } else {
      caption = tr('Effort');
      chipName = tr('the next set');
      rpe = null;
      effort = null;
      enabled = false;
    }

    Future<void> rate(double? rpe, Effort? effort) async {
      if (upcoming) {
        c.ratePending(focused, row, rpe: rpe, effort: effort);
        return;
      }
      if (last == null) return;
      final error = await c.rateEntry(last.exercise, last.entry.id, rpe: rpe, effort: effort);
      if (error != null && context.mounted) showSnack(context, error);
    }

    void guide() => showEffortGuide(context, scale);

    return LayoutBuilder(builder: (context, constraints) {
      // On narrow phones the ⓘ moves up next to the label, so every chip
      // keeps its 44 dp.
      final inline = EffortPicker.fitsInfo(scale, constraints.maxWidth);
      final label = Text(
        caption,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(color: p.textSecondary, fontSize: 12, height: 1.2, fontWeight: FontWeight.w700),
      );
      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (inline)
            Padding(padding: const EdgeInsetsDirectional.only(start: 2), child: label)
          else
            Row(
              children: [
                Expanded(child: label),
                IconButton(
                  tooltip: effortInfoTooltip(scale),
                  constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
                  icon: Icon(Icons.info_outline_rounded, size: 20, color: p.textSecondary),
                  onPressed: guide,
                ),
              ],
            ),
          EffortPicker(
            scale: scale,
            rpe: rpe,
            effort: effort,
            setName: chipName,
            enabled: enabled,
            onInfo: inline ? guide : null,
            onChanged: rate,
          ),
        ],
      );
    });
  }
}
