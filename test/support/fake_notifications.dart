import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:workout_tracker/services/rest_alert_service.dart';
import 'package:workout_tracker/services/rest_sounds.dart';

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

  /// Each pending alert's sound, payload and whether it offers Complete set
  /// (iOS's category), by id.
  final sounds = <int, RestAlertSound>{};
  final payloads = <int, String?>{};
  final completeActions = <int, bool>{};

  /// The countdown's payload and buttons (id and label), by id.
  final ongoingPayloads = <int, String?>{};
  final ongoingActions = <int, List<(RestActionKind, String)>>{};

  /// Whether the countdown's chronometer counts up from its end (past
  /// zero), by id.
  final ongoingCountsUp = <int, bool>{};

  /// Whether a clock runs on it at all (not for a paused workout), by id.
  final ongoingChronometer = <int, bool>{};

  /// Notes shown in the countdown's place, by id.
  final notes = <int, ({String title, String body, Duration timeout})>{};

  /// Previews played, by sound.
  final previews = <RestAlertSound>[];

  /// The Android channels the app has (ids), as the OS keeps them: P4's
  /// pair and the old silent countdown's by default, as on a phone
  /// upgrading from them.
  final androidChannels = <String>{'rest_timer', 'rest_timer_inapp', 'rest_countdown'};

  /// Each [useChannels], apart from [log] (the alerts' own calls):
  /// `phone`, `bell still`.
  final channelLog = <String>[];

  /// What [initialize] was handed for taps reaching the main isolate.
  void Function(NotificationResponse response)? onResponse;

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
  Future<void> initialize({void Function(NotificationResponse response)? onResponse}) async {
    if (initError != null) throw initError!;
    this.onResponse = onResponse;
  }

  @override
  Future<void> useChannels(RestAlertSound sound) async {
    final wanted = {for (final c in RestChannels.forSound(sound)) c.id};
    channelLog.add('${sound.sound.id}${sound.vibrate ? '' : ' still'}');
    androidChannels
      ..removeWhere((id) =>
          (RestChannels.isOurs(id) && !wanted.contains(id)) || id == PluginNotificationsGateway.legacyCountdownId)
      ..add(PluginNotificationsGateway.ongoingChannel.id)
      ..addAll(wanted);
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
    required RestAlertSound sound,
    String? payload,
    bool completeAction = false,
    bool muted = false,
  }) async {
    log.add('schedule ${exact ? 'exact' : 'inexact'} ${_time(at)} ${inApp ? 'in-app' : 'heads-up'}'
        '${muted ? ' muted' : ''}');
    await scheduleGate?.future;
    if (scheduleError != null) throw scheduleError!;
    if (exact && exactRevoked) {
      throw PlatformException(code: 'exact_alarms_not_permitted', message: 'Exact alarms are not permitted');
    }
    pending[id] = at;
    channels[id] = inApp ? 'in-app' : 'heads-up';
    sounds[id] = sound;
    payloads[id] = payload;
    completeActions[id] = completeAction;
  }

  @override
  Future<void> showOngoing({
    required int id,
    required DateTime endsAt,
    required String title,
    required String body,
    required Duration timeout,
    String? payload,
    List<(RestActionKind, String)> actions = const [],
    bool countsUp = false,
    bool chronometer = true,
  }) async {
    log.add('ongoing ${_time(endsAt)}');
    ongoing[id] = (endsAt: endsAt, title: title, body: body, timeout: timeout);
    ongoingPayloads[id] = payload;
    ongoingActions[id] = actions;
    ongoingCountsUp[id] = countsUp;
    ongoingChronometer[id] = chronometer;
    notes.remove(id);
  }

  @override
  Future<void> showNote({
    required int id,
    required String title,
    required String body,
    required Duration timeout,
  }) async {
    log.add('note $title');
    ongoing.remove(id);
    notes[id] = (title: title, body: body, timeout: timeout);
  }

  @override
  Future<void> preview({required int id, required RestAlertSound sound}) async {
    log.add('preview ${sound.sound.id}');
    previews.add(sound);
  }

  @override
  Future<void> cancel(int id) async {
    log.add('cancel $id');
    pending.remove(id);
    channels.remove(id);
    ongoing.remove(id);
    sounds.remove(id);
    payloads.remove(id);
    completeActions.remove(id);
    ongoingPayloads.remove(id);
    ongoingActions.remove(id);
    ongoingCountsUp.remove(id);
    ongoingChronometer.remove(id);
    notes.remove(id);
  }

  @override
  Future<Set<int>> pendingIds() async {
    log.add('pending');
    return pending.keys.toSet();
  }
}
