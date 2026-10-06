import 'dart:async';
import 'dart:math' as math;

import 'package:clock/clock.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../config/rest_limits.dart';
import '../services/rest_alert_service.dart';
import '../services/rest_resolver.dart';

export '../services/rest_alert_service.dart' show RestAlerts, RestEndAlert, RestOngoing, RestPermissionStatus;

/// Where a rest is: counting down, counting up past zero ("Go · +0:12"),
/// or not resting.
enum RestPhase { idle, running, overtime }

/// A rest as it stands, kept in prefs (`rest.active`) so a workout reopened
/// after the app was killed finds its rest (roadmap §3.4, §3.10).
@immutable
class RestSnapshot {
  const RestSnapshot({
    required this.sessionId,
    required this.phase,
    required this.totalSeconds,
    this.endsAt,
    this.pausedLeft,
    this.title,
    this.next,
  });

  static const version = 1;

  final String sessionId;
  final RestPhase phase;

  /// When it ends; null while paused.
  final DateTime? endsAt;

  /// What was left when the workout was paused; null otherwise.
  final Duration? pausedLeft;

  /// Its length, adjustments included.
  final int totalSeconds;

  /// The exercise rested after ("Resting · Bench Press").
  final String? title;

  /// What comes next ("Bench Press · Set 3 · 8 × 60 kg").
  final String? next;

  Map<String, Object?> toJson() => {
        'v': version,
        'session': sessionId,
        'phase': phase.name,
        'endsAt': endsAt?.millisecondsSinceEpoch,
        if (pausedLeft != null) 'paused': pausedLeft!.inMilliseconds,
        'total': totalSeconds,
        'title': title,
        'next': next,
      };

  /// Null when [json] isn't a snapshot this build can read.
  static RestSnapshot? fromJson(Object? json) {
    if (json is! Map || json['v'] != version) return null;
    final session = json['session'];
    final phase = RestPhase.values.where((p) => p.name == json['phase']).firstOrNull;
    final endsAt = json['endsAt'];
    final paused = json['paused'];
    final total = json['total'];
    final title = json['title'];
    final next = json['next'];
    if (session is! String || phase == null || phase == RestPhase.idle || total is! int) return null;
    if (endsAt is! int && paused is! int) return null;
    return RestSnapshot(
      sessionId: session,
      phase: phase,
      totalSeconds: total,
      endsAt: endsAt is int ? DateTime.fromMillisecondsSinceEpoch(endsAt) : null,
      pausedLeft: paused is int ? Duration(milliseconds: paused) : null,
      title: title is String ? title : null,
      next: next is String ? next : null,
    );
  }
}

/// Where [RestTimerController] keeps its [RestSnapshot] (`RestStore`).
abstract class RestSnapshotStore {
  RestSnapshot? loadSnapshot();

  /// Saves [snapshot] as [sessionId]'s rest; null removes it, if it is that
  /// session's.
  void saveSnapshot(String sessionId, RestSnapshot? snapshot);
}

/// The buzz when rest is over, behind an interface so tests can count it.
abstract class RestHaptics {
  /// One strong pulse; the timer plays [RestTimerController.pulses].
  void pulse();
}

/// [RestHaptics] on the phone's vibration motor.
class SystemRestHaptics implements RestHaptics {
  const SystemRestHaptics();

  @override
  void pulse() => unawaited(HapticFeedback.heavyImpact());
}

/// Says [message] to a screen reader.
typedef RestAnnouncer = void Function(String message);

void _announce(String message) {
  try {
    final dispatcher = WidgetsBinding.instance.platformDispatcher;
    final view = dispatcher.implicitView ?? dispatcher.views.firstOrNull;
    if (view != null) unawaited(SemanticsService.sendAnnouncement(view, message, TextDirection.ltr));
  } catch (e) {
    debugPrint('Couldn\'t announce the end of rest: $e');
  }
}

