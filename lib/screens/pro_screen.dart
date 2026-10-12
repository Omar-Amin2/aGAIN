import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../config/pricing.dart';
import '../config/pro_features.dart';
import '../services/billing/billing.dart';
import '../services/billing/entitlements.dart';
import '../services/upsell_policy.dart';
import '../state/pro_controller.dart';
import '../theme/app_palette.dart';
import '../theme/app_theme.dart';
import '../widgets/barbell.dart';
import '../widgets/buttons.dart';
import '../widgets/common.dart';
import '../widgets/glass.dart';
import '../widgets/pro_gate.dart';
import 'free_promise_screen.dart';

/// Pro: what it adds, what stays free, the plans with the store's own
/// prices, the free 14-day preview, restore and manage.
///
/// Honest by construction (roadmap §5): it lists the free line in full,
/// marks features that haven't shipped, shows prices only as the store
/// gives them (offline: "connect to see prices", never a stale price), and
/// the preview needs no card and can't turn into a charge.
///
/// Opened only by the user ([UpsellPolicy.mayOpenProScreen]): a Pro badge
/// pushes it with `{'feature': name}` as the route arguments, Settings
/// without.
class ProScreen extends StatefulWidget {
  const ProScreen({super.key, this.openUrl});

  static const routeName = '/pro';

  /// Opens the store's subscription page; tests pass a fake.
  final Future<bool> Function(Uri url)? openUrl;

  static Route<void> route({ProFeature? feature}) => MaterialPageRoute<void>(
    settings: RouteSettings(
      name: routeName,
      arguments: feature == null ? null : {'feature': feature.name},
    ),
    builder: (_) => const ProScreen(),
  );

  static Future<void> push(BuildContext context, {ProFeature? feature}) =>
      Navigator.of(context).push(route(feature: feature));

  @override
  State<ProScreen> createState() => _ProScreenState();
}

class _ProScreenState extends State<ProScreen> {
  ProPlan _selected = ProPlan.yearly;
  var _showPrepaid = false;

