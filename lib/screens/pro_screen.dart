import 'package:clock/clock.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../config/app_info.dart';
import '../config/legal_links.dart';
import '../config/pricing.dart';
import '../config/pro_features.dart';
import '../models/exercise.dart' show Side;
import '../models/exercise_tracking.dart';
import '../models/set_entry.dart';
import '../services/billing/billing.dart';
import '../services/billing/billing_config.dart';
import '../services/billing/entitlements.dart';
import '../services/pr_service.dart';
import '../services/pro_offers.dart';
import '../services/stats/insights_plus.dart';
import '../services/stats_service.dart';
import '../services/upsell_policy.dart';
import '../state/account_controller.dart';
import '../state/history_store.dart';
import '../state/library_store.dart';
import '../state/pro_controller.dart';
import '../state/routine_store.dart';
import '../state/settings_controller.dart';
import '../theme/app_palette.dart';
import '../theme/app_theme.dart';
import '../utils/units.dart';
import '../widgets/buttons.dart';
import '../widgets/charts.dart';
import '../widgets/common.dart';
import '../widgets/glass.dart';
import '../widgets/legal_link.dart';
import '../widgets/pro_gate.dart';
import '../widgets/pro_pitch.dart';
import '../widgets/pro_status.dart';
import '../widgets/training_max_raise_sheet.dart' show usesTrainingMax;
import 'free_promise_screen.dart';
import '../l10n/l10n.dart';

/// Pro: where Pro stands, what it is for, the plans with the store's own
/// prices (the yearly plan's store trial when the store gives it), restore
/// and manage.
///
/// Outcome first (owner, 18 Oct, from three mockups: the 17 Oct screen
/// "won't sell to anyone"), laid out as Hevy's paywall (owner, 20 Oct):
/// the wordmark with what state Pro is in ([proStatusText]), one headline
/// about the outcome, the hero ([ProHero]), the three highlights one at a
/// time ([ProFeatureCarousel]) with every feature a tap away, then the
/// plans side by side, Yearly in the middle and chosen, one button, "Not
/// now" and who pays for the app ([ProPledge]). Above 130% text the plans
/// stack, with Monthly behind "More plans".
///
/// Honest by construction (roadmap §5): only features that are built,
/// prices only as the store gives them (offline: "connect to see prices",
/// never a stale price), the billed price the biggest number, nothing made
/// up from the log, no countdown (money.md §1.4). The free promise is a tap
/// away, not repeated after the plans (Masareefy: the free-plan recap
/// argued against buying right after the ask).
///
/// Opened only by the user, through [ProGate.open] (which checks the place,
/// [UpsellPolicy.mayOpenProScreen]): a Pro badge pushes it with
/// `{'feature': name}` as the route arguments, Settings and Home without.
class ProScreen extends StatefulWidget {
  const ProScreen({super.key, this.openUrl});

  static const routeName = '/pro';

  /// Opens the store's subscription page and the legal pages; tests pass a fake.
  final Future<bool> Function(Uri url)? openUrl;

  /// [source] is the moment that opened it (`ProEntry`), [reason] the line
  /// it opens with, [exerciseId] the lift its "from your log" chart shows
  /// over all its months.
  static Route<void> route({ProFeature? feature, ProEntry? source, String? reason, String? exerciseId}) {
    final args = {
      'feature': ?feature?.name,
      'source': ?source?.name,
      'reason': ?reason,
      'exercise': ?exerciseId,
    };
    return MaterialPageRoute<void>(
      settings: RouteSettings(name: routeName, arguments: args.isEmpty ? null : args),
      builder: (_) => const ProScreen(),
    );
  }

  /// Only [ProGate.open] calls this (pro_gate_test): every way in has its
  /// place checked.
  static Future<void> push(
    BuildContext context, {
    ProFeature? feature,
    ProEntry? source,
    String? reason,
    String? exerciseId,
  }) => Navigator.of(context).push(route(feature: feature, source: source, reason: reason, exerciseId: exerciseId));

  @override
  State<ProScreen> createState() => _ProScreenState();
}

class _ProScreenState extends State<ProScreen> {
  ProPlan _selected = ProPlan.yearly;
  var _showPrepaid = false;

  /// Monthly, behind "More plans" until asked for.
  var _showMore = false;

  /// Every Pro feature ([ProBenefit]) under the three rows.
  var _showAll = false;

