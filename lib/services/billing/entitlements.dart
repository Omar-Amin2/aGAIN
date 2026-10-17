import 'package:flutter/foundation.dart';

import '../../config/pricing.dart';

/// Where the user's Pro comes from. Order matters: the strongest wins.
enum ProSource { none, subscription, lifetime }

/// The store a purchase was made in, which bills it and is where it is
/// cancelled: one RevenueCat project serves both apps, so a lifter signed in
/// on an iPhone and an Android phone sees one subscription on both.
enum BillingStore { appStore, playStore }

/// A subscription the store still bills beside the lifetime an answer shows
/// ([StoreEntitlement.renewingBeside]): when its period ends or, for a free
/// [trial], when the first payment is due ([endsAt]), and where it was bought.
typedef StoreRenewal = ({DateTime? endsAt, bool trial, BillingStore? boughtIn});

/// What the store said about the `pro` entitlement, at [verifiedAt].
///
/// [source] is [ProSource.none], [ProSource.subscription] or
/// [ProSource.lifetime].
@immutable
class StoreEntitlement {
  const StoreEntitlement({
    required this.source,
    required this.verifiedAt,
    this.expiresAt,
    this.willRenew = false,
    this.billingIssue = false,
    this.trial = false,
    this.customerId,
    this.productId,
    this.plan,
    this.managementUrl,
    this.purchasedAt,
    this.boughtIn,
    this.renewingBeside,
  });

  /// The store has no active Pro for this customer.
  const StoreEntitlement.none({
    required DateTime verifiedAt,
    String? customerId,
    String? managementUrl,
  }) : this(
         source: ProSource.none,
         verifiedAt: verifiedAt,
         customerId: customerId,
         managementUrl: managementUrl,
       );

  final ProSource source;

  /// When the store (RevenueCat's server) produced this answer. A copy the
  /// SDK kept while offline carries the time of the original request, which
  /// is how a stale answer is told apart from a fresh one.
  final DateTime verifiedAt;

  /// End of the paid period; null for lifetime.
  final DateTime? expiresAt;
  final bool willRenew;

  /// The store couldn't take the renewal payment (grace period or hold).
  final bool billingIssue;

  /// In the store's free trial (the yearly plan's 7 days; owner, 17 Oct):
  /// nothing paid yet, and [expiresAt] is when the first payment is due if
  /// it [willRenew].
  final bool trial;

  /// The store customer this answer is about (RevenueCat's original app
  /// user id). A lifetime purchase is only revoked by its own customer.
  final String? customerId;
  final String? productId;
  final ProPlan? plan;

  /// Where to manage or cancel, from the store.
  final String? managementUrl;

  /// When the customer first bought it (the store's original purchase
  /// date): a lifetime bought in the founders window makes a Founder.
  final DateTime? purchasedAt;

  /// The store the product was bought in; null when the store didn't say,
  /// and the screens then name this phone's.
  final BillingStore? boughtIn;

  /// A Pro subscription the store still bills beside the lifetime this
  /// answer shows: buying lifetime doesn't cancel it (money.md §1.4), and
  /// the entitlement names one product, the lifetime one. Its free trial
  /// still turns into a payment. Null otherwise.
  final StoreRenewal? renewingBeside;

  bool get isActive => source != ProSource.none;

  /// The store will charge again unless the lifter cancels: set to renew,
  /// or retrying a declined renewal. RevenueCat reports a billing issue with
  /// `willRenew` false while the store keeps trying in its grace period.
  /// Play's account hold, which follows, takes the entitlement away, so a
  /// hold reads as no Pro here, not as this. A subscription beside a
  /// lifetime ([renewingBeside]) counts too.
  bool get stillBilling =>
      (source == ProSource.subscription && (willRenew || billingIssue)) || renewingBeside != null;

  /// When a store free trial that will renew turns into its first payment:
  /// this answer's own [trial], or one beside its lifetime. Null otherwise.
  DateTime? get trialChargesAt {
    if (source == ProSource.subscription && trial && willRenew) return expiresAt;
    final beside = renewingBeside;
    return beside != null && beside.trial ? beside.endsAt : null;
  }

