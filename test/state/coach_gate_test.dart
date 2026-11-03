// The coach switch (spec §14): Coach shows only for an account on the allow-list
// while the fleet switch (Remote Config) is on. Off while signed out, while
// checking, and on any error.
import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/services/cloud/coach_access.dart';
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
  });
}
