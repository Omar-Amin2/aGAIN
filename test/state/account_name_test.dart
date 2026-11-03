// The lifter's name follows the account (owner, 21 Oct): signing in fills it
// from the account, a change made while signed in is saved to it, a guest's
// name goes up to an account without one, another account without a name
// clears it, and signing out keeps it on the phone.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:workout_tracker/services/cloud/public_profiles.dart';
import 'package:workout_tracker/state/account_name.dart';

import '../support/harness.dart';
import '../support/sync_phone.dart' show drive;

Future<void> _settle(WidgetTester tester) async {
  await tester.pump(AccountName.saveDelay + const Duration(milliseconds: 100));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('signing in fills the name from the account', (tester) async {
    final app = await pumpApp(tester);
    app.auth.addAccount(email: 'mona@example.com', password: 'secret123', displayName: 'Mona');
    app.auth.signInAs('mona@example.com');
    await _settle(tester);
    expect(app.settings.displayName, 'Mona');
  });

  testWidgets("a guest's name goes up to an account that has none", (tester) async {
    final app = await pumpApp(tester);
    await app.settings.setDisplayName('Omar');
    app.auth.addAccount(email: 'omar@example.com', password: 'secret123');
    app.auth.signInAs('omar@example.com');
    await _settle(tester);
    expect(app.settings.displayName, 'Omar');
    expect(app.auth.accountFor('omar@example.com')!.displayName, 'Omar');
  });

  testWidgets('a change made while signed in is saved to the account', (tester) async {
    final app = await pumpApp(tester);
    app.auth.addAccount(email: 'mona@example.com', password: 'secret123', displayName: 'Mona');
    app.auth.signInAs('mona@example.com');
    await _settle(tester);
    await app.settings.setDisplayName('Mona S');
    await _settle(tester);
    expect(app.auth.accountFor('mona@example.com')!.displayName, 'Mona S');
  });

  testWidgets('signing out keeps the name; another account without one clears it', (tester) async {
    final app = await pumpApp(tester);
    app.auth.addAccount(email: 'mona@example.com', password: 'secret123', displayName: 'Mona');
    app.auth.addAccount(email: 'sam@example.com', password: 'secret123');
    app.auth.signInAs('mona@example.com');
    await _settle(tester);
    await drive(tester, app.account.signOut());
    await _settle(tester);
    expect(app.settings.displayName, 'Mona', reason: 'signing out keeps it on the phone');
    app.auth.signInAs('sam@example.com');
    await _settle(tester);
    expect(app.settings.displayName, '', reason: "Mona's name isn't Sam's");
    expect(app.auth.accountFor('sam@example.com')!.displayName, isNull);
  });

  testWidgets('another account with a name replaces the one on the phone', (tester) async {
    final app = await pumpApp(tester);
    app.auth.addAccount(email: 'mona@example.com', password: 'secret123', displayName: 'Mona');
    app.auth.addAccount(email: 'sam@example.com', password: 'secret123', displayName: 'Sam');
    app.auth.signInAs('mona@example.com');
    await _settle(tester);
    await drive(tester, app.account.signOut());
    app.auth.signInAs('sam@example.com');
    await _settle(tester);
    expect(app.settings.displayName, 'Sam');
  });

  testWidgets('the name is mirrored to the public profile while signed in', (tester) async {
    final app = await pumpApp(tester);
    final profiles = Provider.of<PublicProfiles>(tester.element(find.byType(MaterialApp)), listen: false)
        as FakePublicProfiles;
    final mona = app.auth.addAccount(email: 'mona@example.com', password: 'secret123', displayName: 'Mona');
    app.auth.signInAs('mona@example.com');
    await _settle(tester);
    expect(profiles[mona.uid]?.name, 'Mona');
    await app.settings.setDisplayName('Mona S');
    await _settle(tester);
    expect(profiles[mona.uid]?.name, 'Mona S');
  });

  testWidgets('a guest\'s name is not written to any profile', (tester) async {
    final app = await pumpApp(tester);
    final profiles = Provider.of<PublicProfiles>(tester.element(find.byType(MaterialApp)), listen: false)
        as FakePublicProfiles;
    await app.settings.setDisplayName('Omar');
    await _settle(tester);
    expect(profiles.isEmpty, isTrue);
  });
}
