import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../cloud/cloud_bootstrap.dart';
import '../config/legal_links.dart';
import '../config/pricing.dart';
import '../services/billing/billing_config.dart';
import '../services/billing/entitlements.dart';
import '../services/cloud/auth_service.dart';
import '../state/account_controller.dart';
import '../state/live_workout.dart';
import '../state/pro_controller.dart';
import '../state/sync_controller.dart';
import '../theme/app_palette.dart';
import '../theme/app_theme.dart';
import '../utils/validators.dart';
import '../widgets/barbell.dart';
import '../widgets/buttons.dart';
import '../widgets/cloud_consent_panel.dart';
import '../widgets/common.dart';
import '../widgets/glass.dart';
import '../widgets/google_mark.dart';
import '../widgets/legal_link.dart';
import '../widgets/photo_backup_tile.dart';
import '../widgets/sync_widgets.dart';
import '../l10n/l10n.dart';
import '../app_routes.dart';
import '../state/profile_controller.dart';
import '../widgets/profile_avatar.dart';
import 'backup_screen.dart' show openBackupScreen;
import 'settings_screen.dart';

/// The account's name everywhere it is offered: Settings' row and this
/// screen's title, which stays the same signed in or out (it used to turn
/// into "Account" the moment a sign-in went through).
const kCloudBackupLabel = 'Back up & sync';

/// Back up & sync: the optional account (guest-first; the app never needs
/// one). Signed out it offers Google and email with the backup consent;
/// signed in it shows the account, where backup stands (`SyncStatusPanel`,
/// with the first download's sheet and the merge-or-erase choice), the
/// body-data choice, sign out and account deletion.
///
/// Open it with [AccountScreen.push]. It uses the app's [AccountController]
/// when one is provided above the navigator, or makes its own for the
/// route's lifetime otherwise.
class AccountScreen extends StatefulWidget {
  const AccountScreen({super.key, this.openUrl, this.signIn = false});

  static const routeName = '/account';

  /// Opens the store's subscription page; tests pass a fake.
  final Future<bool> Function(Uri url)? openUrl;

  /// The email form opens on Sign in rather than Create account: the
  /// lifter came to restore an account they have (Welcome's "Restore from a
  /// backup" › From your account).
  final bool signIn;

  /// The page route. Without a [controller], the route owns a Firebase one.
  static Route<void> route({
    AccountController? controller,
    Future<bool> Function(Uri url)? openUrl,
    bool signIn = false,
  }) => MaterialPageRoute<void>(
    settings: const RouteSettings(name: routeName),
    builder: (_) => controller != null
        ? ChangeNotifierProvider<AccountController>.value(
            value: controller,
            child: AccountScreen(openUrl: openUrl, signIn: signIn),
          )
        : ChangeNotifierProvider<AccountController>(
            create: (ctx) => AccountController.firebase(cloud: ctx.read<CloudBootstrap>()),
            child: AccountScreen(openUrl: openUrl, signIn: signIn),
          ),
  );

  static Future<void> push(
    BuildContext context, {
    AccountController? controller,
    Future<bool> Function(Uri url)? openUrl,
    bool signIn = false,
  }) => Navigator.of(
    context,
  ).push(route(controller: controller ?? _provided(context), openUrl: openUrl, signIn: signIn));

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
      appBar: AppBar(
        title: Text(tr(kCloudBackupLabel)),
      ),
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

/// [message], and when it is the account's "couldn't remove the workouts on
/// this phone", a way to where they are erased (Settings › Backup & data).
void _snackAfterLeaving(ScaffoldMessengerState messenger, NavigatorState nav, String message) {
  if (message != AccountController.signOutEraseFailedMessage &&
      message != AccountController.localEraseFailedMessage) {
    return _snack(messenger, message);
  }
  messenger
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(
      content: Text(tr(message)),
      duration: const Duration(seconds: 10),
      persist: MediaQuery.accessibleNavigationOf(nav.context),
      action: SnackBarAction(
        label: tr('Open Backup & data'),
        onPressed: () => SettingsScreen.openGroup(nav.context, SettingsGroup.data),
      ),
    ));
}

/// The file backup, for a guest or when the account can't start: it needs
/// no account, and lives under Settings › Backup & data, away from this screen.
class _FileBackupLink extends StatelessWidget {
  const _FileBackupLink();

  @override
  Widget build(BuildContext context) => Center(
    child: TextButton.icon(
      style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
      icon: const Icon(Icons.save_alt_rounded),
      label: Text(tr('Save a backup file instead')),
      onPressed: () => openBackupScreen(context),
    ),
  );
}

/// The privacy policy, in the browser (or the screen's [AccountScreen.openUrl]).
Future<void> _openPrivacyPolicy(BuildContext context) => openLegalPage(
  context,
  LegalLinks.privacyPolicy,
  open: context.findAncestorWidgetOfExactType<AccountScreen>()?.openUrl,
);

// ---- starting / unavailable ---------------------------------------------------

class _Starting extends StatelessWidget {
  const _Starting({super.key});

  @override
  Widget build(BuildContext context) =>
      const Center(child: CircularProgressIndicator.adaptive());
}

