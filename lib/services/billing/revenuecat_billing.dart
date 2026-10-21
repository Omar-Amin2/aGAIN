import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:purchases_flutter/purchases_flutter.dart';

import '../../config/pricing.dart';
import 'billing.dart';
import 'billing_config.dart';
import 'entitlements.dart';

/// Google Play and the App Store through RevenueCat (`purchases_flutter`),
/// behind [Billing]. RevenueCat validates receipts and tracks renewals,
/// grace periods and refunds, so the app needs no server (money.md §2.1).
class RevenueCatBilling implements Billing {
  RevenueCatBilling({required this.apiKey, RevenueCatClient? client, DateTime Function()? clock})
    : _client = client ?? const RevenueCatClient(),
      _now = clock ?? DateTime.now;

  final String apiKey;
  final RevenueCatClient _client;
  final DateTime Function() _now;
  final _changes = StreamController<StoreEntitlement>.broadcast();

  /// The packages behind the last [offerings], by id, for [purchase].
  final _packages = <String, Package>{};
  var _listening = false;

  @override
  bool get isTestStore => false;

  @override
  bool get simulatesSales => false;

  @override
  Future<void> configure({String? appUserId}) => _guard(() async {
    final config = PurchasesConfiguration(apiKey)
      ..appUserID = appUserId
      // Prepaid plans (Egypt, India) report a pending top-up instead of failing.
      ..pendingTransactionsForPrepaidPlansEnabled = true
      // The store's billing messages are shown by showStoreMessages(), only
      // where an upsell is allowed, never in the middle of a workout.
      ..shouldShowInAppMessagesAutomatically = false
      // Data minimisation: no advertising or device identifiers.
      ..automaticDeviceIdentifierCollectionEnabled = false;
    await _client.configure(config);
    if (!_listening) {
      _client.addCustomerInfoListener(_onCustomerInfo);
      _listening = true;
    }
  });

  void _onCustomerInfo(CustomerInfo info) {
    if (!_changes.isClosed) _changes.add(entitlementFrom(info, now: _now()));
  }

  @override
  Future<StoreEntitlement> identify(String? appUserId) => _guard(() async {
    if (appUserId != null) {
      final result = await _client.logIn(appUserId);
      return entitlementFrom(result.customerInfo, now: _now());
    }
    // logOut throws for an anonymous customer; then there's nothing to do.
    final info = await _client.isAnonymous
        ? await _client.getCustomerInfo()
        : await _client.logOut();
    return entitlementFrom(info, now: _now());
  });

  @override
  Future<bool> isIdentifiedAs(String? appUserId) => _guard(
    () async => appUserId == null ? await _client.isAnonymous : await _client.appUserId == appUserId,
  );

  @override
  Future<StoreEntitlement> refresh() =>
      _guard(() async => entitlementFrom(await _client.getCustomerInfo(), now: _now()));

  @override
  Stream<StoreEntitlement> get changes => _changes.stream;

  @override
  Future<List<PlanOffer>> offerings({String? placement}) => _guard(() async {
    final offerings = await _client.getOfferings();
    // A placement set up in RevenueCat has its own offering; one that isn't
    // (or can't be read) falls back to the current one.
    Offering? placed;
    if (placement != null) {
      try {
        placed = await _client.offeringForPlacement(placement);
      } catch (e) {
        debugPrint('No offering for placement $placement: $e');
      }
    }
    final current = placed ?? offerings.current;
    if (current == null) {
      throw const BillingFailure(BillingErrorCode.notConfigured, 'no current offering');
    }
    _packages.clear();
    final offers = <PlanOffer>[];
    final trials = await _appStoreTrials(current.availablePackages);
    for (final package in current.availablePackages) {
      final plan = planForPackage(package);
      if (plan == null) continue;
      _packages[package.identifier] = package;
      offers.add(
        offerFrom(package, plan, appStoreTrial: trials.contains(package.storeProduct.identifier)),
      );
    }
    if (offers.isEmpty) {
      throw const BillingFailure(BillingErrorCode.notConfigured, 'no known packages');
    }
    return offers;
  });

  @override
  Future<Set<String>?> offersOff() async {
    try {
      final value = (await _client.getOfferings()).current?.metadata[offersOffKey];
      if (value == null) return const {};
      if (value is List) return {for (final v in value) '$v'};
      return {'$value'};
    } catch (e) {
      debugPrint('Pro offers switch unknown: $e');
      return null;
    }
  }

  /// The current offering's metadata key that switches Pro offers off.
  static const offersOffKey = 'pro_offers_off';

