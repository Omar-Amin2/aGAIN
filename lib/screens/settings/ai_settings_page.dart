import 'package:flutter/material.dart';

import '../../theme/app_theme.dart';
import '../../widgets/plan_with_ai.dart';

/// Plan with AI page under Settings › Plan with AI.
class AiSettingsPage extends StatelessWidget {
  const AiSettingsPage({super.key});

  @override
  Widget build(BuildContext context) => ListView(
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        padding: const EdgeInsetsDirectional.fromSTEB(AppSpacing.lg, AppSpacing.sm, AppSpacing.lg, AppSpacing.xxl),
        children: const [PlanWithAiSection()],
      );
}
