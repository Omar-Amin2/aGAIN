import 'dart:async';

import 'package:clock/clock.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/services/rest_alert_service.dart';

import '../support/fake_notifications.dart';
import '../support/harness.dart';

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

  test('posts at the absolute end time and never asks for permission', () async {
    await FakeClock().run(() async {
      final service = await ready();
      await service.schedule(inSeconds(90), exercise: 'Bench Press');
      expect(os.log, ['cancel', 'schedule exact 18:01:30']);
      expect(os.pending.values, [inSeconds(90)]);
    });
  });

  test('an end time less than a second away is not scheduled', () async {
    await FakeClock().run(() async {
      final service = await ready();
      await service.schedule(clock.now().add(const Duration(milliseconds: 500)));
      await service.schedule(clock.now().subtract(const Duration(seconds: 5)));
      expect(os.pending, isEmpty);
      expect(os.log, ['cancel', 'cancel']);
    });
  });

  test('without exact alarms it schedules an inexact alert and doesn\'t ask for them', () async {
    os.exactAllowed = false;
    await FakeClock().run(() async {
      final service = await ready();
      await service.schedule(inSeconds(60));
      expect(os.log, ['cancel', 'schedule inexact 18:01:00']);
      expect(os.pending, hasLength(1));
    });
  });

  test('exact alarms revoked: one inexact retry, then inexact from then on', () async {
    final errors = await uncaught(() async {
      final service = await ready();
      os.exactRevoked = true;
      await service.schedule(inSeconds(60));
      expect(os.log, ['cancel', 'schedule exact 18:01:00', 'schedule inexact 18:01:00']);
      expect(os.pending, hasLength(1));

      os.log.clear();
      await service.schedule(inSeconds(90));
      expect(os.log, ['cancel', 'schedule inexact 18:01:30']);
    });
    expect(errors, isEmpty);
  });

  test('any other plugin failure is reported, not thrown', () async {
    os.scheduleError = StateError('plugin broke');
    final errors = await uncaught(() async {
      final service = await ready();
      // Unawaited, as the timer calls it.
      unawaited(service.schedule(inSeconds(60)));
    });
    expect(errors, isEmpty);
    expect(printed.single, contains('plugin broke'));
  });

  test('a cancel while the platform is busy takes the alert back down', () async {
    await FakeClock().run(() async {
      final service = await ready();
      os.scheduleGate = Completer<void>();
      final scheduled = service.schedule(inSeconds(60));
      await pumpEventQueue();
      await service.cancel();
      os.scheduleGate!.complete();
      await scheduled;
      expect(os.pending, isEmpty);
      expect(os.log, ['cancel', 'schedule exact 18:01:00', 'cancel', 'cancel']);
    });
  });

  test('requestPermission asks the OS; init failure turns everything off', () async {
    final service = await ready();
    expect(await service.requestPermission(), isTrue);
    expect(os.log, ['requestPermission']);

    final broken = FakeNotificationsGateway()..initError = StateError('no plugin');
    final off = RestAlertService(broken);
    await off.init();
    expect(await off.requestPermission(), isFalse);
    await off.schedule(DateTime.now().add(const Duration(minutes: 1)));
    await off.cancel();
    expect(broken.log, isEmpty);
  });
}
