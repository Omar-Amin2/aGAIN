import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../cloud/cloud_bootstrap.dart';
import '../services/billing/billing_config.dart';
import '../services/cloud/auth_service.dart';
import '../state/account_controller.dart';
import '../state/pro_controller.dart';
import '../theme/app_palette.dart';
import '../theme/app_theme.dart';
import '../utils/validators.dart';
import '../widgets/barbell.dart';
import '../widgets/buttons.dart';
import '../widgets/cloud_consent_panel.dart';
import '../widgets/common.dart';
import '../widgets/glass.dart';
import '../widgets/google_mark.dart';

/// Back up & sync: the optional account (guest-first; the app never needs
/// one). Signed out it offers Google and email with the backup consent;
/// signed in it shows the account, the body-data choice, sign out and
/// account deletion.
///
/// Until the sync engine is wired in ([AccountController.backupUploads] is
/// false), nothing uploads, and every line here says so: no copy promises a
/// backup that doesn't run.
///
/// Open it with [AccountScreen.push]. It uses the app's [AccountController]
/// when one is provided above the navigator, or makes its own for the
/// route's lifetime otherwise.
class AccountScreen extends StatefulWidget {
  const AccountScreen({super.key, this.openUrl});

  static const routeName = '/account';

  /// Said wherever backup would otherwise be promised, until the sync engine
  /// is wired in ([AccountController.backupUploads]).
  static const notUploadingYet =
      "Your workouts live on this phone. Backup isn't switched on yet: you can sign in "
      'now, but nothing uploads until a later update.';

  /// Opens the store's subscription page; tests pass a fake.
  final Future<bool> Function(Uri url)? openUrl;

  /// The page route. Without a [controller], the route owns a Firebase one.
  static Route<void> route({
    AccountController? controller,
    Future<bool> Function(Uri url)? openUrl,
  }) => MaterialPageRoute<void>(
    settings: const RouteSettings(name: routeName),
    builder: (_) => controller != null
        ? ChangeNotifierProvider<AccountController>.value(
            value: controller,
            child: AccountScreen(openUrl: openUrl),
          )
        : ChangeNotifierProvider<AccountController>(
            create: (ctx) => AccountController.firebase(cloud: ctx.read<CloudBootstrap>()),
            child: AccountScreen(openUrl: openUrl),
          ),
  );

  static Future<void> push(
    BuildContext context, {
    AccountController? controller,
    Future<bool> Function(Uri url)? openUrl,
  }) => Navigator.of(
    context,
  ).push(route(controller: controller ?? _provided(context), openUrl: openUrl));

  static AccountController? _provided(BuildContext context) {
    try {
      return Provider.of<AccountController>(context, listen: false);
    } on ProviderNotFoundException {
      return null;
    }
  }

  @override
  State<AccountScreen> createState() => _AccountScreenState();
}

class _AccountScreenState extends State<AccountScreen> {
  @override
  void initState() {
    super.initState();
    context.read<AccountController>().start();
  }

  @override
  Widget build(BuildContext context) {
    final (status, user) = context.select<AccountController, (AccountStatus, AccountUser?)>(
      (a) => (a.status, a.user),
    );
    return GlassScaffold(
      body: AnimatedSwitcher(
        duration: const Duration(milliseconds: 250),
        child: switch (status) {
          AccountStatus.starting => const _Starting(key: ValueKey('starting')),
          AccountStatus.unavailable => const _Unavailable(key: ValueKey('unavailable')),
          AccountStatus.signedOut => const _SignedOutView(key: ValueKey('signedOut')),
          AccountStatus.needsReauth => const _SignedOutView(
            key: ValueKey('needsReauth'),
            reauth: true,
          ),
          AccountStatus.signedIn => _SignedInView(key: const ValueKey('signedIn'), user: user!),
        },
      ),
    );
  }
}

void _snack(ScaffoldMessengerState messenger, String message) => messenger
  ..hideCurrentSnackBar()
  ..showSnackBar(SnackBar(content: Text(message)));

// ---- starting / unavailable ---------------------------------------------------

class _Starting extends StatelessWidget {
  const _Starting({super.key});

  @override
  Widget build(BuildContext context) => const Column(
    children: [
      ScreenHeader(title: 'Back up & sync', showBack: true),
      Expanded(child: Center(child: CircularProgressIndicator.adaptive())),
    ],
  );
}

