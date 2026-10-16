import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../config/app_info.dart';
import '../screens/account_screen.dart';
import '../services/cloud/mcp_pairing.dart';
import '../state/account_controller.dart';
import '../theme/app_palette.dart';
import '../theme/app_theme.dart';
import 'buttons.dart';
import 'common.dart';
import '../l10n/l10n.dart';

/// Settings › Data › Connect an AI app ([McpConnect]): the server's address
/// to add as a connector in the AI app, and a pairing code for its sign-in
/// page. Needs the backup on: the AI reads and writes the backed-up copy,
/// which reaches this phone when it syncs. With it off, the sheet opens Back
/// up & sync above itself, and shows the steps once the lifter is back.
Future<void> showConnectAi(BuildContext context, {McpPairing? pairing}) =>
    showGlassSheet<void>(context, builder: (_) => _ConnectAiSheet(pairing: pairing ?? McpPairing()));

const kConnectAiLabel = 'Connect an AI app';
const kConnectAiDetail = 'Claude, ChatGPT and others plan routines straight into the app';

class _ConnectAiSheet extends StatefulWidget {
  const _ConnectAiSheet({required this.pairing});
  final McpPairing pairing;

  @override
  State<_ConnectAiSheet> createState() => _ConnectAiSheetState();
}

class _ConnectAiSheetState extends State<_ConnectAiSheet> {
  PairingCode? _code;
  String? _error;

  /// The refusal is about the backup (off on the server, or the sign-in
  /// expired): Back up & sync is offered under it.
  bool _errorOpensBackup = false;
  bool _busy = false;

  /// What was just copied ('address' or 'code'): its button shows a tick and
  /// "Copied" for [_copiedFor]. A snackbar would sit behind the sheet.
  String? _copied;
  Timer? _copiedTimer;
  static const _copiedFor = Duration(seconds: 2);

  @override
  void dispose() {
    _copiedTimer?.cancel();
    super.dispose();
  }

  Future<void> _copy(String what, String text, String said) async {
    await Clipboard.setData(ClipboardData(text: text));
    if (!mounted) return;
    HapticFeedback.lightImpact();
    SemanticsService.sendAnnouncement(View.of(context), said, Directionality.of(context));
    setState(() => _copied = what);
    _copiedTimer?.cancel();
    _copiedTimer = Timer(_copiedFor, () {
      if (mounted) setState(() => _copied = null);
    });
  }

  Widget _copyButton(String what, String tooltip, String text, String said) {
    final p = context.palette;
    final done = _copied == what;
    return TextButton.icon(
      onPressed: () => _copy(what, text, said),
      icon: Icon(done ? Icons.check_rounded : Icons.copy_rounded, color: done ? p.successText : null),
      label: Text(done ? tr('Copied') : tr('Copy'),
          style: TextStyle(color: done ? p.successText : null), semanticsLabel: done ? said : tooltip),
    );
  }

