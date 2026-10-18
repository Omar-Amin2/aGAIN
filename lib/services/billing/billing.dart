import 'dart:async';

import '../../config/pricing.dart';
import 'entitlements.dart';

/// The app's view of a store: Google Play or the App Store through
/// RevenueCat ([RevenueCatBilling]), or the test store ([FakeBilling]) when
/// no RevenueCat key is configured.
///
/// Every method throws only [BillingFailure]. Nothing here decides whether
/// the user is Pro: answers go through `Entitlements.withStoreAnswer`,
/// which never lets an error or a stale answer downgrade anyone.
abstract class Billing {
  /// True for the test store: no real money, nothing charged.
  bool get isTestStore;

  /// True only for a test store that simulates purchases in this build
  /// (debug and profile runs). It opens sales for QA before any Pro feature
  /// ships. A release build without a RevenueCat key uses the test store
  /// with this off, so it can't give Pro away.
  bool get simulatesSales;

  /// Starts the SDK. [appUserId] is the signed-in account, or null for a
  /// guest (purchases then belong to an anonymous store customer).
  Future<void> configure({String? appUserId});

  /// Follows a sign-in ([appUserId]) or a sign-out (null) and returns what
  /// the store says for the new identity.
  Future<StoreEntitlement> identify(String? appUserId);

  /// Whether the store's customer is [appUserId] now, or an anonymous one
  /// for null (a guest). Checked before a purchase or a restore.
  Future<bool> isIdentifiedAs(String? appUserId);

  /// The store's current answer for this customer.
  Future<StoreEntitlement> refresh();

  /// Answers the store pushes on its own (renewals, refunds, purchases
  /// finished outside the app).
  Stream<StoreEntitlement> get changes;

  /// The plans for sale in the user's store country, with the store's own
  /// price strings. Never cached between launches: offline it throws
  /// [BillingErrorCode.network], so stale prices are never shown.
  ///
  /// [placement] is the moment that opened the Pro screen (`ProEntry.id`):
  /// the store's offering for that placement when one is set up, else the
  /// current one.
  Future<List<PlanOffer>> offerings({String? placement});

  /// The Pro offers switched off remotely (`ProOffers.remoteOff`): the
  /// current offering's `pro_offers_off` metadata, a list of `ProEntry.id`s
  /// or `all`. Null when the store can't say now (keep the last answer).
  Future<Set<String>?> offersOff();

  /// Tags the store customer with the moment that opened the Pro screen
  /// ([source], a `ProEntry.id`) as the `pro_source` attribute, sent with
  /// the next purchase, so trial starts can be counted per moment.
  Future<void> tagSource(String source);

  Future<PurchaseOutcome> purchase(PlanOffer offer);

  /// Brings back purchases made with this store account (user-initiated
  /// only; never automatic, so a purchase isn't moved without the user
  /// knowing).
  Future<StoreEntitlement> restore();

  /// Where the user manages or cancels a subscription.
  Future<Uri?> managementUrl();

  /// Shows the store's own billing messages (e.g. a failed renewal). The
  /// SDK doesn't show them by itself, so they never appear mid-workout;
  /// call this only where an upsell would be allowed.
  Future<void> showStoreMessages();

  Future<void> dispose();
}

/// A plan the store offers, with the store's own price string.
class PlanOffer {
  const PlanOffer({
    required this.id,
    required this.plan,
    required this.priceString,
    this.pricePerMonthString,
    this.freeTrialDays,
    this.price,
    this.currencyCode,
  });

  /// The store package id (RevenueCat package identifier).
  final String id;
  final ProPlan plan;

  /// Exactly what the store says, e.g. "EGP 299.99" or "E£299.99". Always
  /// shown as is (roadmap §5.2).
  final String priceString;

  /// For yearly plans, the store's per-month equivalent, if it gives one.
  final String? pricePerMonthString;

