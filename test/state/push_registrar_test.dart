// This phone's FCM token in users/{uid}/pushTokens/{installId} (coach-3 T4):
// only while signed in, Coach is on (CoachGate) and backup is on (Ruling Q6),
// in the app's language; gone again when any of them goes off.
import 'package:flutter/foundation.dart' show debugPrint;
import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/l10n/l10n.dart';
import 'package:workout_tracker/services/cloud/coach_access.dart';
import 'package:workout_tracker/services/push/push_messaging.dart';
import 'package:workout_tracker/services/push/push_tokens.dart';
import 'package:workout_tracker/state/account_controller.dart';
import 'package:workout_tracker/state/backoff.dart';
import 'package:workout_tracker/state/coach_gate.dart';
import 'package:workout_tracker/state/push_registrar.dart';

import '../support/harness.dart';
import '../support/sync_phone.dart' show drive;

class _Rig {
  _Rig(this.app, this.source, this.gate, this.messaging, this.tokens, this.registrar);
  final AppHarness app;
  final FakeCoachAccessSource source;
  final CoachGate gate;
  final FakePushMessaging messaging;
  final FakePushTokens tokens;
  final PushRegistrar registrar;

  String get uid => app.account.user!.uid;
  PushTokenEntry? get entry => tokens.byUid[uid]?['install1'];

  Future<void> settle(WidgetTester tester) async {
    await tester.pumpAndSettle();
    await registrar.settled;
    await tester.pumpAndSettle();
  }

  Future<void> setGate(WidgetTester tester, bool on) async {
    source.fleet = on;
    await gate.refresh();
    await settle(tester);
  }
}

Future<_Rig> _rig(
  WidgetTester tester, {
  bool gateOn = true,
  bool backup = true,
  String? token = 'tok1',
  String? installId = 'install1',
}) async {
  final app = await pumpApp(tester);
  final source = FakeCoachAccessSource();
  final gate = CoachGate(account: app.account, source: source);
  addTearDown(gate.dispose);
  final messaging = FakePushMessaging()..nextToken = token;
  final tokens = FakePushTokens();
  final registrar = PushRegistrar(
    account: app.account,
    gate: gate,
    settings: app.settings,
    messaging: messaging,
    tokens: tokens,
    prefs: app.prefs,
    installId: installId,
    platform: 'android',
  );
  addTearDown(registrar.dispose);
  app.auth.addAccount(email: 'mona@example.com', password: 'secret123');
  app.auth.signInAs('mona@example.com');
  await tester.pumpAndSettle();
  if (backup) await app.account.recordConsent(bodyData: false);
  source.allowed.add(app.account.user!.uid);
  final rig = _Rig(app, source, gate, messaging, tokens, registrar);
  await rig.setGate(tester, gateOn);
  return rig;
}

