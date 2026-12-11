// Settings › Account › Clients and the invite sheet (coach-1 T12): the list,
// removing, and the code, QR, Share and Copy.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:workout_tracker/app_routes.dart';
import 'package:workout_tracker/l10n/l10n.dart';
import 'package:workout_tracker/models/program.dart';
import 'package:workout_tracker/models/public_profile.dart';
import 'package:workout_tracker/models/routine.dart';
import 'package:workout_tracker/models/workout_session.dart';
import 'package:workout_tracker/screens/coach/clients_screen.dart';
import 'package:workout_tracker/screens/coach/invite_sheet.dart';
import 'package:provider/provider.dart';
import 'package:workout_tracker/services/cloud/coach_links.dart';
import 'package:workout_tracker/services/cloud/sync_schema.dart';
import 'package:workout_tracker/services/push/push_messaging.dart';
import 'package:workout_tracker/state/coach_streams.dart';
import 'package:workout_tracker/state/settings_controller.dart';
import 'package:workout_tracker/widgets/contact_buttons.dart';
import 'package:workout_tracker/widgets/glass_nav_bar.dart';
import 'package:workout_tracker/widgets/profile_avatar.dart';

import '../../cloud/client_data_test.dart' show pushed;
import '../../support/harness.dart' show FakeClock;
import 'coach_rig.dart';

Future<void> _open(WidgetTester tester) async {
  tester.state<NavigatorState>(find.byType(Navigator).first).pushNamed(AppRoutes.clients);
  await tester.pumpAndSettle();
}

// Wednesday 4 November 2026, noon.
final _now = DateTime(2026, 11, 4, 12);

Map<String, Object?> _workout(String id, DateTime at) => pushed(
  SyncEntity.session,
  WorkoutSession(id: id, date: at, durationSeconds: 3600, finishedAt: at.add(const Duration(hours: 1)), deviceId: 'p').toMap(),
);

Map<String, Object?> _program(String template) => pushed(
  SyncEntity.program,
  Program(id: 'p1', templateId: template, name: 'Plan', startedAt: DateTime(2026, 10, 1)).toMap(),
);

final _code = RegExp(r'^[A-Z0-9]{4}-[A-Z0-9]{4}$');

/// The OS prompts shown so far.
List<String> _asks(FakePushMessaging push) => push.log.where((e) => e == 'requestPermission').toList();

Finder _barTab(String label) => find.descendant(of: find.byType(GlassNavBar), matching: find.text(label));

