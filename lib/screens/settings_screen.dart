import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../l10n/l10n.dart';
import '../state/account_controller.dart';
import '../state/body_store.dart';
import '../state/pro_controller.dart';
import '../state/settings_controller.dart';
import '../state/sync_controller.dart';
import '../theme/app_palette.dart';
import '../theme/app_theme.dart';
import '../widgets/glass.dart';
import '../widgets/plan_with_ai.dart';
import '../widgets/pro_gate.dart';
import '../widgets/settings_primitives.dart';
import '../widgets/sync_widgets.dart';
import 'settings/account_settings_page.dart';
import 'settings/ai_settings_page.dart';
import 'settings/backup_data_settings_page.dart';
import 'settings/body_settings_page.dart';
import 'settings/help_about_settings_page.dart';
import 'settings/language_appearance_page.dart';
import 'settings/rest_alerts_settings_page.dart';
import 'settings/workout_settings_page.dart';
import 'training_settings_screen.dart' show effortScaleLabel;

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

/// Settings' groups, in the order the hub lists them (Clean Flat 8).
enum SettingsGroup {
  account('Account', 'Your name, sign-in and cloud backup', Icons.person_outline_rounded),
  workout('Workout', 'Level, rating sets, units, week start, pre-fill, rest times', Icons.fitness_center_rounded),
  alerts('Rest & alerts', 'Rest-over sound, vibration, lock screen', Icons.notifications_none_rounded),
  body('Body', 'Height, body weight, nutrition', Icons.accessibility_new_rounded),
  appearance('Language & appearance', 'Mode, theme, background, language', Icons.palette_outlined),
  data('Backup & data', 'Cloud backup, backup files, export, import, Recently deleted', Icons.folder_outlined),
  ai(kPlanWithAiLabel, kPlanWithAiDetail, Icons.auto_awesome_outlined),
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

/// A Settings page's chrome: the [AppBar] every pushed screen has.
class SettingsPageScaffold extends StatelessWidget {
  const SettingsPageScaffold({super.key, required this.title, required this.child});
  final String title;
  final Widget child;

  @override
  Widget build(BuildContext context) => GlassScaffold(appBar: AppBar(title: Text(title)), body: child);
}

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
          SettingsGroup.alerts => const RestAlertsSettingsPage(),
          SettingsGroup.body => const BodySettingsPage(),
          SettingsGroup.appearance => const LanguageAppearancePage(),
          SettingsGroup.data => const BackupDataSettingsPage(),
          SettingsGroup.ai => const AiSettingsPage(),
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
        SettingsGroup.workout => const _WorkoutHubCard(),
        SettingsGroup.alerts => const _AlertsHubCard(),
        SettingsGroup.body => const _BodyHubCard(),
        SettingsGroup.appearance => const _AppearanceHubCard(),
        SettingsGroup.data => const _DataHubCard(),
        SettingsGroup.ai || SettingsGroup.help => _HubTile(group: group),
      };
}

class _HubTile extends StatelessWidget {
  const _HubTile({
    required this.group,
    this.rowKey,
    this.iconColor,
    this.subtitle,
    this.badge,
  });

  final SettingsGroup group;
  final Key? rowKey;
  final Color? iconColor;
  final String? subtitle;
  final Widget? badge;

  @override
  Widget build(BuildContext context) => GlassPanel(
        padding: EdgeInsets.zero,
        child: SettingsRow(
          rowKey: rowKey,
          icon: group.icon,
          iconColor: iconColor,
          title: group.title,
          subtitle: subtitle,
          badge: badge,
          onTap: () => SettingsScreen.openGroup(context, group),
        ),
      );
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
    final attention = _maybeSelect<SyncController, String?>(
      context,
      syncAttentionLine,
      null,
    );
    final accountStatus = _maybeSelect<AccountController, AccountStatus?>(
      context,
      (a) => a.status,
      null,
    );

    final p = context.palette;
    final badge = (isPro || billingIssue) ? const ProBadge(alsoForPro: true) : null;

