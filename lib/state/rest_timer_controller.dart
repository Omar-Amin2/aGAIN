import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Countdown between sets. Remaining time is derived from a wall-clock end
/// time, so it stays accurate even if frames or ticks are delayed.
/// Something that fires an alert when rest ends while the app isn't visible.
abstract class RestAlerts {
  Future<void> schedule(Duration after, {String? exercise});
  Future<void> cancel();
}

class RestTimerController extends ChangeNotifier {
  RestTimerController({this.defaultSeconds = 90, this.alerts});

  final RestAlerts? alerts;
  String? _exercise;

  static const minSeconds = 15;
  static const maxSeconds = 600;

  int defaultSeconds;
  DateTime? _endsAt;
  int _total = 0;
  Timer? _ticker;

  bool get isRunning => _endsAt != null;
  int get totalSeconds => _total;

  int get remainingSeconds {
    final end = _endsAt;
    if (end == null) return 0;
    final ms = end.difference(DateTime.now()).inMilliseconds;
    return ms <= 0 ? 0 : (ms / 1000).ceil();
  }

  double get progress =>
      _total == 0 ? 0 : (remainingSeconds / _total).clamp(0.0, 1.0);

  void start([int? seconds, String? exercise]) {
    _exercise = exercise;
    _total = seconds ?? defaultSeconds;
    alerts?.schedule(Duration(seconds: _total), exercise: exercise);
    _endsAt = DateTime.now().add(Duration(seconds: _total));
    _ticker?.cancel();
    _ticker = Timer.periodic(const Duration(milliseconds: 250), (_) => _tick());
    notifyListeners();
  }

  void skip() {
    alerts?.cancel();
    _stop();
  }

  void adjust(int deltaSeconds) {
    final end = _endsAt;
    if (end == null) {
      defaultSeconds =
          (defaultSeconds + deltaSeconds).clamp(minSeconds, maxSeconds);
      notifyListeners();
      return;
    }
    final newRemaining =
        (remainingSeconds + deltaSeconds).clamp(0, maxSeconds);
    if (newRemaining == 0) return _stop();
    _endsAt = DateTime.now().add(Duration(seconds: newRemaining));
    alerts?.schedule(Duration(seconds: newRemaining), exercise: _exercise);
    if (newRemaining > _total) _total = newRemaining;
    notifyListeners();
  }

  void _tick() {
    if (remainingSeconds <= 0) {
      HapticFeedback.heavyImpact();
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
    // Leaving the workout: no alert for a rest that no longer matters.
    if (isRunning) alerts?.cancel();
    _ticker?.cancel();
    super.dispose();
  }
}
