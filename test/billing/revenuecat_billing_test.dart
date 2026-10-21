import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:purchases_flutter/purchases_flutter.dart';
import 'package:workout_tracker/config/pricing.dart';
import 'package:workout_tracker/services/billing/billing.dart';
import 'package:workout_tracker/services/billing/entitlements.dart';
import 'package:workout_tracker/services/billing/revenuecat_billing.dart';

CustomerInfo info({
  EntitlementInfo? pro,
  String requestDate = '2026-10-06T12:00:00Z',
  String customer = r'$RCAnonymousID:abc',
  String? managementURL,
  Map<String, SubscriptionInfo> subscriptions = const {},
}) => CustomerInfo(
  EntitlementInfos({'pro': ?pro}, {if (pro != null && pro.isActive) 'pro': pro}),
  const {},
  const [],
  const [],
  const [],
  '2026-01-01T00:00:00Z',
  customer,
  const {},
  requestDate,
  managementURL: managementURL,
  subscriptionsByProductIdentifier: subscriptions,
);

EntitlementInfo entitlement({
  bool active = true,
  bool willRenew = true,
  String? expires,
  String product = 'pro:yearly',
  String? basePlan = 'yearly',
  String? billingIssue,
  PeriodType period = PeriodType.normal,
  Store store = Store.unknownStore,
}) => EntitlementInfo(
  'pro',
  active,
  willRenew,
  '2026-10-01T00:00:00Z',
  '2026-10-01T00:00:00Z',
  product,
  false,
  expirationDate: expires,
  billingIssueDetectedAt: billingIssue,
  productPlanIdentifier: basePlan,
  periodType: period,
  store: store,
);

Package package(
  String id,
  PackageType type,
  String price, {
  String? perMonth,
  IntroductoryPrice? intro,
  SubscriptionOption? option,
}) => Package(
  id,
  type,
  StoreProduct(
    'product-$id',
    'Pro',
    'Pro',
    1,
    price,
    'EGP',
    pricePerMonthString: perMonth,
    introductoryPrice: intro,
    defaultOption: option,
  ),
  const PresentedOfferingContext('default', null, null),
);

/// A Play base plan's default option, with a free phase of [freeDays].
SubscriptionOption playOption({int? freeDays}) {
  const yearly = Period(PeriodUnit.year, 1, 'P1Y');
  const full = PricingPhase(yearly, RecurrenceMode.infiniteRecurring, null, Price(r'$19.99', 19990000, 'USD'), null);
  final free = freeDays == null
      ? null
      : PricingPhase(
          Period(PeriodUnit.day, freeDays, 'P${freeDays}D'),
          RecurrenceMode.finiteRecurring,
          1,
          const Price('Free', 0, 'USD'),
          OfferPaymentMode.freeTrial,
        );
  return SubscriptionOption(
    freeDays == null ? 'yearly' : 'yearly:trial',
    'pro:yearly',
    'pro',
    [?free, full],
    const [],
    freeDays == null,
    yearly,
    false,
    full,
    free,
    null,
    null,
    null,
  );
}

/// The App Store's free introductory offer: one week.
const freeWeek = IntroductoryPrice(0, r'$0.00', 'P1W', 1, PeriodUnit.week, 1);

class FakeClient implements RevenueCatClient {
  PurchasesConfiguration? configured;
  CustomerInfo current = info();
  Offerings offerings = const Offerings({});
  Object? nextError;
  bool anonymous = true;
  String appUser = r'$RCAnonymousID:abc';
  Map<String, IntroEligibilityStatus> eligibility = {};
  final calls = <String>[];
  final listeners = <CustomerInfoUpdateListener>[];

  T _maybeThrow<T>(String call, T value) {
    calls.add(call);
    final e = nextError;
    if (e != null) {
      nextError = null;
      throw e;
    }
    return value;
  }

  @override
  Future<void> configure(PurchasesConfiguration c) async {
    _maybeThrow('configure', null);
    configured = c;
  }

  @override
  Future<CustomerInfo> getCustomerInfo() async => _maybeThrow('getCustomerInfo', current);

