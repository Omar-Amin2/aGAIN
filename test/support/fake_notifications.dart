import 'dart:async';

import 'package:flutter/services.dart';
import 'package:workout_tracker/services/rest_alert_service.dart';

/// Stands in for the notification plugin under [RestAlertService], with an
/// OS whose state ([pending], [ongoing]) tests can inspect.
class FakeNotificationsGateway implements NotificationsGateway {
  /// Every call in order: `cancel 1114`, `schedule exact 18:01:30 in-app`,
  /// `ongoing 18:01:30`, `requestPermission`, `requestExactAlarms`,
  /// `openNotificationSettings`, `pending`. A schedule is logged when it is made, before it takes
  /// effect.
  final log = <String>[];

  /// Alerts the OS would deliver, by id.
  final pending = <int, DateTime>{};

  /// The channel each pending alert went to: `in-app` or `heads-up`.
  final channels = <int, String>{};

  /// The ongoing countdown on show, by id.
  final ongoing = <int, ({DateTime endsAt, String title, String body, Duration timeout})>{};

  /// Android (exact alarms, the countdown) or iOS.
  bool android = true;

  /// Whether Android grants exact alarms.
  bool exactAllowed = true;

  /// Whether this Android has the exact-alarm switch (12+); null when the
  /// version can't be read.
  bool? exactSwitch = true;

  /// What "Alarms & reminders" ends with when opened.
  bool grantExactOnRequest = true;

  /// Exact alarms were revoked after start: an exact schedule throws the
  /// plugin's PlatformException.
  bool exactRevoked = false;

  /// Whether the OS lets notifications show.
  bool? notificationsAllowed = true;

  /// Thrown by every schedule when set.
  Object? scheduleError;

  /// Thrown by [initialize] when set.
  Object? initError;

  /// When set, schedules wait for it before they take effect: the platform
  /// is busy.
  Completer<void>? scheduleGate;

  static String _time(DateTime at) {
    String two(int n) => n.toString().padLeft(2, '0');
    return '${two(at.hour)}:${two(at.minute)}:${two(at.second)}';
  }

  /// The OS delivers alert [id] (it fires).
  void deliver(int id) {
    pending.remove(id);
    channels.remove(id);
  }

  @override
  bool get isAndroid => android;

  @override
  Future<void> initialize() async {
    if (initError != null) throw initError!;
  }

  @override
  Future<bool?> notificationsEnabled() async => notificationsAllowed;

  @override
  Future<bool> canScheduleExact() async => !android || exactSwitch == false || exactAllowed;

  @override
  Future<bool?> hasExactAlarmSwitch() async => android ? exactSwitch : false;

  @override
  Future<bool> requestPermission() async {
    log.add('requestPermission');
    return true;
  }

  @override
  Future<void> requestExactAlarms() async {
    log.add('requestExactAlarms');
    if (grantExactOnRequest) exactAllowed = true;
  }

  @override
  Future<bool> openNotificationSettings() async {
    log.add('openNotificationSettings');
    return true;
  }

  @override
  Future<void> schedule({
    required int id,
    required DateTime at,
    required String title,
    required String body,
    required bool exact,
    required bool inApp,
  }) async {
    log.add('schedule ${exact ? 'exact' : 'inexact'} ${_time(at)} ${inApp ? 'in-app' : 'heads-up'}');
    await scheduleGate?.future;
    if (scheduleError != null) throw scheduleError!;
    if (exact && exactRevoked) {
      throw PlatformException(code: 'exact_alarms_not_permitted', message: 'Exact alarms are not permitted');
    }
    pending[id] = at;
    channels[id] = inApp ? 'in-app' : 'heads-up';
  }

  @override
  Future<void> showOngoing({
    required int id,
    required DateTime endsAt,
    required String title,
    required String body,
    required Duration timeout,
  }) async {
    log.add('ongoing ${_time(endsAt)}');
    ongoing[id] = (endsAt: endsAt, title: title, body: body, timeout: timeout);
  }

  @override
  Future<void> cancel(int id) async {
    log.add('cancel $id');
    pending.remove(id);
    channels.remove(id);
    ongoing.remove(id);
  }

  @override
  Future<Set<int>> pendingIds() async {
    log.add('pending');
    return pending.keys.toSet();
  }
}