  @override
  void initState() {
    super.initState();
    final pro = context.read<ProController>();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      pro.clearMessages();
      pro.loadOffers();
      // A failed renewal is worth telling here, where nobody is training.
      pro.showStoreMessages(place: UpsellPlace.settings);
    });
  }

  ProFeature? _featureArg(BuildContext context) {
    final args = ModalRoute.of(context)?.settings.arguments;
    return args is Map ? ProFeature.byName(args['feature']) : null;
  }

  bool get _ios => Theme.of(context).platform == TargetPlatform.iOS;
  String get _store => _ios ? 'the App Store' : 'Google Play';

  Future<void> _openManage() async {
    final pro = context.read<ProController>();
    final messenger = ScaffoldMessenger.of(context);
    final url = await pro.managementUrl();
    final open = widget.openUrl ?? (u) => launchUrl(u, mode: LaunchMode.externalApplication);
    var ok = false;
    try {
      ok = await open(url);
    } catch (_) {
      ok = false;
    }
    if (!ok) _snack(messenger, 'Open $_store to manage your subscription.');
  }

  Future<void> _buy(PlanOffer offer) async {
    final pro = context.read<ProController>();
    await pro.buy(offer);
    if (mounted) await _tellNotice(pro);
  }

  Future<void> _restore() async {
    final pro = context.read<ProController>();
    await pro.restore();
    if (mounted) await _tellNotice(pro);
  }

  Future<void> _preview() async {
    final pro = context.read<ProController>();
    await pro.startPreview();
    if (mounted) await _tellNotice(pro);
  }

  Future<void> _tellNotice(ProController pro) async {
    final notice = pro.notice;
    if (notice == null) return;
    if (notice == ProNotice.cancelOldSubscription) {
      final manage = await confirmDialog(
        context,
        title: 'Cancel your subscription',
        message:
            "You have Pro for life now, but your subscription still renews. Cancel it in "
            "$_store so you aren't charged again.",
        confirmLabel: 'Manage subscription',
        destructive: false,
      );
      if (manage && mounted) await _openManage();
      return;
    }
    if (!mounted) return;
    final text = switch (notice) {
      ProNotice.purchased => 'Welcome to Pro. Thank you!',
      ProNotice.restored => 'Purchases restored.',
      ProNotice.nothingToRestore =>
        'No purchases found for this ${_ios ? 'Apple ID' : 'Google account'}.',
      ProNotice.pending => 'Payment pending. Pro unlocks when $_store confirms it.',
      ProNotice.previewStarted =>
        'Pro preview started. It ends on ${_date(pro.previewEndsAt)}, with nothing to cancel.',
      ProNotice.previewAlreadyUsed => 'This account has already used its free preview.',
      ProNotice.cancelOldSubscription => '',
    };
    _snack(ScaffoldMessenger.of(context), text);
  }

  static String _date(DateTime? d) => d == null ? '' : DateFormat.yMMMd().format(d);

  /// One sentence per failure; null shows nothing.
  String _messageFor(BillingErrorCode code, {required bool testStore}) => switch (code) {
    BillingErrorCode.network => 'Connect to the internet to see prices and buy.',
    BillingErrorCode.storeUnavailable =>
      testStore
          ? "Purchases aren't available in this version of the app."
          : 'Purchases need $_store on this phone.',
    BillingErrorCode.storeProblem => '$_store had a problem. Try again in a moment.',
    BillingErrorCode.notAllowed =>
      "This ${_ios ? 'Apple ID' : 'Google account'} can't make purchases.",
    BillingErrorCode.alreadyOwned => 'You already own this. Tap Restore purchases.',
    BillingErrorCode.productUnavailable => "This plan isn't available right now.",
    BillingErrorCode.notConfigured => "Purchases aren't set up yet. Try again later.",
    BillingErrorCode.unknown => 'Something went wrong. Try again.',
  };

  @override
  Widget build(BuildContext context) {
    final pro = context.watch<ProController>();
    final feature = _featureArg(context);
    final source = pro.source;
    return GlassScaffold(
      appBar: AppBar(title: const Text('Pro')),
      body: ListView(
        padding: const EdgeInsets.only(top: AppSpacing.sm, bottom: AppSpacing.xxl),
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (source == ProSource.none) ...[
                  const _Intro(),
                  if (feature != null) ...[
                    const SizedBox(height: AppSpacing.md),
                    _FeatureHighlight(feature: feature),
                  ],
                ] else
                  _StatusPanel(store: _store, onManage: _openManage),
                if (pro.simulatesSales) ...[
                  const SizedBox(height: AppSpacing.md),
                  const _Note(
                    icon: Icons.science_outlined,
                    text: 'Test store: purchases here are simulated and nothing is charged.',
                  ),
                ] else if (!pro.salesOpen) ...[
                  const SizedBox(height: AppSpacing.md),
                  const _Note(
                    icon: Icons.construction_rounded,
                    text:
                        "Pro isn't on sale yet: its features are still being built. "
                        'Until then, the Pro features below marked free for now are yours to use.',
                  ),
                ],
                const SectionLabel('What Pro adds'),
                for (final f in ProFeature.values) ...[
                  _FeatureRow(feature: f, highlighted: f == feature),
                  const SizedBox(height: AppSpacing.sm),
                ],
                const SectionLabel(EarlyAccess.badge),
                Text(EarlyAccess.intro, style: context.secondaryText),
                const SizedBox(height: AppSpacing.sm),
                for (final (what, detail) in EarlyAccess.areas) ...[
                  _EarlyRow(what: what, detail: detail),
                  const SizedBox(height: AppSpacing.sm),
                ],
                Text(
                  'Also in Pro: live sync between several phones and progress-photo backup, '
                  'and later an AI coach with a monthly allowance (lifetime included).',
                  style: TextStyle(color: context.palette.textSecondary, fontSize: 13),
                ),
                if (source != ProSource.lifetime) ...[const SectionLabel('Plans'), _plans(pro)],
                if (!pro.hasPurchase) _previewSection(pro),
                const SectionLabel(FreePromise.headline),
                const FreePromisePanel(),
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton.icon(
                    onPressed: () => FreePromiseScreen.push(context),
                    style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
                    icon: const Icon(Icons.verified_user_outlined, size: 18),
                    label: const Text('The free promise on its own page'),
                  ),
                ),
                const SizedBox(height: AppSpacing.sm),
                Center(
                  child: TextButton(
                    onPressed: pro.isBusy ? null : _restore,
                    style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
                    child: pro.busy == ProTask.restore
                        ? const SizedBox.square(
                            dimension: 20,
                            child: CircularProgressIndicator.adaptive(strokeWidth: 2.4),
                          )
                        : const Text('Restore purchases'),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _plans(ProController pro) {
    final p = context.palette;
    switch (pro.offersState) {
      case OffersState.idle:
      case OffersState.loading:
        return const GlassPanel(
          child: SizedBox(height: 96, child: Center(child: CircularProgressIndicator.adaptive())),
        );
      case OffersState.failed:
        final code = pro.offersError ?? BillingErrorCode.unknown;
        return GlassPanel(
          child: Column(
            children: [
              Icon(
                code == BillingErrorCode.network ? Icons.wifi_off_rounded : Icons.store_outlined,
                color: p.textSecondary,
              ),
              const SizedBox(height: AppSpacing.sm),
              Text(
                code == BillingErrorCode.network
                    ? 'Connect to the internet to see prices.'
                    : _messageFor(code, testStore: pro.isTestStore),
                textAlign: TextAlign.center,
                style: TextStyle(color: p.textPrimary, height: 1.35),
              ),
              if (code != BillingErrorCode.storeUnavailable) ...[
                const SizedBox(height: AppSpacing.md),
                GlassButton(
                  label: 'Try again',
                  icon: Icons.refresh_rounded,
                  onPressed: pro.loadOffers,
                ),
              ],
            ],
          ),
        );
      case OffersState.ready:
        break;
    }
    final offers = pro.offers;
    final prepaid = pro.offerFor(ProPlan.yearlyPrepaid);
    final shown = [
      for (final plan in const [ProPlan.yearly, ProPlan.monthly, ProPlan.lifetime])
        ?pro.offerFor(plan),
      if (_showPrepaid) ?prepaid,
    ];
    var selected = pro.offerFor(_selected);
    if (selected == null || !shown.contains(selected)) {
      selected = shown.isEmpty ? null : shown.first;
    }
    final error = pro.error;
    final hasSubscription = pro.hasPurchase && pro.source == ProSource.subscription;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (offers.isEmpty)
          Text("No plans are for sale right now.", style: TextStyle(color: p.textSecondary)),
        for (final offer in shown) ...[
          _PlanCard(
            offer: offer,
            selected: offer == selected,
            current: hasSubscription && pro.store?.plan == offer.plan,
            onTap: pro.isBusy ? null : () => setState(() => _selected = offer.plan),
          ),
          if (offer.plan == ProPlan.yearly && prepaid != null && !_showPrepaid)
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton(
                style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
                onPressed: pro.isBusy
                    ? null
                    : () => setState(() {
                        _showPrepaid = true;
                        _selected = ProPlan.yearlyPrepaid;
                      }),
                child: const Text('Prefer to pay once with no auto-renew?'),
              ),
            )
          else
            const SizedBox(height: AppSpacing.sm),
        ],
        if (selected != null) ...[
          const SizedBox(height: AppSpacing.sm),
          PrimaryButton(
            label: _buyLabel(selected.plan),
            loading: pro.busy == ProTask.purchase,
            onPressed: pro.isBusy || !pro.salesOpen ? null : () => _buy(selected!),
          ),
          if (error != null && pro.busy == null)
            _ErrorText(_messageFor(error, testStore: pro.isTestStore)),
          const SizedBox(height: AppSpacing.sm),
          Text(
            _finePrint(selected.plan),
            textAlign: TextAlign.center,
            style: TextStyle(color: p.textSecondary, fontSize: 13, height: 1.35),
          ),
        ],
      ],
    );
  }

  static String _buyLabel(ProPlan plan) => switch (plan) {
    ProPlan.yearly => 'Subscribe yearly',
    ProPlan.monthly => 'Subscribe monthly',
    ProPlan.yearlyPrepaid => 'Pay for 12 months',
    ProPlan.lifetime => 'Buy lifetime',
  };

  String _finePrint(ProPlan plan) => switch (plan) {
    ProPlan.yearly || ProPlan.monthly =>
      'Paid through $_store. It renews automatically until you cancel, and you can '
          'cancel anytime in $_store.',
    ProPlan.yearlyPrepaid =>
      'One payment through $_store for 12 months. It never renews by itself.',
    ProPlan.lifetime => 'One payment through $_store. No subscription, nothing renews.',
  };

  Widget _previewSection(ProController pro) {
    final p = context.palette;
    if (pro.previewActive) return const SizedBox.shrink();
    final String text;
    if (!pro.salesOpen) {
      text = 'A free 14-day preview opens when the first Pro feature ships.';
    } else if (pro.previewUsed) {
      text = "You've used your free 14-day preview.";
    } else {
      text =
          'No card, nothing to cancel: it simply ends after 14 days and can never turn '
          'into a charge. Once per ${pro.userId == null ? 'phone' : 'account'}.';
    }
    return Padding(
      padding: const EdgeInsets.only(top: AppSpacing.xl),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (pro.canStartPreview)
            GlassButton(
              label: pro.busy == ProTask.preview ? 'Starting…' : 'Try Pro free for 14 days',
              icon: Icons.hourglass_top_rounded,
              expand: true,
              onPressed: pro.isBusy ? null : _preview,
            ),
          const SizedBox(height: AppSpacing.sm),
          Text(
            text,
            textAlign: TextAlign.center,
            style: TextStyle(color: p.textSecondary, fontSize: 13, height: 1.35),
          ),
        ],
      ),
    );
  }
}