  @override
  Future<Offerings> getOfferings() async => _maybeThrow('getOfferings', offerings);

  /// What [offeringForPlacement] answers, by placement id.
  final placed = <String, Offering>{};
  final attributes = <String, String>{};

  @override
  Future<Offering?> offeringForPlacement(String id) async => placed[id];

  @override
  Future<void> setAttributes(Map<String, String> a) async => attributes.addAll(a);

  @override
  Future<PurchaseResult> purchase(Package p, {StoreProductChangeInfo? replacing}) async => _maybeThrow(
    'purchase ${p.identifier}${replacing == null ? '' : ' replacing ${replacing.oldProductIdentifier}'}',
    PurchaseResult(current, const StoreTransaction('t1', 'pro', '2026-10-06T12:00:00Z')),
  );

  @override
  Future<CustomerInfo> restorePurchases() async => _maybeThrow('restore', current);

  @override
  Future<LogInResult> logIn(String appUserId) async {
    anonymous = false;
    appUser = appUserId;
    return _maybeThrow('logIn $appUserId', LogInResult(created: false, customerInfo: current));
  }

  @override
  Future<CustomerInfo> logOut() async {
    anonymous = true;
    appUser = r'$RCAnonymousID:def';
    return _maybeThrow('logOut', current);
  }

  @override
  Future<bool> get isAnonymous async => anonymous;

  @override
  Future<String> get appUserId async => appUser;

  @override
  Future<void> showInAppMessages() async => _maybeThrow('showInAppMessages', null);

  @override
  Future<Map<String, IntroEligibility>> trialEligibility(List<String> productIds) async =>
      _maybeThrow('trialEligibility ${productIds.join(',')}', {
        for (final id in productIds)
          if (eligibility[id] case final status?)
            id: IntroEligibility.fromJson({'status': status.index, 'description': ''}),
      });

  @override
  void addCustomerInfoListener(CustomerInfoUpdateListener l) => listeners.add(l);

  @override
  void removeCustomerInfoListener(CustomerInfoUpdateListener l) => listeners.remove(l);
}

PlatformException rcError(PurchasesErrorCode code) =>
    PlatformException(code: '${code.index}', message: code.name);