  @override
  Future<void> tagSource(String source) async {
    try {
      await _client.setAttributes({'pro_source': source});
    } catch (e) {
      debugPrint('pro_source not set: $e');
    }
  }

  /// The App Store products with a free introductory offer that this
  /// customer may still take (one per subscription group, ever). The App
  /// Store lists the offer either way, so it is asked; unsure means no.
  Future<Set<String>> _appStoreTrials(List<Package> packages) async {
    final ids = [
      for (final p in packages)
        if (p.storeProduct.defaultOption == null && p.storeProduct.introductoryPrice?.price == 0)
          p.storeProduct.identifier,
    ];
    if (ids.isEmpty) return const {};
    try {
      final answers = await _client.trialEligibility(ids);
      return {
        for (final MapEntry(:key, :value) in answers.entries)
          if (value.status == IntroEligibilityStatus.introEligibilityStatusEligible) key,
      };
    } catch (e) {
      debugPrint('Trial eligibility unknown: $e');
      return const {};
    }
  }

  @override
  Future<PurchaseOutcome> purchase(PlanOffer offer) async {
    final package = _packages[offer.id];
    if (package == null) {
      throw const BillingFailure(BillingErrorCode.productUnavailable, 'offer not loaded');
    }
    try {
      final result = await _client.purchase(package, replacing: await _replacing(package));
      return PurchaseOutcome(
        PurchaseStatus.purchased,
        entitlementFrom(result.customerInfo, now: _now()),
      );
    } on PlatformException catch (e) {
      final code = _codeOf(e);
      return switch (code) {
        PurchasesErrorCode.purchaseCancelledError => const PurchaseOutcome.cancelled(),
        PurchasesErrorCode.paymentPendingError => const PurchaseOutcome.pending(),
        _ => throw failureFrom(e),
      };
    } on MissingPluginException catch (e) {
      throw BillingFailure(BillingErrorCode.storeUnavailable, e.message);
    }
  }

  /// Google Play: a switch between plans of the `pro` subscription names
  /// the one it replaces (`productChangeInfo`, the SDK's successor to
  /// `googleProductChangeInfo`), or Play may say "already owned" or sell a
  /// second subscription (Masareefy, noticed in passing). Play's default
  /// replacement keeps the time left. The App Store moves plans within the
  /// subscription group by itself, and lifetime replaces nothing.
  Future<StoreProductChangeInfo?> _replacing(Package package) async {
    final plan = planForPackage(package);
    // Play's base plans come with a default option; App Store products don't.
    if (plan == null || !plan.isSubscription || package.storeProduct.defaultOption == null) return null;
    try {
      final current = (await _client.getCustomerInfo()).entitlements.active[BillingConfig.entitlementId];
      if (current == null || !current.isActive || current.store != Store.playStore || current.expirationDate == null) {
        return null;
      }
      final from = BillingConfig.planForProduct(current.productIdentifier, basePlan: current.productPlanIdentifier);
      // The same plan again is Play's "already owned", which restores.
      if (from == null || from == plan) return null;
      return StoreProductChangeInfo(current.productIdentifier.split(':').first);
    } catch (e) {
      debugPrint('Current subscription unknown, buying without a replacement: $e');
      return null;
    }
  }

  @override
  Future<StoreEntitlement> restore() =>
      _guard(() async => entitlementFrom(await _client.restorePurchases(), now: _now()));

  @override
  Future<Uri?> managementUrl() async {
    try {
      final url = (await _client.getCustomerInfo()).managementURL;
      return url == null ? null : Uri.tryParse(url);
    } catch (_) {
      return null;
    }
  }

  @override
  Future<void> showStoreMessages() async {
    try {
      await _client.showInAppMessages();
    } catch (e) {
      debugPrint('Store messages unavailable: $e');
    }
  }

  @override
  Future<void> dispose() async {
    if (_listening) _client.removeCustomerInfoListener(_onCustomerInfo);
    _listening = false;
    await _changes.close();
  }

  Future<T> _guard<T>(Future<T> Function() op) async {
    try {
      return await op();
    } on BillingFailure {
      rethrow;
    } on PlatformException catch (e) {
      throw failureFrom(e);
    } on MissingPluginException catch (e) {
      throw BillingFailure(BillingErrorCode.storeUnavailable, e.message);
    }
  }

  // ---- mapping (pure, tested) -------------------------------------------------------

