import 'dart:async';
import 'dart:convert';
import 'dart:ui' show PlatformDispatcher;

import 'package:shared_preferences/shared_preferences.dart';

import '../../config/pricing.dart';
import 'billing.dart';
import 'billing_config.dart';
import 'entitlements.dart';

/// The test store: used in tests, and in builds without a RevenueCat key
/// (debug runs, `DEMO_DATA` builds). Nothing is charged.
///
/// It models the parts of a real store the app depends on: purchases belong
/// to the store account on the phone and are attached to one store
/// customer; signing in aliases an anonymous customer's purchases to the
/// account; signing out starts a new anonymous customer; restore moves the
/// purchases to the current customer; offline calls fail, or (with
/// [staleWhenOffline]) return the last answer like RevenueCat's own cache.
/// Tests drive it through the public fields and the `grant…`/[refund]
/// helpers.
class FakeBilling implements Billing {
  FakeBilling({
    String? countryCode,
    DateTime Function()? clock,
    this.purchasesEnabled = true,
    SharedPreferences? prefs,
  }) : countryCode = countryCode ?? _deviceCountry(),
       _now = clock ?? DateTime.now,
       _prefs = prefs {
    _load();
  }

  static const kState = 'billing.fake.state';
  static const _anonymousPrefix = r'$RCAnonymousID:test-';

  /// Prices come from `Pricing` for this country.
  final String? countryCode;

  /// False in release builds without a key: the test store must never hand
  /// out Pro for free in a shipped app.
  final bool purchasesEnabled;

  final DateTime Function() _now;
  final SharedPreferences? _prefs;
  final _changes = StreamController<StoreEntitlement>.broadcast();

  /// False: every call fails with [BillingErrorCode.network].
  bool online = true;

  /// While offline, answer with the last answer (as RevenueCat does with
  /// its cached CustomerInfo) instead of failing.
  bool staleWhenOffline = false;

  /// False: a phone without Google Play; [configure] fails.
  bool hasStore = true;

  /// Thrown by the next store call, then cleared.
  BillingFailure? nextFailure;

  /// The next purchase ends this way instead of completing.
  PurchaseStatus? nextPurchaseStatus;

  /// Signing in to the store fails (as offline) and leaves the customer as
  /// it was: the anonymous id a purchase must not land on.
  bool logInFails = false;

  /// When set, purchases wait for it (to test busy states).
  Completer<void>? purchaseGate;

  /// When set, [refresh] waits for it (a slow network answer).
  Completer<void>? refreshGate;

  /// The free days the store gives this customer on Yearly ([PlanOffer.freeTrialDays];
  /// the stores' 7 for new subscribers), to see the trial's wording in QA
  /// and tests; none by default.
  int? yearlyTrialDays;

  /// The store the purchases were made in, as RevenueCat says it; unknown by
  /// default, so the screens name this phone's.
  BillingStore? boughtIn;

  var configured = false;
  var storeMessagesShown = 0;
  final purchases = <ProPlan>[];

  // The store account on this phone.
  var _ownsLifetime = false;
  DateTime? _lifetimeBoughtAt;
  DateTime? _subscriptionEnds;
  ProPlan? _subscriptionPlan;
  var _subscriptionRenews = false;
  var _subscriptionTrial = false;
  var _billingIssue = false;

  /// Play's account hold: the grace period ran out with the payment still
  /// declined, so the store reports no Pro until it is fixed.
  var _onHold = false;

  /// The store customer the purchases are attached to.
  String? _ownedBy;
  late String _customer;
  var _anonymousCount = 0;
  StoreEntitlement? _lastAnswer;

  String get customerId => _customer;
  bool get isAnonymous => _customer.startsWith(_anonymousPrefix);

  @override
  bool get isTestStore => true;

  @override
  bool get simulatesSales => isTestStore && purchasesEnabled;

  static String? _deviceCountry() {
    if (BillingConfig.testCountry.isNotEmpty) return BillingConfig.testCountry;
    return PlatformDispatcher.instance.locale.countryCode;
  }

  // ---- Billing ----------------------------------------------------------------

  @override
  Future<void> configure({String? appUserId}) async {
    if (!hasStore) {
      throw const BillingFailure(BillingErrorCode.storeUnavailable, 'no store on this device');
    }
    // Like the SDK, an unidentified start keeps the last customer.
    if (appUserId != null) _customer = appUserId;
    configured = true;
    _save();
  }

  @override
  Future<StoreEntitlement> identify(String? appUserId) async {
    _check();
    if (appUserId != null && logInFails) {
      throw const BillingFailure(BillingErrorCode.network, 'logIn failed');
    }
    if (appUserId == null) {
      if (!isAnonymous) _customer = _newAnonymous();
    } else if (appUserId != _customer) {
      // Logging in from an anonymous customer keeps what it bought.
      if (isAnonymous && _ownedBy == _customer) _ownedBy = appUserId;
      _customer = appUserId;
    }
    _save();
    return _answer();
  }

