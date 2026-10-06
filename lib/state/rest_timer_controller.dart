import 'dart:async';

import 'package:clock/clock.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../config/rest_limits.dart';

/// Something that fires an alert when rest ends while the app isn't visible.
abstract class RestAlerts {
  /// Fires an alert at [endsAt], replacing any earlier one. The time is
  /// absolute, so however long the call takes, the alert and the on-screen
  /// countdown end together. Never asks for permission and never throws.
  Future<void> schedule(DateTime endsAt, {String? exercise});

  /// Removes the pending alert, including one whose [schedule] call is still
  /// running. Never throws.
  Future<void> cancel();

  /// Asks the OS to let rest alerts show. Called before a workout opens,
  /// never from the timer, so no prompt appears mid-set. Returns whether
  /// alerts are allowed.
  Future<bool> requestPermission();
}

/// Countdown between sets. Remaining time is derived from a wall-clock end
/// time, so it stays accurate even if frames or ticks are delayed.
class RestTimerController extends ChangeNotifier {
  RestTimerController({
    this.defaultSeconds = RestLimits.fallback,
    this.alerts,
    bool Function()? alertsEnabled,
  }) : _alertsEnabled = alertsEnabled ?? _always;

  static bool _always() => true;

  final RestAlerts? alerts;

  /// Read each time an alert would be scheduled, so the Settings switch
  /// applies to the next rest without rebuilding the timer.
  final bool Function() _alertsEnabled;
  String? _exercise;

  int defaultSeconds;
  DateTime? _endsAt;
  int _total = 0;
  Timer? _ticker;

  /// Whether an alert was scheduled and not yet cancelled. It stays set when
  /// the countdown runs out: an inexact alarm (Android 14 without the exact
  /// permission) can still be on its way, so only a cancel clears it.
  bool _alertPending = false;

  bool get isRunning => _endsAt != null;
  int get totalSeconds => _total;

  /// When the running rest ends; null when idle.
  DateTime? get endsAt => _endsAt;

  int get remainingSeconds {
    final end = _endsAt;
    if (end == null) return 0;
    final ms = end.difference(clock.now()).inMilliseconds;
    return ms <= 0 ? 0 : (ms / 1000).ceil();
  }

  double get progress =>
      _total == 0 ? 0 : (remainingSeconds / _total).clamp(0.0, 1.0);

  void start([int? seconds, String? exercise]) {
    _exercise = exercise;
    _total = seconds ?? defaultSeconds;
    if (_total <= 0) return skip();
    _endsAt = clock.now().add(Duration(seconds: _total));
    _scheduleAlert();
    _ticker?.cancel();
    _ticker = Timer.periodic(const Duration(milliseconds: 250), (_) => _tick());
    notifyListeners();
  }

  void skip() {
    _cancelAlert();
    _stop();
  }

  void adjust(int deltaSeconds) {
    final end = _endsAt;
    if (end == null) {
      defaultSeconds =
          (defaultSeconds + deltaSeconds).clamp(RestLimits.min, RestLimits.max);
      notifyListeners();
      return;
    }
    final newRemaining = remainingSeconds + deltaSeconds;
    // Down to zero is a skip, so the alert goes too.
    if (newRemaining <= 0) return skip();
    _endsAt = newRemaining > RestLimits.max
        ? clock.now().add(const Duration(seconds: RestLimits.max))
        : end.add(Duration(seconds: deltaSeconds));
    _scheduleAlert();
    if (remainingSeconds > _total) _total = remainingSeconds;
    notifyListeners();
  }

  void _scheduleAlert() {
    final a = alerts;
    if (a == null) return;
    if (!_alertsEnabled()) {
      // Switched off since the last rest: drop the alert that rest left.
      _cancelAlert();
      return;
    }
    _alertPending = true;
    a.schedule(_endsAt!, exercise: _exercise);
  }

  void _cancelAlert() {
    if (!_alertPending) return;
    _alertPending = false;
    alerts?.cancel();
  }

  void _tick() {
    if (remainingSeconds <= 0) {
      HapticFeedback.heavyImpact();
      // The OS alert isn't cancelled here: in the background this tick can
      // run before a late alert and would silence it. The next rest
      // replaces it, and leaving the workout cancels it.
      _stop();
    } else {
      notifyListeners();
    }
  }

  void _stop() {
    _ticker?.cancel();
    _ticker = null;
    _endsAt = null;
    notifyListeners();
  }

  @override
  void dispose() {
    // Leaving the workout: no alert for a rest that no longer matters, even
    // one whose countdown already ran out but whose alert is running late.
    _cancelAlert();
    _ticker?.cancel();
    super.dispose();
  }
}
