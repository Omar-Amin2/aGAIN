import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../services/billing/entitlements.dart';
import '../services/upsell_policy.dart';
import '../state/pro_controller.dart';
import '../theme/app_palette.dart';
import '../theme/app_theme.dart';
import 'glass.dart';
import 'pro_gate.dart';
import '../l10n/l10n.dart';

/// Where Pro stands for this lifter, in a few words: Pro (a trial, a
/// payment problem, for life), early access while Pro isn't on sale, or
/// null without Pro once it is (nothing to say but the offer).
///
/// The owner (18 Oct) tested a build that doesn't sell Pro and couldn't
/// tell whether Pro was working. Early access says "free for now", not "all
/// features on": until sales open only [EarlyAccess]'s features are free,
/// and Pro's own (blocks, gym profiles) stay out of sight.
String? proStatusText(ProController pro) => switch (pro.source) {
  ProSource.lifetime => tr('Pro · for life'),
  ProSource.subscription when pro.billingIssue => tr('Pro · payment problem'),
  ProSource.subscription when pro.inTrial => tr('Pro · free trial'),
  ProSource.subscription => tr('Pro · active'),
  ProSource.none when !pro.salesOpen => tr('Early access · free for now'),
  ProSource.none => null,
};

/// Home's one line about Pro (owner, 18 Oct: it replaced a card that took
/// the top of Home): the PRO tag, a few words, a chevron to the Pro screen.
///
/// What it says, in one line on a phone: early access while Pro isn't on
/// sale (as the Pro screen's [ProStatusLine]), "See what Pro adds" without
/// it, the trial's end or a payment problem with a
/// subscription. Nothing for a lifetime owner or a subscriber with nothing
/// to fix: it would add nothing. Without Pro it waits out the quiet first
/// launches ([UpsellPolicy.inQuietLaunches]), as Trends' Insights+ row does:
/// a fresh install's tabs say nothing about Pro.
///
/// It can be hidden (owner, 19 Oct: a line that always shows wears thin).
/// Hiding keeps that kind of line ([kindFor]) away for good; the row comes
/// back only when it has something new to say (sales open, a trial, early
/// access ending). A payment problem can't be hidden: it costs the lifter
/// their Pro. Settings' Pro line ([proSettingsText]) stays the way in.
class ProHomeRow extends StatefulWidget {
  const ProHomeRow({super.key, this.margin = EdgeInsets.zero});

  /// Space around the row, only while it shows.
  final EdgeInsetsGeometry margin;

  /// What the row says, or null when it doesn't show.
  static String? textFor(ProController pro) {
    final store = pro.store;
    return switch (pro.source) {
      ProSource.lifetime => null,
      ProSource.subscription when pro.billingIssue => tr('Payment problem: update your payment method'),
      ProSource.subscription when pro.inTrial && (store?.willRenew ?? false) && store?.expiresAt != null =>
        tr('Free trial until {0}', [DateFormat.MMMd().format(store!.expiresAt!)]),
      ProSource.subscription => null,
      ProSource.none when pro.upsell.inQuietLaunches => null,
      ProSource.none when !pro.salesOpen => tr('Early access · free for now'),
      ProSource.none => tr('See what Pro adds'),
    };
  }

  /// Which line [textFor] says, for hiding it: `payment`, `trial`, `early`
  /// or `upsell`; null when the row doesn't show.
  static String? kindFor(ProController pro) {
    if (textFor(pro) == null) return null;
    if (pro.source == ProSource.subscription) return pro.billingIssue ? 'payment' : 'trial';
    return pro.salesOpen ? 'upsell' : 'early';
  }

  /// Whether the row shows: it has a line, and the lifter hasn't hidden
  /// that kind of line (a payment problem always shows).
  static bool showsFor(ProController pro) {
    final kind = kindFor(pro);
    return kind != null && (kind == 'payment' || pro.upsell.homeRowHidden != kind);
  }

  @override
  State<ProHomeRow> createState() => _ProHomeRowState();
}

class _ProHomeRowState extends State<ProHomeRow> {
  Future<void> _hide(ProController pro, String kind) async {
    await pro.upsell.hideHomeRow(kind);
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final pro = context.watch<ProController>();
    final text = ProHomeRow.textFor(pro);
    final kind = ProHomeRow.kindFor(pro);
    if (text == null || kind == null || !ProHomeRow.showsFor(pro)) return const SizedBox.shrink();
    final margin = widget.margin;
    final p = context.palette;
    return Padding(
      padding: margin,
      child: GlassPanel(
        // The hide button's 48 dp sets the height; the line stays one line.
        padding: EdgeInsetsDirectional.fromSTEB(
            AppSpacing.lg, 0, kind == 'payment' ? AppSpacing.sm : 0, 0),
        onTap: () => ProGate.open(context, from: UpsellPlace.home),
        child: ConstrainedBox(
          // A 48 dp tap target.
          constraints: const BoxConstraints(minHeight: 48),
          child: Row(
            children: [
              const ProBadge(alsoForPro: true),
              const SizedBox(width: AppSpacing.md),
              Expanded(
                child: Text(
                  text,
                  style: TextStyle(
                    color: pro.billingIssue ? p.accentText : p.textPrimary,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              Icon(Icons.chevron_right_rounded, color: p.textTertiary),
              if (kind != 'payment')
                IconButton(
                  onPressed: () => _hide(pro, kind),
                  tooltip: tr('Hide'),
                  icon: Icon(Icons.close_rounded, size: 20, color: p.textTertiary),
                  constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Pro's line in Settings' first card (owner, 22 Oct, in place of the row
/// with the sweeping border): where Pro stands, as Home's row says it
/// ([proStatusText]), or "See what Pro adds" without it. Shown from the
/// first launch: it is the lifter's own tap in Settings, which always may
/// open Pro (roadmap §5.3).
String proSettingsText(ProController pro) => proStatusText(pro) ?? tr('See what Pro adds');
