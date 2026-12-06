// Settings › Account's two Coach rows: once the coach switch is on, any account
// can be coached (owner, 17 Nov) and can coach (20 Nov), so both rows show.
import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/screens/settings_screen.dart';

import '../../support/navigation.dart' show openSettingsGroup;
import 'coach_rig.dart';

void main() {
  Future<void> activateBoth(WidgetTester tester) async {
    await tester.ensureVisible(find.text('Be a Client'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Be a Client'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Be a Coach'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Be a Coach'));
    await tester.pumpAndSettle();
  }

  testWidgets('on the allow-list: starts with Be a Client / Be a Coach, then Coach and Clients', (tester) async {
    await CoachRig.open(tester);
    await openSettingsGroup(tester, SettingsGroup.account);
    expect(find.text('Be a Client', skipOffstage: false), findsOneWidget);
    expect(find.text('Be a Coach', skipOffstage: false), findsOneWidget);
    await activateBoth(tester);
    expect(find.text('Link with your coach and choose what they see', skipOffstage: false), findsOneWidget);
    expect(find.text('Invite and manage the people you coach', skipOffstage: false), findsOneWidget);
  });

  testWidgets('not on it: both rows still show', (tester) async {
    final r = await CoachRig.open(tester);
    r.source.allowed.clear();
    await r.gate.refresh();
    await tester.pumpAndSettle();
    await openSettingsGroup(tester, SettingsGroup.account);
    expect(find.text('Be a Client', skipOffstage: false), findsOneWidget);
    expect(find.text('Be a Coach', skipOffstage: false), findsOneWidget);
    await activateBoth(tester);
    expect(find.text('Link with your coach and choose what they see', skipOffstage: false), findsOneWidget);
    expect(find.text('Invite and manage the people you coach', skipOffstage: false), findsOneWidget);
  });

  testWidgets('switch off: neither', (tester) async {
    final r = await CoachRig.open(tester);
    r.source.fleet = false;
    await r.gate.refresh();
    await tester.pumpAndSettle();
    await openSettingsGroup(tester, SettingsGroup.account);
    expect(find.text('Be a Client', skipOffstage: false), findsNothing);
    expect(find.text('Be a Coach', skipOffstage: false), findsNothing);
    expect(find.text('Link with your coach and choose what they see', skipOffstage: false), findsNothing);
    expect(find.text('Invite and manage the people you coach', skipOffstage: false), findsNothing);
  });
}
