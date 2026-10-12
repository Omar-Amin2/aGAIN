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

/// The set dock's effort row (P3 item 3): rates the set logged last, in the
/// scale chosen in Settings (`settings.effortScale`), labelled "Effort ·
/// set 2". It is there from the start ("Rate after logging", disabled) and
/// keeps one height, so logging never moves the Log button. Hidden with
/// the scale off.
class EffortRow extends StatelessWidget {
  const EffortRow({super.key});

  @override
  Widget build(BuildContext context) {
    final scale = context.select<SettingsController, EffortScale>((s) => s.effortScale);
    if (scale == EffortScale.off) return const SizedBox.shrink();
    final c = context.watch<ActiveSessionController>();
    final p = context.palette;
    final last = c.lastLogged;
    final String caption;
    final String chipName;
    if (last == null) {
      caption = tr('Rate after logging');
      chipName = tr('the next set');
    } else {
      final row = (setNumber: last.entry.setNumber, side: last.entry.side);
      final shown = rowName(last.exercise, row);
      chipName = rowName(last.exercise, row, spoken: true);
      // Named by exercise once the focus has moved on to another one.
      caption = identical(last.exercise, c.focusedExercise)
          ? tr('Effort · {0}', [shown])
          : tr('Effort · {0}, {1}', [last.exercise.exercise.displayName, shown]);
    }

    Future<void> rate(double? rpe, Effort? effort) async {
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
            Padding(padding: const EdgeInsets.only(left: 2), child: label)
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
            rpe: last?.entry.rpe,
            effort: last?.entry.effort,
            setName: chipName,
            enabled: last != null,
            onInfo: inline ? guide : null,
            onChanged: rate,
          ),
        ],
      );
    });
  }
}
