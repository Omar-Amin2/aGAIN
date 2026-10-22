// Settings regrouped (owner, 22 Oct: the rest-over sound was "buried under
// workout", sign-in "under backup not profile"): a card for the lifter on
// top, with Pro as a quiet line in it, then groups named with the words
// people look for: Sounds & alerts out of Workout, and both backups in
// Backup & data.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/screens/account_screen.dart';
import 'package:workout_tracker/screens/pro_screen.dart';
import 'package:workout_tracker/screens/settings_screen.dart';

import '../support/harness.dart';
import '../support/navigation.dart';

void main() {
  testWidgets('the hub: the lifter\'s card, then the groups in order', (tester) async {
    final app = await pumpApp(tester);
    await app.settings.setDisplayName('');
    await openSettings(tester);
    expect(find.text('Your profile'), findsOneWidget, reason: 'no name yet');
    expect(find.text('Sign in to back up your workouts'), findsOneWidget);
    expect(find.text('AGAIN Pro'), findsNothing, reason: 'Pro is a line in the card, not a row');
    expect(find.text('Account & backup'), findsNothing);
    const order = ['Workout', 'Sounds & alerts', 'Appearance', 'Body & health', 'Backup & data', 'Plan with AI', 'Help & about'];
    final page = find.descendant(of: find.byType(SettingsScreen), matching: find.byType(Scrollable)).first;
    var last = double.negativeInfinity;
    for (final title in order) {
      await tester.scrollUntilVisible(find.text(title), 200, scrollable: page);
      await tester.pumpAndSettle();
      final top = tester.getTopLeft(find.text(title)).dy + tester.state<ScrollableState>(page).position.pixels;
      expect(top, greaterThan(last), reason: '$title comes after the one before');
      last = top;
    }
  });

  testWidgets('the card shows the name, opens the account page, and its Pro line opens Pro', (tester) async {
    final app = await pumpApp(tester);
    await app.settings.setDisplayName('Mona');
    await openSettings(tester);
    expect(find.text('Mona'), findsOneWidget);
    await tester.tap(find.byKey(SettingsScreen.accountKey));
    await tester.pumpAndSettle();
    expect(find.text('Account'), findsWidgets, reason: 'the page title');
    expect(find.widgetWithText(TextField, 'Your name'), findsOneWidget);
    expect(find.text('Sign in or create an account'), findsOneWidget);
    await tester.tap(find.text('Sign in or create an account'));
    await tester.pumpAndSettle();
    expect(find.byType(AccountScreen), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    await leaveSettings(tester);

    await openSettings(tester);
    await tester.tap(find.byKey(SettingsScreen.proKey));
    await tester.pumpAndSettle();
    expect(find.byType(ProScreen), findsOneWidget);
  });

  testWidgets('signed in, the card says who', (tester) async {
    final app = await pumpApp(tester);
    app.auth.addAccount(email: 'mona@example.com', password: 'secret123');
    app.auth.signInAs('mona@example.com');
    await tester.pumpAndSettle();
    await openSettings(tester);
    expect(find.textContaining('mona@example.com'), findsOneWidget);
    expect(find.text('Sign in to back up your workouts'), findsNothing);
  });

  testWidgets('Sounds & alerts has the alert rows; Workout keeps the rest times', (tester) async {
    await pumpApp(tester);
    await openSettingsGroup(tester, SettingsGroup.alerts);
    for (final row in ['Alert when rest ends', 'Sound', 'Vibrate', 'Play on silent mode']) {
      await revealInSettings(tester, find.text(row));
    }
    expect(find.text('Big lifts'), findsNothing);
    expect(find.text('Warm-up rest'), findsNothing);
    await leaveSettings(tester);

    await openSettingsGroup(tester, SettingsGroup.workout);
    for (final row in ['Big lifts', 'Warm-up rest', 'Before next exercise', 'Keep screen awake']) {
      await revealInSettings(tester, find.text(row));
    }
    expect(find.text('Alert when rest ends'), findsNothing);
    expect(find.text('Vibrate'), findsNothing);
  });

  testWidgets('Backup & data has the cloud backup and the backup file', (tester) async {
    await pumpApp(tester);
    await openSettingsGroup(tester, SettingsGroup.data);
    for (final row in ['Back up & sync', 'Back up and restore', 'Export workouts (CSV)', 'Erase all data on this phone']) {
      await revealInSettings(tester, find.text(row));
    }
  });
}