/// The rest between sets (roadmap §3.10).
///
/// `endsAt` is the only truth: the time left is worked out from it and
/// `clock.now()`, so delayed frames or ticks never drift the countdown. At
/// zero the rest goes into overtime, counting up ("Go · +0:12") for
/// [RestLimits.overtimeCap] or until the next set, then back to idle.
///
/// After every change one private `_sync()` hands the notifications the
/// state they should be in ([RestAlerts.setEnd], [RestAlerts.setOngoing])
/// and saves the snapshot. The alert stays scheduled all the time the rest
/// runs, whether the app is in front or not; leaving the app only moves it
/// to the heads-up channel and posts the lock-screen countdown. So a
/// missed `paused` callback (iOS UIScene) can never lose an alert.
class RestTimerController extends ChangeNotifier {
  RestTimerController({
    this.sessionId,
    this.defaultSeconds = RestLimits.fallback,
    this.alerts,
    bool Function()? alertsEnabled,
    bool Function()? lockScreenEnabled,
    RestHaptics haptics = const SystemRestHaptics(),
    RestSnapshotStore? store,
    RestAnnouncer? announce,
    this.onLateAlert,
  })  : _alertsEnabled = alertsEnabled ?? _always,
        _lockScreenEnabled = lockScreenEnabled ?? _always,
        _haptics = haptics,
        _store = store,
        _announcer = announce ?? _announce;

  static bool _always() => true;

  /// How often the countdown is checked. Listeners hear only when the
  /// second shown or the phase changes: once a second.
  static const tick = Duration(milliseconds: 200);

  /// Rest over in the foreground: [pulses] heavy pulses [pulseGap] apart.
  static const pulses = 3;
  static const pulseGap = Duration(milliseconds: 180);

  /// The workout this rest belongs to: a snapshot of another one is never
  /// restored. Null keeps no snapshot.
  final String? sessionId;

  /// The header's ⏱ with nothing to go by (no exercise in focus).
  int defaultSeconds;

  final RestAlerts? alerts;

  /// `settings.restAlerts` and `settings.restLockScreen`, read at each
  /// sync, so a switch applies at once ([resync]).
  final bool Function() _alertsEnabled;
  final bool Function() _lockScreenEnabled;
  final RestHaptics _haptics;
  final RestSnapshotStore? _store;
  final RestAnnouncer _announcer;

  /// The rest's end alert was still waiting well after it was due
  /// (found on resume): the phone holds alerts back.
  VoidCallback? onLateAlert;

  RestPhase _phase = RestPhase.idle;
  DateTime? _startedAt;
  DateTime? _endsAt;
  Duration? _pausedLeft;

  /// The rest as started (or as last kept, [markKept]), and as it is now
  /// with ±15s.
  int _initial = 0;
  int _length = 0;
  String? _title;
  String? _next;
  RestDecision? _decision;
  Object? _subject;

  /// The app is in front (roadmap §3.13).
  bool _visible = true;

  /// The end alert as last set while counting down. It stays through
  /// overtime, so an alert running late still arrives while the app is
  /// away; coming back to the app drops it.
  RestEndAlert? _endAlert;

  Timer? _ticker;
  final List<Timer> _pulseTimers = [];

  /// What listeners were last told: the second shown, per phase.
  (RestPhase, int)? _shown;
  bool _disposed = false;

  RestPhase get phase => _phase;
  bool get isRunning => _phase == RestPhase.running;
  bool get isOvertime => _phase == RestPhase.overtime;

  /// Running or in overtime.
  bool get isActive => _phase != RestPhase.idle;

  /// The workout is paused, and the rest with it.
  bool get isPaused => _pausedLeft != null;

  /// When the rest ends (or ended); null while idle or paused.
  DateTime? get endsAt => _endsAt;
  DateTime? get startedAt => _startedAt;

  /// The rest's length, adjustments included.
  int get totalSeconds => _length;

  /// Whether −15 / +15 changed the rest since it started (or since it was
  /// last kept): the bar then offers "Keep 1:45" ([totalSeconds]).
  bool get adjusted => isRunning && _length != _initial;

