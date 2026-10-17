// Settings › Data › Connect an AI app (owner, 12 Oct): the MCP server's
// address and a pairing code, asked for with the lifter's ID token. On since
// the server was deployed (13 Oct); McpConnect.enabled can hide it.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:workout_tracker/screens/account_screen.dart';
import 'package:workout_tracker/screens/data_settings.dart';
import 'package:workout_tracker/services/cloud/mcp_pairing.dart';
import 'package:workout_tracker/widgets/connect_ai_sheet.dart';
import 'package:workout_tracker/widgets/glass_nav_bar.dart';

import '../support/harness.dart';

void main() {
  tearDown(() => McpConnect.enabled = true);

  Future<void> openData(WidgetTester tester) async {
    Navigator.of(tester.element(find.byType(GlassNavBar)))
        .push(MaterialPageRoute<void>(
            builder: (_) => Scaffold(body: ListView(children: const [DataSettingsSection()]))))
        .ignore();
    await tester.pumpAndSettle();
  }

  Future<AppHarness> signedInWithBackup(WidgetTester tester) async {
    final app = await pumpApp(tester);
    await app.account.recordConsent(bodyData: false);
    app.auth.addAccount(email: 'omar@example.com', password: 'secret123', displayName: 'Omar');
    app.auth.signInAs('omar@example.com');
    await tester.pumpAndSettle();
    return app;
  }

  test('on, now that the server is deployed (13 Oct)', () => expect(McpConnect.enabled, isTrue));

  testWidgets('hidden when switched off', (tester) async {
    McpConnect.enabled = false;
    await pumpApp(tester);
    await openData(tester);
    expect(find.text(kConnectAiLabel), findsNothing);
  });

  testWidgets('the address to add, then a code asked for with the lifter\'s ID token', (tester) async {
    McpConnect.enabled = true;
    final app = await signedInWithBackup(tester);
    final calls = <http.Request>[];
    final pairing = McpPairing(
      client: MockClient((req) async {
        calls.add(req);
        return http.Response(jsonEncode({'code': 'K7Q2-MPX4', 'expires_in': 600}), 200);
      }),
    );
    await openData(tester);
    await tester.scrollUntilVisible(find.text(kConnectAiLabel), 200, scrollable: find.byType(Scrollable).first);
    expect(find.text(kConnectAiDetail), findsOneWidget);

    showConnectAi(tester.element(find.text(kConnectAiLabel)), pairing: pairing).ignore();
    await tester.pumpAndSettle();
    expect(find.text(McpConnect.serverUrl), findsOneWidget);
    // Copying says so on the button itself: a snackbar would sit behind the sheet.
    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') copied = (call.arguments as Map)['text'] as String?;
      return null;
    });
    addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));
    await tester.tap(find.text('Copy'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('Copied'), findsOneWidget);
    expect(copied, McpConnect.serverUrl);
    await tester.pump(const Duration(seconds: 2));
    expect(find.text('Copied'), findsNothing);

    await tester.tap(find.text('Get a code'));
    await tester.pumpAndSettle();
    expect(find.text('K7Q2-MPX4'), findsOneWidget);
    expect(find.text('Works once, for 10 minutes.'), findsOneWidget);
    expect(find.text('Get a new code'), findsOneWidget);
    expect(calls.single.url.toString(), '${McpConnect.origin}/oauth/pair');
    expect(calls.single.method, 'POST');
    expect(calls.single.headers['authorization'], 'Bearer fake-id-token-${app.account.user!.uid}');
  });

  testWidgets('with backup off it says why, offers no code, and turns backup on from the sheet', (tester) async {
    McpConnect.enabled = true;
    final app = await pumpApp(tester);
    showConnectAi(tester.element(find.byType(GlassNavBar)), pairing: McpPairing(client: MockClient((_) async => fail('no call')))).ignore();
    await tester.pumpAndSettle();
    expect(find.textContaining('so backup has to be on'), findsOneWidget);
    expect(find.text('Get a code'), findsNothing);

    // Back up & sync opens above the sheet; back from it, the steps show.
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
    expect(find.text('Get a code'), findsOneWidget);
  });

  testWidgets('after a lost sign-in the button signs in again', (tester) async {
    McpConnect.enabled = true;
    final app = await signedInWithBackup(tester);
    app.auth.expireSession();
    await tester.pumpAndSettle();
    showConnectAi(tester.element(find.byType(GlassNavBar)), pairing: McpPairing(client: MockClient((_) async => fail('no call')))).ignore();
    await tester.pumpAndSettle();
    expect(find.text('Sign in again'), findsOneWidget);
    expect(find.text('Turn on backup'), findsNothing);
  });

  testWidgets("the server's refusals read as what to do", (tester) async {
    McpConnect.enabled = true;
    await signedInWithBackup(tester);
    var status = 403;
    final pairing = McpPairing(client: MockClient((_) async {
      if (status == 0) throw const SocketException('offline');
      return http.Response('{"error": "x"}', status);
    }));
    showConnectAi(tester.element(find.byType(GlassNavBar)), pairing: pairing).ignore();
    await tester.pumpAndSettle();
    for (final (code, said, opensBackup) in [
      (403, "Your backup hasn't reached the server yet. Open Back up & sync, back up now, then try again.", true),
      (401, 'Your sign-in has expired. Sign in again, then get a code.', true),
      (0, "Couldn't reach the server. Check your connection and try again.", false),
      (500, "Couldn't get a code. Try again.", false),
    ]) {
      status = code;
      await tester.tap(find.text('Get a code'));
      await tester.pumpAndSettle();
      expect(find.text(said), findsOneWidget, reason: '$code');
      expect(find.text('Open Back up & sync'), opensBackup ? findsOneWidget : findsNothing, reason: '$code');
    }
    status = 403;
    await tester.tap(find.text('Get a code'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Open Back up & sync'));
    await tester.pumpAndSettle();
    expect(find.byType(AccountScreen), findsOneWidget);
  });
}
