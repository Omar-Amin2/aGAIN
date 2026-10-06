import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../screens/account_screen.dart';
import '../screens/pro_screen.dart';
import '../state/account_controller.dart';
import '../theme/app_palette.dart';
import 'glass.dart';

/// Settings › Backup and Pro: the two ways into the optional account and
/// Pro (user-initiated, so allowed from the first launch; roadmap §5.3).
class CloudSettingsCard extends StatelessWidget {
  const CloudSettingsCard({super.key});

  /// The Back up & sync row's second line: where the account stands, so a
  /// lost sign-in shows without opening the account, and, until the sync
  /// engine is wired in, that nothing uploads yet.
  static String backupSummary(AccountController account) {
    final uploads = account.backupUploads;
    final who = account.user?.email ?? account.user?.label ?? 'Signed in';
    const later = 'Backup starts in a later update';
    return switch (account.status) {
      AccountStatus.signedIn when !uploads => '$who. $later',
      AccountStatus.signedIn when !account.backupEnabled => '$who. Backup is off',
      AccountStatus.signedIn => who,
      AccountStatus.needsReauth when !uploads => 'Your sign-in ended. Sign in again',
      AccountStatus.needsReauth => 'Sign in again to resume backup',
      _ when !uploads => 'Free and optional. $later',
      _ => 'Free and optional',
    };
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final summary = context.select<AccountController, String>(backupSummary);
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
              summary,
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