void main() {
  testWidgets('gate off: nothing written, no enable', (tester) async {
    final r = await _rig(tester, gateOn: false);
    expect(r.messaging.log, isEmpty);
    expect(r.tokens.byUid, isEmpty);
  });

  testWidgets('gate on: writes {token, lang:en, platform}', (tester) async {
    final r = await _rig(tester);
    expect(r.entry!.token, 'tok1');
    expect(r.entry!.lang, 'en');
    expect(r.entry!.platform, 'android');
    expect(r.messaging.log, ['enable', 'nameChannel Coach']);
  });

  testWidgets('backup off: nothing written, no enable (Ruling Q6)', (tester) async {
    final r = await _rig(tester, backup: false);
    expect(r.messaging.log, isEmpty);
    expect(r.tokens.byUid, isEmpty);
  });

  testWidgets('backup turned off deletes the document and the token; back on writes again', (tester) async {
    final r = await _rig(tester);
    expect(r.entry, isNotNull);

    expect(await drive(tester, r.app.account.withdrawConsent()), isTrue);
    await r.settle(tester);
    expect(r.entry, isNull);
    expect(r.messaging.log, contains('deleteToken'));

    r.messaging.nextToken = 'tok2';
    await r.app.account.recordConsent(bodyData: false);
    await r.settle(tester);
    expect(r.entry!.token, 'tok2');
  });

  testWidgets("switching to Arabic rewrites lang 'ar' and renames the channel", (tester) async {
    final r = await _rig(tester);
    await r.app.settings.setLanguage(AppLanguage.arabic);
    await r.settle(tester);
    expect(r.entry!.lang, 'ar');
    expect(r.messaging.log.last, 'nameChannel ${tr('Coach')}');
    expect(tr('Coach'), isNot('Coach'));
    await r.app.settings.setLanguage(AppLanguage.english);
    await r.settle(tester);
  });

  testWidgets('a refreshed token replaces the old', (tester) async {
    final r = await _rig(tester);
    r.messaging.refreshToken('tok2');
    await r.settle(tester);
    expect(r.entry!.token, 'tok2');
    expect(r.tokens.byUid[r.uid]!.length, 1);
  });

  testWidgets('sign-out deletes the FCM token', (tester) async {
    final r = await _rig(tester);
    final uid = r.uid;
    await drive(tester, r.app.account.signOut());
    await r.settle(tester);
    expect(r.messaging.log, contains('deleteToken'));
    // Signed out, the rules let no one delete the document: it stays, with a
    // token FCM no longer knows, which the server drops on its next send.
    expect(r.tokens.byUid[uid]!['install1']!.token, 'tok1');
    expect(r.app.prefs.getString(PushRegistrar.fcmOnKey), isNull);
  });

  testWidgets('switching straight to another account: its own fresh token, none under the first', (tester) async {
    final r = await _rig(tester);
    final a = r.uid;
    r.app.auth.addAccount(email: 'sara@example.com', password: 'secret123');
    r.messaging.onDeleteToken = () => r.messaging.nextToken = 'tokB';
    // B's check can't answer (offline): A's FCM goes off anyway, at once.
    r.source.fails = true;
    final saved = debugPrint;
    debugPrint = (String? m, {int? wrapWidth}) {};
    try {
      r.app.auth.signInAs('sara@example.com');
      await r.settle(tester);
    } finally {
      debugPrint = saved;
    }
    final b = r.uid;
    expect(b, isNot(a));
    expect(r.gate.settled, isFalse);
    expect(r.messaging.log.last, 'deleteToken', reason: "A's token is off before B's gate answers");
    r.source.fails = false;
    await r.app.account.recordConsent(bodyData: false);
    r.source.allowed.add(b);
    await r.gate.refresh();
    await r.settle(tester);
    expect(r.tokens.byUid[a]!['install1']!.token, 'tok1', reason: 'nothing written under A after the switch');
    expect(r.tokens.byUid[b]!['install1']!.token, 'tokB');
    expect(r.messaging.log, ['enable', 'nameChannel Coach', 'deleteToken', 'enable']);
    expect(r.app.prefs.getString(PushRegistrar.fcmOnKey), b);
  });

  testWidgets('a refresh during the off path is never written', (tester) async {
    final r = await _rig(tester);
    r.messaging.onDeleteToken = () => r.messaging.refreshToken('stale');
    await r.setGate(tester, false);
    expect(r.entry, isNull);
    r.messaging
      ..onDeleteToken = null
      ..nextToken = 'fresh';
    await r.setGate(tester, true);
    expect(r.entry!.token, 'fresh');
  });

  testWidgets('gate off while signed in deletes the document and the token', (tester) async {
    final r = await _rig(tester);
    expect(r.entry, isNotNull);
    await r.setGate(tester, false);
    expect(r.entry, isNull);
    expect(r.messaging.log, contains('deleteToken'));
  });

  testWidgets('a null token retries after the backoff', (tester) async {
    final r = await _rig(tester, token: null);
    expect(r.tokens.byUid, isEmpty);
    r.messaging.nextToken = 'tok1';
    await r.registrar.settled;
    expect(r.tokens.byUid, isEmpty, reason: 'nothing asks again before the backoff');
    await tester.pump(Backoff.first);
    await r.settle(tester);
    expect(r.entry!.token, 'tok1');
  });

  testWidgets('a failed write retries after the backoff', (tester) async {
    final r = await _rig(tester, gateOn: false);
    final lines = <String?>[];
    final saved = debugPrint;
    debugPrint = (String? m, {int? wrapWidth}) => lines.add(m);
    r.tokens.failNext = 1;
    try {
      await r.setGate(tester, true);
    } finally {
      debugPrint = saved;
    }
    expect(r.entry, isNull);
    expect(lines.single, contains('offline'));
    await tester.pump(Backoff.first);
    await r.settle(tester);
    expect(r.entry!.token, 'tok1');
  });

  testWidgets('no install id: nothing written', (tester) async {
    final r = await _rig(tester, installId: null);
    expect(r.tokens.byUid, isEmpty);
    expect(r.messaging.log, isEmpty);
  });

  group('FCM left on by an earlier run', () {
    // Signed in with backup on, then a new gate and registrar as at launch,
    // with FCM remembered on for this account.
    Future<_Rig> relaunch(WidgetTester tester, {required bool gateOn, bool offline = false}) async {
      final first = await _rig(tester, gateOn: false);
      final uid = first.uid;
      first.registrar.dispose();
      await first.app.prefs.setString(PushRegistrar.fcmOnKey, uid);
      final tokens = FakePushTokens();
      await tokens.put(uid, 'install1', const PushTokenEntry(token: 'old', lang: 'en', platform: 'android'));
      final source = FakeCoachAccessSource()
        ..fleet = gateOn
        ..fails = offline
        ..allowed.add(uid);
      final gate = CoachGate(account: first.app.account, source: source);
      addTearDown(gate.dispose);
      expect(gate.settled, isFalse, reason: 'its first check is in flight');
      final messaging = FakePushMessaging()..nextToken = 'tok1';
      final registrar = PushRegistrar(
        account: first.app.account,
        gate: gate,
        settings: first.app.settings,
        messaging: messaging,
        tokens: tokens,
        prefs: first.app.prefs,
        installId: 'install1',
        platform: 'android',
      );
      addTearDown(registrar.dispose);
      final r = _Rig(first.app, source, gate, messaging, tokens, registrar);
      final saved = debugPrint;
      if (offline) debugPrint = (String? m, {int? wrapWidth}) {};
      try {
        await r.settle(tester);
      } finally {
        debugPrint = saved;
      }
      expect(gate.settled, !offline);
      return r;
    }

    testWidgets('the gate settles off: the token and the document go', (tester) async {
      final r = await relaunch(tester, gateOn: false);
      expect(r.messaging.log, ['deleteToken']);
      expect(r.entry, isNull);
      expect(r.app.prefs.getString(PushRegistrar.fcmOnKey), isNull);
    });

    testWidgets('the gate settles on: no delete, registered again', (tester) async {
      final r = await relaunch(tester, gateOn: true);
      expect(r.messaging.log, isNot(contains('deleteToken')));
      expect(r.entry!.token, 'tok1');
    });

    testWidgets('the first check fails (offline): nothing turned off yet', (tester) async {
      final r = await relaunch(tester, gateOn: false, offline: true);
      expect(r.messaging.log, isEmpty);
      expect(r.entry!.token, 'old');
      r.registrar.dispose();
      r.gate.dispose(); // its retry timer would outlive the test
    });
  });

  testWidgets("the cloud didn't start (unavailable): FCM remembered on stays on", (tester) async {
    final app = await pumpApp(tester, accountsReady: false);
    expect(app.account.status, AccountStatus.unavailable);
    await app.prefs.setString(PushRegistrar.fcmOnKey, 'uid-1');
    final gate = CoachGate(account: app.account, source: FakeCoachAccessSource());
    addTearDown(gate.dispose);
    final messaging = FakePushMessaging();
    final registrar = PushRegistrar(
      account: app.account,
      gate: gate,
      settings: app.settings,
      messaging: messaging,
      tokens: FakePushTokens(),
      prefs: app.prefs,
      installId: 'install1',
      platform: 'android',
    );
    addTearDown(registrar.dispose);
    await tester.pumpAndSettle();
    await registrar.settled;
    expect(gate.settled, isTrue);
    expect(messaging.log, isEmpty);
    expect(app.prefs.getString(PushRegistrar.fcmOnKey), 'uid-1');
  });
}
