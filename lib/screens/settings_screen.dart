import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../l10n/l10n.dart';
import '../state/account_controller.dart';
import '../state/pro_controller.dart';
import '../state/sync_controller.dart';
import '../theme/app_palette.dart';
import '../theme/app_theme.dart';
import '../widgets/glass.dart';
import '../widgets/pro_gate.dart';
import '../widgets/settings_primitives.dart';
import '../widgets/sync_widgets.dart';
import 'settings/account_settings_page.dart';
import 'settings/backup_data_settings_page.dart';
import 'settings/connections_settings_page.dart';
import 'settings/units_settings_page.dart';
import 'settings/help_about_settings_page.dart';
import 'settings/language_appearance_page.dart';
import 'settings/rest_alerts_settings_page.dart';
import 'settings/workout_settings_page.dart';

export '../widgets/settings_primitives.dart' show SettingsPageScaffold;

/// Screen 10: Settings hub and group dispatcher.
class SettingsScreen extends StatelessWidget {
  const SettingsScreen({super.key});

  /// Keys preserved for navigation and tests.
  static const accountKey = ValueKey('settings.account');
  static const proKey = ValueKey('settings.pro');

  /// Opens [group]'s page.
  static Future<void> openGroup(BuildContext context, SettingsGroup group) =>
      Navigator.of(context).push(MaterialPageRoute<void>(
        settings: RouteSettings(name: '/settings/${group.name}'),
        builder: (_) => SettingsGroupScreen(group: group),
      ));

  /// Opens the Rest & alerts page from Settings › Workout.
  static Future<void> openRestAlerts(BuildContext context) =>
      Navigator.of(context).push(MaterialPageRoute<void>(
        settings: const RouteSettings(name: '/settings/alerts'),
        builder: (_) => SettingsPageScaffold(
          title: tr('Rest & alerts'),
          child: const RestAlertsSettingsPage(),
        ),
      ));

  @override
  Widget build(BuildContext context) {
    return SettingsPageScaffold(
      title: tr('Settings'),
      child: ListView(
        padding: const EdgeInsetsDirectional.fromSTEB(
          AppSpacing.lg,
          AppSpacing.sm,
          AppSpacing.lg,
          AppSpacing.xxl,
        ),
        children: [
          for (var i = 0; i < SettingsGroup.values.length; i++) ...[
            if (i > 0) const SizedBox(height: AppSpacing.sm),
            _HubCard(group: SettingsGroup.values[i]),
          ],
        ],
      ),
    );
  }
}

/// Settings' groups, in the order the hub lists them.
enum SettingsGroup {
  account('Account', 'Your name, personal details, sign-in and Pro', Icons.person_outline_rounded),
  workout('Workout', 'Gyms, rating sets, rest, builder and schedule', Icons.fitness_center_rounded),
  connections('Connections', 'Health apps and AI assistants', Icons.link_rounded),
  units('Units', 'Workout weights, body weight, height and measurements', Icons.straighten_rounded),
  appearance('Language & appearance', 'Mode, theme, background, language', Icons.palette_outlined),
  data('Backup & data', 'Cloud backup, backup files, export, import, Recently deleted', Icons.folder_outlined),
  help('Help & about', 'Tips, the effort guide, feedback', Icons.help_outline_rounded);

  const SettingsGroup(this._title, this._summary, this.icon);
  final String _title;
  final String _summary;
  final IconData icon;

  String get title => tr(_title);
  String get summary => tr(_summary);
}

String settingsPath(SettingsGroup group, [String? row]) =>
    [tr('Settings'), group.title, if (row != null) tr(row)].join(' › ');

/// One group's page.
class SettingsGroupScreen extends StatelessWidget {
  const SettingsGroupScreen({super.key, required this.group});
  final SettingsGroup group;