  /// What RevenueCat's [info] says about the `pro` entitlement.
  ///
  /// `requestDate` is when RevenueCat's server answered. The SDK's offline
  /// copy keeps the old date, which is how `Entitlements` knows not to
  /// downgrade on it.
  static StoreEntitlement entitlementFrom(CustomerInfo info, {required DateTime now}) {
    final verifiedAt = DateTime.tryParse(info.requestDate) ?? now;
    final customer = info.originalAppUserId;
    final e = info.entitlements.active[BillingConfig.entitlementId];
    if (e == null || !e.isActive) {
      return StoreEntitlement.none(
        verifiedAt: verifiedAt,
        customerId: customer,
        managementUrl: info.managementURL,
      );
    }
    final expires = e.expirationDate == null ? null : DateTime.tryParse(e.expirationDate!);
    return StoreEntitlement(
      // A non-expiring entitlement is the lifetime product (or a lifetime
      // grant from the dashboard).
      source: expires == null ? ProSource.lifetime : ProSource.subscription,
      verifiedAt: verifiedAt,
      expiresAt: expires,
      willRenew: e.willRenew && e.periodType != PeriodType.prepaid,
      billingIssue: e.billingIssueDetectedAt != null,
      trial: e.periodType == PeriodType.trial,
      customerId: customer,
      productId: e.productIdentifier,
      plan: BillingConfig.planForProduct(e.productIdentifier, basePlan: e.productPlanIdentifier),
      managementUrl: info.managementURL,
      purchasedAt: DateTime.tryParse(e.originalPurchaseDate),
      boughtIn: storeOf(e.store),
      renewingBeside: expires == null ? renewingBeside(info) : null,
    );
  }

  /// A subscription the store still bills while the entitlement shows
  /// lifetime: set to renew, or retrying a declined renewal in its grace
  /// period. Read from the customer's subscriptions, since the entitlement
  /// names one product only.
  static StoreRenewal? renewingBeside(CustomerInfo info) {
    for (final s in info.subscriptionsByProductIdentifier.values) {
      final renews = s.willRenew && s.periodType != PeriodType.prepaid;
      if (!s.isActive || !(renews || s.billingIssuesDetectedAt != null)) continue;
      return (
        endsAt: s.expiresDate == null ? null : DateTime.tryParse(s.expiresDate!),
        trial: renews && s.periodType == PeriodType.trial,
        boughtIn: storeOf(s.store),
      );
    }
    return null;
  }

  /// The store that bills a purchase, of the two the app sells in.
  static BillingStore? storeOf(Store store) => switch (store) {
    Store.appStore || Store.macAppStore => BillingStore.appStore,
    Store.playStore => BillingStore.playStore,
    _ => null,
  };

  static ProPlan? planForPackage(Package p) {
    if (p.identifier == BillingConfig.prepaidPackage) return ProPlan.yearlyPrepaid;
    return switch (p.packageType) {
      PackageType.monthly => ProPlan.monthly,
      PackageType.annual => ProPlan.yearly,
      PackageType.lifetime => ProPlan.lifetime,
      _ => null,
    };
  }

  /// [appStoreTrial]: the App Store says this customer may take the
  /// product's introductory offer ([_appStoreTrials]).
  static PlanOffer offerFrom(Package p, ProPlan plan, {bool appStoreTrial = false}) => PlanOffer(
    id: p.identifier,
    plan: plan,
    priceString: p.storeProduct.priceString,
    pricePerMonthString: plan == ProPlan.monthly || plan == ProPlan.lifetime
        ? null
        : p.storeProduct.pricePerMonthString,
    freeTrialDays: plan.renews ? trialDays(p.storeProduct, appStoreTrial: appStoreTrial) : null,
    price: p.storeProduct.price,
    currencyCode: p.storeProduct.currencyCode,
  );

  /// The free days before the first charge, or null. Play lists only the
  /// offers a customer may take, and a package is bought with its default
  /// option, so that option's free phase is the trial. The App Store's
  /// introductory offer counts only when [appStoreTrial] says it applies.
  static int? trialDays(StoreProduct product, {bool appStoreTrial = false}) {
    final option = product.defaultOption;
    if (option != null) {
      final free = option.freePhase;
      final period = free?.billingPeriod;
      return period == null ? null : _days(period.unit, period.value, free!.billingCycleCount);
    }
    final intro = product.introductoryPrice;
    if (!appStoreTrial || intro == null || intro.price != 0) return null;
    return _days(intro.periodUnit, intro.periodNumberOfUnits, intro.cycles);
  }

