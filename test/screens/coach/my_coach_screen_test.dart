// Settings › Account › Coach for the lifter (coach-1 T11): no coach, a coach, ending,
// and the other side ending while the screen is open.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/app_routes.dart';
import 'package:workout_tracker/models/public_profile.dart';
import 'package:workout_tracker/screens/coach/my_coach_screen.dart';
import 'package:workout_tracker/screens/settings_screen.dart';
import 'package:workout_tracker/services/push/push_messaging.dart';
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

  testWidgets('the off line shows with a coach, only while notifications are denied', (tester) async {
    final r = await _linked(tester);
    const line = "Notifications are off for AGAIN, so you won't hear when your coach sends you something.";
    await _open(tester);
    expect(find.text(line), findsNothing);

    (r.app.push as FakePushMessaging).state = PushPermission.denied;
    tester.state<NavigatorState>(find.byType(Navigator).first).pop();
    await tester.pumpAndSettle();
    await _open(tester);
    expect(find.text(line), findsOneWidget);
    await tester.tap(find.text('Turn on'));
    await tester.pump();
    expect(r.app.alerts.settingsOpened, 1);
  });

  testWidgets('no coach: no off line', (tester) async {
    final r = await CoachRig.open(tester);
    (r.app.push as FakePushMessaging).state = PushPermission.denied;
    await _open(tester);
    expect(find.text('Turn on'), findsNothing);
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
    // Ended here: no notice about it.
    expect(find.text('Coaching with Karim has ended.'), findsNothing);
  });

  testWidgets('the coach ending it shows a notice once', (tester) async {
    final r = await _linked(tester);
    await _open(tester);

    r.links.put(r.links[r.linkId]!.copyWith(active: false, endedAt: DateTime(2026, 11, 20)));
    await tester.pumpAndSettle();

    expect(find.text('Scan code'), findsOneWidget);
    expect(find.text('Coaching with Karim has ended.'), findsOneWidget);
  });

  testWidgets('linking the same coach again after End shows the coach, not "no coach"', (tester) async {
    final r = await _linked(tester);
    await _open(tester);

    await tester.tap(find.text('End coaching'));
    await tester.pumpAndSettle();
    await tester.tap(find.descendant(of: find.byType(Dialog), matching: find.text('End coaching')));
    await tester.pumpAndSettle();
    expect(find.text('Scan code'), findsOneWidget);

    // The same coach invites again: the server reactivates the same document.
    final code = await r.invite();
    await r.api.accept(code, body: false);
    await tester.pumpAndSettle();

    expect(find.text('End coaching'), findsOneWidget);
    expect(find.text('Scan code'), findsNothing);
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
    r.links.failWrites = true;

    await tester.tap(find.text('End coaching'));
    await tester.pumpAndSettle();
    await tester.tap(find.descendant(of: find.byType(Dialog), matching: find.text('End coaching')));
    await tester.pumpAndSettle();

    expect(r.links[r.linkId]!.active, isTrue);
    expect(find.text('End coaching'), findsOneWidget);
    expect(find.text('Something went wrong. Try again.'), findsOneWidget);
  });

  testWidgets('offline, the switch stays usable and End shows the unlinked state', (tester) async {
    final r = await _linked(tester);
    await _open(tester);
    r.links.offline = true;

    await tester.tap(find.byType(Switch));
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();
    expect(tester.widget<Switch>(find.byType(Switch)).value, isTrue);
    expect(tester.widget<Switch>(find.byType(Switch)).onChanged, isNotNull);

    await tester.tap(find.text('End coaching'));
    await tester.pumpAndSettle();
    await tester.tap(find.descendant(of: find.byType(Dialog), matching: find.text('End coaching')));
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();
    expect(find.text('Scan code'), findsOneWidget);
    expect(find.text('Something went wrong. Try again.'), findsNothing);
  });

  for (final restoreFirst in [true, false]) {
    testWidgets(
        'an End refused after reconnecting shows the link again with the error '
        '(${restoreFirst ? 'link first' : 'error first'})', (tester) async {
      final r = await _linked(tester);
      await _open(tester);
      r.links.offline = true;

      await tester.tap(find.text('End coaching'));
      await tester.pumpAndSettle();
      await tester.tap(find.descendant(of: find.byType(Dialog), matching: find.text('End coaching')));
      await tester.pump(const Duration(seconds: 2));
      await tester.pumpAndSettle();
      expect(find.text('Scan code'), findsOneWidget);

      r.links.reconnect(rejectWith: StateError('permission-denied'), restoreFirst: restoreFirst);
      await tester.pumpAndSettle();

      expect(r.links[r.linkId]!.active, isTrue);
      expect(find.text('Scan code'), findsNothing);
      expect(find.text('End coaching'), findsOneWidget);
      expect(find.text('Something went wrong. Try again.'), findsOneWidget);
    });
  }

  testWidgets('typing a code keeps the cursor, and backspace after the dash takes the letter before it',
      (tester) async {
    final f = CodeFormatter();
    var v = f.formatEditUpdate(TextEditingValue.empty,
        const TextEditingValue(text: 'abcdefgh', selection: TextSelection.collapsed(offset: 8)));
    expect(v.text, 'ABCD-EFGH');
    // A letter typed in the middle: the cursor stays after it.
    v = f.formatEditUpdate(
        v, const TextEditingValue(text: 'ABXCD-EFGH', selection: TextSelection.collapsed(offset: 3)));
    expect(v.text, 'ABXC-DEFG');
    expect(v.selection.baseOffset, 3);
    // Backspace right after the dash.
    final old = const TextEditingValue(text: 'ABCD-EFGH', selection: TextSelection.collapsed(offset: 5));
    v = f.formatEditUpdate(
        old, const TextEditingValue(text: 'ABCDEFGH', selection: TextSelection.collapsed(offset: 4)));
    expect(v.text, 'ABCE-FGH');
    expect(v.selection.baseOffset, 3);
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
  }, variant: TargetPlatformVariant({TargetPlatform.android, TargetPlatform.iOS}));

  testWidgets('Settings has a Coach row only while the switch is on', (tester) async {
    final r = await CoachRig.open(tester);
    final nav = tester.state<NavigatorState>(find.byType(Navigator).first);
    nav.push(MaterialPageRoute<void>(builder: (_) => const SettingsGroupScreen(group: SettingsGroup.account)));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Be a Client'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Be a Client'));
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

  testWidgets('Stop being a client is blocked while linked, and works once unlinked', (tester) async {
    final r = await _linked(tester);
    final me = r.app.account.user!.uid;
    await r.profiles.save(PublicProfile(uid: me, name: 'Mona', isClient: true));
    await _open(tester);

    await tester.scrollUntilVisible(find.text('Stop being a client'), 300);
    await tester.tap(find.text('Stop being a client'));
    await tester.pumpAndSettle();
    expect(find.text('End coaching first'), findsOneWidget);
    expect(r.profiles[me]!.isClient, isTrue);

    await tester.tap(find.text('End coaching'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('End coaching').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Stop being a client'));
    await tester.pumpAndSettle();
    expect(r.profiles[me]!.isClient, isFalse);
  });
}
