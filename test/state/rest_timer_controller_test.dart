import 'dart:async';

import 'package:clock/clock.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/services/rest_alert_service.dart';
import 'package:workout_tracker/state/rest_timer_controller.dart';

import '../support/fake_notifications.dart';
import '../support/harness.dart';

void main() {
  // The timer buzzes when rest runs out.
  TestWidgetsFlutterBinding.ensureInitialized();

  // The service reports plugin trouble with debugPrint; keep the output clean.
  late DebugPrintCallback savedPrint;
  setUp(() {
    savedPrint = debugPrint;
    debugPrint = (String? message, {int? wrapWidth}) {};
  });
  tearDown(() => debugPrint = savedPrint);

  /// A timer on a frozen [FakeClock], disposed when the test ends.
  RestTimerController timer({RestAlerts? alerts, bool Function()? alertsEnabled}) {
    final rest = RestTimerController(alerts: alerts, alertsEnabled: alertsEnabled);
    addTearDown(rest.dispose);
    return rest;
  }

  group('with a recording RestAlerts', () {
    test('the alert is set for the absolute end of the rest', () {
      FakeClock().run(() {
        final alerts = FakeRestAlerts();
        final rest = timer(alerts: alerts)..start(90, 'Bench Press');
        expect(rest.endsAt, FakeClock.defaultStart.add(const Duration(seconds: 90)));
        expect(alerts.endsAt, rest.endsAt);
        expect(alerts.calls, ['schedule 90s Bench Press']);

        rest.adjust(15);
        expect(alerts.endsAt, FakeClock.defaultStart.add(const Duration(seconds: 105)),
            reason: 'the alert moves with the timer');
      });
    });

    test('−15 down to 0 skips, so the alert is cancelled', () {
      FakeClock().run(() {
        final alerts = FakeRestAlerts();
        final rest = timer(alerts: alerts)..start(15);
        rest.adjust(-15);
        expect(rest.isRunning, isFalse);
        expect(alerts.calls, ['schedule 15s', 'cancel']);
        expect(alerts.pending, isNull);
      });
    });

    test('−15 past 0 cancels too', () {
      final fake = FakeClock();
      fake.run(() {
        final alerts = FakeRestAlerts();
        final rest = timer(alerts: alerts)..start(20);
        fake.advance(const Duration(seconds: 10));
        rest.adjust(-15);
        expect(rest.isRunning, isFalse);
        expect(alerts.calls.last, 'cancel');
      });
    });

    test('a rest of 0 is no rest and no alert', () {
      FakeClock().run(() {
        final alerts = FakeRestAlerts();
        final rest = timer(alerts: alerts)..start(0);
        expect(rest.isRunning, isFalse);
        expect(alerts.calls, isEmpty);
      });
    });

    test('the alerts switch is read each time an alert would be set', () {
      FakeClock().run(() {
        final alerts = FakeRestAlerts();
        var enabled = false;
        final rest = timer(alerts: alerts, alertsEnabled: () => enabled)..start(60);
        expect(alerts.calls, isEmpty);
        rest.skip();
        expect(alerts.calls, isEmpty, reason: 'nothing to cancel');

        enabled = true;
        rest.start(60);
        expect(alerts.calls, ['schedule 60s']);

        // Switched off mid-rest: the next change drops the alert.
        enabled = false;
        rest.adjust(15);
        expect(alerts.calls, ['schedule 60s', 'cancel']);
        expect(alerts.pending, isNull);
      });
    });

    test('leaving cancels the alert, also after the countdown ran out', () async {
      final fake = FakeClock();
      await fake.run(() async {
        final alerts = FakeRestAlerts();
        RestTimerController(alerts: alerts)
          ..start(60)
          ..dispose();
        expect(alerts.calls, ['schedule 60s', 'cancel']);

        alerts.calls.clear();
        final rest = RestTimerController(alerts: alerts)..start(60);
        fake.advance(const Duration(seconds: 61));
        await Future<void>.delayed(const Duration(milliseconds: 300)); // one tick
        expect(rest.isRunning, isFalse);
        expect(alerts.calls, ['schedule 60s'], reason: 'a late alert must still arrive');
        rest.dispose();
        expect(alerts.calls, ['schedule 60s', 'cancel'],
            reason: 'an inexact alarm can fire after the countdown, so it is cancelled');
      });
    });

    test('a late alert from a finished rest is dropped once alerts are off', () async {
      final fake = FakeClock();
      await fake.run(() async {
        final alerts = FakeRestAlerts();
        var enabled = true;
        final rest = timer(alerts: alerts, alertsEnabled: () => enabled)..start(60);
        fake.advance(const Duration(seconds: 61));
        await Future<void>.delayed(const Duration(milliseconds: 300)); // one tick
        expect(rest.isRunning, isFalse);

        enabled = false;
        rest.start(60);
        expect(alerts.calls, ['schedule 60s', 'cancel']);
        expect(alerts.pending, isNull);
      });
    });
  });

  group('with the real alert service', () {
    late FakeNotificationsGateway os;
    late RestAlertService service;

    setUp(() async {
      os = FakeNotificationsGateway();
      service = RestAlertService(os);
      await service.init();
    });

    test('a schedule that completes after skip is dropped', () async {
      await FakeClock().run(() async {
        os.scheduleGate = Completer<void>();
        final rest = timer(alerts: service)..start(90);
        await pumpEventQueue();
        expect(os.log, ['cancel', 'schedule exact 18:01:30'], reason: 'the platform is busy');

        rest.skip();
        await pumpEventQueue();
        os.scheduleGate!.complete();
        await pumpEventQueue();
        expect(os.pending, isEmpty, reason: 'no alert for a rest that was skipped');
        expect(os.log.last, 'cancel');
      });
    });

    test('a skip before the platform is reached never schedules', () async {
      await FakeClock().run(() async {
        timer(alerts: service)
          ..start(90)
          ..skip();
        await pumpEventQueue();
        expect(os.log.where((l) => l.startsWith('schedule')), isEmpty);
        expect(os.pending, isEmpty);
      });
    });

    test('a new rest during a busy schedule leaves only the new alert', () async {
      await FakeClock().run(() async {
        os.scheduleGate = Completer<void>();
        final rest = timer(alerts: service)..start(90);
        await pumpEventQueue();
        rest.start(120);
        await pumpEventQueue();
        os.scheduleGate!.complete();
        await pumpEventQueue();
        expect(os.pending.values, [FakeClock.defaultStart.add(const Duration(seconds: 120))]);
      });
    });

    test('starting and adjusting rest never asks for permission', () async {
      await FakeClock().run(() async {
        timer(alerts: service)
          ..start(90)
          ..adjust(15)
          ..adjust(-15);
        await pumpEventQueue();
        expect(os.log, isNot(contains('requestPermission')));
        expect(os.pending.values, [clock.now().add(const Duration(seconds: 90))]);
      });
    });
  });
}