  @override
  Future<bool> isIdentifiedAs(String? appUserId) async =>
      appUserId == null ? isAnonymous : _customer == appUserId;

  @override
  Future<StoreEntitlement> refresh() async {
    await refreshGate?.future;
    if (!online && staleWhenOffline && _lastAnswer != null) return _staleAnswer(_lastAnswer!);
    _check();
    return _answer();
  }

  @override
  Stream<StoreEntitlement> get changes => _changes.stream;

  @override
  Future<List<PlanOffer>> offerings({String? placement}) async {
    placements.add(placement);
    if (!purchasesEnabled) {
      throw const BillingFailure(BillingErrorCode.storeUnavailable, 'no purchases in this build');
    }
    _check();
    return [
      for (final plan in Pricing.plansFor(countryCode))
        if (Pricing.listPrice(plan, countryCode) case final money?)
          PlanOffer(
            id: _packageFor(plan),
            plan: plan,
            priceString: money.format(),
            // As a store works it out, from the list price.
            pricePerMonthString:
                plan == ProPlan.yearly ? Money(money.currency, (money.minor / 12).round()).format() : null,
            freeTrialDays: plan == ProPlan.yearly ? yearlyTrialDays : null,
            price: money.amount,
            currencyCode: money.currency,
          ),
    ];
  }

  @override
  Future<Set<String>?> offersOff() async => remoteOffersOff;

  @override
  Future<void> tagSource(String source) async => sources.add(source);

  @override
  Future<PurchaseOutcome> purchase(PlanOffer offer) async {
    if (!purchasesEnabled) {
      throw const BillingFailure(BillingErrorCode.storeUnavailable, 'no purchases in this build');
    }
    _check();
    await purchaseGate?.future;
    final status = nextPurchaseStatus;
    nextPurchaseStatus = null;
    if (status == PurchaseStatus.cancelled) return const PurchaseOutcome.cancelled();
    if (status == PurchaseStatus.pending) return const PurchaseOutcome.pending();
    if (offer.plan == ProPlan.lifetime && _ownsLifetime) {
      throw const BillingFailure(BillingErrorCode.alreadyOwned);
    }
    _grant(offer.plan);
    _ownedBy = _customer;
    purchases.add(offer.plan);
    _save();
    final answer = _answer();
    _changes.add(answer);
    return PurchaseOutcome(PurchaseStatus.purchased, answer);
  }

  @override
  Future<StoreEntitlement> restore() async {
    _check();
    if (_ownsAnything) _ownedBy = _customer;
    _save();
    return _answer();
  }

  @override
  Future<Uri?> managementUrl() async => null;

  @override
  Future<void> showStoreMessages() async => storeMessagesShown++;

  @override
  Future<void> dispose() => _changes.close();

  // ---- test helpers -------------------------------------------------------------

  /// What [offersOff] answers.
  Set<String>? remoteOffersOff = const {};

  /// Every [offerings] call's placement, and every [tagSource], in order.
  final placements = <String?>[];
  final sources = <String>[];

  /// The store account bought lifetime, attached to the current customer.
  void grantLifetime({DateTime? at}) {
    _grant(ProPlan.lifetime);
    if (at != null) _lifetimeBoughtAt = at;
    _ownedBy = _customer;
    _save();
  }

  /// [trial]: in the store's free trial, which ends at [endsAt].
  void grantSubscription({
    ProPlan plan = ProPlan.yearly,
    required DateTime endsAt,
    bool renews = true,
    bool trial = false,
  }) {
    _subscriptionPlan = plan;
    _subscriptionEnds = endsAt;
    _subscriptionRenews = renews;
    _subscriptionTrial = trial;
    _ownedBy = _customer;
    _save();
  }

  /// The lifter turned off auto-renew in the store (still Pro until the end).
  void cancelRenewal() {
    _subscriptionRenews = false;
    _save();
  }

  /// Every purchase is refunded and revoked.
  void refund() {
    _ownsLifetime = false;
    _lifetimeBoughtAt = null;
    _subscriptionEnds = null;
    _subscriptionPlan = null;
    _subscriptionRenews = false;
    _subscriptionTrial = false;
    _save();
  }

  /// The renewal payment was declined: the store's grace period keeps the
  /// subscription active (until its [grantSubscription] end) while it
  /// retries. Off: the payment went through.
  set billingIssue(bool on) {
    _billingIssue = on;
    if (!on) _onHold = false;
    _save();
  }

  /// The grace period ended unpaid (Play's account hold): Pro ends, as at
  /// an expiry, until [billingIssue] is set false.
  void accountHold() {
    _billingIssue = true;
    _onHold = true;
  }

  /// Pushes the current answer to [changes], as the store does after a
  /// renewal or a purchase finished elsewhere.
  void pushChange() => _changes.add(_answer());

  // ---- internals ----------------------------------------------------------------

  bool get _ownsAnything => _ownsLifetime || _subscriptionEnds != null;

  void _check() {
    final failure = nextFailure;
    if (failure != null) {
      nextFailure = null;
      throw failure;
    }
    if (!online) throw const BillingFailure(BillingErrorCode.network, 'offline');
  }

