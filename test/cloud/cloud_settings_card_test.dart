import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:workout_tracker/screens/account_screen.dart';
import 'package:workout_tracker/screens/free_promise_screen.dart';
import 'package:workout_tracker/screens/pro_screen.dart';
import 'package:workout_tracker/services/billing/entitlement_cache.dart';
import 'package:workout_tracker/services/billing/fake_billing.dart';
import 'package:workout_tracker/services/billing/preview_ledger.dart';
import 'package:workout_tracker/services/cloud/fake_auth_service.dart';
import 'package:workout_tracker/services/upsell_policy.dart';
import 'package:workout_tracker/state/account_controller.dart';
import 'package:workout_tracker/state/account_links.dart';
import 'package:workout_tracker/state/pro_controller.dart';
import 'package:workout_tracker/theme/app_palette.dart';
import 'package:workout_tracker/theme/app_theme.dart';
import 'package:workout_tracker/widgets/cloud_settings_card.dart';

class _Routes extends NavigatorObserver {
  final names = <String?>[];
  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) => names.add(route.settings.name);
}

void main() {
  late SharedPreferences prefs;
  late FakeAuthService auth;
  late AccountController account;
  late ProController pro;
  late FakeBilling store;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
    auth = FakeAuthService();
    account = AccountController(
      auth: auth,
      cloudReady: () async => true,
      eraser: FakeCloudDataEraser(),
      prefs: prefs,
    );
    store = FakeBilling(countryCode: 'US');
    pro = ProController(
      billing: store,
      cache: EntitlementCache(prefs),
      upsell: UpsellPolicy(prefs),
      ledger: FakePreviewLedger(),
    );
  });

  tearDown(() {
    account.dispose();
    pro.dispose();
    auth.dispose();
  });

  testWidgets('Settings opens /account and /pro, and Pro links to /promise', (tester) async {
    final routes = _Routes();
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider.value(value: account),
          ChangeNotifierProvider.value(value: pro),
        ],
        child: MaterialApp(
          theme: buildAppTheme(AppPalettes.competition),
          navigatorObservers: [routes],
          home: const Scaffold(body: SingleChildScrollView(child: CloudSettingsCard())),
        ),
      ),
    );

    await tester.tap(find.text('Back up & sync'));
    await tester.pumpAndSettle();
    expect(find.byType(AccountScreen), findsOneWidget);
    expect(routes.names.last, AccountScreen.routeName);
    expect(find.text('Continue with Google'), findsOneWidget, reason: "the app's controller, started by the screen");
    Navigator.of(tester.element(find.byType(AccountScreen))).pop();
    await tester.pumpAndSettle();

    await tester.tap(find.text('Pro'));
    await tester.pumpAndSettle();
    expect(find.byType(ProScreen), findsOneWidget);
    expect(routes.names.last, ProScreen.routeName);

    final link = find.text('The free promise on its own page');
    await tester.ensureVisible(link);
    await tester.pumpAndSettle();
    await tester.tap(link);
    await tester.pumpAndSettle();
    expect(find.byType(FreePromiseScreen), findsOneWidget);
    expect(routes.names.last, FreePromiseScreen.routeName);
    expect(find.text('No ads, ever.'), findsOneWidget);
  });

  test('Pro follows the account: sign-in, sign-out and deletion, not a lost sign-in', () async {
    final unlink = linkProToAccount(account, pro);
    addTearDown(unlink);
    await pro.start();
    auth.addAccount(email: 'sam@example.com', password: 'secret123');
    await account.start();
    await account.recordConsent(bodyData: false);
    expect(pro.userId, isNull);

    expect(await account.signInWithEmail(email: 'sam@example.com', password: 'secret123'), isTrue);
    await pumpEventQueue();
    final uid = account.user!.uid;
    expect(pro.userId, uid);
    expect(store.customerId, uid, reason: 'RevenueCat logIn');

    auth.expireSession(); // lost sign-in: Pro keeps the account meanwhile
    await pumpEventQueue();
    expect(account.status, AccountStatus.needsReauth);
    expect(pro.userId, uid);

    await account.signInWithEmail(email: 'sam@example.com', password: 'secret123');
    await account.signOut();
    await pumpEventQueue();
    expect(pro.userId, isNull);
    expect(store.isAnonymous, isTrue, reason: 'RevenueCat logOut');
  });

  test('the Back up & sync line follows the account, and says when nothing uploads yet',
      () async {
    String line() => CloudSettingsCard.backupSummary(account);
    auth.addAccount(email: 'sam@example.com', password: 'secret123');

    // The app today: no sync engine, so nothing uploads.
    expect(account.backupUploads, isFalse);
    await account.start();
    expect(line(), 'Free and optional. Backup starts in a later update');
    await account.recordConsent(bodyData: false);
    await account.signInWithEmail(email: 'sam@example.com', password: 'secret123');
    expect(line(), 'sam@example.com. Backup starts in a later update');
    auth.expireSession();
    await pumpEventQueue();
    expect(line(), 'Your sign-in ended. Sign in again');

    // Once P9 passes the engine's stopSync.
    final synced = AccountController(
      auth: auth,
      cloudReady: () async => true,
      eraser: FakeCloudDataEraser(),
      prefs: prefs,
      stopSync: () async {},
    );
    addTearDown(synced.dispose);
    String syncedLine() => CloudSettingsCard.backupSummary(synced);
    expect(synced.backupUploads, isTrue);
    await synced.start();
    await pumpEventQueue();
    await synced.forgetAccount(); // the lost sign-in above is on file: carry on as a guest
    expect(syncedLine(), 'Free and optional');
    await synced.signInWithEmail(email: 'sam@example.com', password: 'secret123');
    expect(syncedLine(), 'sam@example.com');
    await synced.withdrawConsent();
    expect(syncedLine(), 'sam@example.com. Backup is off');
    await synced.recordConsent(bodyData: false);
    auth.expireSession();
    await pumpEventQueue();
    expect(syncedLine(), 'Sign in again to resume backup');
  });
}
