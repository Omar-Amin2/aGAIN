import 'package:intl/intl.dart';

/// Pro prices: roadmap §5.2, with the owner's override in
/// `docs/plan/IMPLEMENTATION.md` (lifetime EGP 2,499.99 in Egypt and $49.99
/// in the US). This is the one place prices live.
///
/// These are **list prices**: what we set by hand per country in Play
/// Console and App Store Connect (never the stores' auto-converted
/// defaults). The app always shows the store's own price string when it
/// has one ([Pricing.display]); a list price is only a fallback for the
/// test store, which has no real price to show.
///
/// Rules that come with the prices (roadmap §5.2, §7 decision 5):
/// - Lifetime is never sold cheaper in your country within
///   [lifetimeNeverCheaperMonths] months, so there is no Founding lifetime
///   offer.
/// - Revisit the regional tiers after 90 days of conversion data.
/// - The Pro preview is free and needs no card; there is no store trial at
///   launch (see `Entitlements.previewLength`).
enum ProPlan {
  monthly,
  yearly,

  /// 12 months paid up front with no auto-renew (Google Play only, in
  /// [Pricing.prepaidMarkets]); a fallback where cards fail on renewals.
  yearlyPrepaid,
  lifetime;

  bool get renews => this == monthly || this == yearly;
  bool get isSubscription => this != lifetime;
}

/// Regional price tiers (roadmap §5.2, money.md §1.3).
enum PriceTier { a, b, c }

/// An amount of money in minor units (cents, piastres), so prices are exact.
class Money {
  const Money(this.currency, this.minor);

  /// ISO 4217 code, e.g. `USD` or `EGP`.
  final String currency;
  final int minor;

  double get amount => minor / 100;

  /// "$49.99", "EGP 2,499.99". Only used where no store string exists.
  String format() => NumberFormat.currency(
    locale: 'en_US',
    symbol: currency == 'USD' ? r'$' : '$currency ',
    decimalDigits: 2,
  ).format(amount);

  @override
  bool operator ==(Object other) =>
      other is Money && other.currency == currency && other.minor == minor;

  @override
  int get hashCode => Object.hash(currency, minor);

  @override
  String toString() => format();
}

abstract final class Pricing {
  /// Lifetime is never sold cheaper in a country within this many months.
  static const lifetimeNeverCheaperMonths = 12;

  /// Tier A: US, CA, UK, the EEA, AU and the Gulf. Countries that aren't
  /// listed anywhere also get Tier A prices.
  static const tierA = {
    'US', 'CA', 'GB', 'AU', 'AE', 'SA', 'QA', 'KW', //
    // EEA
    'AT', 'BE', 'BG', 'HR', 'CY', 'CZ', 'DK', 'EE', 'FI', 'FR', 'DE', 'GR', 'HU', 'IE',
    'IT', 'LV', 'LT', 'LU', 'MT', 'NL', 'PL', 'PT', 'RO', 'SK', 'SI', 'ES', 'SE', 'IS',
    'LI', 'NO',
  };

  /// Tier B: middle-income markets.
  static const tierB = {'TR', 'BR', 'MX', 'ZA', 'MA', 'JO'};

  /// Tier C: Egypt and similar markets.
  static const tierC = {'EG', 'IN', 'PK', 'NG', 'BD'};

  /// Where the prepaid yearly plan is offered (Google Play only). Egypt-issued
  /// cards may be declined for recurring payments, and Play offers carrier
  /// billing there (money.md §1.3).
  static const prepaidMarkets = {'EG', 'IN'};

  // ---- list prices ------------------------------------------------------------

  /// US and Tier A (other Tier A countries get local equivalents set by
  /// hand, e.g. about AED 10.99 / 74.99 / 184.99 in the Gulf).
  static const tierAPrices = {
    ProPlan.monthly: Money('USD', 299),
    ProPlan.yearly: Money('USD', 1999),
    ProPlan.lifetime: Money('USD', 4999),
  };

  /// Tier B, as US-dollar equivalents; local prices are set by hand.
  static const tierBPrices = {
    ProPlan.monthly: Money('USD', 149),
    ProPlan.yearly: Money('USD', 1199),
    ProPlan.lifetime: Money('USD', 2999),
  };

  /// Egypt, in Egyptian pounds. Lifetime is the owner's EGP 2,499.99.
  static const egyptPrices = {
    ProPlan.monthly: Money('EGP', 3999),
    ProPlan.yearly: Money('EGP', 29999),
    ProPlan.yearlyPrepaid: Money('EGP', 29999),
    ProPlan.lifetime: Money('EGP', 249999),
  };

  /// The rest of Tier C (IN, PK, NG, BD), as US-dollar equivalents
  /// (money.md §1.3). The override names only Egypt's lifetime, so these
  /// keep the design's ≈ $19.99 lifetime; see decisions.md.
  static const tierCPrices = {
    ProPlan.monthly: Money('USD', 79),
    ProPlan.yearly: Money('USD', 599),
    ProPlan.lifetime: Money('USD', 1999),
  };

  static PriceTier tierFor(String? countryCode) {
    final c = countryCode?.toUpperCase();
    if (c != null && tierC.contains(c)) return PriceTier.c;
    if (c != null && tierB.contains(c)) return PriceTier.b;
    return PriceTier.a;
  }

  /// The plans sold in [countryCode], in the order the Pro screen lists them.
  static List<ProPlan> plansFor(String? countryCode) => [
    ProPlan.yearly,
    ProPlan.monthly,
    ProPlan.lifetime,
    if (prepaidMarkets.contains(countryCode?.toUpperCase())) ProPlan.yearlyPrepaid,
  ];

  /// The list price of [plan] in [countryCode], or null when the plan isn't
  /// sold there.
  static Money? listPrice(ProPlan plan, String? countryCode) {
    final c = countryCode?.toUpperCase();
    if (!plansFor(c).contains(plan)) return null;
    final sheet = c == 'EG'
        ? egyptPrices
        : switch (tierFor(c)) {
            PriceTier.a => tierAPrices,
            PriceTier.b => tierBPrices,
            PriceTier.c => tierCPrices,
          };
    // Prepaid costs the same as the yearly plan wherever it is sold.
    return sheet[plan] ?? (plan == ProPlan.yearlyPrepaid ? sheet[ProPlan.yearly] : null);
  }

  /// What to show for a price: the store's own string whenever there is one
  /// (it has the right currency, tax and format for the user's store
  /// account), and the list price only when there isn't.
  static String? display(ProPlan plan, {String? storePrice, String? countryCode}) {
    final store = storePrice?.trim();
    if (store != null && store.isNotEmpty) return store;
    return listPrice(plan, countryCode)?.format();
  }
}
