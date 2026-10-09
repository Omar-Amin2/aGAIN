import 'dart:async';

import 'package:clock/clock.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:timezone/data/latest_all.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;

import '../config/rest_limits.dart';

/// The end-of-rest alert the timer wants posted: one at a time, at an
/// absolute time, so however long the platform takes, the alert and the
/// countdown on screen end together.
@immutable
class RestEndAlert {
  const RestEndAlert({required this.endsAt, this.exercise, this.next, this.inApp = true});

  final DateTime endsAt;

  /// The exercise rested after ("Next set of Bench Press."), when [next]
  /// isn't known.
  final String? exercise;

  /// What comes next: "Bench Press · Set 3 · 8 × 60 kg".
  final String? next;

  /// The app is in front: the quieter in-app channel, since the app buzzes
  /// by itself. Otherwise the heads-up one, which also shows on the lock
  /// screen.
  final bool inApp;

  String get title => 'Rest over';

  String get body => next != null
      ? 'Next: $next'
      : exercise != null
          ? 'Next set of $exercise.'
          : 'Time for your next set.';

  @override
  bool operator ==(Object other) =>
      other is RestEndAlert &&
      other.endsAt == endsAt &&
      other.exercise == exercise &&
      other.next == next &&
      other.inApp == inApp;

  @override
  int get hashCode => Object.hash(endsAt, exercise, next, inApp);

  @override
  String toString() => 'RestEndAlert($endsAt, ${inApp ? 'in-app' : 'heads-up'})';
}

/// The Android lock-screen countdown (display only, no buttons): a silent
/// ongoing notification whose chronometer counts down to [endsAt].
@immutable
class RestOngoing {
  const RestOngoing({required this.endsAt, required this.title, required this.body});

  final DateTime endsAt;

  /// "Resting · Bench Press".
  final String title;

  /// "Next: Bench Press · Set 3 · 8 × 60 kg".
  final String body;

  @override
  bool operator ==(Object other) =>
      other is RestOngoing && other.endsAt == endsAt && other.title == title && other.body == body;

  @override
  int get hashCode => Object.hash(endsAt, title, body);
}

/// What the OS allows rest alerts to do, for the Settings status line and
/// the permission card.
@immutable
class RestPermissionStatus {
  const RestPermissionStatus({this.notifications, this.exact});

  static const unknown = RestPermissionStatus();

  /// Whether alerts can show; null when the OS can't say.
  final bool? notifications;

  /// Android 12+: whether exact alarms are allowed (the lifter can turn
  /// them off there). Null on iOS and older Androids, which have no switch.
  final bool? exact;

  /// Alerts can be minutes late: the "Exact timing" step applies.
  bool get exactDenied => exact == false;

  @override
  bool operator ==(Object other) =>
      other is RestPermissionStatus && other.notifications == notifications && other.exact == exact;

  @override
  int get hashCode => Object.hash(notifications, exact);
}

/// Where the rest timer's alerts go (roadmap §3.11). The timer says what it
/// wants ([setEnd], [setOngoing]) after every change; this makes it so.
/// None of these calls asks for a permission except the two `request`s,
/// which only the permission flow makes, before a workout, never mid-set.
/// None of them throws.
abstract class RestAlerts {
  /// The end alert wanted now; null for none. Replaces any earlier one.
  void setEnd(RestEndAlert? alert);

  /// The lock-screen countdown wanted now; null for none.
  void setOngoing(RestOngoing? ongoing);

  /// Reads what the OS allows now (on resume, and for Settings).
  Future<RestPermissionStatus> refreshPermissions();

  /// Shows the OS notification prompt. Returns whether alerts are allowed.
  Future<bool> requestNotificationPermission();

  /// Android 12+: opens "Alarms & reminders". Returns whether exact alarms
  /// are allowed afterwards (true where there is nothing to allow).
  Future<bool> requestExactAlarms();

  /// Opens the app's notification page in the phone's settings, for alerts
  /// blocked there (the OS never prompts twice). Settings' status line
  /// calls it from a tap; returns whether the page opened.
  Future<bool> openNotificationSettings();

  /// Whether the end alert for a rest that ended at [endsAt] is still
  /// waiting to be delivered more than a few seconds after it: the phone
  /// held it back (an inexact alarm, a battery killer).
  Future<bool> wasLate(DateTime endsAt);
}

/// The few plugin calls the rest alerts make, behind an interface so tests
/// can stand in for the platform.
abstract class NotificationsGateway {
  /// Starts the plugin and creates the channels. Never prompts.
  Future<void> initialize();

  /// Whether this is Android, where exact alarms and the ongoing countdown
  /// exist.
  bool get isAndroid;

  /// Whether the OS lets notifications show; null when it can't say.
  Future<bool?> notificationsEnabled();

