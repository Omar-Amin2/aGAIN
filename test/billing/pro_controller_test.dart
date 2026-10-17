import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:workout_tracker/config/pricing.dart';
import 'package:workout_tracker/main.dart' show refreshProAfterWorkouts;
import 'package:workout_tracker/services/billing/billing.dart';
import 'package:workout_tracker/services/billing/entitlement_cache.dart';
import 'package:workout_tracker/services/billing/entitlements.dart';
import 'package:workout_tracker/services/billing/fake_billing.dart';
import 'package:workout_tracker/services/billing/trial_reminder.dart';
import 'package:workout_tracker/services/upsell_policy.dart';
import 'package:workout_tracker/state/pro_controller.dart';

/// The trial reminder's notifications: the one pending, if any.
class _Notifications implements TrialReminderNotifications {
  DateTime? pending;
  String? body;

  @override
  Future<void> schedule({required int id, required DateTime at, required String title, required String body}) async {
    pending = at;
    this.body = body;
  }

  @override
  Future<void> cancel(int id) async => pending = null;
}

/// A one-shot timer the test fires by hand.
class _Timer implements Timer {
  _Timer(this.wait, this.fire);
  final Duration wait;
  final void Function() fire;
  var cancelled = false;

  @override
  void cancel() => cancelled = true;

  @override
  bool get isActive => !cancelled;

  @override
  int get tick => 0;
}

/// A store that is real (not the test store), for the "sales closed" rules.
class _RealStore extends FakeBilling {
  _RealStore({super.clock});
  @override
  bool get isTestStore => false;
}

