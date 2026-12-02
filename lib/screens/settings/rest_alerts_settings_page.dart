import 'package:flutter/material.dart';

import '../../theme/app_theme.dart';
import '../../widgets/rest_timer_settings.dart';

/// Rest & alerts page under Settings › Rest & alerts.
class RestAlertsSettingsPage extends StatelessWidget {
  const RestAlertsSettingsPage({super.key});

  @override
  Widget build(BuildContext context) => ListView(
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        padding: const EdgeInsetsDirectional.fromSTEB(
          AppSpacing.lg,
          AppSpacing.sm,
          AppSpacing.lg,
          AppSpacing.xxl,
        ),
        children: const [RestTimerSettings()],
      );
}