  /// Whether Android lets the app schedule exact alarms. Never prompts.
  /// Below Android 12 always true: there is no switch to turn them off.
  Future<bool> canScheduleExact();

  /// Whether the phone has Android 12's exact-alarm switch ("Alarms &
  /// reminders", API 31+); false on iOS and older Androids, null when it
  /// can't say.
  Future<bool?> hasExactAlarmSwitch();

  /// Shows the OS notification prompt. Returns whether it was allowed.
  Future<bool> requestPermission();

  /// Opens Android's "Alarms & reminders" page for the app.
  Future<void> requestExactAlarms();

  /// Opens the app's notification settings (Android, iOS). Returns whether
  /// a page opened.
  Future<bool> openNotificationSettings();

  /// Posts notification [id] at [at]. With [exact] false, Android may
  /// deliver it a little late. [inApp] picks the in-app channel.
  Future<void> schedule({
    required int id,
    required DateTime at,
    required String title,
    required String body,
    required bool exact,
    required bool inApp,
  });

  /// Shows (or updates) the ongoing countdown [id] to [endsAt], which the
  /// OS removes after [timeout]. Android only.
  Future<void> showOngoing({
    required int id,
    required DateTime endsAt,
    required String title,
    required String body,
    required Duration timeout,
  });

  Future<void> cancel(int id);

  /// The ids of the scheduled notifications not delivered yet.
  Future<Set<int>> pendingIds();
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

  /// End of rest with the app hidden: heads-up and on the lock screen.
  static const alarmChannel = AndroidNotificationChannel(
    'rest_timer',
    'Rest timer',
    description: 'Tells you when rest between sets is over.',
    importance: Importance.high,
  );

  /// End of rest with the app in front: a sound, no vibration (the app
  /// buzzes by itself) and no heads-up over the workout.
  static const inAppChannel = AndroidNotificationChannel(
    'rest_timer_inapp',
    'Rest timer (in the app)',
    description: 'The sound when rest is over while the app is open.',
    enableVibration: false,
  );

  /// The countdown on the lock screen: silent.
  static const countdownChannel = AndroidNotificationChannel(
    'rest_countdown',
    'Rest countdown',
    description: 'The time left in your rest, on the lock screen.',
    importance: Importance.low,
    playSound: false,
    enableVibration: false,
    showBadge: false,
  );

  IOSFlutterLocalNotificationsPlugin? get _ios => _plugin
      .resolvePlatformSpecificImplementation<IOSFlutterLocalNotificationsPlugin>();

  AndroidFlutterLocalNotificationsPlugin? get _android => _plugin
      .resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>();

  @override
  bool get isAndroid => _android != null;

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
    // All at init: a channel's importance can't change once it exists.
    final android = _android;
    if (android != null) {
      for (final channel in const [alarmChannel, inAppChannel, countdownChannel]) {
        await android.createNotificationChannel(channel);
      }
    }
  }

  @override
  Future<bool?> notificationsEnabled() async {
    final android = _android;
    if (android != null) return android.areNotificationsEnabled();
    return (await _ios?.checkPermissions())?.isEnabled;
  }

  @override
  Future<bool> canScheduleExact() async {
    final android = _android;
    if (android == null) return true;
    return await android.canScheduleExactNotifications() ?? false;
  }

  /// Android's version (`Build.VERSION.SDK_INT`), answered by
  /// `MainActivity.kt`: the plugin has no call for it, and a device-info
  /// package for one number isn't worth a dependency.
  static const deviceChannel = MethodChannel('workout_tracker/device');

  /// Android 12, which brought the exact-alarm switch.
  static const exactAlarmSwitchSdk = 31;

  @override
  Future<bool?> hasExactAlarmSwitch() async {
    if (_android == null) return false;
    final sdk = await deviceChannel.invokeMethod<int>('androidSdk');
    return sdk == null ? null : sdk >= exactAlarmSwitchSdk;
  }

  @override
  Future<bool> requestPermission() async =>
      await _ios?.requestPermissions(alert: true, sound: true) ??
      await _android?.requestNotificationsPermission() ??
      false;

  @override
  Future<void> requestExactAlarms() async {
    await _android?.requestExactAlarmsPermission();
  }

  @override
  Future<bool> openNotificationSettings() async =>
      await _android?.openAppNotificationSettings() ??
      await _ios?.openAppNotificationSettings() ??
      false;

  @override
  Future<void> schedule({
    required int id,
    required DateTime at,
    required String title,
    required String body,
    required bool exact,
    required bool inApp,
  }) {
    final channel = inApp ? inAppChannel : alarmChannel;
    return _plugin.zonedSchedule(
      id: id,
      scheduledDate: tz.TZDateTime.from(at.toUtc(), tz.UTC),
      title: title,
      body: body,
      notificationDetails: NotificationDetails(
        android: AndroidNotificationDetails(
          channel.id,
          channel.name,
          channelDescription: channel.description,
          importance: channel.importance,
          priority: inApp ? Priority.defaultPriority : Priority.high,
          enableVibration: channel.enableVibration,
          category: AndroidNotificationCategory.alarm,
          visibility: NotificationVisibility.public,
          icon: androidSmallIcon,
          color: androidAccent,
        ),
        iOS: DarwinNotificationDetails(
          // In front, the app buzzes; only play the sound.
          presentAlert: !inApp,
          presentBanner: !inApp,
          presentList: !inApp,
          presentSound: true,
          interruptionLevel: InterruptionLevel.timeSensitive,
        ),
      ),
      androidScheduleMode:
          exact ? AndroidScheduleMode.exactAllowWhileIdle : AndroidScheduleMode.inexactAllowWhileIdle,
    );
  }

  @override
  Future<void> showOngoing({
    required int id,
    required DateTime endsAt,
    required String title,
    required String body,
    required Duration timeout,
  }) async {
    if (_android == null) return;
    await _plugin.show(
      id: id,
      title: title,
      body: body,
      notificationDetails: NotificationDetails(
        android: AndroidNotificationDetails(
          countdownChannel.id,
          countdownChannel.name,
          channelDescription: countdownChannel.description,
          importance: Importance.low,
          priority: Priority.low,
          playSound: false,
          enableVibration: false,
          ongoing: true,
          autoCancel: false,
          onlyAlertOnce: true,
          showWhen: true,
          when: endsAt.millisecondsSinceEpoch,
          // Counts down to `when` (every Android this build supports, API 24+).
          usesChronometer: true,
          chronometerCountDown: true,
          timeoutAfter: timeout.inMilliseconds,
          category: AndroidNotificationCategory.stopwatch,
          visibility: NotificationVisibility.public,
          channelShowBadge: false,
          icon: androidSmallIcon,
          color: androidAccent,
        ),
      ),
    );
  }

  @override
  Future<void> cancel(int id) => _plugin.cancel(id: id);

  @override
  Future<Set<int>> pendingIds() async =>
      {for (final r in await _plugin.pendingNotificationRequests()) r.id};
}

