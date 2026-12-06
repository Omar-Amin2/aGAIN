// The accept screen (coach-1 T11): what the coach will see, the body switch,
// and a line for each way an invite can fail.
import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:clock/clock.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/app_routes.dart';
import 'package:workout_tracker/l10n/l10n.dart';
import 'package:workout_tracker/models/coach_link.dart';
import 'package:workout_tracker/app.dart' show AppGate;
import 'package:workout_tracker/screens/coach/accept_coach_screen.dart';
import 'package:workout_tracker/screens/coach/my_coach_screen.dart';
import 'package:workout_tracker/services/cloud/coach_api.dart';
import 'package:workout_tracker/services/cloud/coach_links.dart';
import 'package:workout_tracker/services/push/push_messaging.dart';
import 'package:workout_tracker/state/settings_controller.dart';

import 'coach_rig.dart';

Future<void> _open(WidgetTester tester, String code) async {
  tester.state<NavigatorState>(find.byType(Navigator).first).pushNamed(AppRoutes.acceptCoach, arguments: {'code': code});
  await tester.pumpAndSettle();
}

const _invalid = "That isn't an AGAIN coach code. Check it with your coach.";

/// The OS prompts shown so far.
List<String> _asks(FakePushMessaging push) => push.log.where((e) => e == 'requestPermission').toList();

