import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:intl/intl.dart';
import 'package:workout_tracker/config/legal_links.dart';
import 'package:workout_tracker/config/pricing.dart';
import 'package:workout_tracker/config/pro_features.dart';
import 'package:workout_tracker/models/exercise.dart';
import 'package:workout_tracker/models/set_entry.dart';
import 'package:workout_tracker/models/workout_session.dart';
import 'package:workout_tracker/screens/free_promise_screen.dart';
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
import 'package:workout_tracker/widgets/pro_pitch.dart';

import '../support/contrast.dart';
import '../support/fonts.dart';
import '../support/harness.dart';

/// A store whose price strings differ from our list prices, to prove the
/// screen shows the store's own strings.
class _Store extends FakeBilling {
  _Store({super.clock, this.real = false, super.purchasesEnabled}) : super(countryCode: 'EG');
  final bool real;

  @override
  bool get isTestStore => !real;

  @override
  Future<List<PlanOffer>> offerings({String? placement}) async {
    await super.offerings(placement: placement); // keeps the offline and failure behaviour
    return [
      PlanOffer(
        id: r'$rc_annual',
        plan: ProPlan.yearly,
        priceString: 'E£299.99',
        pricePerMonthString: 'E£25.00',
        freeTrialDays: yearlyTrialDays,
        price: 299.99,
        currencyCode: 'EGP',
      ),
      const PlanOffer(id: r'$rc_monthly', plan: ProPlan.monthly, priceString: 'E£39.99', price: 39.99, currencyCode: 'EGP'),
      const PlanOffer(
          id: r'$rc_lifetime', plan: ProPlan.lifetime, priceString: 'E£2,999.99', price: 2999.99, currencyCode: 'EGP'),
      const PlanOffer(
          id: 'yearly_prepaid', plan: ProPlan.yearlyPrepaid, priceString: 'E£299.99', price: 299.99, currencyCode: 'EGP'),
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

  /// Monthly: beside the others on a phone (owner, 20 Oct), behind "More
  /// plans" when the plans stack (large text, owner 18 Oct).
  Future<void> morePlans(WidgetTester tester) async {
    if (find.text('More plans').evaluate().isNotEmpty) await tapVisible(tester, find.text('More plans'));
  }

  testWidgets("shows the store's own price strings, verbatim", (tester) async {
    await open(tester);
    expect(find.text('E£299.99'), findsOneWidget);
    expect(find.text('E£39.99'), findsOneWidget, reason: 'Monthly beside Yearly, as Hevy shows it');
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

  // Masareefy: the free-plan recap after the plans argued against buying
  // right after the ask. Under them, how to cancel and the promise a tap
  // away; that nothing logged is locked when Pro ends is the small print at
  // the foot (owner, 18 Oct).
  testWidgets('under the plans: how to cancel and the free promise a tap away; the pledge in small print last',
      (tester) async {
    await open(tester);
    expect(find.text(FreePromise.headline, skipOffstage: false), findsNothing);
    final cancel = find.text('Cancel a subscription anytime in Google Play.');
    await tester.ensureVisible(cancel);
    await tester.pumpAndSettle();
    expect(cancel, findsOneWidget);
    expect(FreePromise.pledges, contains(FreePromise.whenProEnds));
    double top(Finder f) => tester.getTopLeft(f).dy;
    expect(top(cancel), greaterThan(top(find.text('Restore purchases'))));
    final pledge = find.text(FreePromise.whenProEnds);
    await tester.drag(find.byType(ListView), const Offset(0, -6000));
    await tester.pumpAndSettle();
    expect(top(pledge), greaterThan(top(find.text('What stays free, for good'))), reason: 'the last thing');
    expect(tester.widget<Text>(pledge).style!.fontSize, 12, reason: 'small print');
    expect(FreePromise.whenProEnds, contains('nothing you logged is deleted or locked'));
    await tapVisible(tester, find.text('What stays free, for good'));
    expect(find.byType(FreePromiseScreen), findsOneWidget);
    for (final (area, _) in FreePromise.areas) {
      expect(find.textContaining('$area. ', findRichText: true, skipOffstage: false), findsOneWidget, reason: area);
    }
  });

  // Audit D2: "Free for now" only while Pro isn't on sale, which is said
  // plainly; once it is, those features are Pro like the rest.
  testWidgets('before sales: "Pro isn\'t on sale yet" and what is free for now', (tester) async {
    store = _Store(clock: () => now, real: true);
    await open(tester, featuresReady: false);
    expect(find.textContaining("Pro isn't on sale yet."), findsOneWidget);
    await tester.scrollUntilVisible(find.text(EarlyAccess.intro), 200, scrollable: find.byType(Scrollable).first);
    for (final (what, detail) in EarlyAccess.areas) {
      expect(find.textContaining('$what. $detail', findRichText: true), findsOneWidget, reason: what);
    }
    expect(find.text('Insights+ on your log', skipOffstage: false), findsNothing);
  });

  // The owner (18 Oct) tested a build that doesn't sell Pro and couldn't
  // tell Pro was working: the top line always says where Pro stands.
  group('the status line', () {
    Finder status(String text) => find.text(text);

    testWidgets('before sales: early access, free for now', (tester) async {
      store = _Store(clock: () => now, real: true);
      await open(tester, featuresReady: false);
      expect(find.byType(ProWordmark), findsOneWidget);
      expect(status('Early access · free for now'), findsOneWidget);
      expect(tester.getTopLeft(status('Early access · free for now')).dy,
          lessThan(tester.getTopLeft(find.text('Keep progressing after the easy gains')).dy),
          reason: 'under the wordmark, over the headline');
    });

    testWidgets('on sale without Pro: the wordmark alone', (tester) async {
      await open(tester);
      expect(find.byType(ProWordmark), findsOneWidget);
      expect(find.textContaining('Pro ·'), findsNothing);
      expect(find.textContaining('Early access'), findsNothing);
    });

    testWidgets('bought: active, in a trial, a payment problem, for life', (tester) async {
      store.grantSubscription(endsAt: now.add(const Duration(days: 30)));
      final pro = await open(tester);
      await pro.refresh();
      await tester.pumpAndSettle();
      expect(status('Pro · active'), findsOneWidget);

      store.billingIssue = true;
      now = now.add(const Duration(minutes: 1));
      await pro.refresh();
      await tester.pumpAndSettle();
      expect(status('Pro · payment problem'), findsOneWidget);

      store.grantLifetime();
      now = now.add(const Duration(minutes: 1));
      await pro.refresh();
      await tester.pumpAndSettle();
      expect(status('Pro · for life'), findsOneWidget);
    });

    testWidgets("in the store's trial: free trial", (tester) async {
      store.grantSubscription(endsAt: now.add(const Duration(days: 7)), trial: true);
      final pro = await open(tester);
      await pro.refresh();
      await tester.pumpAndSettle();
      expect(status('Pro · free trial'), findsOneWidget);
    });
  });

  // Outcome first (owner, 18 Oct): the headline, three rows, the plans.
  // Hevy's order (owner, 20 Oct): the wordmark, the headline, the hero,
  // the highlights one at a time, then the plans.
  testWidgets('the wordmark, headline and hero, then the highlights one at a time, then the plans', (tester) async {
    await open(tester, size: const Size(390, 1600));
    double top(Finder f) => tester.getTopLeft(f).dy;
    final headline = top(find.text('Keep progressing after the easy gains'));
    expect(top(find.byType(ProWordmark)), lessThan(headline));
    expect(top(find.byType(ProHero)), greaterThan(headline));
    final first = ProHighlights.rows.first;
    expect(top(find.text(first.$2)), greaterThan(top(find.byType(ProHero))));
    expect(top(find.text('Plans')), greaterThan(top(find.text(first.$2))));
    expect(top(find.text('Yearly')), lessThan(1600), reason: 'the plans without a long scroll');
    // A swipe brings each of the others.
    for (final (_, title, detail) in ProHighlights.rows.skip(1)) {
      await tester.drag(find.text(ProHighlights.rows.first.$2).hitTestable().evaluate().isEmpty
          ? find.byType(PageView).first
          : find.byType(PageView).first, const Offset(-300, 0));
      await tester.pumpAndSettle();
      expect(find.text(title), findsOneWidget, reason: title);
      expect(find.text(detail), findsOneWidget, reason: title);
    }
  });

  testWidgets('on sale: no "Free for now", no "isn\'t on sale"', (tester) async {
    await open(tester);
    expect(find.text(EarlyAccess.badge, skipOffstage: false), findsNothing);
    expect(find.text(EarlyAccess.intro, skipOffstage: false), findsNothing);
    expect(find.textContaining("isn't on sale", skipOffstage: false), findsNothing);
  });

  // Audit D3 and the owner (17 Oct): every Pro feature that is built has
  // its line, and nothing that isn't.
  testWidgets('every built Pro feature in one line, by what keeps lifters; no app icons, no AI coach', (tester) async {
    await open(tester);
    expect(find.text(ProBenefit.insights.detail, skipOffstage: false), findsNothing, reason: 'a tap away');
    await tapVisible(tester, find.text('See everything Pro adds'));
    final tops = <double>[];
    final list = find.ancestor(of: find.text(ProBenefit.programs.title), matching: find.byType(GlassPanel)).first;
    for (final b in ProBenefit.values) {
      final title = find.descendant(of: list, matching: find.text(b.title, skipOffstage: false));
      expect(title, findsOneWidget, reason: b.name);
      expect(find.text(b.detail, skipOffstage: false), findsOneWidget, reason: b.name);
      tops.add(tester.getTopLeft(title).dy);
    }
    expect(tops, orderedEquals([...tops]..sort()), reason: 'in ProBenefit order');
    expect(ProBenefit.values.first, ProBenefit.programs);
    for (final f in ProFeature.values) {
      expect(ProBenefit.values.where((b) => b.feature == f), hasLength(1), reason: f.name);
    }
    for (final gone in ['icon', 'AI coach', 'Also in Pro', 'later']) {
      expect(find.textContaining(gone, skipOffstage: false), findsNothing, reason: gone);
    }
  });

  testWidgets('a Pro badge opens it on its feature, with its points; every feature is built (13 Oct)', (tester) async {
    await open(tester, feature: ProFeature.periodizedBlocks);
    expect(find.text('Periodized blocks is part of Pro'), findsOneWidget);
    for (final point in ProFeature.periodizedBlocks.points) {
      expect(find.text(point, skipOffstage: false), findsOneWidget, reason: point);
    }
    expect(find.text(ProFeature.insightsPlus.points.first, skipOffstage: false), findsNothing);
    expect(find.text("It isn't in the app yet."), findsNothing);
    expect(find.text('Coming soon', skipOffstage: false), findsNothing);
    expect(ProFeature.shipped, ProFeature.values.toSet());
  });

  testWidgets('buying lifetime ends on "Pro for life"', (tester) async {
    await open(tester);
    await tapVisible(tester, find.text('Lifetime'));
    await tapVisible(tester, find.widgetWithText(PrimaryButton, 'Continue'));
    expect(store.purchases, [ProPlan.lifetime]);
    expect(find.text('Welcome to Pro. Thank you!'), findsOneWidget);
    await tester.drag(find.byType(ListView), const Offset(0, 3000));
    await tester.pumpAndSettle();
    expect(find.text('Pro for life'), findsOneWidget);
    expect(find.text('Plans'), findsNothing, reason: 'nothing left to buy');
  });

  testWidgets('the prepaid plan sits behind a link under Yearly', (tester) async {
    await open(tester);
    expect(find.text('12 months, paid up front'), findsNothing);
    await tapVisible(tester, find.text("Card doesn't work for subscriptions? Pay for a year up front"));
    expect(find.text('12 months, paid up front'), findsOneWidget);
    expect(find.textContaining('It never renews by itself'), findsOneWidget);
    await tapVisible(tester, find.widgetWithText(PrimaryButton, 'Continue'));
    expect(store.purchases, [ProPlan.yearlyPrepaid]);
  });

  testWidgets('a subscriber can manage and is told when it renews', (tester) async {
    await open(tester);
    await tapVisible(tester, find.widgetWithText(PrimaryButton, 'Continue'));
    await tester.drag(find.byType(ListView), const Offset(0, 3000));
    await tester.pumpAndSettle();
    expect(find.text('Pro, yearly'), findsOneWidget);
    expect(find.textContaining('Renews on'), findsOneWidget);
    expect(find.text('Your plan'), findsOneWidget);
    await tapVisible(tester, find.text('Manage subscription'));
    expect(opened.single.host, 'play.google.com');
    expect(opened.single.queryParameters['package'], 'com.againgym.app');
  });

  // Signed in on both phones: an iPhone's subscription is managed in the
  // App Store, whatever this phone's store is.
  testWidgets('an App Store subscription seen on an Android phone names the App Store', (tester) async {
    store
      ..boughtIn = BillingStore.appStore
      ..grantSubscription(endsAt: now.add(const Duration(days: 200)));
    final pro = await open(tester);
    await pro.refresh();
    await tester.pumpAndSettle();
    expect(find.text('Renews on Apr 24, 2027. Cancel anytime in the App Store.'), findsOneWidget);
  });

  testWidgets('lifetime over a subscription asks the user to cancel it', (tester) async {
    await open(tester);
    await tapVisible(tester, find.widgetWithText(PrimaryButton, 'Continue'));
    await tester.drag(find.byType(ListView), const Offset(0, 3000));
    await tester.pumpAndSettle();
    await tapVisible(tester, find.text('Lifetime'));
    await tapVisible(tester, find.widgetWithText(PrimaryButton, 'Continue'));
    expect(find.text('Cancel your subscription'), findsOneWidget);
    await tester.tap(find.text('Manage subscription').last);
    await tester.pumpAndSettle();
    expect(opened, hasLength(1));
  });

  // The dialog after buying shows once: the status says it too, with
  // Manage, while the store still bills the subscription (money.md §1.4).
  testWidgets('lifetime with a subscription still billed beside it: says so, with Manage', (tester) async {
    store
      ..grantSubscription(endsAt: now.add(const Duration(days: 7)), trial: true)
      ..grantLifetime();
    final pro = await open(tester);
    await pro.refresh();
    await tester.pumpAndSettle();
    expect(find.text('Pro for life'), findsOneWidget);
    expect(
      find.text("You have Pro for life now, but your subscription still renews. Cancel it in Google Play so you "
          "aren't charged again."),
      findsOneWidget,
    );
    await tapVisible(tester, find.text('Manage subscription'));
    expect(opened.single.host, 'play.google.com');

    store.cancelRenewal();
    now = now.add(const Duration(minutes: 1));
    await pro.refresh();
    await tester.pumpAndSettle();
    expect(find.textContaining('still renews'), findsNothing);
    expect(find.text('Manage subscription'), findsNothing);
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
    expect(restore, greaterThan(top(find.widgetWithText(PrimaryButton, 'Continue'))));
    expect(restore, lessThan(top(find.text('What stays free, for good'))));
  });

  // App Store guideline 3.1.2 and Play's subscriptions policy: each plan's
  // length, price and renewal terms, and the terms and privacy policy a tap
  // away from the purchase.
  testWidgets('the plans show length, price and renewal, with the terms and privacy policy under the button', (tester) async {
    await open(tester);
    await morePlans(tester);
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
    expect(sizes.keys, contains('Save 37%'));
    // The per-month figure under the cards, smaller still.
    final perMonth = tester.renderObject<RenderParagraph>(find.text('About E£25.00 a month'));
    expect(perMonth.text.style!.fontSize, lessThan(largest.value));
  });

  // The owner (17 Oct): Yearly first and highlighted, its real saving
  // against 12 × Monthly from the store's prices (299.99 against 479.88).
  // Side by side (owner, 20 Oct, from Hevy's): Monthly, Yearly in the
  // middle, Lifetime.
  testWidgets('Yearly in the middle and chosen, with its saving worked out from the store prices', (tester) async {
    await open(tester);
    double left(Finder f) => tester.getCenter(f).dx;
    expect(left(find.text('Monthly')), lessThan(left(find.text('Yearly'))));
    expect(left(find.text('Yearly')), lessThan(left(find.text('Lifetime'))));
    expect(tester.getCenter(find.text('Monthly')).dy, tester.getCenter(find.text('Lifetime')).dy);
    expect(find.text('More plans'), findsNothing);
    final yearly = find.ancestor(of: find.text('Yearly'), matching: find.byType(GlassPanel)).first;
    expect(tester.widget<GlassPanel>(yearly).strong, isTrue, reason: 'chosen to start with');
    expect(tester.widget<GlassPanel>(yearly).borderWidth, 2, reason: 'a 2 dp edge on the chosen plan');
    final lifetime = find.ancestor(of: find.text('Lifetime'), matching: find.byType(GlassPanel)).first;
    expect(tester.widget<GlassPanel>(lifetime).borderWidth, 1);
    expect(find.descendant(of: yearly, matching: find.text('Save 37%')), findsOneWidget);
    expect(find.text('Save 37%'), findsOneWidget, reason: 'on Yearly only');
  });

  test('the yearly saving: rounded down, only in one currency, never for nothing', () {
    PlanOffer offer(ProPlan plan, double? price, String currency) =>
        PlanOffer(id: plan.name, plan: plan, priceString: '$price', price: price, currencyCode: currency);
    int? saving(double? y, double? m, {String mc = 'USD'}) =>
        PlanOffer.yearlySaving(yearly: offer(ProPlan.yearly, y, 'USD'), monthly: offer(ProPlan.monthly, m, mc));
    expect(saving(19.99, 2.99), 44, reason: '1 - 19.99 / 35.88 = 44.3%');
    expect(saving(299.99, 39.99), 37);
    expect(saving(5.99, 0.79), 36);
    expect(saving(36, 3), isNull, reason: 'saves nothing');
    expect(saving(40, 3), isNull, reason: 'costs more');
    expect(saving(19.99, 2.99, mc: 'EUR'), isNull);
    expect(saving(null, 2.99), isNull);
    expect(saving(19.99, 0), isNull);
  });

  // Masareefy row 2, screen-wide: no number on the screen (the lifter's own
  // included) is bigger than the billed prices.
  testWidgets('the billed price is the biggest number on the screen', (tester) async {
    await open(tester);
    final price = (tester.renderObject(find.text('E£299.99')) as RenderParagraph).text.style!.fontSize!;
    for (final e in find.byType(RichText, skipOffstage: false).evaluate()) {
      final p = e.renderObject! as RenderParagraph;
      final text = p.text.toPlainText();
      if (!RegExp(r'\d').hasMatch(text)) continue;
      var biggest = p.text.style?.fontSize ?? 14;
      p.text.visitChildren((span) {
        final s = span.style?.fontSize;
        if (s != null && s > biggest) biggest = s;
        return true;
      });
      expect(biggest, lessThanOrEqualTo(price), reason: text);
    }
  });

  // The owner (17 Oct): one main button, its label the chosen plan's.
  testWidgets('one main button: "Start 7-day free trial" with the trial, "Continue" otherwise', (tester) async {
    store.yearlyTrialDays = 7;
    await open(tester);
    expect(find.byType(PrimaryButton), findsOneWidget);
    expect(find.widgetWithText(PrimaryButton, 'Start 7-day free trial'), findsOneWidget);
    await morePlans(tester);
    for (final plan in ['Monthly', 'Lifetime']) {
      await tapVisible(tester, find.text(plan));
      expect(find.widgetWithText(PrimaryButton, 'Continue'), findsOneWidget, reason: plan);
      expect(find.text('Start 7-day free trial'), findsNothing, reason: plan);
    }
    await tapVisible(tester, find.text('Yearly'));
    await tapVisible(tester, find.widgetWithText(PrimaryButton, 'Start 7-day free trial'));
    expect(store.purchases, [ProPlan.yearly]);
  });

  // The owner (18 Oct): the pledge right under the one button; who pays
  // for the app (20 Oct), with "Not now" between.
  testWidgets('the pledge sits right under the button, above the fine print', (tester) async {
    await open(tester);
    double top(Finder f) => tester.getTopLeft(f).dy;
    final pledge = find.text('No ads. No investors. Just Pro.');
    expect(top(pledge), greaterThan(top(find.byType(PrimaryButton))));
    expect(top(pledge), lessThan(top(find.textContaining('It renews automatically until you cancel'))));
  });

  // Masareefy lesson 11: after the store refuses, the button stays off with
  // its sentence instead of inviting the same failure.
  testWidgets('an account that may not buy: the button stays off, with the reason', (tester) async {
    await open(tester);
    store.nextFailure = const BillingFailure(BillingErrorCode.notAllowed);
    await tapVisible(tester, find.widgetWithText(PrimaryButton, 'Continue'));
    expect(find.text("This Google account can't make purchases."), findsOneWidget);
    expect(tester.widget<PrimaryButton>(find.widgetWithText(PrimaryButton, 'Continue')).onPressed, isNull);
    await morePlans(tester);
    await tapVisible(tester, find.text('Monthly'));
    expect(tester.widget<PrimaryButton>(find.widgetWithText(PrimaryButton, 'Continue')).onPressed, isNull);
  });

  testWidgets('a plan not for sale: off for that plan only, said under it only', (tester) async {
    await open(tester);
    store.nextFailure = const BillingFailure(BillingErrorCode.productUnavailable);
    await tapVisible(tester, find.widgetWithText(PrimaryButton, 'Continue'));
    expect(find.text("This plan isn't available right now."), findsOneWidget);
    expect(tester.widget<PrimaryButton>(find.widgetWithText(PrimaryButton, 'Continue')).onPressed, isNull);
    await morePlans(tester);
    await tapVisible(tester, find.text('Monthly'));
    expect(tester.widget<PrimaryButton>(find.widgetWithText(PrimaryButton, 'Continue')).onPressed, isNotNull);
    expect(find.text("This plan isn't available right now."), findsNothing);
  });

  // The owner's 7-day trial on the yearly plan (17 Oct), when the store
  // gives it to this customer: the price after it, and how to pay nothing.
  testWidgets("a store trial on Yearly says what it costs after, and how to cancel in time", (tester) async {
    store.yearlyTrialDays = 7;
    await open(tester);
    expect(find.text('7 days free, then E£299.99 a year. Cancel anytime.'), findsOneWidget);
    expect(find.text('About E£25.00 a month'), findsOneWidget, reason: 'under it, smaller');
    expect(
      find.text('The first 7 days are free: cancel in Google Play at least a day before they end and you pay '
          'nothing. After that it renews automatically until you cancel.'),
      findsOneWidget,
    );
    expect(find.widgetWithText(PrimaryButton, 'Start 7-day free trial'), findsOneWidget);
    await morePlans(tester);
    await tapVisible(tester, find.text('Monthly'));
    expect(find.text('Renews every month. Cancel anytime.'), findsOneWidget, reason: 'no trial on Monthly');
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
    expect(find.text('A reminder comes 2 days before, if notifications are on for AGAIN.'), findsOneWidget);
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
    expect(find.text('Pro, yearly'), findsNothing, reason: 'free again, as after an expiry');
    expect(find.text('Pro · payment problem'), findsNothing);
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
    await tapVisible(tester, find.widgetWithText(PrimaryButton, 'Continue'));
    expect(find.text('Purchases restored.'), findsOneWidget);
    expect(pro.error, isNull);
    expect(find.textContaining('already'), findsNothing);
  });

  // A guest's "already owned" (the store account bought Pro for an AGAIN
  // account): Restore's question first, never a silent move (money.md §2.5).
  testWidgets('"already owned" on Subscribe as a guest asks before restoring', (tester) async {
    await store.identify('uid-1');
    store.grantSubscription(endsAt: now.add(const Duration(days: 300)));
    final pro = await open(tester, account: await guest(tester));
    await pro.setUser(null);
    await tester.pumpAndSettle();
    expect(pro.isPro, isFalse);

    store.nextFailure = const BillingFailure(BillingErrorCode.alreadyOwned);
    await tapVisible(tester, find.widgetWithText(PrimaryButton, 'Continue'));
    expect(find.text('Restore as a guest?'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(pro.isPro, isFalse, reason: 'nothing moved off the account');

    store.nextFailure = const BillingFailure(BillingErrorCode.alreadyOwned);
    await tapVisible(tester, find.widgetWithText(PrimaryButton, 'Continue'));
    await tester.tap(find.text('Restore here'));
    await tester.pumpAndSettle();
    expect(find.text('Purchases restored.'), findsOneWidget);
    expect(pro.isPro, isTrue);
    expect(pro.error, isNull);
  });

  testWidgets("a lifetime owner finds it at the end; offline, its failure shows by it", (tester) async {
    store.grantLifetime();
    final pro = await open(tester);
    await pro.refresh();
    await tester.pumpAndSettle();
    expect(pro.source, ProSource.lifetime);
    store.online = false;
    expect(tester.getTopLeft(find.text('Restore purchases')).dy,
        greaterThan(tester.getTopLeft(find.text('What stays free, for good')).dy));
    await tapVisible(tester, find.text('Restore purchases'));
    expect(find.text('Connect to the internet to see prices and buy.'), findsOneWidget,
        reason: 'no plans here to show it under');
  });

  testWidgets('a cancelled purchase shows nothing; a failure shows one line', (tester) async {
    await open(tester);
    store.nextPurchaseStatus = PurchaseStatus.cancelled;
    await tapVisible(tester, find.widgetWithText(PrimaryButton, 'Continue'));
    expect(find.byType(SnackBar), findsNothing);
    store.nextFailure = const BillingFailure(BillingErrorCode.storeProblem);
    await tapVisible(tester, find.widgetWithText(PrimaryButton, 'Continue'));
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
    expect(find.textContaining('still being built'), findsNothing, reason: 'all four are built (13 Oct)');
    final buy = tester.widget<PrimaryButton>(
      find.widgetWithText(PrimaryButton, 'Continue'),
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
    expect(tester.widget<PrimaryButton>(find.widgetWithText(PrimaryButton, 'Continue')).onPressed, isNull);
  });

  testWidgets('fits a 320 dp phone at text scale 1.3', (tester) async {
    await open(tester, size: const Size(320, 568), textScale: 1.3);
    await tester.drag(find.byType(ListView), const Offset(0, -6000));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await tapVisible(tester, find.widgetWithText(PrimaryButton, 'Continue'));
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
    // P2's Chalk too: the plate yellow is 1.6:1 there. And Pro's own looks.
    for (final palette in [...AppPalettes.all, ...AppPalettes.chalk, ...AppPalettes.pro, ...AppPalettes.proChalk]) {
      testWidgets('${palette.name} (${palette.brightness.name}): an error, a payment problem '
          'and "Your plan"', (tester) async {
        final handle = tester.ensureSemantics();
        await open(tester, palette: palette);
        // The top (the hero, the Insights+ example, the first lines of
        // Pro), then the plans with their Save tag and per-month line.
        await expectLater(tester, meetsGuideline(textContrastGuideline), reason: 'the top');
        final save = find.text('Save 37%');
        await tester.ensureVisible(save);
        await tester.pumpAndSettle();
        await expectLater(tester, meetsGuideline(textContrastGuideline), reason: 'the plans');
        // The chosen plan is marked by its edge (and its filled band): 3:1,
        // as for any control's state, on the strong glass it sits on.
        final edge = tester
            .widget<GlassPanel>(find.ancestor(of: find.text('Yearly'), matching: find.byType(GlassPanel)).first)
            .borderColor!;
        for (final c in [edge]) {
          expect(contrast(c, surfaces(palette)['strong']!), greaterThanOrEqualTo(3.0),
              reason: 'the chosen plan in ${palette.name}');
        }
        store.nextFailure = const BillingFailure(BillingErrorCode.storeProblem);
        await tapVisible(tester, find.widgetWithText(PrimaryButton, 'Continue'));
        final error = find.text('Google Play had a problem. Try again in a moment.');
        await tester.ensureVisible(error);
        await tester.pumpAndSettle();
        expectReadableText(tester, error, palette);
        await expectLater(tester, meetsGuideline(textContrastGuideline), reason: 'the error');

        await tapVisible(tester, find.widgetWithText(PrimaryButton, 'Continue'));
        store
          ..billingIssue = true
          ..pushChange();
        await tester.pumpAndSettle();
        for (final text in [find.textContaining('Payment problem'), find.text('Your plan')]) {
          // Centred, so no line is cut by the screen's edge, where the
          // guideline's pixel sampling reads a panel's border as text.
          await tester.ensureVisible(text);
          await tester.pumpAndSettle();
          await Scrollable.ensureVisible(tester.element(text), alignment: 0.5);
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
      await morePlans(tester);
      for (final name in ['Yearly', 'Monthly', 'Lifetime']) {
        await tester.ensureVisible(find.text(name));
        await tester.pumpAndSettle();
        // 14 px at 200%: one line is under two of them.
        expect(tester.getSize(find.text(name)).height, lessThan(2 * 28), reason: name);
      }
      final lifetime = find.ancestor(of: find.text('Lifetime'), matching: find.byType(GlassPanel)).first;
      // The price is a 26 dp numeral, the biggest number on the screen.
      expect(tester.getSize(lifetime).height, lessThan(290));
      expect(tester.getTopLeft(find.text('E£2,999.99')).dy, greaterThan(tester.getTopLeft(find.text('Lifetime')).dy),
          reason: 'under the name, not beside it');
      expect(tester.takeException(), isNull);
    }, variant: const TargetPlatformVariant({TargetPlatform.android, TargetPlatform.iOS}));
  });

  // The owner (17 Oct): lead with what Pro does for this lifter, from their
  // own log where there is one; real numbers only, never made up.
  group('Insights+ on your log', () {
    var logged = 0;

    /// A finished workout [ago] before now with [sets] of [exerciseId]: (kg,
    /// reps, RPE, side). A left and right pair share a set number.
    Future<void> log(AppHarness app, String exerciseId, List<(double, int, double?, Side?)> sets,
        {required Duration ago}) async {
      final id = 'pro-log-${logged++}';
      final start = DateTime.now().subtract(ago);
      await app.sessions.insertSession(WorkoutSession(id: id, date: start, durationSeconds: 0));
      for (final (i, (kg, reps, rpe, side)) in sets.indexed) {
        await app.sessions.insertSet(SetEntry(
          id: '$id-$i',
          sessionId: id,
          exerciseId: exerciseId,
          actualReps: reps,
          actualWeight: kg,
          rpe: rpe,
          setNumber: side == Side.right ? i : i + 1,
          side: side,
        ));
      }
      await app.sessions.finishSession(id, 3600, start.add(const Duration(hours: 1)));
      await app.history.load();
    }

    Future<void> openPro(WidgetTester tester) async {
      tester.state<NavigatorState>(find.byType(Navigator).first).push(ProScreen.route());
      await tester.pumpAndSettle();
    }

    String day(int ago) => DateFormat.MMMd().format(DateTime.now().subtract(Duration(days: ago)));

    testWidgets("the most-trained lift's RPE-adjusted 1RM, plateau check and left/right, from the lifter's sets",
        (tester) async {
      final app = await pumpApp(tester, proOnSale: true);
      final squat = await app.library.addCustom(name: 'Back Squat', muscleGroup: MuscleGroups.legs, equipmentType: 'Barbell');
      final row = await app.library.addCustom(
          name: 'One-Arm Row', muscleGroup: MuscleGroups.back, equipmentType: 'Dumbbell', isUnilateral: true);
      // Epley on reps + reps in reserve: 123.3, 129.5, then 132 kg.
      await log(app, squat.id, [(100, 5, 8, null)], ago: const Duration(days: 20));
      await log(app, squat.id, [(105, 5, 8, null)], ago: const Duration(days: 10));
      await log(app, squat.id, [(110, 5, 9, null)], ago: const Duration(days: 2));
      await log(app, row.id, [(30, 10, null, Side.left), (24, 10, null, Side.right)], ago: const Duration(days: 1));
      await openPro(tester);
      expect(find.text('Insights+ on your log'), findsOneWidget);
      expect(find.text('Back Squat'), findsOneWidget, reason: 'three workouts against one');
      expect(find.text('132 kg'), findsOneWidget);
      expect(find.text('+8.7 kg since ${day(20)}'), findsOneWidget);
      await tester.ensureVisible(find.text('Plateau check'));
      await tester.pumpAndSettle();
      expect(find.text('Not stalled: your best, 132 kg, was on ${day(2)}.'), findsOneWidget);
      expect(find.text('Left and right: One-Arm Row'), findsOneWidget);
      expect(find.text('Your right side is 20% behind: 32 kg against 40 kg.'), findsOneWidget);
      expect(find.text('Example'), findsNothing);
    });

    testWidgets('a stalled lift says so, with its numbers', (tester) async {
      final app = await pumpApp(tester, proOnSale: true);
      final bench = await app.library.addCustom(name: 'Bench', muscleGroup: MuscleGroups.chest, equipmentType: 'Barbell');
      await log(app, bench.id, [(80, 5, 8, null)], ago: const Duration(days: 40));
      for (final ago in [30, 22, 15, 8, 1]) {
        await log(app, bench.id, [(77.5, 5, 8, null)], ago: Duration(days: ago));
      }
      await openPro(tester);
      await tester.ensureVisible(find.text('Plateau check'));
      await tester.pumpAndSettle();
      expect(find.text('No new best in 5 weeks, over 5 workouts. Best: 98.7 kg est. 1RM on ${day(40)}.'), findsOneWidget);
      expect(find.text('−3.1 kg since ${day(40)}'), findsOneWidget);
    });

    testWidgets('no log yet: an example, marked as one, with no numbers on it', (tester) async {
      final handle = tester.ensureSemantics();
      await pumpApp(tester, proOnSale: true);
      await openPro(tester);
      expect(find.text('Example'), findsOneWidget);
      expect(find.text('Insights+ on your log'), findsNothing);
      final card = find.ancestor(of: find.text('Example'), matching: find.byType(GlassPanel)).first;
      for (final e in find.descendant(of: card, matching: find.byType(Text)).evaluate()) {
        final text = (e.widget as Text).data ?? '';
        expect(text, isNot(matches(RegExp(r'\d+(\.\d+)? (kg|lb)'))), reason: text);
      }
      expect(find.bySemanticsLabel('An example chart of an estimated 1RM going up over three months'), findsOneWidget);
      handle.dispose();
    });

    testWidgets('with Pro, none: Insights+ is theirs', (tester) async {
      final app = await pumpApp(tester, proOnSale: true);
      app.billing.grantLifetime();
      await app.pro.refresh();
      await openPro(tester);
      expect(find.text('Example', skipOffstage: false), findsNothing);
      expect(find.text('Insights+ on your log', skipOffstage: false), findsNothing);
      expect(find.text('Pro for life'), findsOneWidget);
    });
  });
}
