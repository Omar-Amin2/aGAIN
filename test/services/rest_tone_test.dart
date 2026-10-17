import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/services/rest_alert_service.dart';
import 'package:workout_tracker/services/rest_tone.dart';

import '../support/fake_notifications.dart';
import '../support/harness.dart';

/// The rest-over tone the app plays itself on iOS, so it sounds on silent
/// (`settings.restOnSilent`, owner 18 Oct): armed with each end alert,
/// which then goes without a sound of its own, and disarmed with it.
class FakeRestTone implements RestTone {
  final log = <String>[];

  /// What [arm] answers: false is a session iOS refused.
  bool armable = true;

  @override
  Future<bool> arm({required DateTime endsAt, required RestSound sound, required bool vibrate}) async {
    log.add('arm ${endsAt.hour}:${endsAt.minute}:${endsAt.second} ${sound.id}${vibrate ? ' buzz' : ''}');
    return armable;
  }

  @override
  Future<void> disarm() async => log.add('disarm');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late FakeNotificationsGateway os;
  late FakeRestTone tone;
  setUp(() {
    os = FakeNotificationsGateway();
    tone = FakeRestTone();
  });

  final end = DateTime(2026, 1, 5, 18, 1, 30);
  const bell = RestAlertSound(RestSound.bell);

  test('a rest arms the tone and its alert goes muted; a skip disarms it', () async {
    await FakeClock().run(() async {
      final service = RestAlertService(os, tone);
      await service.init(sound: bell);
      service.setEnd(RestEndAlert(endsAt: end, exercise: 'Bench Press'));
      await service.settled;
      expect(tone.log, ['arm 18:1:30 bell buzz']);
      expect(os.log.last, 'schedule exact 18:01:30 in-app muted');

      // +15: armed again at the new end.
      service.setEnd(RestEndAlert(endsAt: end.add(const Duration(seconds: 15)), exercise: 'Bench Press'));
      await service.settled;
      expect(tone.log.last, 'arm 18:1:45 bell buzz');

      service.setEnd(null);
      await service.settled;
      expect(tone.log.last, 'disarm');
    });
  });

  test('a session iOS refuses leaves the alert its own sound', () async {
    await FakeClock().run(() async {
      tone.armable = false;
      final service = RestAlertService(os, tone);
      await service.init(sound: bell);
      service.setEnd(RestEndAlert(endsAt: end));
      await service.settled;
      expect(os.log.last, 'schedule exact 18:01:30 in-app');
      service.setEnd(null);
      await service.settled;
      expect(tone.log, ['arm 18:1:30 bell buzz'], reason: 'nothing armed, nothing to disarm');
    });
  });

  test("off, the phone's own sound, or no sound: no tone, and the alert sounds as before", () async {
    for (final sound in const [
      RestAlertSound(RestSound.bell, onSilent: false),
      RestAlertSound(RestSound.phone),
      RestAlertSound(RestSound.none),
    ]) {
      await FakeClock().run(() async {
        final os = FakeNotificationsGateway();
        final tone = FakeRestTone();
        final service = RestAlertService(os, tone);
        await service.init(sound: sound);
        service.setEnd(RestEndAlert(endsAt: end));
        await service.settled;
        expect(tone.log, isEmpty, reason: '$sound');
        expect(os.log.last, 'schedule exact 18:01:30 in-app', reason: '$sound');
      });
    }
  });

  test('turning it off mid-rest gives the alert its sound back and disarms the tone', () async {
    await FakeClock().run(() async {
      final service = RestAlertService(os, tone);
      await service.init(sound: bell);
      service.setEnd(RestEndAlert(endsAt: end));
      await service.settled;
      service.setSound(const RestAlertSound(RestSound.bell, onSilent: false));
      await service.settled;
      expect(tone.log, ['arm 18:1:30 bell buzz', 'disarm']);
      expect(os.log.last, 'schedule exact 18:01:30 in-app');
    });
  });

  group('MethodChannelRestTone', () {
    const channel = MethodChannel('workout_tracker/rest_tone');
    final calls = <MethodCall>[];
    tearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, null);
      calls.clear();
    });

    test('sends the end, the bundled file and the buzz; answers what Runner says', () async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        return call.method == 'arm' ? true : null;
      });
      final tone = MethodChannelRestTone();
      expect(await tone.arm(endsAt: end, sound: RestSound.chime, vibrate: false), isTrue);
      await tone.disarm();
      expect(calls.map((c) => c.method), ['arm', 'disarm']);
      expect(calls.first.arguments, {'endsAt': end.millisecondsSinceEpoch, 'file': 'rest_chime.caf', 'vibrate': false});
    });

    test("the phone's own sound has no file to play; a missing channel is no tone", () async {
      final tone = MethodChannelRestTone();
      expect(await tone.arm(endsAt: end, sound: RestSound.phone, vibrate: true), isFalse);
      // No handler: the background isolate's engine.
      expect(await tone.arm(endsAt: end, sound: RestSound.bell, vibrate: true), isFalse);
      await tone.disarm();
    });
  });
}
