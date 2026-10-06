import 'dart:async';

import 'package:flutter/services.dart';
import 'package:workout_tracker/services/rest_alert_service.dart';

/// Stands in for the notification plugin under [RestAlertService], with an
/// OS whose state ([pending]) tests can inspect.
class FakeNotificationsGateway implements NotificationsGateway {
  /// Every call in order: `cancel`, `schedule exact 18:01:30`,
  /// `requestPermission`. A schedule is logged when it is made, before it
  /// takes effect.
  final log = <String>[];

  /// Alerts the OS would deliver, by id.
  final pending = <int, DateTime>{};

  /// Whether Android grants exact alarms.
  bool exactAllowed = true;

  /// Exact alarms were revoked after start: an exact schedule throws the
  /// plugin's PlatformException.
  bool exactRevoked = false;

  /// Thrown by every schedule when set.
  Object? scheduleError;

  /// Thrown by [initialize] when set.
  Object? initError;

  /// When set, schedules wait for it before they take effect: the platform
  /// is busy.
  Completer<void>? scheduleGate;

  @override
  Future<void> initialize() async {
    if (initError != null) throw initError!;
  }

  @override
  Future<bool> canScheduleExact() async => exactAllowed;

  @override
  Future<bool> requestPermission() async {
    log.add('requestPermission');
    return true;
  }

  @override
  Future<void> schedule({
    required int id,
    required DateTime at,
    required String title,
    required String body,
    required bool exact,
  }) async {
    String two(int n) => n.toString().padLeft(2, '0');
    log.add('schedule ${exact ? 'exact' : 'inexact'} ${two(at.hour)}:${two(at.minute)}:${two(at.second)}');
    await scheduleGate?.future;
    if (scheduleError != null) throw scheduleError!;
    if (exact && exactRevoked) {
      throw PlatformException(code: 'exact_alarms_not_permitted', message: 'Exact alarms are not permitted');
    }
    pending[id] = at;
  }

  @override
  Future<void> cancel(int id) async {
    log.add('cancel');
    pending.remove(id);
  }
}
