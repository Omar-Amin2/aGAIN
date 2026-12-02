import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../l10n/l10n.dart';
import '../../state/account_controller.dart';
import '../../theme/app_palette.dart';
import '../../theme/app_theme.dart';
import '../../widgets/buttons.dart';
import '../../widgets/cloud_backup_panel.dart';
import '../../widgets/common.dart';
import '../../widgets/glass.dart';
import '../account_screen.dart';
import '../data_settings.dart';

/// Backup & data page under Settings › Backup & data (Logical 1 → 5 order):
/// 1. Cloud backup, 2. Offline backup, 3. Import & export, 4. Recovery, 5. Danger zone.
class BackupDataSettingsPage extends StatelessWidget {
  const BackupDataSettingsPage({super.key});

  @override
  Widget build(BuildContext context) {
    final account = context.watch<AccountController?>();
    return ListView(
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      padding: const EdgeInsetsDirectional.fromSTEB(
        AppSpacing.lg,
        AppSpacing.sm,
        AppSpacing.lg,
        AppSpacing.xxl,
      ),
      children: [
        SectionLabel(tr('Cloud backup')),
        if (account?.status == AccountStatus.signedIn)
          const CloudBackupPanel(
            showWithdrawButton: false,
            collapseAgreedConsent: true,
          )
        else
          _CloudBackupAuthCard(account: account),
        const DataSettingsSection(),
      ],
    );
  }
}

class _CloudBackupAuthCard extends StatelessWidget {
  const _CloudBackupAuthCard({required this.account});
  final AccountController? account;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final status = account?.status ?? AccountStatus.signedOut;
    final (IconData icon, Color iconColor, Color? borderColor, String title, String subtitle, String action,
        IconData? actionIcon) = switch (status) {
      AccountStatus.needsReauth => (
        Icons.error_outline_rounded,
        p.warningText,
        p.warningText.withValues(alpha: 0.45),
        tr('Sign in again to resume backup'),
        account?.accountEmail ?? tr('Your workouts stay on this phone while backup is paused.'),
        tr('Sign in'),
        Icons.login_rounded,
      ),
      AccountStatus.unavailable => (
        Icons.cloud_off_rounded,
        p.textSecondary,
        null,
        tr('Cloud backup is unavailable'),
        tr('Offline backup files still work on this phone.'),
        tr('Open account'),
        null,
      ),
      _ => (
        Icons.cloud_upload_outlined,
        p.accentText,
        null,
        tr('Back up & sync across phones'),
        tr('Free for 1 phone, optional. Sign in to start.'),
        tr('Sign in to back up'),
        Icons.login_rounded,
      ),
    };

    return GlassPanel(
      borderColor: borderColor,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ExcludeSemantics(child: Icon(icon, color: iconColor, size: 22)),
              const SizedBox(width: AppSpacing.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: TextStyle(
                        fontWeight: FontWeight.w600,
                        fontSize: 15.5,
                        color: p.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      style: TextStyle(color: p.textSecondary, fontSize: 13),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.md),
          GlassButton(
            label: action,
            icon: actionIcon,
            expand: true,
            onPressed: () => AccountScreen.push(context),
          ),
        ],
      ),
    );
  }
}
