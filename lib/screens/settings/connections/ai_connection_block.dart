import 'package:flutter/material.dart';

import '../../../l10n/l10n.dart';
import '../../../theme/app_theme.dart';
import '../../../widgets/plan_with_ai.dart';
import '../../../widgets/settings_primitives.dart';
import 'connection_block.dart';

/// AI assistants block (MCP app connectors + free Copy & paste prompt).
class AiConnectionBlock extends ConnectionBlock {
  const AiConnectionBlock();

  @override
  String get id => 'ai';

  @override
  IconData get icon => Icons.auto_awesome_outlined;

  @override
  ConnectionSnapshot snapshot(BuildContext context) {
    // shortcut: no server-side connected-clients list yet; upgrade to connected status when GET /oauth/clients is added.
    return ConnectionSnapshot(
      available: true,
      status: ConnectionStatus.available,
      title: tr(kPlanWithAiLabel),
      subtitle: tr(kPlanWithAiDetail),
    );
  }

  @override
  Future<void> open(BuildContext context) => Navigator.of(context).push(
        MaterialPageRoute<void>(
          settings: const RouteSettings(name: '/settings/connections/ai'),
          builder: (_) => SettingsPageScaffold(
            title: tr(kPlanWithAiLabel),
            child: ListView(
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
              padding: const EdgeInsetsDirectional.fromSTEB(
                AppSpacing.lg,
                AppSpacing.sm,
                AppSpacing.lg,
                AppSpacing.xxl,
              ),
              children: const [PlanWithAiSection()],
            ),
          ),
        ),
      );
}