void _snack(ScaffoldMessengerState messenger, String message) => messenger
  ..hideCurrentSnackBar()
  ..showSnackBar(SnackBar(content: Text(message)));

IconData _iconFor(ProFeature f) => switch (f) {
  ProFeature.periodizedBlocks => Icons.view_week_rounded,
  ProFeature.insightsPlus => Icons.insights_rounded,
  ProFeature.gymProfiles => Icons.fitness_center_rounded,
  ProFeature.themes => Icons.palette_outlined,
};

class _Intro extends StatelessWidget {
  const _Intro();

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return GlassPanel(
      child: Row(
        children: [
          const PlateGlyph(color: PlateColors.yellow, size: 52, icon: Icons.workspace_premium),
          const SizedBox(width: AppSpacing.lg),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Optional extras',
                  style: TextStyle(color: p.textPrimary, fontSize: 17, fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 2),
                Text(
                  'Everything in the free promise stays free. Pro adds depth for lifters '
                  'who want it, and pays for the app. No ads, ever.',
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

class _FeatureHighlight extends StatelessWidget {
  const _FeatureHighlight({required this.feature});
  final ProFeature feature;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return GlassPanel(
      strong: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '${feature.title} is part of Pro',
            style: TextStyle(color: p.textPrimary, fontSize: 17, fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: AppSpacing.xs),
          Text(feature.summary, style: TextStyle(color: p.textSecondary, height: 1.35)),
          const SizedBox(height: AppSpacing.md),
          for (final point in feature.points) ProPoint(point),
          if (!feature.isAvailable)
            Text(
              "It isn't in the app yet.",
              style: TextStyle(color: p.textSecondary, fontSize: 13),
            ),
        ],
      ),
    );
  }
}

class _StatusPanel extends StatelessWidget {
  const _StatusPanel({required this.store, required this.onManage});
  final String store;
  final VoidCallback onManage;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final pro = context.watch<ProController>();
    final s = pro.store;
    final now = pro.now;
    String date(DateTime? d) => d == null ? '' : DateFormat.yMMMd().format(d);
    final (String title, String body) = switch (pro.source) {
      ProSource.lifetime => (
        'Pro for life',
        'Thank you. Lifetime includes every Pro feature that runs on your phone, now and '
            'later.',
      ),
      ProSource.subscription => (
        switch (s?.plan) {
          ProPlan.monthly => 'Pro, monthly',
          ProPlan.yearlyPrepaid => 'Pro, 12 months prepaid',
          _ => 'Pro, yearly',
        },
        s?.expiresAt != null && s!.expiresAt!.isBefore(now)
            ? "Waiting for $store to confirm your renewal. You keep Pro meanwhile."
            : (s?.willRenew ?? false)
            ? 'Renews on ${date(s?.expiresAt)}. Cancel anytime in $store.'
            : "Ends on ${date(s?.expiresAt)}. It won't renew.",
      ),
      ProSource.preview => (
        'Pro preview',
        'Ends on ${date(pro.previewEndsAt)}. Nothing you make will be locked when it ends, '
            'and there is nothing to cancel.',
      ),
      ProSource.none => ('', ''),
    };
    return GlassPanel(
      strong: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const ProBadge(),
              const SizedBox(width: AppSpacing.sm),
              Expanded(
                child: Text(
                  title,
                  style: TextStyle(color: p.textPrimary, fontSize: 17, fontWeight: FontWeight.w700),
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.sm),
          Text(body, style: TextStyle(color: p.textPrimary, height: 1.35)),
          if (pro.billingIssue) ...[
            const SizedBox(height: AppSpacing.sm),
            Semantics(
              liveRegion: true,
              child: Text(
                'Payment problem: update your payment method in $store. You keep Pro '
                'meanwhile.',
                style: TextStyle(color: p.accentText, height: 1.35),
              ),
            ),
          ],
          if (pro.source == ProSource.subscription) ...[
            const SizedBox(height: AppSpacing.md),
            GlassButton(
              label: 'Manage subscription',
              icon: Icons.open_in_new_rounded,
              expand: true,
              onPressed: onManage,
            ),
          ],
        ],
      ),
    );
  }
}