  /// The store that bills what [stillBilling] counts: the subscription beside
  /// a lifetime, or this one.
  BillingStore? get billedBy => renewingBeside != null ? renewingBeside!.boughtIn : boughtIn;

  Map<String, Object?> toJson() => {
    'source': source.name,
    'verifiedAt': verifiedAt.millisecondsSinceEpoch,
    'expiresAt': expiresAt?.millisecondsSinceEpoch,
    'willRenew': willRenew,
    'billingIssue': billingIssue,
    'trial': trial,
    'customerId': customerId,
    'productId': productId,
    'plan': plan?.name,
    'managementUrl': managementUrl,
    'purchasedAt': purchasedAt?.millisecondsSinceEpoch,
    'boughtIn': boughtIn?.name,
    'renewingBeside': switch (renewingBeside) {
      null => null,
      final r => {'endsAt': r.endsAt?.millisecondsSinceEpoch, 'trial': r.trial, 'boughtIn': r.boughtIn?.name},
    },
  };

  /// Throws [FormatException] on anything malformed.
  static StoreEntitlement fromJson(Map<String, Object?> json) {
    DateTime? time(String key, [Map<String, Object?>? from]) {
      final v = (from ?? json)[key];
      if (v == null) return null;
      if (v is! int) throw FormatException('bad $key', v);
      return DateTime.fromMillisecondsSinceEpoch(v);
    }

    BillingStore? store(Object? name) => BillingStore.values.where((b) => b.name == name).firstOrNull;

    final beside = json['renewingBeside'];
    if (beside != null && beside is! Map<String, Object?>) throw FormatException('bad renewingBeside', beside);

    final source = ProSource.values.where((s) => s.name == json['source']).firstOrNull;
    final verifiedAt = time('verifiedAt');
    if (source == null || verifiedAt == null) {
      throw FormatException('bad store entitlement', json);
    }
    return StoreEntitlement(
      source: source,
      verifiedAt: verifiedAt,
      expiresAt: time('expiresAt'),
      willRenew: json['willRenew'] == true,
      billingIssue: json['billingIssue'] == true,
      trial: json['trial'] == true,
      customerId: json['customerId'] as String?,
      productId: json['productId'] as String?,
      plan: ProPlan.values.where((p) => p.name == json['plan']).firstOrNull,
      managementUrl: json['managementUrl'] as String?,
      purchasedAt: time('purchasedAt'),
      boughtIn: store(json['boughtIn']),
      renewingBeside: beside is Map<String, Object?>
          ? (endsAt: time('endsAt', beside), trial: beside['trial'] == true, boughtIn: store(beside['boughtIn']))
          : null,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is StoreEntitlement &&
      other.source == source &&
      other.verifiedAt == verifiedAt &&
      other.expiresAt == expiresAt &&
      other.willRenew == willRenew &&
      other.billingIssue == billingIssue &&
      other.trial == trial &&
      other.customerId == customerId &&
      other.productId == productId &&
      other.plan == plan &&
      other.managementUrl == managementUrl &&
      other.purchasedAt == purchasedAt &&
      other.boughtIn == boughtIn &&
      other.renewingBeside == renewingBeside;

  @override
  int get hashCode => Object.hash(
    source,
    verifiedAt,
    expiresAt,
    willRenew,
    billingIssue,
    trial,
    customerId,
    productId,
    plan,
    managementUrl,
    purchasedAt,
    boughtIn,
    renewingBeside,
  );

  @override
  String toString() =>
      'StoreEntitlement(${source.name}, verified $verifiedAt, expires $expiresAt, '
      'renews $willRenew, customer $customerId)';
}

/// Everything that decides whether the user has Pro on this phone: the
/// store's last answer, cached by [EntitlementCache]. (The 14-day no-card
/// preview is gone: the yearly plan's store trial replaced it; owner, 17 Oct.)
///
/// The rules (money.md §2.4, roadmap §5.2):
/// - **Lifetime never expires on the device.** It stays Pro offline
///   forever, through errors, an unconfigured SDK and stale answers. Only a
///   fresh answer from the store for the same customer (a refund) ends it.
/// - **A subscription** stays Pro until it expires, plus [offlineGrace]
///   when it was set to renew (the renewal may simply not have been seen
///   yet because the phone is offline).
/// - **Only a fresh, successful answer downgrades.** Network errors never
///   reach this class, and an answer no newer than the one we have (the
///   SDK's own offline copy) never takes Pro away.
/// - **A clock moved back** more than [clockSlack] before the last
///   verification is treated as the verification time, so a paying user
///   isn't locked out by a wrong clock. Nothing fights tampering beyond that.
@immutable
class Entitlements {
  const Entitlements({this.store});

  static const none = Entitlements();

  static const offlineGrace = Duration(days: 7);
  static const clockSlack = Duration(days: 1);

  final StoreEntitlement? store;

  // ---- reading ----------------------------------------------------------------

  bool isProAt(DateTime now) => sourceAt(now) != ProSource.none;

  ProSource sourceAt(DateTime now) => storeProAt(now) ? store!.source : ProSource.none;

  /// Whether the store's part alone makes the user Pro at [now].
  bool storeProAt(DateTime now) {
    final s = store;
    if (s == null) return false;
    switch (s.source) {
      case ProSource.lifetime:
        return true;
      case ProSource.subscription:
        final expires = s.expiresAt;
        if (expires == null) return true;
        final end = s.willRenew ? expires.add(offlineGrace) : expires;
        return _effectiveNow(now).isBefore(end);
      case ProSource.none:
        return false;
    }
  }

  /// The next moment after [now] when time alone changes what the user has
  /// or is told: a subscription's expiry, then the end of its offline grace.
  /// Null for lifetime, or with nothing to wait for.
  DateTime? nextChangeAt(DateTime now) {
    final s = store;
    final expires = s?.expiresAt;
    if (s == null || s.source != ProSource.subscription || expires == null) return null;
    for (final at in [expires, if (s.willRenew) expires.add(offlineGrace)]) {
      if (at.isAfter(now)) return at;
    }
    return null;
  }

  /// [now], unless the clock was moved back more than [clockSlack] before
  /// the last verification; then the verification time.
  DateTime _effectiveNow(DateTime now) {
    final verified = store?.verifiedAt;
    if (verified != null && now.isBefore(verified.subtract(clockSlack))) return verified;
    return now;
  }

  // ---- changing ---------------------------------------------------------------

  /// Applies a successful store [answer]. Errors never get here.
  Entitlements withStoreAnswer(StoreEntitlement answer) {
    final cached = store;
    if (cached == null) return _withStore(answer);
    // Older than what we have: a late or replayed answer.
    if (answer.verifiedAt.isBefore(cached.verifiedAt)) return this;
    if (cached.source == ProSource.lifetime &&
        answer.source != ProSource.lifetime &&
        _otherCustomer(cached, answer)) {
      // A different identity (after sign-out, or another account) can't
      // revoke a lifetime this phone's store account bought, nor replace
      // it with something weaker that would later run out.
      return this;
    }
    if (answer.isActive || !cached.isActive) return _withStore(answer);
    // The store says "not Pro" while the cache says Pro.
    if (!answer.verifiedAt.isAfter(cached.verifiedAt)) {
      // The same answer again, typically the SDK's offline copy: expiry is
      // handled by the grace rules, not by a stale "inactive".
      return this;
    }
    // Expired, cancelled or refunded, confirmed by the store.
    return _withStore(answer);
  }

  /// After sign-out the cache is cleared, except a lifetime purchase, which
  /// belongs to the phone's store account (money.md §2.5).
  Entitlements signedOut() {
    if (store?.source == ProSource.lifetime) return this;
    return none;
  }

  Entitlements _withStore(StoreEntitlement s) => Entitlements(store: s);

  static bool _otherCustomer(StoreEntitlement a, StoreEntitlement b) =>
      a.customerId != null && b.customerId != null && a.customerId != b.customerId;

  @override
  bool operator ==(Object other) => other is Entitlements && other.store == store;

  @override
  int get hashCode => store.hashCode;

  @override
  String toString() => 'Entitlements($store)';
}
