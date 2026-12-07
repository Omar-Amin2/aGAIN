// The guard in front of the coach routes: signed in, Back up & sync on, and
// the coach switch, in that order. Once met it builds the screen in place.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/screens/backup_screen.dart';
import 'package:workout_tracker/screens/settings/backup_data_settings_page.dart';
import 'package:workout_tracker/services/cloud/coach_access.dart';
import 'package:workout_tracker/state/account_controller.dart';
import 'package:workout_tracker/state/coach_gate.dart';
import 'package:workout_tracker/widgets/route_guard.dart';

import '../support/harness.dart';

const _child = Key('guarded-child');

Future<AppHarness> _app(WidgetTester tester, {CoachGate Function(AccountController)? coachGate}) async {
  final app = await pumpApp(tester, coachGate: coachGate);
  app.auth.addAccount(email: 'mona@example.com', password: 'secret123');
  return app;
}

/// Pushes a guarded page over the app; the future completes when it pops.
Future<void> _open(WidgetTester tester, Set<RouteNeed> needs) {
  final nav = tester.state<NavigatorState>(find.byType(Navigator).first);
  final done = nav.push(MaterialPageRoute<void>(
      builder: (_) => RouteGuard(needs: needs, builder: (_) => const Scaffold(body: SizedBox(key: _child)))));
  return done;
}