  @override
  void initState() {
    super.initState();
    final pro = context.read<ProController>();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      pro.clearMessages();
      pro.loadOffers(from: _arg('source', ProEntry.values) ?? ProEntry.badge);
      // A failed renewal is worth telling here, where nobody is training.
      pro.showStoreMessages(place: UpsellPlace.settings);
    });
  }

  ProFeature? _featureArg(BuildContext context) {
    final args = ModalRoute.of(context)?.settings.arguments;
    return args is Map ? ProFeature.byName(args['feature']) : null;
  }

  T? _arg<T extends Enum>(String key, List<T> values) {
    final args = ModalRoute.of(context)?.settings.arguments;
    final name = args is Map ? args[key] : null;
    return values.where((v) => v.name == name).firstOrNull;
  }

  String? _stringArg(String key) {
    final args = ModalRoute.of(context)?.settings.arguments;
    final v = args is Map ? args[key] : null;
    return v is String ? v : null;
  }

  bool get _ios => Theme.of(context).platform == TargetPlatform.iOS;
  String get _store => BillingConfig.storeName(Theme.of(context).platform);

  /// Where the lifter's subscription is billed and cancelled: the store it
  /// was bought in, which may be the other phone's (signed in on both), or
  /// this phone's when the store didn't say.
  String _billedBy(ProController pro) =>
      BillingConfig.storeName(Theme.of(context).platform, boughtIn: pro.store?.billedBy);

  Future<void> _openManage() async {
    final pro = context.read<ProController>();
    final messenger = ScaffoldMessenger.of(context);
    final billedBy = _billedBy(pro);
    final url = await pro.managementUrl();
    final open = widget.openUrl ?? (u) => launchUrl(u, mode: LaunchMode.externalApplication);
    var ok = false;
    try {
      ok = await open(url);
    } catch (_) {
      ok = false;
    }
    if (!ok) _snack(messenger, tr('Open {0} to manage your subscription.', [billedBy]));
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
            tr('You have Pro for life now, but your subscription still renews. Cancel it in {0} so you aren\'t charged again.', [_billedBy(pro)]),
        confirmLabel: tr('Manage subscription'),
        destructive: false,
      );
      if (manage && mounted) await _openManage();
      return;
    }
    if (notice == ProNotice.ownedAsGuest) {
      // A guest's "already owned": Restore's own question, then the restore.
      await _restorePurchases();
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
      ProNotice.cancelOldSubscription || ProNotice.ownedAsGuest => '',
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
    final free = source == ProSource.none;
    final p = context.palette;
    final reason = _stringArg('reason');
    return GlassScaffold(
      // The wordmark under it names the screen; a screen reader hears it
      // as the first heading.
      appBar: AppBar(),
      body: ListView(
        padding: const EdgeInsets.only(top: AppSpacing.sm, bottom: AppSpacing.xxl),
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // Why it opened, from a moment that offered Pro (ProOffers):
                // the lifter's own words for it, first.
                if (free && reason != null) ...[
                  Semantics(
                    header: true,
                    child: Text(reason, style: AppType.title(22, color: p.textPrimary)),
                  ),
                  const SizedBox(height: AppSpacing.md),
                ],
                // Hevy's order (owner, 20 Oct): the name, the outcome, the
                // picture, then one highlight at a time.
                const ProWordmark(),
                if (proStatusText(pro) case final status?) ...[
                  const SizedBox(height: AppSpacing.xs),
                  Text(
                    status,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: pro.billingIssue ? p.accentText : p.textSecondary,
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
                const SizedBox(height: AppSpacing.lg),
                Semantics(
                  header: true,
                  child: Text(
                    tr('Keep progressing after the easy gains'),
                    textAlign: TextAlign.center,
                    style: AppType.title(30, color: p.textPrimary),
                  ),
                ),
                const SizedBox(height: AppSpacing.sm),
                Text(
                  tr('Programs that progress on their own, and charts that show what\'s working.'),
                  textAlign: TextAlign.center,
                  style: TextStyle(color: p.textSecondary, fontSize: 16, height: 1.35),
                ),
                const SizedBox(height: AppSpacing.lg),
                const ProHero(),
                // Opened from a Pro badge: which feature that was (Masareefy's
                // paywall lesson 2: the screen names the gate).
                if (feature != null) ...[const SizedBox(height: AppSpacing.md), _FeatureNote(feature: feature)],
                if (!free) ...[
                  const SizedBox(height: AppSpacing.lg),
                  _StatusPanel(store: _billedBy(pro), onManage: _openManage),
                ],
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
                  // Plainly, before sales (audit D2): nothing is on sale, and
                  // what is free until then.
                  const SizedBox(height: AppSpacing.md),
                  _Note(
                    icon: Icons.schedule_rounded,
                    text: tr('Pro isn\'t on sale yet. Until it is, the Pro features under "Free for now" are yours to use.'),
                  ),
                ],
                const SizedBox(height: AppSpacing.xl),
                const ProFeatureCarousel(),
                // Every feature, one line each; open by itself on a badge's
                // feature, whose points it shows.
                if (_showAll || feature != null) ...[
                  const SizedBox(height: AppSpacing.sm),
                  _Benefits(highlight: feature),
                ] else
                  Center(
                    child: TextButton.icon(
                      onPressed: () => setState(() => _showAll = true),
                      style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
                      icon: const Icon(Icons.expand_more_rounded, size: 20),
                      label: Text(tr('See everything Pro adds')),
                    ),
                  ),
                // Only while sales aren't open (audit D2): after that these are
                // Pro like the rest.
                if (!pro.salesOpen) ...[
                  SectionLabel(tr(EarlyAccess.badge)),
                  Text(tr(EarlyAccess.intro), style: context.secondaryText),
                  const SizedBox(height: AppSpacing.sm),
                  for (final (what, detail) in EarlyAccess.areas) ...[
                    _EarlyRow(what: what, detail: detail),
                    const SizedBox(height: AppSpacing.sm),
                  ],
                ],
                // Restore right under the plans; a lifetime owner has
                // nothing to buy, and finds it at the end.
                if (source != ProSource.lifetime) ...[
                  SectionLabel(tr('Plans')),
                  _plans(pro),
                  _restore(pro),
                ],
                // What Pro does with the lifter's own log, while it is theirs
                // to buy (Insights+ shows only once Pro is on sale): after the
                // ask, for whoever wants proof before buying.
                if (free && pro.salesOpen) ...[const SizedBox(height: AppSpacing.lg), _FromYourLog(exerciseId: _stringArg('exercise'))],
                const SizedBox(height: AppSpacing.lg),
                _Reassurance(store: _store, subscriptions: source != ProSource.lifetime),
                if (source == ProSource.lifetime) ...[const SizedBox(height: AppSpacing.sm), _restore(pro)],
                const SizedBox(height: AppSpacing.lg),
                Text(
                  tr(FreePromise.whenProEnds),
                  textAlign: TextAlign.center,
                  style: TextStyle(color: p.textSecondary, fontSize: 12, height: 1.35),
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
    final monthly = pro.offerFor(ProPlan.monthly);
    final hasSubscription = pro.hasPurchase && pro.source == ProSource.subscription;
    // Monthly behind "More plans", unless it is the lifter's own plan or the
    // only one left to show.
    // Side by side, as Hevy's (owner, 20 Oct): Monthly, Yearly in the
    // middle, Lifetime, with Monthly there to show what Yearly saves. Stacked
    // above 130% text, where three prices won't fit across a phone.
    final side = [?monthly, ?pro.offerFor(ProPlan.yearly), ?pro.offerFor(ProPlan.lifetime)];
    final inRow = !isLargeText(context) && side.length >= 2;
    final showMonthly = inRow ||
        _showMore ||
        (hasSubscription && pro.store?.plan == ProPlan.monthly) ||
        (pro.offerFor(ProPlan.yearly) == null && pro.offerFor(ProPlan.lifetime) == null);
    final shown = inRow
        ? [...side, if (_showPrepaid) ?prepaid]
        : [
            ?pro.offerFor(ProPlan.yearly),
            if (_showPrepaid) ?prepaid,
            ?pro.offerFor(ProPlan.lifetime),
            if (showMonthly) ?monthly,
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
    final yearly = pro.offerFor(ProPlan.yearly);
    final saving = yearly == null || monthly == null ? null : PlanOffer.yearlySaving(yearly: yearly, monthly: monthly);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (offers.isEmpty)
          Text(tr('No plans are for sale right now.'), style: TextStyle(color: p.textSecondary)),
        if (inRow) ...[
          _PlanRow(
            offers: side,
            selected: selected,
            current: hasSubscription ? pro.store?.plan : null,
            saving: saving,
            onSelect: pro.isBusy ? null : (o) => setState(() => _selected = o.plan),
          ),
          // What the chosen plan is, in words: the cards have room only for
          // the price.
          if (selected != null && selected.plan != ProPlan.yearlyPrepaid) ...[
            const SizedBox(height: AppSpacing.sm),
            Text(
              _planWords(context, selected).detail,
              textAlign: TextAlign.center,
              style: TextStyle(color: p.textSecondary, fontSize: 13, height: 1.35),
            ),
            if (selected.plan == ProPlan.yearly && selected.pricePerMonthString != null)
              Text(
                tr('About {0} a month', [selected.pricePerMonthString!]),
                textAlign: TextAlign.center,
                style: TextStyle(color: p.textSecondary, fontSize: 13, height: 1.35),
              ),
          ],
          if (prepaid != null && !_showPrepaid)
            Center(
              child: TextButton(
                style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
                onPressed: pro.isBusy
                    ? null
                    : () => setState(() {
                        _showPrepaid = true;
                        _selected = ProPlan.yearlyPrepaid;
                      }),
                child: Text(
                  tr("Card doesn't work for subscriptions? Pay for a year up front"),
                  textAlign: TextAlign.center,
                ),
              ),
            )
          else
            const SizedBox(height: AppSpacing.sm),
          if (_showPrepaid && prepaid != null) ...[
            _PlanCard(
              offer: prepaid,
              selected: prepaid == selected,
              current: false,
              allPrices: [prepaid.priceString],
              onTap: pro.isBusy ? null : () => setState(() => _selected = ProPlan.yearlyPrepaid),
            ),
            const SizedBox(height: AppSpacing.sm),
          ],
        ] else
        for (final offer in shown) ...[
          _PlanCard(
            offer: offer,
            selected: offer == selected,
            current: hasSubscription && pro.store?.plan == offer.plan,
            saving: offer.plan == ProPlan.yearly ? saving : null,
            allPrices: [for (final o in shown) o.priceString],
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
                child: Text(tr("Card doesn't work for subscriptions? Pay for a year up front")),
              ),
            )
          else
            const SizedBox(height: AppSpacing.sm),
        ],
        if (monthly != null && !showMonthly)
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: TextButton.icon(
              style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
              onPressed: pro.isBusy ? null : () => setState(() => _showMore = true),
              icon: const Icon(Icons.expand_more_rounded, size: 20),
              label: Text(tr('More plans')),
            ),
          ),
        if (selected != null) ...[
          const SizedBox(height: AppSpacing.sm),
          // One button, its label the chosen plan's: the trial when the
          // store gives it, otherwise on to the store's own sheet, which
          // shows the price again before anything is charged.
          PrimaryButton(
            label: _buyLabel(selected),
            wrap: true,
            loading: pro.busy == ProTask.purchase,
            onPressed: pro.isBusy || !pro.salesOpen || refused ? null : () => _buy(selected!),
          ),
          // A plan not for sale is said under that plan only.
          if (error != null &&
              pro.busy == null &&
              (error != BillingErrorCode.productUnavailable || pro.errorPlan == selected.plan))
            _ErrorText(_messageFor(error, testStore: pro.isTestStore)),
          // Hevy's "Not now": leaving is as plain as buying.
          if (pro.source == ProSource.none && Navigator.of(context).canPop())
            Center(
              child: TextButton(
                style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
                onPressed: () => Navigator.of(context).maybePop(),
                child: Text(tr('Not now')),
              ),
            )
          else
            const SizedBox(height: AppSpacing.sm),
          // Who pays for the app, right under the ask (owner, 20 Oct; it
          // replaced "Everything free stays free", a promise FreePromise no
          // longer makes).
          const ProPledge(),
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
        // Not to a lifter with Pro on this phone: nothing to get back.
        if (signedOut && pro.salesOpen && pro.source == ProSource.none)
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

  /// The main button: "Start 7-day free trial" when the store gives this
  /// customer the chosen plan's trial, "Continue" otherwise (owner, 17 Oct).
  static String _buyLabel(PlanOffer offer) => switch (offer.freeTrialDays) {
    final days? => tr('Start {0}-day free trial', ['$days']),
    null => tr('Continue'),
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

/// [text] kept left to right when, in Arabic, it is still a Latin name:
/// "Insights+" is drawn "+Insights" in a right-to-left line otherwise.
String _latinName(String text) => RegExp('[\u0600-\u06FF]').hasMatch(text) ? text : ltrIsolate(text);

void _snack(ScaffoldMessengerState messenger, String message) => messenger
  ..hideCurrentSnackBar()
  ..showSnackBar(SnackBar(content: Text(message)));

IconData _iconFor(ProBenefit b) => switch (b) {
  ProBenefit.programs => Icons.view_week_rounded,
  ProBenefit.insights => Icons.insights_rounded,
  ProBenefit.gyms => Icons.fitness_center_rounded,
  ProBenefit.ai => Icons.auto_awesome_rounded,
  ProBenefit.liveSync => Icons.devices_rounded,
  ProBenefit.body => Icons.straighten_rounded,
  ProBenefit.photoBackup => Icons.cloud_upload_outlined,
  ProBenefit.looks => Icons.palette_outlined,
};

/// Under the headline when a Pro badge opened the screen: that feature is
/// part of Pro, and what it does.
class _FeatureNote extends StatelessWidget {
  const _FeatureNote({required this.feature});
  final ProFeature feature;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return MergeSemantics(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            tr('{0} is part of Pro', [_latinName(tr(feature.title))]),
            style: TextStyle(color: p.textPrimary, fontSize: 17, fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: AppSpacing.xs),
          Text(tr(feature.summary), style: TextStyle(color: p.textSecondary, height: 1.35)),
          if (!feature.isAvailable)
            Text(tr('It isn\'t in the app yet.'), style: TextStyle(color: p.textSecondary, fontSize: 13)),
        ],
      ),
    );
  }
}

/// What Insights+ makes of a free lifter's most-logged lift: worked out by
/// Insights+'s own code from their log, never made up (owner, 17 Oct: real
/// numbers only). Null without a weight × reps lift done twice.
class _LiftTrend {
  const _LiftTrend({
    required this.name,
    required this.points,
    required this.best,
    this.plateau,
    this.balance,
    this.balanceName,
  });

  final String name;

  /// RPE-adjusted estimated 1RMs (kg), oldest first, at least two: the
  /// last 4 months', or all of them when the 4 months hold fewer than two.
  final List<OneRepMaxPoint> points;

  /// The best of all its workouts: the first to reach it, as Insights+'s
  /// plateaus count a new best only once it beats the last.
  final OneRepMaxPoint best;
  final Plateau? plateau;

  /// The one-side exercise trained most recently, when the lifter logs sides.
  final SideBalance? balance;
  final String? balanceName;

  /// [exerciseId], when given and done twice, over all its workouts (the
  /// chart at the free 4 months that opened Pro); else the most-logged lift.
  static _LiftTrend? of(
    HistoryStore history,
    LibraryStore library,
    DateTime now, {
    required int firstWeekday,
    String? exerciseId,
  }) {
    final workouts = <String, int>{};
    final lastDone = <String, DateTime>{};
    for (final s in history.sessions) {
      if (s.isDeleted) continue;
      final ids = {
        for (final e in history.setsBySession[s.id] ?? const <SetEntry>[])
          if (e.setType.countsForPr && e.actualWeight > 0 && e.actualReps > 0) e.exerciseId,
      };
      for (final id in ids) {
        if (library.find(id)?.tracking != ExerciseTracking.weightReps) continue;
        workouts[id] = (workouts[id] ?? 0) + 1;
        final last = lastDone[id];
        if (last == null || s.date.isAfter(last)) lastDone[id] = s.date;
      }
    }
    if (workouts.isEmpty) return null;
    final focus = (workouts[exerciseId] ?? 0) >= 2 ? exerciseId : null;
    // The most workouts; of two alike, the one done last.
    final id = focus ?? workouts.keys.reduce((a, b) {
      final byCount = workouts[a]!.compareTo(workouts[b]!);
      if (byCount != 0) return byCount > 0 ? a : b;
      return lastDone[b]!.isAfter(lastDone[a]!) ? b : a;
    });
    final all = InsightsPlus.series(
      exerciseId: id,
      metric: InsightMetric.adjustedE1rm,
      sessions: history.sessions,
      setsBySession: history.setsBySession,
    );
    if (all.length < 2) return null;
    final recent = [for (final p in all) if (ChartRange.fourMonths.includes(p.date, now)) p];
    final best = all.reduce((a, b) => b.value > a.value + PrService.epsilonKg ? b : a);
    final plateau = InsightsPlus.plateaus(sessions: history.sessions, setsBySession: history.setsBySession, now: now)
        .where((p) => p.exerciseId == id)
        .firstOrNull;
    final balance = InsightsPlus.balance(
      sessions: history.sessions,
      setsBySession: history.setsBySession,
      trackingOf: (e) => library.find(e)?.tracking ?? ExerciseTracking.weightReps,
      firstWeekday: firstWeekday,
    ).firstOrNull;
    return _LiftTrend(
      name: library.find(id)!.displayName,
      points: recent.length >= 2 && focus == null ? recent : all,
      best: best,
      plateau: plateau,
      balance: balance,
      balanceName: balance == null ? null : library.find(balance.exerciseId)?.displayName ?? tr('Exercise'),
    );
  }
}

/// Insights+ on the lifter's own log, or an example of it before there is
/// one to work from.
class _FromYourLog extends StatelessWidget {
  const _FromYourLog({this.exerciseId});

  final String? exerciseId;

  @override
  Widget build(BuildContext context) {
    final history = context.watch<HistoryStore?>();
    final library = context.watch<LibraryStore?>();
    final weekStart = context.select<SettingsController?, int>((s) => s?.weekStart ?? DateTime.monday);
    final trend = history == null || library == null
        ? null
        : _LiftTrend.of(history, library, clock.now(), firstWeekday: weekStart, exerciseId: exerciseId);
    return trend == null ? const _ExampleTrend() : _YourTrend(trend: trend);
  }
}

/// The small line over a card: what it is.
class _Kicker extends StatelessWidget {
  const _Kicker({required this.text, this.tag});
  final String text;
  final String? tag;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Wrap(
      spacing: AppSpacing.sm,
      runSpacing: AppSpacing.xs,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.insights_rounded, size: 18, color: p.accentLarge),
            const SizedBox(width: AppSpacing.xs),
            Flexible(
              child: Text(text, style: TextStyle(color: p.accentText, fontSize: 13, fontWeight: FontWeight.w700)),
            ),
          ],
        ),
        if (tag != null) _Tag(tag!, filled: false),
      ],
    );
  }
}

