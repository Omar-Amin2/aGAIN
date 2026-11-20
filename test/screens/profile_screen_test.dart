import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/app_routes.dart';
import 'package:workout_tracker/l10n/l10n.dart';
import 'package:workout_tracker/screens/account_screen.dart';
import 'package:workout_tracker/screens/profile_screen.dart';
import 'package:workout_tracker/widgets/glass.dart';
import 'package:workout_tracker/services/cloud/avatar_storage.dart';
import 'package:workout_tracker/models/public_profile.dart';
import 'package:workout_tracker/services/cloud/coach_access.dart';
import 'package:workout_tracker/services/cloud/public_profiles.dart';
import 'package:workout_tracker/state/coach_gate.dart';
import 'package:workout_tracker/state/settings_controller.dart';

import '../support/harness.dart';

const _phoneHelp = 'Enter the number with its country code, like +20 10…';

class _Setup {
  _Setup(this.app, this.profiles, this.gate, this.source);
  final AppHarness app;
  final FakePublicProfiles profiles;
  final CoachGate gate;
  final FakeCoachAccessSource source;
  String get uid => app.account.user!.uid;
}

Future<_Setup> _open(
  WidgetTester tester, {
  bool coach = false,
  Map<String, Object> prefs = const {},
  Size size = phoneSize,
}) async {
  final profiles = FakePublicProfiles();
  final source = FakeCoachAccessSource()..fleet = coach;
  late CoachGate gate;
  final docs = Directory.systemTemp.createTempSync('profile_screen');
  addTearDown(() => docs.deleteSync(recursive: true));
  final app = await pumpApp(
    tester,
    prefs: prefs,
    size: size,
    profiles: profiles,
    avatars: FakeAvatarStorage(docs),
    coachGate: (a) => gate = CoachGate(account: a, source: source),
  );
  app.auth.addAccount(email: 'mona@example.com', password: 'secret123');
  app.auth.signInAs('mona@example.com');
  await tester.pumpAndSettle();
  if (coach) {
    source.allowed.add(app.account.user!.uid);
    await gate.refresh();
    await tester.pumpAndSettle();
  }
  tester.state<NavigatorState>(find.byType(Navigator).first).pushNamed(AppRoutes.profile);
  await tester.pumpAndSettle();
  return _Setup(app, profiles, gate, source);
}

Finder _field(String label) => find.widgetWithText(TextFormField, label);

