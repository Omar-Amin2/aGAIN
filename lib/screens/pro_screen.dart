import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../config/app_info.dart';
import '../config/legal_links.dart';
import '../config/pricing.dart';
import '../config/pro_features.dart';
import '../services/billing/billing.dart';
import '../services/billing/billing_config.dart';
import '../services/billing/entitlements.dart';
import '../services/upsell_policy.dart';
import '../state/account_controller.dart';
import '../state/pro_controller.dart';
import '../theme/app_palette.dart';
import '../theme/app_theme.dart';
import '../widgets/barbell.dart';
import '../widgets/buttons.dart';
import '../widgets/common.dart';
import '../widgets/glass.dart';
import '../widgets/legal_link.dart';
import '../widgets/pro_gate.dart';
import 'free_promise_screen.dart';
import '../l10n/l10n.dart';

/// Pro: what it adds, what stays free, the plans with the store's own
/// prices (the yearly plan's store trial when the store gives it), restore
/// and manage.
///
/// Honest by construction (roadmap §5): it lists the free line in full,
/// marks features that haven't shipped, and shows prices only as the store
/// gives them (offline: "connect to see prices", never a stale price).
///
/// Opened only by the user, through [ProGate.open] (which checks the place,
/// [UpsellPolicy.mayOpenProScreen]): a Pro badge pushes it with
/// `{'feature': name}` as the route arguments, Settings without.
class ProScreen extends StatefulWidget {
  const ProScreen({super.key, this.openUrl});

  static const routeName = '/pro';

  /// Opens the store's subscription page and the legal pages; tests pass a fake.
  final Future<bool> Function(Uri url)? openUrl;

  static Route<void> route({ProFeature? feature}) => MaterialPageRoute<void>(
    settings: RouteSettings(
      name: routeName,
      arguments: feature == null ? null : {'feature': feature.name},
    ),
    builder: (_) => const ProScreen(),
  );

