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
import 'package:workout_tracker/models/workout_session.dart';
import 'package:workout_tracker/screens/coach/clients_screen.dart';
import 'package:workout_tracker/screens/coach/invite_sheet.dart';
import 'package:provider/provider.dart';
import 'package:workout_tracker/services/cloud/coach_links.dart';
import 'package:workout_tracker/services/cloud/sync_schema.dart';
import 'package:workout_tracker/state/coach_streams.dart';
import 'package:workout_tracker/state/settings_controller.dart';
import 'package:workout_tracker/widgets/contact_buttons.dart';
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

void main() {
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

    testWidgets('Share sends the link and code as text', (tester) async {
      final r = await CoachRig.open(tester);
      await _open(tester);
      await openSheet(tester);
      final code = tester.widget<Text>(find.byKey(InviteSheet.codeKey)).data!;

      await tester.tap(find.text('Share'));
      await tester.pumpAndSettle();

      expect(r.app.sharer.sharedText, [
        'Join me on AGAIN: https://againgym.web.app/c/${code.replaceAll('-', '')} (code $code)',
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
