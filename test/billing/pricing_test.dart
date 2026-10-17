import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/config/pricing.dart';
import 'package:workout_tracker/services/billing/billing_config.dart';

void main() {
  group('list prices (roadmap §5.2 with the owner override)', () {
    test('US / Tier A', () {
      expect(Pricing.listPrice(ProPlan.monthly, 'US'), const Money('USD', 299));
      expect(Pricing.listPrice(ProPlan.yearly, 'US'), const Money('USD', 1999));
      expect(Pricing.listPrice(ProPlan.lifetime, 'US'), const Money('USD', 4999));
      expect(Pricing.listPrice(ProPlan.yearlyPrepaid, 'US'), isNull);
    });

    test('Egypt / Tier C, with lifetime at EGP 2,999.99', () {
      expect(Pricing.tierFor('EG'), PriceTier.c);
      expect(Pricing.listPrice(ProPlan.monthly, 'EG')!.format(), 'EGP 39.99');
      expect(Pricing.listPrice(ProPlan.yearly, 'EG')!.format(), 'EGP 299.99');
      expect(Pricing.listPrice(ProPlan.yearlyPrepaid, 'EG')!.format(), 'EGP 299.99');
      expect(Pricing.listPrice(ProPlan.lifetime, 'EG')!.format(), 'EGP 2,999.99');
    });

    test('Tier B as dollar equivalents', () {
      for (final c in ['TR', 'BR', 'MX', 'ZA', 'MA', 'JO']) {
        expect(Pricing.tierFor(c), PriceTier.b, reason: c);
      }
      expect(Pricing.listPrice(ProPlan.monthly, 'TR'), const Money('USD', 149));
      expect(Pricing.listPrice(ProPlan.yearly, 'TR'), const Money('USD', 1199));
      expect(Pricing.listPrice(ProPlan.lifetime, 'TR'), const Money('USD', 2999));
    });

    test('unknown or missing countries get Tier A; codes are case-insensitive', () {
      expect(Pricing.tierFor(null), PriceTier.a);
      expect(Pricing.tierFor('XX'), PriceTier.a);
      expect(Pricing.tierFor('eg'), PriceTier.c);
      expect(Pricing.listPrice(ProPlan.lifetime, 'eg')!.format(), 'EGP 2,999.99');
    });

    test('prepaid is sold only in Egypt and India, at the yearly price', () {
      expect(Pricing.plansFor('EG'), contains(ProPlan.yearlyPrepaid));
      expect(Pricing.plansFor('IN'), contains(ProPlan.yearlyPrepaid));
      expect(
        Pricing.listPrice(ProPlan.yearlyPrepaid, 'IN'),
        Pricing.listPrice(ProPlan.yearly, 'IN'),
      );
      for (final c in ['US', 'TR', 'PK', 'DE', null]) {
        expect(Pricing.plansFor(c), isNot(contains(ProPlan.yearlyPrepaid)), reason: '$c');
      }
    });

    test('formats dollars and pounds', () {
      expect(const Money('USD', 4999).format(), r'$49.99');
      expect(const Money('EGP', 299999).format(), 'EGP 2,999.99');
    });
  });

  test("the store's own price string always wins", () {
    expect(
      Pricing.display(ProPlan.lifetime, storePrice: 'E£2,999.99', countryCode: 'EG'),
      'E£2,999.99',
    );
    expect(Pricing.display(ProPlan.yearly, storePrice: '  ', countryCode: 'EG'), 'EGP 299.99');
    expect(Pricing.display(ProPlan.yearly, countryCode: 'US'), r'$19.99');
    expect(Pricing.display(ProPlan.yearlyPrepaid, countryCode: 'US'), isNull);
  });

  group('store identifiers', () {
    test('map back to plans', () {
      expect(BillingConfig.planForProduct('pro_lifetime'), ProPlan.lifetime);
      expect(BillingConfig.planForProduct('pro_lifetime:lifetime'), ProPlan.lifetime);
      expect(BillingConfig.planForProduct('pro:yearly'), ProPlan.yearly);
      expect(BillingConfig.planForProduct('pro', basePlan: 'monthly'), ProPlan.monthly);
      expect(BillingConfig.planForProduct('pro:yearly-prepaid'), ProPlan.yearlyPrepaid);
      expect(BillingConfig.planForProduct('pro_yearly'), ProPlan.yearly);
      expect(BillingConfig.planForProduct('again_pro_monthly'), ProPlan.monthly);
      expect(BillingConfig.planForProduct('something_else'), isNull);
      expect(BillingConfig.planForProduct(null), isNull);
    });

    test('no key means the test store', () {
      // Tests run without --dart-define, like every debug build.
      expect(BillingConfig.androidKey, isEmpty);
      expect(BillingConfig.iosKey, isEmpty);
      expect(BillingConfig.apiKeyFor(TargetPlatform.android), isNull);
      expect(BillingConfig.apiKeyFor(TargetPlatform.iOS), isNull);
    });

    // `--dart-define-from-file=config/billing.json` (store-setup.md): the
    // example names every billing define, empty so a build from it is the
    // test store, and the real file stays out of git.
    test('the keys file: the example has every define, empty; the real one is git-ignored', () {
      final example = jsonDecode(File('config/billing.example.json').readAsStringSync()) as Map;
      expect(example, {'REVENUECAT_ANDROID_KEY': '', 'REVENUECAT_IOS_KEY': '', 'FOUNDERS_OPENS': ''});
      expect(File('.gitignore').readAsLinesSync(), contains('/config/billing.json'));
    });

    test("the simulator's StoreKit file sells the App Store products at the US list prices", () {
      final sk = jsonDecode(File('ios/Runner/Products.storekit').readAsStringSync()) as Map;
      final group = (sk['subscriptionGroups'] as List).single as Map;
      final prices = {
        for (final p in [...sk['products'] as List, ...group['subscriptions'] as List])
          (p as Map)['productID']: p['displayPrice'],
      };
      String usd(ProPlan plan) => Pricing.tierAPrices[plan]!.amount.toStringAsFixed(2);
      expect(prices, {
        BillingConfig.appStoreMonthly: usd(ProPlan.monthly),
        BillingConfig.appStoreYearly: usd(ProPlan.yearly),
        BillingConfig.appStoreLifetime: usd(ProPlan.lifetime),
      });
      // App Store ids are unique across the developer account, and another
      // app has `pro_monthly` (manual-steps.md, 17 Oct).
      expect(prices.keys, contains('again_pro_monthly'));
      expect(group['name'], 'Pro');
      // The 7-day free trial on the yearly plan only (owner, 17 Oct).
      final trials = {
        for (final s in group['subscriptions'] as List)
          (s as Map)['productID']: [for (final o in s['introductoryOffers'] as List) '${o['paymentMode']} ${o['subscriptionPeriod']}'],
      };
      expect(trials, {BillingConfig.appStoreYearly: ['free P1W'], BillingConfig.appStoreMonthly: <String>[]});
    });

    test('the Play package name matches the Android application id', () {
      final gradle = File('android/app/build.gradle.kts').readAsStringSync();
      expect(gradle, contains('applicationId = "${BillingConfig.androidPackageName}"'));
    });
  });

  group('founders window (owner, 12 Oct)', () {
    tearDown(() => Founders.opensAt = null);

    test('not open before Pro goes on sale: the founders lifetime is the list price', () {
      Founders.opensAt = null;
      expect(Founders.endsAt, isNull);
      expect(Founders.openAt(DateTime(2027)), isFalse);
      expect(Pricing.listPrice(ProPlan.lifetime, 'EG', at: DateTime(2027))!.format(), 'EGP 2,999.99');
      expect(Pricing.listPrice(ProPlan.lifetime, 'US', at: DateTime(2027))!.format(), r'$49.99');
    });

    test('three months from the day both stores sell it, then lifetime rises for good', () {
      Founders.opensAt = DateTime(2026, 11, 1);
      expect(Founders.endsAt, DateTime(2027, 2, 1));
      expect(Founders.openAt(DateTime(2026, 10, 31)), isFalse);
      expect(Founders.openAt(DateTime(2026, 11, 1)), isTrue);
      expect(Founders.openAt(DateTime(2027, 1, 31, 23)), isTrue);
      expect(Founders.openAt(DateTime(2027, 2, 1)), isFalse);
      final during = DateTime(2026, 12, 15), after = DateTime(2027, 2, 2);
      expect(Pricing.listPrice(ProPlan.lifetime, 'EG', at: during)!.format(), 'EGP 2,999.99');
      expect(Pricing.listPrice(ProPlan.lifetime, 'EG', at: after)!.format(), 'EGP 3,999.99');
      expect(Pricing.listPrice(ProPlan.lifetime, 'US', at: after)!.format(), r'$69.99');
      expect(Pricing.listPrice(ProPlan.lifetime, 'TR', at: after)!.format(), r'$29.99',
          reason: 'tiers B and C keep theirs until the owner names new ones');
      expect(Pricing.listPrice(ProPlan.yearly, 'EG', at: after)!.format(), 'EGP 299.99');
    });

    test('a lifetime bought inside the window makes a Founder', () {
      Founders.opensAt = DateTime(2026, 11, 1);
      expect(Founders.isFounder(DateTime(2026, 11, 20)), isTrue);
      expect(Founders.isFounder(DateTime(2027, 1, 31, 23)), isTrue);
      expect(Founders.isFounder(DateTime(2027, 2, 1)), isFalse, reason: 'the window ends where it did');
      expect(Founders.isFounder(DateTime(2027, 3, 1)), isFalse);
      expect(Founders.isFounder(null), isFalse);
    });

    // Sales need FOUNDERS_OPENS set, not arrived (ProController.salesOpen): a
    // review or TestFlight build made before the day sells lifetime at the
    // founders price, so its buyer is a Founder too.
    test('a lifetime bought before the window opens, at the founders price, makes a Founder', () {
      Founders.opensAt = DateTime(2026, 11, 1);
      final before = DateTime(2026, 10, 20);
      expect(Founders.openAt(before), isFalse);
      expect(Founders.foundersPriceAt(before), isTrue);
      expect(Pricing.listPrice(ProPlan.lifetime, 'EG', at: before)!.format(), 'EGP 2,999.99');
      expect(Founders.isFounder(before), isTrue);
      expect(Founders.foundersPriceAt(DateTime(2027, 2, 1)), isFalse);
    });

    test('a build without the date makes no Founder', () {
      Founders.opensAt = null;
      expect(Founders.foundersPriceAt(DateTime(2026, 10, 20)), isFalse);
      expect(Founders.isFounder(DateTime(2026, 10, 20)), isFalse);
    });
  });
}