/// One kind of notification the service keeps in step with what the timer
/// wants.
class _Slot<T> {
  /// What the timer asked for last.
  T? want;

  /// What was last handed to the platform.
  T? applied;

  /// Whether the timer has asked for anything yet. Until then the service
  /// leaves the OS alone: an alarm from a run that was killed mid-rest
  /// must still go off.
  bool requested = false;

  /// Whether [applied] is what the OS has. False in a fresh process, and
  /// after a change that needs the alert posted again (exact alarms
  /// allowed meanwhile).
  bool known = false;

  bool get dirty => requested && (!known || want != applied);

  void ask(T? value) {
    want = value;
    requested = true;
  }
}

/// The rest timer's notifications (roadmap §3.11): the end-of-rest alert
/// (id [endId]), on the in-app or the heads-up channel, and the Android
/// lock-screen countdown (id [ongoingId]).
///
/// The timer hands over the state it wants after every change; one loop
/// ([_kick]) applies the latest wish one platform call at a time. A skip
/// that lands while a schedule is still talking to the platform is applied
/// right after it, so the alert ends up cancelled, never orphaned.
class RestAlertService implements RestAlerts {
  RestAlertService([NotificationsGateway? gateway])
      : _gateway = gateway ?? PluginNotificationsGateway();

  static const endId = 1114;
  static const ongoingId = 1115;

  /// The plugin rejects times that aren't in the future, and an alert this
  /// close would arrive with the in-app one anyway.
  static const _minLead = Duration(seconds: 1);

  /// An end alert still waiting this long after its time was held back.
  static const lateAfter = Duration(seconds: 5);

  final NotificationsGateway _gateway;
  bool _ready = false;
  bool _exact = false;
  bool _draining = false;

  final _end = _Slot<RestEndAlert>();
  final _ongoing = _Slot<RestOngoing>();

  /// Starts the plugin and its channels. Asks for nothing: the prompt
  /// waits for the first workout.
  Future<void> init() async {
    try {
      await _gateway.initialize();
      _ready = true;
    } catch (e) {
      debugPrint('Rest alerts unavailable: $e');
      return;
    }
    // Never requested from here: without them Android uses inexact alarms.
    try {
      _exact = await _gateway.canScheduleExact();
    } catch (e) {
      _exact = false;
      debugPrint('Couldn\'t check exact alarms: $e');
    }
    _kick();
  }

  @override
  void setEnd(RestEndAlert? alert) {
    _end.ask(alert);
    _kick();
  }

  @override
  void setOngoing(RestOngoing? ongoing) {
    _ongoing.ask(ongoing);
    _kick();
  }

