import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../app_routes.dart';
import '../state/settings_controller.dart';
import '../state/tips.dart';
import '../theme/app_palette.dart';
import '../theme/app_theme.dart';
import '../widgets/adaptive.dart';
import '../widgets/buttons.dart';
import '../widgets/common.dart';
import '../widgets/glass.dart';
import '../l10n/l10n.dart';

/// Settings › Tips & gestures (owner, 11 Oct): every first-time tip in one
/// list, whether they show, and "Show tips again". Route
/// `'/settings/tips'` ([openTipsScreen]).
class TipsScreen extends StatelessWidget {
  const TipsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    const body = _TipsBody();
    if (!AppPlatform.isIOS) {
      return GlassScaffold(appBar: AppBar(title: Text(tr('Tips & gestures'))), body: body);
    }
    final p = context.palette;
    return CupertinoPageScaffold(
      backgroundColor: p.base,
      navigationBar: CupertinoNavigationBar(
        leading: const MergeSemantics(child: CupertinoNavigationBarBackButton()),
        middle: Text(tr('Tips & gestures')),
        transitionBetweenRoutes: false,
        backgroundColor: p.base.withValues(alpha: 0.7),
        border: Border(bottom: BorderSide(color: p.glassBorder, width: 0.5)),
      ),
      child: const GlassScaffold(body: body),
    );
  }
}

Future<void> openTipsScreen(BuildContext context) => Navigator.of(context).pushNamed(AppRoutes.tips);

class _TipsBody extends StatelessWidget {
  const _TipsBody();

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final tips = context.read<SettingsController>().tips;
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
                        child: Icon(tip.icon, size: 22, color: p.accentText),
                      ),
                      const SizedBox(width: AppSpacing.md),
                      Expanded(child: Text(tr(tip.text), style: TextStyle(color: p.textPrimary, fontSize: 15))),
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
