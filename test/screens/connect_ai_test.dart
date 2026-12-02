// Plan with AI › Connect an app (owner, 12 Oct; moved out of Settings ›
// Your data and made shorter, 18 Oct): the MCP server's address, the steps
// for the AI app picked, and a pairing code asked for by itself with the
// lifter's ID token, renewed when it runs out. McpConnect.enabled can hide
// it, leaving Copy & paste. Connecting is Pro (owner, 18 Oct): free for
// now until Pro is on sale, then with Pro, checked by the server too
// (functions/test/pro.test.ts).
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:workout_tracker/config/app_info.dart';
import 'package:workout_tracker/config/pro_features.dart';
import 'package:workout_tracker/l10n/l10n.dart';
import 'package:workout_tracker/screens/settings/account_settings_page.dart';
import 'package:workout_tracker/screens/settings/backup_data_settings_page.dart';
import 'package:workout_tracker/screens/settings_screen.dart';
import 'package:workout_tracker/services/cloud/mcp_pairing.dart';
import 'package:workout_tracker/widgets/connect_ai_sheet.dart';
import 'package:workout_tracker/widgets/glass_nav_bar.dart';
import 'package:workout_tracker/widgets/plan_with_ai.dart';
import 'package:workout_tracker/widgets/pro_gate.dart';

import '../support/harness.dart';
import '../support/navigation.dart';