class _Unavailable extends StatelessWidget {
  const _Unavailable({super.key});

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    return ListView(
      padding: const EdgeInsets.only(top: AppSpacing.sm, bottom: AppSpacing.xxl),
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg),
          child: GlassPanel(
            padding: const EdgeInsets.fromLTRB(24, 32, 24, 24),
            child: Column(
              children: [
                const PlateGlyph(color: PlateColors.steel, icon: Icons.cloud_off_rounded),
                const SizedBox(height: AppSpacing.lg),
                Text(
                  tr('Backup isn\'t available right now'),
                  style: t.titleLarge,
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: AppSpacing.sm),
                Text(
                  tr('Your workouts are safe on this phone, and everything works offline. Try again later.'),
                  style: t.bodyMedium,
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: AppSpacing.xl),
                GlassButton(
                  label: tr('Try again'),
                  icon: Icons.refresh_rounded,
                  onPressed: () => context.read<AccountController>().retry(),
                ),
                // The one backup left while the account can't start.
                const SizedBox(height: AppSpacing.sm),
                const _FileBackupLink(),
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
enum _ErrorSpot { google, apple, email }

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

  /// Sign in after a lost sign-in: the app knows there is an account.
  late var _mode = widget.reauth ? _EmailMode.signIn : _EmailMode.create;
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
    final account = context.read<AccountController>();
    _followConsent(account);
    if (context.findAncestorWidgetOfExactType<AccountScreen>()?.signIn ?? false) _mode = _EmailMode.signIn;
    // A password account's email, filled in; never a Google or Apple one's
    // (Apple's "Hide my email" is an address the lifter never typed).
    if (widget.reauth && account.accountProviders.contains(SignInProvider.password)) {
      _email.text = account.accountEmail ?? '';
    }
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

  /// Records the agreement, or points at the box if it isn't ticked. Only
  /// creating an account needs the tick ([required]): signing in to one that
  /// backs up already uses the agreement given on the other phone, and the
  /// signed-in view asks otherwise.
  Future<bool> _consentGiven({required bool required}) async {
    if (!_agreed) {
      if (!required) return true;
      setState(() => _consentError = true);
      // The box itself, with its error under it: at large text the panel is
      // taller than the screen, so its top would leave the box below.
      final target = _consentKey.currentContext;
      if (target != null) {
        await Scrollable.ensureVisible(
          target,
          duration: MediaQuery.disableAnimationsOf(context) ? Duration.zero : const Duration(milliseconds: 300),
          alignment: 0.5,
        );
      }
      return false;
    }
    // Before signing in the account's own agreement is unknown: the box's
    // choices stand only for an account that has none (coach-4 I1).
    await context.read<AccountController>().recordConsent(bodyData: _bodyData, beforeAccountKnown: true);
    return true;
  }

  Future<void> _google() => _federated(_ErrorSpot.google, (a) => a.signInWithGoogle());

  Future<void> _apple() => _federated(_ErrorSpot.apple, (a) => a.signInWithApple());

  /// Google or Apple: their sheet decides whether the account is new.
  Future<void> _federated(_ErrorSpot spot, Future<bool> Function(AccountController) signIn) async {
    FocusScope.of(context).unfocus();
    final account = context.read<AccountController>();
    final messenger = ScaffoldMessenger.of(context);
    setState(() => _errorSpot = spot);
    if (!await _consentGiven(required: false)) return;
    final ok = await signIn(account);
    if (ok) {
      _snack(messenger, tr('Signed in as {0}.', [account.user?.email ?? account.user?.label]));
      return;
    }
    if (!mounted) return;
    if (account.errorCode == AuthErrorCode.accountExistsWithDifferentCredential) {
      // Sign in with the password once; Google or Apple is linked to it
      // afterwards.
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
      if (!_agreed && _creating) setState(() => _consentError = true);
      return;
    }
    if (!await _consentGiven(required: _creating)) return;
    final ok = _creating
        ? await account.createAccount(
            email: _email.text,
            password: _password.text,
            name: _name.text,
          )
        : await account.signInWithEmail(email: _email.text, password: _password.text);
    if (!ok) {
      if (mounted && _creating && account.errorCode == AuthErrorCode.emailInUse) {
        // A returning lifter: Sign in, keeping the email and the password
        // they typed, so one tap finishes. Not through _setMode, which
        // would clear the message saying so.
        setState(() {
          _mode = _EmailMode.signIn;
          _errorSpot = _ErrorSpot.email;
        });
        _passwordFocus.requestFocus();
      }
      return;
    }
    TextInput.finishAutofillContext();
    _snack(
      messenger,
      _creating
          ? tr('Account created. Check {0} for a link to verify it.', [account.user?.email])
          : tr('Signed in as {0}.', [account.user?.email]),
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
      _snack(messenger, tr('If {0} has an account, a reset link is on its way.', [email]));
    }
  }

  void _setMode(_EmailMode mode) {
    context.read<AccountController>().clearError();
    setState(() {
      _mode = mode;
      // Signing in needs no tick.
      if (mode == _EmailMode.signIn) _consentError = false;
    });
  }

  Future<void> _useWithoutAccount() async {
    final account = context.read<AccountController>();
    final messenger = ScaffoldMessenger.of(context);
    final ok = await confirmDialog(
      context,
      title: tr('Use without an account?'),
      message: tr('Backup stays off on this phone until you sign in again. Your workouts stay here.'),
      confirmLabel: tr('Use without account'),
      destructive: false,
    );
    if (!ok) return;
    await account.forgetAccount();
    _snack(messenger, tr('Backup is off. Your workouts are still on this phone.'));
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
      padding: const EdgeInsets.only(top: AppSpacing.sm, bottom: AppSpacing.xxl),
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (widget.reauth)
                _ReauthBanner(
                  ways: account.accountProviders,
                  onUseWithoutAccount: busy ? null : _useWithoutAccount,
                )
              else
                const _Intro(),
              SectionLabel(tr('Your data')),
              CloudConsentPanel(
                agreementKey: _consentKey,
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
                    ? tr(AccountController.consentRequiredMessage)
                    : null,
                onOpenPrivacyPolicy: () => _openPrivacyPolicy(context),
              ),
              if (!widget.reauth) ...[
                const SizedBox(height: AppSpacing.sm),
                Text(
                  // Neither one phone nor several: true under either sync rule (decisions.md, 12 Oct).
                  tr('Already have a backup? Just sign in: it comes back to this phone, and the agreement you gave carries over.'),
                  style: TextStyle(color: p.textSecondary, fontSize: 13, height: 1.35),
                ),
              ],
              // The way out of Create account a tap away, right under the
              // tick's error: a returning lifter needs no tick to sign in.
              if (_creating)
                Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: TextButton(
                    onPressed: busy ? null : () => _setMode(_EmailMode.signIn),
                    style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
                    child: Text(tr('Sign in instead')),
                  ),
                ),
              const SizedBox(height: AppSpacing.xl),
              // Apple first where it is offered: App Store guideline 4.8 and
              // Apple's design rules want it at least as prominent as Google.
              if (account.offersApple && Theme.of(context).platform == TargetPlatform.iOS) ...[
                _AppleButton(
                  loading: account.busy == AccountTask.apple,
                  onPressed: busy ? null : _apple,
                ),
                if (error != null && _errorSpot == _ErrorSpot.apple) _ErrorText(error),
                const SizedBox(height: AppSpacing.md),
              ],
              _GoogleButton(
                loading: account.busy == AccountTask.google,
                onPressed: busy ? null : _google,
              ),
              if (error != null && _errorSpot == _ErrorSpot.google) _ErrorText(error),
              const _OrDivider(),
              GlassSegmented<_EmailMode>(
                values: _EmailMode.values,
                selected: _mode,
                labelOf: (m) => m == _EmailMode.create ? tr('Create account') : tr('Sign in'),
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
                            decoration: InputDecoration(
                              labelText: tr('Name (optional)'),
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
                          decoration: InputDecoration(
                            labelText: tr('Email'),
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
                            labelText: tr('Password'),
                            helperText: _creating
                                ? tr('At least {0} characters', [AccountController.minPasswordLength])
                                : null,
                            prefixIcon: const Icon(Icons.lock_outline_rounded),
                            suffixIcon: IconButton(
                              tooltip: _obscure ? tr('Show password') : tr('Hide password'),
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
                label: _creating ? tr('Create account') : tr('Sign in'),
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
                    child: Text(tr('Forgot password?')),
                  ),
                ),
              ],
              const SizedBox(height: AppSpacing.md),
              Text(
                tr('No account? No problem: everything keeps working on this phone.'),
                textAlign: TextAlign.center,
                style: TextStyle(color: p.textSecondary, fontSize: 13),
              ),
              // A guest who came here for "backup" (the Account page) and
              // wants a copy without an account. Not after a lost sign-in.
              if (!widget.reauth) const _FileBackupLink(),
            ],
          ),
        ),
      ],
    );
  }

  static String? _existingPassword(String? v) =>
      (v == null || v.isEmpty) ? tr('Password is required') : null;

  static String? _newPassword(String? v) {
    if (v == null || v.isEmpty) return tr('Password is required');
    const min = AccountController.minPasswordLength;
    return v.length < min ? tr('At least {0} characters', [min]) : null;
  }
}

