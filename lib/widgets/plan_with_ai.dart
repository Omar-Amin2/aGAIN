import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../services/cloud/mcp_pairing.dart';
import '../services/upsell_policy.dart';
import '../state/account_controller.dart';
import '../state/pro_controller.dart';
import '../theme/app_theme.dart';
import 'ask_ai_sheet.dart';
import 'common.dart';
import 'connect_ai_sheet.dart';
import 'glass.dart';
import 'routine_share_sheets.dart';
import '../l10n/l10n.dart';

/// Plan with AI's labels, for its entry points and tests.
const kPlanWithAiLabel = 'Plan with AI';
const kPlanWithAiDetail = 'Claude, ChatGPT or another AI plans your programs';

/// The two ways an AI plans routines for the lifter.
enum PlanWithAiWay {
  /// The AI app connects to the app's MCP server ([ConnectAiPanel]):
  /// routines go straight in, and it can see the lifter's history.
  connect('Connect an app'),

  /// Any chat AI, through a prompt and its pasted answer ([AskAiPanel]).
  paste('Copy & paste');

  const PlanWithAiWay(this._label);
  final String _label;

  String get label => tr(_label);
}

/// "Plan with AI" (owner, 18 Oct: out of Settings › Your data, "moved ... to
/// a better place", "fewer steps, clearer wording, obvious next action"):
/// one place for both ways an AI plans routines, from Routines › Create and
/// from its own Settings page ([PlanWithAiSection]). They were two rows in
/// Your data (Ask your AI, Connect an AI app), next to backups and the
/// erase, where nobody looking to plan a workout would look.
///
/// It opens on Connect an app when backup is on (nothing else to set up,
/// and routines go straight in) and the lifter may connect as far as this
/// phone knows ([ProController.aiConnectUsable]), else on Copy & paste,
/// which needs no account and is free; the switch at the top changes way.
/// Without the server ([McpConnect.enabled] off), only Copy & paste.
///
/// Connect an app is Pro (owner, 18 Oct; [ConnectAiPanel]); Copy & paste
/// isn't. [place] is where it opened, for the way to Pro: Routines › Create.
Future<void> showPlanWithAi(
  BuildContext context, {
  PlanWithAiWay? way,
  McpPairing? pairing,
  UpsellPlace place = UpsellPlace.routines,
}) async {
  final answer = await showGlassSheet<String>(
    context,
    builder: (sheet) => SingleChildScrollView(
      child: Material(
        type: MaterialType.transparency,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(tr(kPlanWithAiLabel), style: Theme.of(sheet).textTheme.titleLarge),
            const SizedBox(height: AppSpacing.md),
            PlanWithAi(way: way, pairing: pairing, place: place, onAnswer: (text) => Navigator.pop(sheet, text)),
          ],
        ),
      ),
    ),
  );
  // Add a shared routine opens once the sheet is gone, not above it.
  if (answer != null && context.mounted) await showAddSharedRoutine(context, text: answer);
}

/// Settings › Connections › Plan with AI: the same as the sheet, on its page.
class PlanWithAiSection extends StatelessWidget {
  const PlanWithAiSection({super.key, this.pairing});
  final McpPairing? pairing;

  @override
  Widget build(BuildContext context) => GlassPanel(
        child: Material(
          type: MaterialType.transparency,
          child: PlanWithAi(
            pairing: pairing,
            place: UpsellPlace.settings,
            onAnswer: (text) => showAddSharedRoutine(context, text: text),
          ),
        ),
      );
}

/// The switch between the two ways, and the way picked.
class PlanWithAi extends StatefulWidget {
  const PlanWithAi({super.key, this.way, this.pairing, this.place = UpsellPlace.settings, required this.onAnswer});

  /// The way to open on; null picks by the backup (see [showPlanWithAi]).
  final PlanWithAiWay? way;
  final McpPairing? pairing;

  /// Where it shows, for Connect an app's way to Pro.
  final UpsellPlace place;

  /// Copy & paste's answer, holding a plan.
  final ValueChanged<String> onAnswer;

  @override
  State<PlanWithAi> createState() => _PlanWithAiState();
}

class _PlanWithAiState extends State<PlanWithAi> {
  late PlanWithAiWay _way = !McpConnect.enabled
      ? PlanWithAiWay.paste
      : widget.way ??
          (context.read<AccountController>().backupEnabled && context.read<ProController>().aiConnectUsable
              ? PlanWithAiWay.connect
              : PlanWithAiWay.paste);

  @override
  Widget build(BuildContext context) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (McpConnect.enabled) ...[
            GlassSegmented<PlanWithAiWay>(
              values: PlanWithAiWay.values,
              selected: _way,
              labelOf: (w) => w.label,
              onChanged: (w) => setState(() => _way = w),
            ),
            const SizedBox(height: AppSpacing.md),
          ],
          switch (_way) {
            PlanWithAiWay.connect => ConnectAiPanel(pairing: widget.pairing, place: widget.place),
            PlanWithAiWay.paste => AskAiPanel(onAnswer: widget.onAnswer),
          },
        ],
      );
}
