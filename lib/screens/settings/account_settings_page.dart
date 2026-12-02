import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../app_routes.dart';
import '../../l10n/l10n.dart';
import '../../services/cloud/auth_service.dart';
import '../../services/cloud/avatar_storage.dart';
import '../../services/upsell_policy.dart';
import '../../state/account_controller.dart';
import '../../state/coach_gate.dart';
import '../../state/pro_controller.dart';
import '../../state/profile_controller.dart';
import '../../state/settings_controller.dart';
import '../../state/sync_controller.dart';
import '../../theme/app_palette.dart';
import '../../theme/app_theme.dart';
import '../../theme/layout.dart';
import '../../widgets/buttons.dart';
import '../../widgets/cloud_backup_panel.dart' show CloudErasingIndicator;
import '../../widgets/cloud_settings_card.dart';
import '../../widgets/common.dart';
import '../../widgets/glass.dart';
import '../../widgets/pro_gate.dart';
import '../../widgets/pro_status.dart';
import '../../widgets/profile_avatar.dart';
import '../../widgets/settings_primitives.dart';
import '../account_screen.dart';
import '../settings_screen.dart';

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

T? _maybeRead<T>(BuildContext context) {
  try {
    return Provider.of<T>(context, listen: false);
  } on ProviderNotFoundException {
    return null;
  }
}

/// Account page under Settings › Account.
///
/// Unifies local profile name, authentication, Pro membership (`S-02`), cloud
/// backup bridge (`S-11`), conditional Coaching links (`S-13`/`S-14`), sign-out
/// (`S-95`), and isolated account deletion (`S-96`).
class AccountSettingsPage extends StatefulWidget {
  const AccountSettingsPage({super.key});

  @override
  State<AccountSettingsPage> createState() => _AccountSettingsPageState();
}

class _AccountSettingsPageState extends State<AccountSettingsPage> {
  @override
  void initState() {
    super.initState();
    _maybeRead<AccountController>(context)?.start();
  }

  @override
  Widget build(BuildContext context) {
    return ListView(
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      padding: const EdgeInsetsDirectional.fromSTEB(
        AppSpacing.lg,
        AppSpacing.sm,
        AppSpacing.lg,
        AppSpacing.xxl,
      ),
      children: const [
        _DeletePendingBanner(),
        _IdentityCard(),
        SizedBox(height: AppSpacing.md),
        _ProRow(),
        SizedBox(height: AppSpacing.md),
        _CloudBackupRow(),
        _CoachingSection(),
        _SignedInActions(),
      ],
    );
  }
}

class _DeletePendingBanner extends StatelessWidget {
  const _DeletePendingBanner();

  @override
  Widget build(BuildContext context) {
    final (deletePending, busy) = _maybeSelect<AccountController, (bool, bool)>(
      context,
      (a) => (a.deletePending, a.isBusy),
      (false, false),
    );
    if (!deletePending) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.md),
      child: AccountDeletePendingPanel(
        onFinish: busy ? null : () => runAccountDelete(context),
        onKeep: busy ? null : () => keepPendingAccount(context),
      ),
    );
  }
}

class _ProRow extends StatelessWidget {
  const _ProRow();

  @override
  Widget build(BuildContext context) {
    final subtitle = _maybeSelect<ProController, String>(
      context,
      proSettingsText,
      tr('See what Pro adds'),
    );
    return GlassPanel(
      padding: EdgeInsets.zero,
      child: SettingsRow(
        rowKey: SettingsScreen.proKey,
        title: tr('AGAIN Pro'),
        badge: const ProBadge(alsoForPro: true),
        subtitle: subtitle,
        onTap: () => ProGate.open(context, from: UpsellPlace.settings),
      ),
    );
  }
}

class _CloudBackupRow extends StatelessWidget {
  const _CloudBackupRow();

  @override
  Widget build(BuildContext context) {
    final hasAccount = _maybeSelect<AccountController, (AccountStatus, String?, bool, bool, bool)?>(
          context,
          (a) => (
            a.status,
            a.user?.email ?? a.user?.label,
            a.consentOutdated,
            a.hasConsent,
            a.backupEnabled,
          ),
          null,
        ) !=
        null;
    final account = hasAccount ? _maybeRead<AccountController>(context) : null;
    final subtitle = _maybeSelect<SyncController, String>(
      context,
      (sync) => account != null ? CloudSettingsCard.backupSummary(account, sync) : tr('Free and optional'),
      account != null ? CloudSettingsCard.backupSummary(account, null) : tr('Free and optional'),
    );
    return GlassPanel(
      padding: EdgeInsets.zero,
      child: SettingsRow(
        icon: Icons.cloud_sync_outlined,
        title: tr(kCloudBackupLabel),
        subtitle: subtitle,
        onTap: () => SettingsScreen.openGroup(context, SettingsGroup.data),
      ),
    );
  }
}

class _CoachingSection extends StatelessWidget {
  const _CoachingSection();

