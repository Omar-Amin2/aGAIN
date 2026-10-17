// Pro on the account screen: the delete-account warning for a subscription
// the store will charge again (Masareefy lesson 13), and the Founder badge
// (decisions.md 12 Oct, audit C7).
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:workout_tracker/config/pricing.dart';
import 'package:workout_tracker/screens/account_screen.dart';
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

void main() {
  late FakeAuthService auth;
  late FakeCloudDataEraser eraser;
  late SharedPreferences prefs;
  late DateTime now;
  late FakeBilling store;
  late List<Uri> opened;

  setUp(() async {
    opened = [];
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
    now = DateTime(2026, 10, 6, 12);
    auth = FakeAuthService(clock: () => now);
    eraser = FakeCloudDataEraser();
    store = FakeBilling(countryCode: 'US', clock: () => now);
    auth
      ..addAccount(email: 'sam@example.com', password: 'secret123', emailVerified: true)
      ..signInAs('sam@example.com');
  });

  tearDown(() => auth.dispose());

  Future<(AccountController, ProController)> open(WidgetTester tester) async {
    tester.view.physicalSize = const Size(390, 844) * 3;
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    final account = AccountController(
      auth: auth,
      cloudReady: () async => true,
      eraser: eraser,
      prefs: prefs,
      clock: () => now,
      stopSync: () async {},
      eraseLocalData: () async {},
    );
    addTearDown(account.dispose);
    await account.start();
    await account.recordConsent(bodyData: false);
    final pro = ProController(
      billing: store,
      cache: EntitlementCache(prefs),
      upsell: UpsellPolicy(prefs, clock: () => now),
      clock: () => now,
    );
    addTearDown(pro.dispose);
    await pro.start();
    await pro.setUser(account.user!.uid);
    await tester.pumpWidget(
      ChangeNotifierProvider.value(
        value: pro,
        child: MaterialApp(
          theme: buildAppTheme(AppPalettes.competition),
          home: Builder(
            builder: (context) => Scaffold(
              body: Center(
                child: TextButton(
                  onPressed: () => AccountScreen.push(
                    context,
                    controller: account,
                    openUrl: (u) async {
                      opened.add(u);
                      return true;
                    },
                  ),
                  child: const Text('open'),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    return (account, pro);
  }

  Future<void> tapVisible(WidgetTester tester, Finder finder) async {
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pumpAndSettle();
    await tester.ensureVisible(finder);
    await tester.pumpAndSettle();
    await tester.tap(finder);
    await tester.pumpAndSettle();
  }

  Future<void> openDelete(WidgetTester tester) =>
      tapVisible(tester, find.widgetWithText(TextButton, 'Delete account'));

  group('deleting the account', () {
    testWidgets('a subscription that renews: the sheet opens on it, and its main button deletes nothing',
        (tester) async {
      final (account, pro) = await open(tester);
      store.grantSubscription(endsAt: now.add(const Duration(days: 200)));
      await pro.refresh();
      await openDelete(tester);

      expect(find.text('Your Pro subscription is still on'), findsOneWidget);
      expect(
        find.text("Deleting your account doesn't stop it: Google Play keeps charging you until you cancel it there."),
        findsOneWidget,
      );
      expect(find.text('Delete account?'), findsNothing, reason: 'the typed confirmation comes after');
      await tapVisible(tester, find.widgetWithText(PrimaryButton, 'Cancel the subscription first'));
      expect(opened.single.host, 'play.google.com');
      expect(find.text('Your Pro subscription is still on'), findsNothing, reason: 'the sheet closed');
      expect(account.status, AccountStatus.signedIn);
      expect(eraser.erasedUids, isEmpty);
    });

    testWidgets('"Continue deleting" goes on to the typed confirmation, still pointing to the store', (tester) async {
      final (account, pro) = await open(tester);
      store.grantSubscription(endsAt: now.add(const Duration(days: 200)));
      await pro.refresh();
      await openDelete(tester);
      await tapVisible(tester, find.text('Continue deleting'));
      expect(find.text('Delete account?'), findsOneWidget);
      expect(find.text('Manage subscription'), findsOneWidget);
      await tester.enterText(find.byType(TextField).last, 'delete');
      await tester.pump();
      await tapVisible(tester, find.widgetWithText(GlassButton, 'Delete account'));
      expect(account.status, AccountStatus.signedOut);
    });

    // One RevenueCat project serves both apps: signed in on an Android
    // phone, an iPhone's subscription is the App Store's to cancel.
    testWidgets('an App Store subscription seen on an Android phone names the App Store', (tester) async {
      final (_, pro) = await open(tester);
      store
        ..boughtIn = BillingStore.appStore
        ..grantSubscription(endsAt: now.add(const Duration(days: 200)));
      await pro.refresh();
      await openDelete(tester);
      expect(
        find.text("Deleting your account doesn't stop it: the App Store keeps charging you until you cancel it there."),
        findsOneWidget,
      );
    });

    // Buying lifetime cancels no subscription (money.md §1.4), and the
    // entitlement then shows lifetime alone.
    testWidgets('lifetime bought over a subscription that still renews gets the warning', (tester) async {
      final (_, pro) = await open(tester);
      store
        ..grantSubscription(endsAt: now.add(const Duration(days: 200)))
        ..grantLifetime();
      await pro.refresh();
      expect(pro.source, ProSource.lifetime);
      await openDelete(tester);
      expect(find.text('Your Pro subscription is still on'), findsOneWidget);
    });

    testWidgets('a declined renewal the store still retries gets the warning too', (tester) async {
      final (_, pro) = await open(tester);
      store
        ..grantSubscription(endsAt: now.add(const Duration(days: 16)))
        ..billingIssue = true;
      await pro.refresh();
      expect(pro.store!.willRenew, isFalse, reason: "RevenueCat's word during a billing issue");
      await openDelete(tester);
      expect(find.text('Your Pro subscription is still on'), findsOneWidget);
    });

    for (final (name, grant) in [
      ('nothing bought', (FakeBilling s, DateTime now) {}),
      ('a subscription cancelled in the store', (FakeBilling s, DateTime now) {
        s.grantSubscription(endsAt: now.add(const Duration(days: 200)), renews: false);
      }),
      ('lifetime', (FakeBilling s, DateTime now) => s.grantLifetime()),
      ('12 months prepaid', (FakeBilling s, DateTime now) {
        s.grantSubscription(plan: ProPlan.yearlyPrepaid, endsAt: now.add(const Duration(days: 200)), renews: false);
      }),
      // Play keeps retrying the card, but RevenueCat shows no Pro.
      ("Play's account hold", (FakeBilling s, DateTime now) {
        s
          ..grantSubscription(endsAt: now.add(const Duration(days: 16)))
          ..accountHold();
      }),
    ]) {
      // money.md §3.3 step 5: the cached answer can't see every
      // subscription the store still bills.
      testWidgets("$name: straight to the confirmation, which still says a subscription isn't cancelled",
          (tester) async {
        final (_, pro) = await open(tester);
        grant(store, now);
        await pro.refresh();
        await openDelete(tester);
        expect(find.text('Delete account?'), findsOneWidget);
        expect(find.text('Your Pro subscription is still on'), findsNothing);
        expect(find.textContaining("doesn't cancel a subscription"), findsOneWidget);
        await tapVisible(tester, find.text('Manage subscription'));
        expect(opened.single.host, 'play.google.com');
      });
    }
  });

  group('the Founder badge', () {
    tearDown(() => Founders.opensAt = null);

    testWidgets('a lifetime bought in the founders window shows it under the name', (tester) async {
      Founders.opensAt = DateTime(2026, 10, 1);
      final (_, pro) = await open(tester);
      store.grantLifetime(at: DateTime(2026, 10, 5));
      await pro.refresh();
      await tester.pumpAndSettle();
      expect(find.text('Pro for life · Founder'), findsOneWidget);
      expect(
        tester.getTopLeft(find.text('Pro for life · Founder')).dy,
        greaterThan(tester.getTopLeft(find.text('sam@example.com')).dy),
      );
    });

    // Sold at the founders price by a build made before the window's first
    // day (sales need only the date set): a Founder too.
    testWidgets('a lifetime bought before the window opens shows it', (tester) async {
      Founders.opensAt = DateTime(2026, 10, 1);
      final (_, pro) = await open(tester);
      store.grantLifetime(at: DateTime(2026, 9, 1));
      await pro.refresh();
      await tester.pumpAndSettle();
      expect(find.text('Pro for life · Founder'), findsOneWidget);
    });

    for (final (name, grant) in [
      ('a lifetime bought after the window', (FakeBilling s) => s.grantLifetime(at: DateTime(2027, 1, 2))),
      ('a subscription', (FakeBilling s) => s.grantSubscription(endsAt: DateTime(2027, 10, 1))),
      ('no Pro', (FakeBilling s) {}),
    ]) {
      testWidgets('$name: no badge', (tester) async {
        Founders.opensAt = DateTime(2026, 10, 1);
        final (_, pro) = await open(tester);
        grant(store);
        await pro.refresh();
        await tester.pumpAndSettle();
        expect(find.textContaining('Founder'), findsNothing);
      });
    }
  });
}
