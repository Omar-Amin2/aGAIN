import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:workout_tracker/config/pricing.dart';
import 'package:workout_tracker/services/billing/entitlement_cache.dart';
import 'package:workout_tracker/services/billing/entitlements.dart';

void main() {
  final t0 = DateTime(2026, 10, 6, 12);

  StoreEntitlement lifetime({DateTime? at, String customer = 'alice'}) => StoreEntitlement(
    source: ProSource.lifetime,
    verifiedAt: at ?? t0,
    customerId: customer,
    plan: ProPlan.lifetime,
  );

  StoreEntitlement yearly({
    DateTime? at,
    required DateTime expires,
    bool renews = true,
    String customer = 'alice',
  }) => StoreEntitlement(
    source: ProSource.subscription,
    verifiedAt: at ?? t0,
    expiresAt: expires,
    willRenew: renews,
    customerId: customer,
    plan: ProPlan.yearly,
  );

  StoreEntitlement inactive({required DateTime at, String customer = 'alice'}) =>
      StoreEntitlement.none(verifiedAt: at, customerId: customer);

  group('lifetime never downgrades', () {
    final e = const Entitlements().withStoreAnswer(lifetime());

    test('stays Pro offline for 10 years', () {
      for (final years in [0, 1, 5, 10]) {
        final now = t0.add(Duration(days: 365 * years));
        expect(e.isProAt(now), isTrue, reason: '$years years later');
        expect(e.sourceAt(now), ProSource.lifetime);
      }
    });

    test('a stale "inactive" (the SDK offline copy) changes nothing', () {
      expect(e.withStoreAnswer(inactive(at: t0)), e);
    });

    test('an older answer changes nothing', () {
      final older = inactive(at: t0.subtract(const Duration(days: 3)));
      expect(e.withStoreAnswer(older), e);
    });

    test("another customer's answer can't revoke it (sign-out, other account)", () {
      final other = inactive(at: t0.add(const Duration(days: 1)), customer: r'$RCAnonymousID:2');
      final after = e.withStoreAnswer(other);
      expect(after.isProAt(t0.add(const Duration(days: 400))), isTrue);
      expect(after.store!.source, ProSource.lifetime);
    });

    test("another account's subscription doesn't replace it (and later run out)", () {
      final other = yearly(
        at: t0.add(const Duration(days: 1)),
        expires: t0.add(const Duration(days: 30)),
        customer: 'bob',
      );
      final after = e.withStoreAnswer(other);
      expect(after.store!.source, ProSource.lifetime);
      expect(after.isProAt(t0.add(const Duration(days: 365))), isTrue);
      // The same customer upgrading or re-verifying still updates it.
      final again = e.withStoreAnswer(lifetime(at: t0.add(const Duration(days: 2))));
      expect(again.store!.verifiedAt, t0.add(const Duration(days: 2)));
    });

    test('sign-out keeps it; a subscription is cleared', () {
      expect(e.signedOut(), e);
      final sub = const Entitlements().withStoreAnswer(
        yearly(expires: t0.add(const Duration(days: 300))),
      );
      expect(sub.signedOut().store, isNull);
      expect(sub.signedOut().isProAt(t0), isFalse);
    });

    test('a clock moved back keeps it', () {
      expect(e.isProAt(DateTime(2001)), isTrue);
    });

    test('only a fresh answer from its own customer ends it (a refund)', () {
      final refund = inactive(at: t0.add(const Duration(days: 2)));
      final after = e.withStoreAnswer(refund);
      expect(after.isProAt(t0.add(const Duration(days: 3))), isFalse);
    });
  });

  group('subscriptions offline', () {
    final expires = t0.add(const Duration(days: 30));

    test('a renewing subscription stays Pro for 7 days past expiry, then drops', () {
      final e = const Entitlements().withStoreAnswer(yearly(expires: expires));
      expect(e.isProAt(expires.subtract(const Duration(minutes: 1))), isTrue);
      expect(e.isProAt(expires.add(const Duration(days: 6, hours: 23))), isTrue);
      expect(e.isProAt(expires.add(const Duration(days: 7))), isFalse);
    });

    test('a cancelled one ends at expiry (no grace: it is known to end)', () {
      final e = const Entitlements().withStoreAnswer(yearly(expires: expires, renews: false));
      expect(e.isProAt(expires.subtract(const Duration(seconds: 1))), isTrue);
      expect(e.isProAt(expires), isFalse);
    });

    test('a stale "inactive" never downgrades; the grace rules decide', () {
      final e = const Entitlements().withStoreAnswer(yearly(expires: expires));
      final stale = e.withStoreAnswer(inactive(at: t0));
      expect(stale, e);
      expect(stale.isProAt(expires.add(const Duration(days: 3))), isTrue);
    });

    test('a fresh "inactive" from the store downgrades (expired or refunded)', () {
      final e = const Entitlements().withStoreAnswer(yearly(expires: expires));
      final fresh = e.withStoreAnswer(inactive(at: t0.add(const Duration(days: 1))));
      expect(fresh.isProAt(t0.add(const Duration(days: 2))), isFalse);
    });

    test('a fresh renewal extends it', () {
      final e = const Entitlements()
          .withStoreAnswer(yearly(expires: expires))
          .withStoreAnswer(yearly(at: expires, expires: expires.add(const Duration(days: 365))));
      expect(e.isProAt(expires.add(const Duration(days: 300))), isTrue);
    });

    test('a clock set back more than a day counts as the verification time', () {
      final verified = DateTime(2026, 10, 1);
      final e = const Entitlements().withStoreAnswer(
        yearly(at: verified, expires: DateTime(2026, 10, 20), renews: false),
      );
      // Clock moved to 2020: treated as 1 Oct 2026, still inside the period.
      expect(e.isProAt(DateTime(2020)), isTrue);
    });
  });

  test('sign-out keeps only a lifetime purchase', () {
    final sub = const Entitlements().withStoreAnswer(yearly(expires: t0.add(const Duration(days: 30))));
    expect(sub.signedOut(), Entitlements.none);
    final life = const Entitlements().withStoreAnswer(lifetime());
    expect(life.signedOut(), life);
  });

  group('EntitlementCache', () {
    late SharedPreferences prefs;

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      prefs = await SharedPreferences.getInstance();
    });

    test('round-trips every field', () async {
      final e = Entitlements(
        store: StoreEntitlement(
          source: ProSource.subscription,
          verifiedAt: t0,
          expiresAt: t0.add(const Duration(days: 365)),
          willRenew: true,
          billingIssue: true,
          trial: true,
          customerId: 'uid-1',
          productId: 'pro:yearly',
          plan: ProPlan.yearly,
          managementUrl: 'https://play.google.com/store/account/subscriptions',
          boughtIn: BillingStore.appStore,
        ),
      );
      await EntitlementCache(prefs).write(e);
      expect(EntitlementCache(prefs).read(), e);
    });

    test('a subscription billed beside a lifetime goes through the cache', () async {
      final e = Entitlements(
        store: StoreEntitlement(
          source: ProSource.lifetime,
          verifiedAt: t0,
          customerId: 'uid-1',
          plan: ProPlan.lifetime,
          boughtIn: BillingStore.appStore,
          renewingBeside: (endsAt: t0.add(const Duration(days: 5)), trial: true, boughtIn: BillingStore.playStore),
        ),
      );
      await EntitlementCache(prefs).write(e);
      final read = EntitlementCache(prefs).read();
      expect(read, e);
      expect(read.store!.stillBilling, isTrue);
      expect(read.store!.trialChargesAt, t0.add(const Duration(days: 5)));
      expect(read.store!.billedBy, BillingStore.playStore);
      await prefs.setString(EntitlementCache.kStore, '{"source":"lifetime","verifiedAt":1,"renewingBeside":3}');
      expect(EntitlementCache(prefs).read().store, isNull);
    });

    test('lifetime survives a restart with no store at all (offline launch)', () async {
      await EntitlementCache(prefs).write(const Entitlements().withStoreAnswer(lifetime()));
      // A new launch years later, nothing but the cache.
      final read = EntitlementCache(prefs).read();
      expect(read.isProAt(t0.add(const Duration(days: 3650))), isTrue);
    });

    test('empty and broken caches read as free, without throwing', () async {
      expect(EntitlementCache(prefs).read(), Entitlements.none);
      await prefs.setString(EntitlementCache.kStore, '{not json');
      expect(EntitlementCache(prefs).read().store, isNull);
      await prefs.setString(EntitlementCache.kStore, '{"source":"lifetime","verifiedAt":"x"}');
      expect(EntitlementCache(prefs).read().store, isNull);
      await prefs.setString(EntitlementCache.kStore, '{"source":"preview","verifiedAt":1}');
      expect(EntitlementCache(prefs).read().store, isNull);
    });

    test('writing "no store answer" removes the key', () async {
      final cache = EntitlementCache(prefs);
      await cache.write(const Entitlements().withStoreAnswer(lifetime()));
      await cache.write(Entitlements.none);
      expect(prefs.getString(EntitlementCache.kStore), isNull);
    });
  });

  test('the purchase date goes through the cache, for the Founder badge (13 Oct)', () {
    final store = StoreEntitlement(
      source: ProSource.lifetime,
      verifiedAt: DateTime(2026, 11, 20, 9),
      productId: 'pro_lifetime',
      plan: ProPlan.lifetime,
      purchasedAt: DateTime(2026, 11, 20, 8, 59),
    );
    final back = StoreEntitlement.fromJson(store.toJson());
    expect(back, store);
    expect(back.purchasedAt, DateTime(2026, 11, 20, 8, 59));
    final old = Map<String, Object?>.of(store.toJson())..remove('purchasedAt');
    expect(StoreEntitlement.fromJson(old).purchasedAt, isNull, reason: 'a cache from before reads');
  });
}
