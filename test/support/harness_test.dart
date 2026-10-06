import 'package:clock/clock.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/services/rest_alert_service.dart';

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

  test('FakeRestAlerts records changes to what is wanted, and what is pending', () async {
    final fake = FakeClock();
    await fake.run(() async {
      final alerts = FakeRestAlerts();
      final end = clock.now().add(const Duration(seconds: 90));
      alerts.setEnd(RestEndAlert(endsAt: end, exercise: 'Back Squat'));
      alerts.setEnd(RestEndAlert(endsAt: end, exercise: 'Back Squat'));
      expect(alerts.endsAt, end);
      expect(alerts.pending, const Duration(seconds: 90));
      expect(alerts.pendingExercise, 'Back Squat');
      alerts.setEnd(RestEndAlert(endsAt: clock.now().add(const Duration(seconds: 45)), inApp: false));
      alerts.setEnd(null);
      alerts.setEnd(null);
      expect(alerts.calls, ['schedule 90s Back Squat', 'schedule 45s hidden', 'cancel'],
          reason: 'the same wish twice is one call');
      expect(alerts.pending, isNull);
      expect(alerts.endsAt, isNull);

      alerts.setOngoing(RestOngoing(endsAt: end, title: 'Resting · Back Squat', body: 'Next: Set 2'));
      alerts.setOngoing(null);
      expect(alerts.ongoingCalls, ['show 90s Resting · Back Squat', 'hide']);

      expect(await alerts.requestNotificationPermission(), isTrue);
      expect(alerts.permissionRequests, 1);
      expect(alerts.calls, hasLength(3), reason: 'the prompt is counted, not logged');
    });
  });

  testWidgets('pumpApp starts past Welcome on the tabs, with stored preferences', (tester) async {
    final app = await pumpApp(tester, prefs: {'training.restOtherSeconds': 120});
    expect(app.settings.displayName, testLifterName);
    expect(app.training.isOnboarded, isTrue);
    expect(find.text('Home'), findsWidgets);
    expect(find.text('Hi, Test'), findsOneWidget);
    expect(app.training.restOtherSeconds, 120);
    expect(app.library.find('seed-back-squat')?.name, 'Back Squat');
  });

  testWidgets('pumpApp not onboarded starts as a fresh install, on Welcome', (tester) async {
    final app = await pumpApp(tester, onboarded: false);
    expect(app.training.isOnboarded, isFalse);
    expect(app.settings.displayName, isEmpty);
    expect(find.text('Start training'), findsOneWidget);
  });

  testWidgets('pumpApp onboarded with seeded data is a current lifter, not a legacy install',
      (tester) async {
    final app = await pumpApp(tester,
        seed: (db) => db.insert('routines', {'id': 'r', 'name': 'Legs', 'created_at': 1, 'position': 0}));
    expect(app.training.level, isNull, reason: 'the legacy migration leaves it alone');
    expect(app.training.restCompoundSeconds, 120);
  });
}
