import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../config/app_info.dart';
import '../../../l10n/l10n.dart';
import '../../../services/health_exporter.dart';
import '../../../theme/app_theme.dart';
import '../../../widgets/health_settings.dart';
import '../../../widgets/settings_primitives.dart';
import 'connection_block.dart';

/// Health store block (Apple Health on iOS; ready for Health Connect when wired).
class HealthConnectionBlock extends ConnectionBlock {
  const HealthConnectionBlock();

  @override
  String get id => 'health';

  @override
  IconData get icon => Icons.favorite_outline_rounded;

  HealthExport? _read(BuildContext context) {
    try {
      return Provider.of<HealthExport?>(context, listen: false);
    } on ProviderNotFoundException {
      return null;
    }
  }

  @override
  Listenable? listenable(BuildContext context) => _read(context)?.statusListenable;

  @override
  Future<void> refresh(BuildContext context) async {
    final health = _read(context);
    if (health != null && health.available.value && health.enabled) {
      await health.refreshAccess();
    }
  }

  @override
  ConnectionSnapshot snapshot(BuildContext context) {
    final health = _read(context);
    if (health == null || !health.available.value) {
      return const ConnectionSnapshot(
        available: false,
        status: ConnectionStatus.available,
        title: '',
      );
    }
    final name = health.exporter.name;
    if (health.enabled && health.accessAllowed.value == false) {
      return ConnectionSnapshot(
        available: true,
        status: ConnectionStatus.attention,
        title: name,
        subtitle: tr('Access is off in the Health app'),
        warningMessage: tr(
          'Access is off in the Health app, so workouts wait here. Allow it: Sharing › Apps › {0}.',
          [AppInfo.name],
        ),
      );
    }
    if (health.enabled) {
      return ConnectionSnapshot(
        available: true,
        status: ConnectionStatus.connected,
        title: name,
        subtitle: tr('Saving finished workouts'),
      );
    }
    return ConnectionSnapshot(
      available: true,
      status: ConnectionStatus.available,
      title: name,
      subtitle: tr('Save workouts to {0}', [name]),
    );
  }

  @override
  Future<void> open(BuildContext context) {
    final health = _read(context);
    final title = health?.exporter.name ?? tr('Health');
    return Navigator.of(context).push(
      MaterialPageRoute<void>(
        settings: const RouteSettings(name: '/settings/connections/health'),
        builder: (_) => SettingsPageScaffold(
          title: title,
          child: ListView(
            padding: const EdgeInsetsDirectional.fromSTEB(
              AppSpacing.lg,
              AppSpacing.sm,
              AppSpacing.lg,
              AppSpacing.xxl,
            ),
            children: const [HealthSettingsSection(showSectionLabel: false)],
          ),
        ),
      ),
    );
  }
}