/// One of Insights+'s checks on the lifter's log: plateau, left and right,
/// their program.
class _Check extends StatelessWidget {
  const _Check({required this.icon, required this.color, required this.title, required this.body});
  final IconData icon;
  final Color color;
  final String title;
  final String body;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Padding(
      padding: const EdgeInsets.only(top: AppSpacing.md),
      child: MergeSemantics(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(icon, size: 20, color: color),
            const SizedBox(width: AppSpacing.sm),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: TextStyle(color: p.textPrimary, fontWeight: FontWeight.w700)),
                  Text(body, style: TextStyle(color: p.textSecondary, fontSize: 13, height: 1.35)),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _YourTrend extends StatelessWidget {
  const _YourTrend({required this.trend});
  final _LiftTrend trend;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final unit = context.select<SettingsController?, WeightUnit>((s) => s?.unit ?? WeightUnit.kg);
    final t = trend;
    final first = t.points.first, last = t.points.last;
    final delta = last.value - first.value;
    final day = DateFormat.MMMd();
    final since = day.format(first.date);
    final sign = delta > 0 ? '+' : '−';
    final change = delta.abs() <= PrService.epsilonKg
        ? tr('Level since {0}', [since])
        : tr('{0} since {1}', [ltrIsolate('$sign${unit.format(delta.abs())}'), since]);
    final now = clock.now();
    final plateau = t.plateau;
    final balance = t.balance;
    // The running program that has training maxes: Pro's raise is for it
    // (Routines offers it there once Pro is on sale).
    final routines = context.watch<RoutineStore?>();
    final program = routines?.activeProgram;
    final raises = program != null && usesTrainingMax(context, program);
    String side(double v) => balance!.metric.format(v, unit);
    return GlassPanel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _Kicker(text: tr('Insights+ on your log')),
          const SizedBox(height: AppSpacing.sm),
          Text(t.name, style: TextStyle(color: p.textPrimary, fontSize: 17, fontWeight: FontWeight.w700)),
          const SizedBox(height: AppSpacing.xs),
          MergeSemantics(
            child: Wrap(
              spacing: AppSpacing.sm,
              runSpacing: AppSpacing.xs,
              crossAxisAlignment: WrapCrossAlignment.end,
              children: [
                // Under the plans' prices: the billed price is the biggest
                // number on the screen (Masareefy row 2).
                Text(unit.format(last.value), style: AppType.numeral(22, color: p.textPrimary)),
                Text(tr('Est. 1RM, RPE-adjusted'), style: TextStyle(color: p.textSecondary, fontSize: 13)),
              ],
            ),
          ),
          const SizedBox(height: AppSpacing.xs),
          Text(
            change,
            style: TextStyle(
              color: delta > PrService.epsilonKg ? p.successText : p.textSecondary,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: AppSpacing.sm),
          // From its first point to today, by date, oldest at the start.
          SparkLine(
            values: [for (final x in t.points) unit.fromKg(x.value)],
            positions: chartPositions([for (final x in t.points) x.date], now: now),
            height: 104,
            semanticLabel: tr('{0}, estimated 1RM: {1} on {2}, {3} on {4}',
                [t.name, unit.format(first.value), since, unit.format(last.value), day.format(last.date)]),
          ),
          const SizedBox(height: AppSpacing.xs),
          ExcludeSemantics(
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(since, style: Theme.of(context).textTheme.bodySmall),
                Text(day.format(now), style: Theme.of(context).textTheme.bodySmall),
              ],
            ),
          ),
          _Check(
            icon: plateau != null ? Icons.trending_flat_rounded : Icons.trending_up_rounded,
            color: plateau != null ? p.warningText : p.successText,
            title: tr('Plateau check'),
            body: plateau != null
                ? tr('No new best in {0}, over {1}. Best: {2} est. 1RM on {3}.', [
                    plural(plateau.weeks, 'week'),
                    plural(plateau.workoutsSince, 'workout'),
                    unit.format(plateau.best),
                    day.format(plateau.bestOn),
                  ])
                : tr('Not stalled: your best, {0}, was on {1}.', [unit.format(t.best.value), day.format(t.best.date)]),
          ),
          if (balance != null)
            _Check(
              icon: Icons.balance_rounded,
              color: p.accentLarge,
              title: tr('Left and right: {0}', [t.balanceName!]),
              body: switch (balance.latest.weaker) {
                Side.left => tr('Your left side is {0} behind: {1} against {2}.',
                    ['${(balance.latest.gap * 100).round()}%', side(balance.latest.left), side(balance.latest.right)]),
                Side.right => tr('Your right side is {0} behind: {1} against {2}.',
                    ['${(balance.latest.gap * 100).round()}%', side(balance.latest.right), side(balance.latest.left)]),
                null => tr('Even: left {0}, right {1}.', [side(balance.latest.left), side(balance.latest.right)]),
              },
            ),
          if (raises)
            _Check(
              icon: Icons.view_week_rounded,
              color: p.accentLarge,
              title: tr(program.name),
              body: tr('After each cycle, Pro works out its new training maxes from your + sets.'),
            ),
        ],
      ),
    );
  }
}

