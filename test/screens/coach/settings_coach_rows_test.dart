// Settings › Account's two Coach rows (owner, 17 Nov): any account can be
// coached once the coach switch is on, so "Coach" shows for everyone; only an
// account on the allow-list coaches others, so "Clients" shows only for it.
import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/screens/settings_screen.dart';

import '../../support/navigation.dart' show openSettingsGroup;
import 'coach_rig.dart';

void main() {
  testWidgets('on the allow-list: Coach and Clients', (tester) async {
    await CoachRig.open(tester);
    await openSettingsGroup(tester, SettingsGroup.account);
    expect(find.text('Link with your coach and choose what they see', skipOffstage: false), findsOneWidget);
    expect(find.text('Invite and manage the people you coach', skipOffstage: false), findsOneWidget);
  });

  testWidgets('not on it: Coach only', (tester) async {
    final r = await CoachRig.open(tester);
    r.source.allowed.clear();
    await r.gate.refresh();
    await tester.pumpAndSettle();
    await openSettingsGroup(tester, SettingsGroup.account);
    expect(find.text('Link with your coach and choose what they see', skipOffstage: false), findsOneWidget);
    expect(find.text('Invite and manage the people you coach', skipOffstage: false), findsNothing);
  });

  testWidgets('switch off: neither', (tester) async {
    final r = await CoachRig.open(tester);
    r.source.fleet = false;
    await r.gate.refresh();
    await tester.pumpAndSettle();
    await openSettingsGroup(tester, SettingsGroup.account);
    expect(find.text('Link with your coach and choose what they see', skipOffstage: false), findsNothing);
    expect(find.text('Invite and manage the people you coach', skipOffstage: false), findsNothing);
  });
}