void main() {
  testWidgets('shows what the coach will see and the photo line', (tester) async {
    final r = await CoachRig.open(tester);
    final code = await r.invite(gym: 'Iron Works', bio: 'Strength coach');
    await _open(tester, code);

    expect(find.byType(AcceptCoachScreen), findsOneWidget);
    expect(find.text('Karim'), findsWidgets);
    expect(find.text('Iron Works'), findsOneWidget);
    expect(find.text('Strength coach'), findsOneWidget);
    expect(find.textContaining('workouts'), findsWidgets);
    expect(find.text('Photos: only the ones you choose to share'), findsOneWidget);
    expect(find.text('You can end this at any time.'), findsOneWidget);
    expect(find.text('Accept'), findsOneWidget);
    expect(find.text('Cancel'), findsOneWidget);
    // Body data is off until the lifter says so.
    expect(tester.widget<Switch>(find.byType(Switch)).value, isFalse);
  });

  testWidgets('Accept links and lands on My coach; body stays off', (tester) async {
    final r = await CoachRig.open(tester);
    await _open(tester, await r.invite());

    await tester.tap(find.text('Accept'));
    await tester.pumpAndSettle();

    final link = r.links[r.linkId]!;
    expect(link.active, isTrue);
    expect(link.shareBody, isFalse);
    expect(find.byType(AcceptCoachScreen), findsNothing);
    expect(find.text("You're now coached by Karim."), findsOneWidget);
  });

  testWidgets('Accept as the only route lands on Home, not an empty screen', (tester) async {
    final r = await CoachRig.open(tester);
    final code = await r.invite();
    final nav = tester.state<NavigatorState>(find.byType(Navigator).first);
    // A link opened the app on the accept screen, nothing under it.
    unawaited(nav.pushNamedAndRemoveUntil(AppRoutes.acceptCoach, (_) => false, arguments: {'code': code}));
    await tester.pumpAndSettle();
    expect(nav.canPop(), isFalse);

    await tester.tap(find.text('Accept'));
    await tester.pumpAndSettle();

    expect(r.links[r.linkId]!.active, isTrue);
    expect(find.byType(AcceptCoachScreen), findsNothing);
    expect(find.byType(AppGate), findsOneWidget);
    expect(find.text("You're now coached by Karim."), findsOneWidget);
  });

  testWidgets('Accept with the body switch on turns on body consent', (tester) async {
    final r = await CoachRig.open(tester);
    await _open(tester, await r.invite());

    await tester.tap(find.byType(Switch));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Accept'));
    await tester.pumpAndSettle();

    expect(r.app.account.consent!.includesBodyData, isTrue);
    expect(r.links[r.linkId]!.shareBody, isTrue);
  });

  testWidgets('accepting an invite asks once', (tester) async {
    final r = await CoachRig.open(tester);
    final push = r.app.push as FakePushMessaging;
    await _open(tester, await r.invite());
    expect(_asks(push), isEmpty, reason: 'not before the lifter has accepted');

    await tester.tap(find.text('Accept'));
    await tester.pumpAndSettle();
    expect(find.byType(AcceptCoachScreen), findsNothing);
    expect(_asks(push), ['requestPermission']);
    expect(r.app.prefs.getBool(PushMessaging.permissionAskedKey), isTrue);

    // A second coach, later: the OS has been asked.
    await r.links.endAsClient(r.linkId);
    await tester.pumpAndSettle();
    await _open(tester, await r.invite());
    await tester.tap(find.text('Accept'));
    await tester.pumpAndSettle();
    expect(r.links[r.linkId]!.active, isTrue);
    expect(_asks(push), ['requestPermission']);
  });

  testWidgets('a failed accept does not ask', (tester) async {
    final r = await CoachRig.open(tester, apiBuilder: _RefusingApi.new);
    final push = r.app.push as FakePushMessaging;
    await _open(tester, await r.invite());

    await tester.tap(find.text('Accept'));
    await tester.pumpAndSettle();
    expect(find.byType(AcceptCoachScreen), findsOneWidget);
    expect(_asks(push), isEmpty);
    expect(r.app.prefs.getBool(PushMessaging.permissionAskedKey), isNull);
  });

  testWidgets('Cancel leaves without linking', (tester) async {
    final r = await CoachRig.open(tester);
    await _open(tester, await r.invite());

    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();

    expect(find.byType(AcceptCoachScreen), findsNothing);
    expect(r.links.all, isEmpty);
  });

  group('each error code shows its line', () {
    testWidgets('a code that is not an invite', (tester) async {
      await CoachRig.open(tester);
      await _open(tester, 'https://example.com/x');
      expect(find.text(_invalid), findsOneWidget);
      expect(find.text('Accept'), findsNothing);
    });

    testWidgets('a code nobody issued', (tester) async {
      await CoachRig.open(tester);
      await _open(tester, 'ABCD-EFGH');
      expect(find.text(_invalid), findsOneWidget);
    });

    testWidgets('expired', (tester) async {
      final r = await CoachRig.open(tester);
      final code = await r.invite();
      await withClock(Clock.fixed(DateTime.now().add(const Duration(days: 8))), () => _open(tester, code));
      expect(find.text('This invite has expired. Ask your coach for a new one.'), findsOneWidget);
    });

    testWidgets('used', (tester) async {
      final r = await CoachRig.open(tester);
      final code = await r.invite();
      await r.api.accept(code, body: false);
      await r.links.endAsClient(r.linkId);
      await _open(tester, code);
      expect(find.text('This invite was already used. Ask your coach for a new one.'), findsOneWidget);
    });

    testWidgets('own code', (tester) async {
      final r = await CoachRig.open(tester);
      final code = await r.ownInvite();
      await _open(tester, code);
      // The preview is fine; accepting it is what the server refuses.
      await tester.tap(find.text('Accept'));
      await tester.pumpAndSettle();
      expect(find.text("That's your own invite."), findsOneWidget);
      expect(r.links.all, isEmpty);
    });

    testWidgets('already coached', (tester) async {
      final r = await CoachRig.open(tester);
      r.links.put(CoachLink(
        id: 'coach-9_${r.me}',
        coachUid: 'coach-9',
        clientUid: r.me,
        active: true,
        shareBody: false,
        createdAt: DateTime(2026, 11, 1),
      ));
      await _open(tester, await r.invite());
      await tester.tap(find.text('Accept'));
      await tester.pumpAndSettle();
      expect(find.text('You already have a coach. End that first in Settings › Account › Coach.'), findsOneWidget);
      // Accepting again can't work: the way to the other coach instead.
      expect(find.text('Accept'), findsNothing);
      await tester.tap(find.text('Open Coach settings'));
      await tester.pumpAndSettle();
      expect(find.byType(AcceptCoachScreen), findsNothing);
      expect(find.byType(MyCoachScreen), findsOneWidget);
    });

    testWidgets('coach full', (tester) async {
      final r = await CoachRig.open(tester, maxClients: 0);
      await _open(tester, await r.invite());
      await tester.tap(find.text('Accept'));
      await tester.pumpAndSettle();
      expect(find.text("Your coach's plan is full. Ask them to make room, then ask for a new code."), findsOneWidget);
    });

    testWidgets('offline on the preview, then Try again once back', (tester) async {
      final r = await CoachRig.open(tester);
      final code = await r.invite();
      r.api.offline = true;
      await _open(tester, code);
      expect(find.text("You're offline. Connect and try again."), findsOneWidget);
      expect(find.text('Accept'), findsNothing);

      r.api.offline = false;
      await tester.tap(find.text('Try again'));
      await tester.pumpAndSettle();
      expect(find.text('Accept'), findsOneWidget);
      expect(find.text("You're offline. Connect and try again."), findsNothing);
    });

    testWidgets('offline on Accept links nothing and offers another go', (tester) async {
      final r = await CoachRig.open(tester);
      await _open(tester, await r.invite());
      r.api.offline = true;
      await tester.tap(find.text('Accept'));
      await tester.pumpAndSettle();
      expect(find.text("You're offline. Connect and try again."), findsOneWidget);
      expect(r.links.all, isEmpty);
      expect(find.text('Accept'), findsOneWidget);
    });
  });

  testWidgets('Arabic at text scale 2.0 on 320×568: Accept reachable, code LTR', (tester) async {
    tester.platformDispatcher.textScaleFactorTestValue = 2.0;
    addTearDown(tester.platformDispatcher.clearAllTestValues);
    final r = await CoachRig.open(tester, size: const Size(320, 568), prefs: {SettingsController.languageKey: 'arabic'});
    final code = await r.invite(gym: 'Iron Works', bio: 'Strength coach for lifters who want a plan');
    await _open(tester, code);

    expect(tester.takeException(), isNull);
    expect(L10n.isArabic, isTrue);
    expect(find.text('قبول'), findsOneWidget);
    final accept = find.byKey(AcceptCoachScreen.acceptKey);
    expect(accept, findsOneWidget);
    // Reachable: on screen without scrolling the page away from it.
    final box = tester.getRect(accept);
    expect(box.top, greaterThanOrEqualTo(0));
    expect(box.bottom, lessThanOrEqualTo(568));
    await tester.tap(accept);
    await tester.pumpAndSettle();
    expect(r.links[r.linkId]!.active, isTrue);
  });

  testWidgets('the invite code reads left to right in Arabic', (tester) async {
    final r = await CoachRig.open(tester, prefs: {SettingsController.languageKey: 'arabic'});
    final code = await r.invite();
    await _open(tester, code);
    final shown = find.byKey(AcceptCoachScreen.codeKey);
    expect(shown, findsOneWidget);
    expect(tester.widget<Text>(shown).textDirection, TextDirection.ltr);
    expect(tester.widget<Text>(shown).data, code);
  });

  testWidgets('the preview\'s photo is drawn from its bytes', (tester) async {
    final r = await CoachRig.open(tester, apiBuilder: _PhotoApi.new);
    await _open(tester, await r.invite());
    expect(find.byType(Image), findsOneWidget);
    expect(tester.widget<Image>(find.byType(Image)).image, isA<MemoryImage>());
  });
}

/// A server whose preview carries the coach's photo (a 1×1 PNG).
class _PhotoApi extends FakeCoachApi {
  _PhotoApi({required super.links, required super.profiles, required super.uid, super.maxClients});

  static final _png = base64Decode(
      'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg==');

  @override
  Future<CoachPreview> preview(String code) async {
    final p = await super.preview(code);
    return CoachPreview(uid: p.uid, name: p.name, bio: p.bio, gym: p.gym, avatarJpeg: Uint8List.fromList(_png));
  }
}

/// A server that refuses every accept.
class _RefusingApi extends FakeCoachApi {
  _RefusingApi({required super.links, required super.profiles, required super.uid, super.maxClients});

  @override
  Future<String> accept(String code, {required bool body}) async =>
      throw const CoachApiException(CoachApiError.server);
}
