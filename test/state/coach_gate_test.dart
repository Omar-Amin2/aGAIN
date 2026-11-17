// The coach switch (spec §14): Coach shows only for an account on the allow-list
// while the fleet switch (Remote Config) is on. Off while signed out, while
// checking, and on any error.
import 'dart:async';
import 'dart:ui' show AppLifecycleState;

import 'package:flutter/widgets.dart' show WidgetsBinding, debugPrint;
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:workout_tracker/services/cloud/coach_access.dart';
import 'package:workout_tracker/services/cloud/fake_auth_service.dart';
import 'package:workout_tracker/state/account_controller.dart';
import 'package:workout_tracker/state/coach_gate.dart';

import '../support/harness.dart';
import '../support/sync_phone.dart' show drive;

Future<(AppHarness, FakeCoachAccessSource, CoachGate)> _app(WidgetTester tester) async {
  final app = await pumpApp(tester);
  final source = FakeCoachAccessSource();
  final gate = CoachGate(account: app.account, source: source);
  addTearDown(gate.dispose);
  app.auth.addAccount(email: 'mona@example.com', password: 'secret123');
  return (app, source, gate);
}

String _uid(AppHarness app) => app.account.user!.uid;

void main() {
  testWidgets('off when signed out', (tester) async {
    final (_, source, gate) = await _app(tester);
    source
      ..fleet = true
      ..allowed.add('uid-1');
    await gate.refresh();
    await tester.pumpAndSettle();
    expect(gate.enabled, isFalse);
  });

  testWidgets('off when fleet off even if allowed', (tester) async {
    final (app, source, gate) = await _app(tester);
    app.auth.signInAs('mona@example.com');
    await tester.pumpAndSettle();
    source.allowed.add(_uid(app));
    await gate.refresh();
    await tester.pumpAndSettle();
    expect(gate.enabled, isFalse);
  });

  testWidgets('on when fleet on and uid allowed', (tester) async {
    final (app, source, gate) = await _app(tester);
    app.auth.signInAs('mona@example.com');
    await tester.pumpAndSettle();
    source
      ..fleet = true
      ..allowed.add(_uid(app));
    await gate.refresh();
    await tester.pumpAndSettle();
    expect(gate.enabled, isTrue);
  });

  testWidgets('fleet on, not on the allow-list: a client, not a coach (owner, 17 Nov)', (tester) async {
    final (app, source, gate) = await _app(tester);
    app.auth.signInAs('mona@example.com');
    await tester.pumpAndSettle();
    source.fleet = true;
    await gate.refresh();
    await tester.pumpAndSettle();
    expect(gate.enabled, isTrue, reason: 'any account can be coached');
    expect(gate.canCoach, isFalse);

    source.allowed.add(_uid(app));
    await gate.refresh();
    await tester.pumpAndSettle();
    expect(gate.canCoach, isTrue);
  });

  testWidgets('fleet off: neither side, even on the allow-list', (tester) async {
    final (app, source, gate) = await _app(tester);
    app.auth.signInAs('mona@example.com');
    await tester.pumpAndSettle();
    source.allowed.add(_uid(app));
    await gate.refresh();
    await tester.pumpAndSettle();
    expect(gate.canCoach, isFalse);
  });

  testWidgets('turns off on sign-out and back on for an allowed account', (tester) async {
    final (app, source, gate) = await _app(tester);
    app.auth.signInAs('mona@example.com');
    await tester.pumpAndSettle();
    final uid = _uid(app);
    source
      ..fleet = true
      ..allowed.add(uid);
    await gate.refresh();
    await tester.pumpAndSettle();
    expect(gate.enabled, isTrue);

    await drive(tester, app.account.signOut());
    await tester.pumpAndSettle();
    expect(gate.enabled, isFalse);

    app.auth.signInAs('mona@example.com');
    await tester.pumpAndSettle();
    expect(gate.enabled, isTrue, reason: 'the uid change re-checks without a refresh');
  });

  testWidgets('off when the source throws', (tester) async {
    final (app, source, gate) = await _app(tester);
    app.auth.signInAs('mona@example.com');
    await tester.pumpAndSettle();
    source
      ..fleet = true
      ..allowed.add(_uid(app))
      ..fails = true;
    await gate.refresh();
    await tester.pumpAndSettle();
    expect(gate.enabled, isFalse);
    gate.dispose(); // its retry timer would outlive the test
  });

  testWidgets('a failed re-check keeps Coach on for the same account', (tester) async {
    final (app, source, gate) = await _app(tester);
    app.auth.signInAs('mona@example.com');
    await tester.pumpAndSettle();
    source
      ..fleet = true
      ..allowed.add(_uid(app));
    await gate.refresh();
    expect(gate.enabled, isTrue);
    source.fails = true;
    await gate.refresh();
    expect(gate.enabled, isTrue, reason: 'offline on refresh must not switch Coach off');
    WidgetsBinding.instance.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(gate.enabled, isTrue, reason: 'nor on resume');
    gate.dispose(); // its retry timer would outlive the test
  });

  testWidgets('a late answer for the earlier account is ignored after a switch', (tester) async {
    final app = await pumpApp(tester);
    final source = _OnDemandSource();
    final gate = CoachGate(account: app.account, source: source);
    addTearDown(gate.dispose);
    app.auth
      ..addAccount(email: 'a@example.com', password: 'secret123')
      ..addAccount(email: 'b@example.com', password: 'secret123');
    app.auth.signInAs('a@example.com');
    await tester.pumpAndSettle();
    final first = source.fleet.single; // account A's check, still pending
    await drive(tester, app.account.signOut());
    app.auth.signInAs('b@example.com');
    await tester.pumpAndSettle();
    final second = source.fleet.last;
    expect(second, isNot(same(first)));

    second.complete(false);
    await tester.pumpAndSettle();
    first.complete(true); // A's late "yes"
    await tester.pumpAndSettle();
    expect(gate.enabled, isFalse, reason: "A's answer must not switch Coach on for B");
  });

  testWidgets('a refresh for the same account keeps Coach on while it waits', (tester) async {
    final app = await pumpApp(tester);
    final source = _OnDemandSource();
    final gate = CoachGate(account: app.account, source: source);
    addTearDown(gate.dispose);
    app.auth.addAccount(email: 'a@example.com', password: 'secret123');
    app.auth.signInAs('a@example.com');
    await tester.pumpAndSettle();
    source.fleet.single.complete(true);
    await tester.pumpAndSettle();
    expect(gate.enabled, isTrue);

    final again = gate.refresh();
    await tester.pump();
    expect(gate.enabled, isTrue, reason: 'no flicker off while the new answer is pending');
    source.fleet.last.complete(false);
    await again;
    expect(gate.enabled, isFalse);
  });

  testWidgets('refreshes when the app resumes', (tester) async {
    final (app, source, gate) = await _app(tester);
    app.auth.signInAs('mona@example.com');
    await tester.pumpAndSettle();
    expect(gate.enabled, isFalse);
    source
      ..fleet = true
      ..allowed.add(_uid(app));
    WidgetsBinding.instance.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(gate.enabled, isTrue, reason: 'a failed check at launch is retried on resume');
  });

  testWidgets(
      'settled false while the first check runs, stays false with checkFailed after an offline failure, true after '
      'the backoff re-check succeeds', (tester) async {
    final app = await pumpApp(tester);
    final source = _OnDemandSource();
    final gate = CoachGate(account: app.account, source: source);
    addTearDown(gate.dispose);
    app.auth.addAccount(email: 'a@example.com', password: 'secret123');
    expect(gate.settled, isTrue, reason: 'signed out is an answer');
    expect(gate.checkFailed, isFalse);
    final saved = debugPrint;
    debugPrint = (String? m, {int? wrapWidth}) {};
    try {
      app.auth.signInAs('a@example.com');
      await tester.pumpAndSettle();
      expect((gate.settled, gate.checkFailed), (false, false), reason: 'the first check runs');
      source.fleet.single.completeError(StateError('offline'));
      await tester.pump();
      expect((gate.settled, gate.checkFailed), (false, true), reason: 'a failed first check is no answer');

      await tester.pump(const Duration(seconds: 1));
      expect(source.fleet, hasLength(1), reason: 'not before the backoff');
      await tester.pump(const Duration(seconds: 1));
      expect(source.fleet, hasLength(2), reason: 'checked again by itself');
      source.fleet.last.completeError(StateError('still offline'));
      await tester.pump();
      expect(gate.checkFailed, isTrue);
      await tester.pump(const Duration(seconds: 3));
      expect(source.fleet, hasLength(2), reason: 'the wait grows');
      await tester.pump(const Duration(seconds: 1));
      expect(source.fleet, hasLength(3));
      source.fleet.last.complete(true);
      await tester.pump();
      expect((gate.enabled, gate.settled, gate.checkFailed), (true, true, false));
      await tester.pump(const Duration(minutes: 10));
      expect(source.fleet, hasLength(3), reason: 'stops once it answers');
    } finally {
      debugPrint = saved;
    }
  });

  testWidgets('a failed re-check for a settled account starts no retry and stays settled', (tester) async {
    final app = await pumpApp(tester);
    final source = _OnDemandSource();
    final gate = CoachGate(account: app.account, source: source);
    addTearDown(gate.dispose);
    app.auth.addAccount(email: 'a@example.com', password: 'secret123');
    app.auth.signInAs('a@example.com');
    await tester.pumpAndSettle();
    source.fleet.single.complete(true);
    await tester.pumpAndSettle();
    final saved = debugPrint;
    debugPrint = (String? m, {int? wrapWidth}) {};
    try {
      WidgetsBinding.instance.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      source.fleet.last.completeError(StateError('offline'));
      await tester.pump();
      expect((gate.enabled, gate.settled), (true, true));
      await tester.pump(const Duration(minutes: 10));
      expect(source.fleet, hasLength(2), reason: 'no retry loop');
    } finally {
      debugPrint = saved;
    }
  });

  testWidgets('an account change clears checkFailed and stops the retry', (tester) async {
    final app = await pumpApp(tester);
    final source = _OnDemandSource();
    final gate = CoachGate(account: app.account, source: source);
    addTearDown(gate.dispose);
    app.auth
      ..addAccount(email: 'a@example.com', password: 'secret123')
      ..addAccount(email: 'b@example.com', password: 'secret123');
    final saved = debugPrint;
    debugPrint = (String? m, {int? wrapWidth}) {};
    try {
      app.auth.signInAs('a@example.com');
      await tester.pumpAndSettle();
      source.fleet.single.completeError(StateError('offline'));
      await tester.pump();
      expect(gate.checkFailed, isTrue);
      await drive(tester, app.account.signOut());
      await tester.pump();
      expect(gate.checkFailed, isFalse);
      await tester.pump(const Duration(minutes: 10));
      expect(source.fleet, hasLength(1), reason: "A's retry is gone");
    } finally {
      debugPrint = saved;
    }
  });

  testWidgets('signing in again is not settled on the old answer while the new check is out', (tester) async {
    final app = await pumpApp(tester);
    final source = _OnDemandSource();
    final gate = CoachGate(account: app.account, source: source);
    addTearDown(gate.dispose);
    app.auth.addAccount(email: 'a@example.com', password: 'secret123');
    app.auth.signInAs('a@example.com');
    await tester.pumpAndSettle();
    source.fleet.single.complete(true);
    await tester.pumpAndSettle();
    expect((gate.enabled, gate.settled), (true, true));

    await drive(tester, app.account.signOut());
    await tester.pumpAndSettle();
    expect((gate.enabled, gate.settled), (false, true), reason: 'signed out is an answer');
    app.auth.signInAs('a@example.com');
    await tester.pumpAndSettle();
    expect((gate.enabled, gate.settled), (false, false), reason: "A's own check is still out");
    source.fleet.last.complete(true);
    await tester.pumpAndSettle();
    expect((gate.enabled, gate.settled), (true, true));
  });

  testWidgets('listeners hear the answer and settled together, once', (tester) async {
    final app = await pumpApp(tester);
    final source = _OnDemandSource();
    final gate = CoachGate(account: app.account, source: source);
    addTearDown(gate.dispose);
    final heard = <(bool, bool)>[];
    gate.addListener(() => heard.add((gate.enabled, gate.settled)));
    app.auth.addAccount(email: 'a@example.com', password: 'secret123');
    app.auth.signInAs('a@example.com');
    await tester.pumpAndSettle();
    heard.clear();
    source.fleet.single.complete(true);
    await tester.pumpAndSettle();
    expect(heard, [(true, true)]);
  });

  for (final ready in [true, false]) {
    testWidgets('settles on the status alone: starting → ${ready ? 'signed out' : 'unavailable'}', (tester) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final auth = FakeAuthService();
      final account = AccountController(
        auth: auth,
        cloudReady: () async => ready,
        eraser: FakeCloudDataEraser(),
        prefs: prefs,
      );
      addTearDown(auth.dispose);
      addTearDown(account.dispose);
      final gate = CoachGate(account: account, source: FakeCoachAccessSource());
      addTearDown(gate.dispose);
      final heard = <bool>[];
      gate.addListener(() => heard.add(gate.settled));
      expect(gate.settled, isFalse, reason: 'starting');
      await drive(tester, account.start());
      await tester.pumpAndSettle();
      expect(account.status, ready ? AccountStatus.signedOut : AccountStatus.unavailable);
      expect(gate.settled, isTrue);
      expect(heard, contains(true));
    });
  }
}

/// Answers only when the test completes them, so a late answer can be staged.
class _OnDemandSource implements CoachAccessSource {
  final fleet = <Completer<bool>>[];

  @override
  Future<bool> fleetEnabled() {
    final c = Completer<bool>();
    fleet.add(c);
    return c.future;
  }

  @override
  Future<bool> accountAllowed(String uid) async => true;
}
