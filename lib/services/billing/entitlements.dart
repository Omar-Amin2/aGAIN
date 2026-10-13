import 'package:flutter/foundation.dart';

import '../../config/pricing.dart';

/// Where the user's Pro comes from. Order matters: the strongest wins.
enum ProSource { none, preview, subscription, lifetime }

/// What the store said about the `pro` entitlement, at [verifiedAt].
///
/// [source] is [ProSource.none], [ProSource.subscription] or
/// [ProSource.lifetime]; the preview is ours, not the store's.
@immutable
class StoreEntitlement {
  const StoreEntitlement({
    required this.source,
    required this.verifiedAt,
    this.expiresAt,
    this.willRenew = false,
    this.billingIssue = false,
    this.customerId,
    this.productId,
    this.plan,
    this.managementUrl,
    this.purchasedAt,
  }) : assert(source != ProSource.preview, 'the store never grants the preview');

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

  bool get isActive => source != ProSource.none;

  Map<String, Object?> toJson() => {
    'source': source.name,
    'verifiedAt': verifiedAt.millisecondsSinceEpoch,
    'expiresAt': expiresAt?.millisecondsSinceEpoch,
    'willRenew': willRenew,
    'billingIssue': billingIssue,
    'customerId': customerId,
    'productId': productId,
    'plan': plan?.name,
    'managementUrl': managementUrl,
    'purchasedAt': purchasedAt?.millisecondsSinceEpoch,
  };

  /// Throws [FormatException] on anything malformed.
  static StoreEntitlement fromJson(Map<String, Object?> json) {
    DateTime? time(String key) {
      final v = json[key];
      if (v == null) return null;
      if (v is! int) throw FormatException('bad $key', v);
      return DateTime.fromMillisecondsSinceEpoch(v);
    }

    final source = ProSource.values.where((s) => s.name == json['source']).firstOrNull;
    final verifiedAt = time('verifiedAt');
    if (source == null || source == ProSource.preview || verifiedAt == null) {
      throw FormatException('bad store entitlement', json);
    }
    return StoreEntitlement(
      source: source,
      verifiedAt: verifiedAt,
      expiresAt: time('expiresAt'),
      willRenew: json['willRenew'] == true,
      billingIssue: json['billingIssue'] == true,
      customerId: json['customerId'] as String?,
      productId: json['productId'] as String?,
      plan: ProPlan.values.where((p) => p.name == json['plan']).firstOrNull,
      managementUrl: json['managementUrl'] as String?,
      purchasedAt: time('purchasedAt'),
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
      other.customerId == customerId &&
      other.productId == productId &&
      other.plan == plan &&
      other.managementUrl == managementUrl &&
      other.purchasedAt == purchasedAt;

  @override
  int get hashCode => Object.hash(
    source,
    verifiedAt,
    expiresAt,
    willRenew,
    billingIssue,
    customerId,
    productId,
    plan,
    managementUrl,
    purchasedAt,
  );

  @override
  String toString() =>
      'StoreEntitlement(${source.name}, verified $verifiedAt, expires $expiresAt, '
      'renews $willRenew, customer $customerId)';
}

/// Everything that decides whether the user has Pro on this phone: the
/// store's last answer (cached by [EntitlementCache]) and the free preview.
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
/// - **The preview** lasts [previewLength] from the moment the user started
///   it, once per account or phone.
/// - **A clock moved back** more than [clockSlack] before the last
///   verification is treated as the verification time, so a paying user
///   isn't locked out by a wrong clock. Nothing fights tampering beyond that.
@immutable
class Entitlements {
  const Entitlements({this.store, this.previewStartedAt});

  static const none = Entitlements();

  static const previewLength = Duration(days: 14);
  static const offlineGrace = Duration(days: 7);
  static const clockSlack = Duration(days: 1);

  /// The preview-ending banner shows this long before the end.
  static const previewEndingNotice = Duration(days: 2);

  final StoreEntitlement? store;

  /// When the user started the 14-day preview; null if never.
  final DateTime? previewStartedAt;

  // ---- reading ----------------------------------------------------------------

  bool isProAt(DateTime now) => sourceAt(now) != ProSource.none;

  ProSource sourceAt(DateTime now) {
    if (storeProAt(now)) return store!.source;
    if (previewActiveAt(now)) return ProSource.preview;
    return ProSource.none;
  }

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
      case ProSource.preview:
        return false;
    }
  }

  bool get previewUsed => previewStartedAt != null;

  DateTime? get previewEndsAt => previewStartedAt?.add(previewLength);

  bool previewActiveAt(DateTime now) {
    final start = previewStartedAt;
    if (start == null) return false;
    // A clock set back to before the start ends the preview: it costs
    // nobody anything, so it fails closed.
    return !now.isBefore(start.subtract(clockSlack)) && now.isBefore(start.add(previewLength));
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
  /// belongs to the phone's store account (money.md §2.5). The preview
  /// record stays: it is per phone.
  Entitlements signedOut() {
    if (store?.source == ProSource.lifetime) return this;
    return Entitlements(previewStartedAt: previewStartedAt);
  }

  Entitlements withPreviewStart(DateTime start) =>
      Entitlements(store: store, previewStartedAt: start);

  Entitlements _withStore(StoreEntitlement s) =>
      Entitlements(store: s, previewStartedAt: previewStartedAt);

  static bool _otherCustomer(StoreEntitlement a, StoreEntitlement b) =>
      a.customerId != null && b.customerId != null && a.customerId != b.customerId;

  @override
  bool operator ==(Object other) =>
      other is Entitlements && other.store == store && other.previewStartedAt == previewStartedAt;

  @override
  int get hashCode => Object.hash(store, previewStartedAt);

  @override
  String toString() => 'Entitlements($store, preview $previewStartedAt)';
}