/// Before there is a log to work from: what the card shows, marked as an
/// example, with no numbers on it.
class _ExampleTrend extends StatelessWidget {
  const _ExampleTrend();

  /// The shape of a lift climbing, levelling off and climbing again.
  static const _shape = [100.0, 101.5, 101.0, 103.5, 105.0, 104.5, 105.0, 107.5, 109.0, 108.5, 111.0, 112.5];

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return GlassPanel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _Kicker(text: _latinName(tr('Insights+')), tag: tr('Example')),
          const SizedBox(height: AppSpacing.sm),
          Text(
            tr('Your most-trained lift, worked out for you'),
            style: TextStyle(color: p.textPrimary, fontSize: 17, fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: AppSpacing.sm),
          SparkLine(
            values: _shape,
            height: 96,
            semanticLabel: tr('An example chart of an estimated 1RM going up over three months'),
          ),
          const SizedBox(height: AppSpacing.sm),
          Text(
            tr('Log a lift in two workouts and this is yours: its RPE-adjusted estimated 1RM over time, and a heads-up when it stalls.'),
            style: TextStyle(color: p.textSecondary, height: 1.35),
          ),
        ],
      ),
    );
  }
}

/// Every Pro feature, one line each with its icon ([ProBenefit]); the one a
/// Pro badge opened the screen on with its points.
class _Benefits extends StatelessWidget {
  const _Benefits({this.highlight});
  final ProFeature? highlight;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return GlassPanel(
      padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg, vertical: AppSpacing.xs),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final (i, b) in ProBenefit.values.indexed) ...[
            if (i > 0) Divider(height: 1, color: p.glassBorder),
            _BenefitRow(benefit: b, open: b.feature != null && b.feature == highlight),
          ],
        ],
      ),
    );
  }
}

