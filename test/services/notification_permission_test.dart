// The notification prompt is shown once, before the first workout, and
// never at launch. `main` awaits `RestAlertService.init()` before the first
// frame, so a prompt from there would cover a black screen on a fresh
// install. These tests watch the plugin's method channel, where the
// permission request would leave the app.

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/services/rest_alert_service.dart';

import '../support/harness.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('dexterous.com/flutter/local_notifications');
  late List<MethodCall> calls;

  setUp(() {
    calls = [];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      channel,
      (call) async {
        calls.add(call);
        return switch (call.method) {
          'initialize' || 'requestPermissions' || 'requestNotificationsPermission' => true,
          'canScheduleExactNotifications' => true,
          _ => null,
        };
      },
    );
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      channel,
      null,
    );
    debugDefaultTargetPlatformOverride = null;
  });

  test('iOS: starting the alerts asks for nothing; the prompt waits for the workout', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    FlutterLocalNotificationsPlatform.instance = IOSFlutterLocalNotificationsPlugin();
    final service = RestAlertService(PluginNotificationsGateway());

    await service.init();
    final init = calls.singleWhere((c) => c.method == 'initialize');
    // The plugin's own defaults ask for alert, sound and badge at init.
    const flags = [
      'requestAlertPermission',
      'requestSoundPermission',
      'requestBadgePermission',
      'requestProvisionalPermission',
      'requestCriticalPermission',
      'requestProvidesAppNotificationSettings',
    ];
    final sent = init.arguments as Map;
    expect({for (final f in flags) f: sent[f]}, {for (final f in flags) f: false});
    expect(calls.map((c) => c.method), isNot(contains('requestPermissions')));

    // The one prompt, from startWorkout: alert and sound, no badge.
    expect(await service.requestNotificationPermission(), isTrue);
    final ask = calls.singleWhere((c) => c.method == 'requestPermissions');
    expect(
      ask.arguments,
      allOf(
        containsPair('alert', true),
        containsPair('sound', true),
        containsPair('badge', false),
        containsPair('provisional', false),
      ),
    );
  });

  test('Android: starting the alerts asks for nothing either', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    FlutterLocalNotificationsPlatform.instance = AndroidFlutterLocalNotificationsPlugin();
    await RestAlertService(PluginNotificationsGateway()).init();
    expect(calls.map((c) => c.method), isNot(contains('requestNotificationsPermission')));
    expect(calls.map((c) => c.method), isNot(contains('requestExactAlarmsPermission')));

    // Every channel at init, since a channel's importance can't change later.
    final channels = {
      for (final c in calls.where((c) => c.method == 'createNotificationChannel'))
        (c.arguments as Map)['id']: (c.arguments as Map)['importance'],
    };
    expect(channels, {
      'rest_timer': Importance.high.value,
      'rest_timer_inapp': Importance.defaultImportance.value,
      'rest_countdown': Importance.low.value,
    });
    final inApp = calls.singleWhere((c) =>
        c.method == 'createNotificationChannel' && (c.arguments as Map)['id'] == 'rest_timer_inapp');
    expect((inApp.arguments as Map)['enableVibration'], isFalse, reason: 'the app buzzes by itself');
  });

  testWidgets('launching the app and using it shows no prompt until a workout starts', (
    tester,
  ) async {
    final app = await pumpApp(tester);
    await tester.tap(find.text('History'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Home'));
    await tester.pumpAndSettle();
    expect(app.alerts.permissionRequests, 0);
  });
}
