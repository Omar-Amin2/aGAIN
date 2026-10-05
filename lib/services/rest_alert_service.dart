import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:timezone/data/latest_all.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;

import '../state/rest_timer_controller.dart';

/// Schedules a local notification for when rest ends, so the lifter hears
/// it with the phone locked or the app in the background.
class RestAlertService implements RestAlerts {
  RestAlertService([FlutterLocalNotificationsPlugin? plugin])
      : _plugin = plugin ?? FlutterLocalNotificationsPlugin();

  static const _id = 1114;

  final FlutterLocalNotificationsPlugin _plugin;
  bool _ready = false;
  bool _asked = false;
  bool _exact = false;

  Future<void> init() async {
    try {
      tzdata.initializeTimeZones();
      await _plugin.initialize(
        settings: const InitializationSettings(
          android: AndroidInitializationSettings('@mipmap/ic_launcher'),
          // Permission is requested the first time rest starts, in context.
          iOS: DarwinInitializationSettings(
            requestAlertPermission: false,
            requestSoundPermission: false,
            requestBadgePermission: false,
          ),
        ),
      );
      _ready = true;
    } catch (e) {
      debugPrint('Rest alerts unavailable: $e');
    }
  }

  /// Asks for notification permission once. Returns whether alerts can show.
  Future<bool> _ensurePermission() async {
    if (_asked) return true;
    _asked = true;
    final ios = _plugin.resolvePlatformSpecificImplementation<
        IOSFlutterLocalNotificationsPlugin>();
    final android = _plugin.resolvePlatformSpecificImplementation<
        AndroidFlutterLocalNotificationsPlugin>();
    final granted = await ios?.requestPermissions(alert: true, sound: true) ??
        await android?.requestNotificationsPermission() ??
        false;
    if (android != null) {
      _exact = await android.canScheduleExactNotifications() ?? false;
      if (!_exact) _exact = await android.requestExactAlarmsPermission() ?? false;
    }
    return granted;
  }

  @override
  Future<void> schedule(Duration after, {String? exercise}) async {
    if (!_ready) return;
    await _ensurePermission();
    await cancel();
    await _plugin.zonedSchedule(
      id: _id,
      scheduledDate: tz.TZDateTime.now(tz.UTC).add(after),
      title: 'Rest over',
      body: exercise == null ? 'Time for your next set.' : 'Next set of $exercise.',
      notificationDetails: const NotificationDetails(
        android: AndroidNotificationDetails(
          'rest_timer',
          'Rest timer',
          channelDescription: 'Tells you when rest between sets is over.',
          importance: Importance.high,
          priority: Priority.high,
          category: AndroidNotificationCategory.alarm,
        ),
        // In the foreground the app already buzzes; only play the sound.
        iOS: DarwinNotificationDetails(
          presentAlert: false,
          presentBanner: false,
          presentList: false,
          presentSound: true,
          interruptionLevel: InterruptionLevel.timeSensitive,
        ),
      ),
      // Exact timing when allowed; otherwise Android may deliver it late.
      androidScheduleMode: _exact
          ? AndroidScheduleMode.exactAllowWhileIdle
          : AndroidScheduleMode.inexactAllowWhileIdle,
    );  }

  @override
  Future<void> cancel() async {
    if (_ready) await _plugin.cancel(id: _id);
  }
}