void main() {
  testWidgets('signed out shows Sign in and not the child', (tester) async {
    await _app(tester);
    _open(tester, {RouteNeed.signedIn});
    await tester.pumpAndSettle();
    expect(find.byKey(_child), findsNothing);
    expect(find.text('Sign in'), findsOneWidget);
  });

  testWidgets('after signing in the child shows without navigating again', (tester) async {
    final app = await _app(tester);
    _open(tester, {RouteNeed.signedIn});
    await tester.pumpAndSettle();
    app.auth.signInAs('mona@example.com');
    await tester.pumpAndSettle();
    expect(find.byKey(_child), findsOneWidget);
    expect(find.text('Sign in'), findsNothing);
  });

  testWidgets('signed in with backup off opens Backup & data (not BackupScreen)', (tester) async {
    final app = await _app(tester);
    app.auth.signInAs('mona@example.com');
    await tester.pumpAndSettle();
    expect(app.account.backupEnabled, isFalse);
    _open(tester, {RouteNeed.signedIn, RouteNeed.backupOn});
    await tester.pumpAndSettle();
    expect(find.byKey(_child), findsNothing);
    expect(find.text('Turn on Back up & sync'), findsOneWidget);
    await tester.tap(find.text('Turn on Back up & sync'));
    await tester.pumpAndSettle();
    expect(find.byType(BackupDataSettingsPage), findsOneWidget);
    expect(find.byType(BackupScreen), findsNothing);
  });

  testWidgets('coach need with gate off pops', (tester) async {
    final app = await _app(tester);
    app.auth.signInAs('mona@example.com');
    await tester.pumpAndSettle();
    var popped = false;
    _open(tester, {RouteNeed.signedIn, RouteNeed.coach}).then((_) => popped = true);
    await tester.pumpAndSettle();
    expect(popped, isTrue);
    expect(find.byKey(_child), findsNothing);
  });

  testWidgets('all needs met shows the child', (tester) async {
    final source = FakeCoachAccessSource()..fleet = true;
    late CoachGate gate;
    final app = await _app(tester, coachGate: (a) => gate = CoachGate(account: a, source: source));
    app.auth.signInAs('mona@example.com');
    await tester.pumpAndSettle();
    source.allowed.add(app.account.user!.uid);
    await gate.refresh();
    await tester.pumpAndSettle();
    _open(tester, {RouteNeed.signedIn, RouteNeed.coach});
    await tester.pumpAndSettle();
    expect(find.byKey(_child), findsOneWidget);
  });

  testWidgets('coach need while checking shows progress, then the child once on', (tester) async {
    final source = _GatedSource();
    final app = await _app(tester, coachGate: (a) => CoachGate(account: a, source: source));
    app.auth.signInAs('mona@example.com');
    await tester.pumpAndSettle();
    var popped = false;
    _open(tester, {RouteNeed.signedIn, RouteNeed.coach}).then((_) => popped = true);
    await tester.pump();
    await tester.pump();
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    expect(find.byKey(_child), findsNothing);
    expect(popped, isFalse);
    source.answer.complete(true);
    await tester.pumpAndSettle();
    expect(find.byKey(_child), findsOneWidget);
    expect(popped, isFalse);
  });

  testWidgets('coach need while checking shows progress, then pops once off', (tester) async {
    final source = _GatedSource();
    final app = await _app(tester, coachGate: (a) => CoachGate(account: a, source: source));
    app.auth.signInAs('mona@example.com');
    await tester.pumpAndSettle();
    var popped = false;
    _open(tester, {RouteNeed.signedIn, RouteNeed.coach}).then((_) => popped = true);
    await tester.pump();
    await tester.pump();
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    expect(popped, isFalse);
    source.answer.complete(false);
    await tester.pumpAndSettle();
    expect(popped, isTrue);
    expect(find.byKey(_child), findsNothing);
  });

  testWidgets('a failed check says so; Try again shows the child once Coach is on', (tester) async {
    final source = FakeCoachAccessSource()..fails = true;
    final app = await _app(tester, coachGate: (a) => CoachGate(account: a, source: source));
    final saved = debugPrint;
    debugPrint = (String? m, {int? wrapWidth}) {};
    try {
      app.auth.signInAs('mona@example.com');
      await tester.pumpAndSettle();
      var popped = false;
      _open(tester, {RouteNeed.signedIn, RouteNeed.coach}).then((_) => popped = true);
      await tester.pump();
      await tester.pump();
      expect(find.text("You're offline. Connect and try again."), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(find.byKey(_child), findsNothing);
      expect(popped, isFalse);

      source
        ..fails = false
        ..fleet = true
        ..allowed.add(app.account.user!.uid);
      await tester.tap(find.text('Try again'));
      await tester.pumpAndSettle();
      expect(find.byKey(_child), findsOneWidget);
    } finally {
      debugPrint = saved;
    }
  });
  testWidgets('Try again shows progress, then the offline line again if it fails again', (tester) async {
    final source = _QueuedSource();
    late CoachGate gate;
    final app = await _app(tester, coachGate: (a) => gate = CoachGate(account: a, source: source));
    final saved = debugPrint;
    debugPrint = (String? m, {int? wrapWidth}) {};
    try {
      app.auth.signInAs('mona@example.com');
      await tester.pumpAndSettle();
      _open(tester, {RouteNeed.signedIn, RouteNeed.coach});
      source.checks.single.completeError(StateError('offline'));
      await tester.pump();
      await tester.pump();
      expect(find.text('Try again'), findsOneWidget);

      await tester.tap(find.text('Try again'));
      await tester.pump();
      expect(source.checks, hasLength(2));
      expect(find.byType(CircularProgressIndicator), findsOneWidget, reason: 'checking again');
      expect(find.text('Try again'), findsNothing);
      source.checks.last.completeError(StateError('still offline'));
      await tester.pump();
      await tester.pump();
      expect(find.text("You're offline. Connect and try again."), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsNothing);
      gate.dispose(); // its retry timer would outlive the test
    } finally {
      debugPrint = saved;
    }
  });
}

/// Answers the first fleet check when the test completes it.
class _GatedSource implements CoachAccessSource {
  final answer = Completer<bool>();

  @override
  Future<bool> fleetEnabled() => answer.future;

  @override
  Future<bool> accountAllowed(String uid) async => true;
}

/// Every check waits for the test to answer it.
class _QueuedSource implements CoachAccessSource {
  final checks = <Completer<bool>>[];

  @override
  Future<bool> fleetEnabled() {
    final c = Completer<bool>();
    checks.add(c);
    return c.future;
  }

  @override
  Future<bool> accountAllowed(String uid) async => true;
}