class _BenefitRow extends StatelessWidget {
  const _BenefitRow({required this.benefit, required this.open});
  final ProBenefit benefit;

  /// Opened from this feature's Pro badge: its points under it.
  final bool open;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final feature = benefit.feature;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: AppSpacing.md),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          DecoratedBox(
            decoration: BoxDecoration(color: p.accentLarge.withValues(alpha: 0.16), shape: BoxShape.circle),
            child: SizedBox.square(dimension: 36, child: Icon(_iconFor(benefit), size: 20, color: p.accentLarge)),
          ),
          const SizedBox(width: AppSpacing.md),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                MergeSemantics(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Wrap(
                        spacing: AppSpacing.sm,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Text(
                            _latinName(tr(benefit.title)),
                            style: TextStyle(color: p.textPrimary, fontWeight: FontWeight.w700),
                          ),
                          if (feature != null && !feature.isAvailable)
                            Text(tr('Coming soon'), style: TextStyle(color: p.textSecondary, fontSize: 12)),
                        ],
                      ),
                      const SizedBox(height: 2),
                      Text(tr(benefit.detail), style: TextStyle(color: p.textSecondary, fontSize: 13.5, height: 1.3)),
                    ],
                  ),
                ),
                if (open && feature != null) ...[
                  const SizedBox(height: AppSpacing.sm),
                  for (final point in feature.points) ProPoint(tr(point)),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Under the plans: how to cancel, then the free promise, a tap away. That
/// nothing logged is locked when Pro ends is the screen's small print, at
/// its foot (owner, 18 Oct).
class _Reassurance extends StatelessWidget {
  const _Reassurance({required this.store, required this.subscriptions});
  final String store;

  /// Whether to say how a subscription is cancelled (not to a lifetime owner).
  final bool subscriptions;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    Widget line(IconData icon, String text) => Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.sm),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 18, color: p.success),
          const SizedBox(width: AppSpacing.sm),
          Expanded(child: Text(text, style: TextStyle(color: p.textSecondary, fontSize: 13.5, height: 1.35))),
        ],
      ),
    );
    return Padding(
      padding: const EdgeInsetsDirectional.only(start: AppSpacing.xs),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (subscriptions) line(Icons.event_available_rounded, tr('Cancel a subscription anytime in {0}.', [store])),
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: TextButton.icon(
              onPressed: () => FreePromiseScreen.push(context),
              style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
              icon: const Icon(Icons.verified_user_outlined, size: 18),
              label: Text(tr('What stays free, for good')),
            ),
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
    final besideLifetime = pro.source == ProSource.lifetime && s?.renewingBeside != null;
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
          // Lifetime bought over a subscription the store still bills (the
          // stores don't cancel it): said here too, beside Manage, since the
          // dialog after buying shows once.
          if (besideLifetime) ...[
            const SizedBox(height: AppSpacing.sm),
            Text(
              tr('You have Pro for life now, but your subscription still renews. Cancel it in {0} so you aren\'t charged again.', [store]),
              style: TextStyle(color: p.accentText, height: 1.35),
            ),
          ],
          if (pro.source == ProSource.subscription || besideLifetime) ...[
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

/// A short label on a plan or a card: filled with the 15 kg plate's yellow
/// (dark text, about 8:1), or outlined in the accent's
/// text shade.
class _Tag extends StatelessWidget {
  const _Tag(this.text, {required this.filled});
  final String text;
  final bool filled;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: filled ? PlateColors.yellow : null,
        border: filled ? null : Border.all(color: p.accentText),
        borderRadius: BorderRadius.circular(AppRadii.pill),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
        child: Text(
          text,
          style: TextStyle(
            color: filled ? PlateColors.rubber : p.accentText,
            fontSize: 12,
            fontWeight: FontWeight.w800,
          ),
        ),
      ),
    );
  }
}