class _Unavailable extends StatelessWidget {
  const _Unavailable({super.key});

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    return ListView(
      padding: const EdgeInsets.only(bottom: AppSpacing.xxl),
      children: [
        const ScreenHeader(title: 'Back up & sync', showBack: true),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg),
          child: GlassPanel(
            padding: const EdgeInsets.fromLTRB(24, 32, 24, 24),
            child: Column(
              children: [
                const PlateGlyph(color: PlateColors.steel, icon: Icons.cloud_off_rounded),
                const SizedBox(height: AppSpacing.lg),
                Text(
                  "Backup isn't available right now",
                  style: t.titleLarge,
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: AppSpacing.sm),
                Text(
                  'Your workouts are safe on this phone, and everything works offline. '
                  'Try again later.',
                  style: t.bodyMedium,
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: AppSpacing.xl),
                GlassButton(
                  label: 'Try again',
                  icon: Icons.refresh_rounded,
                  onPressed: () => context.read<AccountController>().retry(),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

// ---- signed out ---------------------------------------------------------------------

enum _EmailMode { create, signIn }

/// Which action the current error belongs to, so it shows next to it.
enum _ErrorSpot { google, email }

class _SignedOutView extends StatefulWidget {
  const _SignedOutView({super.key, this.reauth = false});

  /// The sign-in ended by itself ([AccountStatus.needsReauth]): ask to sign
  /// in again to resume backup.
  final bool reauth;

  @override
  State<_SignedOutView> createState() => _SignedOutViewState();
}

class _SignedOutViewState extends State<_SignedOutView> {
  final _form = GlobalKey<FormState>();
  final _consentKey = GlobalKey();
  final _name = TextEditingController();
  final _email = TextEditingController();
  final _password = TextEditingController();
  final _passwordFocus = FocusNode();

  var _mode = _EmailMode.create;
  var _obscure = true;
  var _errorSpot = _ErrorSpot.email;
  late bool _agreed;
  late bool _bodyData;
  var _consentError = false;

  /// The controller's consent when [_agreed] last followed it.
  late bool _hadConsent;

  @override
  void initState() {
    super.initState();
    _followConsent(context.read<AccountController>());
  }

  /// The tick shows the consent on file. When that changes under the form
  /// (withdrawn with a deleted account, given again elsewhere), the tick
  /// follows it; a tick the user made since stays theirs.
  void _followConsent(AccountController account) {
    _hadConsent = account.hasConsent;
    _agreed = _hadConsent;
    _bodyData = _hadConsent && (account.consent?.includesBodyData ?? false);
  }

  @override
  void dispose() {
    _name.dispose();
    _email.dispose();
    _password.dispose();
    _passwordFocus.dispose();
    super.dispose();
  }

  bool get _creating => _mode == _EmailMode.create;

  /// Records the agreement, or points at the box if it isn't ticked.
  Future<bool> _consentGiven() async {
    if (!_agreed) {
      setState(() => _consentError = true);
      final target = _consentKey.currentContext;
      if (target != null) {
        await Scrollable.ensureVisible(
          target,
          duration: const Duration(milliseconds: 300),
          alignment: 0.1,
        );
      }
      return false;
    }
    await context.read<AccountController>().recordConsent(bodyData: _bodyData);
    return true;
  }

  Future<void> _google() async {
    FocusScope.of(context).unfocus();
    final account = context.read<AccountController>();
    final messenger = ScaffoldMessenger.of(context);
    setState(() => _errorSpot = _ErrorSpot.google);
    if (!await _consentGiven()) return;
    final ok = await account.signInWithGoogle();
    if (ok) {
      _snack(messenger, 'Signed in as ${account.user?.email ?? account.user?.label}.');
      return;
    }
    if (!mounted) return;
    if (account.errorCode == AuthErrorCode.accountExistsWithDifferentCredential) {
      // Sign in with the password once; Google is linked to it afterwards.
      setState(() {
        _mode = _EmailMode.signIn;
        _email.text = account.linkEmail ?? _email.text;
        _password.clear();
        _errorSpot = _ErrorSpot.email;
      });
      _passwordFocus.requestFocus();
    }
  }

  Future<void> _submit() async {
    FocusScope.of(context).unfocus();
    final account = context.read<AccountController>();
    final messenger = ScaffoldMessenger.of(context);
    setState(() => _errorSpot = _ErrorSpot.email);
    account.clearError();
    final valid = _form.currentState!.validate();
    if (!valid) {
      if (!_agreed) setState(() => _consentError = true);
      return;
    }
    if (!await _consentGiven()) return;
    final ok = _creating
        ? await account.createAccount(
            email: _email.text,
            password: _password.text,
            name: _name.text,
          )
        : await account.signInWithEmail(email: _email.text, password: _password.text);
    if (!ok) return;
    TextInput.finishAutofillContext();
    _snack(
      messenger,
      _creating
          ? 'Account created. Check ${account.user?.email} for a link to verify it.'
          : 'Signed in as ${account.user?.email}.',
    );
  }

  Future<void> _forgotPassword() async {
    final account = context.read<AccountController>();
    final messenger = ScaffoldMessenger.of(context);
    setState(() => _errorSpot = _ErrorSpot.email);
    final email = await showDialog<String>(
      context: context,
      builder: (_) => _ResetPasswordDialog(initialEmail: _email.text.trim()),
    );
    if (email == null) return;
    if (await account.sendPasswordReset(email)) {
      _snack(messenger, 'If $email has an account, a reset link is on its way.');
    }
  }

  void _setMode(_EmailMode mode) {
    context.read<AccountController>().clearError();
    setState(() => _mode = mode);
  }

  Future<void> _useWithoutAccount() async {
    final account = context.read<AccountController>();
    final messenger = ScaffoldMessenger.of(context);
    final ok = await confirmDialog(
      context,
      title: 'Use without an account?',
      message: 'Backup stays off on this phone until you sign in again. Your workouts stay here.',
      confirmLabel: 'Use without account',
      destructive: false,
    );
    if (!ok) return;
    await account.forgetAccount();
    _snack(messenger, 'Backup is off. Your workouts are still on this phone.');
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final account = context.watch<AccountController>();
    if (account.hasConsent != _hadConsent) _followConsent(account);
    final busy = account.isBusy;
    final error = account.error;
    return ListView(
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      padding: const EdgeInsets.only(bottom: AppSpacing.xxl),
      children: [
        const ScreenHeader(title: 'Back up & sync', showBack: true),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (widget.reauth)
                _ReauthBanner(
                  uploads: account.backupUploads,
                  onUseWithoutAccount: busy ? null : _useWithoutAccount,
                )
              else
                _Intro(uploads: account.backupUploads),
              const SectionLabel('Your data'),
              KeyedSubtree(
                key: _consentKey,
                child: CloudConsentPanel(
                  agreed: _agreed,
                  onAgreedChanged: busy
                      ? null
                      : (v) => setState(() {
                          _agreed = v;
                          if (v) _consentError = false;
                          if (!v) _bodyData = false;
                        }),
                  bodyData: _bodyData,
                  onBodyDataChanged: busy || !_agreed ? null : (v) => setState(() => _bodyData = v),
                  errorText: _consentError && !_agreed
                      ? AccountController.consentRequiredMessage
                      : null,
                ),
              ),
              const SizedBox(height: AppSpacing.xl),
              _GoogleButton(
                loading: account.busy == AccountTask.google,
                onPressed: busy ? null : _google,
              ),
              if (error != null && _errorSpot == _ErrorSpot.google) _ErrorText(error),
              const _OrDivider(),
              GlassSegmented<_EmailMode>(
                values: _EmailMode.values,
                selected: _mode,
                labelOf: (m) => m == _EmailMode.create ? 'Create account' : 'Sign in',
                onChanged: busy ? (_) {} : _setMode,
              ),
              const SizedBox(height: AppSpacing.md),
              GlassPanel(
                child: Form(
                  key: _form,
                  child: AutofillGroup(
                    child: Column(
                      children: [
                        if (_creating) ...[
                          TextFormField(
                            controller: _name,
                            enabled: !busy,
                            textCapitalization: TextCapitalization.words,
                            textInputAction: TextInputAction.next,
                            autofillHints: const [AutofillHints.name],
                            inputFormatters: [LengthLimitingTextInputFormatter(100)],
                            decoration: const InputDecoration(
                              labelText: 'Name (optional)',
                              prefixIcon: Icon(Icons.person_outline_rounded),
                            ),
                          ),
                          const SizedBox(height: AppSpacing.md),
                        ],
                        TextFormField(
                          controller: _email,
                          enabled: !busy,
                          keyboardType: TextInputType.emailAddress,
                          textInputAction: TextInputAction.next,
                          autocorrect: false,
                          autofillHints: const [AutofillHints.email],
                          decoration: const InputDecoration(
                            labelText: 'Email',
                            prefixIcon: Icon(Icons.mail_outline_rounded),
                          ),
                          validator: Validators.email,
                        ),
                        const SizedBox(height: AppSpacing.md),
                        TextFormField(
                          controller: _password,
                          focusNode: _passwordFocus,
                          enabled: !busy,
                          obscureText: _obscure,
                          autocorrect: false,
                          enableSuggestions: false,
                          textInputAction: TextInputAction.done,
                          autofillHints: [
                            _creating ? AutofillHints.newPassword : AutofillHints.password,
                          ],
                          onFieldSubmitted: (_) => _submit(),
                          decoration: InputDecoration(
                            labelText: 'Password',
                            helperText: _creating
                                ? 'At least ${AccountController.minPasswordLength} characters'
                                : null,
                            prefixIcon: const Icon(Icons.lock_outline_rounded),
                            suffixIcon: IconButton(
                              tooltip: _obscure ? 'Show password' : 'Hide password',
                              icon: Icon(
                                _obscure
                                    ? Icons.visibility_outlined
                                    : Icons.visibility_off_outlined,
                              ),
                              onPressed: () => setState(() => _obscure = !_obscure),
                            ),
                          ),
                          validator: _creating ? _newPassword : _existingPassword,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              if (error != null && _errorSpot == _ErrorSpot.email) _ErrorText(error),
              const SizedBox(height: AppSpacing.lg),
              PrimaryButton(
                label: _creating ? 'Create account' : 'Sign in',
                loading:
                    account.busy == AccountTask.emailSignIn ||
                    account.busy == AccountTask.emailSignUp,
                onPressed: busy ? null : _submit,
              ),
              if (!_creating) ...[
                const SizedBox(height: AppSpacing.sm),
                Center(
                  child: TextButton(
                    onPressed: busy ? null : _forgotPassword,
                    child: const Text('Forgot password?'),
                  ),
                ),
              ],
              const SizedBox(height: AppSpacing.md),
              Text(
                'No account? No problem: everything keeps working on this phone.',
                textAlign: TextAlign.center,
                style: TextStyle(color: p.textSecondary, fontSize: 13),
              ),
            ],
          ),
        ),
      ],
    );
  }

  static String? _existingPassword(String? v) =>
      (v == null || v.isEmpty) ? 'Password is required' : null;

  static String? _newPassword(String? v) {
    if (v == null || v.isEmpty) return 'Password is required';
    const min = AccountController.minPasswordLength;
    return v.length < min ? 'At least $min characters' : null;
  }
}

/// "Sign in again to resume backup" (money.md §3.3): the sign-in ended
/// without the user signing out. Nothing is lost; backup waits.
class _ReauthBanner extends StatelessWidget {
  const _ReauthBanner({required this.uploads, required this.onUseWithoutAccount});

  /// Backup runs on this phone ([AccountController.backupUploads]).
  final bool uploads;
  final VoidCallback? onUseWithoutAccount;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Semantics(
      liveRegion: true,
      child: GlassPanel(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                const PlateGlyph(color: PlateColors.steel, size: 52, icon: Icons.cloud_off_rounded),
                const SizedBox(width: AppSpacing.lg),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        uploads ? 'Sign in again to resume backup' : 'Sign in again',
                        style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        uploads
                            ? 'Your sign-in ended, so backup is paused. Your workouts are safe '
                                  'on this phone and will back up once you sign in.'
                            : 'Your sign-in ended. Your workouts are safe on this phone.',
                        style: TextStyle(color: p.textSecondary, height: 1.35),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            Align(
              alignment: Alignment.centerRight,
              child: TextButton(
                onPressed: onUseWithoutAccount,
                style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
                child: const Text('Use without an account'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Intro extends StatelessWidget {
  const _Intro({required this.uploads});

  /// Backup runs on this phone ([AccountController.backupUploads]).
  final bool uploads;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return GlassPanel(
      child: Row(
        children: [
          const PlateGlyph(color: PlateColors.blue, size: 52, icon: Icons.cloud_upload_rounded),
          const SizedBox(width: AppSpacing.lg),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Free, and optional',
                  style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 2),
                Text(
                  uploads
                      ? 'Your workouts already live on this phone. An account adds a free '
                            'backup and keeps your phones in sync.'
                      : AccountScreen.notUploadingYet,
                  style: TextStyle(color: p.textSecondary, height: 1.35),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _GoogleButton extends StatelessWidget {
  const _GoogleButton({required this.loading, required this.onPressed});
  final bool loading;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Semantics(
      button: true,
      enabled: onPressed != null,
      child: Opacity(
        opacity: onPressed == null && !loading ? 0.5 : 1,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 52),
          child: GlassPanel(
            radius: AppRadii.md,
            strong: true,
            shadow: false,
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
            onTap: onPressed,
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                if (loading)
                  SizedBox.square(
                    dimension: 20,
                    child: CircularProgressIndicator.adaptive(
                      strokeWidth: 2.4,
                      valueColor: AlwaysStoppedAnimation(p.textPrimary),
                    ),
                  )
                else
                  const GoogleMark(size: 20),
                const SizedBox(width: 12),
                Flexible(
                  child: Text(
                    'Continue with Google',
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: p.textPrimary,
                      fontWeight: FontWeight.w600,
                      fontSize: 16,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _OrDivider extends StatelessWidget {
  const _OrDivider();

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: AppSpacing.lg),
      child: Row(
        children: [
          Expanded(child: Divider(color: p.glassBorder)),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md),
            child: Text('or use email', style: TextStyle(color: p.textSecondary, fontSize: 13)),
          ),
          Expanded(child: Divider(color: p.glassBorder)),
        ],
      ),
    );
  }
}

class _ErrorText extends StatelessWidget {
  const _ErrorText(this.message);
  final String message;

  @override
  Widget build(BuildContext context) => Semantics(
    liveRegion: true,
    child: Padding(
      padding: const EdgeInsets.only(top: AppSpacing.md),
      child: Text(
        message,
        textAlign: TextAlign.center,
        style: TextStyle(color: context.palette.dangerText, height: 1.3),
      ),
    ),
  );
}

/// "Forgot password?": an AlertDialog with a Form, returning the email.
class _ResetPasswordDialog extends StatefulWidget {
  const _ResetPasswordDialog({required this.initialEmail});
  final String initialEmail;

  @override
  State<_ResetPasswordDialog> createState() => _ResetPasswordDialogState();
}

class _ResetPasswordDialogState extends State<_ResetPasswordDialog> {
  final _form = GlobalKey<FormState>();
  late final _email = TextEditingController(text: widget.initialEmail);

  @override
  void dispose() {
    _email.dispose();
    super.dispose();
  }

  void _send() {
    if (_form.currentState!.validate()) Navigator.pop(context, _email.text.trim());
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return AlertDialog(
      title: const Text('Reset password'),
      content: Form(
        key: _form,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              "We'll email you a link to choose a new password.",
              style: TextStyle(color: p.textSecondary),
            ),
            const SizedBox(height: AppSpacing.md),
            TextFormField(
              controller: _email,
              autofocus: widget.initialEmail.isEmpty,
              keyboardType: TextInputType.emailAddress,
              autocorrect: false,
              autofillHints: const [AutofillHints.email],
              textInputAction: TextInputAction.send,
              onFieldSubmitted: (_) => _send(),
              decoration: const InputDecoration(labelText: 'Email'),
              validator: Validators.email,
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text('Cancel', style: TextStyle(color: p.textSecondary)),
        ),
        TextButton(onPressed: _send, child: const Text('Send link')),
      ],
    );
  }
}

// ---- signed in -------------------------------------------------------------------------

class _SignedInView extends StatelessWidget {
  const _SignedInView({super.key, required this.user});

  /// The user when this view was built. After sign-out or deletion it keeps
  /// showing them while the switcher fades it out.
  final AccountUser user;

  Future<void> _signOut(BuildContext context) async {
    final account = context.read<AccountController>();
    final messenger = ScaffoldMessenger.of(context);
    final ok = await confirmDialog(
      context,
      title: 'Sign out?',
      message: account.backupUploads
          ? 'Your workouts stay on this phone. Backup pauses until you sign in again.'
          : 'Your workouts stay on this phone.',
      confirmLabel: 'Sign out',
      destructive: false,
    );
    if (!ok) return;
    if (await account.signOut()) {
      _snack(messenger, 'Signed out. Your workouts are still on this phone.');
    }
  }

  /// Typed confirmation, then deletion, re-authenticating when Firebase asks.
  Future<void> _delete(BuildContext context) async {
    final account = context.read<AccountController>();
    final messenger = ScaffoldMessenger.of(context);
    account.clearError();
    final choice = await showGlassSheet<_DeleteChoice>(
      context,
      builder: (_) => _DeleteAccountSheet(
        onManageSubscription: () => _openManage(context),
        canEraseLocal: account.canEraseLocalData,
      ),
    );
    if (choice == null || !context.mounted) return;
    // At most two re-authentications; Firebase never asks more than once.
    for (var attempt = 0; attempt < 3; attempt++) {
      final result = await account.deleteAccount(eraseLocalData: choice.eraseLocal);
      if (result == DeleteResult.deleted) {
        _snack(
          messenger,
          account.error ??
              (choice.eraseLocal
                  ? 'Account deleted, and the workouts on this phone were removed.'
                  : 'Account deleted. Your workouts are still on this phone.'),
        );
        return;
      }
      if (result == DeleteResult.failed || !context.mounted) return;
      if (!await _reauthenticate(context, account)) return;
    }
  }

  /// The store's subscription page (money.md §3.3 step 5): deleting the
  /// account doesn't cancel a store subscription.
  Future<void> _openManage(BuildContext context) async {
    final messenger = ScaffoldMessenger.of(context);
    final platform = Theme.of(context).platform;
    final ios = platform == TargetPlatform.iOS;
    final open =
        context.findAncestorWidgetOfExactType<AccountScreen>()?.openUrl ??
        (u) => launchUrl(u, mode: LaunchMode.externalApplication);
    ProController? pro;
    try {
      pro = Provider.of<ProController>(context, listen: false);
    } on ProviderNotFoundException {
      pro = null;
    }
    final url =
        await pro?.managementUrl() ??
        BillingConfig.fallbackManagementUrl(
          platform,
          packageName: BillingConfig.androidPackageName,
        );
    var ok = false;
    try {
      ok = await open(url);
    } catch (_) {
      ok = false;
    }
    if (!ok) {
      _snack(
        messenger,
        'Open ${ios ? 'the App Store' : 'Google Play'} to manage your subscription.',
      );
    }
  }

  /// Withdraws the backup consent: sync stops and the cloud copy is erased;
  /// the sign-in and the phone's workouts stay (money.md §3.9).
  Future<void> _withdraw(BuildContext context) async {
    final account = context.read<AccountController>();
    final messenger = ScaffoldMessenger.of(context);
    final uploads = account.backupUploads;
    final ok = await confirmDialog(
      context,
      title: uploads ? 'Turn off backup?' : 'Withdraw your agreement?',
      message: uploads
          ? 'Your cloud backup is erased and this phone stops syncing. Your workouts stay on '
                'this phone, and you stay signed in.'
          : 'Nothing will upload from this phone, and anything kept for this account in the '
                'cloud is erased. Your workouts stay on this phone, and you stay signed in.',
      confirmLabel: uploads ? 'Turn off and erase' : 'Withdraw',
    );
    if (!ok) return;
    if (await account.withdrawConsent()) {
      _snack(
        messenger,
        uploads
            ? 'Backup is off and the cloud copy is erased.'
            : 'Agreement withdrawn. Nothing is kept in the cloud.',
      );
    }
  }

  Future<void> _finishErase(BuildContext context) async {
    final account = context.read<AccountController>();
    final messenger = ScaffoldMessenger.of(context);
    if (await account.finishCloudErase()) _snack(messenger, 'The cloud copy is erased.');
  }

  Future<void> _keepAccount(BuildContext context) async {
    final account = context.read<AccountController>();
    final messenger = ScaffoldMessenger.of(context);
    await account.keepAccount();
    _snack(
      messenger,
      account.backupUploads
          ? 'Your account stays. This phone will back up again.'
          : 'Your account stays.',
    );
  }

  Future<bool> _reauthenticate(BuildContext context, AccountController account) async {
    switch (account.reauthMethod) {
      case ReauthMethod.password:
        final password = await showDialog<String>(
          context: context,
          builder: (_) => _ConfirmPasswordDialog(email: account.user?.email ?? ''),
        );
        if (password == null) return false;
        return account.reauthenticateWithPassword(password);
      case ReauthMethod.google:
        final ok = await confirmDialog(
          context,
          title: "Confirm it's you",
          message: 'Sign in with Google again to delete your account.',
          confirmLabel: 'Continue',
          destructive: false,
        );
        if (!ok) return false;
        return account.reauthenticateWithGoogle();
    }
  }

  Future<void> _resendVerification(BuildContext context) async {
    final account = context.read<AccountController>();
    final messenger = ScaffoldMessenger.of(context);
    if (await account.resendVerification()) {
      _snack(messenger, 'Verification email sent to ${account.user?.email}.');
    }
  }

  Future<void> _checkVerified(BuildContext context) async {
    final account = context.read<AccountController>();
    final messenger = ScaffoldMessenger.of(context);
    if (!await account.refreshUser()) return;
    if (account.user?.emailVerified ?? false) {
      _snack(messenger, 'Email verified.');
    } else {
      _snack(messenger, 'Not verified yet. Open the link in the email first.');
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final account = context.watch<AccountController>();
    final user = account.user ?? this.user;
    final busy = account.isBusy;
    final deleting = account.busy == AccountTask.delete;
    final withdrawing = account.busy == AccountTask.withdraw;
    final email = user.email;
    final provider = user.usesGoogle && !user.usesPassword
        ? 'Signed in with Google'
        : user.usesGoogle
        ? 'Signed in with email and Google'
        : 'Signed in with email';
    return ListView(
      padding: const EdgeInsets.only(bottom: AppSpacing.xxl),
      children: [
        const ScreenHeader(title: 'Account', showBack: true),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (account.deletePending) ...[
                _DeletePendingPanel(
                  onFinish: busy ? null : () => _delete(context),
                  onKeep: busy ? null : () => _keepAccount(context),
                ),
                const SizedBox(height: AppSpacing.md),
              ],
              GlassPanel(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        UserAvatar(name: user.label, size: 52),
                        const SizedBox(width: AppSpacing.md),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                user.label,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
                              ),
                              if (email != null && email != user.label)
                                Text(
                                  email,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(color: p.textSecondary, fontSize: 13),
                                ),
                              Text(
                                provider,
                                style: TextStyle(color: p.textSecondary, fontSize: 13),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                    if (user.usesPassword && !user.emailVerified) ...[
                      const SizedBox(height: AppSpacing.md),
                      Divider(color: p.glassBorder),
                      const SizedBox(height: AppSpacing.sm),
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Icon(Icons.mark_email_unread_outlined, color: p.accent, size: 20),
                          const SizedBox(width: AppSpacing.md),
                          Expanded(
                            child: Text(
                              account.backupUploads
                                  ? 'Verify your email with the link we sent. Backup works '
                                        'while you wait.'
                                  : 'Verify your email with the link we sent.',
                              style: TextStyle(color: p.textPrimary, height: 1.35),
                            ),
                          ),
                        ],
                      ),
                      Wrap(
                        alignment: WrapAlignment.end,
                        children: [
                          TextButton(
                            onPressed: busy ? null : () => _resendVerification(context),
                            child: const Text('Resend email'),
                          ),
                          TextButton(
                            onPressed: busy ? null : () => _checkVerified(context),
                            child: const Text("I've verified"),
                          ),
                        ],
                      ),
                    ],
                  ],
                ),
              ),
              const SectionLabel('Backup'),
              if (!account.backupUploads) ...[
                const _NotUploadingYet(),
                const SizedBox(height: AppSpacing.md),
              ],
              CloudConsentPanel(
                // A newer consent text asks again, even when signed in.
                agreed: account.hasConsent ? null : false,
                onAgreedChanged: busy
                    ? null
                    : (v) {
                        if (v) account.recordConsent(bodyData: false);
                      },
                bodyData: account.consent?.includesBodyData ?? false,
                onBodyDataChanged: busy || !account.hasConsent ? null : account.setBodyDataConsent,
              ),
              if (account.cloudErasePending && !withdrawing)
                _PendingErase(onErase: busy ? null : () => _finishErase(context)),
              if (account.error != null) _ErrorText(account.error!),
              if (withdrawing)
                _Erasing(count: account.erasedDocuments)
              else if (account.hasConsent)
                Center(
                  child: TextButton(
                    onPressed: busy ? null : () => _withdraw(context),
                    style: TextButton.styleFrom(
                      foregroundColor: p.dangerText,
                      minimumSize: const Size(48, 48),
                    ),
                    child: Text(
                      account.backupUploads
                          ? 'Turn off backup and erase the cloud copy'
                          : 'Withdraw my agreement to back up',
                      textAlign: TextAlign.center,
                    ),
                  ),
                ),
              const SizedBox(height: AppSpacing.xl),
              GlassButton(
                label: 'Sign out',
                icon: Icons.logout_rounded,
                expand: true,
                onPressed: busy ? null : () => _signOut(context),
              ),
              const SizedBox(height: AppSpacing.sm),
              Center(
                child: deleting
                    ? _Erasing(count: account.erasedDocuments)
                    : TextButton(
                        onPressed: busy ? null : () => _delete(context),
                        style: TextButton.styleFrom(
                          foregroundColor: p.dangerText,
                          minimumSize: const Size(48, 48),
                        ),
                        child: const Text(
                          'Delete account',
                          style: TextStyle(fontWeight: FontWeight.w600),
                        ),
                      ),
              ),
              Text(
                'Deleting erases your account and its cloud backup. Workouts on this '
                'phone are kept.',
                textAlign: TextAlign.center,
                style: TextStyle(color: p.textSecondary, fontSize: 13),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// The signed-in view's honest status line until the sync engine is wired
/// in: the sign-in and the agreement are kept, but nothing uploads yet.
class _NotUploadingYet extends StatelessWidget {
  const _NotUploadingYet();

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Semantics(
      container: true,
      child: GlassPanel(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(Icons.cloud_off_rounded, color: p.textSecondary, size: 20),
            const SizedBox(width: AppSpacing.md),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    "Backup isn't switched on yet",
                    style: TextStyle(fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    'Your workouts are only on this phone for now. Nothing uploads until a '
                    'later update switches backup on; your choice below is kept for then.',
                    style: TextStyle(color: p.textSecondary, height: 1.35),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// "Erasing your cloud backup…", with the running count.
class _Erasing extends StatelessWidget {
  const _Erasing({required this.count});
  final int count;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: AppSpacing.md),
    child: Semantics(
      liveRegion: true,
      child: Column(
        children: [
          const CircularProgressIndicator.adaptive(),
          const SizedBox(height: AppSpacing.sm),
          Text(
            count == 0
                ? 'Erasing your cloud backup…'
                : 'Erasing your cloud backup… ${NumberFormat.decimalPattern().format(count)} items',
            textAlign: TextAlign.center,
            style: TextStyle(color: context.palette.textSecondary),
          ),
        ],
      ),
    ),
  );
}

/// Backup is off, but the erase of the cloud copy didn't finish.
class _PendingErase extends StatelessWidget {
  const _PendingErase({required this.onErase});
  final VoidCallback? onErase;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Padding(
      padding: const EdgeInsets.only(top: AppSpacing.md),
      child: GlassPanel(
        child: Row(
          children: [
            Icon(Icons.cloud_queue_rounded, color: p.textSecondary, size: 20),
            const SizedBox(width: AppSpacing.md),
            Expanded(
              child: Text(
                "Backup is off, but the cloud copy isn't erased yet.",
                style: TextStyle(color: p.textPrimary, height: 1.35),
              ),
            ),
            TextButton(
              onPressed: onErase,
              style: TextButton.styleFrom(
                foregroundColor: p.dangerText,
                minimumSize: const Size(48, 48),
              ),
              child: const Text('Erase now'),
            ),
          ],
        ),
      ),
    );
  }
}

/// The cloud copy was erased for deletion, but the account still exists.
class _DeletePendingPanel extends StatelessWidget {
  const _DeletePendingPanel({required this.onFinish, required this.onKeep});
  final VoidCallback? onFinish;
  final VoidCallback? onKeep;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Semantics(
      liveRegion: true,
      child: GlassPanel(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(Icons.warning_amber_rounded, color: p.dangerText, size: 22),
                const SizedBox(width: AppSpacing.md),
                Expanded(
                  child: Text(
                    'Your cloud backup was erased, but your account still exists. Finish '
                    'deleting it, or keep it and back up this phone again.',
                    style: TextStyle(color: p.textPrimary, height: 1.35),
                  ),
                ),
              ],
            ),
            const SizedBox(height: AppSpacing.md),
            Wrap(
              alignment: WrapAlignment.end,
              spacing: AppSpacing.sm,
              runSpacing: AppSpacing.sm,
              children: [
                TextButton(
                  onPressed: onKeep,
                  style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
                  child: const Text('Keep my account'),
                ),
                TextButton(
                  onPressed: onFinish,
                  style: TextButton.styleFrom(
                    foregroundColor: p.dangerText,
                    minimumSize: const Size(48, 48),
                  ),
                  child: const Text(
                    'Finish deleting',
                    style: TextStyle(fontWeight: FontWeight.w600),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// What the user chose in [_DeleteAccountSheet].
class _DeleteChoice {
  const _DeleteChoice({required this.eraseLocal});

  /// "Also erase workouts from this phone" (money.md §3.3 step 4).
  final bool eraseLocal;
}

/// What deletion does, and a typed confirmation before it can start.
class _DeleteAccountSheet extends StatefulWidget {
  const _DeleteAccountSheet({required this.onManageSubscription, required this.canEraseLocal});

  static const word = 'DELETE';

  final VoidCallback onManageSubscription;

  /// Offer "Also erase workouts from this phone" (only once sync is wired;
  /// see [AccountController.canEraseLocalData]).
  final bool canEraseLocal;

  @override
  State<_DeleteAccountSheet> createState() => _DeleteAccountSheetState();
}

class _DeleteAccountSheetState extends State<_DeleteAccountSheet> {
  final _typed = TextEditingController();
  var _eraseLocal = false;

  bool get _matches => _typed.text.trim().toUpperCase() == _DeleteAccountSheet.word;

  @override
  void dispose() {
    _typed.dispose();
    super.dispose();
  }

  void _confirm() {
    if (_matches) Navigator.pop(context, _DeleteChoice(eraseLocal: _eraseLocal));
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final t = Theme.of(context).textTheme;
    Widget point(IconData icon, String text) => Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.md),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 20, color: p.textSecondary),
          const SizedBox(width: AppSpacing.md),
          Expanded(child: Text(text, style: const TextStyle(height: 1.35))),
        ],
      ),
    );
    return SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('Delete account?', style: t.titleLarge),
          const SizedBox(height: AppSpacing.lg),
          point(
            Icons.cloud_off_rounded,
            "Your account and its cloud backup are erased for good. This can't be undone.",
          ),
          point(
            Icons.phone_android_rounded,
            _eraseLocal
                ? 'Workouts on this phone are removed too, once the account is gone.'
                : 'Workouts on this phone stay, and the app keeps working offline.',
          ),
          point(
            Icons.receipt_long_outlined,
            "Deleting doesn't cancel a subscription bought in Google Play or the App "
            'Store. Cancel it there.',
          ),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              onPressed: widget.onManageSubscription,
              style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
              icon: const Icon(Icons.open_in_new_rounded, size: 18),
              label: const Text('Manage subscription'),
            ),
          ),
          if (widget.canEraseLocal)
            Material(
              type: MaterialType.transparency,
              child: SwitchListTile.adaptive(
                contentPadding: EdgeInsets.zero,
                activeTrackColor: p.danger,
                value: _eraseLocal,
                onChanged: (v) => setState(() => _eraseLocal = v),
                title: const Text('Also erase workouts from this phone'),
                subtitle: Text(
                  'Off: they stay here and keep working offline.',
                  style: TextStyle(color: p.textSecondary, fontSize: 13),
                ),
              ),
            ),
          const SizedBox(height: AppSpacing.sm),
          TextField(
            controller: _typed,
            autocorrect: false,
            enableSuggestions: false,
            textCapitalization: TextCapitalization.characters,
            textInputAction: TextInputAction.done,
            onChanged: (_) => setState(() {}),
            onSubmitted: (_) => _confirm(),
            decoration: const InputDecoration(
              labelText: 'Type ${_DeleteAccountSheet.word} to confirm',
            ),
          ),
          const SizedBox(height: AppSpacing.lg),
          GlassButton(
            label: 'Delete account',
            icon: Icons.delete_forever_rounded,
            color: p.dangerText,
            expand: true,
            onPressed: _matches ? _confirm : null,
          ),
          const SizedBox(height: AppSpacing.sm),
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text('Cancel', style: TextStyle(color: p.textSecondary)),
          ),
        ],
      ),
    );
  }
}

/// Re-authentication for deletion: the account's password.
class _ConfirmPasswordDialog extends StatefulWidget {
  const _ConfirmPasswordDialog({required this.email});
  final String email;

  @override
  State<_ConfirmPasswordDialog> createState() => _ConfirmPasswordDialogState();
}

class _ConfirmPasswordDialogState extends State<_ConfirmPasswordDialog> {
  final _form = GlobalKey<FormState>();
  final _password = TextEditingController();
  var _obscure = true;

  @override
  void dispose() {
    _password.dispose();
    super.dispose();
  }

  void _confirm() {
    if (_form.currentState!.validate()) Navigator.pop(context, _password.text);
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return AlertDialog(
      title: const Text("Confirm it's you"),
      content: Form(
        key: _form,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'Enter the password for ${widget.email} to delete the account.',
              style: TextStyle(color: p.textSecondary),
            ),
            const SizedBox(height: AppSpacing.md),
            TextFormField(
              controller: _password,
              autofocus: true,
              obscureText: _obscure,
              autocorrect: false,
              enableSuggestions: false,
              autofillHints: const [AutofillHints.password],
              textInputAction: TextInputAction.done,
              onFieldSubmitted: (_) => _confirm(),
              decoration: InputDecoration(
                labelText: 'Password',
                suffixIcon: IconButton(
                  tooltip: _obscure ? 'Show password' : 'Hide password',
                  icon: Icon(_obscure ? Icons.visibility_outlined : Icons.visibility_off_outlined),
                  onPressed: () => setState(() => _obscure = !_obscure),
                ),
              ),
              validator: (v) => (v == null || v.isEmpty) ? 'Password is required' : null,
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text('Cancel', style: TextStyle(color: p.textSecondary)),
        ),
        TextButton(onPressed: _confirm, child: const Text('Confirm')),
      ],
    );
  }
}
