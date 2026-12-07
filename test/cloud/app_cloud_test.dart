// The optional cloud (account, Pro) wired into the guest-first app: what
// `main` builds, run through the harness on fakes, so Firebase and the store
// are never touched.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:workout_tracker/screens/account_screen.dart';
import 'package:workout_tracker/screens/active_session_screen.dart';
import 'package:workout_tracker/screens/main_shell.dart';
import 'package:workout_tracker/screens/pro_screen.dart';
import 'package:workout_tracker/screens/settings_screen.dart';
import 'package:workout_tracker/screens/welcome_screen.dart';
import 'package:workout_tracker/screens/workout_launcher.dart';
import 'package:workout_tracker/services/upsell_policy.dart';
import 'package:workout_tracker/state/account_controller.dart';
import 'package:workout_tracker/state/live_workout.dart';
import 'package:workout_tracker/widgets/pro_gate.dart';

import '../support/harness.dart';
import '../support/navigation.dart';

void main() {

  /// The app goes to the background and comes back, through every state the
  /// engine reports on the way (AppLifecycleListener asserts on skipped ones).
  Future<void> leaveAndReturn(WidgetTester tester) async {
    for (final state in const [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.paused,
      AppLifecycleState.hidden,
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ]) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }
    await tester.pumpAndSettle();
  }

  testWidgets('a fresh install starts as a guest: no sign-in, no paywall, Pro started quietly',
      (tester) async {
    final app = await pumpApp(tester, onboarded: false);
    expect(find.byType(WelcomeScreen), findsOneWidget);
    await skipOnboardingFromWelcome(tester);

    expect(find.byType(MainShell), findsOneWidget);
    expect(find.byType(AccountScreen), findsNothing);
    expect(find.byType(ProScreen), findsNothing);
    expect(find.byType(ProBadge), findsNothing, reason: 'nothing about Pro on the tabs');
    expect(app.account.status, AccountStatus.signedOut, reason: 'a guest, and fully supported');
    expect(app.billing.configured, isTrue, reason: 'the store started after the first frame');
    expect(app.billing.storeMessagesShown, 0, reason: 'no store message at launch');
    expect(app.prefs.getInt(UpsellPolicy.kLaunches), 1, reason: 'the launch is counted');
    expect(app.cloud.isReady, isFalse, reason: 'widget tests never start Firebase');
  });

  testWidgets("Settings: Backup & data opens the app's account; Pro isn't on that page",
      (tester) async {
    final app = await pumpApp(tester);
    await openSettingsGroup(tester, SettingsGroup.data);
    expect(find.text('Log out'), findsNothing, reason: 'there is no local account');
    expect(find.text('Cloud sync & AI coach — Phase 4'), findsNothing);
    expect(find.text('Back up & sync across phones'), findsOneWidget);
    expect(find.text('Free for 1 phone, optional. Sign in to start.'), findsOneWidget);

    await tester.tap(find.text('Sign in to back up'));
    await tester.pumpAndSettle();
    expect(find.byType(AccountScreen), findsOneWidget);
    expect(find.textContaining('free cloud backup'), findsOneWidget);
    expect(find.textContaining('in sync'), findsNothing, reason: 'syncing several phones is Pro');
    expect(find.textContaining('later update'), findsNothing);
    expect(find.text('Continue with Google'), findsOneWidget);
    expect(find.text('Use without an account'), findsNothing,
        reason: 'a guest has nothing to leave: Back is the way out');
    expect(app.auth.calls, isEmpty, reason: 'opening it signs nobody in');

    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.byType(SettingsGroupScreen), findsOneWidget);

    // Pro's way in is inside Account, not here.
    expect(find.text('Pro'), findsNothing);
    expect(app.billing.purchases, isEmpty);
  });

  testWidgets("Firebase didn't start: backup says so and the app carries on offline",
      (tester) async {
    final app = await pumpApp(tester, accountsReady: false);
    expect(app.account.status, AccountStatus.unavailable);
    expect(find.text("Backup isn't available right now"), findsNothing,
        reason: 'nothing is said until the lifter asks');

    await openSettingsGroup(tester, SettingsGroup.data);
    expect(find.text('Cloud backup is unavailable'), findsOneWidget);
    await tester.tap(find.text('Open account'));
    await tester.pumpAndSettle();
    expect(find.text("Backup isn't available right now"), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    await leaveSettings(tester);
    expect(find.text('Hi, Test'), findsOneWidget);
    expect(app.pro.isPro, isFalse);
    expect(app.billing.configured, isTrue, reason: 'Pro does not depend on the account');
  });

  testWidgets('Pro follows the account the lifter signs in to, and Settings shows it',
      (tester) async {
    final app = await pumpApp(tester);
    app.auth.addAccount(email: 'mona@example.com', password: 'secret123', displayName: 'Mona');
    app.auth.signInAs('mona@example.com');
    await tester.pumpAndSettle();

    final uid = app.account.user!.uid;
    expect(app.account.status, AccountStatus.signedIn);
    expect(app.pro.userId, uid);
    expect(app.billing.customerId, uid, reason: "the store's logIn");

    await openSettingsGroup(tester, SettingsGroup.account);
    expect(find.text('mona@example.com'), findsWidgets, reason: 'the Account page shows the signed-in email');
    await tester.pageBack();
    await tester.pumpAndSettle();

    await tester.scrollUntilVisible(find.text('Backup & data'), 200);
    await tester.tap(find.text('Backup & data'));
    await tester.pumpAndSettle();
    // No consent on this phone yet: signed in, but nothing backs up.
    expect(find.text('I agree to back up my workout data'), findsOneWidget);
    expect(find.text("Backup isn't switched on yet"), findsNothing);

    // A sign-in that ends by itself shows in Settings, not only on the account.
    app.auth.expireSession();
    await tester.pumpAndSettle();
    expect(app.account.status, AccountStatus.needsReauth);
    expect(find.text('Sign in again to resume backup'), findsOneWidget);
    expect(app.pro.userId, uid, reason: 'Pro keeps the account meanwhile');
  });

  group('back from the background', () {
    testWidgets('on Home: Pro asks the store again and may show a billing message',
        (tester) async {
      final app = await pumpApp(tester);
      app.billing.grantLifetime(); // bought on another phone, no push yet
      expect(app.pro.isPro, isFalse);

      await leaveAndReturn(tester);
      expect(app.pro.isPro, isTrue);
      expect(app.billing.storeMessagesShown, 1);
    });

    // Progress's pages keep the places they had (owner, 17 Oct): History a
    // never-place, Measures none, as the screen over the tabs it was.
    for (final page in [ProgressSegment.history, ProgressSegment.measures]) {
      testWidgets('on ${page.label}: the refresh runs but no store message shows', (tester) async {
        final app = await pumpApp(tester);
        await openProgress(tester, page);
        app.billing.grantLifetime();

        await leaveAndReturn(tester);
        expect(app.pro.isPro, isTrue);
        expect(app.billing.storeMessagesShown, 0, reason: '${page.label} shows none');
      });
    }

    testWidgets('on Routines and Trends: the refresh and a store message', (tester) async {
      final app = await pumpApp(tester);
      for (final (tab, shown) in [('Programs', 1), ('Trends', 2)]) {
        if (tab == 'Trends') {
          await openProgress(tester, ProgressSegment.trends);
        } else {
          await tester.tap(find.text(tab).last);
          await tester.pumpAndSettle();
        }
        app.billing.grantLifetime();
        await leaveAndReturn(tester);
        expect(app.pro.isPro, isTrue, reason: tab);
        expect(app.billing.storeMessagesShown, shown, reason: tab);
        app.billing.refund();
        await app.pro.refresh();
        await tester.pumpAndSettle();
      }
    });

    testWidgets('during a workout: nothing at all', (tester) async {
      final s = await pumpSession(tester);
      s.app.billing.grantLifetime();

      await leaveAndReturn(tester);
      expect(s.app.pro.isPro, isFalse, reason: 'no store call mid-workout');
      expect(s.app.billing.storeMessagesShown, 0);
    });

    testWidgets('with a workout minimised to the tabs: nothing at all, as with it open',
        (tester) async {
      // H11: the tabs are on top, but the workout and its rest go on.
      final s = await pumpSession(tester);
      await tester.tap(find.text('Log set 1')); // a set, so History has the workout too
      await tester.pump();
      await tester.tap(find.byTooltip('Minimise workout'));
      await tester.pumpAndSettle();
      expect(find.byType(ActiveSessionScreen), findsNothing);
      expect(tester.element(find.byType(MainShell)).read<LiveWorkout>().keeping, isTrue);
      s.app.billing.grantLifetime();

      await leaveAndReturn(tester);
      expect(s.app.pro.isPro, isFalse, reason: 'no store call mid-workout');
      expect(s.app.billing.storeMessagesShown, 0);
    });

    testWidgets('with Settings, or any screen, over the tabs: nothing at all', (tester) async {
      final app = await pumpApp(tester);
      await openSettingsGroup(tester, SettingsGroup.account);
      app.billing.grantLifetime();

      await leaveAndReturn(tester);
      expect(app.pro.isPro, isFalse, reason: 'only with the tabs on top');
      expect(app.billing.storeMessagesShown, 0);
    });

    testWidgets('a system prompt (inactive, then back) is not a trip to the background',
        (tester) async {
      final app = await pumpApp(tester);
      app.billing.grantLifetime();

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      expect(app.pro.isPro, isFalse, reason: 'e.g. the notification prompt before a workout');
      expect(app.billing.storeMessagesShown, 0);

      await leaveAndReturn(tester);
      expect(app.pro.isPro, isTrue, reason: 'a real return still counts');
      expect(app.billing.storeMessagesShown, 1);
    });

    testWidgets('a slow store answer never lands its message on a workout opened meanwhile',
        (tester) async {
      final app = await pumpApp(tester);
      app.billing
        ..grantLifetime()
        ..refreshGate = Completer<void>();

      await leaveAndReturn(tester); // the refresh waits for the network
      unawaited(startWorkout(tester.element(find.byType(MainShell))));
      await tester.pumpAndSettle();
      expect(find.byType(ActiveSessionScreen), findsOneWidget);

      app.billing.refreshGate!.complete();
      await tester.pumpAndSettle();
      expect(app.pro.isPro, isTrue, reason: 'the answer itself is kept');
      expect(app.billing.storeMessagesShown, 0, reason: 'never over the workout');
    });

    testWidgets('a slow store answer shows no message on History opened meanwhile',
        (tester) async {
      final app = await pumpApp(tester);
      app.billing
        ..grantLifetime()
        ..refreshGate = Completer<void>();

      await leaveAndReturn(tester);
      await openProgress(tester, ProgressSegment.history);
      app.billing.refreshGate!.complete();
      await tester.pumpAndSettle();
      expect(app.pro.isPro, isTrue);
      expect(app.billing.storeMessagesShown, 0, reason: 'History is a never-place');
    });
  });

  group('Trends', () {
    Future<void> openTrends(WidgetTester tester) async {
      await openProgress(tester, ProgressSegment.trends);
    }

    // The 14-day preview and its ending banner went with the store trial
    // (owner, 17 Oct).
    testWidgets('shows nothing about Pro on a fresh install', (tester) async {
      final clock = FakeClock();
      await clock.run(() async {
        await pumpApp(tester);
        await openTrends(tester);
        expect(find.textContaining('Pro preview'), findsNothing);
        expect(find.text('Trends need a workout'), findsOneWidget);
      });
    });
  });
}