  /// Only [ProGate.open] calls this (pro_gate_test): every way in has its
  /// place checked.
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
  String get _store => BillingConfig.storeName(Theme.of(context).platform);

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
    if (!ok) _snack(messenger, tr('Open {0} to manage your subscription.', [_store]));
  }

  Future<void> _buy(PlanOffer offer) async {
    final pro = context.read<ProController>();
    await pro.buy(offer);
    if (mounted) await _tellNotice(pro);
  }

  Future<void> _restorePurchases() async {
    final pro = context.read<ProController>();
    // A guest's restore moves the purchase to this phone's anonymous store
    // customer ("Transfer to new App User ID", store-setup.md), off the
    // account it may belong to (Masareefy lesson 16): asked first.
    final guest = context.read<AccountController?>()?.status == AccountStatus.signedOut;
    if (guest &&
        !await confirmDialog(
          context,
          title: tr('Restore as a guest?'),
          message: tr('If this Pro belongs to your {0} account, sign in instead. Restoring here moves it to this phone as a guest.', [AppInfo.name]),
          confirmLabel: tr('Restore here'),
          destructive: false,
        )) {
      return;
    }
    if (!mounted) return;
    await pro.restore();
    if (mounted) await _tellNotice(pro);
  }

  Future<void> _tellNotice(ProController pro) async {
    final notice = pro.notice;
    if (notice == null) return;
    if (notice == ProNotice.cancelOldSubscription) {
      final manage = await confirmDialog(
        context,
        title: tr('Cancel your subscription'),
        message:
            tr('You have Pro for life now, but your subscription still renews. Cancel it in {0} so you aren\'t charged again.', [_store]),
        confirmLabel: tr('Manage subscription'),
        destructive: false,
      );
      if (manage && mounted) await _openManage();
      return;
    }
    if (!mounted) return;
    final text = switch (notice) {
      ProNotice.purchased => tr('Welcome to Pro. Thank you!'),
      ProNotice.restored => tr('Purchases restored.'),
      // Whole sentences per store: Arabic puts "this" after the noun.
      ProNotice.nothingToRestore =>
        _ios ? tr('No purchases found for this Apple ID.') : tr('No purchases found for this Google account.'),
      ProNotice.pending => tr('Payment pending. Pro unlocks when {0} confirms it.', [_store]),
      ProNotice.ownedElsewhere =>
        tr('{0} says you already have this, but nothing came back to restore yet. Try Restore purchases in a moment.', [_store]),
      ProNotice.cancelOldSubscription => '',
    };
    _snack(ScaffoldMessenger.of(context), text);
  }

  /// One sentence per failure; null shows nothing.
  String _messageFor(BillingErrorCode code, {required bool testStore}) => switch (code) {
    BillingErrorCode.network => tr('Connect to the internet to see prices and buy.'),
    BillingErrorCode.storeUnavailable =>
      testStore
          ? tr('Purchases aren\'t available in this version of the app.')
          : tr('Purchases need {0} on this phone.', [_store]),
    BillingErrorCode.storeProblem => tr('{0} had a problem. Try again in a moment.', [_store]),
    BillingErrorCode.notAllowed =>
      _ios ? tr('This Apple ID can\'t make purchases.') : tr('This Google account can\'t make purchases.'),
    // Only a restore gets here (a purchase restores by itself): the store
    // ties the purchase to another account.
    BillingErrorCode.alreadyOwned => tr('This purchase belongs to another {0} account. Sign in to it to use Pro.', [AppInfo.name]),
    BillingErrorCode.productUnavailable => tr('This plan isn\'t available right now.'),
    BillingErrorCode.notConfigured => tr('Purchases aren\'t set up yet. Try again later.'),
    BillingErrorCode.notIdentified => tr('Couldn\'t reach your account. Try again.'),
    BillingErrorCode.unknown => tr('Something went wrong. Try again.'),
  };

  @override
  Widget build(BuildContext context) {
    final pro = context.watch<ProController>();
    final feature = _featureArg(context);
    final source = pro.source;
    return GlassScaffold(
      appBar: AppBar(title: Text(tr('Pro'))),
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
                  _Note(
                    icon: Icons.science_outlined,
                    text: tr('Test store: purchases here are simulated and nothing is charged.'),
                  ),
                ] else if (pro.missingSetup.isNotEmpty) ...[
                  // A release build made without its store setup (Masareefy
                  // lesson 14): said plainly, for whoever tests the build.
                  const SizedBox(height: AppSpacing.md),
                  _Note(
                    icon: Icons.error_outline_rounded,
                    text: tr('This build can\'t sell Pro: it was built without {0}.', [pro.missingSetup.join(', ')]),
                  ),
                ] else if (!pro.salesOpen) ...[
                  const SizedBox(height: AppSpacing.md),
                  _Note(
                    icon: Icons.construction_rounded,
                    text:
                        tr('Pro isn\'t on sale yet: its features are still being built. Until then, the Pro features below marked free for now are yours to use.'),
                  ),
                ],
                SectionLabel(tr('What Pro adds')),
                for (final f in ProFeature.values) ...[
                  _FeatureRow(feature: f, highlighted: f == feature),
                  const SizedBox(height: AppSpacing.sm),
                ],
                SectionLabel(tr(EarlyAccess.badge)),
                Text(tr(EarlyAccess.intro), style: context.secondaryText),
                const SizedBox(height: AppSpacing.sm),
                for (final (what, detail) in EarlyAccess.areas) ...[
                  _EarlyRow(what: what, detail: detail),
                  const SizedBox(height: AppSpacing.sm),
                ],
                Text(
                  tr('Also in Pro: live sync between several phones and progress-photo backup, and later an AI coach with a monthly allowance (lifetime included).'),
                  style: TextStyle(color: context.palette.textSecondary, fontSize: 13),
                ),
                // Restore right under the plans; a lifetime owner has
                // nothing to buy, and finds it at the end.
                if (source != ProSource.lifetime) ...[SectionLabel(tr('Plans')), _plans(pro), _restore(pro)],
                SectionLabel(tr(FreePromise.headline)),
                const FreePromisePanel(),
                Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: TextButton.icon(
                    onPressed: () => FreePromiseScreen.push(context),
                    style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
                    icon: const Icon(Icons.verified_user_outlined, size: 18),
                    label: Text(tr('The free promise on its own page')),
                  ),
                ),
                if (source == ProSource.lifetime) ...[const SizedBox(height: AppSpacing.sm), _restore(pro)],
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
                    ? tr('Connect to the internet to see prices.')
                    : _messageFor(code, testStore: pro.isTestStore),
                textAlign: TextAlign.center,
                style: TextStyle(color: p.textPrimary, height: 1.35),
              ),
              if (code != BillingErrorCode.storeUnavailable) ...[
                const SizedBox(height: AppSpacing.md),
                GlassButton(
                  label: tr('Try again'),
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
    // A store that won't sell (Masareefy lesson 11): the button stays off
    // with its sentence, rather than inviting taps that fail the same way.
    // An account that may not buy can't buy any plan; a plan that isn't for
    // sale leaves the others.
    final refused = error == BillingErrorCode.notAllowed ||
        (error == BillingErrorCode.productUnavailable && pro.errorPlan == selected?.plan);
    final hasSubscription = pro.hasPurchase && pro.source == ProSource.subscription;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (offers.isEmpty)
          Text(tr('No plans are for sale right now.'), style: TextStyle(color: p.textSecondary)),
        for (final offer in shown) ...[
          _PlanCard(
            offer: offer,
            selected: offer == selected,
            current: hasSubscription && pro.store?.plan == offer.plan,
            onTap: pro.isBusy ? null : () => setState(() => _selected = offer.plan),
          ),
          if (offer.plan == ProPlan.yearly && prepaid != null && !_showPrepaid)
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: TextButton(
                style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
                onPressed: pro.isBusy
                    ? null
                    : () => setState(() {
                        _showPrepaid = true;
                        _selected = ProPlan.yearlyPrepaid;
                      }),
                child: Text(tr('Prefer to pay once with no auto-renew?')),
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
            onPressed: pro.isBusy || !pro.salesOpen || refused ? null : () => _buy(selected!),
          ),
          // A plan not for sale is said under that plan only.
          if (error != null &&
              pro.busy == null &&
              (error != BillingErrorCode.productUnavailable || pro.errorPlan == selected.plan))
            _ErrorText(_messageFor(error, testStore: pro.isTestStore)),
          const SizedBox(height: AppSpacing.sm),
          Text(
            _finePrint(selected),
            textAlign: TextAlign.center,
            style: TextStyle(color: p.textSecondary, fontSize: 13, height: 1.35),
          ),
          _legal(),
        ],
      ],
    );
  }

  /// Whether [_plans] shows the buy button, and with it [ProController.error].
  bool _plansShowError(ProController pro) =>
      pro.source != ProSource.lifetime &&
      pro.offersState == OffersState.ready &&
      ([ProPlan.yearly, ProPlan.monthly, ProPlan.lifetime].any((p) => pro.offerFor(p) != null) ||
          (_showPrepaid && pro.offerFor(ProPlan.yearlyPrepaid) != null));

  /// Restore purchases, never by itself (money.md §2.5), with its failure
  /// when the plans aren't there to show it (offline, a lifetime owner).
  Widget _restore(ProController pro) {
    final error = pro.error;
    // A guest restore moves a purchase to this phone's anonymous customer
    // (money.md: "Transfer to new App User ID"): a subscription bought
    // while signed in comes back by signing in instead.
    final signedOut = context.select<AccountController?, bool>((a) => a?.status == AccountStatus.signedOut);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Center(
          child: TextButton(
            onPressed: pro.isBusy ? null : _restorePurchases,
            style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
            child: pro.busy == ProTask.restore
                ? const SizedBox.square(
                    dimension: 20,
                    child: CircularProgressIndicator.adaptive(strokeWidth: 2.4),
                  )
                : Text(tr('Restore purchases')),
          ),
        ),
        if (error != null && pro.busy == null && !_plansShowError(pro))
          _ErrorText(_messageFor(error, testStore: pro.isTestStore)),
        if (signedOut && pro.salesOpen && pro.source != ProSource.lifetime)
          Text(
            tr('Subscribed while signed in? Sign in to get Pro back.'),
            textAlign: TextAlign.center,
            style: TextStyle(color: context.palette.textSecondary, fontSize: 13, height: 1.35),
          ),
      ],
    );
  }

  /// The terms (with the EULA) and the privacy policy, right under the buy
  /// button and its fine print: App Store guideline 3.1.2 and Play's
  /// subscriptions policy want both a tap away from the purchase (a missing
  /// EULA link got Masareefy's 1.0(6) rejected).
  Widget _legal() {
    final style = TextButton.styleFrom(minimumSize: const Size(48, 48));
    Widget link(String label, Uri url) => TextButton(
      style: style,
      onPressed: () => openLegalPage(context, url, open: widget.openUrl),
      child: Text(label),
    );
    return Wrap(
      alignment: WrapAlignment.center,
      children: [link(tr('Terms of use'), LegalLinks.terms), link(tr('Privacy policy'), LegalLinks.privacyPolicy)],
    );
  }

  static String _buyLabel(ProPlan plan) => switch (plan) {
    ProPlan.yearly => tr('Subscribe yearly'),
    ProPlan.monthly => tr('Subscribe monthly'),
    ProPlan.yearlyPrepaid => tr('Pay for 12 months'),
    ProPlan.lifetime => tr('Buy lifetime'),
  };

  String _finePrint(PlanOffer offer) => switch (offer.plan) {
    // A day's margin covers the App Store, which wants a cancellation 24
    // hours before the trial ends; Play takes one up to the end.
    ProPlan.yearly || ProPlan.monthly when offer.freeTrialDays != null =>
      tr('The first {0} days are free: cancel in {1} at least a day before they end and you pay nothing. After that it renews automatically until you cancel.', ['${offer.freeTrialDays}', _store]),
    ProPlan.yearly || ProPlan.monthly =>
      tr('Paid through {0}. It renews automatically until you cancel, and you can cancel anytime in {1}.', [_store, _store]),
    ProPlan.yearlyPrepaid =>
      tr('One payment through {0} for 12 months. It never renews by itself.', [_store]),
    ProPlan.lifetime => tr('One payment through {0}. No subscription, nothing renews.', [_store]),
  };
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
                  tr('Optional extras'),
                  style: TextStyle(color: p.textPrimary, fontSize: 17, fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 2),
                Text(
                  tr('Everything in the free promise stays free. Pro adds depth for lifters who want it, and pays for the app. No ads, ever.'),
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
            tr('{0} is part of Pro', [tr(feature.title)]),
            style: TextStyle(color: p.textPrimary, fontSize: 17, fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: AppSpacing.xs),
          Text(tr(feature.summary), style: TextStyle(color: p.textSecondary, height: 1.35)),
          const SizedBox(height: AppSpacing.md),
          for (final point in feature.points) ProPoint(tr(point)),
          if (!feature.isAvailable)
            Text(
              tr('It isn\'t in the app yet.'),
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
    // The store's trial (owner, 17 Oct): when it ends and what it then
    // costs, at the store's price for the plan once the plans have loaded
    // (never a remembered one).
    String trial(StoreEntitlement s) {
      final end = date(s.expiresAt);
      if (!s.willRenew) return tr('Free trial until {0}. You cancelled it, so nothing will be charged.', [end]);
      final plan = s.plan ?? ProPlan.yearly;
      final price = pro.offerFor(plan)?.priceString;
      if (price == null) {
        return tr('Free trial until {0}. Then the plan\'s price, unless you cancel in {1} at least a day before.', [end, store]);
      }
      return plan == ProPlan.monthly
          ? tr('Free trial until {0}. Then {1} a month, unless you cancel in {2} at least a day before.', [end, price, store])
          : tr('Free trial until {0}. Then {1} a year, unless you cancel in {2} at least a day before.', [end, price, store]);
    }

    final (String title, String body) = switch (pro.source) {
      ProSource.lifetime => (
        Founders.isFounder(s?.purchasedAt) ? tr('Pro for life · Founder') : tr('Pro for life'),
        tr('Thank you. Lifetime includes every Pro feature that runs on your phone, now and later.'),
      ),
      ProSource.subscription => (
        switch (s?.plan) {
          ProPlan.monthly => tr('Pro, monthly'),
          ProPlan.yearlyPrepaid => tr('Pro, 12 months prepaid'),
          _ => tr('Pro, yearly'),
        },
        s?.expiresAt != null && s!.expiresAt!.isBefore(now)
            ? tr('Waiting for {0} to confirm your renewal. You keep Pro meanwhile.', [store])
            // A declined renewal: the store's grace period keeps Pro while
            // it retries (and RevenueCat says it "won't renew"), so never
            // "It won't renew" here; the payment-problem line says what to do.
            : pro.billingIssue
            ? tr('Pro stays on until {0} while {1} tries the payment again.', [date(s?.expiresAt), store])
            : pro.inTrial
            ? trial(s!)
            : (s?.willRenew ?? false)
            ? tr('Renews on {0}. Cancel anytime in {1}.', [date(s?.expiresAt), store])
            : tr('Ends on {0}. It won\'t renew.', [date(s?.expiresAt)]),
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
              const ProBadge(alsoForPro: true),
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
          if (pro.inTrial && (s?.willRenew ?? false)) ...[
            const SizedBox(height: AppSpacing.xs),
            Text(
              tr('A reminder comes 2 days before, if notifications are on for {0}.', [AppInfo.name]),
              style: TextStyle(color: p.textSecondary, fontSize: 13, height: 1.35),
            ),
          ],
          if (pro.billingIssue) ...[
            const SizedBox(height: AppSpacing.sm),
            Semantics(
              liveRegion: true,
              child: Text(
                tr('Payment problem: update your payment method in {0}. You keep Pro meanwhile.', [store]),
                style: TextStyle(color: p.accentText, height: 1.35),
              ),
            ),
          ],
          if (pro.source == ProSource.subscription) ...[
            const SizedBox(height: AppSpacing.md),
            GlassButton(
              label: tr('Manage subscription'),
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
                      tr(feature.title),
                      style: TextStyle(color: p.textPrimary, fontWeight: FontWeight.w700),
                    ),
                    if (!feature.isAvailable)
                      Text(tr('Coming soon'), style: TextStyle(color: p.textSecondary, fontSize: 12)),
                  ],
                ),
                const SizedBox(height: 2),
                Text(tr(feature.summary), style: TextStyle(color: p.textSecondary, height: 1.3)),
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
    // A store trial says what it costs after it (guideline 3.1.2, Play's
    // free-trial rules): the price the card shows, from its first charge.
    final trial = offer.freeTrialDays;
    final (String name, String per, String detail) = switch (offer.plan) {
      ProPlan.yearly => (
        tr('Yearly'),
        tr('/ year'),
        trial != null
            ? tr('{0} days free, then {1} a year. Cancel anytime.', ['$trial', offer.priceString])
            : offer.pricePerMonthString != null
            ? tr('About {0} a month. Renews every year.', [offer.pricePerMonthString])
            : tr('Renews every year. Cancel anytime.'),
      ),
      ProPlan.monthly => (
        tr('Monthly'),
        tr('/ month'),
        trial != null
            ? tr('{0} days free, then {1} a month. Cancel anytime.', ['$trial', offer.priceString])
            : tr('Renews every month. Cancel anytime.'),
      ),
      ProPlan.yearlyPrepaid => (tr('12 months, paid once'), '', tr('No auto-renew. Top up when it ends.')),
      ProPlan.lifetime => (
        tr('Lifetime'),
        tr('once'),
        // The founders window's real end date (decisions.md); no countdown.
        // Also in a build that sells before the window's first day: it sells
        // at the founders price, and the buyer is a Founder.
        Founders.foundersPriceAt(context.read<ProController>().now)
            ? tr('Founders price until {0}. Pay once, Pro for good.', [DateFormat.yMMMd().format(Founders.endsAt!.subtract(const Duration(days: 1)))])
            : tr('Pay once. Pro for good, honoured forever.'),
      ),
    };
    // Exactly what the store says.
    final price = Text(
      offer.priceString,
      style: TextStyle(
        color: p.textPrimary,
        fontWeight: FontWeight.w700,
        fontSize: 16,
      ),
    );
    final period = per.isEmpty ? null : Text(per, style: TextStyle(color: p.textSecondary, fontSize: 12));
    // Above 130% text the price goes under the name: beside it, a long store
    // price ("EGP 2,999.99" is about 190 dp at 200%) left the name a sliver,
    // broken mid-word.
    final large = isLargeText(context);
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
            crossAxisAlignment: large ? CrossAxisAlignment.start : CrossAxisAlignment.center,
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
                          Text(tr('Your plan'), style: TextStyle(color: p.accentText, fontSize: 12)),
                      ],
                    ),
                    if (large) ...[
                      const SizedBox(height: 2),
                      Wrap(
                        spacing: AppSpacing.xs,
                        crossAxisAlignment: WrapCrossAlignment.end,
                        children: [price, ?period],
                      ),
                    ],
                    const SizedBox(height: 2),
                    Text(detail, style: TextStyle(color: p.textSecondary, fontSize: 13)),
                  ],
                ),
              ),
              if (!large) ...[
                const SizedBox(width: AppSpacing.sm),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [price, ?period],
                ),
              ],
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
          TextSpan(text: '${tr(what)}. ', style: const TextStyle(fontWeight: FontWeight.w700)),
          TextSpan(text: tr(detail), style: context.secondaryText),
        ])),
      ),
    ],
  );
}
