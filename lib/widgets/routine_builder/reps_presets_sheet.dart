import 'package:flutter/material.dart';

import '../../data/rep_presets.dart';
import '../../theme/app_palette.dart';
import '../../theme/app_theme.dart';
import '../common.dart';
import '../../l10n/l10n.dart';

/// What the reps sheet chose.
sealed class RepsPick {
  const RepsPick();
}

/// One count for every set.
class RepsCount extends RepsPick {
  const RepsCount(this.reps);
  final int reps;
}

/// A range for every set.
class RepsRange extends RepsPick {
  const RepsRange(this.from, this.to);
  final int from;
  final int to;
}

/// Sets and reps together ([repSchemes]).
class RepsSchemePick extends RepsPick {
  const RepsSchemePick(this.scheme);
  final RepScheme scheme;
}

/// "Different reps each set": the editor's plan set by set.
class RepsPerSet extends RepsPick {
  const RepsPerSet();
}

/// "Type a number": the number dialog, as before.
class RepsTyped extends RepsPick {
  const RepsTyped();
}

/// "Other range": the range dialog.
class RepsOtherRange extends RepsPick {
  const RepsOtherRange();
}

/// A Beginner's "Change in Training settings": Training, on Advanced
/// targets, once the sheet has closed.
class RepsShowAdvanced extends RepsPick {
  const RepsShowAdvanced();
}

/// The routine editor's reps (owner, 12 Oct): the common counts, ranges
/// and schemes a tap away ([repCounts], [repRanges], [repSchemes]), set by
/// set, or a number typed. Ranges, schemes with a range and plans set by
/// set are the editor's advanced targets: without [advanced] they are left
/// out and a line says where they are.
Future<RepsPick?> showRepsPresetSheet(
  BuildContext context, {
  required String title,
  required String exerciseName,
  required int reps,
  int? repsMax,
  required bool advanced,
  required bool canPlan,
}) =>
    showGlassSheet<RepsPick>(
      context,
      builder: (_) => RepsPresetSheet(
        title: title,
        exerciseName: exerciseName,
        reps: reps,
        repsMax: repsMax,
        advanced: advanced,
        canPlan: canPlan,
      ),
    );

class RepsPresetSheet extends StatelessWidget {
  const RepsPresetSheet({
    super.key,
    required this.title,
    required this.exerciseName,
    required this.reps,
    this.repsMax,
    required this.advanced,
    required this.canPlan,
  });

  final String title;
  final String exerciseName;
  final int reps;
  final int? repsMax;
  final bool advanced;
  final bool canPlan;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    void pick(RepsPick choice) => Navigator.pop(context, choice);
    Widget heading(String text) => Padding(
          padding: const EdgeInsets.only(top: AppSpacing.md, bottom: AppSpacing.xs),
          child: Text(text, style: TextStyle(color: p.textSecondary, fontWeight: FontWeight.w700, fontSize: 13)),
        );
    Widget row(String label, String detail, VoidCallback onTap, {IconData? icon}) => Semantics(
          button: true,
          label: '$label. $detail',
          excludeSemantics: true,
          onTap: onTap,
          child: Material(
            type: MaterialType.transparency,
            child: InkWell(
              borderRadius: BorderRadius.circular(AppRadii.sm),
              onTap: onTap,
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 52),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: AppSpacing.xs),
                  child: Row(
                    children: [
                      if (icon != null) ...[
                        Icon(icon, size: 20, color: p.accentText),
                        const SizedBox(width: AppSpacing.sm),
                      ],
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(label, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
                            Text(detail, style: TextStyle(color: p.textSecondary, fontSize: 13)),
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
    final fixed = repsMax == null;
    return SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(title, style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: 2),
          Text(exerciseName, style: context.secondaryText),
          heading(tr('Reps')),
          Wrap(
            spacing: AppSpacing.xs,
            children: [
              for (final n in repCounts)
                GlassChip(label: '$n', selected: fixed && n == reps, onTap: () => pick(RepsCount(n))),
            ],
          ),
          if (advanced) ...[
            heading(tr('Rep range')),
            Wrap(
              spacing: AppSpacing.xs,
              children: [
                for (final (from, to) in repRanges)
                  GlassChip(
                    label: '$from–$to',
                    selected: from == reps && to == repsMax,
                    onTap: () => pick(RepsRange(from, to)),
                  ),
                GlassChip.action(label: tr('Other range'), onTap: () => pick(const RepsOtherRange())),
              ],
            ),
          ],
          heading(tr('Sets and reps')),
          for (final s in repSchemes)
            if (advanced || !s.advanced) row(s.label, s.detail, () => pick(RepsSchemePick(s))),
          const Divider(height: AppSpacing.lg),
          if (advanced && canPlan)
            row(tr('Different reps each set'), tr('Set each working set on its own, like 10, 8, 6'),
                () => pick(const RepsPerSet()), icon: Icons.format_list_numbered_rounded),
          row(tr('Type a number'), tr('Any count from 1 to 999'), () => pick(const RepsTyped()), icon: Icons.dialpad_rounded),
          if (!advanced) ...[
            Padding(
              padding: const EdgeInsets.only(top: AppSpacing.sm),
              child: Text(
                tr('Ranges, pyramids and different reps each set come with Advanced targets.'),
                style: TextStyle(color: p.textSecondary, fontSize: 13),
              ),
            ),
            // The sheet closes first ([RepsShowAdvanced]): Training opened
            // over it would come back to a sheet that still hides them.
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: Semantics(
                button: true,
                label: tr('Turn on Advanced targets in Training settings'),
                onTap: () => pick(const RepsShowAdvanced()),
                excludeSemantics: true,
                child: TextButton(
                  onPressed: () => pick(const RepsShowAdvanced()),
                  child: Text(tr('Change in Training settings')),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