class _Note extends StatelessWidget {
  const _Note({required this.icon, required this.text});
  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return GlassPanel(
      padding: const EdgeInsets.all(AppSpacing.md),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 20, color: p.textSecondary),
          const SizedBox(width: AppSpacing.md),
          Expanded(
            child: Text(text, style: TextStyle(color: p.textPrimary, height: 1.35)),
          ),
        ],
      ),
    );
  }
}

class _FeatureRow extends StatelessWidget {
  const _FeatureRow({required this.feature, required this.highlighted});
  final ProFeature feature;
  final bool highlighted;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return GlassPanel(
      strong: highlighted,
      padding: const EdgeInsets.all(AppSpacing.md),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(_iconFor(feature), color: p.accent),
          const SizedBox(width: AppSpacing.md),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: AppSpacing.sm,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      feature.title,
                      style: TextStyle(color: p.textPrimary, fontWeight: FontWeight.w700),
                    ),
                    if (!feature.isAvailable)
                      Text('Coming soon', style: TextStyle(color: p.textSecondary, fontSize: 12)),
                  ],
                ),
                const SizedBox(height: 2),
                Text(feature.summary, style: TextStyle(color: p.textSecondary, height: 1.3)),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _PlanCard extends StatelessWidget {
  const _PlanCard({
    required this.offer,
    required this.selected,
    required this.current,
    required this.onTap,
  });

  final PlanOffer offer;
  final bool selected;
  final bool current;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final (String name, String per, String detail) = switch (offer.plan) {
      ProPlan.yearly => (
        'Yearly',
        '/ year',
        offer.pricePerMonthString != null
            ? 'About ${offer.pricePerMonthString} a month. Renews every year.'
            : 'Renews every year. Cancel anytime.',
      ),
      ProPlan.monthly => ('Monthly', '/ month', 'Renews every month. Cancel anytime.'),
      ProPlan.yearlyPrepaid => ('12 months, paid once', '', 'No auto-renew. Top up when it ends.'),
      ProPlan.lifetime => ('Lifetime', 'once', 'Pay once. Pro for good, honoured forever.'),
    };
    return Semantics(
      inMutuallyExclusiveGroup: true,
      selected: selected,
      button: true,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 64),
        child: GlassPanel(
          strong: selected,
          // The selection edge: the yellow is 1.6:1 on chalk.
          borderColor: selected ? p.selectionEdge : null,
          padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg, vertical: AppSpacing.md),
          onTap: onTap,
          child: Row(
            children: [
              Icon(
                selected ? Icons.radio_button_checked_rounded : Icons.radio_button_off_rounded,
                color: selected ? p.selectionEdge : p.textSecondary,
              ),
              const SizedBox(width: AppSpacing.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Wrap(
                      spacing: AppSpacing.sm,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(
                          name,
                          style: TextStyle(color: p.textPrimary, fontWeight: FontWeight.w700),
                        ),
                        if (current)
                          Text('Your plan', style: TextStyle(color: p.accentText, fontSize: 12)),
                      ],
                    ),
                    const SizedBox(height: 2),
                    Text(detail, style: TextStyle(color: p.textSecondary, fontSize: 13)),
                  ],
                ),
              ),
              const SizedBox(width: AppSpacing.sm),
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  // Exactly what the store says.
                  Text(
                    offer.priceString,
                    style: TextStyle(
                      color: p.textPrimary,
                      fontWeight: FontWeight.w700,
                      fontSize: 16,
                    ),
                  ),
                  if (per.isNotEmpty)
                    Text(per, style: TextStyle(color: p.textSecondary, fontSize: 12)),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ErrorText extends StatelessWidget {
  const _ErrorText(this.message);
  final String? message;

  @override
  Widget build(BuildContext context) {
    final text = message;
    if (text == null) return const SizedBox.shrink();
    return Semantics(
      liveRegion: true,
      child: Padding(
        padding: const EdgeInsets.only(top: AppSpacing.md),
        child: Text(
          text,
          textAlign: TextAlign.center,
          style: TextStyle(color: context.palette.dangerText, height: 1.3),
        ),
      ),
    );
  }
}

/// A Pro feature that is free for now ([EarlyAccess.areas]).
class _EarlyRow extends StatelessWidget {
  const _EarlyRow({required this.what, required this.detail});
  final String what;
  final String detail;

  @override
  Widget build(BuildContext context) => Row(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Padding(
        padding: const EdgeInsets.only(top: 2),
        child: Icon(Icons.lock_open_rounded, size: 18, color: context.palette.success),
      ),
      const SizedBox(width: AppSpacing.sm),
      Expanded(
        child: Text.rich(TextSpan(children: [
          TextSpan(text: '$what. ', style: const TextStyle(fontWeight: FontWeight.w700)),
          TextSpan(text: detail, style: context.secondaryText),
        ])),
      ),
    ],
  );
}