void main() {
  // The device crash of 21 Oct: purchases_flutter 10.14 sends `types: null`
  // when none are named, iOS reads it as NSNull, not nil, and builds an
  // NSSet from it, which aborts the app (opening Pro, or Home). The client
  // always names the types, so the plugin never takes that path.
  test('store messages always name their types, never null (the iOS crash)', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    const channel = MethodChannel('purchases_flutter');
    final calls = <MethodCall>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return null;
    });
    addTearDown(() =>
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, null));
    await const RevenueCatClient().showInAppMessages();
    final call = calls.singleWhere((c) => c.method == 'showInAppMessages');
    final types = (call.arguments as Map)['types'];
    expect(types, isA<List<dynamic>>());
    expect(types, containsAll([
      InAppMessageType.billingIssue.index,
      InAppMessageType.priceIncreaseConsent.index,
      InAppMessageType.generic.index,
    ]));
  });

  late FakeClient client;
  late RevenueCatBilling billing;
  final now = DateTime.utc(2026, 10, 6, 12, 5);

  setUp(() {
    client = FakeClient();
    billing = RevenueCatBilling(apiKey: 'goog_test', client: client, clock: () => now);
  });

  tearDown(() => billing.dispose());

  test('configures for privacy and no surprise store messages', () async {
    await billing.configure(appUserId: 'uid-1');
    final c = client.configured!;
    expect(c.apiKey, 'goog_test');
    expect(c.appUserID, 'uid-1');
    expect(c.pendingTransactionsForPrepaidPlansEnabled, isTrue);
    expect(c.shouldShowInAppMessagesAutomatically, isFalse);
    expect(c.automaticDeviceIdentifierCollectionEnabled, isFalse);
    expect(billing.isTestStore, isFalse);
    // Configuring twice adds one listener.
    await billing.configure();
    expect(client.listeners, hasLength(1));
  });

  group('CustomerInfo → StoreEntitlement', () {
    test('a non-expiring entitlement is lifetime', () {
      final e = RevenueCatBilling.entitlementFrom(
        info(pro: entitlement(expires: null, product: 'pro_lifetime', basePlan: null)),
        now: now,
      );
      expect(e.source, ProSource.lifetime);
      expect(e.plan, ProPlan.lifetime);
      expect(e.verifiedAt, DateTime.utc(2026, 10, 6, 12));
      expect(e.customerId, r'$RCAnonymousID:abc');
    });

    test('a subscription keeps expiry, renewal and billing problems', () {
      final e = RevenueCatBilling.entitlementFrom(
        info(
          pro: entitlement(expires: '2027-10-01T00:00:00Z', billingIssue: '2027-09-30T00:00:00Z'),
          managementURL: 'https://play.google.com/store/account/subscriptions',
        ),
        now: now,
      );
      expect(e.source, ProSource.subscription);
      expect(e.expiresAt, DateTime.utc(2027, 10, 1));
      expect(e.willRenew, isTrue);
      expect(e.billingIssue, isTrue);
      expect(e.plan, ProPlan.yearly);
      expect(e.managementUrl, 'https://play.google.com/store/account/subscriptions');
    });

    test('the store that bills it, of the two the app sells in', () {
      StoreEntitlement from(Store store) => RevenueCatBilling.entitlementFrom(
            info(pro: entitlement(expires: '2027-10-01T00:00:00Z', store: store)),
            now: now,
          );
      expect(from(Store.appStore).boughtIn, BillingStore.appStore);
      expect(from(Store.playStore).boughtIn, BillingStore.playStore);
      expect(from(Store.promotional).boughtIn, isNull, reason: "the phone's store is named then");
    });

    // The stores cancel nothing when lifetime is bought (money.md §1.4),
    // and the entitlement names one product: the subscriptions say the rest.
    test('lifetime over a subscription the store still bills keeps it beside, trial and all', () {
      SubscriptionInfo sub({
        bool active = true,
        bool renews = true,
        PeriodType period = PeriodType.trial,
        String? billingIssue,
      }) => SubscriptionInfo(
        'pro:yearly',
        '2026-10-04T12:00:00Z',
        false,
        active,
        renews,
        expiresDate: '2026-10-11T12:00:00Z',
        store: Store.playStore,
        periodType: period,
        billingIssuesDetectedAt: billingIssue,
      );
      StoreEntitlement from(SubscriptionInfo s, {String? expires}) => RevenueCatBilling.entitlementFrom(
            info(
              pro: entitlement(expires: expires, product: 'pro_lifetime', basePlan: null, store: Store.appStore),
              subscriptions: {'pro:yearly': s},
            ),
            now: now,
          );

      final e = from(sub());
      expect(e.source, ProSource.lifetime);
      expect(e.renewingBeside, (endsAt: DateTime.utc(2026, 10, 11, 12), trial: true, boughtIn: BillingStore.playStore));
      expect(e.stillBilling, isTrue);
      expect(e.trialChargesAt, DateTime.utc(2026, 10, 11, 12));
      expect(e.billedBy, BillingStore.playStore, reason: 'the subscription is what still bills');

      final paid = from(sub(period: PeriodType.normal));
      expect((paid.stillBilling, paid.trialChargesAt), (true, null));
      expect(from(sub(renews: false, billingIssue: '2026-10-05T00:00:00Z')).stillBilling, isTrue, reason: 'retried');
      expect(from(sub(renews: false)).renewingBeside, isNull, reason: 'cancelled in the store');
      expect(from(sub(active: false)).renewingBeside, isNull, reason: 'over');
      expect(from(sub(period: PeriodType.prepaid)).renewingBeside, isNull, reason: 'prepaid never renews');
      expect(from(sub(), expires: '2027-10-01T00:00:00Z').renewingBeside, isNull, reason: 'the subscription itself');
    });

    test('prepaid never counts as renewing', () {
      final e = RevenueCatBilling.entitlementFrom(
        info(
          pro: entitlement(
            expires: '2027-10-01T00:00:00Z',
            basePlan: 'yearly-prepaid',
            period: PeriodType.prepaid,
          ),
        ),
        now: now,
      );
      expect(e.willRenew, isFalse);
      expect(e.plan, ProPlan.yearlyPrepaid);
    });

    test("the store's free trial is marked, ending when the first payment is due", () {
      final e = RevenueCatBilling.entitlementFrom(
        info(pro: entitlement(expires: '2026-10-13T12:00:00Z', period: PeriodType.trial)),
        now: now,
      );
      expect(e.trial, isTrue);
      expect(e.willRenew, isTrue);
      expect(e.expiresAt, DateTime.utc(2026, 10, 13, 12));
      expect(
        RevenueCatBilling.entitlementFrom(info(pro: entitlement(expires: '2027-10-01T00:00:00Z')), now: now).trial,
        isFalse,
      );
    });

    test('no active entitlement is "none", stamped with the request date', () {
      final e = RevenueCatBilling.entitlementFrom(
        info(pro: entitlement(active: false, expires: '2026-09-01T00:00:00Z')),
        now: now,
      );
      expect(e.source, ProSource.none);
      expect(e.verifiedAt, DateTime.utc(2026, 10, 6, 12));
    });

    test('a bad request date falls back to now', () {
      final e = RevenueCatBilling.entitlementFrom(info(requestDate: 'garbage'), now: now);
      expect(e.verifiedAt, now);
    });
  });

  test('offerings map packages to plans and keep the store price strings', () async {
    client.offerings = Offerings(
      const {},
      current: Offering('prepaid_markets', '', const {}, [
        package(r'$rc_annual', PackageType.annual, 'EGP 299.99', perMonth: 'EGP 25.00'),
        package(r'$rc_monthly', PackageType.monthly, 'EGP 39.99', perMonth: 'EGP 39.99'),
        package(r'$rc_lifetime', PackageType.lifetime, 'E£2,999.99'),
        package('yearly_prepaid', PackageType.custom, 'EGP 299.99'),
        package('mystery', PackageType.weekly, 'EGP 9.99'),
      ]),
    );
    final offers = await billing.offerings();
    expect(offers.map((o) => o.plan), [
      ProPlan.yearly,
      ProPlan.monthly,
      ProPlan.lifetime,
      ProPlan.yearlyPrepaid,
    ]);
    expect(offers[2].priceString, 'E£2,999.99');
    expect(offers[0].pricePerMonthString, 'EGP 25.00');
    expect(offers[1].pricePerMonthString, isNull);
    // The number and currency behind the string, for Yearly's saving.
    expect((offers[0].price, offers[0].currencyCode), (1, 'EGP'));
  });

  // The owner's 7-day trial on the yearly plan (17 Oct): shown only when
  // the store will honour it.
  group('free trials', () {
    Offerings plans(Package yearly, Package monthly) => Offerings(
      const {},
      current: Offering('default', '', const {}, [
        yearly,
        monthly,
        package(r'$rc_lifetime', PackageType.lifetime, r'$49.99'),
      ]),
    );

    test("Play: the default option's free phase, which Play offers only to the eligible", () async {
      final monthly = package(r'$rc_monthly', PackageType.monthly, r'$2.99', option: playOption());
      client.offerings = plans(
        package(r'$rc_annual', PackageType.annual, r'$19.99', option: playOption(freeDays: 7)),
        monthly,
      );
      var offers = await billing.offerings();
      expect(offers.map((o) => o.freeTrialDays), [7, null, null]);
      expect(client.calls, isNot(contains(startsWith('trialEligibility'))), reason: 'Play needs no check');

      client.offerings = plans(package(r'$rc_annual', PackageType.annual, r'$19.99', option: playOption()), monthly);
      offers = await billing.offerings();
      expect(offers.first.freeTrialDays, isNull, reason: 'a past subscriber gets the base plan');
    });

    test("App Store: the free introductory offer, only once the store says it's this customer's", () async {
      client.offerings = plans(
        package(r'$rc_annual', PackageType.annual, r'$19.99', intro: freeWeek),
        package(r'$rc_monthly', PackageType.monthly, r'$2.99', intro: freeWeek),
      );
      client.eligibility = {
        'product-\$rc_annual': IntroEligibilityStatus.introEligibilityStatusEligible,
        'product-\$rc_monthly': IntroEligibilityStatus.introEligibilityStatusIneligible,
      };
      var offers = await billing.offerings();
      expect(offers.map((o) => o.freeTrialDays), [7, null, null]);

      client.eligibility = {'product-\$rc_annual': IntroEligibilityStatus.introEligibilityStatusUnknown};
      expect((await billing.offerings()).first.freeTrialDays, isNull, reason: 'unsure means no');

      // The check failing costs the trial line, not the plans.
      final failing = _FailingEligibility(client);
      final b2 = RevenueCatBilling(apiKey: 'appl_test', client: failing, clock: () => now);
      addTearDown(b2.dispose);
      expect((await b2.offerings()).first.freeTrialDays, isNull);
    });
  });

  test('no current offering is a setup problem, not a crash', () async {
    await expectLater(
      billing.offerings(),
      throwsA(isA<BillingFailure>().having((f) => f.code, 'code', BillingErrorCode.notConfigured)),
    );
  });

  group('purchases', () {
    late PlanOffer yearly;

    setUp(() async {
      client.offerings = Offerings(
        const {},
        current: Offering('default', '', const {}, [
          package(r'$rc_annual', PackageType.annual, r'$19.99'),
        ]),
      );
      yearly = (await billing.offerings()).single;
    });

    test('success returns the new entitlement', () async {
      client.current = info(pro: entitlement(expires: '2027-10-06T12:00:00Z'));
      final outcome = await billing.purchase(yearly);
      expect(outcome.status, PurchaseStatus.purchased);
      expect(outcome.entitlement!.source, ProSource.subscription);
      expect(client.calls, contains(r'purchase $rc_annual'));
    });

    test('cancel and pending are outcomes, not errors', () async {
      client.nextError = rcError(PurchasesErrorCode.purchaseCancelledError);
      expect((await billing.purchase(yearly)).status, PurchaseStatus.cancelled);
      client.nextError = rcError(PurchasesErrorCode.paymentPendingError);
      expect((await billing.purchase(yearly)).status, PurchaseStatus.pending);
    });

    test('an offer that was never loaded is refused', () async {
      const stale = PlanOffer(id: 'gone', plan: ProPlan.yearly, priceString: r'$1');
      await expectLater(billing.purchase(stale), throwsA(isA<BillingFailure>()));
    });

    // Play: monthly to yearly names the plan it replaces, or Play may say
    // "already owned" or sell a second subscription.
    test("Play: a switch between the subscription's plans names the one it replaces", () async {
      client.offerings = Offerings(
        const {},
        current: Offering('default', '', const {}, [
          package(r'$rc_monthly', PackageType.monthly, r'$2.99', option: playOption()),
          package(r'$rc_annual', PackageType.annual, r'$19.99', option: playOption()),
          package(r'$rc_lifetime', PackageType.lifetime, r'$49.99'),
        ]),
      );
      final offers = {for (final o in await billing.offerings()) o.plan: o};
      client.current = info(
        pro: entitlement(
          expires: '2026-11-06T12:00:00Z',
          product: 'pro:monthly',
          basePlan: 'monthly',
          store: Store.playStore,
        ),
      );
      await billing.purchase(offers[ProPlan.yearly]!);
      expect(client.calls.last, r'purchase $rc_annual replacing pro');
      await billing.purchase(offers[ProPlan.monthly]!);
      expect(client.calls.last, r'purchase $rc_monthly', reason: 'the same plan: "already owned" restores');
      await billing.purchase(offers[ProPlan.lifetime]!);
      expect(client.calls.last, r'purchase $rc_lifetime', reason: 'lifetime replaces nothing');

      client.current = info();
      await billing.purchase(offers[ProPlan.yearly]!);
      expect(client.calls.last, r'purchase $rc_annual', reason: 'nothing to replace');
    });
  });

  test('RevenueCat errors become typed failures', () {
    BillingErrorCode map(PurchasesErrorCode c) => RevenueCatBilling.failureFrom(rcError(c)).code;
    expect(map(PurchasesErrorCode.networkError), BillingErrorCode.network);
    expect(map(PurchasesErrorCode.offlineConnectionError), BillingErrorCode.network);
    expect(map(PurchasesErrorCode.storeProblemError), BillingErrorCode.storeProblem);
    expect(map(PurchasesErrorCode.purchaseNotAllowedError), BillingErrorCode.notAllowed);
    expect(map(PurchasesErrorCode.productAlreadyPurchasedError), BillingErrorCode.alreadyOwned);
    expect(
      map(PurchasesErrorCode.productNotAvailableForPurchaseError),
      BillingErrorCode.productUnavailable,
    );
    expect(map(PurchasesErrorCode.configurationError), BillingErrorCode.notConfigured);
    expect(map(PurchasesErrorCode.unsupportedError), BillingErrorCode.storeUnavailable);
    expect(map(PurchasesErrorCode.unknownError), BillingErrorCode.unknown);
    expect(
      RevenueCatBilling.failureFrom(PlatformException(code: 'not-a-number')).code,
      BillingErrorCode.unknown,
    );
  });

  test('a refresh error is a BillingFailure, never a crash', () async {
    client.nextError = rcError(PurchasesErrorCode.networkError);
    await expectLater(
      billing.refresh(),
      throwsA(isA<BillingFailure>().having((f) => f.code, 'code', BillingErrorCode.network)),
    );
    client.nextError = MissingPluginException('no plugin');
    await expectLater(
      billing.refresh(),
      throwsA(
        isA<BillingFailure>().having((f) => f.code, 'code', BillingErrorCode.storeUnavailable),
      ),
    );
  });

  test('identify logs in, and logs out only an identified customer', () async {
    await billing.identify('uid-1');
    expect(client.calls, ['logIn uid-1']);
    await billing.identify(null);
    expect(client.calls, ['logIn uid-1', 'logOut']);
    await billing.identify(null);
    expect(client.calls.last, 'getCustomerInfo', reason: 'already anonymous');
  });

  test("the store's customer is checked against the account before money moves", () async {
    expect(await billing.isIdentifiedAs(null), isTrue, reason: 'a guest: anonymous');
    expect(await billing.isIdentifiedAs('uid-1'), isFalse, reason: r'still $RCAnonymousID');
    await billing.identify('uid-1');
    expect(await billing.isIdentifiedAs('uid-1'), isTrue);
    expect(await billing.isIdentifiedAs('uid-2'), isFalse);
    expect(await billing.isIdentifiedAs(null), isFalse);
  });

  test('pushed CustomerInfo updates reach the changes stream', () async {
    await billing.configure();
    final next = billing.changes.first;
    client.listeners.single(info(pro: entitlement(expires: null, product: 'pro_lifetime')));
    expect((await next).source, ProSource.lifetime);
  });

  test('management URL and store messages never throw', () async {
    client.current = info(managementURL: 'https://apps.apple.com/account/subscriptions');
    expect(
      await billing.managementUrl(),
      Uri.parse('https://apps.apple.com/account/subscriptions'),
    );
    client.nextError = rcError(PurchasesErrorCode.networkError);
    expect(await billing.managementUrl(), isNull);
    client.nextError = rcError(PurchasesErrorCode.unknownError);
    await billing.showStoreMessages();
  });
}

/// A client whose eligibility check fails, e.g. offline after the offerings
/// came from the SDK's cache.
class _FailingEligibility extends FakeClient {
  _FailingEligibility(FakeClient from) {
    offerings = from.offerings;
  }

  @override
  Future<Map<String, IntroEligibility>> trialEligibility(List<String> productIds) async =>
      throw PlatformException(code: '${PurchasesErrorCode.networkError.index}');
}
