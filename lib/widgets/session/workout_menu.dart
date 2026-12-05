import 'package:flutter/material.dart';

import '../../l10n/l10n.dart';
import '../../theme/app_palette.dart';
import '../../theme/app_theme.dart';
import '../glass_sheet.dart';

/// What the workout header's ⋯ offers (workout-ui, Dec 2026): everything
/// the workout can do that isn't logging the next set, one level deeper,
/// so the screen keeps to the set, the dock and Finish.
enum WorkoutMenuAction { rest, addExercise, note, view, settings, discard }

/// The ⋯ sheet. [resting] names the rest row "Change this rest", [hasNote]
/// the note's "Edit workout note", [listView] the view row; [canSwitchView]
/// leaves it out with one exercise. Discard is last, in red, away from the
/// rows used mid-workout.
Future<WorkoutMenuAction?> showWorkoutMenu(
  BuildContext context, {
  required bool resting,
  required bool hasNote,
  required bool listView,
  required bool canSwitchView,
}) {
  return showGlassSheet<WorkoutMenuAction>(
    context,
    builder: (ctx) {
      final p = ctx.palette;
      Widget row(WorkoutMenuAction action, IconData icon, String label, {Color? color}) => ListTile(
            contentPadding: EdgeInsets.zero,
            minTileHeight: 52,
            leading: Icon(icon, color: color ?? p.textPrimary),
            title: Text(label, style: TextStyle(color: color ?? p.textPrimary, fontWeight: FontWeight.w600)),
            onTap: () => Navigator.of(ctx).pop(action),
          );
      return Material(
        type: MaterialType.transparency,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              row(WorkoutMenuAction.rest, Icons.hourglass_bottom_rounded,
                  resting ? tr('Change this rest') : tr('Start rest')),
              row(WorkoutMenuAction.addExercise, Icons.add_rounded, tr('Add exercise')),
              row(WorkoutMenuAction.note, Icons.notes_rounded,
                  hasNote ? tr('Edit workout note') : tr('Add workout note')),
              if (canSwitchView)
                row(WorkoutMenuAction.view, listView ? Icons.crop_portrait_rounded : Icons.view_agenda_outlined,
                    listView ? tr('Show one exercise at a time') : tr('Show all exercises')),
              row(WorkoutMenuAction.settings, Icons.tune_rounded, tr('Workout settings')),
              const SizedBox(height: AppSpacing.sm),
              Divider(height: 1, color: p.glassBorder),
              const SizedBox(height: AppSpacing.sm),
              row(WorkoutMenuAction.discard, Icons.delete_outline_rounded, tr('Discard workout'), color: p.dangerText),
            ],
          ),
        ),
      );
    },
  );
}