/// "Sign in again to resume backup" (money.md §3.3): the sign-in ended
/// without the user signing out. Nothing is lost; backup waits.
class _ReauthBanner extends StatelessWidget {
  const _ReauthBanner({required this.ways, required this.onUseWithoutAccount});

  /// How the lifter signed in to that account, to say so.
  final Set<SignInProvider> ways;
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
                        tr('Sign in again to resume backup'),
                        style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        tr('Your sign-in ended, so backup is paused. Your workouts are safe on this phone and will back up once you sign in.'),
                        style: TextStyle(color: p.textSecondary, height: 1.35),
                      ),
                      if (_waysLine(ways) case final line?) ...[
                        const SizedBox(height: AppSpacing.xs),
                        Text(line, style: TextStyle(color: p.textPrimary, height: 1.35)),
                      ],
                    ],
                  ),
                ),
              ],
            ),
            Align(
              alignment: AlignmentDirectional.centerEnd,
              child: TextButton(
                onPressed: onUseWithoutAccount,
                style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
                child: Text(tr('Use without an account')),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Intro extends StatelessWidget {
  const _Intro();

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
                Text(
                  tr('Free, and optional'),
                  style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 2),
                Text(
                  // Live sync between several phones is Pro (decisions.md, 12 Oct).
                  tr('Your workouts already live on this phone. An account adds a free cloud backup, and puts it back on a new phone.'),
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
                    tr('Continue with Google'),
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

/// "Continue with Apple" in Apple's own style (Human Interface Guidelines,
/// Sign in with Apple): a solid black button with white text and the Apple
/// mark, white with black in dark mode, as tall as the Google button. The
/// mark is Material's `Icons.apple` until Apple's official asset is
/// bundled (manual-steps.md).
class _AppleButton extends StatelessWidget {
  const _AppleButton({required this.loading, required this.onPressed});
  final bool loading;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final dark = context.palette.brightness == Brightness.dark;
    final fill = dark ? Colors.white : Colors.black;
    final ink = dark ? Colors.black : Colors.white;
    return Semantics(
      button: true,
      enabled: onPressed != null,
      label: tr('Continue with Apple'),
      excludeSemantics: true,
      child: Opacity(
        opacity: onPressed == null && !loading ? 0.5 : 1,
        child: Material(
          color: fill,
          borderRadius: BorderRadius.circular(AppRadii.md),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onPressed,
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 52),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    if (loading)
                      SizedBox.square(
                        dimension: 20,
                        child: CircularProgressIndicator.adaptive(
                          strokeWidth: 2.4,
                          valueColor: AlwaysStoppedAnimation(ink),
                        ),
                      )
                    else
                      Icon(Icons.apple, size: 22, color: ink),
                    const SizedBox(width: 10),
                    Flexible(
                      child: Text(
                        tr('Continue with Apple'),
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(color: ink, fontWeight: FontWeight.w600, fontSize: 16),
                      ),
                    ),
                  ],
                ),
              ),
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
            child: Text(tr('or use email'), style: TextStyle(color: p.textSecondary, fontSize: 13)),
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
      title: Text(tr('Reset password')),
      content: Form(
        key: _form,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              tr('We\'ll email you a link to choose a new password.'),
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
              decoration: InputDecoration(labelText: tr('Email')),
              validator: Validators.email,
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(tr('Cancel'), style: TextStyle(color: p.textSecondary)),
        ),
        TextButton(onPressed: _send, child: Text(tr('Send link'))),
      ],
    );
  }
}