  /// The free days before the first charge, when the store gives this
  /// customer a trial (the yearly plan's 7 days for new subscribers; owner,
  /// 17 Oct). Null when there is none, or the store can't say it applies:
  /// the screen promises a trial only when the store will honour it.
  final int? freeTrialDays;

  /// [priceString] as a number in [currencyCode] (the store's), for the
  /// yearly plan's saving ([yearlySaving]); never shown as a price itself.
  final double? price;
  final String? currencyCode;

  /// The whole percent [yearly] saves against 12 × [monthly], from the two
  /// store prices on screen (Masareefy's paywall lesson 5: worked out, never
  /// stored), rounded down so it never says more than it is. Null when
  /// either price is missing, they are in different currencies, or it
  /// saves under 1%.
  static int? yearlySaving({required PlanOffer yearly, required PlanOffer monthly}) {
    final y = yearly.price, m = monthly.price;
    if (y == null || m == null || y <= 0 || m <= 0) return null;
    if (yearly.currencyCode == null || yearly.currencyCode != monthly.currencyCode) return null;
    final percent = ((1 - y / (12 * m)) * 100 + 1e-9).floor();
    return percent >= 1 ? percent : null;
  }

  @override
  bool operator ==(Object other) =>
      other is PlanOffer &&
      other.id == id &&
      other.plan == plan &&
      other.priceString == priceString &&
      other.pricePerMonthString == pricePerMonthString &&
      other.freeTrialDays == freeTrialDays &&
      other.price == price &&
      other.currencyCode == currencyCode;

  @override
  int get hashCode =>
      Object.hash(id, plan, priceString, pricePerMonthString, freeTrialDays, price, currencyCode);

  @override
  String toString() => 'PlanOffer($id, ${plan.name}, $priceString)';
}

enum PurchaseStatus {
  purchased,

  /// Paid with a method that confirms later (carrier billing, cash). No
  /// entitlement until the store confirms it.
  pending,

  /// The user closed the store sheet. Not an error; show nothing.
  cancelled,
}

class PurchaseOutcome {
  const PurchaseOutcome(this.status, [this.entitlement]);

  const PurchaseOutcome.cancelled() : this(PurchaseStatus.cancelled);
  const PurchaseOutcome.pending() : this(PurchaseStatus.pending);

  final PurchaseStatus status;

  /// What the store says after a completed purchase.
  final StoreEntitlement? entitlement;
}

enum BillingErrorCode {
  /// No connection, or the store or RevenueCat didn't answer.
  network,

  /// No store on this device (e.g. a phone without Google Play), or no
  /// purchases in this build.
  storeUnavailable,

  /// A temporary problem on the store's side.
  storeProblem,

  /// The store account may not buy (parental controls, restrictions).
  notAllowed,

  /// The store account already owns this.
  alreadyOwned,

  /// The plan isn't for sale right now.
  productUnavailable,

  /// The app's billing setup is wrong (bad key, products missing).
  notConfigured,

  /// The store's customer isn't this phone's account, even after one more
  /// `logIn`: nothing is bought or restored (`ProController`).
  notIdentified,
  unknown,
}

/// A billing step that failed, as a non-fatal crash report records it
/// (`CrashReports.recordNonFatal`): the step and the [BillingErrorCode]
/// alone, never the store's message or anything about the lifter.
class BillingProblem implements Exception {
  const BillingProblem(this.step, this.code);

  /// `configure`, `identify`, `identity`, `offers`, `purchase` or `restore`.
  final String step;
  final BillingErrorCode code;

  @override
  String toString() => 'BillingProblem($step: ${code.name})';
}

class BillingFailure implements Exception {
  const BillingFailure(this.code, [this.detail]);

  final BillingErrorCode code;

  /// The underlying error, for logs only; never shown to the user.
  final String? detail;

  @override
  String toString() => 'BillingFailure(${code.name}${detail == null ? '' : ': $detail'})';
}
