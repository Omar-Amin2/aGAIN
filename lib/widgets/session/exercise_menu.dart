import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../state/active_session_controller.dart';
import '../../theme/app_palette.dart';
import '../../theme/app_theme.dart';
import '../../utils/units.dart';
import '../buttons.dart';
import '../common.dart';
import '../exercise_reorder.dart';
import '../undo_snack.dart';
import '../../l10n/l10n.dart';

/// What the card's ⋮ sheet offers (H10), in Hevy's order. "Replace
/// exercise" is the roadmap's "Switch exercise" (§4.9); [superset] is "Add
/// to superset" and [leaveSuperset] "Remove from superset" (hevy-reference
/// §2.10, P7). [howTo] is "More tips"' "See how it's done".
enum ExerciseMenuChoice { howTo, checkForm, reorder, replace, superset, leaveSuperset, addWarmups, notes, sides, unit, addBelow, remove }

/// The card's ⋮ sheet for [item]: Reorder exercises, Replace exercise (at
/// any time, roadmap §4.9, but on a card that already handed its sets to
/// another exercise: that one is the one to replace), [supersetLabel] ("Add
/// to superset", or "Add to Superset A" on a member, when there is one to
/// add; null hides it), Remove from superset ([canLeaveSuperset]), Add
/// warm-up sets (when it can take them), Exercise notes, Log each side
/// separately or Log both sides together ([unilateral], the exercise's
/// single-side setting; null hides it, F210), Add exercise below, and
/// Remove exercise in red. Rows are 56 dp list tiles. Returns
/// the choice, or null.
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
  String? supersetLabel,
  bool canLeaveSuperset = false,
  WeightUnit? switchUnitTo,
  bool? unilateral,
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
              Text(item.exercise.displayName, style: Theme.of(ctx).textTheme.titleLarge),
              const SizedBox(height: AppSpacing.sm),
              if (tips != null && tips.isNotEmpty)
                _MoreTips(tips: tips, onHowTo: hasDemo ? () => Navigator.pop(ctx, ExerciseMenuChoice.howTo) : null),
              if (canReorder) row(ExerciseMenuChoice.reorder, Icons.swap_vert_rounded, tr('Reorder exercises')),
              if (item.switchedTo == null)
                row(ExerciseMenuChoice.replace, Icons.find_replace_rounded, tr('Replace exercise')),
              if (supersetLabel != null) row(ExerciseMenuChoice.superset, Icons.link_rounded, supersetLabel),
              if (canLeaveSuperset)
                row(ExerciseMenuChoice.leaveSuperset, Icons.link_off_rounded, tr('Remove from superset')),
              if (canAddWarmups)
                row(ExerciseMenuChoice.addWarmups, Icons.whatshot_outlined, tr('Add warm-up sets')),
              row(ExerciseMenuChoice.notes, Icons.sticky_note_2_outlined, hasNotes ? tr('Exercise notes') : tr('Add a note')),
              // Its own row, not behind the note (F210); ⇄ is Replace's and the unit's.
              if (unilateral != null)
                row(ExerciseMenuChoice.sides, Icons.call_split_rounded,
                    unilateral ? tr('Log both sides together') : tr('Log each side separately')),
              // The KG header's switch, full size (hevy-reference §2.3), so it keeps the header's ⇄; Replace has its
              // own glyph, so the sheet never shows one icon for two actions (F187).
              if (switchUnitTo != null)
                row(ExerciseMenuChoice.unit, Icons.swap_horiz_rounded,
                    tr('Use {0} for this exercise', [switchUnitTo == WeightUnit.kg ? 'kg' : 'lb'])),
              row(ExerciseMenuChoice.checkForm, Icons.videocam_outlined, tr('Check my form')),
              row(ExerciseMenuChoice.addBelow, Icons.playlist_add_rounded, tr('Add exercise below')),
              row(ExerciseMenuChoice.remove, Icons.delete_outline_rounded, tr('Remove exercise'), color: p.dangerText),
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
        title: Text(tr('More tips'), style: TextStyle(color: p.textPrimary, fontWeight: FontWeight.w600)),
        iconColor: p.textSecondary,
        collapsedIconColor: p.textSecondary,
        expandedCrossAxisAlignment: CrossAxisAlignment.start,
        childrenPadding: const EdgeInsetsDirectional.fromSTEB(AppSpacing.sm + 40, 0, AppSpacing.sm, AppSpacing.sm),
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
              label: Text(tr('See how it\'s done')),
            ),
        ],
      ),
    );
  }
}

/// "Reorder exercises" (H10): the workout's exercises one line each
/// ([CompactReorderList]), each dragged by its handle at once or by a long
/// press anywhere on it, lifted with a shadow, with a tick at each new place
/// and the list scrolling at its edges; screen readers get Move up / Move
/// down on every line, and a keyboard Alt+↑ / Alt+↓. Moves apply as they
/// are made; the order is kept with the workout and offered to the routine
/// at the finish. A long press on a card's header does the same in place.
///
/// A superset's lines carry its rail and letter; a member moved away from
/// the others leaves its group, said in the sheet with Undo (an
/// [UndoBanner]: the sheet's barrier covers the screen's snackbars).
Future<void> showReorderExercises(BuildContext context, ActiveSessionController c) => showGlassSheet<void>(
      context,
      builder: (_) => ChangeNotifierProvider.value(value: c, child: const _ReorderSheet()),
    );

class _ReorderSheet extends StatefulWidget {
  const _ReorderSheet();

  @override
  State<_ReorderSheet> createState() => _ReorderSheetState();
}

class _ReorderSheetState extends State<_ReorderSheet> {
  /// A card the last move took out of its superset, whose Undo shows here.
  SupersetChange? _left;

  void _move(ActiveSessionController c, int from, int to) {
    final change = c.moveExercise(from, to);
    if (change != null) setState(() => _left = change);
  }

  @override
  Widget build(BuildContext context) {
    final c = context.watch<ActiveSessionController>();
    final exercises = c.exercises;
    final left = _left;
    return UndoBannerSlot(
      banner: left == null
          ? null
          : UndoBanner(
              key: ObjectKey(left),
              message: left.message,
              onUndo: () {
                final error = c.restoreSupersets(left);
                if (error != null) showSnack(context, error);
              },
              onDone: () {
                if (mounted && identical(_left, left)) setState(() => _left = null);
              },
            ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(tr('Reorder exercises'), style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: 4),
          Text(tr('Drag by the handle, or hold a line.'), style: context.secondaryText),
          const SizedBox(height: AppSpacing.md),
          Flexible(
            child: CompactReorderList(
              shrinkWrap: true,
              interactive: true,
              entries: [
                for (final e in exercises)
                  ReorderEntry(
                    key: ObjectKey(e),
                    exercise: e.exercise,
                    detail: tr('{0} of {1} logged', [e.groups.length, plural(e.rowCount, 'set')]),
                    superset: c.supersetOf(e),
                  ),
              ],
              // The index after the move, as moveExercise takes it.
              onMove: (from, to) => _move(c, from, to),
            ),
          ),
          const SizedBox(height: AppSpacing.md),
          PrimaryButton(label: tr('Done'), onPressed: () => Navigator.pop(context)),
        ],
      ),
    );
  }
}