// ---- signed in -------------------------------------------------------------------------

/// The way to Profile, first on a signed-in account: the photo and name a
/// linked coach or client sees. Reads the profile if the app provides one;
/// without it (a screen built on its own) it shows the account's name.
class _ProfileRow extends StatelessWidget {
  const _ProfileRow({required this.user});

  final AccountUser user;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    ProfileController? controller;
    try {
      controller = context.watch<ProfileController>();
    } on ProviderNotFoundException {
      controller = null;
    }
    final profile = controller?.profile;
    final name = profile?.name ?? user.label;
    return GlassPanel(
      onTap: () => Navigator.of(context).pushNamed(AppRoutes.profile),
      child: Row(
        children: [
          ProfileAvatar(uid: user.uid, version: profile?.photoVersion, name: name, size: 44),
          const SizedBox(width: AppSpacing.md),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(tr('Profile'), style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
                Text(
                  tr('Photo, name and how to reach you'),
                  style: TextStyle(color: p.textSecondary, fontSize: 13),
                ),
              ],
            ),
          ),
          Icon(Icons.chevron_right_rounded, color: p.textSecondary),
        ],
      ),
    );
  }
}

class _SignedInView extends StatelessWidget {
  const _SignedInView({super.key, required this.user});

  /// The user when this view was built. After sign-out or deletion it keeps
  /// showing them while the switcher fades it out.
  final AccountUser user;

  /// Sign-out keeps the workouts on the phone by default (roadmap U18).
  /// "Remove workouts from this phone" is there only when everything here
  /// is in the account (money.md §3.8, [SyncController.checkRemoval]).
  Future<void> _signOut(BuildContext context) async {
    final account = context.read<AccountController>();
    final sync = maybeSync(context, listen: false);
    final live = context.read<LiveWorkout?>();
    final messenger = ScaffoldMessenger.of(context);
    final nav = Navigator.of(context);
    // A subscription belongs to the account and leaves the phone with it
    // (money.md §2.5): said before, and read now, since sign-out clears it
    // at once. A lifetime purchase stays.
    ProController? pro;
    try {
      pro = Provider.of<ProController>(context, listen: false);
    } on ProviderNotFoundException {
      pro = null;
    }
    final subscribed = pro?.source == ProSource.subscription;
    final choice = await showGlassSheet<_SignOutChoice>(
      context,
      builder: (_) => _SignOutSheet(sync: account.canEraseLocalData ? sync : null, subscribed: subscribed),
    );
    if (choice == null) return;
    final remove = choice == _SignOutChoice.remove;
    if (remove) {
      // Checked again at the last moment: a change made since the sheet
      // opened exists only here.
      final check = await sync?.checkRemoval();
      if (check == null || !check.allowed) {
        _snack(messenger, tr('A change on this phone hasn\'t backed up yet, so nothing was removed. Try again.'));
        return;
      }
      // A workout kept in memory goes with the data it writes to.
      live?.end();
    }
    if (await account.signOut(eraseLocalData: remove)) {
      _snackAfterLeaving(
        messenger,
        nav,
        account.error ??
            switch ((remove, subscribed)) {
              (true, false) => tr('Signed out. The workouts on this phone were removed; they are in your account.'),
              (true, true) => tr('Signed out. The workouts on this phone were removed; they are in your account. Sign in again to get Pro back.'),
              (false, false) => tr('Signed out. Your workouts are still on this phone.'),
              (false, true) => tr('Signed out. Your workouts are still on this phone. Sign in again to get Pro back.'),
            },
      );
    }
  }