  @override
  Widget build(BuildContext context) => SettingsPageScaffold(
        title: group.title,
        child: switch (group) {
          SettingsGroup.account => const AccountSettingsPage(),
          SettingsGroup.workout => const WorkoutSettingsPage(),
          SettingsGroup.connections => const ConnectionsSettingsPage(),
          SettingsGroup.units => const UnitsSettingsPage(),
          SettingsGroup.appearance => const LanguageAppearancePage(),
          SettingsGroup.data => const BackupDataSettingsPage(),
          SettingsGroup.help => const HelpAboutSettingsPage(),
        },
      );
}

R _maybeSelect<T, R>(
  BuildContext context,
  R Function(T value) selector,
  R fallback,
) {
  try {
    return context.select<T, R>(selector);
  } on ProviderNotFoundException {
    return fallback;
  }
}

class _HubCard extends StatelessWidget {
  const _HubCard({required this.group});

  final SettingsGroup group;

  @override
  Widget build(BuildContext context) => switch (group) {
        SettingsGroup.account => const _AccountHubCard(),
        SettingsGroup.connections => const _ConnectionsHubCard(),
        SettingsGroup.data => const _DataHubCard(),
        SettingsGroup.workout ||
        SettingsGroup.units ||
        SettingsGroup.appearance ||
        SettingsGroup.help =>
          _HubTile(group: group),
      };
}

class _HubTile extends StatelessWidget {
  const _HubTile({
    required this.group,
    this.rowKey,
    this.badge,
    this.hasWarning = false,
  });

  final SettingsGroup group;
  final Key? rowKey;
  final Widget? badge;
  final bool hasWarning;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final warningIcon = hasWarning
        ? Icon(Icons.error_outline_rounded, size: 18, color: p.warningText)
        : null;
    final resolvedBadge = switch ((badge, warningIcon)) {
      (final b?, final w?) => Row(
          mainAxisSize: MainAxisSize.min,
          children: [b, const SizedBox(width: AppSpacing.xs), w],
        ),
      (final b?, null) => b,
      (null, final w?) => w,
      (null, null) => null,
    };

    return GlassPanel(
      padding: EdgeInsets.zero,
      child: SettingsRow(
        rowKey: rowKey,
        icon: group.icon,
        iconColor: hasWarning ? p.warningText : null,
        boxedIcon: true,
        title: group.title,
        badge: resolvedBadge,
        onTap: () => SettingsScreen.openGroup(context, group),
      ),
    );
  }
}

class _AccountHubCard extends StatelessWidget {
  const _AccountHubCard();

  @override
  Widget build(BuildContext context) {
    final (isPro, billingIssue) = _maybeSelect<ProController, (bool, bool)>(
      context,
      (p) => (p.isPro, p.billingIssue),
      (false, false),
    );
    final hasAttention = _maybeSelect<SyncController, bool>(
      context,
      (s) => syncAttentionLine(s) != null,
      false,
    );
    final accountStatus = _maybeSelect<AccountController, AccountStatus?>(
      context,
      (a) => a.status,
      null,
    );

    final badge = (isPro || billingIssue) ? const ProBadge(alsoForPro: true) : null;
    final needsWarning = hasAttention || billingIssue || accountStatus == AccountStatus.needsReauth;

    return _HubTile(
      group: SettingsGroup.account,
      rowKey: SettingsScreen.accountKey,
      badge: badge,
      hasWarning: needsWarning,
    );
  }
}

class _DataHubCard extends StatelessWidget {
  const _DataHubCard();

  @override
  Widget build(BuildContext context) {
    final hasWarning = _maybeSelect<SyncController, bool>(
      context,
      (sync) => syncAttentionLine(sync) != null,
      false,
    );
    return _HubTile(
      group: SettingsGroup.data,
      hasWarning: hasWarning,
    );
  }
}

class _ConnectionsHubCard extends StatelessWidget {
  const _ConnectionsHubCard();

  @override
  Widget build(BuildContext context) => ConnectionsBuilder(
        builder: (context) => _HubTile(
          group: SettingsGroup.connections,
          hasWarning: connectionsHaveAttention(context),
        ),
      );
}