void main() {
  testWidgets('invalid WhatsApp shows the country-code line and saves nothing', (tester) async {
    final s = await _open(tester);

    await tester.enterText(_field('Name'), 'Mona');
    await tester.enterText(_field('WhatsApp'), '12345');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();

    expect(find.text(_phoneHelp), findsOneWidget);
    expect(s.profiles[s.uid]?.whatsapp, isNull);
  });

  testWidgets('a valid profile saves, normalized, and says so', (tester) async {
    final s = await _open(tester);

    await tester.enterText(_field('Name'), 'Mona');
    await tester.enterText(_field('WhatsApp'), '010 1234 5678');
    await tester.enterText(_field('Instagram'), '@mona.lifts');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();

    final saved = s.profiles[s.uid]!;
    expect(saved.name, 'Mona');
    expect(saved.whatsapp, '+201012345678');
    expect(saved.instagram, 'mona.lifts');
    expect(find.text('Profile saved'), findsOneWidget);
  });

  testWidgets('the name is required', (tester) async {
    final s = await _open(tester, prefs: {SettingsController.displayNameKey: ''});
    await tester.enterText(_field('Name'), '  ');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();

    expect(find.text('Enter your name.'), findsOneWidget);
    expect(s.profiles[s.uid], isNull, reason: 'nothing was written');
  });

  testWidgets('bio and gym fields show only when CoachGate is on', (tester) async {
    await _open(tester);
    expect(_field('Gym'), findsNothing);
    expect(_field('About you'), findsNothing);
  });

  testWidgets('bio and gym show with the gate on, and save', (tester) async {
    final s = await _open(tester, coach: true);
    expect(_field('Gym'), findsOneWidget);
    expect(_field('About you'), findsOneWidget);

    await tester.enterText(_field('Name'), 'Mona');
    await tester.enterText(_field('Gym'), 'Iron');
    await tester.enterText(_field('About you'), 'Strength coach');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();

    expect(s.profiles[s.uid]!.gym, 'Iron');
    expect(s.profiles[s.uid]!.bio, 'Strength coach');
  });

  testWidgets('saving with the gate off keeps a stored bio and gym', (tester) async {
    final s = await _open(tester);
    await s.profiles.save(PublicProfileFixture.withAbout(s.uid));
    await tester.pumpAndSettle();

    await tester.enterText(_field('Name'), 'Mona B');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();

    expect(s.profiles[s.uid]!.name, 'Mona B');
    expect(s.profiles[s.uid]!.gym, 'Iron');
    expect(s.profiles[s.uid]!.bio, 'Strength coach');
  });

  testWidgets('offline save shows the line and keeps what was typed', (tester) async {
    final s = await _open(tester);
    s.profiles.offline = true;

    await tester.enterText(_field('Name'), 'Mona');
    await tester.enterText(_field('Phone'), '+201012345678');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();

    expect(find.textContaining("Couldn't save your profile"), findsOneWidget);
    expect(find.text('+201012345678'), findsOneWidget);
    expect(find.text('Profile saved'), findsNothing);
  });

  testWidgets('Remove photo shows only with a photo', (tester) async {
    final s = await _open(tester);
    expect(find.text('Change photo'), findsOneWidget);
    expect(find.text('Remove photo'), findsNothing);

    await s.profiles.save(PublicProfileFixture.withAbout(s.uid).copyWith(photoVersion: 7));
    await tester.pumpAndSettle();
    expect(find.text('Remove photo'), findsOneWidget);

    await tester.tap(find.text('Remove photo'));
    await tester.pumpAndSettle();
    expect(s.profiles[s.uid]!.photoVersion, isNull);
    expect(find.text('Remove photo'), findsNothing);
  });

  testWidgets('Arabic: the phone field is LTR', (tester) async {
    await _open(tester, prefs: {SettingsController.languageKey: 'arabic'});
    expect(L10n.isArabic, isTrue);

    for (final label in ['WhatsApp', 'Phone', 'Instagram']) {
      final field = find.descendant(of: find.widgetWithText(TextFormField, tr(label)), matching: find.byType(TextField));
      expect(tester.widget<TextField>(field).textDirection, TextDirection.ltr, reason: label);
    }
    expect(Directionality.of(tester.element(find.byType(TextField).first)), TextDirection.rtl);
  });

  testWidgets('Back up & sync has a Profile row that opens it, first', (tester) async {
    final app = await pumpApp(tester);
    app.auth.addAccount(email: 'mona@example.com', password: 'secret123');
    app.auth.signInAs('mona@example.com');
    await tester.pumpAndSettle();
    final nav = tester.state<NavigatorState>(find.byType(Navigator).first);
    nav.push(AccountScreen.route(controller: app.account));
    await tester.pumpAndSettle();

    final row = find.widgetWithText(GlassPanel, 'Profile');
    expect(row, findsOneWidget);
    expect(tester.getTopLeft(row).dy, lessThan(tester.getTopLeft(find.text('mona@example.com').first).dy));
    await tester.tap(row);
    await tester.pumpAndSettle();
    expect(find.byType(ProfileScreen), findsOneWidget);
  });

  testWidgets('signed out, the route asks to sign in', (tester) async {
    final app = await pumpApp(tester);
    tester.state<NavigatorState>(find.byType(Navigator).first).pushNamed(AppRoutes.profile);
    await tester.pumpAndSettle();
    expect(app.account.isSignedIn, isFalse);
    expect(find.text('Sign in to continue.'), findsOneWidget);
  });
}

abstract final class PublicProfileFixture {
  static PublicProfile withAbout(String uid) => PublicProfile(uid: uid, name: 'Mona', gym: 'Iron', bio: 'Strength coach');
}
