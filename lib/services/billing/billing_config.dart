import 'package:flutter/foundation.dart';

import '../../config/pricing.dart';
import '../../l10n/l10n.dart';
import 'entitlements.dart';

/// Store and RevenueCat setup (money.md §2.2). The identifiers must match
/// Play Console, App Store Connect and the RevenueCat dashboard exactly;
/// `docs/plan/store-setup.md` lists them.
abstract final class BillingConfig {
  /// RevenueCat public SDK keys, passed at build time:
  /// `flutter build appbundle --dart-define=REVENUECAT_ANDROID_KEY=goog_…`, or
  /// from the git-ignored `config/billing.json` with
  /// `--dart-define-from-file=config/billing.json` (shape in
  /// `config/billing.example.json`; `docs/plan/store-setup.md`).
  /// Empty means no real store: the app uses the test store instead.
  static const androidKey = String.fromEnvironment('REVENUECAT_ANDROID_KEY');
  static const iosKey = String.fromEnvironment('REVENUECAT_IOS_KEY');

  /// The test store's country, for trying regional prices in debug builds
  /// (`--dart-define=BILLING_TEST_COUNTRY=EG`). Empty: the phone's region.
  static const testCountry = String.fromEnvironment('BILLING_TEST_COUNTRY');

  /// `--dart-define=PRO_SALES=off`: a release build that sells nothing on
  /// purpose (Pro not on sale yet), so it has no store key and no
  /// `FOUNDERS_OPENS`. [releaseSetupChecked] wants one or the other.
  static const salesOff = String.fromEnvironment('PRO_SALES') == 'off';

  /// As passed; `Founders.opensAt` parses it.
  static const _foundersOpens = String.fromEnvironment('FOUNDERS_OPENS');

  /// Stops a release build (`flutter build ... --release`, `shorebird
  /// release`) that would ship as the test store, or with sales closed, by
  /// mistake (Masareefy lesson 14): a build made without
  /// `--dart-define-from-file=config/billing.json` said only "Pro isn't on
  /// sale yet", which looks the same as a build that means it. A constant
  /// that can't be evaluated fails the compile with [_releaseSetupMissing]
  /// as its message, before anything ships; debug and profile builds, the
  /// tests and the analyzer never take that branch. A release build either
  /// sells (a store key and `FOUNDERS_OPENS`, which release builds need to
  /// open sales) or says it doesn't ([salesOff], with neither). What a
  /// constant can't see, this platform's own key or a date that doesn't
  /// parse, the Pro screen says (`ProController.missingSetup`).
  static const int releaseSetupChecked = !kReleaseMode ||
          (salesOff
              ? androidKey == '' && iosKey == '' && _foundersOpens == ''
              : (androidKey != '' || iosKey != '') && _foundersOpens != '')
      ? 0
      : _releaseSetupMissing as int;

  static const Object _releaseSetupMissing =
      'This release build has no Pro store setup. Build it with --dart-define-from-file=config/billing.json '
      '(REVENUECAT_ANDROID_KEY, REVENUECAT_IOS_KEY and FOUNDERS_OPENS; docs/plan/store-setup.md section 5), '
      'or with --dart-define=PRO_SALES=off and none of them for a build that sells nothing.';

  /// The define that holds [platform]'s key.
  static String keyNameFor(TargetPlatform platform) =>
      platform == TargetPlatform.iOS ? 'REVENUECAT_IOS_KEY' : 'REVENUECAT_ANDROID_KEY';

  /// The key for [platform], or null when none is configured.
  static String? apiKeyFor(TargetPlatform platform) {
    final key = switch (platform) {
      TargetPlatform.android => androidKey,
      TargetPlatform.iOS => iosKey,
      _ => '',
    };
    return key.trim().isEmpty ? null : key.trim();
  }

  /// The RevenueCat entitlement every Pro product unlocks.
  static const entitlementId = 'pro';

  // ---- RevenueCat packages (offerings `default` and `prepaid_markets`) ------

  static const monthlyPackage = r'$rc_monthly';
  static const yearlyPackage = r'$rc_annual';
  static const lifetimePackage = r'$rc_lifetime';

  /// Custom package in the `prepaid_markets` offering (EG, IN).
  static const prepaidPackage = 'yearly_prepaid';

  // ---- store products ---------------------------------------------------------

  /// Google Play: one subscription with three base plans, and a one-time
  /// product that is never consumed.
  static const playSubscription = 'pro';
  static const playMonthlyBasePlan = 'monthly';
  static const playYearlyBasePlan = 'yearly';
  static const playPrepaidBasePlan = 'yearly-prepaid';
  static const playLifetime = 'pro_lifetime';

  /// App Store: subscription group "Pro" and a non-consumable. Monthly is
  /// `again_pro_monthly` because App Store product IDs are unique across the
  /// whole developer account and another app already uses `pro_monthly`.
  static const appStoreMonthly = 'again_pro_monthly';
  static const appStoreYearly = 'pro_yearly';
  static const appStoreLifetime = 'pro_lifetime';

  /// Which plan a store product is. RevenueCat reports Play subscriptions as
  /// `pro:yearly` (product:base plan) and gives the base plan separately.
  static ProPlan? planForProduct(String? productId, {String? basePlan}) {
    if (productId == null) return null;
    final base = basePlan ?? (productId.contains(':') ? productId.split(':').last : null);
    // Play may name a one-time product with its purchase option ("pro_lifetime:lifetime").
    final product = productId.split(':').first;
    if (product == playLifetime || product == appStoreLifetime) return ProPlan.lifetime;
    if (base == playPrepaidBasePlan) return ProPlan.yearlyPrepaid;
    if (base == playYearlyBasePlan || productId == appStoreYearly) return ProPlan.yearly;
    if (base == playMonthlyBasePlan || productId == appStoreMonthly) return ProPlan.monthly;
    return null;
  }

  /// Where to manage a subscription when the store didn't give a link.
  static Uri fallbackManagementUrl(TargetPlatform platform, {required String packageName}) =>
      platform == TargetPlatform.iOS
      ? Uri.parse('https://apps.apple.com/account/subscriptions')
      : Uri.https('play.google.com', '/store/account/subscriptions', {'package': packageName});

  /// The store's name in a sentence ("Open {0} to manage your
  /// subscription."), in the app's language: one place, so the account and
  /// Pro screens can't drift apart. [platform]'s own store, or [boughtIn]
  /// when a purchase names where it was made: an App Store subscription seen
  /// on an Android phone is cancelled in the App Store.
  static String storeName(TargetPlatform platform, {BillingStore? boughtIn}) => switch (boughtIn) {
    BillingStore.appStore => tr('the App Store'),
    BillingStore.playStore => tr('Google Play'),
    null => platform == TargetPlatform.iOS ? tr('the App Store') : tr('Google Play'),
  };

  /// The Android application id (for the Play subscriptions link).
  static const androidPackageName = 'com.againgym.app';
}
