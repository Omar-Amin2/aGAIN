import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../state/active_session_controller.dart';
import '../../theme/app_palette.dart';
import '../../theme/app_theme.dart';
import '../../utils/units.dart';
import '../buttons.dart';
import '../common.dart';

/// What the card's ⋮ sheet offers (H10), in Hevy's order. "Replace
/// exercise" is the roadmap's "Switch exercise" (§4.9); superset entries
/// come with P7. [howTo] is "More tips"' "See how it's done".
enum ExerciseMenuChoice { howTo, reorder, replace, addWarmups, notes, addBelow, remove }

/// The card's ⋮ sheet for [item]: Reorder exercises, Replace exercise (at
/// any time, roadmap §4.9, but on a card that already handed its sets to
/// another exercise: that one is the one to replace), Add warm-up sets
/// (when it can take them), Exercise notes, Add exercise below, and Remove
/// exercise in red. Rows are 56 dp list tiles. Returns the choice, or null.
///
/// With [tips] (a Beginner's form cues, `Feature.formCues`, roadmap §4.3)
/// it opens on "More tips", an [ExpansionTile] that never opens by itself:
/// every tip, and "See how it's done" when the exercise [hasDemo]. The
/// card shows the first tip only, on a line too short to be a target.
Future<ExerciseMenuChoice?> showExerciseMenu(
  BuildContext context, {
  required SessionExercise item,
  required bool canReorder,
  required bool canAddWarmups,
  required bool hasNotes,
  List<String>? tips,
  bool hasDemo = false,
}) =>
    showGlassSheet<ExerciseMenuChoice>(
      context,
      builder: (ctx) {
        final p = ctx.palette;
        Widget row(ExerciseMenuChoice choice, IconData icon, String label, {Color? color}) => Material(
              type: MaterialType.transparency,
              child: ListTile(
                contentPadding: const EdgeInsets.symmetric(horizontal: AppSpacing.sm),
                minTileHeight: 56,
                leading: Icon(icon, color: color ?? p.textPrimary),
                title: Text(label, style: TextStyle(color: color ?? p.textPrimary, fontWeight: FontWeight.w600)),
                onTap: () => Navigator.pop(ctx, choice),
              ),
            );
        return SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(item.exercise.name, style: Theme.of(ctx).textTheme.titleLarge),
              const SizedBox(height: AppSpacing.sm),
              if (tips != null && tips.isNotEmpty)
                _MoreTips(tips: tips, onHowTo: hasDemo ? () => Navigator.pop(ctx, ExerciseMenuChoice.howTo) : null),
              if (canReorder) row(ExerciseMenuChoice.reorder, Icons.swap_vert_rounded, 'Reorder exercises'),
              if (item.switchedTo == null)
                row(ExerciseMenuChoice.replace, Icons.swap_horiz_rounded, 'Replace exercise'),
              if (canAddWarmups)
                row(ExerciseMenuChoice.addWarmups, Icons.whatshot_outlined, 'Add warm-up sets'),
              row(ExerciseMenuChoice.notes, Icons.sticky_note_2_outlined, hasNotes ? 'Exercise notes' : 'Add a note'),
              row(ExerciseMenuChoice.addBelow, Icons.playlist_add_rounded, 'Add exercise below'),
              row(ExerciseMenuChoice.remove, Icons.delete_outline_rounded, 'Remove exercise', color: p.dangerText),
            ],
          ),
        );
      },
    );

/// "More tips": the exercise's form cues, and the way to its demo.
class _MoreTips extends StatelessWidget {
  const _MoreTips({required this.tips, required this.onHowTo});
  final List<String> tips;
  final VoidCallback? onHowTo;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final style = TextStyle(color: p.textPrimary, fontSize: 15, height: 1.35);
    return Material(
      type: MaterialType.transparency,
      child: ExpansionTile(
        tilePadding: const EdgeInsets.symmetric(horizontal: AppSpacing.sm),
        minTileHeight: 56,
        shape: const Border(),
        collapsedShape: const Border(),
        leading: Icon(Icons.lightbulb_outline_rounded, color: p.accent),
        title: Text('More tips', style: TextStyle(color: p.textPrimary, fontWeight: FontWeight.w600)),
        iconColor: p.textSecondary,
        collapsedIconColor: p.textSecondary,
        expandedCrossAxisAlignment: CrossAxisAlignment.start,
        childrenPadding: const EdgeInsets.fromLTRB(AppSpacing.sm + 40, 0, AppSpacing.sm, AppSpacing.sm),
        children: [
          for (final tip in tips)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Text('•  $tip', style: style),
            ),
          if (onHowTo != null)
            TextButton.icon(
              style: TextButton.styleFrom(
                foregroundColor: p.accentText,
                minimumSize: const Size(48, 48),
                padding: const EdgeInsets.symmetric(horizontal: 4),
              ),
              onPressed: onHowTo,
              icon: const Icon(Icons.play_circle_outline_rounded, size: 18),
              label: const Text("See how it's done"),
            ),
        ],
      ),
    );
  }
}

/// "Reorder exercises" (H10): the workout's exercises by name, each with a
/// drag handle. Moves apply as they are made; the order is kept with the
/// workout and offered to the routine at the finish.
Future<void> showReorderExercises(BuildContext context, ActiveSessionController c) => showGlassSheet<void>(
      context,
      builder: (_) => ChangeNotifierProvider.value(value: c, child: const _ReorderSheet()),
    );

class _ReorderSheet extends StatelessWidget {
  const _ReorderSheet();

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final c = context.watch<ActiveSessionController>();
    final exercises = c.exercises;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('Reorder exercises', style: Theme.of(context).textTheme.titleLarge),
        const SizedBox(height: 4),
        Text('Drag by the handle.', style: context.secondaryText),
        const SizedBox(height: AppSpacing.md),
        Flexible(
          child: ReorderableListView.builder(
            shrinkWrap: true,
            buildDefaultDragHandles: false,
            itemCount: exercises.length,
            // The index after the move, as moveExercise takes it.
            onReorderItem: c.moveExercise,
            itemBuilder: (context, i) {
              final e = exercises[i];
              return Material(
                key: ObjectKey(e),
                type: MaterialType.transparency,
                child: ListTile(
                  contentPadding: const EdgeInsets.only(left: AppSpacing.sm),
                  minTileHeight: 56,
                  title: Text(e.exercise.name, maxLines: 2, overflow: TextOverflow.ellipsis),
                  subtitle: Text(
                    '${e.groups.length} of ${plural(e.rowCount, 'set')} logged',
                    style: TextStyle(color: p.textSecondary, fontSize: 12.5),
                  ),
                  trailing: ReorderableDragStartListener(
                    index: i,
                    child: Semantics(
                      label: 'Drag to move ${e.exercise.name}',
                      child: SizedBox.square(
                        dimension: 48,
                        child: Icon(Icons.drag_handle_rounded, color: p.textSecondary),
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
        ),
        const SizedBox(height: AppSpacing.md),
        PrimaryButton(label: 'Done', onPressed: () => Navigator.pop(context)),
      ],
    );
  }
}
