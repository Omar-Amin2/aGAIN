import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../config/app_info.dart';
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
/// which reaches this phone when it syncs.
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
  bool _busy = false;

  Future<void> _copy(String text, String said) async {
    await Clipboard.setData(ClipboardData(text: text));
    if (mounted) showSnack(context, said);
  }

  Future<void> _getCode() async {
    final account = context.read<AccountController>();
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final code = await widget.pairing.request(await account.idToken());
      if (mounted) setState(() => _code = code);
    } on McpPairingException catch (e) {
      if (mounted) {
        setState(() => _error = switch (e.error) {
              McpPairingError.backupOff => tr('Your backup is off. Turn it on in Settings › Backup, then try again.'),
              McpPairingError.signedOut => tr('Sign in again in Settings › Backup, then try again.'),
              McpPairingError.network => tr('Couldn\'t reach the server. Check your connection and try again.'),
              McpPairingError.other => tr('Couldn\'t get a code. Try again.'),
            });
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final ready = context.select<AccountController, bool>((a) => a.backupEnabled);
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
              InlineError(tr('Turn on backup first (Settings › Backup): the AI app works on your backed-up copy, which reaches this phone when it syncs.')),
            ] else ...[
              step(1, tr('In the AI app, add a custom connector with this address:')),
              box(Row(children: [
                Expanded(
                  child: SelectableText(McpConnect.serverUrl,
                      style: const TextStyle(fontWeight: FontWeight.w600, fontFeatures: [FontFeature.tabularFigures()])),
                ),
                IconButton(
                  tooltip: 'Copy the address',
                  icon: const Icon(Icons.copy_rounded),
                  onPressed: () => _copy(McpConnect.serverUrl, 'Address copied.'),
                ),
              ])),
              const SizedBox(height: AppSpacing.md),
              step(2, tr('When it opens {0}\'s page, get a code here and type it there.', [AppInfo.name])),
              if (code != null) ...[
                box(Row(children: [
                  Expanded(
                    child: Semantics(
                      label: 'Code ${code.code.split('').join(' ')}',
                      excludeSemantics: true,
                      child: Text(code.code, style: AppType.numeral(32, color: p.textPrimary)),
                    ),
                  ),
                  IconButton(
                    tooltip: 'Copy the code',
                    icon: const Icon(Icons.copy_rounded),
                    onPressed: () => _copy(code.code, 'Code copied.'),
                  ),
                ])),
                const SizedBox(height: 4),
                Text(tr('Works once, for 10 minutes.'), style: TextStyle(fontSize: 13, color: p.textSecondary)),
                const SizedBox(height: AppSpacing.sm),
              ],
              if (_error != null) ...[
                InlineError(_error!),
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