  Future<void> _getCode() async {
    final account = context.read<AccountController>();
    setState(() {
      _busy = true;
      _error = null;
      _errorOpensBackup = false;
    });
    try {
      final code = await widget.pairing.request(await account.idToken());
      if (mounted) setState(() => _code = code);
    } on McpPairingException catch (e) {
      if (mounted) {
        setState(() {
          _error = switch (e.error) {
            // This phone has backup on, so the server's copy has no agreement
            // yet: the first backup hasn't got there (offline), or another
            // phone turned backup off.
            McpPairingError.backupOff =>
              tr('Your backup hasn\'t reached the server yet. Open Back up & sync, back up now, then try again.'),
            McpPairingError.signedOut => tr('Your sign-in has expired. Sign in again, then get a code.'),
            McpPairingError.network => tr('Couldn\'t reach the server. Check your connection and try again.'),
            McpPairingError.other => tr('Couldn\'t get a code. Try again.'),
          };
          _errorOpensBackup = e.error == McpPairingError.backupOff || e.error == McpPairingError.signedOut;
        });
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final (ready, status) = context.select<AccountController, (bool, AccountStatus)>((a) => (a.backupEnabled, a.status));
    final code = _code;
    Widget box(Widget child) => Container(
          padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md, vertical: AppSpacing.sm),
          decoration: BoxDecoration(
            color: p.glassFill,
            borderRadius: BorderRadius.circular(AppRadii.sm),
            border: Border.all(color: p.controlBorder),
          ),
          child: child,
        );
    Widget step(int n, String text) => Padding(
          padding: const EdgeInsets.only(bottom: AppSpacing.sm),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            SizedBox(width: 24, child: Text('$n.', style: const TextStyle(fontWeight: FontWeight.w700))),
            Expanded(child: Text(text)),
          ]),
        );
    return SingleChildScrollView(
      child: Material(
        type: MaterialType.transparency,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(tr(kConnectAiLabel), style: Theme.of(context).textTheme.titleLarge),
            const SizedBox(height: 4),
            Text(tr('An AI app that takes connectors (MCP), such as Claude or ChatGPT, can see your routines and recent workouts and make or change routines for you. It can\'t delete anything. Free.'),
                style: context.secondaryText),
            const SizedBox(height: AppSpacing.lg),
            if (!ready) ...[
              // Not an error: a step to take, and the button that takes it.
              Text(tr('The AI app works on your backed-up copy, so backup has to be on. It\'s free.'),
                  style: context.secondaryText),
              // Without the cloud this launch, Back up & sync can't turn it on.
              if (status != AccountStatus.unavailable) ...[
                const SizedBox(height: AppSpacing.md),
                GlassButton(
                  label: status == AccountStatus.needsReauth ? tr('Sign in again') : tr('Turn on backup'),
                  icon: Icons.cloud_sync_outlined,
                  expand: true,
                  onPressed: () => AccountScreen.push(context),
                ),
              ],
            ] else ...[
              step(1, tr('In the AI app, add a custom connector with this address:')),
              box(Row(children: [
                Expanded(
                  child: SelectableText(McpConnect.serverUrl,
                      style: const TextStyle(fontWeight: FontWeight.w600, fontFeatures: [FontFeature.tabularFigures()])),
                ),
                _copyButton('address', tr('Copy the address'), McpConnect.serverUrl, tr('Address copied.')),
              ])),
              const SizedBox(height: AppSpacing.md),
              step(2, tr('When it opens {0}\'s page, get a code here and type it there.', [AppInfo.name])),
              if (code != null) ...[
                box(Row(children: [
                  Expanded(
                    child: Semantics(
                      label: tr('Code {0}', [code.code.split('').join(' ')]),
                      excludeSemantics: true,
                      child: Text(code.code, style: AppType.numeral(32, color: p.textPrimary)),
                    ),
                  ),
                  _copyButton('code', tr('Copy the code'), code.code, tr('Code copied.')),
                ])),
                const SizedBox(height: 4),
                Text(tr('Works once, for 10 minutes.'), style: TextStyle(fontSize: 13, color: p.textSecondary)),
                const SizedBox(height: AppSpacing.sm),
              ],
              if (_error != null) ...[
                InlineError(_error!),
                if (_errorOpensBackup)
                  Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: TextButton(
                      onPressed: () => AccountScreen.push(context),
                      style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
                      child: Text(tr('Open Back up & sync')),
                    ),
                  ),
                const SizedBox(height: AppSpacing.sm),
              ],
              GlassButton(
                label: code == null ? tr('Get a code') : tr('Get a new code'),
                icon: Icons.key_rounded,
                expand: true,
                onPressed: _busy ? null : _getCode,
              ),
              const SizedBox(height: AppSpacing.md),
              step(3, tr('Ask it to plan your routines. They show here after the next sync.')),
            ],
          ],
        ),
      ),
    );
  }
}
