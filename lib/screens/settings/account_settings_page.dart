import 'package:clock/clock.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../app_routes.dart';
import '../../config/app_info.dart';
import '../../db/repositories/profile_repository.dart';
import '../../l10n/l10n.dart';
import '../../models/user_profile.dart';
import '../../services/billing/entitlements.dart';
import '../../services/cloud/auth_service.dart';
import '../../services/cloud/avatar_storage.dart';
import '../../services/nutrition_calculator.dart';
import '../../services/upsell_policy.dart';
import '../../state/account_controller.dart';
import '../../state/coach_gate.dart';
import '../../state/coach_streams.dart';
import '../../state/nutrition_profile.dart';
import '../../state/pro_controller.dart';
import '../../state/profile_controller.dart';
import '../../state/settings_controller.dart';
import '../../state/sync_controller.dart';
import '../../theme/app_palette.dart';
import '../../theme/app_theme.dart';
import '../../theme/layout.dart';
import '../../utils/units.dart';
import '../../utils/validators.dart';
import '../../widgets/buttons.dart';
import '../../widgets/cloud_backup_panel.dart' show CloudErasingIndicator;
import '../../widgets/cloud_settings_card.dart';
import '../../widgets/common.dart';
import '../../widgets/glass.dart';
import '../../widgets/height_field.dart';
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
    return SingleChildScrollView(
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      padding: const EdgeInsetsDirectional.fromSTEB(
        AppSpacing.lg,
        AppSpacing.sm,
        AppSpacing.lg,
        AppSpacing.xxl,
      ),
      child: const Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _DeletePendingBanner(),
          _IdentityCard(),
          SizedBox(height: AppSpacing.md),
          _ProRow(),
          SizedBox(height: AppSpacing.md),
          _SignInDetailsSection(),
          _PersonalDetailsSection(),
          //_CloudBackupRow(),
          _CoachingSection(),
          _SignedInActions(),
        ],
      ),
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
    final (isSubscription, subtitle) = _maybeSelect<ProController, (bool, String)>(
      context,
      (p) => (p.source == ProSource.subscription, proSettingsText(p)),
      (false, tr('See what Pro adds')),
    );
    return GlassPanel(
      padding: EdgeInsets.zero,
      child: SettingsRow(
        rowKey: SettingsScreen.proKey,
        icon: Icons.workspace_premium_outlined,
        title: isSubscription ? tr('Manage subscription') : tr('{0} Pro', [AppInfo.name]),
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

class _SignInDetailsSection extends StatelessWidget {
  const _SignInDetailsSection();

  Future<void> _openEmailSheet(BuildContext context, AccountController account, String currentEmail) async {
    final email = TextEditingController();
    await _openCredentialSheet(
      context,
      account: account,
      controllers: [email],
      title: tr('Change email'),
      subtitle: currentEmail.isEmpty ? null : tr('Current: {0}', [currentEmail]),
      submitLabel: tr('Send confirmation link'),
      onSave: () => account.changeEmail(email.text.trim()),
      successMessage: () => tr('Confirmation link sent to {0}.', [email.text.trim()]),
      buildFields: (busy, askCurrent, _, _, submit) => [
        TextFormField(
          controller: email,
          enabled: !busy,
          autofocus: true,
          keyboardType: TextInputType.emailAddress,
          autocorrect: false,
          autofillHints: const [AutofillHints.email],
          textInputAction: askCurrent ? TextInputAction.next : TextInputAction.done,
          onFieldSubmitted: askCurrent ? null : (_) => submit(),
          decoration: InputDecoration(labelText: tr('New email'), prefixIcon: const Icon(Icons.mail_outline_rounded)),
          validator: Validators.email,
        ),
        const SizedBox(height: AppSpacing.sm),
        Text(
          tr("We'll send a confirmation link to your new email before switching."),
          style: TextStyle(color: context.palette.textSecondary, fontSize: 13),
        ),
      ],
    );
  }

  Future<void> _openPasswordSheet(BuildContext context, AccountController account) async {
    final password = TextEditingController();
    final confirm = TextEditingController();
    const min = AccountController.minPasswordLength;
    await _openCredentialSheet(
      context,
      account: account,
      controllers: [password, confirm],
      title: tr('Change password'),
      subtitle: tr('At least {0} characters', [min]),
      submitLabel: tr('Update password'),
      requireCurrentPassword: true,
      onSave: () => account.changePassword(password.text),
      successMessage: () => tr('Password updated.'),
      buildFields: (busy, _, obscure, toggleObscure, submit) => [
        TextFormField(
          controller: password,
          enabled: !busy,
          obscureText: obscure,
          autocorrect: false,
          enableSuggestions: false,
          autofillHints: const [AutofillHints.newPassword],
          textInputAction: TextInputAction.next,
          decoration: InputDecoration(
            labelText: tr('New password'),
            prefixIcon: const Icon(Icons.lock_outline_rounded),
            suffixIcon: IconButton(
              tooltip: obscure ? tr('Show password') : tr('Hide password'),
              icon: Icon(obscure ? Icons.visibility_outlined : Icons.visibility_off_outlined),
              onPressed: toggleObscure,
            ),
          ),
          validator: (v) {
            if (v == null || v.isEmpty) return tr('Password is required');
            return v.length < min ? tr('At least {0} characters', [min]) : null;
          },
        ),
        const SizedBox(height: AppSpacing.md),
        TextFormField(
          controller: confirm,
          enabled: !busy,
          obscureText: obscure,
          autocorrect: false,
          enableSuggestions: false,
          textInputAction: TextInputAction.done,
          onFieldSubmitted: (_) => submit(),
          decoration: InputDecoration(
            labelText: tr('Confirm password'),
            prefixIcon: const Icon(Icons.lock_outline_rounded),
          ),
          validator: (v) => v != password.text ? tr('Passwords do not match') : null,
        ),
      ],
    );
  }

  Future<void> _openCredentialSheet(
    BuildContext context, {
    required AccountController account,
    required List<TextEditingController> controllers,
    required String title,
    String? subtitle,
    required String submitLabel,
    bool requireCurrentPassword = false,
    required Future<CredentialUpdateResult> Function() onSave,
    required String Function() successMessage,
    required List<Widget> Function(bool busy, bool askCurrent, bool obscure, VoidCallback toggleObscure, VoidCallback submit) buildFields,
  }) async {
    final messenger = ScaffoldMessenger.of(context);
    final msg = await showGlassSheet<String>(
      context,
      builder: (_) => _CredentialSheet(
        account: account,
        controllers: controllers,
        title: title,
        subtitle: subtitle,
        submitLabel: submitLabel,
        requireCurrentPassword: requireCurrentPassword,
        onSave: onSave,
        successMessage: successMessage,
        buildFields: buildFields,
      ),
    );
    if (msg != null && context.mounted) {
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(msg)));
    }
  }

  @override
  Widget build(BuildContext context) {
    final (signedIn, user, busy) = _maybeSelect<AccountController, (bool, AccountUser?, bool)>(
      context,
      (a) => (a.status == AccountStatus.signedIn && a.user != null, a.user, a.isBusy),
      (false, null, false),
    );
    if (!signedIn || user == null) return const SizedBox.shrink();
    final p = context.palette;
    final account = _maybeRead<AccountController>(context);
    final changeCue = Text(
      tr('Change'),
      style: TextStyle(color: p.accentText, fontSize: 14, fontWeight: FontWeight.w600),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        SectionLabel(tr('Sign-in details')),
        GlassPanel(
          padding: EdgeInsets.zero,
          child: user.usesPassword
              ? Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    SettingsRow(
                      icon: Icons.mail_outline_rounded,
                      title: tr('Email'),
                      subtitle: user.email ?? '',
                      trailing: changeCue,
                      onTap: busy || account == null ? null : () => _openEmailSheet(context, account, user.email ?? ''),
                    ),
                    Divider(color: p.glassBorder, height: 1, indent: 56, endIndent: 16),
                    SettingsRow(
                      icon: Icons.lock_outline_rounded,
                      title: tr('Password'),
                      subtitle: '••••••••',
                      trailing: changeCue,
                      onTap: busy || account == null ? null : () => _openPasswordSheet(context, account),
                    ),
                  ],
                )
              : SettingsRow(
                  icon: Icons.verified_user_outlined,
                  title: tr('Sign-in method'),
                  subtitle: buildAccountProviderLine(user),
                  showChevron: false,
                ),
        ),
      ],
    );
  }
}

