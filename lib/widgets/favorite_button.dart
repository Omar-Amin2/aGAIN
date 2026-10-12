import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/exercise.dart';
import '../state/favorites_store.dart';
import '../theme/app_palette.dart';
import 'common.dart';
import '../l10n/l10n.dart';

/// The ★ that stars an exercise (48 dp). It listens to its own key in the
/// favorites box, so a star toggled anywhere (a library row, the details
/// sheet) shows everywhere at once.
class FavoriteButton extends StatelessWidget {
  const FavoriteButton({super.key, required this.exercise});
  final Exercise exercise;

  Future<void> _toggle(BuildContext context, FavoritesStore favorites) async {
    try {
      await favorites.toggle(exercise.id);
    } catch (e) {
      // Hive puts the star back; say why it moved.
      debugPrint('Favorites: toggle failed: $e');
      if (context.mounted) showSnack(context, tr('Couldn\'t save your favorite. Try again.'));
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final favorites = context.read<FavoritesStore>();
    return ValueListenableBuilder(
      valueListenable: favorites.listenable(keys: [exercise.id]),
      builder: (context, _, _) {
        final on = favorites.contains(exercise.id);
        return IconButton(
          isSelected: on,
          icon: Icon(Icons.star_outline_rounded, color: p.textSecondary),
          selectedIcon: Icon(Icons.star_rounded, color: p.selectionEdge),
          tooltip: on
              ? tr('Remove {0} from favorites', [exercise.displayName])
              : tr('Add {0} to favorites', [exercise.displayName]),
          onPressed: () => _toggle(context, favorites),
        );
      },
    );
  }
}
