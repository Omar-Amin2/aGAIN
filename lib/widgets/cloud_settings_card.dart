import 'package:flutter/material.dart';

import '../screens/account_screen.dart';
import '../screens/pro_screen.dart';
import '../theme/app_palette.dart';
import 'glass.dart';

/// Settings › Backup and Pro: the two ways into the optional account and
/// Pro (user-initiated, so allowed from the first launch; roadmap §5.3).
class CloudSettingsCard extends StatelessWidget {
  const CloudSettingsCard({super.key});

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    Widget row(IconData icon, String title, String subtitle, VoidCallback onTap) => ListTile(
      contentPadding: EdgeInsets.zero,
      minTileHeight: 56,
      leading: Icon(icon, color: p.accent),
      title: Text(title, style: const TextStyle(fontWeight: FontWeight.w600)),
      subtitle: Text(subtitle, style: TextStyle(color: p.textSecondary, fontSize: 13)),
      trailing: Icon(Icons.chevron_right_rounded, color: p.textTertiary),
      onTap: onTap,
    );
    return GlassPanel(
      // The list tiles paint their ink on this, not on the glass fill.
      child: Material(
        type: MaterialType.transparency,
        child: Column(
          children: [
            row(
              Icons.cloud_sync_outlined,
              'Back up & sync',
              'Free and optional',
              () => AccountScreen.push(context),
            ),
            Divider(color: p.glassBorder, height: 1),
            row(
              Icons.workspace_premium_outlined,
              'Pro',
              'What Pro adds, and what stays free',
              () => ProScreen.push(context),
            ),
          ],
        ),
      ),
    );
  }
}
