import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../l10n/l10n.dart';
import '../services/push/push_messaging.dart';
import '../services/rest_alert_service.dart' show RestAlerts;
import '../theme/app_palette.dart';
import '../theme/app_theme.dart';
import 'adaptive.dart';

/// "Notifications are off for AGAIN, so you won't hear…" with **Turn on**,
/// which opens the phone's notification settings. Shown only while the OS
/// says denied; read when it appears and again when the app comes back to
/// the front (the lifter may have turned them on in Settings). Nothing
/// until the answer is known.
class PushOffLine extends StatefulWidget {
  const PushOffLine({super.key, required this.text});

  /// What the lifter will miss, already in their language.
  final String text;

  @override
  State<PushOffLine> createState() => _PushOffLineState();
}

class _PushOffLineState extends State<PushOffLine> {
  late final AppLifecycleListener _lifecycle;
  PushPermission? _permission;
  var _reads = 0;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onResume: () => unawaited(_read()));
    unawaited(_read());
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }

  Future<void> _read() async {
    final messaging = context.read<PushMessaging?>();
    if (messaging == null) return;
    final read = ++_reads;
    PushPermission permission;
    try {
      permission = await messaging.permission();
    } on Object catch (e) {
      debugPrint('Notification permission: $e');
      // Not knowing is not "denied": drop the older answer, show nothing.
      if (mounted && read == _reads && _permission != null) setState(() => _permission = null);
      return;
    }
    // A later read is the newer answer.
    if (mounted && read == _reads) setState(() => _permission = permission);
  }

  @override
  Widget build(BuildContext context) {
    if (_permission != PushPermission.denied) return const SizedBox.shrink();
    final p = context.palette;
    return Padding(
      padding: const EdgeInsetsDirectional.only(bottom: AppSpacing.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(widget.text, style: TextStyle(color: p.textSecondary, fontSize: 13)),
          AdaptiveTextButton(
            label: tr('Turn on'),
            onPressed: () => unawaited(context.read<RestAlerts>().openNotificationSettings()),
          ),
        ],
      ),
    );
  }
}