/// Credential-update sheet that verifies current-password re-authentication
/// inline (upfront via [requireCurrentPassword] or when `needsReauth` occurs).
class _CredentialSheet extends StatefulWidget {
  const _CredentialSheet({
    required this.account,
    required this.controllers,
    required this.title,
    this.subtitle,
    required this.submitLabel,
    required this.requireCurrentPassword,
    required this.onSave,
    required this.successMessage,
    required this.buildFields,
  });

  final AccountController account;
  final List<TextEditingController> controllers;
  final String title;
  final String? subtitle;
  final String submitLabel;
  final bool requireCurrentPassword;
  final Future<CredentialUpdateResult> Function() onSave;
  final String Function() successMessage;
  final List<Widget> Function(
    bool busy,
    bool askCurrent,
    bool obscure,
    VoidCallback toggleObscure,
    VoidCallback submit,
  ) buildFields;

  @override
  State<_CredentialSheet> createState() => _CredentialSheetState();
}

class _CredentialSheetState extends State<_CredentialSheet> {
  final _form = GlobalKey<FormState>();
  final _currentPassword = TextEditingController();
  late var _askCurrent = widget.requireCurrentPassword;
  var _obscure = true;
  var _busy = false;
  String? _error;

  @override
  void dispose() {
    _currentPassword.dispose();
    for (final c in widget.controllers) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _submit() async {
    if (_busy || !(_form.currentState?.validate() ?? false)) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    if (_askCurrent && !await widget.account.reauthenticateWithPassword(_currentPassword.text)) {
      final err = widget.account.error;
      widget.account.clearError();
      if (mounted) {
        setState(() {
          _busy = false;
          _error = err;
        });
      }
      return;
    }
    final res = await widget.onSave();
    if (!mounted) return;
    if (res == CredentialUpdateResult.updated) {
      Navigator.of(context).pop(widget.successMessage());
      return;
    }
    final err = widget.account.error;
    widget.account.clearError();
    setState(() {
      _busy = false;
      if (res == CredentialUpdateResult.needsReauth) {
        _askCurrent = true;
        _error = tr('Enter your current password to confirm.');
      } else {
        _error = err;
      }
    });
  }

  Widget _currentPasswordField() => TextFormField(
        controller: _currentPassword,
        enabled: !_busy,
        autofocus: true,
        obscureText: _obscure,
        autocorrect: false,
        enableSuggestions: false,
        autofillHints: const [AutofillHints.password],
        textInputAction: widget.requireCurrentPassword ? TextInputAction.next : TextInputAction.done,
        onFieldSubmitted: widget.requireCurrentPassword ? null : (_) => _submit(),
        decoration: InputDecoration(
          labelText: tr('Current password'),
          prefixIcon: const Icon(Icons.lock_outline_rounded),
          suffixIcon: IconButton(
            tooltip: _obscure ? tr('Show password') : tr('Hide password'),
            icon: Icon(_obscure ? Icons.visibility_outlined : Icons.visibility_off_outlined),
            onPressed: () => setState(() => _obscure = !_obscure),
          ),
        ),
        validator: (v) => (v == null || v.isEmpty) ? tr('Password is required') : null,
      );

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final fields = widget.buildFields(
      _busy,
      _askCurrent,
      _obscure,
      () => setState(() => _obscure = !_obscure),
      _submit,
    );
    return SingleChildScrollView(
      child: Form(
        key: _form,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(widget.title, style: Theme.of(context).textTheme.titleLarge),
            if (widget.subtitle != null) ...[
              const SizedBox(height: 4),
              Text(widget.subtitle!, style: TextStyle(color: p.textSecondary, fontSize: 13.5)),
            ],
            const SizedBox(height: AppSpacing.md),
            if (_askCurrent && widget.requireCurrentPassword) ...[
              _currentPasswordField(),
              const SizedBox(height: AppSpacing.md),
            ],
            ...fields,
            if (_askCurrent && !widget.requireCurrentPassword) ...[
              const SizedBox(height: AppSpacing.md),
              _currentPasswordField(),
            ],
            if (_error != null) ...[
              const SizedBox(height: AppSpacing.md),
              InlineError(_error!),
            ],
            const SizedBox(height: AppSpacing.lg),
            PrimaryButton(label: widget.submitLabel, loading: _busy, onPressed: _busy ? null : _submit),
          ],
        ),
      ),
    );
  }
}