  /// Applies what is wanted, one call at a time, until nothing has changed
  /// meanwhile. Only one loop runs; a wish made while it waits on the
  /// platform is picked up when it gets back.
  void _kick() {
    if (!_ready || _draining) return;
    _draining = true;
    unawaited(_drain());
  }

  Future<void> _drain() async {
    try {
      while (_end.dirty || _ongoing.dirty) {
        if (_end.dirty) await _applyEnd();
        if (_ongoing.dirty) await _applyOngoing();
      }
    } finally {
      _draining = false;
    }
  }

  Future<void> _applyEnd() async {
    final alert = _end.want;
    _end
      ..applied = alert
      ..known = true;
    try {
      await _gateway.cancel(endId);
      if (alert == null || !alert.endsAt.isAfter(clock.now().add(_minLead))) return;
      // Changed while cancelling: the loop goes round for the newer wish.
      if (_end.want != alert) return;
      try {
        await _schedule(alert, exact: _exact);
      } on PlatformException catch (e) {
        if (!_exact) rethrow;
        // Exact alarms were turned off in system settings.
        debugPrint('Exact rest alert refused, using an inexact one: $e');
        _exact = false;
        if (_end.want != alert) return;
        await _schedule(alert, exact: false);
      }
    } catch (e) {
      debugPrint('Couldn\'t schedule the rest alert: $e');
    }
  }

  Future<void> _schedule(RestEndAlert alert, {required bool exact}) => _gateway.schedule(
        id: endId,
        at: alert.endsAt,
        title: alert.title,
        body: alert.body,
        exact: exact,
        inApp: alert.inApp,
      );

  Future<void> _applyOngoing() async {
    final ongoing = _ongoing.want;
    _ongoing
      ..applied = ongoing
      ..known = true;
    try {
      if (ongoing == null) {
        await _gateway.cancel(ongoingId);
        return;
      }
      final left = ongoing.endsAt.difference(clock.now());
      await _gateway.showOngoing(
        id: ongoingId,
        endsAt: ongoing.endsAt,
        title: ongoing.title,
        body: ongoing.body,
        // Gone by itself after the overtime, if nothing takes it down.
        timeout: (left.isNegative ? Duration.zero : left) + RestLimits.overtimeCap,
      );
    } catch (e) {
      debugPrint('Couldn\'t show the rest countdown: $e');
    }
  }

  @override
  Future<RestPermissionStatus> refreshPermissions() async {
    if (!_ready) return RestPermissionStatus.unknown;
    bool? notifications;
    bool? exact;
    bool? exactSwitch;
    try {
      notifications = await _gateway.notificationsEnabled();
    } catch (e) {
      debugPrint('Couldn\'t check notification permission: $e');
    }
    if (_gateway.isAndroid) {
      try {
        exact = await _gateway.canScheduleExact();
      } catch (e) {
        debugPrint('Couldn\'t check exact alarms: $e');
      }
      try {
        exactSwitch = await _gateway.hasExactAlarmSwitch();
      } catch (e) {
        // Then as if it had one: the plugin's answer stands.
        debugPrint('Couldn\'t read the Android version: $e');
      }
    }
    final nowExact = exact ?? !_gateway.isAndroid;
    if (nowExact && !_exact) {
      // Allowed since the alert was posted: post it again, on time.
      _end.known = false;
    }
    _exact = nowExact;
    _kick();
    // Below Android 12 exact alarms can't be turned off: nothing to say
    // about them, and no "Exact timing" to offer (roadmap §3.12 row 6).
    return RestPermissionStatus(notifications: notifications, exact: exactSwitch == false ? null : exact);
  }

  @override
  Future<bool> requestNotificationPermission() async {
    if (!_ready) return false;
    try {
      final granted = await _gateway.requestPermission();
      await refreshPermissions();
      return granted;
    } catch (e) {
      debugPrint('Couldn\'t ask for notification permission: $e');
      return false;
    }
  }

  @override
  Future<bool> requestExactAlarms() async {
    if (!_ready) return false;
    if (!_gateway.isAndroid) return true;
    try {
      await _gateway.requestExactAlarms();
      return (await refreshPermissions()).exact ?? false;
    } catch (e) {
      debugPrint('Couldn\'t ask for exact alarms: $e');
      return false;
    }
  }

  @override
  Future<bool> openNotificationSettings() async {
    if (!_ready) return false;
    try {
      return await _gateway.openNotificationSettings();
    } catch (e) {
      debugPrint('Couldn\'t open the notification settings: $e');
      return false;
    }
  }

  @override
  Future<bool> wasLate(DateTime endsAt) async {
    if (!_ready || clock.now().isBefore(endsAt.add(lateAfter))) return false;
    try {
      return (await _gateway.pendingIds()).contains(endId);
    } catch (e) {
      debugPrint('Couldn\'t check the rest alert: $e');
      return false;
    }
  }
}