  static int? _days(PeriodUnit unit, int value, int? cycles) {
    final perUnit = switch (unit) {
      PeriodUnit.day => 1,
      PeriodUnit.week => 7,
      PeriodUnit.month => 30,
      PeriodUnit.year => 365,
      PeriodUnit.unknown => 0,
    };
    final days = perUnit * value * (cycles == null || cycles < 1 ? 1 : cycles);
    return days > 0 ? days : null;
  }

  /// RevenueCat's error code, or null when [e] isn't one of RevenueCat's.
  static PurchasesErrorCode? _codeOf(PlatformException e) {
    try {
      return PurchasesErrorHelper.getErrorCode(e);
    } on FormatException {
      return null;
    }
  }

  static BillingFailure failureFrom(PlatformException e) {
    final code = _codeOf(e);
    if (code == null) return BillingFailure(BillingErrorCode.unknown, '${e.code}: ${e.message}');
    final mapped = switch (code) {
      PurchasesErrorCode.networkError ||
      PurchasesErrorCode.offlineConnectionError ||
      PurchasesErrorCode.productRequestTimeout ||
      PurchasesErrorCode.unknownBackendError ||
      PurchasesErrorCode.unexpectedBackendResponseError ||
      PurchasesErrorCode.apiEndpointBlocked => BillingErrorCode.network,
      PurchasesErrorCode.storeProblemError => BillingErrorCode.storeProblem,
      PurchasesErrorCode.purchaseNotAllowedError ||
      PurchasesErrorCode.insufficientPermissionsError => BillingErrorCode.notAllowed,
      PurchasesErrorCode.productAlreadyPurchasedError ||
      PurchasesErrorCode.receiptAlreadyInUseError ||
      PurchasesErrorCode.receiptInUseByOtherSubscriberError ||
      PurchasesErrorCode.purchaseBelongsToOtherUser => BillingErrorCode.alreadyOwned,
      PurchasesErrorCode.productNotAvailableForPurchaseError ||
      PurchasesErrorCode.purchaseInvalidError ||
      PurchasesErrorCode.ineligibleError => BillingErrorCode.productUnavailable,
      PurchasesErrorCode.configurationError ||
      PurchasesErrorCode.invalidCredentialsError ||
      PurchasesErrorCode.invalidAppleSubscriptionKeyError => BillingErrorCode.notConfigured,
      PurchasesErrorCode.unsupportedError => BillingErrorCode.storeUnavailable,
      _ => BillingErrorCode.unknown,
    };
    return BillingFailure(mapped, '${code.name}: ${e.message}');
  }
}

/// The handful of `Purchases` calls the adapter makes, so tests can stand
/// in for the native SDK.
class RevenueCatClient {
  const RevenueCatClient();

  Future<void> configure(PurchasesConfiguration c) => Purchases.configure(c);
  Future<CustomerInfo> getCustomerInfo() => Purchases.getCustomerInfo();
  Future<Offerings> getOfferings() => Purchases.getOfferings();
  Future<Offering?> offeringForPlacement(String id) => Purchases.getCurrentOfferingForPlacement(id);
  Future<void> setAttributes(Map<String, String> attributes) => Purchases.setAttributes(attributes);
  Future<PurchaseResult> purchase(Package p, {StoreProductChangeInfo? replacing}) =>
      Purchases.purchase(PurchaseParams.package(p, productChangeInfo: replacing));
  Future<CustomerInfo> restorePurchases() => Purchases.restorePurchases();
  Future<LogInResult> logIn(String appUserId) => Purchases.logIn(appUserId);
  Future<CustomerInfo> logOut() => Purchases.logOut();
  Future<bool> get isAnonymous => Purchases.isAnonymous;
  Future<String> get appUserId => Purchases.appUserID;
  /// Always with its types: without them purchases_flutter 10.14 sends
  /// `types: null`, which iOS reads as NSNull rather than nil and turns
  /// into an NSSet, aborting the app (device crash, 21 Oct). These are the
  /// SDK's own default: every kind of store message.
  Future<void> showInAppMessages() => Purchases.showInAppMessages(types: InAppMessageType.values.toSet());
  Future<Map<String, IntroEligibility>> trialEligibility(List<String> productIds) =>
      Purchases.checkTrialOrIntroductoryPriceEligibility(productIds);
  void addCustomerInfoListener(CustomerInfoUpdateListener l) =>
      Purchases.addCustomerInfoUpdateListener(l);
  void removeCustomerInfoListener(CustomerInfoUpdateListener l) =>
      Purchases.removeCustomerInfoUpdateListener(l);
}
