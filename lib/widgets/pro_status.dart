import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../config/app_info.dart';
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

/// The top of the Pro screen: the PRO tag, and [proStatusText] beside it
/// when there is one.
class ProStatusLine extends StatelessWidget {
  const ProStatusLine({super.key});

  @override
  Widget build(BuildContext context) {
    final pro = context.watch<ProController>();
    final status = proStatusText(pro);
    final p = context.palette;
    return MergeSemantics(
      child: Wrap(
        spacing: AppSpacing.sm,
        runSpacing: AppSpacing.xs,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          const ProBadge(alsoForPro: true),
          if (status != null)
            Text(
              status,
              style: TextStyle(
                color: pro.billingIssue ? p.accentText : p.textSecondary,
                fontSize: 13,
                fontWeight: FontWeight.w600,
              ),
            ),
        ],
      ),
    );
  }
}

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
/// their Pro. Settings' row ([ProSettingsRow]) stays the way in.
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

/// Settings' first row, the main way into the Pro screen (owner, 18 Oct:
/// "stand out and feel premium"): the PRO tag, "aGAIN Pro" and where Pro
/// stands, as Home's row says it ([proStatusText], or "See what Pro adds"
/// without Pro once it is on sale), inside a border of plate reds that
/// sweeps slowly round the row: [turns] turns each time Settings opens,
/// then still (a border that never stops pulls the eye from every other
/// setting, and keeps the GPU awake).
///
/// One controller, and only the border repaints ([_SweepBorder] listens to
/// it; the row itself is built once). With reduced motion
/// ([MediaQuery.disableAnimationsOf], [MediaQuery.accessibleNavigationOf])
/// the border stands still. Shown from the first launch: it is the
/// lifter's own tap in Settings, which always may open Pro (roadmap §5.3).
class ProSettingsRow extends StatefulWidget {
  const ProSettingsRow({super.key});

  /// One turn of the border, and how many it makes.
  static const period = Duration(seconds: 6);
  static const turns = 3;

  /// What the row says under its title.
  static String textFor(ProController pro) => proStatusText(pro) ?? tr('See what Pro adds');

  @override
  State<ProSettingsRow> createState() => _ProSettingsRowState();
}

class _ProSettingsRowState extends State<ProSettingsRow> with SingleTickerProviderStateMixin {
  /// 0 to [ProSettingsRow.turns]; the border's angle is its fraction.
  late final _turn = AnimationController(
    vsync: this,
    upperBound: ProSettingsRow.turns.toDouble(),
    duration: ProSettingsRow.period * ProSettingsRow.turns,
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final still = MediaQuery.disableAnimationsOf(context) || MediaQuery.accessibleNavigationOf(context);
    if (still) {
      _turn.stop();
    } else if (!_turn.isAnimating && _turn.value == 0) {
      _turn.forward();
    }
  }

  @override
  void dispose() {
    _turn.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final pro = context.watch<ProController>();
    final p = context.palette;
    return CustomPaint(
      foregroundPainter: _SweepBorder(
        turn: _turn,
        colors: [p.proTagEdge, PlateColors.red, p.proTagText, PlateColors.red, p.proTagEdge],
        radius: AppRadii.lg,
      ),
      child: GlassPanel(
        strong: true,
        borderColor: Colors.transparent,
        padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg, vertical: AppSpacing.md),
        onTap: () => ProGate.open(context, from: UpsellPlace.settings),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 48),
          child: Row(
            children: [
              const ProBadge(alsoForPro: true),
              const SizedBox(width: AppSpacing.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      tr('{0} Pro', [AppInfo.name]),
                      style: TextStyle(color: p.textPrimary, fontWeight: FontWeight.w700, fontSize: 16),
                    ),
                    Text(
                      ProSettingsRow.textFor(pro),
                      style: TextStyle(color: pro.billingIssue ? p.accentText : p.textSecondary),
                    ),
                  ],
                ),
              ),
              ExcludeSemantics(child: Icon(Icons.chevron_right_rounded, color: p.textSecondary)),
            ],
          ),
        ),
      ),
    );
  }
}

/// A 1.5 dp rounded outline in [colors], swept round by [turn] (a turn per
/// whole number): a still gradient while [turn] isn't running.
class _SweepBorder extends CustomPainter {
  _SweepBorder({required this.turn, required this.colors, required this.radius}) : super(repaint: turn);

  final Animation<double> turn;
  final List<Color> colors;
  final double radius;

  static const width = 1.5;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = width
      ..shader = SweepGradient(
        colors: colors,
        transform: GradientRotation(turn.value * 2 * math.pi),
      ).createShader(rect);
    canvas.drawRRect(RRect.fromRectAndRadius(rect.deflate(width / 2), Radius.circular(radius - width / 2)), paint);
  }

  @override
  bool shouldRepaint(_SweepBorder old) => old.colors != colors || old.radius != radius;
}
