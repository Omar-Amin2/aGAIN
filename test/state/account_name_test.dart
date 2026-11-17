// The lifter's name follows the account (owner, 21 Oct): signing in fills it
// from the account, a change made while signed in is saved to it, a guest's
// name goes up to an account without one, another account without a name
// clears it, and signing out keeps it on the phone.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:workout_tracker/services/cloud/coach_access.dart';
import 'package:workout_tracker/services/cloud/public_profiles.dart';
import 'package:workout_tracker/state/account_name.dart';
import 'package:workout_tracker/state/coach_gate.dart';
import 'package:workout_tracker/utils/units.dart';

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

  testWidgets('AccountName mirrors a unit change to the profile while signed in', (tester) async {
    final app = await pumpApp(tester);
    final profiles = Provider.of<PublicProfiles>(tester.element(find.byType(MaterialApp)), listen: false)
        as FakePublicProfiles;
    final mona = app.auth.addAccount(email: 'mona@example.com', password: 'secret123', displayName: 'Mona');
    app.auth.signInAs('mona@example.com');
    await _settle(tester);
    expect(profiles[mona.uid]?.unit, WeightUnit.kg, reason: "signing in puts the phone's unit up");

    await app.settings.setUnit(WeightUnit.lb);
    await _settle(tester);
    expect(profiles[mona.uid]?.unit, WeightUnit.lb);
    expect(profiles[mona.uid]?.name, 'Mona');

    // A Profile save replaces the whole document: the unit stays.
    await profiles.save(profiles[mona.uid]!.copyWith(bio: 'Lifts'));
    expect(profiles[mona.uid]?.unit, WeightUnit.lb);
  });

  testWidgets('without a name no unit is written (there is no profile to hold it)', (tester) async {
    final app = await pumpApp(tester, prefs: {'profile.displayName': ''});
    final profiles = Provider.of<PublicProfiles>(tester.element(find.byType(MaterialApp)), listen: false)
        as FakePublicProfiles;
    app.auth.addAccount(email: 'sam@example.com', password: 'secret123');
    app.auth.signInAs('sam@example.com');
    await _settle(tester);
    await app.settings.setUnit(WeightUnit.lb);
    await _settle(tester);
    expect(profiles.isEmpty, isTrue);
  });

  group('the time zone', () {
    const channel = MethodChannel('flutter_timezone');
    late String zone;
    late FakeCoachAccessSource source;
    late CoachGate gate;

    Future<(AppHarness, FakePublicProfiles, String)> signedIn(
      WidgetTester tester, {
      bool on = true,
      bool failing = false,
    }) async {
      zone = 'Africa/Cairo';
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, (_) async => zone);
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      source = FakeCoachAccessSource()
        ..fleet = on
        ..fails = failing;
      final app = await pumpApp(tester, coachGate: (a) => gate = CoachGate(account: a, source: source));
      addTearDown(gate.dispose);
      final profiles = Provider.of<PublicProfiles>(tester.element(find.byType(MaterialApp)), listen: false)
          as FakePublicProfiles;
      final mona = app.auth.addAccount(email: 'mona@example.com', password: 'secret123', displayName: 'Mona');
      source.allowed.add(mona.uid);
      app.auth.signInAs('mona@example.com');
      await _settle(tester);
      return (app, profiles, mona.uid);
    }

    testWidgets('AccountName writes tz once signed in', (tester) async {
      final (_, profiles, uid) = await signedIn(tester);
      expect(profiles[uid]!.tz, 'Africa/Cairo');
      expect(profiles[uid]!.name, 'Mona');
    });

    testWidgets('nothing is written while Coach is off', (tester) async {
      final (_, profiles, uid) = await signedIn(tester, on: false);
      expect(gate.settled, isTrue);
      expect(gate.enabled, isFalse);
      expect(profiles[uid]?.tz, isNull);
      expect(profiles[uid]?.name, 'Mona', reason: 'the name goes up as ever');
    });

    testWidgets('nothing is written until the gate settles; then it is', (tester) async {
      final (_, profiles, uid) = await signedIn(tester, failing: true);
      expect(gate.settled, isFalse);
      expect(profiles[uid]?.tz, isNull, reason: "an unsettled gate's answer is a placeholder");
      source.fails = false;
      await gate.refresh();
      await _settle(tester);
      expect(gate.settled, isTrue);
      expect(profiles[uid]!.tz, 'Africa/Cairo');
    });

    testWidgets('a changed zone goes up on resume, and an unchanged one is not written again', (tester) async {
      final (_, profiles, uid) = await signedIn(tester);
      var writes = 0;
      final changes = profiles.watch(uid).skip(1).listen((_) => writes++);

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      expect(writes, 0, reason: 'same zone');

      zone = 'Europe/London';
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      expect(profiles[uid]!.tz, 'Europe/London');
      expect(writes, 1);
      unawaited(changes.cancel());
    });

    testWidgets('an offline write is tried again on the next resume', (tester) async {
      final (_, profiles, uid) = await signedIn(tester);
      profiles.offline = true;
      zone = 'Asia/Tokyo';
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      expect(profiles[uid]!.tz, 'Africa/Cairo');
      profiles.offline = false;
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      expect(profiles[uid]!.tz, 'Asia/Tokyo');
    });

    testWidgets('a zone change during a write in flight is written after it', (tester) async {
      final (_, profiles, uid) = await signedIn(tester);
      var asked = 0;
      tester.binding.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (_) async => ++asked == 1 ? 'Asia/Tokyo' : 'Europe/London');
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      // A second trigger while the first is still running must not be lost.
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      expect(profiles[uid]!.tz, 'Europe/London');
    });

    testWidgets('the sent-zone cache is dropped when the gate goes off, so it writes again', (tester) async {
      final (_, profiles, uid) = await signedIn(tester);
      expect(profiles[uid]!.tz, 'Africa/Cairo');
      source.fleet = false;
      await gate.refresh();
      await _settle(tester);
      expect(gate.enabled, isFalse);
      // Someone else (or a failed write) left the profile without a zone.
      await profiles.save(profiles[uid]!.copyWith(bio: 'x'));
      profiles.saveRaw(uid, {'name': 'Mona', 'bio': 'x'});
      expect(profiles[uid]!.tz, isNull);
      source.fleet = true;
      await gate.refresh();
      await _settle(tester);
      expect(profiles[uid]!.tz, 'Africa/Cairo');
    });

    testWidgets('a platform that cannot say its zone writes nothing and does not throw', (tester) async {
      final (_, profiles, uid) = await signedIn(tester);
      tester.binding.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (_) async => throw PlatformException(code: 'x'));
      zone = 'unused';
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      expect(profiles[uid]!.tz, 'Africa/Cairo', reason: 'what was there stays');
    });
  });
}
