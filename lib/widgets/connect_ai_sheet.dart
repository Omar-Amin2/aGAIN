import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../config/app_info.dart';
import '../config/pro_features.dart';
import '../screens/settings_screen.dart';
import '../services/cloud/mcp_pairing.dart';
import '../services/upsell_policy.dart';
import '../state/account_controller.dart';
import '../state/pro_controller.dart';
import '../theme/app_palette.dart';
import '../theme/app_theme.dart';
import 'buttons.dart';
import 'common.dart';
import 'glass.dart';
import 'pro_gate.dart';
import '../l10n/l10n.dart';

/// The AI apps Plan with AI walks through by name: where each keeps its
/// connectors differs, and the first step says where (owner, 18 Oct: "the
/// whole flow made easier ... obvious next action"). [other] is any app
/// that takes MCP connectors.
enum AiApp {
  claude('Claude'),
  chatGpt('ChatGPT'),
  other('Other');

  const AiApp(this._label);
  final String _label;

  /// Brand names stay as they are; "Other" is translated.
  String get label => this == AiApp.other ? tr(_label) : _label;
}

/// What the lifter can ask once connected, to copy into the AI app: a
/// first message that works as it is ({0} is the app's name).
const kAiFirstAsk = 'Plan me a 3-day full-body program in {0}.';

/// Plan with AI's "Connect an app" ([McpConnect]): the server's address to
/// add as a connector in the AI app, and the pairing code its sign-in page
/// asks for. Needs the backup on: the AI reads and writes the backed-up
/// copy, which reaches this phone when it syncs (on coming back to the app).
/// With it off, one button opens Back up & sync above, and the steps show
/// once the lifter is back.
///
/// The code is asked for as soon as the steps show, and again when it runs
/// out (owner, 18 Oct: fewer steps): the lifter never taps "Get a code" and
/// never types one that has expired. It used to be a sheet of its own under
/// Settings › Data; now it is one way in Plan with AI.
///
/// Pro ([ProFeature.aiConnect], owner 18 Oct), with an [EarlyAccessBadge]
/// while it is free for now. Without Pro once Pro is on sale
/// ([ProController.aiConnectUsable] off), or when the server refuses
/// ([McpPairingError.proRequired]), what Pro adds shows in place of the
/// steps and no code is asked for. Buying Pro here brings the code. An AI
/// app connected while it was free stops working without Pro too (the
/// server's check), and works again once Pro is back.
class ConnectAiPanel extends StatefulWidget {
  const ConnectAiPanel({super.key, this.pairing, this.place = UpsellPlace.settings});

  /// The server's pairing endpoint; tests pass one with a fake client.
  final McpPairing? pairing;

  /// Where Plan with AI is open, for the way to Pro.
  final UpsellPlace place;

  @override
  State<ConnectAiPanel> createState() => _ConnectAiPanelState();
}

class _ConnectAiPanelState extends State<ConnectAiPanel> {
  late final McpPairing _pairing = widget.pairing ?? McpPairing();
  AiApp _app = AiApp.claude;
  PairingCode? _code;
  String? _error;

  /// The refusal is about the backup (off on the server) or sign-in (expired):
  /// Backup & data or Account is offered under it.
  bool _errorOpensBackup = false;
  bool _errorOpensAccount = false;
  bool _busy = false;

  /// The server said this account needs Pro to connect (this phone thought
  /// it had Pro, but the server hasn't seen it yet).
  bool _proRequired = false;

  /// A code was asked for again once this phone had Pro, or Pro was already
  /// here when the server refused: a server that still says no (the store
  /// not caught up) then waits for Try again.
  bool _askedWithPro = false;

  /// A code was asked for by itself since the steps showed (or since the
  /// last one ran out): a refusal then waits for Try again, not a loop.
  bool _asked = false;

  /// Ends [_code] when it runs out, and asks for the next one.
  Timer? _expiry;

  /// What was just copied ('address', 'code' or 'ask'): its button shows a
  /// tick and "Copied" for [_copiedFor]. A snackbar would sit behind the
  /// sheet.
  String? _copied;
  Timer? _copiedTimer;
  static const _copiedFor = Duration(seconds: 2);

