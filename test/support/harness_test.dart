import 'package:clock/clock.dart';
import 'package:flutter_test/flutter_test.dart';

import 'harness.dart';

void main() {
  test('FakeClock outside fake async is frozen until advanced', () async {
    final fake = FakeClock(DateTime(2026, 3, 2, 7));
    await fake.run(() async {
      expect(clock.now(), DateTime(2026, 3, 2, 7));
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(clock.now(), DateTime(2026, 3, 2, 7), reason: 'real time never leaks in');
      fake.advance(const Duration(hours: 14));
      expect(clock.now(), DateTime(2026, 3, 2, 21));
    });
  });

  testWidgets('FakeClock in a widget test follows tester.pump, plus any jumps', (tester) async {
    final fake = FakeClock();
    await fake.run(() async {
      expect(clock.now(), FakeClock.defaultStart);
      await tester.pump(const Duration(seconds: 5));
      expect(clock.now(), FakeClock.defaultStart.add(const Duration(seconds: 5)));
      fake.advance(const Duration(minutes: 1));
      expect(clock.now(), FakeClock.defaultStart.add(const Duration(seconds: 65)));
    });
  });

  test('FakeRestAlerts records calls and what is pending', () async {
    final fake = FakeClock();
    await fake.run(() async {
      final alerts = FakeRestAlerts();
      final end = clock.now().add(const Duration(seconds: 90));
      await alerts.schedule(end, exercise: 'Back Squat');
      expect(alerts.endsAt, end);
      expect(alerts.pending, const Duration(seconds: 90));
      expect(alerts.pendingExercise, 'Back Squat');
      await alerts.schedule(clock.now().add(const Duration(seconds: 45)));
      await alerts.cancel();
      expect(alerts.calls, ['schedule 90s Back Squat', 'schedule 45s', 'cancel']);
      expect(alerts.pending, isNull);
      expect(alerts.endsAt, isNull);

      expect(await alerts.requestPermission(), isTrue);
      expect(alerts.permissionRequests, 1);
      expect(alerts.calls, hasLength(3), reason: 'the prompt is counted, not logged');
    });
  });

  testWidgets('pumpApp starts signed in on the tabs, with stored preferences', (tester) async {
    final app = await pumpApp(tester, prefs: {'settings.defaultRestSeconds': 120});
    expect(app.auth.user?.displayName, 'Test Lifter');
    expect(find.text('Home'), findsWidgets);
    expect(app.settings.defaultRestSeconds, 120);
    expect(app.library.find('seed-back-squat')?.name, 'Back Squat');
  });

  testWidgets('pumpApp signed out shows Welcome', (tester) async {
    final app = await pumpApp(tester, signedIn: false);
    expect(app.auth.user, isNull);
    expect(find.text('Get started'), findsOneWidget);
  });
}
