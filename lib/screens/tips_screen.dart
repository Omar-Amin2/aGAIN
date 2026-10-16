import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../app_routes.dart';
import '../models/feature.dart';
import '../state/settings_controller.dart';
import '../state/tips.dart';
import '../theme/app_palette.dart';
import '../theme/app_theme.dart';
import '../widgets/buttons.dart';
import '../widgets/common.dart';
import '../widgets/feature_gate.dart';
import '../widgets/glass.dart';
import 'training_settings_screen.dart';
import '../l10n/l10n.dart';

/// Settings › Tips & gestures (owner, 11 Oct): every first-time tip in one
/// list, whether they show, and "Show tips again". Route
/// `'/settings/tips'` ([openTipsScreen]).
class TipsScreen extends StatelessWidget {
  const TipsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    const body = _TipsBody();
    return GlassScaffold(appBar: AppBar(title: Text(tr('Tips & gestures'))), body: body);
  }
}

Future<void> openTipsScreen(BuildContext context) => Navigator.of(context).pushNamed(AppRoutes.tips);

class _TipsBody extends StatelessWidget {
  const _TipsBody();

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final tips = context.read<SettingsController>().tips;
    // Off at Beginner: its tip then says so, with the way to turn it on.
    final setTypes = context.feature(Feature.setTypePicker);
    return ListenableBuilder(
      listenable: tips,
      builder: (context, _) => ListView(
        padding: const EdgeInsets.fromLTRB(AppSpacing.lg, AppSpacing.sm, AppSpacing.lg, AppSpacing.xxl),
        children: [
          GlassPanel(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final (i, tip) in Tip.values.indexed) ...[
                  if (i > 0) Divider(height: AppSpacing.lg, color: p.glassBorder),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Padding(
                        padding: const EdgeInsets.only(top: 2),
                        child: Icon(tip.iconIn(Directionality.of(context)), size: 22, color: p.accentText),
                      ),
                      const SizedBox(width: AppSpacing.md),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Text(tr(tip.textIn(Directionality.of(context))),
                                style: TextStyle(color: p.textPrimary, fontSize: 15)),
                            // As the builder's "Show" link does: Training
                            // settings, on the Set types switch.
                            if (tip == Tip.setType && !setTypes) ...[
                              const SizedBox(height: 2),
                              Text(tr('Off at your level.'), style: context.secondaryText),
                              Align(
                                alignment: AlignmentDirectional.centerStart,
                                child: Semantics(
                                  button: true,
                                  label: tr('Turn on set types in Training settings'),
                                  onTap: () => openTrainingSettings(context, focus: Feature.setTypePicker),
                                  excludeSemantics: true,
                                  child: TextButton(
                                    onPressed: () => openTrainingSettings(context, focus: Feature.setTypePicker),
                                    child: Text(tr('Change in Training settings')),
                                  ),
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ],
                  ),
                ],
              ],
            ),
          ),
          SectionLabel(tr('First-time tips')),
          GlassPanel(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Material(
                  type: MaterialType.transparency,
                  child: SwitchListTile.adaptive(
                    contentPadding: EdgeInsets.zero,
                    activeTrackColor: p.success,
                    title: Text(tr('Show tips'), style: TextStyle(fontWeight: FontWeight.w600)),
                    subtitle: Text(tr('One at a time, where each gesture is used, once.'), style: context.secondaryText),
                    value: tips.enabled,
                    onChanged: tips.setEnabled,
                  ),
                ),
                const SizedBox(height: AppSpacing.sm),
                GlassButton(
                  label: tr('Show tips again'),
                  icon: Icons.replay_rounded,
                  expand: true,
                  onPressed: () async {
                    await tips.showAgain();
                    if (context.mounted) showSnack(context, tr('Tips will show again.'));
                  },
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