  /// "Keep 1:45" was tapped: the rest's length now is the one kept, so the
  /// bar stops offering it until −15 / +15 change it again.
  void markKept() {
    if (!adjusted) return;
    _initial = _length;
    _notify();
  }

  /// The rule that started this rest, and what it was for (the exercise),
  /// for "Keep".
  RestDecision? get decision => _decision;
  Object? get subject => _subject;

  /// The exercise rested after.
  String? get title => _title;

  /// What comes next.
  String? get next => _next;

  Duration get _left {
    final paused = _pausedLeft;
    if (paused != null) return paused;
    final end = _endsAt;
    if (_phase != RestPhase.running || end == null) return Duration.zero;
    final left = end.difference(clock.now());
    return left.isNegative ? Duration.zero : left;
  }

  int get remainingSeconds => (_left.inMilliseconds / 1000).ceil();

  /// How long past zero, in overtime.
  int get overtimeSeconds {
    final end = _endsAt;
    if (_phase != RestPhase.overtime || end == null) return 0;
    return math.max(0, clock.now().difference(end).inSeconds);
  }

  double get progress => !isRunning || _length == 0 ? 0 : (remainingSeconds / _length).clamp(0.0, 1.0);

  /// Starts a rest of [seconds], timed from [startedAt] (the tap that
  /// logged the set) or now. Replaces a rest under way: a drop set starts
  /// its parent's rest again. A rest of 0 (Off) does nothing, so the
  /// platform is never asked for an alert that isn't in the future.
  void start(
    int seconds, {
    DateTime? startedAt,
    String? title,
    String? next,
    RestDecision? decision,
    Object? subject,
  }) {
    if (_disposed || seconds <= 0) return;
    final now = clock.now();
    final from = startedAt == null || startedAt.isAfter(now) ? now : startedAt;
    final length = math.min(seconds, RestLimits.max);
    _cancelPulses();
    _phase = RestPhase.running;
    _startedAt = from;
    _endsAt = from.add(Duration(seconds: length));
    _pausedLeft = null;
    _initial = length;
    _length = length;
    _title = title;
    _next = next;
    _decision = decision;
    _subject = subject;
    _endAlert = _countdownAlert();
    _startTicker();
    _sync();
    _notify();
  }

  /// Ends the rest (Skip, Done, the next set): back to idle, the alert
  /// cancelled.
  void skip() {
    if (_phase == RestPhase.idle) return;
    _toIdle();
  }

  /// −15 / +15 while counting down. Down to zero (or past it) is a skip, so
  /// the alert goes too. Never longer than [RestLimits.max].
  void adjust(int deltaSeconds) {
    if (_phase != RestPhase.running) return;
    final left = _left + Duration(seconds: deltaSeconds);
    if (left <= Duration.zero) return skip();
    final capped = left > const Duration(seconds: RestLimits.max) ? const Duration(seconds: RestLimits.max) : left;
    final added = capped - _left;
    _length = math.max(0, _length + (added.inMilliseconds / 1000).round());
    if (_pausedLeft != null) {
      _pausedLeft = capped;
    } else {
      _endsAt = clock.now().add(capped);
      _endAlert = _countdownAlert();
    }
    _sync();
    _notify();
  }

  /// The workout is paused (P3's Pause), and the rest with it: the time
  /// left is kept and the alert taken down. A rest already over just ends.
  void pause() {
    if (_phase == RestPhase.overtime) return _toIdle();
    if (_phase != RestPhase.running || _pausedLeft != null) return;
    _pausedLeft = _left;
    _endsAt = null;
    _endAlert = null;
    _stopTicker();
    _sync();
    _notify();
  }

  /// The workout goes on: so does the rest, from where it was paused.
  void resume() {
    final left = _pausedLeft;
    if (_phase != RestPhase.running || left == null) return;
    final now = clock.now();
    _pausedLeft = null;
    _endsAt = now.add(left);
    _startedAt = _endsAt!.subtract(Duration(seconds: _length));
    _endAlert = _countdownAlert();
    _startTicker();
    _sync();
    _notify();
  }

