import 'package:flutter/material.dart';

import '../models/exercise.dart';
import '../theme/app_palette.dart';
import '../theme/app_theme.dart';
import '../theme/layout.dart';
import 'glass.dart';
import '../l10n/l10n.dart';

/// A pictogram lifter with [group]'s muscles in its plate colour: the back
/// view for Back, the front for the rest. Two bundled masks
/// (`assets/images/muscles/`, drawn by `tool/art/muscle_art.py`) tinted with
/// the palette, so the same files work on dark and light themes.
class MuscleArt extends StatelessWidget {
  const MuscleArt({super.key, required this.group, this.size = 56});

  final String group;
  final double size;

  static const _folder = 'assets/images/muscles';

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    Widget mask(String name, Color color) => Image.asset(
          '$_folder/$name.png',
          width: size,
          height: size,
          color: color,
          colorBlendMode: BlendMode.srcIn,
          excludeFromSemantics: true,
          // A group with no art (none today) still gets a readable card.
          errorBuilder: (_, _, _) => SizedBox.square(dimension: size),
        );
    final body = group == MuscleGroups.back ? 'body_back' : 'body_front';
    return SizedBox.square(
      dimension: size,
      child: Stack(
        children: [
          mask(body, p.textPrimary.withValues(alpha: p.brightness == Brightness.dark ? 0.2 : 0.14)),
          mask(group.toLowerCase(), p.muscle(group)),
        ],
      ),
    );
  }
}

/// One card of the browse grid: a muscle group, or a shortcut such as
/// Favorites.
class BrowseTile {
  const BrowseTile({
    required this.label,
    required this.count,
    required this.onTap,
    this.group,
    this.icon,
  }) : assert((group == null) != (icon == null), 'Art or an icon');

  final String label;
  final int count;
  final VoidCallback onTap;

  /// A muscle group, shown with its [MuscleArt].
  final String? group;

  /// Shown instead of art for tiles that aren't a muscle group.
  final IconData? icon;
}

/// "Browse by muscle": a [GridView.count] of [BrowseTile]s, 2, 4 or 8 to a
/// row as the width it gets is compact, medium or expanded. It sits inside
/// the library's scroll view, so it doesn't scroll itself.
class MuscleGrid extends StatelessWidget {
  const MuscleGrid({super.key, required this.tiles});

  final List<BrowseTile> tiles;

  static int columnsFor(double width) => switch (WindowSize.of(width)) {
        WindowSize.compact => 2,
        WindowSize.medium => 4,
        WindowSize.expanded => 8,
      };

  @override
  Widget build(BuildContext context) {
    final scaler = MediaQuery.textScalerOf(context);
    return LayoutBuilder(builder: (context, c) {
      final columns = columnsFor(c.maxWidth);
      const gap = AppSpacing.sm;
      final width = (c.maxWidth - gap * (columns - 1)) / columns;
      // Art, then the name and count lines, which grow with the text size.
      final height = 2 * AppSpacing.md + 56 + 6 + scaler.scale(15) * 1.25 + scaler.scale(12) * 1.3 + 2;
      return GridView.count(
        crossAxisCount: columns,
        mainAxisSpacing: gap,
        crossAxisSpacing: gap,
        childAspectRatio: width / height,
        shrinkWrap: true,
        physics: const NeverScrollableScrollPhysics(),
        padding: EdgeInsets.zero,
        children: tiles.map((t) => _BrowseCard(tile: t)).toList(),
      );
    });
  }
}

class _BrowseCard extends StatelessWidget {
  const _BrowseCard({required this.tile});
  final BrowseTile tile;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final count = tile.count == 0
        ? tr('None yet')
        : '${tile.count} exercise${tile.count == 1 ? '' : 's'}';
    return GlassPanel(
      radius: AppRadii.md,
      padding: const EdgeInsets.all(AppSpacing.md),
      onTap: tile.onTap,
      child: Column(
        children: [
          SizedBox.square(
            dimension: 56,
            child: tile.group != null
                ? MuscleArt(group: tile.group!)
                : Icon(tile.icon, size: 34, color: p.selectionEdge),
          ),
          const SizedBox(height: 6),
          Text(tile.label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700, height: 1.25)),
          Text(count,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 12, height: 1.3, color: p.textSecondary)),
        ],
      ),
    );
  }
}
