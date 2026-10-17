import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:workout_tracker/config/legal_links.dart';
import 'package:workout_tracker/config/pricing.dart';
import 'package:workout_tracker/config/pro_features.dart';
import 'package:workout_tracker/screens/pro_screen.dart';
import 'package:workout_tracker/services/billing/billing.dart';
import 'package:workout_tracker/services/billing/entitlement_cache.dart';
import 'package:workout_tracker/services/billing/entitlements.dart';
import 'package:workout_tracker/services/billing/fake_billing.dart';
import 'package:workout_tracker/services/cloud/fake_auth_service.dart';
import 'package:workout_tracker/services/upsell_policy.dart';
import 'package:workout_tracker/state/account_controller.dart';
import 'package:workout_tracker/state/pro_controller.dart';
import 'package:workout_tracker/theme/app_palette.dart';
import 'package:workout_tracker/theme/app_theme.dart';
import 'package:workout_tracker/widgets/buttons.dart';
import 'package:workout_tracker/widgets/glass.dart';

import '../support/contrast.dart';
import '../support/fonts.dart';

/// A store whose price strings differ from our list prices, to prove the
/// screen shows the store's own strings.
class _Store extends FakeBilling {
  _Store({super.clock, this.real = false, super.purchasesEnabled}) : super(countryCode: 'EG');
  final bool real;

  /// The store's free trial on the yearly plan for this customer.
  int? yearlyTrialDays;

  @override
  bool get isTestStore => !real;

  @override
  Future<List<PlanOffer>> offerings() async {
    await super.offerings(); // keeps the offline and failure behaviour
    return [
      PlanOffer(
        id: r'$rc_annual',
        plan: ProPlan.yearly,
        priceString: 'E£299.99',
        pricePerMonthString: 'E£25.00',
        freeTrialDays: yearlyTrialDays,
      ),
      const PlanOffer(id: r'$rc_monthly', plan: ProPlan.monthly, priceString: 'E£39.99'),
      const PlanOffer(id: r'$rc_lifetime', plan: ProPlan.lifetime, priceString: 'E£2,999.99'),
      const PlanOffer(id: 'yearly_prepaid', plan: ProPlan.yearlyPrepaid, priceString: 'E£299.99'),
    ];
  }
}