  void _grant(ProPlan plan) {
    final now = _now();
    switch (plan) {
      case ProPlan.lifetime:
        _ownsLifetime = true;
        _lifetimeBoughtAt ??= now;
      case ProPlan.monthly:
      case ProPlan.yearly:
      case ProPlan.yearlyPrepaid:
        final start = _subscriptionEnds != null && _subscriptionEnds!.isAfter(now)
            ? _subscriptionEnds!
            : now;
        _subscriptionPlan = plan;
        _subscriptionEnds = start.add(Duration(days: plan == ProPlan.monthly ? 30 : 365));
        _subscriptionRenews = plan.renews;
        _subscriptionTrial = false;
    }
  }

  StoreEntitlement _answer() {
    final now = _now();
    final mine = _ownedBy == _customer;
    final ends = _subscriptionEnds;
    final StoreEntitlement answer;
    if (mine && _ownsLifetime) {
      // Buying lifetime cancels no subscription: RevenueCat shows lifetime,
      // with the one still billed beside it.
      final beside = ends != null && now.isBefore(ends) && !_onHold && (_subscriptionRenews || _billingIssue);
      answer = StoreEntitlement(
        source: ProSource.lifetime,
        verifiedAt: now,
        customerId: _customer,
        productId: BillingConfig.playLifetime,
        plan: ProPlan.lifetime,
        purchasedAt: _lifetimeBoughtAt,
        boughtIn: boughtIn,
        renewingBeside: beside
            ? (endsAt: ends, trial: _subscriptionTrial && _subscriptionRenews && !_billingIssue, boughtIn: boughtIn)
            : null,
      );
    } else if (mine && ends != null && now.isBefore(ends) && !_onHold) {
      answer = StoreEntitlement(
        source: ProSource.subscription,
        verifiedAt: now,
        expiresAt: ends,
        // As RevenueCat's SDK says it: no "will renew" during a billing issue.
        willRenew: _subscriptionRenews && !_billingIssue,
        billingIssue: _billingIssue,
        trial: _subscriptionTrial,
        customerId: _customer,
        productId: BillingConfig.playSubscription,
        plan: _subscriptionPlan,
        boughtIn: boughtIn,
      );
    } else {
      answer = StoreEntitlement.none(verifiedAt: now, customerId: _customer);
    }
    _lastAnswer = answer;
    return answer;
  }

  /// The SDK's offline copy: the old request time, with expiry re-checked.
  StoreEntitlement _staleAnswer(StoreEntitlement last) {
    final ends = last.expiresAt;
    if (last.source == ProSource.subscription && ends != null && !_now().isBefore(ends)) {
      return StoreEntitlement.none(verifiedAt: last.verifiedAt, customerId: last.customerId);
    }
    return last;
  }

  String _newAnonymous() => '$_anonymousPrefix${++_anonymousCount}';

  static String _packageFor(ProPlan plan) => switch (plan) {
    ProPlan.monthly => BillingConfig.monthlyPackage,
    ProPlan.yearly => BillingConfig.yearlyPackage,
    ProPlan.yearlyPrepaid => BillingConfig.prepaidPackage,
    ProPlan.lifetime => BillingConfig.lifetimePackage,
  };

  /// In app runs the test store remembers its purchases across launches,
  /// like a real store account would.
  void _load() {
    _customer = _newAnonymous();
    final raw = _prefs?.getString(kState);
    if (raw == null) return;
    try {
      final j = jsonDecode(raw) as Map<String, dynamic>;
      _ownsLifetime = j['lifetime'] == true;
      final bought = j['lifetimeBoughtAt'] as int?;
      _lifetimeBoughtAt = bought == null ? null : DateTime.fromMillisecondsSinceEpoch(bought);
      final ends = j['subscriptionEnds'] as int?;
      _subscriptionEnds = ends == null ? null : DateTime.fromMillisecondsSinceEpoch(ends);
      _subscriptionPlan = ProPlan.values.where((p) => p.name == j['plan']).firstOrNull;
      _subscriptionRenews = j['renews'] == true;
      _subscriptionTrial = j['trial'] == true;
      _ownedBy = j['ownedBy'] as String?;
      _anonymousCount = (j['anonymousCount'] as int?) ?? _anonymousCount;
      _customer = (j['customer'] as String?) ?? _customer;
    } catch (_) {
      // A broken test-store record only loses test purchases.
    }
  }

  void _save() {
    final prefs = _prefs;
    if (prefs == null) return;
    prefs.setString(
      kState,
      jsonEncode({
        'lifetime': _ownsLifetime,
        'lifetimeBoughtAt': _lifetimeBoughtAt?.millisecondsSinceEpoch,
        'subscriptionEnds': _subscriptionEnds?.millisecondsSinceEpoch,
        'plan': _subscriptionPlan?.name,
        'renews': _subscriptionRenews,
        'trial': _subscriptionTrial,
        'ownedBy': _ownedBy,
        'customer': _customer,
        'anonymousCount': _anonymousCount,
      }),
    );
  }
}