/// A plan's name, its period ("/ year", "once"), the line on what it is,
/// and whether it is at the founders price.
({String name, String per, String detail, bool founders}) _planWords(BuildContext context, PlanOffer offer) {
  // A store trial says what it costs after it (guideline 3.1.2, Play's
  // free-trial rules): the price the card shows, from its first charge.
  final trial = offer.freeTrialDays;
  // The founders window's real end date (decisions.md); no countdown.
  // Also in a build that sells before the window's first day: it sells
  // at the founders price, and the buyer is a Founder.
  final founders = offer.plan == ProPlan.lifetime && Founders.foundersPriceAt(context.read<ProController>().now);
  final (String name, String per, String detail) = switch (offer.plan) {
    ProPlan.yearly => (
      tr('Yearly'),
      tr('/ year'),
      trial != null
          ? tr('{0} days free, then {1} a year. Cancel anytime.', ['$trial', offer.priceString])
          : tr('Renews every year. Cancel anytime.'),
    ),
    ProPlan.monthly => (
      tr('Monthly'),
      tr('/ month'),
      trial != null
          ? tr('{0} days free, then {1} a month. Cancel anytime.', ['$trial', offer.priceString])
          : tr('Renews every month. Cancel anytime.'),
    ),
    ProPlan.yearlyPrepaid => (tr('12 months, paid up front'), '', tr('No auto-renew. Top up when it ends.')),
    ProPlan.lifetime => (
      tr('Lifetime'),
      tr('once'),
      founders
          ? tr('Founders price until {0}. Pay once, Pro for good.', [DateFormat.yMMMd().format(Founders.endsAt!.subtract(const Duration(days: 1)))])
          : tr('Pay once. Pro for good, honoured forever.'),
    ),
  };
  return (name: name, per: per, detail: detail, founders: founders);
}

