import 'package:flutter/material.dart';

import '../config/pro_features.dart';
import '../theme/app_palette.dart';
import '../theme/app_theme.dart';
import '../widgets/common.dart';
import '../widgets/glass.dart';
import '../widgets/pro_gate.dart';

/// The free line, published in the app at `/promise` (roadmap §5.1, money.md
/// §1.1): everything that stays free for good, and the pledges. The same
/// text goes on the store listing and in the terms, word for word.
///
/// Reached from the Pro screen and, after the merge, from Settings. It never
/// sells anything: no plans, no prices, no buttons.
class FreePromiseScreen extends StatelessWidget {
  const FreePromiseScreen({super.key});

  static const routeName = '/promise';

  static Route<void> route() => MaterialPageRoute<void>(
    settings: const RouteSettings(name: routeName),
    builder: (_) => const FreePromiseScreen(),
  );

  static Future<void> push(BuildContext context) => Navigator.of(context).push(route());

  @override
  Widget build(BuildContext context) => GlassScaffold(
    body: ListView(
      padding: const EdgeInsets.only(bottom: AppSpacing.xxl),
      children: const [
        ScreenHeader(title: FreePromise.headline, showBack: true),
        Padding(
          padding: EdgeInsets.symmetric(horizontal: AppSpacing.lg),
          child: FreePromisePanel(),
        ),
      ],
    ),
  );
}

/// The free promise in full: the intro, every free area and the pledges.
class FreePromisePanel extends StatelessWidget {
  const FreePromisePanel({super.key});

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return GlassPanel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(FreePromise.intro, style: TextStyle(color: p.textSecondary, height: 1.35)),
          const SizedBox(height: AppSpacing.md),
          for (final (area, what) in FreePromise.areas)
            Padding(
              padding: const EdgeInsets.only(bottom: AppSpacing.md),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(Icons.check_circle_rounded, size: 18, color: p.success),
                  const SizedBox(width: AppSpacing.sm),
                  Expanded(
                    child: Text.rich(
                      TextSpan(
                        children: [
                          TextSpan(
                            text: '$area. ',
                            style: const TextStyle(fontWeight: FontWeight.w700),
                          ),
                          TextSpan(text: what),
                        ],
                      ),
                      style: TextStyle(color: p.textPrimary, height: 1.35),
                    ),
                  ),
                ],
              ),
            ),
          Divider(color: p.glassBorder),
          const SizedBox(height: AppSpacing.sm),
          for (final pledge in FreePromise.pledges)
            ProPoint(pledge, icon: Icons.verified_user_outlined),
        ],
      ),
    );
  }
}
