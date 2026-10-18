// Home's one line about Pro (owner, 18 Oct: in place of a card that took
// the top of Home): what it says in each state, when it hides, and that it
// opens the Pro screen.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:workout_tracker/config/pricing.dart';
import 'package:workout_tracker/screens/pro_screen.dart';
import 'package:workout_tracker/services/billing/entitlement_cache.dart';
import 'package:workout_tracker/services/billing/entitlements.dart';
import 'package:workout_tracker/services/billing/fake_billing.dart';
import 'package:workout_tracker/services/upsell_policy.dart';
import 'package:workout_tracker/state/pro_controller.dart';
import 'package:workout_tracker/theme/app_palette.dart';
import 'package:workout_tracker/theme/app_theme.dart';
import 'package:workout_tracker/widgets/pro_gate.dart';
import 'package:workout_tracker/widgets/pro_status.dart';

import '../support/fonts.dart';

void main() {
  late SharedPreferences prefs;
  late DateTime now;

  // Real text widths, for the one-line check.
  setUpAll(loadAppFonts);

  setUp(() async {
    // Past the quiet first launches unless a test says otherwise.
    SharedPreferences.setMockInitialValues({UpsellPolicy.kLaunches: UpsellPolicy.quietLaunches + 1});
    prefs = await SharedPreferences.getInstance();
    now = DateTime(2026, 10, 6, 12);
  });

  Future<ProController> pump(
    WidgetTester tester, {
    bool onSale = true,
    StoreEntitlement? owned,
    double textScale = 1,
    AppPalette palette = AppPalettes.competition,
    Widget row = const ProHomeRow(),
    bool reducedMotion = false,
    bool settle = true,
  }) async {
    if (owned != null) await EntitlementCache(prefs).write(Entitlements(store: owned));
    final pro = ProController(
      billing: FakeBilling(countryCode: 'EG', clock: () => now, purchasesEnabled: onSale),
      cache: EntitlementCache(prefs),
      upsell: UpsellPolicy(prefs, clock: () => now),
      clock: () => now,
    );
    addTearDown(pro.dispose);
    await tester.pumpWidget(
      ChangeNotifierProvider.value(
        value: pro,
        child: MaterialApp(
          theme: buildAppTheme(palette),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: TextScaler.linear(textScale), disableAnimations: reducedMotion),
            child: child!,
          ),
          home: Scaffold(
            body: Padding(padding: const EdgeInsets.all(16), child: Column(children: [row])),
          ),
        ),
      ),
    );
    if (settle) await tester.pumpAndSettle();
    return pro;
  }

  StoreEntitlement subscription({bool trial = false, bool billingIssue = false}) => StoreEntitlement(
    source: ProSource.subscription,
    verifiedAt: now,
    expiresAt: now.add(const Duration(days: 7)),
    willRenew: true,
    trial: trial,
    billingIssue: billingIssue,
    plan: ProPlan.yearly,
  );

  testWidgets('before sales: the PRO tag, early access and a chevron; a tap opens Pro', (tester) async {
    await pump(tester, onSale: false);
    expect(find.text('Early access · free for now'), findsOneWidget);
    expect(find.descendant(of: find.byType(ProHomeRow), matching: find.byType(ProBadge)), findsOneWidget);
    expect(find.byIcon(Icons.chevron_right_rounded), findsOneWidget);
    await tester.tap(find.byType(ProHomeRow));
    await tester.pumpAndSettle();
    expect(find.byType(ProScreen), findsOneWidget);
  });

  testWidgets('on sale without Pro: a way to see what Pro adds', (tester) async {
    await pump(tester);
    expect(find.text('See what Pro adds'), findsOneWidget);
  });

  testWidgets('a fresh install: nothing, through the quiet first launches', (tester) async {
    await prefs.setInt(UpsellPolicy.kLaunches, 1);
    await pump(tester);
    expect(find.byType(ProBadge), findsNothing);
    expect(find.byType(GestureDetector), findsNothing);
  });

  testWidgets('a subscriber sees it only with something to know: the trial, a payment problem', (tester) async {
    await pump(tester, owned: subscription());
    expect(find.byType(ProBadge), findsNothing, reason: 'nothing to add');
  });

  testWidgets("in the store's trial: when it ends", (tester) async {
    await pump(tester, owned: subscription(trial: true));
    expect(find.text('Free trial until Oct 13'), findsOneWidget);
  });

  testWidgets('a payment problem says so', (tester) async {
    await pump(tester, owned: subscription(billingIssue: true));
    expect(find.text('Payment problem: update your payment method'), findsOneWidget);
  });

  testWidgets('Hide keeps that line away, also after a restart (owner, 19 Oct)', (tester) async {
    await pump(tester, onSale: false);
    await tester.tap(find.byTooltip('Hide'));
    await tester.pumpAndSettle();
    expect(find.byType(ProBadge), findsNothing);
    expect(prefs.getString(UpsellPolicy.kHomeRowHidden), 'early');
    await pump(tester, onSale: false);
    expect(find.byType(ProBadge), findsNothing, reason: 'still hidden next time');
  });

  testWidgets('a hidden line comes back when it has something new to say', (tester) async {
    await prefs.setString(UpsellPolicy.kHomeRowHidden, 'early');
    await pump(tester);
    expect(find.text('See what Pro adds'), findsOneWidget, reason: 'sales opened since');
  });

  testWidgets("a payment problem can't be hidden", (tester) async {
    await prefs.setString(UpsellPolicy.kHomeRowHidden, 'payment');
    await pump(tester, owned: subscription(billingIssue: true));
    expect(find.text('Payment problem: update your payment method'), findsOneWidget);
    expect(find.byTooltip('Hide'), findsNothing);
  });

  testWidgets('a lifetime owner: nothing', (tester) async {
    await pump(tester, owned: StoreEntitlement(source: ProSource.lifetime, verifiedAt: now, customerId: 'x'));
    expect(find.byType(ProBadge), findsNothing);
  });

  testWidgets('one line at 100% on a 360 dp phone; at 200%, wrapping rather than overflowing', (tester) async {
    tester.view.physicalSize = const Size(360, 640) * 3;
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    await pump(tester, onSale: false);
    expect(tester.getSize(find.byType(ProHomeRow)).height, lessThan(60));
    await pump(tester, onSale: false, textScale: 2);
    expect(tester.takeException(), isNull);
    expect(tester.getSize(find.byType(ProHomeRow)).height, greaterThanOrEqualTo(48));
  });

  testWidgets('a 48 dp tap target, read as one button', (tester) async {
    final handle = tester.ensureSemantics();
    await pump(tester, onSale: false);
    await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
    await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
    handle.dispose();
  });

  testWidgets('the PRO tag is the plate red, with readable text, in light and dark', (tester) async {
    for (final palette in [AppPalettes.competition, AppPalettes.resolve(null, Brightness.light)]) {
      await pump(tester, onSale: false, palette: palette);
      final text = tester.widget<Text>(find.text('PRO'));
      expect(text.style!.color, palette.proTagText, reason: palette.name);
      final box = tester.widget<DecoratedBox>(
        find.ancestor(of: find.text('PRO'), matching: find.byType(DecoratedBox)).first,
      );
      expect((box.decoration as BoxDecoration).color, palette.proTagFill, reason: palette.name);
      expect(_contrast(palette.proTagText, palette.proTagFill), greaterThan(4.5), reason: palette.name);
    }
  });
  // Settings' first row (owner, 18 Oct): the main way into Pro, with a
  // border that sweeps round it, still with reduced motion.
  group('Settings row', () {
    testWidgets('says where Pro stands, as Home does, and opens Pro', (tester) async {
      await pump(tester, onSale: false, row: const ProSettingsRow());
      expect(find.text('aGAIN Pro'), findsOneWidget);
      expect(find.text('Early access · free for now'), findsOneWidget);
      await tester.tap(find.byType(ProSettingsRow));
      await tester.pumpAndSettle();
      expect(find.byType(ProScreen), findsOneWidget);
    });

    testWidgets('on sale without Pro: see what Pro adds; bought: Pro · active', (tester) async {
      await prefs.setInt(UpsellPolicy.kLaunches, 1);
      await pump(tester, row: const ProSettingsRow());
      expect(find.text('See what Pro adds'), findsOneWidget, reason: 'from the first launch: the lifter opened Settings');
      await pump(tester, row: const ProSettingsRow(), owned: subscription());
      expect(find.text('Pro · active'), findsOneWidget);
    });

    testWidgets('the border sweeps a few slow turns, then rests', (tester) async {
      await pump(tester, onSale: false, row: const ProSettingsRow(), settle: false);
      await tester.pump(const Duration(seconds: 1));
      expect(tester.binding.transientCallbackCount, greaterThan(0), reason: 'sweeping');
      await tester.pump(ProSettingsRow.period * ProSettingsRow.turns);
      await tester.pump();
      expect(tester.binding.transientCallbackCount, 0, reason: 'at rest');
    });

    testWidgets('reduced motion: a still border', (tester) async {
      await pump(tester, onSale: false, row: const ProSettingsRow(), reducedMotion: true, settle: false);
      await tester.pump(const Duration(seconds: 1));
      expect(tester.binding.transientCallbackCount, 0);
      expect(find.byType(CustomPaint), findsWidgets, reason: 'the border is still drawn');
    });
  });
}

double _contrast(Color a, Color b) {
  final la = a.computeLuminance(), lb = b.computeLuminance();
  return (la > lb ? la + 0.05 : lb + 0.05) / (la > lb ? lb + 0.05 : la + 0.05);
}