  @override
  void dispose() {
    _expiry?.cancel();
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
    _asked = true;
    _expiry?.cancel();
    setState(() {
      _busy = true;
      _error = null;
      _errorOpensBackup = false;
      _errorOpensAccount = false;
    });
    try {
      final code = await _pairing.request(await account.idToken());
      if (!mounted) return;
      setState(() {
        _code = code;
        _proRequired = false;
      });
      // A code that has run out is replaced, not shown: the sign-in page
      // would only refuse it.
      _expiry = Timer(code.expiresAt.difference(DateTime.now()), () {
        if (!mounted) return;
        setState(() => _code = null);
        _getCode();
      });
    } on McpPairingException catch (e) {
      if (mounted) {
        setState(() {
          _code = null;
          _proRequired = e.error == McpPairingError.proRequired;
          // Refused with Pro already here: asking again waits for Try again.
          if (_proRequired) _askedWithPro = context.read<ProController>().isPro;
          _error = switch (e.error) {
            // This phone has backup on, so the server's copy has no agreement
            // yet: the first backup hasn't got there (offline), or another
            // phone turned backup off.
            McpPairingError.backupOff =>
              tr('Your backup hasn\'t reached the server yet. Open Back up & sync, back up now, then try again.'),
            McpPairingError.signedOut => tr('Your sign-in has expired. Sign in again, then try again.'),
            McpPairingError.network => tr('Couldn\'t reach the server. Check your connection and try again.'),
            // Shown as what Pro adds, not as an error.
            McpPairingError.proRequired => null,
            McpPairingError.proUnknown => tr('Couldn\'t check your Pro just now. Try again in a minute.'),
            McpPairingError.other => tr('Couldn\'t get a code. Try again.'),
          };
          _errorOpensBackup = e.error == McpPairingError.backupOff;
          _errorOpensAccount = e.error == McpPairingError.signedOut;
        });
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Step 1, where [_app] keeps its connectors.
  String get _whereToAdd => switch (_app) {
        AiApp.claude => tr('In Claude, open Settings › Connectors and tap Add custom connector.'),
        AiApp.chatGpt => tr('In ChatGPT, open Settings › Apps & Connectors and create a connector. It may ask you to turn on developer mode first.'),
        AiApp.other => tr('In your AI app, add a custom connector (it may say MCP server).'),
      };

  /// Under step 1: what trips people up in [_app].
  String? get _whereToAddNote => switch (_app) {
        AiApp.claude => tr('On a phone, add it at claude.ai in the browser; the Claude app then has it too.'),
        AiApp.chatGpt => tr('Connectors are added on chatgpt.com in a browser.'),
        AiApp.other => null,
      };

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final (ready, status) = context.select<AccountController, (bool, AccountStatus)>((a) => (a.backupEnabled, a.status));
    final code = _code;
    final (isPro, usable) = context.select<ProController, (bool, bool)>((p) => (p.isPro, p.aiConnectUsable));
    if (_proRequired && isPro && !_busy && !_askedWithPro) {
      // Bought Pro from the panel below: the code comes now.
      _askedWithPro = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _proRequired && !_busy) _getCode();
      });
    }
    if (ready && usable && !_asked) {
      // Back from turning backup on, or the steps' first showing.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && !_asked) _getCode();
      });
    }
    Widget box(Widget child) => Container(
          padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md, vertical: AppSpacing.sm),
          decoration: BoxDecoration(
            color: p.glassFill,
            borderRadius: BorderRadius.circular(AppRadii.sm),
            border: Border.all(color: p.controlBorder),
          ),
          child: child,
        );
    Widget step(int n, String text, {String? note}) => Padding(
          padding: const EdgeInsets.only(bottom: AppSpacing.sm),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            SizedBox(width: 24, child: Text('$n.', style: const TextStyle(fontWeight: FontWeight.w700))),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(text),
                if (note != null) ...[
                  const SizedBox(height: 2),
                  Text(note, style: TextStyle(fontSize: 13, color: p.textSecondary)),
                ],
              ]),
            ),
          ]),
        );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Align(alignment: AlignmentDirectional.centerStart, child: EarlyAccessBadge()),
        const SizedBox(height: AppSpacing.sm),
        Text(tr('Claude, ChatGPT and other AI apps that take connectors see your programs and recent '
                'workouts, make or change days and file them into programs right in the app. They delete a '
                'day only once you say yes.'),
            style: context.secondaryText),
        const SizedBox(height: AppSpacing.lg),
        if (!ready) ...[
          // Not an error: a step to take, and the button that takes it.
          Text(tr('The AI app works on your backed-up copy, so backup has to be on. Backup is free.'),
              style: context.secondaryText),
          // Without the cloud this launch, Back up & sync can't turn it on.
          if (status != AccountStatus.unavailable) ...[
            const SizedBox(height: AppSpacing.md),
            PrimaryButton(
              label: status == AccountStatus.needsReauth ? tr('Sign in again') : tr('Turn on backup'),
              icon: Icons.cloud_sync_outlined,
              onPressed: () => SettingsScreen.openGroup(
                context,
                status == AccountStatus.needsReauth ? SettingsGroup.account : SettingsGroup.data,
              ),
            ),
          ],
        ] else if (!usable) ...[
          ProLockedPanel(feature: ProFeature.aiConnect, place: widget.place),
        ] else if (_proRequired) ...[
          // Local Pro is active (or early access), but the server hasn't caught up yet.
          GlassPanel(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  tr('Checking your Pro status…'),
                  style: TextStyle(color: p.textPrimary, fontSize: 17, fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: AppSpacing.xs),
                Text(
                  tr('Your Pro access is still syncing with the server. Try again in a moment.'),
                  style: TextStyle(color: p.textSecondary, height: 1.35),
                ),
                const SizedBox(height: AppSpacing.md),
                GlassButton(
                  label: tr('Try again'),
                  icon: Icons.refresh_rounded,
                  expand: true,
                  onPressed: _busy ? null : _getCode,
                ),
              ],
            ),
          ),
        ] else ...[
          GlassSegmented<AiApp>(
            values: AiApp.values,
            selected: _app,
            labelOf: (a) => a.label,
            onChanged: (a) => setState(() => _app = a),
          ),
          const SizedBox(height: AppSpacing.md),
          step(1, _whereToAdd, note: _whereToAddNote),
          step(2, tr('Paste this address and add it:')),
          box(Row(children: [
            Expanded(
              child: SelectableText(McpConnect.serverUrl,
                  style: const TextStyle(fontWeight: FontWeight.w600, fontFeatures: [FontFeature.tabularFigures()])),
            ),
            _copyButton('address', tr('Copy the address'), McpConnect.serverUrl, tr('Address copied.')),
          ])),
          const SizedBox(height: AppSpacing.md),
          step(3, tr('Tap Connect. When {0}\'s page opens, type this code:', [AppInfo.name])),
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
            Text(tr('Works once. A new one shows here when it runs out.'),
                style: TextStyle(fontSize: 13, color: p.textSecondary)),
          ] else if (_busy)
            box(
              Semantics(
                liveRegion: true,
                label: tr('Generating pairing code…'),
                excludeSemantics: true,
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: AppSpacing.sm),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      const SizedBox.square(dimension: 20, child: CircularProgressIndicator.adaptive()),
                      const SizedBox(width: AppSpacing.sm),
                      Flexible(
                        child: Text(
                          tr('Generating pairing code…'),
                          style: context.secondaryText,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          if (_error != null) ...[
            InlineError(_error!),
            Wrap(spacing: AppSpacing.sm, children: [
              TextButton(
                onPressed: _busy ? null : _getCode,
                style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
                child: Text(tr('Try again')),
              ),
              if (_errorOpensBackup || _errorOpensAccount)
                TextButton(
                  onPressed: () => SettingsScreen.openGroup(
                    context,
                    _errorOpensAccount ? SettingsGroup.account : SettingsGroup.data,
                  ),
                  style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
                  child: Text(tr('Open Back up & sync')),
                ),
            ]),
          ],
          const SizedBox(height: AppSpacing.md),
          step(4, tr('Then ask it for a plan, for example:'),
              note: tr('Your days show up in Programs on their own within seconds.')),
          box(Row(children: [
            Expanded(child: Text(tr(kAiFirstAsk, [AppInfo.name]), style: const TextStyle(fontStyle: FontStyle.italic))),
            _copyButton('ask', tr('Copy the request'), tr(kAiFirstAsk, [AppInfo.name]), tr('Request copied.')),
          ])),
        ],
      ],
    );
  }
}