  /// Typed confirmation, then deletion, re-authenticating when Firebase asks.
  Future<void> _delete(BuildContext context) async {
    final account = context.read<AccountController>();
    final messenger = ScaffoldMessenger.of(context);
    final nav = Navigator.of(context);
    account.clearError();
    // Deleting the account doesn't stop a store subscription: one the store
    // will charge again opens the sheet on that (Masareefy lesson 13), from
    // the cached answer, without waiting for the store.
    ProController? pro;
    try {
      pro = Provider.of<ProController>(context, listen: false);
    } on ProviderNotFoundException {
      pro = null;
    }
    final billing = pro != null && pro.hasPurchase && (pro.store?.stillBilling ?? false);
    final choice = await showGlassSheet<_DeleteChoice>(
      context,
      builder: (_) => _DeleteAccountSheet(
        onManageSubscription: () => _openManage(context),
        canEraseLocal: account.canEraseLocalData,
        // The store that bills it, which may be the other phone's.
        subscriptionStore:
            billing ? BillingConfig.storeName(Theme.of(context).platform, boughtIn: pro?.store?.billedBy) : null,
      ),
    );
    if (choice == null || !context.mounted) return;
    // A workout kept in memory goes before the data it writes to (it stays
    // resumable from Home if the deletion doesn't go through).
    if (choice.eraseLocal) context.read<LiveWorkout?>()?.end();
    // At most two re-authentications; Firebase never asks more than once.
    for (var attempt = 0; attempt < 3; attempt++) {
      final result = await account.deleteAccount(eraseLocalData: choice.eraseLocal);
      if (result == DeleteResult.deleted) {
        _snackAfterLeaving(
          messenger,
          nav,
          account.error ??
              (choice.eraseLocal
                  ? tr('Account deleted, and the workouts on this phone were removed.')
                  : tr('Account deleted. Your workouts are still on this phone.')),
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
    final open =
        context.findAncestorWidgetOfExactType<AccountScreen>()?.openUrl ??
        (u) => launchUrl(u, mode: LaunchMode.externalApplication);
    ProController? pro;
    try {
      pro = Provider.of<ProController>(context, listen: false);
    } on ProviderNotFoundException {
      pro = null;
    }
    final store = BillingConfig.storeName(platform, boughtIn: pro?.store?.billedBy);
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
        tr('Open {0} to manage your subscription.', [store]),
      );
    }
  }

  /// Withdraws the backup consent: sync stops and the cloud copy is erased;
  /// the sign-in and the phone's workouts stay (money.md §3.9).
  Future<void> _withdraw(BuildContext context) async {
    final account = context.read<AccountController>();
    final messenger = ScaffoldMessenger.of(context);
    final ok = await confirmDialog(
      context,
      title: tr('Turn off backup?'),
      message: tr('Your cloud backup is erased and this phone stops syncing. Your workouts stay on this phone, and you stay signed in.'),
      confirmLabel: tr('Turn off and erase'),
    );
    if (!ok) return;
    if (await account.withdrawConsent()) {
      _snack(messenger, tr('Backup is off and the cloud copy is erased.'));
    }
  }

  Future<void> _finishErase(BuildContext context) async {
    final account = context.read<AccountController>();
    final messenger = ScaffoldMessenger.of(context);
    if (await account.finishCloudErase()) _snack(messenger, tr('The cloud copy is erased.'));
  }

  Future<void> _keepAccount(BuildContext context) async {
    final account = context.read<AccountController>();
    final messenger = ScaffoldMessenger.of(context);
    await account.keepAccount();
    _snack(messenger, tr('Your account stays. This phone will back up again.'));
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
          title: tr('Confirm it\'s you'),
          message: tr('Sign in with Google again to delete your account.'),
          confirmLabel: tr('Continue'),
          destructive: false,
        );
        if (!ok) return false;
        return account.reauthenticateWithGoogle();
      case ReauthMethod.apple:
        final ok = await confirmDialog(
          context,
          title: tr('Confirm it\'s you'),
          message: tr('Sign in with Apple again to delete your account. This also ends the app\'s access to your Apple ID.'),
          confirmLabel: tr('Continue'),
          destructive: false,
        );
        if (!ok) return false;
        return account.reauthenticateWithApple();
    }
  }

  Future<void> _resendVerification(BuildContext context) async {
    final account = context.read<AccountController>();
    final messenger = ScaffoldMessenger.of(context);
    if (await account.resendVerification()) {
      _snack(messenger, tr('Verification email sent to {0}.', [account.user?.email]));
    } else {
      _snackError(messenger, account);
    }
  }

  Future<void> _checkVerified(BuildContext context) async {
    final account = context.read<AccountController>();
    final messenger = ScaffoldMessenger.of(context);
    if (!await account.refreshUser()) {
      _snackError(messenger, account);
      return;
    }
    if (account.user?.emailVerified ?? false) {
      _snack(messenger, tr('Email verified.'));
    } else {
      _snack(messenger, tr('Not verified yet. Open the link in the email first.'));
    }
  }

  /// A failure of the account card's buttons, as their successes show: in a
  /// snackbar, by the card the lifter is looking at, not under the consent
  /// panel far below. Cleared after, or it would show (and be read out)
  /// there too.
  static void _snackError(ScaffoldMessengerState messenger, AccountController account) {
    final error = account.error;
    if (error == null) return; // a no-op while busy
    _snack(messenger, error);
    account.clearError();
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final account = context.watch<AccountController>();
    final sync = maybeSync(context);
    final user = account.user ?? this.user;
    final busy = account.isBusy;
    final deleting = account.busy == AccountTask.delete;
    final withdrawing = account.busy == AccountTask.withdraw;
    final email = user.email;
    final provider = _providerLine(user);
    final founder = _founder(context);
    return ListView(
      padding: const EdgeInsets.only(top: AppSpacing.sm, bottom: AppSpacing.xxl),
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _ProfileRow(user: user),
              const SizedBox(height: AppSpacing.md),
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
                              if (founder) const _FounderBadge(),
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
                              tr('Verify your email with the link we sent. Backup works while you wait.'),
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
                            child: Text(tr('Resend email')),
                          ),
                          TextButton(
                            onPressed: busy ? null : () => _checkVerified(context),
                            child: Text(tr('I\'ve verified')),
                          ),
                        ],
                      ),
                    ],
                  ],
                ),
              ),
              SectionLabel(tr('Backup')),
              if (sync != null) ...[
                const SyncSheetsWatcher(),
                if (account.backupEnabled || sync.status == BackupStatus.needsChoice) ...[
                  const SyncStatusPanel(),
                  const SizedBox(height: AppSpacing.md),
                ],
                const DuplicatesPanel(padding: EdgeInsets.only(bottom: AppSpacing.md)),
              ],
              _ConsentSection(
                account: account,
                sync: sync,
                asks: !account.hasConsent && !account.cloudErasePending && !account.deletePending && !withdrawing,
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
                      tr('Turn off backup and erase the cloud copy'),
                      textAlign: TextAlign.center,
                    ),
                  ),
                ),
              const SizedBox(height: AppSpacing.xl),
              GlassButton(
                label: tr('Sign out'),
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
                        child: Text(
                          tr('Delete account'),
                          style: TextStyle(fontWeight: FontWeight.w600),
                        ),
                      ),
              ),
              Text(
                tr('Deleting erases your account and its cloud backup. Workouts on this phone are kept.'),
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

/// Whether the lifter bought lifetime in the founders window: the Pro
/// screen says so, and so does their profile (decisions.md 12 Oct, audit C7).
bool _founder(BuildContext context) {
  try {
    return context.select<ProController, bool>(
      (pro) => pro.source == ProSource.lifetime && Founders.isFounder(pro.store?.purchasedAt),
    );
  } on ProviderNotFoundException {
    return false;
  }
}

/// "Pro for life · Founder" under the name, as on the Pro screen.
class _FounderBadge extends StatelessWidget {
  const _FounderBadge();

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Padding(
      padding: const EdgeInsets.only(top: AppSpacing.xs),
      child: Row(
        children: [
          Icon(Icons.workspace_premium_rounded, size: 18, color: p.accent),
          const SizedBox(width: AppSpacing.xs),
          Flexible(
            child: Text(
              tr('Pro for life · Founder'),
              style: TextStyle(color: p.textPrimary, fontSize: 13, fontWeight: FontWeight.w600),
            ),
          ),
        ],
      ),
    );
  }
}

