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
  Future<StoreEntitlement> refresh() =>
      _guard(() async => entitlementFrom(await _client.getCustomerInfo(), now: _now()));

  @override
  Stream<StoreEntitlement> get changes => _changes.stream;

  @override
  Future<List<PlanOffer>> offerings() => _guard(() async {
    final offerings = await _client.getOfferings();
    final current = offerings.current;
    if (current == null) {
      throw const BillingFailure(BillingErrorCode.notConfigured, 'no current offering');
    }
    _packages.clear();
    final offers = <PlanOffer>[];
    for (final package in current.availablePackages) {
      final plan = planForPackage(package);
      if (plan == null) continue;
      _packages[package.identifier] = package;
      offers.add(offerFrom(package, plan));
    }
    if (offers.isEmpty) {
      throw const BillingFailure(BillingErrorCode.notConfigured, 'no known packages');
    }
    return offers;
  });

  @override
  Future<PurchaseOutcome> purchase(PlanOffer offer) async {
    final package = _packages[offer.id];
    if (package == null) {
      throw const BillingFailure(BillingErrorCode.productUnavailable, 'offer not loaded');
    }
    try {
      final result = await _client.purchase(package);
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
      customerId: customer,
      productId: e.productIdentifier,
      plan: BillingConfig.planForProduct(e.productIdentifier, basePlan: e.productPlanIdentifier),
      managementUrl: info.managementURL,
      purchasedAt: DateTime.tryParse(e.originalPurchaseDate),
    );
  }

  static ProPlan? planForPackage(Package p) {
    if (p.identifier == BillingConfig.prepaidPackage) return ProPlan.yearlyPrepaid;
    return switch (p.packageType) {
      PackageType.monthly => ProPlan.monthly,
      PackageType.annual => ProPlan.yearly,
      PackageType.lifetime => ProPlan.lifetime,
      _ => null,
    };
  }

  static PlanOffer offerFrom(Package p, ProPlan plan) => PlanOffer(
    id: p.identifier,
    plan: plan,
    priceString: p.storeProduct.priceString,
    pricePerMonthString: plan == ProPlan.monthly || plan == ProPlan.lifetime
        ? null
        : p.storeProduct.pricePerMonthString,
  );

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
  Future<PurchaseResult> purchase(Package p) => Purchases.purchase(PurchaseParams.package(p));
  Future<CustomerInfo> restorePurchases() => Purchases.restorePurchases();
  Future<LogInResult> logIn(String appUserId) => Purchases.logIn(appUserId);
  Future<CustomerInfo> logOut() => Purchases.logOut();
  Future<bool> get isAnonymous => Purchases.isAnonymous;
  Future<void> showInAppMessages() => Purchases.showInAppMessages();
  void addCustomerInfoListener(CustomerInfoUpdateListener l) =>
      Purchases.addCustomerInfoUpdateListener(l);
  void removeCustomerInfoListener(CustomerInfoUpdateListener l) =>
      Purchases.removeCustomerInfoUpdateListener(l);
}