  @override
  Widget build(BuildContext context) {
    final (enabled, canCoach) = _maybeSelect<CoachGate, (bool, bool)>(
      context,
      (g) => (g.enabled, g.canCoach),
      (false, false),
    );
    if (!enabled && !canCoach) return const SizedBox.shrink();

    final p = context.palette;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        SectionLabel(tr('Coaching')),
        GlassPanel(
          padding: EdgeInsets.zero,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (enabled)
                SettingsRow(
                  icon: Icons.sports_rounded,
                  title: tr('Coach'),
                  subtitle: tr('Link with your coach and choose what they see'),
                  onTap: () => Navigator.of(context).pushNamed(AppRoutes.myCoach),
                ),
              if (enabled && canCoach)
                Divider(color: p.glassBorder, height: 1, indent: 56, endIndent: 16),
              if (canCoach)
                SettingsRow(
                  icon: Icons.groups_rounded,
                  title: tr('Clients'),
                  subtitle: tr('Invite and manage the people you coach'),
                  onTap: () => Navigator.of(context).pushNamed(AppRoutes.clients),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

class _SignedInActions extends StatelessWidget {
  const _SignedInActions();

  @override
  Widget build(BuildContext context) {
    final (signedIn, busy, deleting) = _maybeSelect<AccountController, (bool, bool, bool)>(
      context,
      (a) => (
        a.status == AccountStatus.signedIn && a.user != null,
        a.isBusy,
        a.busy == AccountTask.delete,
      ),
      (false, false, false),
    );
    if (!signedIn) return const SizedBox.shrink();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        const SizedBox(height: AppSpacing.xl),
        GlassButton(
          label: tr('Sign out'),
          icon: Icons.logout_rounded,
          expand: true,
          onPressed: busy ? null : () => runAccountSignOut(context),
        ),
        const SizedBox(height: AppSpacing.sm),
        SectionLabel(tr('Danger zone')),
        SettingsDangerPanel(
          child: deleting
              ? const _ErasingAccountIndicator()
              : SettingsRow(
                  icon: Icons.delete_forever_rounded,
                  title: tr('Delete account'),
                  subtitle: tr(
                    'Deleting erases your account and its cloud backup. Workouts on this phone are kept.',
                  ),
                  destructive: true,
                  showChevron: false,
                  padding: const EdgeInsetsDirectional.symmetric(
                    horizontal: AppSpacing.sm,
                    vertical: AppSpacing.sm,
                  ),
                  onTap: busy ? null : () => runAccountDelete(context),
                ),
        ),
      ],
    );
  }
}

class _ErasingAccountIndicator extends StatelessWidget {
  const _ErasingAccountIndicator();

  @override
  Widget build(BuildContext context) {
    final count = _maybeSelect<AccountController, int>(
      context,
      (a) => a.erasedDocuments,
      0,
    );
    return CloudErasingIndicator(count: count);
  }
}

class _IdentityCard extends StatelessWidget {
  const _IdentityCard();

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final displayName = _maybeSelect<SettingsController, String>(
      context,
      (s) => s.displayName,
      '',
    );
    final (user, needsReauth) = _maybeSelect<AccountController, (AccountUser?, bool)>(
      context,
      (a) => (
        // Ignore displayName here; _IdentityAvatar tracks name changes alone.
        a.status == AccountStatus.signedIn ? a.user?.copyWith(displayName: '') : null,
        a.status == AccountStatus.needsReauth,
      ),
      (null, false),
    );
    final shownName = displayName.isNotEmpty
        ? displayName
        : (user?.label?.isNotEmpty == true ? user!.label! : tr('Your name'));
    final hasName = displayName.isNotEmpty || (user?.label?.isNotEmpty == true);

    return GlassPanel(
      padding: EdgeInsets.zero,
      contentMaxWidth: kFormMaxWidth,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsetsDirectional.all(AppSpacing.lg),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    _IdentityAvatar(uid: user?.uid),
                    const SizedBox(width: AppSpacing.md),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            shownName,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 18,
                              fontWeight: FontWeight.w700,
                              color: hasName ? p.textPrimary : p.textTertiary,
                            ),
                          ),
                          const SizedBox(height: 2),
                          if (user == null)
                            Text(tr('For the greeting on Home'), style: context.secondaryText)
                          else ...[
                            if (user.email != null)
                              Text(
                                user.email!,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: context.secondaryText,
                              ),
                            Text(
                              buildAccountProviderLine(user),
                              style: TextStyle(color: p.textTertiary, fontSize: 12),
                            ),
                            const _FounderBadge(),
                          ],
                        ],
                      ),
                    ),
                    IconButton(
                      icon: const Icon(Icons.edit_outlined),
                      tooltip: tr('Edit'),
                      constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
                      onPressed: () => _editDisplayName(context, displayName),
                    ),
                  ],
                ),
                if (user != null && user.usesPassword && !user.emailVerified) ...[
                  const SizedBox(height: AppSpacing.md),
                  const _EmailVerificationStrip(),
                ],
              ],
            ),
          ),
          Divider(color: p.glassBorder, height: 1),
          if (user != null)
            SettingsRow(
              icon: Icons.badge_outlined,
              title: tr('Coaching profile'),
              onTap: () => Navigator.of(context).pushNamed(AppRoutes.profile),
            )
          else
            SettingsRow(
              icon: Icons.login_rounded,
              iconColor: needsReauth ? p.warningText : null,
              title: tr('Sign in or create an account'),
              subtitle: needsReauth
                  ? tr('Sign in again to resume backup')
                  : tr('Free and optional. Backs up your workouts.'),
              onTap: () => AccountScreen.push(context),
            ),
        ],
      ),
    );
  }
}

