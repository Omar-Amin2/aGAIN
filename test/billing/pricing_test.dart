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

    test('Egypt / Tier C, with lifetime at EGP 2,499.99', () {
      expect(Pricing.tierFor('EG'), PriceTier.c);
      expect(Pricing.listPrice(ProPlan.monthly, 'EG')!.format(), 'EGP 39.99');
      expect(Pricing.listPrice(ProPlan.yearly, 'EG')!.format(), 'EGP 299.99');
      expect(Pricing.listPrice(ProPlan.yearlyPrepaid, 'EG')!.format(), 'EGP 299.99');
      expect(Pricing.listPrice(ProPlan.lifetime, 'EG')!.format(), 'EGP 2,499.99');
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
      expect(Pricing.listPrice(ProPlan.lifetime, 'eg')!.format(), 'EGP 2,499.99');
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
      expect(const Money('EGP', 249999).format(), 'EGP 2,499.99');
    });
  });

  test("the store's own price string always wins", () {
    expect(
      Pricing.display(ProPlan.lifetime, storePrice: 'E£2,499.99', countryCode: 'EG'),
      'E£2,499.99',
    );
    expect(Pricing.display(ProPlan.yearly, storePrice: '  ', countryCode: 'EG'), 'EGP 299.99');
    expect(Pricing.display(ProPlan.yearly, countryCode: 'US'), r'$19.99');
    expect(Pricing.display(ProPlan.yearlyPrepaid, countryCode: 'US'), isNull);
  });

  group('store identifiers', () {
    test('map back to plans', () {
      expect(BillingConfig.planForProduct('pro_lifetime'), ProPlan.lifetime);
      expect(BillingConfig.planForProduct('pro:yearly'), ProPlan.yearly);
      expect(BillingConfig.planForProduct('pro', basePlan: 'monthly'), ProPlan.monthly);
      expect(BillingConfig.planForProduct('pro:yearly-prepaid'), ProPlan.yearlyPrepaid);
      expect(BillingConfig.planForProduct('pro_yearly'), ProPlan.yearly);
      expect(BillingConfig.planForProduct('pro_monthly'), ProPlan.monthly);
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

    test('the Play package name matches the Android application id', () {
      final gradle = File('android/app/build.gradle.kts').readAsStringSync();
      expect(gradle, contains('applicationId = "${BillingConfig.androidPackageName}"'));
    });
  });
}