/// The signed-in view's agreement: [_ConsentNeeded] while backup waits for
/// it ([asks]), and the panel. Signing in with Google, Apple or a password
/// needs no tick (an account that backs up already has the agreement), so
/// the box can be the last thing on a long screen: "Review and agree"
/// brings it into view. Stateful for the box's key and focus: a key made in
/// a build would be new each time, and remount the panel.
class _ConsentSection extends StatefulWidget {
  const _ConsentSection({required this.account, required this.sync, required this.asks});

  final AccountController account;
  final SyncController? sync;
  final bool asks;

  @override
  State<_ConsentSection> createState() => _ConsentSectionState();
}

class _ConsentSectionState extends State<_ConsentSection> {
  final _agreement = GlobalKey();
  final _agreementFocus = FocusNode();

  @override
  void dispose() {
    _agreementFocus.dispose();
    super.dispose();
  }

  /// The box in the middle of the screen, focused (its focus ring shows
  /// where it is).
  Future<void> _showAgreement() async {
    final target = _agreement.currentContext;
    if (target == null) return;
    await Scrollable.ensureVisible(
      target,
      alignment: 0.5,
      duration: MediaQuery.disableAnimationsOf(context) ? Duration.zero : const Duration(milliseconds: 300),
    );
    if (mounted) _agreementFocus.requestFocus();
  }

  @override
  Widget build(BuildContext context) {
    final account = widget.account;
    final sync = widget.sync;
    final busy = account.isBusy;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (widget.asks) ...[
          _ConsentNeeded(
            outdated: account.consentOutdated,
            check: sync?.consentCheck ?? ConsentCheck.idle,
            onRetry: sync?.recheckConsent,
            onShowAgreement: _showAgreement,
          ),
          const SizedBox(height: AppSpacing.md),
        ],
        CloudConsentPanel(
          // A newer consent text asks again, even when signed in.
          agreed: account.hasConsent ? null : false,
          onAgreedChanged: busy
              ? null
              : (v) {
                  // While the account's agreement is being read, or
                  // couldn't be, body data off is no decision (coach-4 I1).
                  if (v) {
                    account.recordConsent(
                      bodyData: false,
                      beforeAccountKnown: switch (sync?.consentCheck) {
                        ConsentCheck.checking || ConsentCheck.failed => true,
                        _ => false,
                      },
                    );
                  }
                },
          bodyData: account.hasConsent && (account.consent?.includesBodyData ?? false),
          onBodyDataChanged: busy || !account.hasConsent ? null : account.setBodyDataConsent,
          onOpenPrivacyPolicy: () => _openPrivacyPolicy(context),
          agreementKey: _agreement,
          agreementFocus: _agreementFocus,
        ),
        // Progress photos (Pro): a switch of their own, off by default.
        if (account.hasConsent) ...[
          const SizedBox(height: AppSpacing.md),
          const PhotoBackupTile.panel(),
        ],
      ],
    );
  }
}

/// Signed in, but backup waits for the agreement: being looked up in the
/// account (it may have been given on another phone), a newer consent text
/// to review, or none yet.
class _ConsentNeeded extends StatelessWidget {
  const _ConsentNeeded({required this.outdated, required this.check, this.onRetry, this.onShowAgreement});

  final bool outdated;
  final ConsentCheck check;
  final Future<void> Function()? onRetry;

  /// Scrolls to the box. Not while the agreement is looked up: it may
  /// arrive by itself.
  final VoidCallback? onShowAgreement;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final (title, body) = switch (check) {
      ConsentCheck.checking => (
        tr('Checking your backup agreement…'),
        tr('If you agreed on another phone, backup turns on by itself.'),
      ),
      _ when outdated => (
        tr('We\'ve updated what backup covers'),
        tr('Read the points below and tick the box to keep backing up. Until then, nothing new goes up and your workouts stay on this phone.'),
      ),
      ConsentCheck.failed => (
        tr('Backup is off'),
        tr('We couldn\'t check whether you agreed on another phone. Tick the box below, or try again when you\'re online.'),
      ),
      _ => (tr('Backup is off'), tr('Tick the box below to back up this phone\'s workouts to your account.')),
    };
    return Semantics(
      container: true,
      liveRegion: true,
      child: GlassPanel(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (check == ConsentCheck.checking)
                  SizedBox.square(
                    dimension: 22,
                    child: CircularProgressIndicator.adaptive(
                      strokeWidth: 2.4,
                      valueColor: AlwaysStoppedAnimation(p.accent),
                    ),
                  )
                else
                  Icon(Icons.cloud_off_rounded, color: p.textSecondary, size: 22),
                const SizedBox(width: AppSpacing.md),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(title, style: const TextStyle(fontWeight: FontWeight.w700)),
                      const SizedBox(height: 2),
                      Text(body, style: TextStyle(color: p.textSecondary, height: 1.35)),
                    ],
                  ),
                ),
              ],
            ),
            if (check != ConsentCheck.checking)
              Wrap(
                alignment: WrapAlignment.end,
                children: [
                  if (check == ConsentCheck.failed && onRetry != null)
                    TextButton(
                      onPressed: onRetry,
                      style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
                      child: Text(tr('Try again')),
                    ),
                  if (onShowAgreement != null)
                    TextButton(
                      onPressed: onShowAgreement,
                      style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
                      // It scrolls to the box; the tick turns backup on.
                      child: Text(tr('Review and agree')),
                    ),
                ],
              ),
          ],
        ),
      ),
    );
  }
}