Future<void> _editDisplayName(BuildContext context, String initial) async {
  final result = await showDialog<String>(
    context: context,
    builder: (_) => _EditNameDialog(initial: initial),
  );
  if (result != null && context.mounted) {
    await _maybeRead<SettingsController>(context)?.setDisplayName(result);
  }
}

class _EditNameDialog extends StatefulWidget {
  const _EditNameDialog({required this.initial});

  final String initial;

  @override
  State<_EditNameDialog> createState() => _EditNameDialogState();
}

class _EditNameDialogState extends State<_EditNameDialog> {
  late final _controller = TextEditingController(text: widget.initial);

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(tr('Your name')),
      content: TextField(
        controller: _controller,
        autofocus: true,
        textCapitalization: TextCapitalization.words,
        textInputAction: TextInputAction.done,
        autocorrect: false,
        inputFormatters: [LengthLimitingTextInputFormatter(40)],
        decoration: InputDecoration(
          labelText: tr('Your name'),
          helperText: tr('For the greeting on Home'),
          helperMaxLines: 2,
        ),
        onSubmitted: (v) => Navigator.of(context).pop(v),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(tr('Cancel')),
        ),
        TextButton(
          onPressed: () => Navigator.of(context).pop(_controller.text),
          child: Text(tr('Save')),
        ),
      ],
    );
  }
}

class _IdentityAvatar extends StatelessWidget {
  const _IdentityAvatar({required this.uid});

  final String? uid;

  @override
  Widget build(BuildContext context) {
    final name = _maybeSelect<SettingsController, String>(
      context,
      (s) => s.displayName,
      '',
    );
    final hasProfileController = _maybeRead<ProfileController>(context) != null;
    final profile = _maybeSelect<ProfileController, ({String? name, int? photoVersion})?>(
      context,
      (p) => p.profile == null ? null : (name: p.profile!.name, photoVersion: p.profile!.photoVersion),
      null,
    );
    final fallbackLabel = _maybeSelect<AccountController, String?>(
      context,
      (a) => a.status == AccountStatus.signedIn ? a.user?.label : null,
      null,
    );
    final hasAvatarStorage = _maybeRead<AvatarStorage>(context) != null;

    final avatarName = profile?.name ?? (name.isNotEmpty ? name : (fallbackLabel ?? ''));
    final avatar = uid != null && hasProfileController && hasAvatarStorage
        ? ProfileAvatar(
            uid: uid!,
            version: profile?.photoVersion,
            name: avatarName,
            size: 52,
          )
        : UserAvatar(name: avatarName, size: 52);
    return ExcludeSemantics(child: avatar);
  }
}

class _FounderBadge extends StatelessWidget {
  const _FounderBadge();

  @override
  Widget build(BuildContext context) =>
      isAccountFounder(context) ? const AccountFounderBadge() : const SizedBox.shrink();
}

class _EmailVerificationStrip extends StatelessWidget {
  const _EmailVerificationStrip();

  @override
  Widget build(BuildContext context) {
    final busy = _maybeSelect<AccountController, bool>(
      context,
      (a) => a.isBusy,
      false,
    );
    final p = context.palette;
    final dark = p.brightness == Brightness.dark;
    return Container(
      padding: const EdgeInsetsDirectional.all(AppSpacing.md),
      decoration: BoxDecoration(
        color: p.warningText.withValues(alpha: dark ? 0.12 : 0.08),
        borderRadius: BorderRadius.circular(AppRadii.sm),
        border: Border.all(color: p.warningText.withValues(alpha: 0.4)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(Icons.mark_email_unread_outlined, color: p.warningText, size: 20),
              const SizedBox(width: AppSpacing.sm),
              Expanded(
                child: Text(
                  tr('Verify your email with the link we sent. Backup works while you wait.'),
                  style: TextStyle(color: p.textPrimary, fontSize: 13.5, height: 1.35),
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.xs),
          Wrap(
            alignment: WrapAlignment.end,
            spacing: AppSpacing.xs,
            children: [
              TextButton(
                onPressed: busy ? null : () => resendAccountVerification(context),
                style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
                child: Text(tr('Resend email')),
              ),
              TextButton(
                onPressed: busy ? null : () => checkAccountVerified(context),
                style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
                child: Text(tr("I've verified")),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
