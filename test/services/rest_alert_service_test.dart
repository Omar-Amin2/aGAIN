import 'dart:async';
import 'dart:io';

import 'package:clock/clock.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/services/rest_alert_service.dart';

import '../support/fake_notifications.dart';
import '../support/harness.dart';

/// The desired-state alerts service (roadmap §3.11) on a fake platform.
void main() {
  late FakeNotificationsGateway os;
  late List<String> printed;
  late DebugPrintCallback savedPrint;

  setUp(() {
    os = FakeNotificationsGateway();
    printed = [];
    savedPrint = debugPrint;
    debugPrint = (String? message, {int? wrapWidth}) => printed.add(message ?? '');
  });
  tearDown(() => debugPrint = savedPrint);

  Future<RestAlertService> ready() async {
    final service = RestAlertService(os);
    await service.init();
    return service;
  }

  /// Runs [body] on the fake clock and returns the errors nobody caught.
  Future<List<Object>> uncaught(Future<void> Function() body) {
    final errors = <Object>[];
    final done = Completer<void>();
    runZonedGuarded(() async {
      await FakeClock().run(body);
      await pumpEventQueue();
      done.complete();
    }, (e, _) {
      errors.add(e);
      if (!done.isCompleted) done.complete();
    });
    return done.future.then((_) => errors);
  }

  DateTime inSeconds(int s) => clock.now().add(Duration(seconds: s));
  RestEndAlert endIn(int s, {bool inApp = true}) =>
      RestEndAlert(endsAt: inSeconds(s), exercise: 'Bench Press', inApp: inApp);

  test('posts at the absolute end time, after taking down the last one', () async {
    await FakeClock().run(() async {
      final service = await ready();
      service.setEnd(endIn(90));
      await pumpEventQueue();
      expect(os.log, ['cancel 1114', 'schedule exact 18:01:30 in-app']);
      expect(os.pending, {RestAlertService.endId: inSeconds(90)});
    });
  });

  test('a past endsAt (or one under a second away) schedules nothing', () async {
    await FakeClock().run(() async {
      final service = await ready();
      service.setEnd(RestEndAlert(endsAt: clock.now().subtract(const Duration(seconds: 5))));
      await pumpEventQueue();
      service.setEnd(RestEndAlert(endsAt: clock.now().add(const Duration(milliseconds: 500))));
      await pumpEventQueue();
      expect(os.pending, isEmpty);
      expect(os.log, ['cancel 1114', 'cancel 1114']);
    });
  });

  test('a cancel during an in-flight schedule ends with nothing scheduled', () async {
    await FakeClock().run(() async {
      final service = await ready();
      os.scheduleGate = Completer<void>();
      service.setEnd(endIn(60));
      await pumpEventQueue();
      expect(os.log, ['cancel 1114', 'schedule exact 18:01:00 in-app'], reason: 'the platform is busy');

      service.setEnd(null);
      await pumpEventQueue();
      expect(os.log, hasLength(2), reason: 'one call at a time: the cancel waits');
      os.scheduleGate!.complete();
      await pumpEventQueue();
      expect(os.pending, isEmpty, reason: 'no alert for a rest that was skipped');
      expect(os.log.last, 'cancel 1114');
    });
  });

  test('a new rest during a busy schedule leaves only the new alert; wishes in between are skipped', () async {
    await FakeClock().run(() async {
      final service = await ready();
      os.scheduleGate = Completer<void>();
      service.setEnd(endIn(90));
      await pumpEventQueue();
      service
        ..setEnd(endIn(100))
        ..setEnd(null)
        ..setEnd(endIn(120));
      os.scheduleGate!.complete();
      await pumpEventQueue();
      expect(os.pending.values, [inSeconds(120)]);
      expect(os.log.where((l) => l.startsWith('schedule')), hasLength(2), reason: 'only the latest wish');
    });
  });

  test('the same wish twice is one schedule', () async {
    await FakeClock().run(() async {
      final service = await ready();
      final alert = endIn(90);
      service
        ..setEnd(alert)
        ..setEnd(alert);
      await pumpEventQueue();
      service.setEnd(alert);
      await pumpEventQueue();
      expect(os.log.where((l) => l.startsWith('schedule')), hasLength(1));
    });
  });

  test('a PlatformException from an exact schedule gives one inexact retry, then inexact', () async {
    final errors = await uncaught(() async {
      final service = await ready();
      os.exactRevoked = true;
      service.setEnd(endIn(60));
      await pumpEventQueue();
      expect(os.log, ['cancel 1114', 'schedule exact 18:01:00 in-app', 'schedule inexact 18:01:00 in-app']);
      expect(os.pending, hasLength(1));

      os.log.clear();
      service.setEnd(endIn(90));
      await pumpEventQueue();
      expect(os.log, ['cancel 1114', 'schedule inexact 18:01:30 in-app']);
    });
    expect(errors, isEmpty);
  });

  test('without exact alarms it schedules inexact and never asks for them', () async {
    os.exactAllowed = false;
    await FakeClock().run(() async {
      final service = await ready();
      service.setEnd(endIn(60));
      await pumpEventQueue();
      expect(os.log, ['cancel 1114', 'schedule inexact 18:01:00 in-app']);
    });
  });

  test('any other plugin failure is reported, not thrown', () async {
    os.scheduleError = StateError('plugin broke');
    final errors = await uncaught(() async {
      final service = await ready();
      service.setEnd(endIn(60));
      service.setOngoing(RestOngoing(endsAt: inSeconds(60), title: 'Resting', body: ''));
    });
    expect(errors, isEmpty);
    expect(printed.single, contains('plugin broke'));
  });

  test('setEnd and setOngoing never request a permission', () async {
    await FakeClock().run(() async {
      final service = await ready();
      service
        ..setEnd(endIn(90))
        ..setOngoing(RestOngoing(endsAt: inSeconds(90), title: 'Resting · Bench Press', body: 'Next: Set 2'))
        ..setEnd(endIn(105, inApp: false))
        ..setEnd(null)
        ..setOngoing(null);
      await pumpEventQueue();
      expect(os.log, isNot(anyOf(contains('requestPermission'), contains('requestExactAlarms'))));
    });
  });

  test('the visible/hidden switch changes the channel', () async {
    await FakeClock().run(() async {
      final service = await ready();
      final end = inSeconds(90);
      service.setEnd(RestEndAlert(endsAt: end));
      await pumpEventQueue();
      expect(os.channels[RestAlertService.endId], 'in-app');

      service.setEnd(RestEndAlert(endsAt: end, inApp: false));
      await pumpEventQueue();
      expect(os.channels[RestAlertService.endId], 'heads-up');
      expect(os.pending.values, [end], reason: 'the same end time');
      expect(os.log.last, 'schedule exact 18:01:30 heads-up');
    });
  });

  test('the ongoing countdown: posted with the end, times out 5 minutes after it, taken down', () async {
    await FakeClock().run(() async {
      final service = await ready();
      final end = inSeconds(90);
      service.setOngoing(RestOngoing(endsAt: end, title: 'Resting · Bench Press', body: 'Next: Set 3'));
      await pumpEventQueue();
      final shown = os.ongoing[RestAlertService.ongoingId]!;
      expect((shown.endsAt, shown.title, shown.body), (end, 'Resting · Bench Press', 'Next: Set 3'));
      expect(shown.timeout, const Duration(seconds: 90 + 300));

      service.setOngoing(null);
      await pumpEventQueue();
      expect(os.ongoing, isEmpty);
      expect(os.log.last, 'cancel 1115');
    });
  });

  test('past zero the countdown reads as the alert does and counts up, gone 5 minutes after the end', () async {
    await FakeClock().run(() async {
      final service = await ready();
      final end = inSeconds(-30);
      const next = 'Bench Press · Set 3 · 8 × 60 kg';
      final over = RestOngoing.resting(endsAt: end, exercise: 'Bench Press', next: next, overtime: true);
      expect((over.title, over.body), ('Rest over · Bench Press', 'Next: $next'));
      expect(over.body, RestEndAlert(endsAt: end, exercise: 'Bench Press', next: next).body,
          reason: 'the same words as the rest-over alert beside it');
      expect(RestOngoing.resting(endsAt: end, overtime: true).body,
          RestEndAlert(endsAt: end).body, reason: 'not "Your next set is up when this ends."');
      service.setOngoing(over);
      await pumpEventQueue();
      final shown = os.ongoing[RestAlertService.ongoingId]!;
      expect(os.ongoingCountsUp[RestAlertService.ongoingId], isTrue, reason: '"00:30", not "−00:30"');
      expect(shown.timeout, const Duration(seconds: 300 - 30), reason: 'from the end, not from the post');

      // Still counting down: down.
      service.setOngoing(RestOngoing.resting(endsAt: inSeconds(60), exercise: 'Bench Press'));
      await pumpEventQueue();
      expect(os.ongoing[RestAlertService.ongoingId]!.title, 'Resting · Bench Press');
      expect(os.ongoingCountsUp[RestAlertService.ongoingId], isFalse);

      // Posted again once the overtime is over: nothing left to show.
      service.setOngoing(RestOngoing.resting(endsAt: inSeconds(-301), overtime: true));
      await pumpEventQueue();
      expect(os.ongoing, isEmpty);
      expect(os.log.last, 'cancel 1115');
    });
  });

  test('between rests the workout: its clock counting up, Complete set, up for hours; paused, no clock or buttons',
      () async {
    await FakeClock().run(() async {
      final service = await ready();
      final since = inSeconds(-1200);
      const target = RestActionTarget(sessionId: 's1', generation: 4, next: 'Bench Press · Set 2 · 8 × 60 kg');
      service.setOngoing(RestOngoing.between(
          headline: 'Bench Press', detail: 'Set 2 of 3 · 8 × 60 kg', clockStart: since, target: target, canComplete: true));
      await pumpEventQueue();
      final shown = os.ongoing[RestAlertService.ongoingId]!;
      expect((shown.endsAt, shown.title, shown.body), (since, 'Bench Press', 'Set 2 of 3 · 8 × 60 kg'));
      expect(shown.timeout, RestAlertService.workoutFor);
      expect(os.ongoingCountsUp[RestAlertService.ongoingId], isTrue);
      expect(os.ongoingChronometer[RestAlertService.ongoingId], isTrue);
      expect([for (final (k, _) in os.ongoingActions[RestAlertService.ongoingId]!) k], [RestActionKind.complete]);
      expect(RestActionTarget.decode(os.ongoingPayloads[RestAlertService.ongoingId]), target);

      service.setOngoing(RestOngoing.between(
          headline: 'Bench Press',
          detail: 'Set 2 of 3 · 8 × 60 kg',
          clockStart: since,
          pausedAt: clock.now(),
          target: target,
          canComplete: true));
      await pumpEventQueue();
      expect(os.ongoing[RestAlertService.ongoingId]!.title, 'Workout paused');
      expect(os.ongoingChronometer[RestAlertService.ongoingId], isFalse);
      expect(os.ongoingActions[RestAlertService.ongoingId], isEmpty);
    });
  });

  test("a fresh process leaves the OS alone until asked: a killed run's alarm still fires", () async {
    await FakeClock().run(() async {
      os.pending[RestAlertService.endId] = inSeconds(30);
      final service = await ready();
      service.setOngoing(null);
      await pumpEventQueue();
      expect(os.pending, hasLength(1), reason: 'only the countdown was asked about');
      expect(os.log, ['cancel 1115']);

      service.setEnd(null);
      await pumpEventQueue();
      expect(os.pending, isEmpty, reason: 'asked for none: the first wish is always applied');
    });
  });

  test('wasLate: true only when 1114 is still pending 5 s after endsAt', () async {
    final time = FakeClock();
    await time.run(() async {
      final service = await ready();
      final end = inSeconds(60);
      service.setEnd(RestEndAlert(endsAt: end));
      await pumpEventQueue();

      time.advance(const Duration(seconds: 62));
      expect(await service.wasLate(end), isFalse, reason: 'too soon to tell');
      expect(os.log, isNot(contains('pending')));

      time.advance(const Duration(seconds: 10));
      expect(await service.wasLate(end), isTrue, reason: 'the phone held it back');

      os.deliver(RestAlertService.endId);
      expect(await service.wasLate(end), isFalse, reason: 'it arrived');
    });
  });

  test('refreshPermissions reads the OS, and posts the alert again once exact alarms are allowed', () async {
    os.exactAllowed = false;
    await FakeClock().run(() async {
      final service = await ready();
      service.setEnd(endIn(120));
      await pumpEventQueue();
      expect(os.log.last, 'schedule inexact 18:02:00 in-app');

      expect(await service.refreshPermissions(), const RestPermissionStatus(notifications: true, exact: false));
      os.exactAllowed = true;
      expect(await service.refreshPermissions(), const RestPermissionStatus(notifications: true, exact: true));
      await pumpEventQueue();
      expect(os.log.last, 'schedule exact 18:02:00 in-app', reason: 'now on time');
    });
  });

  test('Android before 12 has no exact-alarm switch: no answer to show, and alerts still go exact', () async {
    os.exactSwitch = false;
    os.exactAllowed = false; // ignored: there is nothing to turn off
    await FakeClock().run(() async {
      final service = await ready();
      expect(await service.refreshPermissions(), const RestPermissionStatus(notifications: true));
      service.setEnd(endIn(90));
      await pumpEventQueue();
      expect(os.log.last, 'schedule exact 18:01:30 in-app');
    });

    // The version can't be read: the plugin's answer stands.
    os
      ..exactSwitch = null
      ..exactAllowed = false;
    final service = await ready();
    expect((await service.refreshPermissions()).exact, isFalse);
  });

  test('iOS: no exact alarms to ask for, no ongoing countdown', () async {
    os.android = false;
    final service = await ready();
    expect(await service.requestExactAlarms(), isTrue);
    expect((await service.refreshPermissions()).exact, isNull);
    expect(os.log, isNot(contains('requestExactAlarms')));
  });

  test('the two requests ask the OS; init failure turns everything off', () async {
    final service = await ready();
    expect(await service.requestNotificationPermission(), isTrue);
    os.exactAllowed = false;
    expect(await service.requestExactAlarms(), isTrue);
    expect(os.log.where((l) => l.startsWith('request')), ['requestPermission', 'requestExactAlarms']);

    final broken = FakeNotificationsGateway()..initError = StateError('no plugin');
    final off = RestAlertService(broken);
    await off.init();
    expect(await off.requestNotificationPermission(), isFalse);
    expect(await off.wasLate(DateTime(2020)), isFalse);
    off
      ..setEnd(RestEndAlert(endsAt: DateTime.now().add(const Duration(minutes: 1))))
      ..setOngoing(null);
    await pumpEventQueue();
    expect(broken.log, isEmpty);
  });

  test("Settings' Open settings opens the app's notification page and asks for nothing", () async {
    final service = await ready();
    expect(await service.openNotificationSettings(), isTrue);
    expect(os.log.where((l) => l.startsWith('request') || l.startsWith('open')), ['openNotificationSettings']);

    final broken = FakeNotificationsGateway()..initError = StateError('no plugin');
    final off = RestAlertService(broken);
    await off.init();
    expect(await off.openNotificationSettings(), isFalse);
    expect(broken.log, isEmpty);
  });

  test('Android asks for exact alarms with SCHEDULE_EXACT_ALARM, never USE_EXACT_ALARM (Play policy)', () {
    final manifest = File('android/app/src/main/AndroidManifest.xml').readAsStringSync();
    expect(manifest, contains('android.permission.SCHEDULE_EXACT_ALARM'));
    expect(manifest, isNot(contains('android.permission.USE_EXACT_ALARM')));
  });

  test('iOS has the Time Sensitive entitlement the rest-over alert asks for, so a Focus lets it through', () {
    final entitlements = File('ios/Runner/Runner.entitlements').readAsStringSync();
    expect(entitlements,
        matches(RegExp(r'<key>com\.apple\.developer\.usernotifications\.time-sensitive</key>\s*<true/>')));
    // The two go together: without the level the entitlement does nothing,
    // and without the entitlement iOS ignores the level.
    expect(File('lib/services/rest_alert_service.dart').readAsStringSync(), contains('InterruptionLevel.timeSensitive'));
  });
}