class _CoachingSection extends StatelessWidget {
  const _CoachingSection();

  Future<void> _activate(BuildContext context, {bool? isCoach, bool? isClient}) async {
    final controller = _maybeRead<ProfileController>(context);
    if (controller == null) return;
    final messenger = ScaffoldMessenger.of(context);
    final ok = await controller.setRoles(isCoach: isCoach, isClient: isClient);
    if (!ok && context.mounted) {
      final msg = controller.error;
      if (msg != null) {
        messenger
          ..hideCurrentSnackBar()
          ..showSnackBar(SnackBar(content: Text(msg)));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final enabled = _maybeSelect<CoachGate, bool>(context, (g) => g.enabled, false);
    final signedIn = _maybeSelect<AccountController, bool>(
      context,
      (a) => a.status == AccountStatus.signedIn && a.user != null,
      false,
    );
    if (!enabled || !signedIn) return const SizedBox.shrink();

    final (profile, profileBusy) = _maybeSelect<ProfileController, (bool, bool, bool)>(
      context,
      (p) => (p.profile?.isCoach ?? false, p.profile?.isClient ?? false, p.busy),
      (false, false, false),
    ).let((v) => ((isCoach: v.$1, isClient: v.$2), v.$3));
    final hasCoach = _maybeSelect<MyCoach, bool>(context, (c) => c is HasCoach, false);
    final hasClients = _maybeSelect<List<ClientSummary>?, bool>(
      context,
      (c) => c != null && c.isNotEmpty,
      false,
    );
    final isClient = profile.isClient || hasCoach;
    final isCoach = profile.isCoach || hasClients;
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
              SettingsRow(
                icon: Icons.sports_rounded,
                title: isClient ? tr('Coach') : tr('Be a Client'),
                subtitle: isClient
                    ? tr('Link with your coach and choose what they see')
                    : tr('Link with a coach and share your progress'),
                onTap: isClient
                    ? () => Navigator.of(context).pushNamed(AppRoutes.myCoach)
                    : (profileBusy ? null : () => _activate(context, isClient: true)),
              ),
              Divider(color: p.glassBorder, height: 1, indent: 56, endIndent: 16),
              SettingsRow(
                icon: Icons.groups_rounded,
                title: isCoach ? tr('Clients') : tr('Be a Coach'),
                subtitle: isCoach
                    ? tr('Invite and manage the people you coach')
                    : tr('Invite clients, send plans and track their workouts'),
                onTap: isCoach
                    ? () => Navigator.of(context).pushNamed(AppRoutes.clients)
                    : (profileBusy ? null : () => _activate(context, isCoach: true)),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

extension _LetExt<T> on T {
  R let<R>(R Function(T) f) => f(this);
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
    final label = user?.label ?? '';
    final shownName = displayName.isNotEmpty
        ? displayName
        : (label.isNotEmpty ? label : tr('Your name'));
    final hasName = displayName.isNotEmpty || label.isNotEmpty;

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
                          if (user == null)
                            Text(tr('For the greeting on Home'), style: context.secondaryText)
                          else
                            const _FounderBadge(),
                        ],
                      ),
                    ),
                    IconButton(
                      icon: const Icon(Icons.edit_outlined),
                      tooltip: tr('Edit'),
                      constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
                      onPressed: () => user != null
                          ? Navigator.of(context).pushNamed(AppRoutes.profile)
                          : _editDisplayName(context, displayName),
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
          if (user == null) ...[
            Divider(color: p.glassBorder, height: 1),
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

/// Static personal details (height, sex, birth year) under Settings › Account,
/// available to both guests and signed-in users.
class _PersonalDetailsSection extends StatefulWidget {
  const _PersonalDetailsSection();

  @override
  State<_PersonalDetailsSection> createState() => _PersonalDetailsSectionState();
}

class _PersonalDetailsSectionState extends State<_PersonalDetailsSection> {
  ProfileRepository? _repo;
  UserProfile _profile = const UserProfile();
  bool _loaded = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final repo = _maybeRead<ProfileRepository>(context);
    if (repo != null && !_loaded) {
      _repo = repo;
      _loaded = true;
      _load(repo);
    }
  }

  Future<void> _load(ProfileRepository repo) async {
    final profile = await repo.get();
    if (mounted) setState(() => _profile = profile);
  }

  Future<void> _editHeight(LengthUnit unit) async {
    final repo = _repo;
    if (repo == null) return;
    final cm = await showGlassSheet<double>(
      context,
      builder: (_) => _HeightSheet(initialCm: _profile.heightCm, unit: unit),
    );
    if (cm == null || !mounted) return;
    final updated = UserProfile(heightCm: cm, weightKg: _profile.weightKg);
    await repo.save(updated);
    if (mounted) setState(() => _profile = updated);
  }

  Future<void> _setSex(NutritionSex sex) async {
    final nutrition = _maybeRead<NutritionProfile>(context);
    if (nutrition == null) return;
    await nutrition.setSex(sex);
  }

  Future<void> _editBirthYear(int? current) async {
    final nutrition = _maybeRead<NutritionProfile>(context);
    if (nutrition == null) return;
    final year = await showGlassSheet<int>(
      context,
      builder: (_) => _BirthYearSheet(initialYear: current),
    );
    if (year == null || !mounted) return;
    await nutrition.setBirthYear(year);
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final heightUnit = _maybeSelect<SettingsController, LengthUnit>(
      context,
      (s) => s.heightUnit,
      LengthUnit.cm,
    );
    final (sex, birthYear) = _maybeSelect<NutritionProfile, (NutritionSex?, int?)>(
      context,
      (n) => (n.sex, n.birthYear),
      (null, null),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SectionLabel(tr('About you')),
        GlassPanel(
          contentMaxWidth: kFormMaxWidth,
          padding: EdgeInsets.zero,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SettingsRow(
                icon: Icons.straighten_rounded,
                title: tr('Height'),
                valueText: _profile.heightCm != null ? formatHeight(_profile.heightCm!, heightUnit) : tr('Not set'),
                onTap: () => _editHeight(heightUnit),
              ),
              Divider(height: 1, color: p.glassBorder),
              SettingsRow(
                icon: Icons.cake_outlined,
                title: tr('Birth year'),
                valueText: birthYear != null ? '$birthYear' : tr('Not set'),
                onTap: () => _editBirthYear(birthYear),
              ),
              Divider(height: 1, color: p.glassBorder),
              if (isLargeText(context))
                Padding(
                  padding: const EdgeInsetsDirectional.symmetric(
                    horizontal: AppSpacing.lg,
                    vertical: AppSpacing.md,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        children: [
                          Icon(Icons.wc_rounded, size: 22, color: p.accentText),
                          const SizedBox(width: AppSpacing.md),
                          Expanded(
                            child: Text(
                              tr('Sex'),
                              style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 15.5),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: AppSpacing.sm),
                      GlassSegmented<NutritionSex>(
                        values: NutritionSex.values,
                        selected: sex,
                        labelOf: (s) => tr(s.label),
                        onChanged: _setSex,
                      ),
                    ],
                  ),
                )
              else
                SettingsRow(
                  icon: Icons.wc_rounded,
                  title: tr('Sex'),
                  trailing: SizedBox(
                    width: 164,
                    child: GlassSegmented<NutritionSex>(
                      values: NutritionSex.values,
                      selected: sex,
                      labelOf: (s) => tr(s.label),
                      onChanged: _setSex,
                    ),
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

class _HeightSheet extends StatefulWidget {
  const _HeightSheet({this.initialCm, required this.unit});

  final double? initialCm;
  final LengthUnit unit;

  @override
  State<_HeightSheet> createState() => _HeightSheetState();
}

class _HeightSheetState extends State<_HeightSheet> {
  final _form = GlobalKey<FormState>();
  final _controller = HeightController();

  @override
  void initState() {
    super.initState();
    _controller.fill(widget.initialCm);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  String? _error() {
    final (:cm, :error) = _controller.read(widget.unit);
    if (error != null) return error;
    if (cm == null) return tr('Enter a number');
    const min = NutritionCalculator.minHeightCm, max = NutritionCalculator.maxHeightCm;
    if (cm < min || cm > max) {
      return tr('From {0} to {1}', [
        HeightController.limit(min, widget.unit, up: true),
        HeightController.limit(max, widget.unit, up: false),
      ]);
    }
    return null;
  }

  void _submit() {
    if (!_form.currentState!.validate()) return;
    Navigator.of(context).pop(_controller.read(widget.unit).cm);
  }

  @override
  Widget build(BuildContext context) => SingleChildScrollView(
        child: Form(
          key: _form,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(tr('Height'), style: Theme.of(context).textTheme.titleLarge),
              const SizedBox(height: AppSpacing.md),
              HeightField(
                controller: _controller,
                unit: widget.unit,
                validator: _error,
              ),
              const SizedBox(height: AppSpacing.lg),
              PrimaryButton(label: tr('Save'), onPressed: _submit),
            ],
          ),
        ),
      );
}

class _BirthYearSheet extends StatefulWidget {
  const _BirthYearSheet({this.initialYear});

  final int? initialYear;

  @override
  State<_BirthYearSheet> createState() => _BirthYearSheetState();
}

class _BirthYearSheetState extends State<_BirthYearSheet> {
  final _form = GlobalKey<FormState>();
  late final TextEditingController _controller = TextEditingController(
    text: widget.initialYear == null ? '' : '${widget.initialYear}',
  );

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  String? _error(String? v) {
    final year = int.tryParse(v?.trim() ?? '');
    if (year == null) return tr('Enter a year, like 1995');
    final age = clock.now().year - year;
    if (age < NutritionCalculator.minAge) {
      return tr('Targets are for {0} and older', [NutritionCalculator.minAge]);
    }
    if (age > NutritionCalculator.maxAge) return tr('Enter a year, like 1995');
    return null;
  }

  void _submit() {
    if (!_form.currentState!.validate()) return;
    Navigator.of(context).pop(int.parse(_controller.text.trim()));
  }

  @override
  Widget build(BuildContext context) => Form(
        key: _form,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(tr('Birth year'), style: Theme.of(context).textTheme.titleLarge),
            const SizedBox(height: AppSpacing.md),
            TextFormField(
              controller: _controller,
              autofocus: true,
              keyboardType: TextInputType.number,
              inputFormatters: [FilteringTextInputFormatter.digitsOnly],
              maxLength: 4,
              textInputAction: TextInputAction.done,
              onFieldSubmitted: (_) => _submit(),
              decoration: InputDecoration(labelText: tr('Birth year'), counterText: ''),
              validator: _error,
            ),
            const SizedBox(height: AppSpacing.lg),
            PrimaryButton(label: tr('Save'), onPressed: _submit),
          ],
        ),
      );
}
