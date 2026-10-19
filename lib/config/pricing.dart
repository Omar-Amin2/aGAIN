import 'package:intl/intl.dart';

/// Pro prices: roadmap §5.2, with the owner's overrides (lifetime $49.99 in
/// the US, `docs/plan/IMPLEMENTATION.md`; EGP 2,999.99 in Egypt, the
/// founders price, decisions.md 12 Oct). This is the one place prices live.
///
/// These are **list prices**: what we set by hand per country in Play
/// Console and App Store Connect (never the stores' auto-converted
/// defaults). The app always shows the store's own price string when it
/// has one ([Pricing.display]); a list price is only a fallback for the
/// test store, which has no real price to show.
///
/// Rules that come with the prices (roadmap §5.2, §7 decision 5):
/// - Lifetime is never sold cheaper in your country within
///   [lifetimeNeverCheaperMonths] months: it opens at the [Founders] price
///   and only rises after the window (decisions.md 12 Oct, replacing
///   roadmap §7's "no Founding lifetime offer").
/// - Revisit the regional tiers after 90 days of conversion data.
/// - The yearly plan carries the stores' 7-day free trial for new
///   subscribers (owner, 17 Oct: it replaced the 14-day no-card preview;
///   set in the stores, `docs/plan/store-setup.md`), shown only when the
///   store says it applies (`PlanOffer.freeTrialDays`).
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
  /// hand, e.g. about AED 10.99 / 89.99 / 184.99 in the Gulf). Yearly is
  /// Hevy's $23.99 (owner, 19 Oct, the money plan; was $19.99).
  static const tierAPrices = {
    ProPlan.monthly: Money('USD', 299),
    ProPlan.yearly: Money('USD', 2399),
    ProPlan.lifetime: Money('USD', 4999),
  };

  /// Tier B, as US-dollar equivalents; local prices are set by hand.
  static const tierBPrices = {
    ProPlan.monthly: Money('USD', 149),
    ProPlan.yearly: Money('USD', 1199),
    ProPlan.lifetime: Money('USD', 2999),
  };

  /// Egypt, in Egyptian pounds. Lifetime is the owner's founders price,
  /// EGP 2,999.99 (12 Oct).
  static const egyptPrices = {
    ProPlan.monthly: Money('EGP', 3999),
    ProPlan.yearly: Money('EGP', 29999),
    ProPlan.yearlyPrepaid: Money('EGP', 29999),
    ProPlan.lifetime: Money('EGP', 299999),
  };

  /// Lifetime once the founders window has closed ([Founders]): about
  /// $69.99 and EGP 3,999.99 (owner, 12 Oct). Tiers B and C keep theirs
  /// until the owner names new ones.
  static const lifetimeAfterFoundersTierA = Money('USD', 6999);
  static const lifetimeAfterFoundersEgypt = Money('EGP', 399999);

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
  static Money? listPrice(ProPlan plan, String? countryCode, {DateTime? at}) {
    final c = countryCode?.toUpperCase();
    if (!plansFor(c).contains(plan)) return null;
    if (plan == ProPlan.lifetime && at != null && Founders.closedAt(at)) {
      if (c == 'EG') return lifetimeAfterFoundersEgypt;
      if (tierFor(c) == PriceTier.a) return lifetimeAfterFoundersTierA;
    }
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
  static String? display(ProPlan plan, {String? storePrice, String? countryCode, DateTime? at}) {
    final store = storePrice?.trim();
    if (store != null && store.isNotEmpty) return store;
    return listPrice(plan, countryCode, at: at)?.format();
  }
}

/// The founders lifetime (owner, 12 Oct; decisions.md "Founders lifetime"):
/// lifetime sells at its founders price for [months] months from the day
/// Pro goes on sale on both stores, then rises for good. The window has a
/// real end date, shown on the Pro screen; there is no countdown and no
/// "only N left". A lifetime bought inside it makes a Founder.
abstract final class Founders {
  /// How long the window stays open.
  static const months = 3;

  /// The day Pro went on sale on both stores, passed at build time
  /// (`--dart-define=FOUNDERS_OPENS=2026-11-01`) once both stores sell it;
  /// null until then, while the window hasn't started.
  static DateTime? opensAt = DateTime.tryParse(const String.fromEnvironment('FOUNDERS_OPENS'));

  /// The first day after the window, or null before it opens.
  static DateTime? get endsAt {
    final o = opensAt;
    return o == null ? null : DateTime(o.year, o.month + months, o.day);
  }

  /// Whether the founders price is on at [now]: from the day sales open
  /// until [endsAt]. Before sales open nothing is sold.
  static bool openAt(DateTime now) {
    final o = opensAt, end = endsAt;
    return o != null && end != null && !now.isBefore(o) && now.isBefore(end);
  }

  /// Whether the window has closed by [now].
  static bool closedAt(DateTime now) {
    final end = endsAt;
    return end != null && !now.isBefore(end);
  }

  /// Whether lifetime sells at its founders price at [now]: in a build with
  /// the date, from before [opensAt] (a review or TestFlight build made
  /// ahead of the day sells it, since sales need only the date set) until
  /// [endsAt]. Nothing in [Pricing] raises it before then.
  static bool foundersPriceAt(DateTime now) {
    final end = endsAt;
    return end != null && now.isBefore(end);
  }

  /// Whether a lifetime bought at [purchasedAt] was a founders purchase: one
  /// sold at the founders price ([foundersPriceAt]), so a lifetime bought
  /// before [opensAt] counts too; one bought after [endsAt] doesn't.
  static bool isFounder(DateTime? purchasedAt) => purchasedAt != null && foundersPriceAt(purchasedAt);
}
