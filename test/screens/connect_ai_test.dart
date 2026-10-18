// Plan with AI › Connect an app (owner, 12 Oct; moved out of Settings ›
// Your data and made shorter, 18 Oct): the MCP server's address, the steps
// for the AI app picked, and a pairing code asked for by itself with the
// lifter's ID token, renewed when it runs out. McpConnect.enabled can hide
// it, leaving Copy & paste.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:workout_tracker/config/app_info.dart';
import 'package:workout_tracker/l10n/l10n.dart';
import 'package:workout_tracker/screens/account_screen.dart';
import 'package:workout_tracker/screens/settings_screen.dart';
import 'package:workout_tracker/services/cloud/mcp_pairing.dart';
import 'package:workout_tracker/widgets/connect_ai_sheet.dart';
import 'package:workout_tracker/widgets/glass_nav_bar.dart';
import 'package:workout_tracker/widgets/plan_with_ai.dart';

import '../support/harness.dart';
import '../support/navigation.dart';

void main() {
  tearDown(() => McpConnect.enabled = true);

  Future<AppHarness> signedInWithBackup(WidgetTester tester) async {
    final app = await pumpApp(tester);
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

  testWidgets('with backup on it opens on Connect an app; Settings › Your data no longer has it', (tester) async {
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

    // Back up & sync opens above the sheet; back from it, the steps and the code show.
    await tester.tap(find.text('Turn on backup'));
    await tester.pumpAndSettle();
    expect(find.byType(AccountScreen), findsOneWidget);
    await app.account.recordConsent(bodyData: false);
    app.auth.addAccount(email: 'omar@example.com', password: 'secret123');
    app.auth.signInAs('omar@example.com');
    await tester.pumpAndSettle();
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.byType(AccountScreen), findsNothing);
    expect(find.text(McpConnect.serverUrl), findsOneWidget);
    expect(find.text('K7Q2-MPX4'), findsOneWidget);
    expect(calls, hasLength(1));
    await close(tester);
  });

  testWidgets('after a lost sign-in the button signs in again', (tester) async {
    final app = await signedInWithBackup(tester);
    app.auth.expireSession();
    await tester.pumpAndSettle();
    openConnect(tester, noCalls());
    await tester.pumpAndSettle();
    expect(find.text('Sign in again'), findsOneWidget);
    expect(find.text('Turn on backup'), findsNothing);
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
    expect(find.byType(AccountScreen), findsOneWidget);
  });
}
