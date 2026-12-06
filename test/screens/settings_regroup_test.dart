// Settings Clean Flat 8 Hub and unified Account page.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/models/body_measurement.dart';
import 'package:workout_tracker/screens/account_screen.dart';
import 'package:workout_tracker/screens/pro_screen.dart';
import 'package:workout_tracker/screens/profile_screen.dart';
import 'package:workout_tracker/screens/settings/backup_data_settings_page.dart';
import 'package:workout_tracker/screens/settings_screen.dart';
import 'package:workout_tracker/services/cloud/coach_access.dart';
import 'package:workout_tracker/services/cloud/public_profiles.dart';
import 'package:workout_tracker/state/coach_gate.dart';
import 'package:workout_tracker/widgets/pro_gate.dart';
import 'package:workout_tracker/widgets/settings_primitives.dart';

import '../support/harness.dart';
import '../support/navigation.dart';

void main() {
  testWidgets('the hub: Clean Flat 8 in order with boxed icons and no subtext', (tester) async {
    final app = await pumpApp(tester);
    await app.settings.setDisplayName('');
    await openSettings(tester);

    expect(find.text('Your profile'), findsNothing);
    expect(find.text('Sign in to back up'), findsNothing);
    expect(find.text('Sign in to back up your workouts'), findsNothing);
    expect(find.text('AGAIN Pro'), findsNothing, reason: 'Pro lives inside Account, not on the Hub');
    expect(find.text('Account & backup'), findsNothing);
    expect(find.byType(ProBadge), findsNothing, reason: 'PRO badge only shows when Pro or billing issue');

    const order = [
      'Account',
      'Workout',
      'Connections',
      'Units',
      'Language & appearance',
      'Backup & data',
      'Help & about',
    ];
    final page = find.descendant(of: find.byType(SettingsScreen), matching: find.byType(Scrollable)).first;
    var last = double.negativeInfinity;
    for (final title in order) {
      await tester.scrollUntilVisible(find.text(title), 200, scrollable: page);
      await tester.pumpAndSettle();
      final top = tester.getTopLeft(find.text(title)).dy + tester.state<ScrollableState>(page).position.pixels;
      expect(top, greaterThan(last), reason: '$title comes after the one before');
      last = top;

      final row = tester.widget<SettingsRow>(
        find.ancestor(of: find.text(title), matching: find.byType(SettingsRow)),
      );
      expect(row.subtitle, isNull, reason: '$title keeps uniform single-line height on the hub');
      expect(row.boxedIcon, isTrue, reason: '$title uses the tinted icon container on the hub');
    }
  });

  testWidgets('Hub never shows display name; Account has name, sign-in, and Pro; Backup & data opens backup',
      (tester) async {
    final app = await pumpApp(tester);
    await app.settings.setDisplayName('Mona');
    await openSettings(tester);

    expect(find.text('Mona'), findsNothing, reason: 'Hub Account card never shows user name or avatar');
    await tester.tap(find.byKey(SettingsScreen.accountKey));
    await tester.pumpAndSettle();

    expect(find.text('Account'), findsWidgets, reason: 'the page title');
    expect(find.text('Mona'), findsOneWidget);
    expect(find.byTooltip('Edit'), findsOneWidget);
    expect(find.text('Sign in or create an account'), findsOneWidget);
    expect(find.byKey(SettingsScreen.proKey), findsOneWidget);
    expect(find.text('AGAIN Pro'), findsOneWidget);

    await tester.tap(find.text('Sign in or create an account'));
    await tester.pumpAndSettle();
    expect(find.byType(AccountScreen), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();

    await tester.ensureVisible(find.byKey(SettingsScreen.proKey));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(SettingsScreen.proKey));
    await tester.pumpAndSettle();
    expect(find.byType(ProScreen), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();

    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.text('Backup & data'), 200);
    await tester.tap(find.text('Backup & data'));
    await tester.pumpAndSettle();
    expect(find.byType(BackupDataSettingsPage), findsOneWidget);
  });

  testWidgets('signed in and healthy: Hub Account omits subtitle and shows PRO badge when Pro', (tester) async {
    final app = await pumpApp(tester);
    await app.account.recordConsent(bodyData: false);
    app.auth.addAccount(email: 'mona@example.com', password: 'secret123', emailVerified: true);
    app.auth.signInAs('mona@example.com');
    await tester.pumpAndSettle();
    await openSettings(tester);

    expect(find.text('Sign in to back up'), findsNothing);
    expect(find.textContaining('mona@example.com'), findsNothing, reason: 'Hub stays quiet when healthy');
    final accountRow = tester.widget<SettingsRow>(
      find.ancestor(of: find.byKey(SettingsScreen.accountKey), matching: find.byType(SettingsRow)),
    );
    expect(accountRow.subtitle, isNull);
    expect(find.byType(ProBadge), findsNothing);

    app.billing.grantLifetime();
    await app.pro.refresh();
    await tester.pumpAndSettle();
    expect(find.descendant(of: find.byKey(SettingsScreen.accountKey), matching: find.byType(ProBadge)), findsOneWidget);
  });

  testWidgets('signed in Account page shows email, verification, Edit to Profile, Sign out and Danger zone', (tester) async {
    final app = await pumpApp(tester);
    await app.account.recordConsent(bodyData: false);
    app.auth.addAccount(email: 'mona@example.com', password: 'secret123', emailVerified: false);
    app.auth.signInAs('mona@example.com');
    await tester.pumpAndSettle();

    await openSettingsGroup(tester, SettingsGroup.account);
    expect(find.text('mona@example.com'), findsWidgets);
    expect(find.text('Sign-in details'), findsOneWidget);
    expect(find.text('Email'), findsOneWidget);
    expect(find.text('Password'), findsOneWidget);
    expect(find.text('Resend email'), findsOneWidget);
    expect(find.text("I've verified"), findsOneWidget);
    expect(find.text('Coaching profile'), findsNothing);
    expect(find.byKey(SettingsScreen.proKey), findsOneWidget);

    await revealInSettings(tester, find.text('Sign out'));
    expect(find.text('Sign out'), findsOneWidget);
    await revealInSettings(tester, find.text('Delete account'));
    expect(find.byType(SettingsDangerPanel), findsOneWidget);
    expect(find.text('Delete account'), findsOneWidget);

    await tester.scrollUntilVisible(find.byTooltip('Edit'), -300);
    await tester.tap(find.byTooltip('Edit'));
    await tester.pumpAndSettle();
    expect(find.byType(ProfileScreen), findsOneWidget);
  });

  testWidgets('Coaching section starts with Be a Client and Be a Coach, and unlocks both independently', (tester) async {
    final profiles = FakePublicProfiles();
    final source = FakeCoachAccessSource()..fleet = true;
    late CoachGate gate;
    final app = await pumpApp(
      tester,
      profiles: profiles,
      coachGate: (a) => gate = CoachGate(account: a, source: source),
    );
    app.auth.addAccount(email: 'mona@example.com', password: 'secret123');
    app.auth.signInAs('mona@example.com');
    await tester.pumpAndSettle();
    await gate.refresh();
    await tester.pumpAndSettle();

    await openSettingsGroup(tester, SettingsGroup.account);
    await tester.ensureVisible(find.text('Be a Client'));
    await tester.pumpAndSettle();
    expect(find.text('Be a Client'), findsOneWidget);
    expect(find.text('Be a Coach'), findsOneWidget);
    expect(find.text('Coach'), findsNothing);
    expect(find.text('Clients'), findsNothing);

    await tester.tap(find.text('Be a Client'));
    await tester.pumpAndSettle();
    expect(find.text('Coach'), findsOneWidget);
    expect(find.text('Be a Coach'), findsOneWidget);

    await tester.ensureVisible(find.text('Be a Coach'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Be a Coach'));
    await tester.pumpAndSettle();
    expect(find.text('Coach'), findsOneWidget);
    expect(find.text('Clients'), findsOneWidget);
    final saved = profiles[app.account.user!.uid]!;
    expect(saved.isClient, isTrue);
    expect(saved.isCoach, isTrue);
  });

  testWidgets('Hub keeps rows single-line even when Rest & alerts are off or Body weight is logged', (tester) async {
    final app = await pumpApp(tester);
    await app.settings.setRestTimersEnabled(false);
    await app.body.add(
      kind: MeasurementKind.weight,
      value: 82.5,
      measuredAt: DateTime(2026, 10, 6, 8),
    );
    await openSettings(tester);

    expect(find.text('Rest timer off'), findsNothing);
    expect(find.text('82.5 kg'), findsNothing);
    for (final title in ['Account', 'Workout', 'Units']) {
      final row = tester.widget<SettingsRow>(
        find.ancestor(of: find.text(title), matching: find.byType(SettingsRow)),
      );
      expect(row.subtitle, isNull);
    }
    expect(find.byIcon(Icons.error_outline_rounded), findsNothing);
  });

  testWidgets('Hub shows warning icon on Account without adding subtext when reauth is needed', (tester) async {
    final app = await pumpApp(tester);
    await app.account.recordConsent(bodyData: false);
    app.auth.addAccount(email: 'mona@example.com', password: 'secret123', emailVerified: true);
    app.auth.signInAs('mona@example.com');
    await tester.pumpAndSettle();
    app.auth.expireSession();
    await tester.pumpAndSettle();

    await openSettings(tester);
    final accountRow = tester.widget<SettingsRow>(
      find.ancestor(of: find.byKey(SettingsScreen.accountKey), matching: find.byType(SettingsRow)),
    );
    expect(accountRow.subtitle, isNull);
    expect(
      find.descendant(
        of: find.byKey(SettingsScreen.accountKey),
        matching: find.byIcon(Icons.error_outline_rounded),
      ),
      findsOneWidget,
    );
  });
}