void main() {
  tearDown(() => McpConnect.enabled = true);

  Future<AppHarness> signedInWithBackup(WidgetTester tester, {bool proOnSale = false}) async {
    final app = await pumpApp(tester, proOnSale: proOnSale);
    await app.account.recordConsent(bodyData: false);
    app.auth.addAccount(email: 'omar@example.com', password: 'secret123', displayName: 'Omar');
    app.auth.signInAs('omar@example.com');
    await tester.pumpAndSettle();
    return app;
  }

  void openConnect(WidgetTester tester, McpPairing pairing) =>
      showPlanWithAi(tester.element(find.byType(GlassNavBar)), way: PlanWithAiWay.connect, pairing: pairing).ignore();

  McpPairing noCalls() => McpPairing(client: MockClient((_) async => fail('no call')));

  /// Closes the sheet, so no code's renewal timer outlives the test.
  Future<void> close(WidgetTester tester) async {
    Navigator.of(tester.element(find.byType(ConnectAiPanel))).pop();
    await tester.pumpAndSettle();
  }

  test('on, now that the server is deployed (13 Oct)', () => expect(McpConnect.enabled, isTrue));

  testWidgets('switched off, Plan with AI has only Copy & paste', (tester) async {
    McpConnect.enabled = false;
    await signedInWithBackup(tester);
    showPlanWithAi(tester.element(find.byType(GlassNavBar))).ignore();
    await tester.pumpAndSettle();
    expect(find.text('Connect an app'), findsNothing);
    expect(find.text('Copy the prompt'), findsWidgets);
  });

  testWidgets('with backup on it opens on Connect an app; Settings › Backup & data no longer has it', (tester) async {
    await signedInWithBackup(tester);
    final pairing = McpPairing(client: MockClient((_) async => http.Response(jsonEncode({'code': 'K7Q2-MPX4', 'expires_in': 600}), 200)));
    showPlanWithAi(tester.element(find.byType(GlassNavBar)), pairing: pairing).ignore();
    await tester.pumpAndSettle();
    expect(find.byType(ConnectAiPanel), findsOneWidget);
    await close(tester);

    await openSettingsGroup(tester, SettingsGroup.data);
    expect(find.text('Plan with AI'), findsNothing);
    expect(find.text('Connect an AI app'), findsNothing);
  });

  testWidgets('the code comes by itself, asked for with the ID token, and the steps follow the app picked', (tester) async {
    final app = await signedInWithBackup(tester);
    final calls = <http.Request>[];
    final pairing = McpPairing(
      client: MockClient((req) async {
        calls.add(req);
        return http.Response(jsonEncode({'code': 'K7Q2-MPX4', 'expires_in': 600}), 200);
      }),
    );
    openConnect(tester, pairing);
    await tester.pumpAndSettle();
    // No "Get a code" to tap: it is there.
    expect(find.text('K7Q2-MPX4'), findsOneWidget);
    expect(find.text('Works once. A new one shows here when it runs out.'), findsOneWidget);
    expect(calls.single.url.toString(), '${McpConnect.origin}/oauth/pair');
    expect(calls.single.method, 'POST');
    expect(calls.single.headers['authorization'], 'Bearer fake-id-token-${app.account.user!.uid}');
    expect(find.text(McpConnect.serverUrl), findsOneWidget);

    // Claude first; each app's own place for connectors.
    expect(find.text('In Claude, open Settings › Connectors and tap Add custom connector.'), findsOneWidget);
    await tester.tap(find.text('ChatGPT'));
    await tester.pumpAndSettle();
    expect(find.textContaining('In ChatGPT, open Settings › Apps & Connectors'), findsOneWidget);
    await tester.tap(find.text('Other'));
    await tester.pumpAndSettle();
    expect(find.text('In your AI app, add a custom connector (it may say MCP server).'), findsOneWidget);

    // Copying says so on the button itself: a snackbar would sit behind the sheet.
    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') copied = (call.arguments as Map)['text'] as String?;
      return null;
    });
    addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));
    await tester.tap(find.text('Copy').first);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('Copied'), findsOneWidget);
    expect(copied, McpConnect.serverUrl);
    await tester.pump(const Duration(seconds: 2));
    expect(find.text('Copied'), findsNothing);

    // What to ask, ready to copy.
    await tester.ensureVisible(find.text(tr(kAiFirstAsk, [AppInfo.name])));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Copy').last);
    await tester.pump();
    expect(copied, tr(kAiFirstAsk, [AppInfo.name]));
    await tester.pump(const Duration(seconds: 2));
    await close(tester);
  });

  testWidgets('a code that runs out is replaced by a new one', (tester) async {
    await signedInWithBackup(tester);
    var n = 0;
    final pairing = McpPairing(
      client: MockClient((_) async => http.Response(jsonEncode({'code': ++n == 1 ? 'AAAA-BBBB' : 'CCCC-DDDD', 'expires_in': 600}), 200)),
    );
    openConnect(tester, pairing);
    await tester.pumpAndSettle();
    expect(find.text('AAAA-BBBB'), findsOneWidget);
    await tester.pump(const Duration(seconds: 601));
    await tester.pumpAndSettle();
    expect(find.text('AAAA-BBBB'), findsNothing);
    expect(find.text('CCCC-DDDD'), findsOneWidget);
    await close(tester);
  });

  testWidgets('with backup off it says why, asks for no code, and turns backup on from the sheet', (tester) async {
    final app = await pumpApp(tester);
    final calls = <http.Request>[];
    openConnect(tester, McpPairing(client: MockClient((req) async {
      calls.add(req);
      return http.Response(jsonEncode({'code': 'K7Q2-MPX4', 'expires_in': 600}), 200);
    })));
    await tester.pumpAndSettle();
    expect(find.textContaining('so backup has to be on'), findsOneWidget);
    expect(calls, isEmpty);

    // Backup & data opens above the sheet; back from it, the steps and the code show.
    await tester.tap(find.text('Turn on backup'));
    await tester.pumpAndSettle();
    expect(find.byType(BackupDataSettingsPage), findsOneWidget);
    await app.account.recordConsent(bodyData: false);
    app.auth.addAccount(email: 'omar@example.com', password: 'secret123');
    app.auth.signInAs('omar@example.com');
    await tester.pumpAndSettle();
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.byType(BackupDataSettingsPage), findsNothing);
    expect(find.text(McpConnect.serverUrl), findsOneWidget);
    expect(find.text('K7Q2-MPX4'), findsOneWidget);
    expect(calls, hasLength(1));
    await close(tester);
  });

  testWidgets('after a lost sign-in the button opens Account to sign in again', (tester) async {
    final app = await signedInWithBackup(tester);
    app.auth.expireSession();
    await tester.pumpAndSettle();
    openConnect(tester, noCalls());
    await tester.pumpAndSettle();
    expect(find.text('Sign in again'), findsOneWidget);
    expect(find.text('Turn on backup'), findsNothing);
    await tester.tap(find.text('Sign in again'));
    await tester.pumpAndSettle();
    expect(find.byType(AccountSettingsPage), findsOneWidget);
  });

  testWidgets("the server's refusals read as what to do, with Try again", (tester) async {
    await signedInWithBackup(tester);
    var status = 403;
    final pairing = McpPairing(client: MockClient((_) async {
      if (status == 0) throw const SocketException('offline');
      return http.Response('{"error": "x"}', status);
    }));
    openConnect(tester, pairing);
    await tester.pumpAndSettle();
    for (final (code, said, opensBackup) in [
      (403, "Your backup hasn't reached the server yet. Open Back up & sync, back up now, then try again.", true),
      (401, 'Your sign-in has expired. Sign in again, then try again.', true),
      (0, "Couldn't reach the server. Check your connection and try again.", false),
      (500, "Couldn't get a code. Try again.", false),
    ]) {
      status = code;
      // The first was asked for by itself; each next one by Try again.
      if (code != 403) {
        await tester.ensureVisible(find.text('Try again'));
        await tester.tap(find.text('Try again'));
        await tester.pumpAndSettle();
      }
      expect(find.text(said), findsOneWidget, reason: '$code');
      expect(find.text('Open Back up & sync'), opensBackup ? findsOneWidget : findsNothing, reason: '$code');
    }
    status = 403;
    await tester.tap(find.text('Try again'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Open Back up & sync'));
    await tester.pumpAndSettle();
    expect(find.byType(BackupDataSettingsPage), findsOneWidget);
  });

  // ---- Pro (owner, 18 Oct) ------------------------------------------------------

  McpPairing answering(List<int> statuses, {List<http.Request>? calls}) {
    var n = 0;
    return McpPairing(client: MockClient((req) async {
      calls?.add(req);
      final status = statuses[n < statuses.length ? n++ : statuses.length - 1];
      return status == 200
          ? http.Response(jsonEncode({'code': 'K7Q2-MPX4', 'expires_in': 600}), 200)
          : http.Response(jsonEncode({'error': status == 402 ? 'pro_required' : 'pro_unknown'}), status);
    }));
  }

  test('the server says Pro is needed (402), or that it could not check (its own 503 only)', () async {
    Future<McpPairingError?> error(int status, String body) async {
      try {
        await McpPairing(client: MockClient((_) async => http.Response(body, status))).request('t');
        return null;
      } on McpPairingException catch (e) {
        return e.error;
      }
    }

    expect(await error(402, '{"error": "pro_required"}'), McpPairingError.proRequired);
    expect(await error(503, '{"error": "pro_unknown"}'), McpPairingError.proUnknown);
    expect(await error(503, '<html>Service Unavailable</html>'), McpPairingError.other);
  });

  test('Connect an app is Pro, on the Pro screen and free for now until Pro is on sale', () {
    expect(ProFeature.aiConnect.isAvailable, isTrue);
    expect(ProFeature.aiConnect.points, contains('Copy & paste with any AI stays free'));
    expect(ProBenefit.ai.feature, ProFeature.aiConnect);
    expect(EarlyAccess.areas.map((a) => a.$1), contains('Connecting an AI app'));
  });

  testWidgets('before Pro is on sale it is free for now: the badge says so and the code comes', (tester) async {
    final app = await signedInWithBackup(tester);
    expect(app.pro.aiConnectUsable, isTrue);
    showPlanWithAi(tester.element(find.byType(GlassNavBar)), pairing: answering([200])).ignore();
    await tester.pumpAndSettle();
    expect(find.byType(ConnectAiPanel), findsOneWidget, reason: 'opens on Connect an app');
    expect(find.text('Free for now'), findsOneWidget);
    expect(find.text('K7Q2-MPX4'), findsOneWidget);
    await close(tester);
  });

  testWidgets('on sale, a free lifter: Plan with AI opens on Copy & paste; Connect an app shows what Pro adds',
      (tester) async {
    final app = await signedInWithBackup(tester, proOnSale: true);
    expect(app.pro.aiConnectUsable, isFalse);
    final calls = <http.Request>[];
    showPlanWithAi(tester.element(find.byType(GlassNavBar)), pairing: answering([402], calls: calls)).ignore();
    await tester.pumpAndSettle();
    // Copy & paste stays free.
    expect(find.byType(ConnectAiPanel), findsNothing);
    expect(find.text('Copy the prompt'), findsWidgets);

    await tester.tap(find.text('Connect an app'));
    await tester.pumpAndSettle();
    expect(calls, isEmpty, reason: 'no code without Pro');
    expect(find.text('Free for now'), findsNothing);
    expect(find.byType(ProBadge), findsWidgets);
    expect(find.byType(ProLockedPanel), findsOneWidget);
    expect(find.text('K7Q2-MPX4'), findsNothing);
    expect(find.text(McpConnect.serverUrl), findsNothing);
    expect(find.text('Copy & paste with any AI stays free'), findsOneWidget);
    expect(find.text('Try again'), findsNothing);
  });

  testWidgets('on sale with Pro, a server that has not seen the Pro yet shows Checking your Pro status… and Try again',
      (tester) async {
    final app = await signedInWithBackup(tester, proOnSale: true);
    app.billing.grantLifetime();
    await app.pro.refresh();
    await tester.pumpAndSettle();
    final calls = <http.Request>[];
    openConnect(tester, answering([402, 402, 200], calls: calls));
    await tester.pumpAndSettle();
    expect(find.byType(ProLockedPanel), findsNothing);
    expect(find.text('Checking your Pro status…'), findsOneWidget);
    expect(find.text('See what Pro adds'), findsNothing);
    expect(calls, hasLength(1), reason: 'no asking again by itself');
    await tester.ensureVisible(find.text('Try again'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Try again'));
    await tester.pumpAndSettle();
    expect(find.byType(ProLockedPanel), findsNothing);
    expect(find.text('Checking your Pro status…'), findsOneWidget);
    await tester.tap(find.text('Try again'));
    await tester.pumpAndSettle();
    expect(find.text('K7Q2-MPX4'), findsOneWidget);
    await close(tester);
  });

  testWidgets('Step 3 shows an accessible Generating pairing code… label while loading', (tester) async {
    final handle = tester.ensureSemantics();
    await signedInWithBackup(tester);
    final pending = Completer<http.Response>();
    final pairing = McpPairing(client: MockClient((_) => pending.future));
    openConnect(tester, pairing);
    await tester.pump();
    await tester.pump();
    expect(find.text('Generating pairing code…'), findsOneWidget);
    expect(find.bySemanticsLabel('Generating pairing code…'), findsOneWidget);
    pending.complete(http.Response(jsonEncode({'code': 'K7Q2-MPX4', 'expires_in': 600}), 200));
    await tester.pumpAndSettle();
    expect(find.text('Generating pairing code…'), findsNothing);
    expect(find.text('K7Q2-MPX4'), findsOneWidget);
    await close(tester);
    handle.dispose();
  });

  testWidgets('on sale: buying Pro from the panel brings the code by itself', (tester) async {
    final app = await signedInWithBackup(tester, proOnSale: true);
    final calls = <http.Request>[];
    openConnect(tester, answering([200], calls: calls));
    await tester.pumpAndSettle();
    expect(find.byType(ProLockedPanel), findsOneWidget);
    expect(calls, isEmpty);

    app.billing.grantLifetime();
    await app.pro.refresh();
    await tester.pumpAndSettle();
    expect(app.pro.isPro, isTrue);
    expect(calls, hasLength(1));
    expect(find.byType(ProLockedPanel), findsNothing);
    expect(find.text('K7Q2-MPX4'), findsOneWidget);
    expect(find.text('Free for now'), findsNothing);
    await close(tester);
  });

  testWidgets("on sale with Pro the server can't check yet: it says so, with Try again", (tester) async {
    final app = await signedInWithBackup(tester, proOnSale: true);
    app.billing.grantLifetime();
    await app.pro.refresh();
    await tester.pumpAndSettle();
    expect(app.pro.aiConnectUsable, isTrue);
    openConnect(tester, answering([503, 200]));
    await tester.pumpAndSettle();
    expect(find.text("Couldn't check your Pro just now. Try again in a minute."), findsOneWidget);
    await tester.ensureVisible(find.text('Try again'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Try again'));
    await tester.pumpAndSettle();
    expect(find.text('K7Q2-MPX4'), findsOneWidget);
    await close(tester);
  });
}
