import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../state/auth_controller.dart';
import '../theme/app_palette.dart';
import '../theme/app_theme.dart';
import '../utils/validators.dart';
import '../widgets/buttons.dart';
import '../widgets/common.dart';
import '../widgets/glass.dart';

enum AuthMode { signIn, signUp }

/// Screen 2: Sign In / Sign Up with a tab toggle. Local-only for now.
class AuthScreen extends StatefulWidget {
  const AuthScreen({super.key, this.initialMode = AuthMode.signIn});
  final AuthMode initialMode;

  @override
  State<AuthScreen> createState() => _AuthScreenState();
}

class _AuthScreenState extends State<AuthScreen> {
  final _form = GlobalKey<FormState>();
  final _name = TextEditingController();
  final _email = TextEditingController();
  final _password = TextEditingController();
  final _confirm = TextEditingController();
  late AuthMode _mode = widget.initialMode;
  bool _busy = false;
  bool _obscure = true;
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    _email.dispose();
    _password.dispose();
    _confirm.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    setState(() => _error = null);
    if (!_form.currentState!.validate()) return;
    final auth = context.read<AuthController>();
    final nav = Navigator.of(context);
    setState(() => _busy = true);
    try {
      if (_mode == AuthMode.signUp) {
        await auth.signUp(
            name: _name.text, email: _email.text, password: _password.text);
      } else {
        await auth.signIn(email: _email.text, password: _password.text);
      }
      // AuthGate swaps to the main shell; drop the pushed auth route.
      nav.popUntil((r) => r.isFirst);
    } on AuthException catch (e) {
      setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final signUp = _mode == AuthMode.signUp;
    return GlassScaffold(
      body: Column(
        children: [
          ScreenHeader(title: signUp ? 'Create account' : 'Welcome back', showBack: true),
          Expanded(
            child: SingleChildScrollView(
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
              padding: const EdgeInsets.fromLTRB(
                  AppSpacing.lg, AppSpacing.sm, AppSpacing.lg, AppSpacing.xl),
              child: Form(
                key: _form,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    GlassSegmented<AuthMode>(
                      values: AuthMode.values,
                      selected: _mode,
                      labelOf: (m) => m == AuthMode.signIn ? 'Sign In' : 'Sign Up',
                      onChanged: (m) => setState(() {
                        _mode = m;
                        _error = null;
                      }),
                    ),
                    const SizedBox(height: AppSpacing.xl),
                    GlassPanel(
                      child: AutofillGroup(
                        child: Column(
                          children: [
                            if (signUp) ...[
                              TextFormField(
                                controller: _name,
                                textCapitalization: TextCapitalization.words,
                                textInputAction: TextInputAction.next,
                                autofillHints: const [AutofillHints.name],
                                decoration: const InputDecoration(
                                  labelText: 'Name',
                                  prefixIcon: Icon(Icons.person_outline_rounded),
                                ),
                                validator: (v) => Validators.required(v, 'Name'),
                              ),
                              const SizedBox(height: AppSpacing.md),
                            ],
                            TextFormField(
                              controller: _email,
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
                              obscureText: _obscure,
                              textInputAction:
                                  signUp ? TextInputAction.next : TextInputAction.done,
                              // No password autofill hints: iOS "Strong Password"
                              // autofill interferes with typing and a local-only
                              // account has no associated domain to save to.
                              // Revisit with Firebase Auth in Phase 4.
                              onFieldSubmitted: (_) => signUp ? null : _submit(),
                              decoration: InputDecoration(
                                labelText: 'Password',
                                prefixIcon: const Icon(Icons.lock_outline_rounded),
                                suffixIcon: IconButton(
                                  tooltip: _obscure ? 'Show password' : 'Hide password',
                                  icon: Icon(_obscure
                                      ? Icons.visibility_outlined
                                      : Icons.visibility_off_outlined),
                                  onPressed: () => setState(() => _obscure = !_obscure),
                                ),
                              ),
                              validator: Validators.password,
                            ),
                            if (signUp) ...[
                              const SizedBox(height: AppSpacing.md),
                              TextFormField(
                                controller: _confirm,
                                obscureText: _obscure,
                                textInputAction: TextInputAction.done,
                                onFieldSubmitted: (_) => _submit(),
                                decoration: const InputDecoration(
                                  labelText: 'Confirm password',
                                  prefixIcon: Icon(Icons.lock_outline_rounded),
                                ),
                                validator: (v) =>
                                    v != _password.text ? 'Passwords don\'t match' : null,
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),
                    if (_error != null) ...[
                      const SizedBox(height: AppSpacing.md),
                      Text(_error!,
                          textAlign: TextAlign.center,
                          style: TextStyle(color: p.dangerText)),
                    ],
                    const SizedBox(height: AppSpacing.xl),
                    PrimaryButton(
                      label: signUp ? 'Create account' : 'Sign In',
                      loading: _busy,
                      onPressed: _submit,
                    ),
                    const SizedBox(height: AppSpacing.lg),
                    Text(
                      'Your account is stored only on this device for now.',
                      textAlign: TextAlign.center,
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
