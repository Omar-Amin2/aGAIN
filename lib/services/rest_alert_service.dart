import 'package:clock/clock.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:timezone/data/latest_all.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;

import '../state/rest_timer_controller.dart';

/// The few plugin calls the rest alert makes, behind an interface so tests
/// can stand in for the platform.
abstract class NotificationsGateway {
  Future<void> initialize();

  /// Whether Android lets the app schedule exact alarms. Never prompts.
  Future<bool> canScheduleExact();

  /// Shows the OS notification prompt. Returns whether it was allowed.
  Future<bool> requestPermission();

  /// Posts notification [id] at [at]. With [exact] false, Android may
  /// deliver it a little late.
  Future<void> schedule({
    required int id,
    required DateTime at,
    required String title,
    required String body,
    required bool exact,
  });

  Future<void> cancel(int id);
}

/// [NotificationsGateway] on `flutter_local_notifications`.
class PluginNotificationsGateway implements NotificationsGateway {
  PluginNotificationsGateway([FlutterLocalNotificationsPlugin? plugin])
      : _plugin = plugin ?? FlutterLocalNotificationsPlugin();

  /// Android's status-bar icon for the alert: a white stopwatch
  /// (`res/drawable/ic_stat_rest.xml`, kept from resource shrinking by
  /// `res/raw/keep.xml`). Android draws small icons as a silhouette, so the
  /// full-colour launcher icon would show as a white square.
  static const androidSmallIcon = '@drawable/ic_stat_rest';

  /// The notification's accent on Android (icon and app name in the shade):
  /// the plate red of the app icon, `PlateColors.red`.
  static const androidAccent = Color(0xFFE0393E);

  final FlutterLocalNotificationsPlugin _plugin;

  IOSFlutterLocalNotificationsPlugin? get _ios => _plugin
      .resolvePlatformSpecificImplementation<IOSFlutterLocalNotificationsPlugin>();

  AndroidFlutterLocalNotificationsPlugin? get _android => _plugin
      .resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>();

  @override
  Future<void> initialize() async {
    tzdata.initializeTimeZones();
    await _plugin.initialize(
      settings: const InitializationSettings(
        android: AndroidInitializationSettings(androidSmallIcon),
        // Permission is asked before the first workout opens, not here.
        iOS: DarwinInitializationSettings(
          requestAlertPermission: false,
          requestSoundPermission: false,
          requestBadgePermission: false,
        ),
      ),
    );
  }

  @override
  Future<bool> canScheduleExact() async {
    final android = _android;
    if (android == null) return true;
    return await android.canScheduleExactNotifications() ?? false;
  }

  @override
  Future<bool> requestPermission() async =>
      await _ios?.requestPermissions(alert: true, sound: true) ??
      await _android?.requestNotificationsPermission() ??
      false;

  @override
  Future<void> schedule({
    required int id,
    required DateTime at,
    required String title,
    required String body,
    required bool exact,
  }) =>
      _plugin.zonedSchedule(
        id: id,
        scheduledDate: tz.TZDateTime.from(at.toUtc(), tz.UTC),
        title: title,
        body: body,
        notificationDetails: const NotificationDetails(
          android: AndroidNotificationDetails(
            'rest_timer',
            'Rest timer',
            channelDescription: 'Tells you when rest between sets is over.',
            importance: Importance.high,
            priority: Priority.high,
            category: AndroidNotificationCategory.alarm,
            icon: androidSmallIcon,
            color: androidAccent,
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
        androidScheduleMode: exact
            ? AndroidScheduleMode.exactAllowWhileIdle
            : AndroidScheduleMode.inexactAllowWhileIdle,
      );

  @override
  Future<void> cancel(int id) => _plugin.cancel(id: id);
}

/// Schedules a local notification for when rest ends, so the lifter hears
/// it with the phone locked or the app in the background.
///
/// Calls arrive unawaited from the timer, so they can overlap: a skip can
/// land while a schedule is still talking to the platform. Each call takes
/// a generation number; a call that finds a newer one after an await has
/// been overtaken, stops, and takes down an alert it already posted unless
/// a newer schedule replaced it.
class RestAlertService implements RestAlerts {
  RestAlertService([NotificationsGateway? gateway])
      : _gateway = gateway ?? PluginNotificationsGateway();

  static const _id = 1114;

  /// The plugin rejects times that aren't in the future, and an alert this
  /// close would arrive with the in-app one anyway.
  static const _minLead = Duration(seconds: 1);

  final NotificationsGateway _gateway;
  bool _ready = false;
  bool _exact = false;

  /// Bumped by every [schedule] and [cancel].
  int _generation = 0;

  /// The generation of the newest schedule handed to the platform.
  int _postedGeneration = 0;

  Future<void> init() async {
    try {
      await _gateway.initialize();
      _ready = true;
    } catch (e) {
      debugPrint('Rest alerts unavailable: $e');
      return;
    }
    await _refreshExact();
  }

  /// Exact alarms are never requested from here: without them Android uses
  /// an inexact alarm. Asking for them belongs in Settings.
  Future<void> _refreshExact() async {
    try {
      _exact = await _gateway.canScheduleExact();
    } catch (e) {
      _exact = false;
      debugPrint('Couldn\'t check exact alarms: $e');
    }
  }

  @override
  Future<bool> requestPermission() async {
    if (!_ready) return false;
    try {
      final granted = await _gateway.requestPermission();
      await _refreshExact();
      return granted;
    } catch (e) {
      debugPrint('Couldn\'t ask for notification permission: $e');
      return false;
    }
  }

  @override
  Future<void> schedule(DateTime endsAt, {String? exercise}) async {
    if (!_ready) return;
    final generation = ++_generation;
    bool overtaken() => generation != _generation;
    try {
      await _gateway.cancel(_id);
      if (overtaken() || endsAt.isBefore(clock.now().add(_minLead))) return;
      Future<void> post({required bool exact}) {
        _postedGeneration = generation;
        return _gateway.schedule(
          id: _id,
          at: endsAt,
          title: 'Rest over',
          body: exercise == null ? 'Time for your next set.' : 'Next set of $exercise.',
          exact: exact,
        );
      }

      try {
        await post(exact: _exact);
      } on PlatformException catch (e) {
        if (!_exact) rethrow;
        // Exact alarms were turned off in system settings.
        debugPrint('Exact rest alert refused, using an inexact one: $e');
        _exact = false;
        if (overtaken()) return;
        await post(exact: false);
      }
      // Skipped or cancelled while the platform was busy: nothing newer has
      // replaced this alert, so take it down.
      if (overtaken() && _postedGeneration == generation) await _gateway.cancel(_id);
    } catch (e) {
      debugPrint('Couldn\'t schedule the rest alert: $e');
    }
  }

  @override
  Future<void> cancel() async {
    if (!_ready) return;
    _generation++;
    try {
      await _gateway.cancel(_id);
    } catch (e) {
      debugPrint('Couldn\'t cancel the rest alert: $e');
    }
  }
}
