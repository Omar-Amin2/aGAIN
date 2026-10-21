// The notification prompt is shown once, from the rest-alert card at the
// top of the first workout (its Allow), and never at launch or by Start.
// `main` awaits `RestAlertService.init()` before the first frame, so a
// prompt from there would cover a black screen on a fresh install. These
// tests watch the plugin's method channel, where the permission request
// would leave the app.

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/screens/main_shell.dart';
import 'package:workout_tracker/services/rest_alert_service.dart';
import 'package:workout_tracker/services/rest_sounds.dart';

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

  test("iOS: starting the alerts asks for nothing; the prompt waits for the workout's card", () async {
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

    // The one prompt, from the card's Allow: alert and sound, no badge.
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

    // Every channel at init, since a channel's importance can't change
    // later: the lock screen's, and the end alert's pair for the sound chosen
    // (P7: one pair per sound, RestChannels).
    final channels = {
      for (final c in calls.where((c) => c.method == 'createNotificationChannel'))
        (c.arguments as Map)['id']: (c.arguments as Map)['importance'],
    };
    const sound = RestAlertSound.fallback;
    expect(channels, {
      RestChannels.alarmId(sound): Importance.high.value,
      RestChannels.inAppId(sound.sound): Importance.defaultImportance.value,
      'workout_ongoing': Importance.defaultImportance.value,
    });
    final inApp = calls.singleWhere((c) =>
        c.method == 'createNotificationChannel' &&
        (c.arguments as Map)['id'] == RestChannels.inAppId(sound.sound));
    expect((inApp.arguments as Map)['enableVibration'], isFalse, reason: 'the app buzzes by itself');
  });

  testWidgets('launching the app and using it shows no prompt until a workout starts', (
    tester,
  ) async {
    final app = await pumpApp(tester);
    await openProgress(tester, ProgressSegment.history);
    await tester.tap(find.text('Home'));
    await tester.pumpAndSettle();
    expect(app.alerts.permissionRequests, 0);
  });

  testWidgets("starting the first workout shows no prompt either: only its card's Allow does", (tester) async {
    final s = await pumpSession(tester, firstWorkout: true);
    expect(s.alerts.permissionRequests, 0, reason: 'Start opened the workout without asking');
    expect(find.text('Hear when rest is over, even with your phone locked.'), findsOneWidget);
    await tester.tap(find.text('Allow'));
    await tester.pumpAndSettle();
    expect(s.alerts.permissionRequests, 1);
    expect(s.alerts.exactRequests, 0, reason: 'exact alarms are allowed in the fake');
  });
}
