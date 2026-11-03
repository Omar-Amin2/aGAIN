// Settings › Coach for the lifter (coach-1 T11): no coach, a coach, ending,
// and the other side ending while the screen is open.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/app_routes.dart';
import 'package:workout_tracker/models/public_profile.dart';
import 'package:workout_tracker/screens/coach/my_coach_screen.dart';
import 'package:workout_tracker/screens/settings_screen.dart';
import 'package:workout_tracker/widgets/contact_buttons.dart';
import 'package:workout_tracker/widgets/profile_avatar.dart';

import '../../support/harness.dart';
import 'coach_rig.dart';

Future<void> _open(WidgetTester tester) async {
  tester.state<NavigatorState>(find.byType(Navigator).first).pushNamed(AppRoutes.myCoach);
  await tester.pumpAndSettle();
}

Future<CoachRig> _linked(WidgetTester tester, {Size size = phoneSize, bool shareBody = false}) async {
  final r = await CoachRig.open(tester, size: size);
  await r.profiles.save(const PublicProfile(
    uid: 'coach-1',
    name: 'Karim',
    whatsapp: '+201012345678',
    phone: '+201012345678',
    instagram: 'karim.fit',
    gym: 'Iron Works',
  ));
  r.links.put(r.link(shareBody: shareBody));
  await tester.pumpAndSettle();
  return r;
}

void main() {
  testWidgets('no coach shows Scan code and Enter code', (tester) async {
    await CoachRig.open(tester);
    await _open(tester);

    expect(find.byType(MyCoachScreen), findsOneWidget);
    expect(find.text('Scan code'), findsOneWidget);
    expect(find.text('Enter code'), findsOneWidget);
    expect(find.text('End coaching'), findsNothing);
  });

  testWidgets('HasCoach shows avatar, name, contact buttons, the body switch and End coaching', (tester) async {
    await _linked(tester);
    await _open(tester);

    expect(find.byType(ProfileAvatar), findsOneWidget);
    expect(find.text('Karim'), findsWidgets);
    expect(find.text('Iron Works'), findsOneWidget);
    expect(find.byType(ContactButtons), findsOneWidget);
    expect(find.text('WhatsApp'), findsOneWidget);
    expect(find.text('Call'), findsOneWidget);
    expect(find.text('Instagram'), findsOneWidget);
    expect(find.byType(Switch), findsOneWidget);
    expect(find.text('End coaching'), findsOneWidget);
    expect(find.text('Scan code'), findsNothing);
  });

  testWidgets('the body switch turns on body consent and writes the link', (tester) async {
    final r = await _linked(tester);
    await _open(tester);
    expect(tester.widget<Switch>(find.byType(Switch)).value, isFalse);

    await tester.tap(find.byType(Switch));
    await tester.pumpAndSettle();

    expect(r.app.account.consent!.includesBodyData, isTrue);
    expect(r.links[r.linkId]!.shareBody, isTrue);
    expect(tester.widget<Switch>(find.byType(Switch)).value, isTrue);
  });

  testWidgets('End coaching asks to confirm then shows the unlinked state', (tester) async {
    final r = await _linked(tester);
    await _open(tester);

    await tester.tap(find.text('End coaching'));
    await tester.pumpAndSettle();
    // Asked first; nothing ended yet.
    expect(find.text('End coaching with Karim?'), findsOneWidget);
    expect(r.links[r.linkId]!.active, isTrue);

    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(r.links[r.linkId]!.active, isTrue);
    expect(find.text('End coaching'), findsOneWidget);

    await tester.tap(find.text('End coaching'));
    await tester.pumpAndSettle();
    await tester.tap(find.descendant(of: find.byType(Dialog), matching: find.text('End coaching')));
    await tester.pumpAndSettle();

    expect(r.links[r.linkId]!.active, isFalse);
    expect(find.text('Scan code'), findsOneWidget);
    expect(find.text('Enter code'), findsOneWidget);
  });

  testWidgets('the coach ending the link while open shows the unlinked state', (tester) async {
    final r = await _linked(tester);
    await _open(tester);
    expect(find.text('End coaching'), findsOneWidget);

    r.links.put(r.links[r.linkId]!.copyWith(active: false));
    await tester.pumpAndSettle();

    expect(find.text('Scan code'), findsOneWidget);
    expect(find.text('End coaching'), findsNothing);
    expect(find.text('Something went wrong. Try again.'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a failed listener shows a line and Try again, not a crash', (tester) async {
    final r = await _linked(tester);
    await _open(tester);

    r.links.failWatchers(StateError('permission-denied'), terminal: true);
    await tester.pump();
    await tester.pump();

    expect(find.text('Something went wrong. Try again.'), findsOneWidget);
    expect(find.text('Try again'), findsOneWidget);
    expect(tester.takeException(), isNull);
    // Let the stream's retry timer run out so the test ends clean.
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
  });

  testWidgets('a failed end keeps the link and says so', (tester) async {
    final r = await _linked(tester);
    await _open(tester);
    r.links.offline = true;

    await tester.tap(find.text('End coaching'));
    await tester.pumpAndSettle();
    await tester.tap(find.descendant(of: find.byType(Dialog), matching: find.text('End coaching')));
    await tester.pumpAndSettle();

    expect(r.links[r.linkId]!.active, isTrue);
    expect(find.text('End coaching'), findsOneWidget);
    expect(find.text('Something went wrong. Try again.'), findsOneWidget);
  });

  testWidgets('Enter code takes a typed code to the accept screen, and says when it is not one', (tester) async {
    final r = await CoachRig.open(tester);
    final code = await r.invite();
    await _open(tester);

    await tester.tap(find.text('Enter code'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'nonsense');
    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();
    expect(find.text("That isn't an AGAIN coach code. Check it with your coach."), findsOneWidget);

    await tester.enterText(find.byType(TextField), code.replaceAll('-', '').toLowerCase());
    await tester.pump();
    // Formatted as typed.
    expect(tester.widget<TextField>(find.byType(TextField)).controller!.text, code);
    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();
    expect(find.text('Accept'), findsOneWidget);
    expect(find.text('Karim'), findsWidgets);
  });

  testWidgets('Settings has a Coach row only while the switch is on', (tester) async {
    final r = await CoachRig.open(tester);
    final nav = tester.state<NavigatorState>(find.byType(Navigator).first);
    nav.push(MaterialPageRoute<void>(builder: (_) => const SettingsGroupScreen(group: SettingsGroup.account)));
    await tester.pumpAndSettle();
    expect(find.text('Coach'), findsOneWidget);

    await tester.tap(find.text('Coach'));
    await tester.pumpAndSettle();
    expect(find.byType(MyCoachScreen), findsOneWidget);
    nav.pop();
    await tester.pumpAndSettle();

    r.source.fleet = false;
    await r.gate.refresh();
    await tester.pumpAndSettle();
    expect(find.text('Coach'), findsNothing);
  });
}
