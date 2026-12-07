import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../config/app_info.dart';
import '../../config/legal_links.dart';
import '../../l10n/l10n.dart';
import '../../models/experience_level.dart';
import '../../state/settings_controller.dart';
import '../../theme/app_palette.dart';
import '../../theme/app_theme.dart';
import '../../widgets/adaptive.dart';
import '../../widgets/common.dart';
import '../../widgets/effort_picker.dart';
import '../../widgets/glass.dart';
import '../../widgets/help_links.dart';
import '../../widgets/legal_link.dart';
import '../../widgets/settings_primitives.dart';
import '../free_promise_screen.dart';
import '../tips_screen.dart';

/// Help & about page under Settings › Help & about.
class HelpAboutSettingsPage extends StatelessWidget {
  const HelpAboutSettingsPage({super.key});

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final chosen = context.select<SettingsController, EffortScale>((s) => s.effortScale);
    final scale = chosen == EffortScale.off ? EffortScale.rpe : chosen;
    final feedbackUrl = AppInfo.feedbackUrl;
    final divider = Divider(height: 1, indent: 56, endIndent: 16, color: p.glassBorder);
    final shortVersion = AppInfo.version.split('+').first;

    return ListView(
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      padding: const EdgeInsetsDirectional.fromSTEB(AppSpacing.lg, AppSpacing.sm, AppSpacing.lg, AppSpacing.xxl),
      children: [
        SectionLabel(tr('Guides')),
        GlassPanel(
          padding: EdgeInsets.zero,
          child: Column(
            children: [
              SettingsRow(
                icon: Icons.lightbulb_outline_rounded,
                title: tr('Tips & gestures'),
                onTap: () => openTipsScreen(context),
              ),
              divider,
              SettingsRow(
                icon: AppIcons.effortGuide,
                title: switch (scale) {
                  EffortScale.rir => tr('RIR guide'),
                  EffortScale.simple => tr('Effort guide'),
                  _ => tr('RPE guide'),
                },
                onTap: () => showEffortGuide(context, scale),
              ),
              divider,
              SettingsRow(
                icon: Icons.verified_user_outlined,
                title: tr('What stays free'),
                onTap: () => FreePromiseScreen.push(context),
              ),
            ],
          ),
        ),
        SectionLabel(tr('Support & legal')),
        GlassPanel(
          padding: EdgeInsets.zero,
          child: Column(
            children: [
              if (feedbackUrl != null) ...[
                SettingsRow(
                  icon: AppIcons.feedback,
                  title: tr('Send feedback'),
                  isExternal: true,
                  onTap: () => HelpLinks.sendFeedback(ScaffoldMessenger.of(context), feedbackUrl),
                ),
                divider,
              ],
              SettingsRow(
                icon: Icons.privacy_tip_outlined,
                title: tr('Privacy policy'),
                isExternal: true,
                onTap: () => openLegalPage(context, LegalLinks.privacyPolicy),
              ),
              divider,
              SettingsRow(
                icon: Icons.description_outlined,
                title: tr('Terms of use'),
                isExternal: true,
                onTap: () => openLegalPage(context, LegalLinks.terms),
              ),
              divider,
              SettingsRow(
                icon: AppIcons.about,
                title: tr('About & licences'),
                onTap: () => HelpLinks.showAbout(context),
              ),
            ],
          ),
        ),
        const SizedBox(height: AppSpacing.xl),
        Center(
          child: Text(
            '${AppInfo.name} · ${tr('Version {0}', [shortVersion])}',
            textAlign: TextAlign.center,
            style: TextStyle(color: p.textTertiary, fontSize: 12.5),
          ),
        ),
      ],
    );
  }
}