void main() {
  late SharedPreferences prefs;
  late DateTime now;
  late _Store store;
  late List<Uri> opened;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
    now = DateTime(2026, 10, 6, 12);
    store = _Store(clock: () => now);
    opened = [];
  });

  Future<ProController> open(
    WidgetTester tester, {
    ProFeature? feature,
    Size size = const Size(390, 844),
    double textScale = 1,
    bool? featuresReady,
    AppPalette palette = AppPalettes.competition,
    AccountController? account,
    bool releaseBuild = false,
  }) async {
    tester.view.physicalSize = size * 3;
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    final pro = ProController(
      billing: store,
      cache: EntitlementCache(prefs),
      upsell: UpsellPolicy(prefs, clock: () => now),
      clock: () => now,
      featuresReady: featuresReady,
      releaseBuild: releaseBuild,
    );
    addTearDown(pro.dispose);
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider.value(value: pro),
          if (account != null) ChangeNotifierProvider.value(value: account),
        ],
        child: MaterialApp(
          theme: buildAppTheme(palette),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(textScale)),
            child: child!,
          ),
          onGenerateRoute: (settings) => MaterialPageRoute<void>(
            settings: settings,
            builder: (_) => settings.name == ProScreen.routeName
                ? ProScreen(
                    openUrl: (u) async {
                      opened.add(u);
                      return true;
                    },
                  )
                : Builder(
                    builder: (context) => Scaffold(
                      body: Center(
                        child: TextButton(
                          onPressed: () => Navigator.of(context).pushNamed(
                            ProScreen.routeName,
                            arguments: feature == null ? null : {'feature': feature.name},
                          ),
                          child: const Text('open'),
                        ),
                      ),
                    ),
                  ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    return pro;
  }

  Future<void> tapVisible(WidgetTester tester, Finder finder) async {
    await tester.ensureVisible(finder);
    await tester.pumpAndSettle();
    await tester.tap(finder);
    await tester.pumpAndSettle();
  }

  testWidgets("shows the store's own price strings, verbatim", (tester) async {
    await open(tester);
    expect(find.text('E£299.99'), findsOneWidget);
    expect(find.text('E£39.99'), findsOneWidget);
    expect(find.text('E£2,999.99'), findsOneWidget);
    expect(find.textContaining('E£25.00'), findsOneWidget);
    // Our list prices never appear when the store gave its own.
    expect(find.textContaining('EGP'), findsNothing);
    expect(find.textContaining('Test store'), findsOneWidget);
  });

  testWidgets('offline: "connect to see prices", then Try again loads them', (tester) async {
    store.online = false;
    await open(tester);
    expect(find.text('Connect to the internet to see prices.'), findsOneWidget);
    expect(find.text('E£299.99'), findsNothing);
    store.online = true;
    await tapVisible(tester, find.text('Try again'));
    expect(find.text('E£299.99'), findsOneWidget);
  });

  testWidgets('lists the free promise in full', (tester) async {
    await open(tester);
    expect(find.text(FreePromise.headline), findsOneWidget);
    for (final (area, _) in FreePromise.areas) {
      expect(find.textContaining('$area. ', findRichText: true), findsOneWidget, reason: area);
    }
    for (final pledge in FreePromise.pledges) {
      expect(find.text(pledge), findsOneWidget);
    }
  });

  testWidgets('lists the Pro features that are free for now (owner, 12 Oct)', (tester) async {
    await open(tester);
    await tester.scrollUntilVisible(find.text(EarlyAccess.intro), 200, scrollable: find.byType(Scrollable).first);
    for (final (what, detail) in EarlyAccess.areas) {
      expect(find.textContaining('$what. $detail', findRichText: true), findsOneWidget, reason: what);
    }
  });

  testWidgets('a Pro badge opens it on its feature; every feature is built (13 Oct)', (tester) async {
    await open(tester, feature: ProFeature.periodizedBlocks);
    expect(find.text('Periodized blocks is part of Pro'), findsOneWidget);
    expect(find.text("It isn't in the app yet."), findsNothing);
    expect(find.text('Coming soon', skipOffstage: false), findsNothing);
    expect(ProFeature.shipped, ProFeature.values.toSet());
  });

  testWidgets('buying lifetime ends on "Pro for life"', (tester) async {
    await open(tester);
    await tapVisible(tester, find.text('Lifetime'));
    await tapVisible(tester, find.widgetWithText(PrimaryButton, 'Buy lifetime'));
    expect(find.text('Welcome to Pro. Thank you!'), findsOneWidget);
    await tester.drag(find.byType(ListView), const Offset(0, 3000));
    await tester.pumpAndSettle();
    expect(find.text('Pro for life'), findsOneWidget);
    expect(find.text('Plans'), findsNothing, reason: 'nothing left to buy');
  });

  testWidgets('the prepaid plan sits behind a link under Yearly', (tester) async {
    await open(tester);
    expect(find.text('12 months, paid once'), findsNothing);
    await tapVisible(tester, find.text('Prefer to pay once with no auto-renew?'));
    expect(find.text('12 months, paid once'), findsOneWidget);
    expect(find.widgetWithText(PrimaryButton, 'Pay for 12 months'), findsOneWidget);
    expect(find.textContaining('It never renews by itself'), findsOneWidget);
  });

  testWidgets('a subscriber can manage and is told when it renews', (tester) async {
    await open(tester);
    await tapVisible(tester, find.widgetWithText(PrimaryButton, 'Subscribe yearly'));
    await tester.drag(find.byType(ListView), const Offset(0, 3000));
    await tester.pumpAndSettle();
    expect(find.text('Pro, yearly'), findsOneWidget);
    expect(find.textContaining('Renews on'), findsOneWidget);
    expect(find.text('Your plan'), findsOneWidget);
    await tapVisible(tester, find.text('Manage subscription'));
    expect(opened.single.host, 'play.google.com');
    expect(opened.single.queryParameters['package'], 'com.againgym.app');
  });

  testWidgets('lifetime over a subscription asks the user to cancel it', (tester) async {
    await open(tester);
    await tapVisible(tester, find.widgetWithText(PrimaryButton, 'Subscribe yearly'));
    await tester.drag(find.byType(ListView), const Offset(0, 3000));
    await tester.pumpAndSettle();
    await tapVisible(tester, find.text('Lifetime'));
    await tapVisible(tester, find.widgetWithText(PrimaryButton, 'Buy lifetime'));
    expect(find.text('Cancel your subscription'), findsOneWidget);
    await tester.tap(find.text('Manage subscription').last);
    await tester.pumpAndSettle();
    expect(opened, hasLength(1));
  });

  testWidgets('restore with nothing to restore says so', (tester) async {
    await open(tester);
    await tapVisible(tester, find.text('Restore purchases'));
    expect(find.text('No purchases found for this Google account.'), findsOneWidget);
  });

  testWidgets('Restore purchases sits right under the plans, above the free promise', (tester) async {
    await open(tester);
    double top(Finder f) => tester.getTopLeft(f).dy;
    final restore = top(find.text('Restore purchases'));
    expect(restore, greaterThan(top(find.widgetWithText(PrimaryButton, 'Subscribe yearly'))));
    expect(restore, lessThan(top(find.text(FreePromise.headline))));
  });

  // App Store guideline 3.1.2 and Play's subscriptions policy: each plan's
  // length, price and renewal terms, and the terms and privacy policy a tap
  // away from the purchase.
  testWidgets('the plans show length, price and renewal, with the terms and privacy policy under the button', (tester) async {
    await open(tester);
    expect(find.text('/ year'), findsOneWidget);
    expect(find.text('/ month'), findsOneWidget);
    expect(find.textContaining('It renews automatically until you cancel'), findsOneWidget);
    double top(Finder f) => tester.getTopLeft(f).dy;
    // Right under the buy button and its fine print, above Restore.
    final terms = top(find.text('Terms of use'));
    expect(terms, greaterThan(top(find.textContaining('It renews automatically until you cancel'))));
    expect(terms, lessThan(top(find.text('Restore purchases'))));
    expect(top(find.text('Privacy policy')), lessThan(top(find.text('Restore purchases'))));
    await tapVisible(tester, find.text('Terms of use'));
    await tapVisible(tester, find.text('Privacy policy'));
    expect(opened, [LegalLinks.terms, LegalLinks.privacyPolicy]);
    expect(LegalLinks.terms.toString(), 'https://againgym.web.app/terms');
  });

  // Masareefy lesson 2 (an Apple rejection): the billed amount is the
  // biggest number on the card, the per-month figure smaller under it.
  testWidgets("the yearly card's largest text is the billed price", (tester) async {
    await open(tester);
    final card = find.ancestor(of: find.text('Yearly'), matching: find.byType(GlassPanel)).first;
    final sizes = {
      for (final e in find.descendant(of: card, matching: find.byType(Text)).evaluate())
        if (e.findRenderObject() case final RenderParagraph p) p.text.toPlainText(): p.text.style!.fontSize!,
    };
    final largest = sizes.entries.reduce((a, b) => a.value >= b.value ? a : b);
    expect(largest.key, 'E£299.99');
    expect(sizes.values.where((v) => v >= largest.value), hasLength(1), reason: 'nothing else as large: $sizes');
    expect(sizes.keys, contains(startsWith('About E£25.00')));
  });

  // Masareefy lesson 11: after the store refuses, the button stays off with
  // its sentence instead of inviting the same failure.
  testWidgets('an account that may not buy: the button stays off, with the reason', (tester) async {
    await open(tester);
    store.nextFailure = const BillingFailure(BillingErrorCode.notAllowed);
    await tapVisible(tester, find.widgetWithText(PrimaryButton, 'Subscribe yearly'));
    expect(find.text("This Google account can't make purchases."), findsOneWidget);
    expect(tester.widget<PrimaryButton>(find.widgetWithText(PrimaryButton, 'Subscribe yearly')).onPressed, isNull);
    await tapVisible(tester, find.text('Monthly'));
    expect(tester.widget<PrimaryButton>(find.widgetWithText(PrimaryButton, 'Subscribe monthly')).onPressed, isNull);
  });

  testWidgets('a plan not for sale: off for that plan only, said under it only', (tester) async {
    await open(tester);
    store.nextFailure = const BillingFailure(BillingErrorCode.productUnavailable);
    await tapVisible(tester, find.widgetWithText(PrimaryButton, 'Subscribe yearly'));
    expect(find.text("This plan isn't available right now."), findsOneWidget);
    expect(tester.widget<PrimaryButton>(find.widgetWithText(PrimaryButton, 'Subscribe yearly')).onPressed, isNull);
    await tapVisible(tester, find.text('Monthly'));
    expect(tester.widget<PrimaryButton>(find.widgetWithText(PrimaryButton, 'Subscribe monthly')).onPressed, isNotNull);
    expect(find.text("This plan isn't available right now."), findsNothing);
  });

  // The owner's 7-day trial on the yearly plan (17 Oct), when the store
  // gives it to this customer: the price after it, and how to pay nothing.
  testWidgets("a store trial on Yearly says what it costs after, and how to cancel in time", (tester) async {
    store.yearlyTrialDays = 7;
    await open(tester);
    expect(find.text('7 days free, then E£299.99 a year. Cancel anytime.'), findsOneWidget);
    expect(find.textContaining('About E£25.00 a month'), findsNothing);
    expect(
      find.text('The first 7 days are free: cancel in Google Play at least a day before they end and you pay '
          'nothing. After that it renews automatically until you cancel.'),
      findsOneWidget,
    );
    expect(find.text('Renews every month. Cancel anytime.'), findsOneWidget, reason: 'no trial on Monthly');
    await tapVisible(tester, find.text('Monthly'));
    expect(find.textContaining('It renews automatically until you cancel, and you can cancel anytime'), findsOneWidget);
  });

  // While in that trial, the status says so, when it ends and what it then
  // costs (owner, 17 Oct).
  testWidgets("in the store's trial: says so, when it ends and what it then costs", (tester) async {
    store.grantSubscription(endsAt: now.add(const Duration(days: 7)), trial: true);
    final pro = await open(tester);
    await pro.refresh();
    await tester.pumpAndSettle();
    expect(find.text('Pro, yearly'), findsOneWidget);
    expect(
      find.text('Free trial until Oct 13, 2026. Then E£299.99 a year, unless you cancel in Google Play at least '
          'a day before.'),
      findsOneWidget,
    );
    expect(find.text('A reminder comes 2 days before, if notifications are on for aGAIN.'), findsOneWidget);
    expect(find.text('Manage subscription'), findsOneWidget);

    store.cancelRenewal();
    now = now.add(const Duration(minutes: 1));
    await pro.refresh();
    await tester.pumpAndSettle();
    expect(find.text('Free trial until Oct 13, 2026. You cancelled it, so nothing will be charged.'), findsOneWidget);
    expect(find.textContaining('A reminder comes'), findsNothing);
  });

  testWidgets('in a trial, offline: the price after it is never a remembered one', (tester) async {
    await EntitlementCache(prefs).write(Entitlements(
      store: StoreEntitlement(
        source: ProSource.subscription,
        verifiedAt: now,
        expiresAt: now.add(const Duration(days: 5)),
        willRenew: true,
        trial: true,
        plan: ProPlan.yearly,
      ),
    ));
    store.online = false;
    await open(tester);
    expect(
      find.text("Free trial until Oct 11, 2026. Then the plan's price, unless you cancel in Google Play at least "
          'a day before.'),
      findsOneWidget,
    );
  });

  testWidgets('a declined renewal: Pro stays, with the payment problem and Manage subscription; account hold ends it',
      (tester) async {
    // RevenueCat: active until the grace period's end, no "will renew".
    store.grantSubscription(endsAt: now.add(const Duration(days: 16)));
    store.billingIssue = true;
    final pro = await open(tester);
    await pro.refresh();
    await tester.pumpAndSettle();
    expect(find.text('Pro stays on until Oct 22, 2026 while Google Play tries the payment again.'), findsOneWidget);
    expect(find.textContaining("It won't renew"), findsNothing);
    expect(find.text('Payment problem: update your payment method in Google Play. You keep Pro meanwhile.'), findsOneWidget);
    await tapVisible(tester, find.text('Manage subscription'));
    expect(opened.single.host, 'play.google.com');

    store.accountHold();
    now = now.add(const Duration(days: 1));
    await pro.refresh();
    await tester.pumpAndSettle();
    expect(pro.isPro, isFalse);
    expect(find.textContaining('Payment problem'), findsNothing);
    expect(find.text('Optional extras'), findsOneWidget, reason: 'free again, as after an expiry');
  });

  Future<AccountController> guest(WidgetTester tester) async {
    final auth = FakeAuthService();
    addTearDown(auth.dispose);
    final account = AccountController(
      auth: auth,
      cloudReady: () async => true,
      eraser: FakeCloudDataEraser(),
      prefs: prefs,
    );
    addTearDown(account.dispose);
    await account.start();
    await tester.pump();
    expect(account.status, AccountStatus.signedOut);
    return account;
  }

  testWidgets('signed out, a subscriber is pointed to signing in, not to a restore', (tester) async {
    await open(tester, account: await guest(tester));
    expect(find.text('Subscribed while signed in? Sign in to get Pro back.'), findsOneWidget);
  });

  // A guest's restore can move Pro off an account (Masareefy lesson 16).
  testWidgets('a guest restore asks first', (tester) async {
    await open(tester, account: await guest(tester));
    await tapVisible(tester, find.text('Restore purchases'));
    expect(find.text('Restore as a guest?'), findsOneWidget);
    expect(find.textContaining('sign in instead'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(find.text('No purchases found for this Google account.'), findsNothing, reason: 'nothing restored');

    await tapVisible(tester, find.text('Restore purchases'));
    await tester.tap(find.text('Restore here'));
    await tester.pumpAndSettle();
    expect(find.text('No purchases found for this Google account.'), findsOneWidget);
  });

  // Apple 2.1(b): App Review's sandbox account already owned it, and the
  // red error got Masareefy rejected.
  testWidgets('"already owned" on Subscribe restores and says so, with no red error', (tester) async {
    final pro = await open(tester);
    store
      ..grantSubscription(endsAt: now.add(const Duration(days: 300)))
      ..nextFailure = const BillingFailure(BillingErrorCode.alreadyOwned);
    await tapVisible(tester, find.widgetWithText(PrimaryButton, 'Subscribe yearly'));
    expect(find.text('Purchases restored.'), findsOneWidget);
    expect(pro.error, isNull);
    expect(find.textContaining('already'), findsNothing);
  });

  testWidgets("a lifetime owner finds it at the end; offline, its failure shows by it", (tester) async {
    store.grantLifetime();
    final pro = await open(tester);
    await pro.refresh();
    await tester.pumpAndSettle();
    expect(pro.source, ProSource.lifetime);
    store.online = false;
    expect(tester.getTopLeft(find.text('Restore purchases')).dy,
        greaterThan(tester.getTopLeft(find.text('The free promise on its own page')).dy));
    await tapVisible(tester, find.text('Restore purchases'));
    expect(find.text('Connect to the internet to see prices and buy.'), findsOneWidget,
        reason: 'no plans here to show it under');
  });

  testWidgets('a cancelled purchase shows nothing; a failure shows one line', (tester) async {
    await open(tester);
    store.nextPurchaseStatus = PurchaseStatus.cancelled;
    await tapVisible(tester, find.widgetWithText(PrimaryButton, 'Subscribe yearly'));
    expect(find.byType(SnackBar), findsNothing);
    store.nextFailure = const BillingFailure(BillingErrorCode.storeProblem);
    await tapVisible(tester, find.widgetWithText(PrimaryButton, 'Subscribe yearly'));
    expect(find.text('Google Play had a problem. Try again in a moment.'), findsOneWidget);
  });

  // The store trial replaced the 14-day no-card preview (owner, 17 Oct).
  testWidgets('no preview: no "Try Pro free" button and no preview lines', (tester) async {
    await open(tester);
    for (final gone in ['Try Pro free', 'No card, nothing to cancel', 'preview']) {
      expect(find.textContaining(gone, skipOffstage: false), findsNothing, reason: gone);
    }
  });

  testWidgets('a real store with nothing shipped sells nothing and says why', (tester) async {
    store = _Store(clock: () => now, real: true);
    await open(tester, featuresReady: false);
    expect(find.textContaining("Pro isn't on sale yet"), findsOneWidget);
    final buy = tester.widget<PrimaryButton>(
      find.widgetWithText(PrimaryButton, 'Subscribe yearly'),
    );
    expect(buy.onPressed, isNull);
  });

  testWidgets('a release build without a store key: no test-store note', (tester) async {
    store = _Store(clock: () => now, purchasesEnabled: false);
    await open(tester, featuresReady: false);
    expect(find.textContaining('Test store'), findsNothing);
    expect(find.textContaining("Pro isn't on sale yet"), findsOneWidget);
  });

  // Masareefy lesson 14: a release build missing its store setup must not
  // look like a build that means to sell nothing.
  testWidgets('a release build without FOUNDERS_OPENS says so and sells nothing', (tester) async {
    store = _Store(clock: () => now, real: true);
    await open(tester, releaseBuild: true);
    expect(find.text("This build can't sell Pro: it was built without FOUNDERS_OPENS."), findsOneWidget);
    expect(find.textContaining("Pro isn't on sale yet"), findsNothing);
    expect(tester.widget<PrimaryButton>(find.widgetWithText(PrimaryButton, 'Subscribe yearly')).onPressed, isNull);
  });

  testWidgets('fits a 320 dp phone at text scale 1.3', (tester) async {
    await open(tester, size: const Size(320, 568), textScale: 1.3);
    await tester.drag(find.byType(ListView), const Offset(0, -6000));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await tapVisible(tester, find.widgetWithText(PrimaryButton, 'Subscribe yearly'));
    await tester.drag(find.byType(ListView), const Offset(0, 6000));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('tap targets and labels meet the accessibility guidelines', (tester) async {
    final handle = tester.ensureSemantics();
    await open(tester);
    await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
    await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
    await expectLater(tester, meetsGuideline(textContrastGuideline));
    handle.dispose();
  });

  group('text contrast (4.5:1) in every palette', () {
    // P2's Chalk too: the plate yellow is 1.6:1 there.
    for (final palette in [...AppPalettes.all, ...AppPalettes.chalk]) {
      testWidgets('${palette.name} (${palette.brightness.name}): an error, a payment problem '
          'and "Your plan"', (tester) async {
        final handle = tester.ensureSemantics();
        await open(tester, palette: palette);
        // The chosen plan is marked by its edge and radio alone: 3:1, as
        // for any control's state, on the strong glass it sits on.
        final radio = find.byIcon(Icons.radio_button_checked_rounded);
        final mark = tester.widget<Icon>(radio).color!;
        final edge = tester
            .widget<GlassPanel>(find.ancestor(of: radio, matching: find.byType(GlassPanel)).first)
            .borderColor!;
        for (final c in [mark, edge]) {
          expect(contrast(c, surfaces(palette)['strong']!), greaterThanOrEqualTo(3.0),
              reason: 'the chosen plan in ${palette.name}');
        }
        store.nextFailure = const BillingFailure(BillingErrorCode.storeProblem);
        await tapVisible(tester, find.widgetWithText(PrimaryButton, 'Subscribe yearly'));
        final error = find.text('Google Play had a problem. Try again in a moment.');
        await tester.ensureVisible(error);
        await tester.pumpAndSettle();
        expectReadableText(tester, error, palette);
        await expectLater(tester, meetsGuideline(textContrastGuideline), reason: 'the error');

        await tapVisible(tester, find.widgetWithText(PrimaryButton, 'Subscribe yearly'));
        store
          ..billingIssue = true
          ..pushChange();
        await tester.pumpAndSettle();
        for (final text in [find.textContaining('Payment problem'), find.text('Your plan')]) {
          await tester.ensureVisible(text);
          await tester.pumpAndSettle();
          expectReadableText(tester, text, palette);
          await expectLater(tester, meetsGuideline(textContrastGuideline), reason: '$text');
        }
        handle.dispose();
      });
    }
  });

  group('with the real fonts', () {
    setUpAll(loadAppFonts);

    testWidgets('plan cards at 200% text on a 360 dp phone: each name on one line, the price under it',
        (tester) async {
      await open(tester, size: const Size(360, 640), textScale: 2.0);
      for (final name in ['Yearly', 'Monthly', 'Lifetime']) {
        await tester.ensureVisible(find.text(name));
        await tester.pumpAndSettle();
        // 14 px at 200%: one line is under two of them.
        expect(tester.getSize(find.text(name)).height, lessThan(2 * 28), reason: name);
      }
      final lifetime = find.ancestor(of: find.text('Lifetime'), matching: find.byType(GlassPanel)).first;
      expect(tester.getSize(lifetime).height, lessThan(260));
      expect(tester.getTopLeft(find.text('E£2,999.99')).dy, greaterThan(tester.getTopLeft(find.text('Lifetime')).dy),
          reason: 'under the name, not beside it');
      expect(tester.takeException(), isNull);
    }, variant: const TargetPlatformVariant({TargetPlatform.android, TargetPlatform.iOS}));
  });
}
