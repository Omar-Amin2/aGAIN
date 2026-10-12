import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../config/legal_links.dart';
import '../screens/account_screen.dart';
import '../screens/pro_screen.dart';
import '../state/account_controller.dart';
import '../state/sync_controller.dart';
import '../theme/app_palette.dart';
import 'glass.dart';
import 'legal_link.dart';
import 'sync_widgets.dart';

/// Settings › Backup and Pro: the two ways into the optional account and
/// Pro (user-initiated, so allowed from the first launch; roadmap §5.3),
/// and the privacy policy, which Play and the App Store want reachable in
/// the app.
class CloudSettingsCard extends StatelessWidget {
  const CloudSettingsCard({super.key, this.openUrl});

  /// Opens the privacy policy; tests pass a fake.
  final Future<bool> Function(Uri url)? openUrl;

  /// The Back up & sync row's second line: where the account stands, so a
  /// lost sign-in shows without opening the account, and where backup stands
  /// (money.md §3.7: "Backed up · just now", "12 changes waiting, will back
  /// up when online").
  static String backupSummary(AccountController account, [SyncController? sync, DateTime? now]) {
    final who = account.user?.email ?? account.user?.label ?? 'Signed in';
    return switch (account.status) {
      AccountStatus.signedIn when sync?.status == BackupStatus.needsChoice =>
        '$who. ${syncStatusLine(sync!, now: now)}',
      AccountStatus.signedIn when account.consentOutdated && !account.hasConsent =>
        '$who. Backup paused: review what it covers',
      AccountStatus.signedIn when !account.backupEnabled => '$who. Backup is off',
      AccountStatus.signedIn when sync != null => '$who. ${syncStatusLine(sync, now: now)}',
      AccountStatus.signedIn => who,
      AccountStatus.needsReauth => 'Sign in again to resume backup',
      _ => 'Free and optional',
    };
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final account = context.watch<AccountController>();
    final sync = context.watch<SyncController?>();
    final summary = backupSummary(account, sync);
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
            Divider(color: p.glassBorder, height: 1),
            row(
              Icons.privacy_tip_outlined,
              'Privacy policy',
              'What backup stores, and how to delete your account',
              () => openLegalPage(context, LegalLinks.privacyPolicy, open: openUrl),
            ),
          ],
        ),
      ),
    );
  }
}