void main() {
  testWidgets('a coach gets Clients as a 4th tab once they have a client, and loses it with the last', (tester) async {
    final r = await CoachRig.open(tester);
    expect(_barTab('Clients'), findsNothing);

    await r.client('mona', name: 'Mona');
    await tester.pumpAndSettle();
    expect(tester.widget<GlassNavBar>(find.byType(GlassNavBar)).items.length, 4);
    await tester.tap(_barTab('Clients'));
    await tester.pumpAndSettle();
    expect(find.byType(ClientsScreen), findsOneWidget);
    expect(find.text('Mona'), findsOneWidget);
    expect(find.byTooltip('Invite a client'), findsOneWidget);

    // Removing the last one takes the tab away: back on Home.
    await tester.tap(find.byTooltip('More for Mona'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Remove'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Remove').last);
    await tester.pumpAndSettle();
    expect(_barTab('Clients'), findsNothing);
    expect(find.byType(ClientsScreen), findsNothing);
    expect(tester.widget<GlassNavBar>(find.byType(GlassNavBar)).index, 0);
  });

  testWidgets('empty shows "Invite your first client"', (tester) async {
    await CoachRig.open(tester);
    await _open(tester);

    expect(find.byType(ClientsScreen), findsOneWidget);
    expect(find.text('Invite your first client'), findsOneWidget);
    expect(find.text('Invite'), findsWidgets);
  });

  testWidgets('shows progress, not the empty state, until the list is known', (tester) async {
    await CoachRig.open(tester);
    tester.state<NavigatorState>(find.byType(Navigator).first).push(MaterialPageRoute<void>(
      builder: (_) => Provider<List<ClientSummary>?>.value(value: null, child: const ClientsScreen()),
    ));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    expect(find.text('Invite your first client'), findsNothing);
  });

  testWidgets('rows show avatar, name and "Since Nov 3"', (tester) async {
    final r = await CoachRig.open(tester);
    await r.client('mona', name: 'Mona', phone: '+201012345678');
    await r.client('sam');
    await _open(tester);

    expect(find.byType(ProfileAvatar), findsNWidgets(2));
    expect(find.text('Mona'), findsOneWidget);
    expect(find.text('Lifter'), findsOneWidget);
    expect(find.text('Since Nov 3'), findsNWidgets(2));
    expect(find.byType(ContactButtons), findsOneWidget);
    expect(find.text('Invite your first client'), findsNothing);
  });

  testWidgets('Arabic dates use Arabic month names', (tester) async {
    final r = await CoachRig.open(tester, prefs: {SettingsController.languageKey: 'arabic'});
    await r.client('mona', name: 'Mona');
    await _open(tester);

    expect(L10n.isArabic, isTrue);
    expect(find.textContaining('نوفمبر'), findsOneWidget);
    expect(find.textContaining('منذ'), findsOneWidget);
  });

  testWidgets('a new client appears live', (tester) async {
    final r = await CoachRig.open(tester);
    await _open(tester);
    expect(find.text('Mona'), findsNothing);

    await r.client('mona', name: 'Mona');
    await tester.pumpAndSettle();

    expect(find.text('Mona'), findsOneWidget);
    expect(find.text('Invite your first client'), findsNothing);
  });

  group('the week line', () {
    testWidgets('the row shows "2/4 workouts this week · Last workout Yesterday"', (tester) async {
      await FakeClock(_now).run(() async {
        final r = await CoachRig.open(tester);
        await r.client('mona', name: 'Mona');
        r.app.remote
          ..seed('mona', 'sessions', 'a', _workout('a', DateTime(2026, 11, 2, 18)))
          ..seed('mona', 'sessions', 'b', _workout('b', DateTime(2026, 11, 3, 18)))
          ..seed('mona', 'programs', 'p1', _program('custom:4'));
        await _open(tester);

        expect(find.text('2/4 workouts this week · Last workout Yesterday'), findsOneWidget);
      });
    });

    testWidgets('a new finished workout updates the line live', (tester) async {
      await FakeClock(_now).run(() async {
        final r = await CoachRig.open(tester);
        await r.client('mona', name: 'Mona');
        r.app.remote.seed('mona', 'sessions', 'a', _workout('a', DateTime(2026, 11, 2, 18)));
        await _open(tester);
        expect(find.text('1 workout this week · Last workout Monday'), findsOneWidget);

        r.app.remote.seed('mona', 'sessions', 'b', _workout('b', DateTime(2026, 11, 4, 9)));
        await tester.pumpAndSettle();

        expect(find.text('2 workouts this week · Last workout Today'), findsOneWidget);
      });
    });

    testWidgets("the row reads this week, not the client's whole history, with one listener", (tester) async {
      await FakeClock(_now).run(() async {
        final r = await CoachRig.open(tester);
        await r.client('mona', name: 'Mona');
        final remote = r.app.remote;
        // A year of training before this week, and an old finished program.
        for (var i = 0; i < 150; i++) {
          final at = DateTime(2025, 11, 1).add(Duration(days: i * 2));
          remote.seed('mona', 'sessions', 'old$i', _workout('old$i', at));
        }
        remote
          ..seed('mona', 'programs', 'p0', pushed(
            SyncEntity.program,
            Program(id: 'p0', templateId: 'custom:3', name: 'Old', startedAt: DateTime(2025, 11, 1), archivedAt: DateTime(2026, 3, 1)).toMap(),
          ))
          ..seed('mona', 'sessions', 'a', _workout('a', DateTime(2026, 11, 2, 18)))
          ..seed('mona', 'sessions', 'b', _workout('b', DateTime(2026, 11, 3, 18)))
          ..seed('mona', 'programs', 'p1', _program('custom:4'));
        final before = remote.reads;
        remote.queriesBy.clear();
        await _open(tester);

        expect(find.text('2/4 workouts this week · Last workout Yesterday'), findsOneWidget);
        expect(remote.reads - before, lessThan(15), reason: 'a bounded read, not 150 old sessions');
        expect(remote.queriesBy.keys, isNot(contains('sets')));
        expect(remote.newestListeners('mona', 'sessions'), 1);
        expect(remote.newestListeners('mona', 'programs'), 0);
        expect(remote.newestListeners('mona', 'routines'), 0);
      });
    });

    testWidgets('Last workout from an earlier week skips unfinished and deleted ones; a program without a '
        'days-a-week counts its days', (tester) async {
      await FakeClock(_now).run(() async {
        final r = await CoachRig.open(tester);
        await r.client('mona', name: 'Mona');
        final remote = r.app.remote;
        for (var i = 0; i < 20; i++) {
          remote.seed('mona', 'sessions', 'old$i', _workout('old$i', DateTime(2026, 9, 1 + i, 18)));
        }
        remote.seed('mona', 'sessions', 'last', _workout('last', DateTime(2026, 10, 20, 18)));
        // Newer than it: one deleted, one never finished, one tombstone.
        for (var i = 0; i < 6; i++) {
          remote.seed('mona', 'sessions', 'gone$i', pushed(
            SyncEntity.session,
            WorkoutSession(
              id: 'gone$i',
              date: DateTime(2026, 10, 21 + i, 18),
              durationSeconds: 60,
              finishedAt: DateTime(2026, 10, 21 + i, 19),
              deletedAt: DateTime(2026, 10, 22 + i),
              deviceId: 'p',
            ).toMap(),
          ));
        }
        remote
          ..seed('mona', 'sessions', 'open', pushed(
            SyncEntity.session,
            WorkoutSession(id: 'open', date: DateTime(2026, 10, 28, 18), durationSeconds: 0, deviceId: 'p').toMap(),
          ))
          ..seed('mona', 'sessions', 'tomb', {'updatedAt': 2, 'deviceId': 'p', 'deleted': true})
          ..seed('mona', 'programs', 'p1', _program('custom'));
        for (var d = 1; d <= 3; d++) {
          remote.seed('mona', 'routines', 'd$d', pushed(
            SyncEntity.routine,
            Routine(id: 'd$d', name: 'Day $d', createdAt: DateTime(2026, 10, 1), programId: 'p1', programDay: d).toMap(),
          ));
        }
        remote.seed('mona', 'routines', 'other', pushed(
          SyncEntity.routine,
          Routine(id: 'other', name: 'Mine', createdAt: DateTime(2026, 10, 1)).toMap(),
        ));
        await _open(tester);

        expect(find.text('0/3 workouts this week · Last workout Oct 20'), findsOneWidget);
      });
    });

    testWidgets('a client with no finished workout says "No workouts yet"', (tester) async {
      await FakeClock(_now).run(() async {
        final r = await CoachRig.open(tester);
        await r.client('mona', name: 'Mona');
        await _open(tester);

        expect(find.text('No workouts yet'), findsOneWidget);
      });
    });

    testWidgets('Arabic at text scale 2.0 on 320×568: the row doesn\'t overflow', (tester) async {
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await FakeClock(_now).run(() async {
        final r = await CoachRig.open(
          tester,
          size: const Size(320, 568),
          prefs: {SettingsController.languageKey: 'arabic'},
        );
        await r.client('mona', name: 'Mona', phone: '+201012345678');
        r.app.remote
          ..seed('mona', 'sessions', 'b', _workout('b', DateTime(2026, 11, 3, 18)))
          ..seed('mona', 'programs', 'p1', _program('custom:4'));
        await _open(tester);

        expect(L10n.isArabic, isTrue);
        expect(find.textContaining('هذا الأسبوع'), findsOneWidget);
        expect(find.textContaining('أمس'), findsOneWidget);
        expect(tester.takeException(), isNull);
      });
    });
  });

  group('Remove', () {
    testWidgets('asks to confirm then the row disappears', (tester) async {
      final r = await CoachRig.open(tester);
      final link = await r.client('mona', name: 'Mona');
      await _open(tester);

      await tester.tap(find.byTooltip('More for Mona'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Remove').last);
      await tester.pumpAndSettle();
      expect(find.text('Remove Mona?'), findsOneWidget);
      expect(find.text('They keep everything they logged; you stop seeing it.'), findsOneWidget);
      expect(r.links[link.id]!.active, isTrue);

      await tester.tap(find.text('Remove').last);
      await tester.pumpAndSettle();

      expect(find.text('Mona'), findsNothing);
      expect(r.links[link.id]!.active, isFalse);
      expect(find.text('Invite your first client'), findsOneWidget);
    });

    testWidgets('a removed client who accepts again reappears with Clients still open', (tester) async {
      final r = await CoachRig.open(tester);
      await r.client('mona', name: 'Mona');
      await _open(tester);

      await tester.tap(find.byTooltip('More for Mona'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Remove').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Remove').last);
      await tester.pumpAndSettle();
      expect(find.text('Mona'), findsNothing);

      // Same document id, active again.
      await r.client('mona', name: 'Mona');
      await tester.pumpAndSettle();

      expect(find.text('Mona'), findsOneWidget);
    });

    testWidgets('Remove is off while another remove is running', (tester) async {
      final gate = Completer<void>();
      final r = await CoachRig.open(tester, apiBuilder: ({required links, required profiles, required uid, maxClients = 50}) =>
          _SlowEnd(gate.future, links: links, profiles: profiles, uid: uid, maxClients: maxClients));
      await r.client('mona', name: 'Mona');
      await r.client('sam', name: 'Sam');
      await _open(tester);

      await tester.tap(find.byTooltip('More for Mona'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Remove').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Remove').last);
      await tester.pump();

      final menus = tester.widgetList<PopupMenuButton<Object?>>(find.byWidgetPredicate((w) => w is PopupMenuButton));
      expect(menus, isNotEmpty);
      expect(menus.every((m) => !m.enabled), isTrue);

      gate.complete();
      await tester.pumpAndSettle();
      expect(find.text('Something went wrong. Try again.'), findsNothing);
      expect(find.text('Sam'), findsOneWidget);
    });

    testWidgets('Cancel keeps the row', (tester) async {
      final r = await CoachRig.open(tester);
      final link = await r.client('mona', name: 'Mona');
      await _open(tester);

      await tester.tap(find.byTooltip('More for Mona'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Remove').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();

      expect(find.text('Mona'), findsOneWidget);
      expect(r.links[link.id]!.active, isTrue);
    });

    testWidgets('offline brings the row back with a line', (tester) async {
      final r = await CoachRig.open(tester);
      await r.client('mona', name: 'Mona');
      await _open(tester);
      r.api.offline = true;

      await tester.tap(find.byTooltip('More for Mona'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Remove').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Remove').last);
      await tester.pumpAndSettle();

      expect(find.text('Mona'), findsOneWidget);
      expect(find.text("You're offline. Connect and try again."), findsOneWidget);
    });
  });

  testWidgets('the off line shows only while notifications are denied', (tester) async {
    final r = await CoachRig.open(tester);
    const line = "Notifications are off for AGAIN, so you won't hear when a client accepts or finishes a workout.";
    await _open(tester);
    expect(find.text(line), findsNothing);

    (r.app.push as FakePushMessaging).state = PushPermission.denied;
    tester.state<NavigatorState>(find.byType(Navigator).first).pop();
    await tester.pumpAndSettle();
    await _open(tester);
    expect(find.text(line), findsOneWidget);
    expect(find.text('Turn on'), findsOneWidget);
    await tester.tap(find.text('Turn on'));
    await tester.pump();
    expect(r.app.alerts.settingsOpened, 1);
  });

  group('invite sheet', () {
    Future<void> openSheet(WidgetTester tester) async {
      await tester.tap(find.descendant(of: find.byType(AppBar), matching: find.byType(IconButton)).last);
      await tester.pumpAndSettle();
    }

    testWidgets('shows XXXX-XXXX, a QR of the link, Share and Copy', (tester) async {
      await CoachRig.open(tester);
      await _open(tester);
      await openSheet(tester);

      expect(find.byType(InviteSheet), findsOneWidget);
      final code = tester.widget<Text>(find.byKey(InviteSheet.codeKey)).data!;
      expect(code, matches(_code));
      final qr = tester.widget<QrImageView>(find.byType(QrImageView));
      // The data is private to the widget; the Share test checks the link itself.
      expect(qr.backgroundColor, Colors.white);
      expect(find.bySemanticsLabel('QR code for your invite link'), findsOneWidget);
      expect(find.textContaining('Expires'), findsOneWidget);
      expect(find.text('Share'), findsOneWidget);
      expect(find.text('Copy'), findsOneWidget);
    });

    testWidgets('opening the invite sheet asks once, the second time not', (tester) async {
      final r = await CoachRig.open(tester);
      final push = r.app.push as FakePushMessaging;
      await _open(tester);
      expect(_asks(push), isEmpty, reason: 'the Clients page alone asks nothing');

      await openSheet(tester);
      expect(find.byType(InviteSheet), findsOneWidget);
      expect(_asks(push), ['requestPermission']);

      await tester.tapAt(const Offset(10, 10));
      await tester.pumpAndSettle();
      expect(find.byType(InviteSheet), findsNothing);
      await openSheet(tester);
      expect(find.byType(InviteSheet), findsOneWidget);
      expect(_asks(push), ['requestPermission']);
    });

    testWidgets('Share sends the link and code as text', (tester) async {
      final r = await CoachRig.open(tester);
      await _open(tester);
      await openSheet(tester);
      final code = tester.widget<Text>(find.byKey(InviteSheet.codeKey)).data!;

      await tester.tap(find.text('Share'));
      await tester.pumpAndSettle();

      // With when the code stops working: the date the sheet shows.
      final expires = tester.widget<Text>(find.textContaining('Expires ')).data!.substring('Expires '.length);
      expect(r.app.sharer.sharedText, [
        'Join me on AGAIN: https://againgym.web.app/c/${code.replaceAll('-', '')} (code $code, expires $expires)',
      ]);
    });

    testWidgets('Copy puts the same text on the clipboard and says Copied', (tester) async {
      await CoachRig.open(tester);
      String? copied;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') copied = (call.arguments as Map)['text'] as String?;
        return null;
      });
      addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));
      await _open(tester);
      await openSheet(tester);
      final code = tester.widget<Text>(find.byKey(InviteSheet.codeKey)).data!;

      await tester.tap(find.text('Copy'));
      await tester.pump();

      expect(copied, contains(code));
      expect(find.text('Copied'), findsOneWidget);
      expect(find.byIcon(Icons.check_rounded), findsOneWidget);
      expect(find.byType(SnackBar), findsNothing);
      await tester.pump(const Duration(seconds: 2));
      expect(find.text('Copied'), findsNothing);
      expect(find.text('Copy'), findsOneWidget);
      await tester.pumpAndSettle();
    });

    testWidgets('offline shows a line and Try again, which makes the invite', (tester) async {
      final r = await CoachRig.open(tester);
      r.api.offline = true;
      await _open(tester);
      await openSheet(tester);

      expect(find.text("You're offline. Connect and try again."), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(find.byType(QrImageView), findsNothing);

      r.api.offline = false;
      await tester.tap(find.text('Try again'));
      await tester.pumpAndSettle();

      expect(find.byType(QrImageView), findsOneWidget);
      expect(find.text("You're offline. Connect and try again."), findsNothing);
    });

    testWidgets('20 unused invites says so', (tester) async {
      final r = await CoachRig.open(tester);
      for (var i = 0; i < FakeCoachApi.maxUnusedInvites; i++) {
        await r.api.createInvite();
      }
      await _open(tester);
      await openSheet(tester);

      expect(find.text('You have 20 unused invites. Use or wait for one to expire.'), findsOneWidget);
    });

    testWidgets('Arabic at text scale 2.0 on 320×568: code on one LTR line', (tester) async {
      tester.platformDispatcher.textScaleFactorTestValue = 2.0;
      addTearDown(tester.platformDispatcher.clearAllTestValues);
      final r = await CoachRig.open(tester, size: const Size(320, 568), prefs: {SettingsController.languageKey: 'arabic'});
      await _open(tester);
      await openSheet(tester);

      expect(tester.takeException(), isNull);
      expect(L10n.isArabic, isTrue);
      final shown = find.byKey(InviteSheet.codeKey);
      expect(shown, findsOneWidget);
      final text = tester.widget<Text>(shown);
      expect(text.textDirection, TextDirection.ltr);
      expect(text.data, matches(_code));
      expect(text.maxLines, 1);
      // One line: not taller than two line-heights of its own style.
      expect(tester.getSize(shown).height, lessThan(text.style!.fontSize! * 2 * 2));
      expect(find.text('مشاركة'), findsOneWidget);
      // The code and QR are in view; Share is one scroll of the sheet away and works.
      expect(tester.getRect(shown).bottom, lessThanOrEqualTo(568));
      await tester.ensureVisible(find.text('مشاركة'));
      await tester.pumpAndSettle();
      expect(tester.getRect(find.text('مشاركة')).bottom, lessThanOrEqualTo(568));
      await tester.tap(find.text('مشاركة'));
      await tester.pumpAndSettle();
      expect(r.app.sharer.sharedText, hasLength(1));
    });
  });

  testWidgets('Stop being a coach is blocked with clients, and turns off when empty', (tester) async {
    final r = await CoachRig.open(tester);
    await r.profiles.save(PublicProfile(uid: r.app.account.user!.uid, name: 'Karim', isCoach: true));
    await r.client('mona', name: 'Mona');
    await _open(tester);

    await tester.scrollUntilVisible(find.text('Stop being a coach'), 300);
    await tester.tap(find.text('Stop being a coach'));
    await tester.pumpAndSettle();
    expect(find.text('Remove clients first'), findsOneWidget);
    expect(r.profiles[r.app.account.user!.uid]!.isCoach, isTrue);

    await tester.scrollUntilVisible(find.byTooltip('More for Mona'), -300);
    await tester.tap(find.byTooltip('More for Mona'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Remove'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Remove').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Stop being a coach'));
    await tester.pumpAndSettle();
    expect(r.profiles[r.app.account.user!.uid]!.isCoach, isFalse);
  });
}

/// A server whose end call waits for [_until], so a remove stays running.
class _SlowEnd extends FakeCoachApi {
  _SlowEnd(this._until, {required super.links, required super.profiles, required super.uid, super.maxClients});
  final Future<void> _until;

  @override
  Future<void> end(String linkId) async {
    await _until;
    return super.end(linkId);
  }
}