void main() {
  late SharedPreferences prefs;
  late DateTime now;
  late FakeBilling store;
  late List<BillingProblem> problems;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
    now = DateTime(2026, 10, 6, 12);
    store = FakeBilling(countryCode: 'EG', clock: () => now);
    problems = [];
  });

  ProController make({
    Billing? billing,
    bool? featuresReady,
    TrialReminder? reminder,
    bool releaseBuild = false,
    Timer Function(Duration wait, void Function() then)? timer,
  }) {
    final pro = ProController(
      billing: billing ?? store,
      cache: EntitlementCache(prefs),
      upsell: UpsellPolicy(prefs, clock: () => now),
      clock: () => now,
      featuresReady: featuresReady,
      trialReminder: reminder,
      reportProblem: problems.add,
      releaseBuild: releaseBuild,
      timer: timer,
    );
    addTearDown(pro.dispose);
    return pro;
  }

  /// A new launch of the app: a new store client and controller over the
  /// same prefs, so only the cache carries over.
  ProController relaunch(ProController old) {
    final next = FakeBilling(countryCode: 'EG', clock: () => now)
      ..online = store.online
      ..staleWhenOffline = store.staleWhenOffline;
    store = next;
    return make(billing: next);
  }

  test('shows the cached Pro before the store answers (no flicker)', () async {
    await EntitlementCache(prefs).write(
      Entitlements(
        store: StoreEntitlement(source: ProSource.lifetime, verifiedAt: now, customerId: 'x'),
      ),
    );
    final pro = make();
    expect(pro.isPro, isTrue, reason: 'read synchronously in the constructor');
    expect(store.configured, isFalse);
  });

  test('buying lifetime, then years offline: still Pro on every launch', () async {
    var pro = make();
    await pro.start();
    await pro.loadOffers();
    final lifetime = pro.offerFor(ProPlan.lifetime)!;
    expect(lifetime.priceString, 'EGP 2,999.99');
    expect(await pro.buy(lifetime), isTrue);
    expect(pro.source, ProSource.lifetime);
    expect(pro.notice, ProNotice.purchased);

    store.online = false;
    for (final years in [1, 4, 10]) {
      now = DateTime(2026 + years, 10, 6);
      pro = relaunch(pro);
      await pro.start();
      await pro.refresh();
      expect(pro.isPro, isTrue, reason: '$years years offline');
    }
  });

  test('a network error never downgrades, and neither does the SDK offline copy', () async {
    store.grantSubscription(endsAt: now.add(const Duration(days: 30)));
    final pro = make();
    await pro.start();
    expect(pro.source, ProSource.subscription);

    store.online = false;
    await pro.refresh();
    expect(pro.isPro, isTrue);

    // Past the paid period, the SDK's cached copy says "inactive" with the
    // old request date: the 7-day grace still applies.
    store.staleWhenOffline = true;
    now = now.add(const Duration(days: 33));
    await pro.refresh();
    expect(pro.isPro, isTrue);
    now = now.add(const Duration(days: 5));
    expect(pro.isPro, isFalse, reason: 'grace is 7 days past expiry');
  });

  test('a store that fails to start (no Google Play) keeps the cache and says why', () async {
    await EntitlementCache(prefs).write(
      Entitlements(
        store: StoreEntitlement(source: ProSource.lifetime, verifiedAt: now, customerId: 'x'),
      ),
    );
    store.hasStore = false;
    final pro = make();
    await pro.start();
    expect(pro.isPro, isTrue);
    await pro.loadOffers();
    expect(pro.offersState, OffersState.failed);
    expect(pro.offersError, BillingErrorCode.storeUnavailable);
  });

  test('a refund confirmed by the store ends Pro; data is not touched', () async {
    final pro = make();
    await pro.start();
    await pro.loadOffers();
    await pro.buy(pro.offerFor(ProPlan.lifetime)!);
    expect(pro.isPro, isTrue);
    store.refund();
    now = now.add(const Duration(days: 1));
    store.pushChange();
    await pumpEventQueue();
    expect(pro.isPro, isFalse);
  });

  test('offline, the plans say "connect", never a cached price', () async {
    final pro = make();
    await pro.start();
    await pro.loadOffers();
    expect(pro.offers, isNotEmpty);
    store.online = false;
    await pro.loadOffers();
    expect(pro.offersState, OffersState.failed);
    expect(pro.offersError, BillingErrorCode.network);
    expect(pro.offers, isEmpty);
  });

  test('Egypt gets the prepaid plan; the US does not', () async {
    var pro = make();
    await pro.start();
    await pro.loadOffers();
    expect(pro.offerFor(ProPlan.yearlyPrepaid)?.priceString, 'EGP 299.99');

    store = FakeBilling(countryCode: 'US', clock: () => now);
    pro = make(billing: store);
    await pro.start();
    await pro.loadOffers();
    expect(pro.offers.map((o) => o.plan), [ProPlan.yearly, ProPlan.monthly, ProPlan.lifetime]);
    expect(pro.offerFor(ProPlan.lifetime)!.priceString, r'$49.99');
  });

  group('purchase outcomes', () {
    late ProController pro;

    setUp(() async {
      pro = make();
      await pro.start();
      await pro.loadOffers();
    });

    test('cancelled: nothing changes and nothing is said', () async {
      store.nextPurchaseStatus = PurchaseStatus.cancelled;
      expect(await pro.buy(pro.offerFor(ProPlan.yearly)!), isFalse);
      expect(pro.isPro, isFalse);
      expect(pro.notice, isNull);
      expect(pro.error, isNull);
    });

    test('pending: no Pro until the store confirms it', () async {
      store.nextPurchaseStatus = PurchaseStatus.pending;
      expect(await pro.buy(pro.offerFor(ProPlan.yearlyPrepaid)!), isFalse);
      expect(pro.isPro, isFalse);
      expect(pro.notice, ProNotice.pending);
    });

    test('errors are kept as typed codes and change nothing', () async {
      store.nextFailure = const BillingFailure(BillingErrorCode.network);
      expect(await pro.buy(pro.offerFor(ProPlan.monthly)!), isFalse);
      expect(pro.error, BillingErrorCode.network);
      expect(pro.isPro, isFalse);
    });

    test('lifetime over a renewing subscription: tell the user to cancel it', () async {
      await pro.buy(pro.offerFor(ProPlan.yearly)!);
      expect(pro.store!.willRenew, isTrue);
      await pro.buy(pro.offerFor(ProPlan.lifetime)!);
      expect(pro.source, ProSource.lifetime);
      expect(pro.notice, ProNotice.cancelOldSubscription);
    });

    test('one action at a time', () async {
      store.purchaseGate = Completer<void>();
      final first = pro.buy(pro.offerFor(ProPlan.yearly)!);
      expect(pro.busy, ProTask.purchase);
      expect(await pro.buy(pro.offerFor(ProPlan.monthly)!), isFalse);
      expect(await pro.restore(), isFalse);
      store.purchaseGate!.complete();
      expect(await first, isTrue);
      expect(pro.busy, isNull);
      expect(store.purchases, [ProPlan.yearly]);
    });
  });

  // Masareefy's billing lessons (17 Oct).
  group('lessons from Masareefy', () {
    late ProController pro;

    setUp(() async {
      pro = make();
      await pro.start();
      await pro.loadOffers();
    });

    test('"already owned" while buying restores by itself and says so, with no error', () async {
      store.grantLifetime(); // bought on this store account in an earlier build
      store.nextFailure = const BillingFailure(BillingErrorCode.alreadyOwned);
      expect(await pro.buy(pro.offerFor(ProPlan.lifetime)!), isTrue);
      expect(pro.source, ProSource.lifetime);
      expect(pro.notice, ProNotice.restored);
      expect(pro.error, isNull);
    });

    test('"already owned" and the restore finds nothing: a calm notice, not an error', () async {
      store.nextFailure = const BillingFailure(BillingErrorCode.alreadyOwned);
      expect(await pro.buy(pro.offerFor(ProPlan.yearly)!), isFalse);
      expect(pro.notice, ProNotice.ownedElsewhere);
      expect(pro.error, isNull);
    });

    // A guest's restore can move an account's Pro to them (money.md §2.5),
    // so the screen asks first (pro_screen_test).
    test('"already owned" while a guest buys restores nothing by itself', () async {
      await pro.setUser('uid-1');
      await pro.buy(pro.offerFor(ProPlan.yearly)!);
      now = now.add(const Duration(minutes: 1));
      await pro.setUser(null);
      expect(pro.isPro, isFalse);

      store.nextFailure = const BillingFailure(BillingErrorCode.alreadyOwned);
      expect(await pro.buy(pro.offerFor(ProPlan.yearly)!), isFalse);
      expect(pro.notice, ProNotice.ownedAsGuest);
      expect(pro.error, isNull);
      expect(pro.isPro, isFalse);
      now = now.add(const Duration(minutes: 1));
      await pro.setUser('uid-1');
      expect(pro.isPro, isTrue, reason: 'the account kept its Pro');
    });

    test("never buys or restores on the wrong customer: one more logIn, then a refusal", () async {
      store.logInFails = true;
      await pro.setUser('uid-1'); // the logIn failed: the store is still anonymous
      expect(store.isAnonymous, isTrue);
      expect(await pro.buy(pro.offerFor(ProPlan.yearly)!), isFalse);
      expect(pro.error, BillingErrorCode.notIdentified);
      expect(store.purchases, isEmpty, reason: 'nothing bought on the anonymous id');
      expect(await pro.restore(), isFalse);
      expect(pro.error, BillingErrorCode.notIdentified);
      expect(problems.where((p) => p.step == 'identity'), hasLength(2));

      store.logInFails = false;
      expect(await pro.buy(pro.offerFor(ProPlan.yearly)!), isTrue, reason: 'the retried logIn worked');
      expect(store.customerId, 'uid-1');
    });

    test("a guest's purchase waits for the store to leave a lost account", () async {
      await pro.setUser('uid-1');
      store.nextFailure = const BillingFailure(BillingErrorCode.network);
      await pro.setUser(null); // the logOut failed: still uid-1 in the store
      expect(store.customerId, 'uid-1');
      expect(await pro.buy(pro.offerFor(ProPlan.yearly)!), isTrue);
      expect(store.isAnonymous, isTrue, reason: 'logged out first, then bought');
    });

    test('billing failures are recorded by step and code only; offline starts are not', () async {
      store.nextFailure = const BillingFailure(BillingErrorCode.storeProblem, 'details stay on the phone');
      await pro.buy(pro.offerFor(ProPlan.monthly)!);
      store.nextFailure = const BillingFailure(BillingErrorCode.network);
      await pro.restore();
      store.online = false;
      await pro.loadOffers();
      await pro.setUser('uid-2');
      expect(problems.map((p) => '$p'), ['BillingProblem(purchase: storeProblem)', 'BillingProblem(restore: network)']);
    });
  });

  group('restore and accounts', () {
    test('restore finds nothing, or brings purchases back to this customer', () async {
      final pro = make();
      await pro.start();
      expect(await pro.restore(), isFalse);
      expect(pro.notice, ProNotice.nothingToRestore);

      await pro.setUser('uid-1');
      store.grantLifetime(); // bought on this store account
      await pro.setUser(null); // a new anonymous customer
      expect(await pro.restore(), isTrue);
      expect(pro.notice, ProNotice.restored);
    });

    test('a guest purchase follows the guest into their account', () async {
      final pro = make();
      await pro.start();
      await pro.loadOffers();
      await pro.buy(pro.offerFor(ProPlan.yearly)!);
      await pro.setUser('uid-1');
      expect(store.customerId, 'uid-1');
      expect(pro.source, ProSource.subscription);
    });

    test('sign-out drops a subscription but keeps lifetime on the phone', () async {
      var pro = make();
      await pro.start();
      await pro.setUser('uid-1');
      await pro.loadOffers();
      await pro.buy(pro.offerFor(ProPlan.yearly)!);
      await pro.setUser(null);
      expect(pro.isPro, isFalse);

      store.refund();
      store = FakeBilling(countryCode: 'EG', clock: () => now);
      pro = make(billing: store);
      await pro.start();
      await pro.setUser('uid-2');
      await pro.loadOffers();
      await pro.buy(pro.offerFor(ProPlan.lifetime)!);
      now = now.add(const Duration(minutes: 1));
      await pro.setUser(null);
      expect(pro.source, ProSource.lifetime, reason: "the phone's store account owns it");
    });

    test('signing in while the store is still starting identifies afterwards', () async {
      final pro = make();
      final started = pro.start();
      await pro.setUser('uid-1');
      await started;
      expect(store.customerId, 'uid-1');
    });

    // The SDK starts as its last customer. A phone that let go of a lost
    // sign-in ("use the phone as a guest"), or whose sign-out couldn't log
    // out, must not stay that account in the store.
    test("a guest's first word logs out the store's leftover account", () async {
      final s1 = FakeBilling(countryCode: 'EG', clock: () => now, prefs: prefs);
      var pro = make(billing: s1);
      await pro.start();
      await pro.setUser('uid-1');
      await pro.loadOffers();
      await pro.buy(pro.offerFor(ProPlan.yearly)!);

      // Next launch: the account's sign-in was lost, so Pro hears nothing...
      final s2 = FakeBilling(countryCode: 'EG', clock: () => now, prefs: prefs);
      pro = make(billing: s2);
      await pro.start();
      expect(s2.customerId, 'uid-1');
      expect(pro.isPro, isTrue, reason: 'a subscriber stays Pro meanwhile');
      // ...until the phone goes on as a guest.
      now = now.add(const Duration(minutes: 1));
      await pro.setUser(null);
      expect(s2.isAnonymous, isTrue);
      expect(pro.isPro, isFalse);

      // The same when the guest is known before the store starts.
      final s3 = FakeBilling(countryCode: 'EG', clock: () => now, prefs: prefs);
      await s3.identify('uid-1');
      pro = make(billing: s3);
      await pro.setUser(null);
      await pro.start();
      expect(s3.isAnonymous, isTrue);
    });

    // Offline, that logOut fails: the account's subscription goes all the
    // same, as at a sign-out (money.md §2.5); a guest's own purchase stays.
    test("offline, a guest's first word still clears the account's subscription, never a guest's own", () async {
      store = FakeBilling(countryCode: 'EG', clock: () => now, prefs: prefs);
      var pro = make();
      await pro.start();
      await pro.setUser('uid-1');
      await pro.loadOffers();
      await pro.buy(pro.offerFor(ProPlan.yearly)!);

      // Next launch: the account's sign-in was lost, and the phone is offline.
      store = FakeBilling(countryCode: 'EG', clock: () => now, prefs: prefs)..online = false;
      pro = make();
      await pro.start();
      expect(pro.isPro, isTrue, reason: 'a subscriber stays Pro meanwhile');
      await pro.setUser(null);
      expect(pro.isPro, isFalse);
      expect(pro.store, isNull);

      store = FakeBilling(countryCode: 'EG', clock: () => now);
      pro = make();
      await pro.start();
      await pro.setUser(null);
      await pro.loadOffers();
      await pro.buy(pro.offerFor(ProPlan.yearly)!);
      store.online = false;
      pro = relaunch(pro);
      await pro.start();
      await pro.setUser(null);
      expect(pro.isPro, isTrue);
    });

    test('a guest who stays a guest keeps their customer', () async {
      final pro = make();
      await pro.start();
      await pro.loadOffers();
      await pro.buy(pro.offerFor(ProPlan.yearly)!);
      final guest = store.customerId;
      await pro.setUser(null);
      await pro.setUser(null);
      expect(store.customerId, guest);
      expect(pro.isPro, isTrue);
    });
  });

  group('sales open only where something can be bought', () {
    test('a real store with no shipped Pro feature sells nothing', () async {
      final pro = make(billing: _RealStore(clock: () => now), featuresReady: false);
      await pro.start();
      expect(pro.salesOpen, isFalse);
      await pro.loadOffers();
      expect(await pro.buy(pro.offerFor(ProPlan.yearly)!), isFalse);
      expect(pro.isPro, isFalse);
    });

    test('the test store in a release build sells nothing', () async {
      final pro = make(billing: FakeBilling(clock: () => now, purchasesEnabled: false));
      await pro.start();
      await pro.loadOffers();
      expect(pro.offersError, BillingErrorCode.storeUnavailable);
    });

    test('the same build sells once a Pro feature ships, with a real store', () async {
      final pro = make(billing: _RealStore(clock: () => now), featuresReady: true);
      await pro.start();
      expect(pro.salesOpen, isTrue);
    });

    // Audit E6 (owner's pick, 17 Oct): one build-time date opens both stores.
    test('a release build sells only with FOUNDERS_OPENS set; debug runs need none', () async {
      addTearDown(() => Founders.opensAt = null);
      Founders.opensAt = null;
      final release = make(billing: _RealStore(clock: () => now), featuresReady: true, releaseBuild: true);
      await release.start();
      expect(release.salesOpen, isFalse);
      expect(release.missingSetup, ['FOUNDERS_OPENS']);
      expect(problems.map((p) => '$p'), ['BillingProblem(setup without FOUNDERS_OPENS: notConfigured)']);
      await release.loadOffers();
      expect(await release.buy(release.offerFor(ProPlan.yearly)!), isFalse);

      Founders.opensAt = DateTime(2026, 11, 1);
      expect(release.salesOpen, isTrue);
      expect(release.missingSetup, isEmpty);

      Founders.opensAt = null;
      final debug = make(billing: _RealStore(clock: () => now), featuresReady: true);
      expect(debug.salesOpen, isTrue, reason: 'sandbox purchases with a key');
      expect(debug.missingSetup, isEmpty);
    });

    test('a release build on the test store names the missing key and date', () async {
      final pro = make(billing: FakeBilling(clock: () => now, purchasesEnabled: false), releaseBuild: true);
      expect(pro.missingSetup, ['REVENUECAT_ANDROID_KEY', 'FOUNDERS_OPENS']);
    });

    test('a release build without a store key keeps sales closed (13 Oct)', () async {
      final pro = make(
        billing: FakeBilling(clock: () => now, purchasesEnabled: false),
        featuresReady: true,
      );
      await pro.start();
      expect(pro.isTestStore, isTrue);
      expect(pro.simulatesSales, isFalse);
      expect(pro.salesOpen, isFalse);
    });
  });

  // The store's billing grace period keeps Pro; account hold ends it like
  // an expiry (owner, 17 Oct). RevenueCat moves the expiry to the grace
  // period's end and reports no "will renew" meanwhile.
  group('a declined renewal', () {
    test('the grace period keeps Pro with a payment problem; account hold ends it; a fixed card brings it back',
        () async {
      store.grantSubscription(endsAt: now.add(const Duration(days: 16)));
      store.billingIssue = true;
      final pro = make();
      await pro.start();
      expect(pro.isPro, isTrue);
      expect(pro.billingIssue, isTrue);
      expect(pro.store!.stillBilling, isTrue, reason: 'the store keeps trying to charge');

      now = now.add(const Duration(days: 3));
      store.accountHold();
      await pro.refresh();
      expect(pro.isPro, isFalse, reason: 'a fresh "no Pro" from the store, as at an expiry');
      expect(pro.billingIssue, isFalse);

      now = now.add(const Duration(days: 1));
      store.billingIssue = false;
      await pro.refresh();
      expect(pro.isPro, isTrue);
    });

    test('offline through the grace period: Pro ends with it, with no extra week', () async {
      store.grantSubscription(endsAt: now.add(const Duration(days: 16)));
      store.billingIssue = true;
      final pro = make();
      await pro.start();
      store.online = false;
      now = now.add(const Duration(days: 15));
      expect(pro.isPro, isTrue);
      now = now.add(const Duration(days: 1, minutes: 1));
      expect(pro.isPro, isFalse);
    });
  });

  // The yearly plan's store trial (owner, 17 Oct): one reminder two days
  // before it charges, only while it will renew.
  test('a trial that will renew sets the reminder; cancelled in the store, it goes', () async {
    final notifications = _Notifications();
    store.grantSubscription(endsAt: now.add(const Duration(days: 7)), trial: true);
    final pro = make(reminder: TrialReminder(notifications, clock: () => now));
    await pro.start();
    await pumpEventQueue();
    expect(pro.inTrial, isTrue);
    expect(notifications.pending, DateTime(2026, 10, 11, 12), reason: 'two days before Tue 13 Oct, noon');

    store.cancelRenewal();
    now = now.add(const Duration(minutes: 1));
    await pro.refresh();
    await pumpEventQueue();
    expect(notifications.pending, isNull);
    expect(pro.isPro, isTrue, reason: 'Pro until the trial ends');

    // A relaunch sets it from the cache before the store answers.
    store.grantSubscription(endsAt: now.add(const Duration(days: 6)), trial: true);
    await pro.refresh();
    final again = _Notifications();
    final offline = FakeBilling(countryCode: 'EG', clock: () => now)..online = false;
    final relaunched = make(billing: offline, reminder: TrialReminder(again, clock: () => now));
    await relaunched.start();
    await pumpEventQueue();
    expect(again.pending, isNotNull);
  });

  // The trial is billed to the phone's store account, so signing out (or
  // deleting the account) leaves its reminder on, across launches. The
  // guest's free Pro screen has no Manage, so it then names the store.
  test('signing out during the trial keeps the reminder', () async {
    final notifications = _Notifications();
    final pro = make(reminder: TrialReminder(notifications, clock: () => now, prefs: prefs));
    await pro.start();
    await pro.setUser('uid-1');
    store
      ..boughtIn = BillingStore.appStore
      ..grantSubscription(endsAt: now.add(const Duration(days: 7)), trial: true);
    await pro.refresh();
    await pumpEventQueue();
    expect(notifications.pending, DateTime(2026, 10, 11, 12));
    expect(notifications.body, endsWith('in Settings, under Pro.'));

    now = now.add(const Duration(minutes: 1));
    await pro.setUser(null);
    await pumpEventQueue();
    expect(pro.isPro, isFalse, reason: 'Pro stays with the account');
    expect(notifications.pending, DateTime(2026, 10, 11, 12));
    expect(notifications.body, endsWith('You can see or change it in the App Store.'));

    final guest = make(
      billing: FakeBilling(countryCode: 'EG', clock: () => now),
      reminder: TrialReminder(notifications, clock: () => now, prefs: prefs),
    );
    await guest.start();
    await guest.setUser(null);
    await pumpEventQueue();
    expect(notifications.pending, DateTime(2026, 10, 11, 12), reason: 'the next launch, as a guest');
    expect(notifications.body, endsWith('You can see or change it in the App Store.'));
  });

  // Buying lifetime cancels no subscription: the trial still turns into a
  // yearly payment, so its reminder stays (money.md §1.4).
  test('lifetime bought during the trial keeps the reminder', () async {
    final notifications = _Notifications();
    store.grantSubscription(endsAt: now.add(const Duration(days: 7)), trial: true);
    final pro = make(reminder: TrialReminder(notifications, clock: () => now));
    await pro.start();
    await pro.loadOffers();
    await pumpEventQueue();
    expect(notifications.pending, DateTime(2026, 10, 11, 12));

    expect(await pro.buy(pro.offerFor(ProPlan.lifetime)!), isTrue);
    await pumpEventQueue();
    expect(pro.source, ProSource.lifetime);
    expect(pro.notice, ProNotice.cancelOldSubscription);
    expect(pro.store!.stillBilling, isTrue);
    expect(notifications.pending, DateTime(2026, 10, 11, 12));
  });

  // Audit D6: Pro is looked at again when time alone ends it, and when a
  // workout closes (the shell's refresh on coming back skips a workout).
  group('time', () {
    late List<_Timer> timers;
    Timer timer(Duration wait, void Function() then) {
      final t = _Timer(wait, then);
      timers.add(t);
      return t;
    }

    _Timer pending() => timers.lastWhere((t) => !t.cancelled);

    setUp(() => timers = []);

    test('a subscription that won\'t renew ends at its end, on its own', () async {
      store.grantSubscription(endsAt: now.add(const Duration(days: 3)), renews: false);
      final pro = make(timer: timer);
      await pro.start();
      var heard = 0;
      pro.addListener(() => heard++);
      expect(pending().wait, const Duration(days: 3, seconds: 1));

      store.online = false; // nothing else would say so
      now = now.add(pending().wait);
      pending().fire();
      expect(heard, greaterThan(0));
      expect(pro.isPro, isFalse);
    });

    test('one that renews: at its end, then once the offline grace is over', () async {
      store.grantSubscription(endsAt: now.add(const Duration(days: 3)));
      final pro = make(timer: timer);
      await pro.start();
      store.online = false;
      now = now.add(pending().wait);
      pending().fire();
      expect(pro.isPro, isTrue, reason: 'the renewal may not have been seen yet');
      expect(pending().wait, const Duration(days: 7));
      now = now.add(pending().wait);
      pending().fire();
      expect(pro.isPro, isFalse);
    });

    test('a year ahead waits in shorter steps; lifetime and nothing wait for nothing', () async {
      store.grantSubscription(endsAt: now.add(const Duration(days: 365)));
      final pro = make(timer: timer);
      await pro.start();
      expect(pending().wait, const Duration(days: 20));
      store.refund();
      store.grantLifetime();
      now = now.add(const Duration(minutes: 1));
      await pro.refresh();
      expect(timers.where((t) => !t.cancelled), isEmpty);
    });

    test('a workout closing asks the store again', () async {
      final changes = ValueNotifier(0);
      addTearDown(changes.dispose);
      var inWorkout = true;
      final pro = make();
      await pro.start();
      // Renewed elsewhere while the lifter trained; the app hasn't heard.
      store.grantSubscription(endsAt: now.add(const Duration(days: 30)));
      final stop = refreshProAfterWorkouts(pro, changes: changes, inWorkout: () => inWorkout);
      changes.value++; // still training
      await pumpEventQueue();
      expect(pro.isPro, isFalse);
      inWorkout = false;
      changes.value++;
      await pumpEventQueue();
      expect(pro.isPro, isTrue);
      stop();
    });
  });

  test('every launch is counted once, for the quiet first launches', () async {
    final pro = make();
    await pro.start();
    await pro.start();
    expect(pro.upsell.launches, 1);
  });

  test('store messages wait until no workout is on screen', () async {
    final pro = make();
    await pro.start();
    await pro.showStoreMessages(place: UpsellPlace.activeSession);
    await pro.showStoreMessages(place: UpsellPlace.home, inWorkout: true);
    expect(store.storeMessagesShown, 0);
    await pro.showStoreMessages(place: UpsellPlace.settings);
    expect(store.storeMessagesShown, 1);
  });

  test('the test store remembers purchases across launches', () async {
    final s1 = FakeBilling(countryCode: 'US', clock: () => now, prefs: prefs);
    await s1.configure();
    s1.grantLifetime();
    final s2 = FakeBilling(countryCode: 'US', clock: () => now, prefs: prefs);
    await s2.configure();
    expect((await s2.refresh()).source, ProSource.lifetime);
  });
}
