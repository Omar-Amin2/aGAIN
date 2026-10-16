import 'package:flutter/material.dart';

import '../app_routes.dart';
import '../l10n/l10n.dart';
import 'adaptive.dart';
import 'buttons.dart';

/// The gear that opens Settings, on Home's header on a phone and at the
/// foot of the tablet rail (owner, 13 Oct: in place of the side menu, whose
/// other places moved where they belong: Measures and Progress photos to
/// Trends, Exercises to Routines, the guides and About to Settings › Help).
/// One gear on a screen: beside the rail, Home's header has none.
class SettingsButton extends StatelessWidget {
  const SettingsButton({super.key});

  /// A little larger than the other header buttons (44), with a solid
  /// gear: a bare outline gear was easy to miss (owner, 13 Oct).
  static const size = 52.0;

  @override
  Widget build(BuildContext context) => GlassIconButton(
        icon: AppIcons.settings,
        tooltip: tr('Settings'),
        size: size,
        onPressed: () => Navigator.of(context).pushNamed(AppRoutes.settings),
      );
}