    String? subtitle;
    Color? iconColor;
    if (attention != null) {
      subtitle = attention;
      iconColor = p.warningText;
    } else if (billingIssue) {
      subtitle = tr('Pro · payment problem');
      iconColor = p.warningText;
    } else if (accountStatus == AccountStatus.needsReauth) {
      subtitle = tr('Sign in again to resume backup');
      iconColor = p.warningText;
    } else if (accountStatus == AccountStatus.signedOut || accountStatus == AccountStatus.unavailable) {
      subtitle = tr('Sign in to back up');
    }

    return _HubTile(
      group: SettingsGroup.account,
      rowKey: SettingsScreen.accountKey,
      iconColor: iconColor,
      subtitle: subtitle,
      badge: badge,
    );
  }
}

class _WorkoutHubCard extends StatelessWidget {
  const _WorkoutHubCard();

  @override
  Widget build(BuildContext context) {
    final subtitle = _maybeSelect<SettingsController, String?>(
      context,
      (s) => '${s.unit.label} · ${effortScaleLabel(s.effortScale)}',
      null,
    );
    return _HubTile(group: SettingsGroup.workout, subtitle: subtitle);
  }
}

class _AlertsHubCard extends StatelessWidget {
  const _AlertsHubCard();

  @override
  Widget build(BuildContext context) {
    final subtitle = _maybeSelect<SettingsController, String?>(
      context,
      (s) {
        if (!s.restTimersEnabled && !s.restAlerts) {
          return tr('Rest timer off · Alerts off');
        }
        if (!s.restTimersEnabled) return tr('Rest timer off');
        if (!s.restAlerts) return tr('Alerts off');
        return null;
      },
      null,
    );
    return _HubTile(group: SettingsGroup.alerts, subtitle: subtitle);
  }
}

class _BodyHubCard extends StatelessWidget {
  const _BodyHubCard();

  @override
  Widget build(BuildContext context) {
    final weightKg = _maybeSelect<BodyStore, double?>(
      context,
      (b) => b.currentWeightKg,
      null,
    );
    final subtitle = _maybeSelect<SettingsController, String?>(
      context,
      (s) => weightKg == null ? null : s.unit.format(weightKg),
      null,
    );
    return _HubTile(group: SettingsGroup.body, subtitle: subtitle);
  }
}

class _AppearanceHubCard extends StatelessWidget {
  const _AppearanceHubCard();

  @override
  Widget build(BuildContext context) {
    final subtitle = _maybeSelect<SettingsController, String?>(
      context,
      (s) => '${_languageLabel(s.language)} · ${_themeModeLabel(s.themeMode)}',
      null,
    );
    return _HubTile(group: SettingsGroup.appearance, subtitle: subtitle);
  }

  static String _languageLabel(AppLanguage language) => switch (language) {
        AppLanguage.system => tr('System'),
        AppLanguage.english => tr('English'),
        AppLanguage.arabic => 'العربية',
      };

  static String _themeModeLabel(ThemeMode mode) => switch (mode) {
        ThemeMode.system => tr('System'),
        ThemeMode.light => tr('Light'),
        ThemeMode.dark => tr('Dark'),
      };
}

class _DataHubCard extends StatelessWidget {
  const _DataHubCard();

  @override
  Widget build(BuildContext context) {
    final accountStatus = _maybeSelect<AccountController, AccountStatus?>(
      context,
      (a) => a.status,
      null,
    );
    final syncLine = _maybeSelect<SyncController, ({String? text, bool isWarning})>(
      context,
      (sync) {
        final attention = syncAttentionLine(sync);
        if (attention != null) return (text: attention, isWarning: true);
        if (accountStatus == AccountStatus.signedIn) {
          return (text: syncStatusLine(sync), isWarning: false);
        }
        return (text: null, isWarning: false);
      },
      (text: null, isWarning: false),
    );
    return _HubTile(
      group: SettingsGroup.data,
      iconColor: syncLine.isWarning ? context.palette.warningText : null,
      subtitle: syncLine.text,
    );
  }
}