  /// The app's lifecycle, forwarded by the workout screen (roadmap §3.13).
  /// Leaving (`hidden` or `paused`, alike and idempotent) moves the alert
  /// to the heads-up channel, posts the lock-screen countdown and saves the
  /// snapshot. Coming back catches up: a rest that ran out meanwhile is in
  /// overtime, without the buzz the lifter wasn't there for. `inactive`
  /// (the shade pulled down) and `detached` change nothing.
  void onLifecycle(AppLifecycleState state) {
    if (_disposed) return;
    switch (state) {
      case AppLifecycleState.hidden || AppLifecycleState.paused:
        if (!_visible) return;
        _visible = false;
        if (_phase == RestPhase.running && _pausedLeft == null) _endAlert = _countdownAlert();
        _sync();
      case AppLifecycleState.resumed:
        if (_visible) return;
        _visible = true;
        _catchUp();
        unawaited(alerts?.refreshPermissions());
      case AppLifecycleState.inactive || AppLifecycleState.detached:
        break;
    }
  }

  /// Back in front: overtime for a rest that ran out while away (no
  /// haptics), the late check on its alert, then the alert back on the
  /// in-app channel, or dropped once the rest is over.
  void _catchUp() {
    final end = _endsAt;
    final now = clock.now();
    if (_phase == RestPhase.running && _pausedLeft == null && end != null && !now.isBefore(end)) {
      _phase = RestPhase.overtime;
    }
    if (_phase == RestPhase.overtime && end != null) {
      // Before the sync below takes the alert down, so a pending one is
      // still there to be found.
      if (_endAlert != null && _alertsEnabled()) _checkLate(end);
      _endAlert = null;
      if (!now.isBefore(end.add(RestLimits.overtimeCap))) return _toIdle();
    } else if (_phase == RestPhase.running && _pausedLeft == null) {
      _endAlert = _countdownAlert();
    }
    _sync();
    _notifyIfShownChanged();
  }

  void _checkLate(DateTime end) {
    final a = alerts;
    if (a == null) return;
    unawaited(a.wasLate(end).then((late) {
      if (late && !_disposed) onLateAlert?.call();
    }, onError: (Object e) => debugPrint('Couldn\'t check the rest alert: $e')));
  }

  /// A Settings switch changed (alerts, lock-screen countdown): the
  /// notifications follow at once.
  void resync() {
    if (_disposed) return;
    if (_phase == RestPhase.running && _pausedLeft == null) _endAlert = _countdownAlert();
    _sync();
  }

  /// Picks up the rest [snapshot] saved, when the workout opens again after
  /// the app was closed. A snapshot of another workout is ignored, and one
  /// whose overtime is over (stale) is cleared. A rest that ran out
  /// meanwhile comes back in overtime, without haptics.
  void restore(RestSnapshot? snapshot) {
    if (_disposed || snapshot == null || _phase != RestPhase.idle) return;
    final id = sessionId;
    if (id == null || snapshot.sessionId != id) return;
    final now = clock.now();
    final end = snapshot.endsAt;
    final paused = snapshot.pausedLeft;
    _length = _initial = snapshot.totalSeconds;
    _title = snapshot.title;
    _next = snapshot.next;
    if (paused != null) {
      _phase = RestPhase.running;
      _pausedLeft = paused;
      _sync();
      _notify();
      return;
    }
    if (end == null || !now.isBefore(end.add(RestLimits.overtimeCap))) {
      _store?.saveSnapshot(id, null);
      return;
    }
    _endsAt = end;
    _startedAt = end.subtract(Duration(seconds: snapshot.totalSeconds));
    if (now.isBefore(end)) {
      _phase = RestPhase.running;
      _endAlert = _countdownAlert();
    } else {
      _phase = RestPhase.overtime;
      // The killed run's alarm: still waiting means it was held back.
      if (_alertsEnabled()) _checkLate(end);
      _endAlert = null;
    }
    _startTicker();
    _sync();
    _notify();
  }