/// "You signed in with Google.", for a lost sign-in; null when the phone
/// doesn't know how.
String? _waysLine(Set<SignInProvider> ways) {
  final names = [
    if (ways.contains(SignInProvider.password)) tr('email'),
    if (ways.contains(SignInProvider.google)) tr('Google'),
    if (ways.contains(SignInProvider.apple)) tr('Apple'),
  ];
  return names.isEmpty ? null : tr('You signed in with {0}.', [listAnd(names)]);
}

/// "Signed in with Google", "Signed in with email and Apple", …
String _providerLine(AccountUser user) {
  final ways = [
    if (user.usesPassword) tr('email'),
    if (user.usesGoogle) tr('Google'),
    if (user.usesApple) tr('Apple'),
  ];
  if (ways.isEmpty) return tr('Signed in');
  return tr('Signed in with {0}', [listAnd(ways)]);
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
                ? tr('Erasing your cloud backup…')
                : tr('Erasing your cloud backup… {0} items', [NumberFormat.decimalPattern().format(count)]),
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
                tr('Backup is off, but the cloud copy isn\'t erased yet.'),
                style: TextStyle(color: p.textPrimary, height: 1.35),
              ),
            ),
            TextButton(
              onPressed: onErase,
              style: TextButton.styleFrom(
                foregroundColor: p.dangerText,
                minimumSize: const Size(48, 48),
              ),
              child: Text(tr('Erase now')),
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
                    tr('Your cloud backup was erased, but your account still exists. Finish deleting it, or keep it and back up this phone again.'),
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
                  child: Text(tr('Keep my account')),
                ),
                TextButton(
                  onPressed: onFinish,
                  style: TextButton.styleFrom(
                    foregroundColor: p.dangerText,
                    minimumSize: const Size(48, 48),
                  ),
                  child: Text(
                    tr('Finish deleting'),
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
  const _DeleteAccountSheet({
    required this.onManageSubscription,
    required this.canEraseLocal,
    this.subscriptionStore,
  });

  /// Typed in English or the app's Arabic (حذف), as Erase's word is.
  static const word = 'DELETE';

  final VoidCallback onManageSubscription;

  /// Offer "Also erase workouts from this phone" (only with the app's sync
  /// engine; see [AccountController.canEraseLocalData]).
  final bool canEraseLocal;

  /// The store that will charge the lifter's Pro subscription again ("the
  /// App Store", "Google Play"), which the sheet opens on; null when the
  /// cached answer shows nothing renewing. The typed confirmation names
  /// subscriptions either way: Play's account hold, for one, shows no Pro.
  final String? subscriptionStore;

  @override
  State<_DeleteAccountSheet> createState() => _DeleteAccountSheetState();
}

class _DeleteAccountSheetState extends State<_DeleteAccountSheet> {
  final _typed = TextEditingController();
  var _eraseLocal = false;

  /// Past the subscription warning ("Continue deleting").
  var _warned = false;

  bool get _matches => Validators.typedConfirmMatches(_typed.text, _DeleteAccountSheet.word);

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
    final store = widget.subscriptionStore;
    if (store != null && !_warned) {
      // The main button deletes nothing: it opens the store's page.
      return SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(tr('Your Pro subscription is still on'), style: t.titleLarge),
            const SizedBox(height: AppSpacing.lg),
            point(
              Icons.receipt_long_outlined,
              tr('Deleting your account doesn\'t stop it: {0} keeps charging you until you cancel it there.', [store]),
            ),
            PrimaryButton(
              label: tr('Cancel the subscription first'),
              onPressed: () {
                Navigator.pop(context);
                widget.onManageSubscription();
              },
            ),
            const SizedBox(height: AppSpacing.sm),
            TextButton(
              onPressed: () => setState(() => _warned = true),
              style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
              child: Text(tr('Continue deleting'), style: TextStyle(color: p.textSecondary)),
            ),
          ],
        ),
      );
    }
    return SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(tr('Delete account?'), style: t.titleLarge),
          const SizedBox(height: AppSpacing.lg),
          point(
            Icons.cloud_off_rounded,
            tr('Your account and its cloud backup are erased for good. This can\'t be undone.'),
          ),
          point(
            Icons.phone_android_rounded,
            _eraseLocal
                ? tr('Workouts on this phone are removed too, once the account is gone.')
                : tr('Workouts on this phone stay, and the app keeps working offline.'),
          ),
          // To everyone, as money.md §3.3 step 5 says: the cached answer
          // can't see every subscription the store still bills.
          point(
            Icons.receipt_long_outlined,
            tr('Deleting doesn\'t cancel a subscription bought in Google Play or the App Store. Cancel it there.'),
          ),
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: TextButton.icon(
              onPressed: widget.onManageSubscription,
              style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
              icon: const Icon(Icons.open_in_new_rounded, size: 18),
              label: Text(tr('Manage subscription')),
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
                title: Text(tr('Also erase workouts from this phone')),
                subtitle: Text(
                  tr('Off: they stay here and keep working offline.'),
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
            decoration: InputDecoration(
              labelText: tr('Type {0} to confirm', [tr(_DeleteAccountSheet.word)]),
            ),
          ),
          const SizedBox(height: AppSpacing.lg),
          GlassButton(
            label: tr('Delete account'),
            icon: Icons.delete_forever_rounded,
            color: p.dangerText,
            expand: true,
            onPressed: _matches ? _confirm : null,
          ),
          const SizedBox(height: AppSpacing.sm),
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(tr('Cancel'), style: TextStyle(color: p.textSecondary)),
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
      title: Text(tr('Confirm it\'s you')),
      content: Form(
        key: _form,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              tr('Enter the password for {0} to delete the account.', [widget.email]),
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
                labelText: tr('Password'),
                suffixIcon: IconButton(
                  tooltip: _obscure ? tr('Show password') : tr('Hide password'),
                  icon: Icon(_obscure ? Icons.visibility_outlined : Icons.visibility_off_outlined),
                  onPressed: () => setState(() => _obscure = !_obscure),
                ),
              ),
              validator: (v) => (v == null || v.isEmpty) ? tr('Password is required') : null,
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(tr('Cancel'), style: TextStyle(color: p.textSecondary)),
        ),
        TextButton(onPressed: _confirm, child: Text(tr('Confirm'))),
      ],
    );
  }
}

