import 'package:flutter/material.dart';

import '../../l10n/l10n.dart';
import '../../services/pr_service.dart';
import '../../theme/app_palette.dart';
import '../../theme/app_theme.dart';
import '../../utils/units.dart';
import '../buttons.dart';
import '../glass_sheet.dart';
import 'pr_toast.dart';

/// The medal a personal-record set shows in its SET cell instead of its
/// number (Hevy's PR row, H3). Gold is the 15 kg plate's yellow, which
/// keeps 6:1 on every dark row tint, and its text shade on chalk
/// ([AppPalette.recordText]). Screen readers get the record from the SET
/// cell's label ("Set 1, personal record"), so the glyph itself is silent.
class PrMedal extends StatelessWidget {
  const PrMedal({super.key, this.size = 22});

  final double size;

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
        child: Icon(Icons.military_tech_rounded, size: size, color: context.palette.recordText),
      );
}

/// What a record set broke, and by how much (F261): one row per record in
/// [hits] ("Heaviest weight · 105 kg", "was 100 kg"), named in the order
/// the toast names them (`PrService.toName`, [estimates]). The medal and
/// the summary's record open it, so the toast's "+2 more" and the old
/// bests are there after its 3 seconds. [onSetType], while the set type
/// picker is on, is the SET cell's own sheet, which the medal stands on.
/// [onSeeAllSets] is the summary's "See all sets" (F52), so a record that
/// is a typo is fixed from where the eye lands.
Future<void> showPrSheet(
  BuildContext context, {
  required String exerciseName,
  required List<PrHit> hits,
  required WeightUnit unit,
  required bool estimates,
  String? setName,
  VoidCallback? onSetType,
  VoidCallback? onSeeAllSets,
}) {
  final named = PrService.toName(hits, estimates: estimates);
  return showGlassSheet<void>(
    context,
    builder: (ctx) {
      final p = ctx.palette;
      return SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(named.length == 1 ? tr('Personal record') : tr('{0} personal records', [named.length]),
                style: Theme.of(ctx).textTheme.titleLarge),
            const SizedBox(height: 2),
            Text(setName == null ? exerciseName : tr('{0} · {1}', [exerciseName, setName]),
                style: TextStyle(color: p.textSecondary, fontSize: 13)),
            const SizedBox(height: AppSpacing.sm),
            for (final h in named)
              Semantics(
                container: true,
                label: tr('{0}, was {1}', [spokenRecord(h, unit), prValueText(h, unit, previous: true)]),
                excludeSemantics: true,
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: AppSpacing.xs),
                  child: Row(
                    children: [
                      const PrMedal(size: 20),
                      const SizedBox(width: AppSpacing.sm),
                      Expanded(
                        child: Text(prRecordText(h, unit),
                            style: TextStyle(color: p.recordText, fontWeight: FontWeight.w700, fontSize: 15)),
                      ),
                      const SizedBox(width: AppSpacing.sm),
                      Text(tr('was {0}', [prValueText(h, unit, previous: true)]),
                          style: TextStyle(color: p.textSecondary, fontSize: 14)),
                    ],
                  ),
                ),
              ),
            const SizedBox(height: AppSpacing.lg),
            PrimaryButton(label: tr('Got it'), onPressed: () => Navigator.pop(ctx)),
            if (onSetType != null) ...[
              const SizedBox(height: AppSpacing.sm),
              GlassButton(
                label: tr('Change set type'),
                expand: true,
                onPressed: () {
                  Navigator.pop(ctx);
                  onSetType();
                },
              ),
            ],
            if (onSeeAllSets != null) ...[
              const SizedBox(height: AppSpacing.sm),
              GlassButton(
                label: tr('See all sets'),
                icon: Icons.format_list_bulleted_rounded,
                expand: true,
                onPressed: () {
                  Navigator.pop(ctx);
                  onSeeAllSets();
                },
              ),
            ],
          ],
        ),
      );
    },
  );
}