  RestEndAlert? _countdownAlert() {
    final end = _endsAt;
    if (_phase != RestPhase.running || _pausedLeft != null || end == null) return null;
    return RestEndAlert(endsAt: end, exercise: _title, next: _next, inApp: _visible);
  }

  RestOngoing? _ongoing() {
    final end = _endsAt;
    if (_visible || end == null || _phase == RestPhase.idle || _pausedLeft != null) return null;
    if (!_lockScreenEnabled()) return null;
    return RestOngoing(
      endsAt: end,
      title: _title == null ? 'Resting' : 'Resting · $_title',
      body: _next == null ? 'Your next set is up when this ends.' : 'Next: $_next',
    );
  }

  RestSnapshot? _snapshot() {
    final id = sessionId;
    if (id == null || _phase == RestPhase.idle) return null;
    return RestSnapshot(
      sessionId: id,
      phase: _phase,
      endsAt: _endsAt,
      pausedLeft: _pausedLeft,
      totalSeconds: _length,
      title: _title,
      next: _next,
    );
  }

  /// Hands the notifications the state they should be in, and keeps the
  /// snapshot. Run after every change.
  void _sync() {
    final a = alerts;
    if (a != null) {
      a.setEnd(_alertsEnabled() ? _endAlert : null);
      a.setOngoing(_ongoing());
    }
    final id = sessionId;
    if (id != null) _store?.saveSnapshot(id, _snapshot());
  }

  void _onTick() {
    final end = _endsAt;
    if (end == null) return;
    final now = clock.now();
    if (_phase == RestPhase.running && !now.isBefore(end)) {
      _phase = RestPhase.overtime;
      if (_visible) _restOver();
      _sync();
    }
    if (_phase == RestPhase.overtime && !now.isBefore(end.add(RestLimits.overtimeCap))) {
      if (_visible) return _toIdle();
      // Away: the alert may still be on its way, and coming back checks
      // whether it was late before the rest goes idle ([_catchUp]).
      _stopTicker();
      return;
    }
    _notifyIfShownChanged();
  }

  /// Rest over with the app in front: the buzz, and the announcement.
  void _restOver() {
    _cancelPulses();
    _haptics.pulse();
    for (var i = 1; i < pulses; i++) {
      _pulseTimers.add(Timer(pulseGap * i, _haptics.pulse));
    }
    _announcer(_next == null ? 'Rest over' : 'Rest over. Next: $_next');
  }

  void _toIdle() {
    _phase = RestPhase.idle;
    _startedAt = null;
    _endsAt = null;
    _pausedLeft = null;
    _endAlert = null;
    _decision = null;
    _subject = null;
    _stopTicker();
    _sync();
    _notify();
  }

  void _startTicker() {
    _ticker?.cancel();
    _ticker = Timer.periodic(tick, (_) => _onTick());
  }

  void _stopTicker() {
    _ticker?.cancel();
    _ticker = null;
  }

  void _cancelPulses() {
    for (final t in _pulseTimers) {
      t.cancel();
    }
    _pulseTimers.clear();
  }

  (RestPhase, int) get _shownNow => (_phase, isOvertime ? overtimeSeconds : remainingSeconds);

  void _notifyIfShownChanged() {
    if (_shownNow != _shown) _notify();
  }

  void _notify() {
    if (_disposed) return;
    _shown = _shownNow;
    notifyListeners();
  }

  /// The workout is over (or closed for good): no alert, countdown or
  /// snapshot for a rest that no longer matters, even one whose alert is
  /// running late. A killed process never gets here, so its alarm still
  /// fires.
  @override
  void dispose() {
    _disposed = true;
    _stopTicker();
    _cancelPulses();
    final a = alerts;
    if (a != null) {
      a.setEnd(null);
      a.setOngoing(null);
    }
    final id = sessionId;
    if (id != null) _store?.saveSnapshot(id, null);
    super.dispose();
  }
}