/// The plans side by side ([ProScreen]'s phones): each card its name, the
/// store's price as the biggest thing on it, and its period; Yearly's
/// saving, or the founders price, on a band over its card. The chosen one
/// is outlined, its band filled.
class _PlanRow extends StatelessWidget {
  const _PlanRow({
    required this.offers,
    required this.selected,
    required this.current,
    required this.saving,
    required this.onSelect,
  });

  final List<PlanOffer> offers;
  final PlanOffer? selected;

  /// The lifter's own subscription's plan.
  final ProPlan? current;
  final int? saving;
  final ValueChanged<PlanOffer>? onSelect;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final (i, offer) in offers.indexed) ...[
            if (i > 0) const SizedBox(width: AppSpacing.sm),
            Expanded(child: _tile(context, p, offer)),
          ],
        ],
      ),
    );
  }

  Widget _tile(BuildContext context, AppPalette p, PlanOffer offer) {
    final words = _planWords(context, offer);
    final on = offer == selected;
    final band = switch (offer.plan) {
      ProPlan.yearly when saving != null => tr('Save {0}%', ['$saving']),
      ProPlan.lifetime when words.founders => tr('Founders'),
      _ => null,
    };
    return Semantics(
      inMutuallyExclusiveGroup: true,
      selected: on,
      child: GlassPanel(
        strong: on,
        // The selection edge, 2 dp (owner, 18 Oct), as the stacked cards'.
        borderColor: on ? p.selectionEdge : null,
        borderWidth: on ? 2 : 1,
        padding: EdgeInsets.zero,
        onTap: onSelect == null ? null : () => onSelect!(offer),
        child: Column(
          children: [
            // A band across the card's top, Hevy's "Save 33%": the 15 kg
            // plate's yellow when chosen (about 8:1 with its dark text on
            // either theme). Every card keeps its room, so the names line up.
            Container(
              height: 26,
              width: double.infinity,
              color: band == null ? null : (on ? PlateColors.yellow : p.textPrimary.withValues(alpha: 0.08)),
              alignment: Alignment.center,
              padding: const EdgeInsets.symmetric(horizontal: AppSpacing.xs),
              child: band == null
                  ? null
                  : FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(
                        band,
                        style: TextStyle(
                          color: on ? PlateColors.rubber : p.textSecondary,
                          fontSize: 12.5,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
            ),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(AppSpacing.sm, AppSpacing.md, AppSpacing.sm, AppSpacing.md),
                child: Column(
                  children: [
                    Text(
                      words.name,
                      textAlign: TextAlign.center,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: p.textPrimary, fontSize: 16, fontWeight: FontWeight.w700),
                    ),
                    const SizedBox(height: AppSpacing.sm),
                    // Exactly what the store says, the biggest thing on the
                    // card (Masareefy row 2), smaller only to fit.
                    FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(offer.priceString, style: AppType.numeral(22, color: p.textPrimary)),
                    ),
                    if (words.per.isNotEmpty) ...[
                      const SizedBox(height: 2),
                      Text(words.per, style: TextStyle(color: p.textSecondary, fontSize: 13)),
                    ],
                    if (current == offer.plan) ...[
                      const SizedBox(height: AppSpacing.xs),
                      Text(tr('Your plan'), style: TextStyle(color: p.accentText, fontSize: 12)),
                    ],
                  ],
                ),
              ),
            ),
          ],
        ),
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
    required this.allPrices,
    this.saving,
  });

  final PlanOffer offer;
  final bool selected;
  final bool current;
  final VoidCallback? onTap;

  /// Yearly's saving against 12 × Monthly, in whole percent
  /// ([PlanOffer.yearlySaving]).
  final int? saving;

  /// Every plan's price on screen: the cards lay their prices out alike.
  final List<String> allPrices;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final (:name, :per, :detail, :founders) = _planWords(context, offer);
    // The yearly plan's per-month equivalent, smaller and under it: the
    // billed price stays the biggest number (Masareefy row 2: Apple
    // rejected a card whose per-month figure was).
    final perMonth = offer.plan == ProPlan.yearly ? offer.pricePerMonthString : null;
    // Exactly what the store says.
    final priceStyle = AppType.numeral(26, color: p.textPrimary);
    final price = Text(offer.priceString, style: priceStyle);
    final period = per.isEmpty ? null : Text(per, style: TextStyle(color: p.textSecondary, fontSize: 12));
    return LayoutBuilder(builder: (context, constraints) {
      // The prices go under the names above 130% text, or when one of them
      // would take over a third of its card: beside it, a long store price
      // ("EGP 2,999.99" is about 190 dp at 200%) left the name a sliver,
      // broken mid-word. All the cards alike, so the prices line up.
      double width(String text) {
        final painter = TextPainter(
          text: TextSpan(text: text, style: priceStyle),
          textDirection: Directionality.of(context),
          textScaler: MediaQuery.textScalerOf(context),
          maxLines: 1,
        )..layout();
        final w = painter.width;
        painter.dispose();
        return w;
      }

      final large = isLargeText(context) || allPrices.any((t) => width(t) > constraints.maxWidth / 3);
      return Semantics(
        inMutuallyExclusiveGroup: true,
        selected: selected,
        button: true,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 64),
          child: GlassPanel(
            strong: selected,
            // The selection edge, 2 dp (owner, 18 Oct): the yellow is 1.6:1
            // on chalk, so its text shade there.
            borderColor: selected ? p.selectionEdge : null,
            borderWidth: selected ? 2 : 1,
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
                        runSpacing: AppSpacing.xs,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Text(
                            name,
                            style: TextStyle(color: p.textPrimary, fontWeight: FontWeight.w700),
                          ),
                          if (saving != null) _Tag(tr('Save {0}%', ['$saving']), filled: true),
                          if (founders) _Tag(tr('Founders'), filled: false),
                          if (current)
                            Text(tr('Your plan'), style: TextStyle(color: p.accentText, fontSize: 12)),
                        ],
                      ),
                      if (large) ...[
                        const SizedBox(height: AppSpacing.xs),
                        Wrap(
                          spacing: AppSpacing.xs,
                          crossAxisAlignment: WrapCrossAlignment.end,
                          children: [price, ?period],
                        ),
                      ],
                      const SizedBox(height: 2),
                      Text(detail, style: TextStyle(color: p.textSecondary, fontSize: 13)),
                      if (perMonth != null)
                        Text(
                          tr('About {0} a month', [perMonth]),
                          style: TextStyle(color: p.textSecondary, fontSize: 13),
                        ),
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
    });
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
