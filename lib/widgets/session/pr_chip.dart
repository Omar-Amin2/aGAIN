import 'package:flutter/material.dart';

import '../../theme/app_palette.dart';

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