/// What the lifter chose in [_SignOutSheet].
enum _SignOutChoice {
  /// Sign out; the workouts stay here as guest data (the default, U18).
  keep,

  /// "Remove workouts from this phone": they are all in the account.
  remove,
}

/// Sign out (money.md §3.8): keep the workouts here (the default), or, when
/// everything on this phone is in the account, remove them. With changes
/// still waiting, removing waits for them: "Back up now" sends them and the
/// sheet checks again.
class _SignOutSheet extends StatefulWidget {
  const _SignOutSheet({required this.sync, this.subscribed = false});

  /// Null when this phone can't remove anything (no sync engine).
  final SyncController? sync;

  /// The lifter's Pro is a subscription, which stays with the account.
  final bool subscribed;

  @override
  State<_SignOutSheet> createState() => _SignOutSheetState();
}

class _SignOutSheetState extends State<_SignOutSheet> {
  RemovalCheck? _check;
  bool _backingUp = false;

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  Future<void> _refresh() async {
    final sync = widget.sync;
    if (sync == null) return;
    final check = await sync.checkRemoval();
    if (mounted) setState(() => _check = check);
  }

  Future<void> _backUpNow() async {
    setState(() => _backingUp = true);
    await widget.sync?.syncNow();
    await _refresh();
    if (mounted) setState(() => _backingUp = false);
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final t = Theme.of(context).textTheme;
    final check = _check;
    final removal = check == null || !check.attached
        ? null
        : check.allowed
        ? Center(
            child: TextButton(
              onPressed: () => Navigator.pop(context, _SignOutChoice.remove),
              style: TextButton.styleFrom(
                foregroundColor: p.dangerText,
                minimumSize: const Size(48, 48),
              ),
              child: Text(
                tr('Sign out and remove workouts from this phone'),
                textAlign: TextAlign.center,
                style: TextStyle(fontWeight: FontWeight.w600),
              ),
            ),
          )
        : check.pending > 0
        ? Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Whole sentences: English words passed into one would show in Arabic.
              Text(
                check.pending == 1
                    ? tr('{0} hasn\'t backed up yet, so the workouts on this phone can\'t be removed until it has.', [plural(1, 'change')])
                    : tr('{0} haven\'t backed up yet, so the workouts on this phone can\'t be removed until they have.', [plural(check.pending, 'change')]),
                style: TextStyle(color: p.textSecondary, height: 1.35),
              ),
              Align(
                alignment: AlignmentDirectional.centerEnd,
                child: TextButton(
                  onPressed: _backingUp ? null : _backUpNow,
                  style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
                  child: Text(_backingUp ? tr('Backing up…') : tr('Back up now')),
                ),
              ),
            ],
          )
        : Text(
            tr('Body measurements on this phone aren\'t in your backup (their switch is off), so the workouts on this phone can\'t be removed.'),
            style: TextStyle(color: p.textSecondary, height: 1.35),
          );
    return SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(tr('Sign out?'), style: t.titleLarge),
          const SizedBox(height: AppSpacing.md),
          Text(
            tr('Your workouts stay on this phone, and backup pauses until you sign in again.'),
            style: TextStyle(height: 1.35),
          ),
          if (widget.subscribed) ...[
            const SizedBox(height: AppSpacing.sm),
            // Not "pauses": the subscription keeps billing.
            Text(
              tr('Your Pro subscription stays with your account, so Pro is off on this phone until you sign in again. It still renews.'),
              style: TextStyle(color: p.textSecondary, height: 1.35),
            ),
          ],
          const SizedBox(height: AppSpacing.xl),
          PrimaryButton(
            label: tr('Sign out'),
            icon: Icons.logout_rounded,
            onPressed: () => Navigator.pop(context, _SignOutChoice.keep),
          ),
          if (removal != null) ...[
            const SizedBox(height: AppSpacing.md),
            removal,
            if (check!.allowed)
              Text(
                tr('They are safe in your account. Progress photos and favourites stay here.'),
                textAlign: TextAlign.center,
                style: TextStyle(color: p.textSecondary, fontSize: 13),
              ),
          ],
          const SizedBox(height: AppSpacing.sm),
          Center(
            child: TextButton(
              onPressed: () => Navigator.pop(context),
              style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
              child: Text(tr('Cancel'), style: TextStyle(color: p.textSecondary)),
            ),
          ),
        ],
      ),
    );
  }
}
