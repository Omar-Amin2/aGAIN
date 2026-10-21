import 'dart:async';
import 'dart:math' as math;

import 'package:clock/clock.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../config/rest_limits.dart';
import '../services/rest_alert_service.dart';
import '../services/rest_resolver.dart';
import '../l10n/l10n.dart';

export '../services/rest_alert_service.dart'
    show RestAction, RestActionKind, RestActionTarget, RestAlerts, RestEndAlert, RestOngoing, RestPermissionStatus;

/// Where a rest is: counting down, counting up past zero ("Go · +0:12"),
/// or not resting.
enum RestPhase { idle, running, overtime }

/// What the lock screen's Complete set starts when the app isn't there to
/// log it (`restActionFallback`, the iOS card's fallback): the rest that
/// logging the set it names would start ([seconds] above 0), the workout
/// done ([workoutDone]), or neither (a superset's next member, a drop set
/// next, a first side, timers off: no rest). Worked out ahead by the app,
/// which has the workout, and kept with the rest.
typedef RestAfter = ({int? seconds, bool workoutDone});

/// The workout around the rest, as Android's lock screen shows it between
/// rests ([RestOngoing.between], worded as the iOS card is): the set that is
/// next ([headline], [detail]), the workout's clock ([clockStart], standing
/// still from [pausedAt]), and the label of the set Complete set logs
/// ([next]; null when it can't log one: no set next, or one it can't log as
/// it shows). From the workout (`ongoingWorkoutFor`).
typedef OngoingWorkout = ({
  String headline,
  String? detail,
  DateTime clockStart,
  DateTime? pausedAt,
  String? next,
});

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
    this.completable = true,
    this.taps = const [],
    this.after,
  });

  static const version = 1;

  /// At most this many of [taps] are kept: the newest.
  static const maxTaps = 10;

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

  /// Whether [next] can be logged as it shows, so the lock screen offers
  /// Complete set for it ([RestTimerController.completable]): false for a
  /// set the workout can't log yet (a hold planned by time with 0 reps).
  /// Kept only when false, so a snapshot from before it reads as true.
  final bool completable;

  /// The lock screen's +15 taps this rest has taken (and the iOS card's
  /// −15), by when they were tapped (ms since the epoch, [RestAction.at]):
  /// by the app ([RestTimerController.plus15FromLockScreen],
  /// [RestTimerController.adjustFromCard]) or by the lock screen itself
  /// while the app wasn't there (`restActionFallback`, `keepCardTaps`). The
  /// same tap can arrive twice (from the port, then from the queue), and is
  /// taken once; two taps are two, whatever the countdown showed.
  final List<int> taps;

  /// What its Complete set starts with the app away ([RestAfter]); null
  /// when the app didn't say (a snapshot from before it): the "Set saved"
  /// note, as then.
  final RestAfter? after;

  /// This rest with the lock screen's +15 tapped at [tappedAt] taken at
  /// [now], while no timer holds it (the app wasn't there): 15 s more, up to
  /// [RestLimits.max] left, as [RestTimerController.plus15FromLockScreen]
  /// would add them, and the tap noted in [taps]. Null when it takes
  /// nothing: not counting down (paused, over), or that tap already taken.
  RestSnapshot? plus15(DateTime tappedAt, {required DateTime now}) => adjustedBy(15, tappedAt, now: now);

  /// This rest with a lock-screen ±15 ([seconds], 15 or −15) tapped at
  /// [tappedAt] taken at [now] (see [plus15]): the end moves by [seconds],
  /// with at most [RestLimits.max] left from [now]. The iOS card's taps are
  /// worked out at [now] = [tappedAt], as the card moved its own countdown
  /// (`WorkoutCardFallback`), however late the app takes them. Null when it
  /// takes nothing: not counting down at [now] (paused, over), or that tap
  /// already taken. A −15 down to zero (or past it) leaves an end at or
  /// before [now]: the rest is over, as the app's −15 skips it.
  RestSnapshot? adjustedBy(int seconds, DateTime tappedAt, {required DateTime now}) {
    final end = endsAt;
    final tap = tappedAt.millisecondsSinceEpoch;
    if (phase != RestPhase.running || pausedLeft != null || end == null || !end.isAfter(now) || taps.contains(tap)) {
      return null;
    }
    final left = end.difference(now) + Duration(seconds: seconds);
    const most = Duration(seconds: RestLimits.max);
    final later = now.add(left > most ? most : left);
    final added = later.difference(end);
    final noted = [...taps, tap];
    return RestSnapshot(
      sessionId: sessionId,
      phase: RestPhase.running,
      totalSeconds: math.max(0, totalSeconds + (added.inMilliseconds / 1000).round()),
      endsAt: later,
      title: title,
      next: next,
      completable: completable,
      taps: noted.length > maxTaps ? noted.sublist(noted.length - maxTaps) : noted,
      after: after,
    );
  }

  Map<String, Object?> toJson() => {
        'v': version,
        'session': sessionId,
        'phase': phase.name,
        'endsAt': endsAt?.millisecondsSinceEpoch,
        if (pausedLeft != null) 'paused': pausedLeft!.inMilliseconds,
        'total': totalSeconds,
        'title': title,
        'next': next,
        if (!completable) 'complete': false,
        if (taps.isNotEmpty) 'taps': taps,
        // Only when known, so an older build's snapshot reads as before.
        if (after case final a?) 'after': {if (a.seconds != null) 's': a.seconds, if (a.workoutDone) 'done': true},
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
    final taps = json['taps'];
    final after = json['after'];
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
      completable: json['complete'] != false,
      // Left out when none was taken.
      taps: taps is List ? [for (final t in taps) if (t is int) t] : const [],
      after: after is Map
          ? (seconds: after['s'] is int ? after['s'] as int : null, workoutDone: after['done'] == true)
          : null,
    );
  }
}

/// Where [RestTimerController] keeps its [RestSnapshot] (`RestStore`).
abstract class RestSnapshotStore {
  RestSnapshot? loadSnapshot();

  /// Saves [snapshot] as [sessionId]'s rest; null removes it, if it is that
  /// session's.
  void saveSnapshot(String sessionId, RestSnapshot? snapshot);

  /// The newest rest generation on this phone ([RestTimerController.generation]),
  /// kept across launches so a lock-screen tap kept while the app was
  /// closed is checked against the rest it was for.
  int get restGeneration;
  void saveRestGeneration(int generation);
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

/// A rest as it stood when skipped by hand ([RestTimerController.skipByHand]).
typedef _SkippedRest = ({
  DateTime? endsAt,
  DateTime? startedAt,
  Duration? pausedLeft,
  int initial,
  int length,
  String? title,
  String? next,
  bool completable,
  RestDecision? decision,
  Object? subject,
  List<int> taps,
});

void _announce(String message) {
  try {
    final dispatcher = WidgetsBinding.instance.platformDispatcher;
    final view = dispatcher.implicitView ?? dispatcher.views.firstOrNull;
    final direction = L10n.isArabic ? TextDirection.rtl : TextDirection.ltr;
    if (view != null) unawaited(SemanticsService.sendAnnouncement(view, message, direction));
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
///
/// With [workout] (the workout screen's), the lock screen shows the workout
/// all the time the app is away, as iOS's card does: the rest while one
/// runs, and between rests the set that is next and the workout's clock
/// ([RestOngoing.between]), which `LiveWorkout` keeps up with the workout
/// ([updateNext]).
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
    bool Function()? vibrateEnabled,
    this.onLateAlert,
    this.onBlockedAlert,
    RestAfter? Function()? afterComplete,
    OngoingWorkout? Function()? workout,
  })  : _afterComplete = afterComplete,
        _workout = workout,
        _alertsEnabled = alertsEnabled ?? _always,
        _lockScreenEnabled = lockScreenEnabled ?? _always,
        _vibrateEnabled = vibrateEnabled ?? _always,
        _haptics = haptics,
        _store = store,
        _announcer = announce ?? _announce,
        _generation = store?.restGeneration ?? 0;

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

  /// `settings.restVibrate`: the buzz at zero in front.
  final bool Function() _vibrateEnabled;

  /// What the lock screen's Complete set would start now ([RestAfter]),
  /// from the workout: kept with the rest at each sync, for the lock screen
  /// to follow by itself with the app away ([RestSnapshot.after]).
  final RestAfter? Function()? _afterComplete;

  /// The workout around the rest, for the lock screen between rests
  /// ([OngoingWorkout]); null shows nothing then.
  final OngoingWorkout? Function()? _workout;

  /// [_afterComplete]'s answer when the rest was last kept: [updateNext]
  /// keeps it again when it changed.
  RestAfter? _afterKept;
  final RestHaptics _haptics;
  final RestSnapshotStore? _store;
  final RestAnnouncer _announcer;

  /// The rest's end alert was still waiting well after it was due
  /// (found on resume): the phone holds alerts back.
  VoidCallback? onLateAlert;

  /// A rest ran out while the app was away, its end alert wanted, and the
  /// phone has notifications blocked (found on resume): the alert never
  /// came.
  VoidCallback? onBlockedAlert;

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
  bool _completable = true;
  RestDecision? _decision;
  Object? _subject;

  /// The app is in front (roadmap §3.13).
  bool _visible = true;

  /// See [generation].
  int _generation;

  /// The lock screen's +15 taps this rest took ([RestSnapshot.taps]).
  final _taps = <int>[];

  /// The end alert as last set while counting down. It stays through
  /// overtime, so an alert running late still arrives while the app is
  /// away; coming back to the app drops it.
  RestEndAlert? _endAlert;

  /// The rest the lifter skipped by hand, for its Undo ([resumeSkipped]).
  _SkippedRest? _skipped;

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

  /// Which rest the lock screen's buttons act on: new with every [start]
  /// and every [skip] (each set logged does one or the other, so a set
  /// logged in the app makes an older button stale), and kept in the store
  /// across launches. The countdown and the iOS alert carry it in their
  /// payload ([RestActionTarget]); `LiveWorkout` drops a tap whose
  /// generation isn't this one.
  int get generation => _generation;

  /// What [generation] is once [skip] has run: what the iOS card's buttons
  /// act on after a Skip the card followed by itself while the app wasn't
  /// there (`WorkoutCard.skipTarget`), so its Complete set then isn't stale.
  int get generationAfterSkip => _generation + 1;

  void _nextGeneration() {
    _generation++;
    _store?.saveRestGeneration(_generation);
  }

  /// What a lock-screen button posted now acts on; null without a workout.
  RestActionTarget? _target() {
    final id = sessionId;
    if (id == null) return null;
    return RestActionTarget(
      sessionId: id,
      generation: _generation,
      endsAt: _phase == RestPhase.running && _pausedLeft == null ? _endsAt : null,
      next: _next,
    );
  }

  /// The exercise rested after.
  String? get title => _title;

  /// What comes next.
  String? get next => _next;

  /// Whether [next] can be logged as it shows: the lock screen offers
  /// Complete set (the countdown's button, iOS's alert) only then. A hold
  /// planned by time with 0 reps can't be, while the workout logs reps
  /// only (schema v6, `TimedSets`): its rest keeps +15 and Skip.
  bool get completable => _next != null && _completable;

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
    bool completable = true,
    RestDecision? decision,
    Object? subject,
  }) {
    if (_disposed || seconds <= 0) return;
    _skipped = null;
    final now = clock.now();
    final from = startedAt == null || startedAt.isAfter(now) ? now : startedAt;
    final length = math.min(seconds, RestLimits.max);
    _cancelPulses();
    _nextGeneration();
    _taps.clear();
    _phase = RestPhase.running;
    _startedAt = from;
    _endsAt = from.add(Duration(seconds: length));
    _pausedLeft = null;
    _initial = length;
    _length = length;
    _title = title;
    _next = next;
    _completable = completable;
    _decision = decision;
    _subject = subject;
    _endAlert = _countdownAlert();
    _startTicker();
    _sync();
    _notify();
  }

  /// Ends the rest (Skip, Done, the next set): back to idle, the alert
  /// cancelled. Always a new [generation], even with no rest under way: a
  /// set logged that starts no rest still makes the lock screen's older
  /// buttons stale (iOS keeps a delivered alert, Complete set and all).
  void skip() {
    if (_disposed) return;
    // Ended by the workout (a set logged, the dock's Undo, timers off, the
    // lock screen): nothing to undo.
    _skipped = null;
    _nextGeneration();
    if (_phase == RestPhase.idle) {
      // Nothing on screen changes, but the lock screen's buttons act on the
      // new generation from now on.
      alerts?.setOngoing(_ongoing());
      notifyListeners();
      return;
    }
    _toIdle();
  }

  /// The bar's Skip while counting down: [skip], with the rest kept a
  /// while for the bar's Undo ([canResumeSkipped], [resumeSkipped]), since
  /// a thumb reaching for +15 catches the Skip beside it. Past zero (Done)
  /// it is a plain [skip]: the rest is over anyway.
  void skipByHand() {
    if (_disposed) return;
    if (_phase != RestPhase.running) return skip();
    final kept = (
      endsAt: _endsAt,
      startedAt: _startedAt,
      pausedLeft: _pausedLeft,
      initial: _initial,
      length: _length,
      title: _title,
      next: _next,
      completable: _completable,
      decision: _decision,
      subject: _subject,
      taps: [..._taps],
    );
    skip();
    // Before anyone hears of it: the bar shows the Undo straight away.
    _skipped = kept;
    _notify();
  }

  /// A rest skipped by hand ([skipByHand]) can come back: until a rest is
  /// started or ended otherwise, the Undo's time is up ([dismissSkipped]),
  /// or its overtime would be over.
  bool get canResumeSkipped {
    final s = _skipped;
    if (s == null || _phase != RestPhase.idle) return false;
    final end = s.endsAt;
    return s.pausedLeft != null || (end != null && clock.now().isBefore(end.add(RestLimits.overtimeCap)));
  }

  /// What the skipped rest had left when it was skipped, for the Undo's
  /// line; null with none to bring back.
  Duration? get skippedLeft {
    final s = _skipped;
    if (s == null || !canResumeSkipped) return null;
    final paused = s.pausedLeft;
    if (paused != null) return paused;
    final left = s.endsAt!.difference(clock.now());
    return left.isNegative ? Duration.zero : left;
  }

  /// The bar's Undo after a Skip: the rest comes back as it ran on, to its
  /// own end (not the time left at the Skip), its "Keep", decision and
  /// lock-screen taps with it; in overtime, without the buzz, if its end
  /// has passed meanwhile; paused, if it was. A new [generation], so the
  /// lock screen's buttons act on it again.
  void resumeSkipped() {
    final s = _skipped;
    if (_disposed || s == null || !canResumeSkipped) return;
    _skipped = null;
    final now = clock.now();
    final end = s.endsAt;
    _nextGeneration();
    _startedAt = s.startedAt;
    _endsAt = end;
    _pausedLeft = s.pausedLeft;
    _initial = s.initial;
    _length = s.length;
    _title = s.title;
    _next = s.next;
    _completable = s.completable;
    _decision = s.decision;
    _subject = s.subject;
    _taps
      ..clear()
      ..addAll(s.taps);
    _phase = RestPhase.running;
    if (_pausedLeft != null) {
      _endAlert = null;
    } else {
      if (!now.isBefore(end!)) _phase = RestPhase.overtime;
      _endAlert = _countdownAlert();
      _startTicker();
    }
    _sync();
    _notify();
  }

  /// The Undo's time is up: the skipped rest stays skipped.
  void dismissSkipped() {
    if (_skipped == null) return;
    _skipped = null;
    _notify();
  }

  /// −15 / +15 while counting down. Down to zero (or past it) is a skip, so
  /// the alert goes too; [byHand] (the bar's −15) keeps it for the Undo as
  /// the bar's Skip does. Never longer than [RestLimits.max].
  void adjust(int deltaSeconds, {bool byHand = false}) {
    if (_phase != RestPhase.running) return;
    final left = _left + Duration(seconds: deltaSeconds);
    if (left <= Duration.zero) return byHand ? skipByHand() : skip();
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

  /// The rest under way is [seconds] long from when it started: the plan
  /// it came from changed (the card's rest sheet), or the header's picker
  /// set it. The same rest ([generation], [decision], the lock screen's
  /// taps stay), clamped to [RestLimits.max]; 0 (Off) skips it, as Off does
  /// when a set is logged. Paused with the workout, the time left moves by
  /// as much. A new end still ahead counts down, again for a rest that ran
  /// out meanwhile; one already passed is over from it, without the buzz,
  /// never left on the old end. With [kept] the plan holds the new length
  /// already, so no "Keep" is offered for it.
  void retime(int seconds, {bool kept = false}) {
    if (_disposed || _phase == RestPhase.idle) return;
    final length = math.min(seconds, RestLimits.max);
    if (length <= 0) return skip();
    final paused = _pausedLeft;
    if (paused != null) {
      final left = paused + Duration(seconds: length - _length);
      // Over already: a paused rest that is over just ends, as [pause] ends one.
      if (left <= Duration.zero) return skip();
      _pausedLeft = left;
    } else {
      final start = _startedAt;
      if (start == null) return;
      final end = start.add(Duration(seconds: length));
      final now = clock.now();
      _endsAt = end;
      if (end.isAfter(now)) {
        _phase = RestPhase.running;
        _endAlert = _countdownAlert();
        // An overtime that ran past its cap while away stopped the ticker.
        if (_ticker == null) _startTicker();
      } else {
        _phase = RestPhase.overtime;
        _endAlert = null;
        if (!now.isBefore(end.add(RestLimits.overtimeCap))) return _toIdle();
      }
    }
    _length = length;
    if (kept) _initial = length;
    _sync();
    _notify();
  }

  /// The lock screen's +15, tapped at [tappedAt]: 15 s more while counting
  /// down, once per tap. The same tap can reach the app twice (the port
  /// answered late, so the background isolate queued it too), or after the
  /// lock screen followed it by itself while the app wasn't there
  /// (`restActionFallback`, which notes it in the snapshot); each tap taken
  /// is kept with the rest ([RestSnapshot.taps]), so neither adds it again.
  /// Two taps are 30 s, even on the same countdown before it was posted
  /// again. Returns whether it added the time.
  bool plus15FromLockScreen(DateTime tappedAt) {
    if (_disposed || _phase != RestPhase.running || _pausedLeft != null) return false;
    final id = tappedAt.millisecondsSinceEpoch;
    if (_taps.contains(id)) return false;
    _taps.add(id);
    if (_taps.length > RestSnapshot.maxTaps) _taps.removeAt(0);
    adjust(15);
    return true;
  }

  /// The iOS card's +15 or −15 ([seconds]), tapped at [tappedAt] and taken
  /// now, live or late (the platform kept it while the app wasn't there):
  /// worked out from when it was tapped, as the card moved its own
  /// countdown (`WorkoutCardFallback`), so the app ends the rest where the
  /// card and its rest-over alert do. The end moves by [seconds], with at
  /// most [RestLimits.max] left from the tap. A rest that has run out since
  /// the tap but whose moved end is still ahead counts down again; one
  /// whose moved end has passed too is over from that end. A −15 down to
  /// zero (or past it) is a skip, as the app's −15 is. Nothing for a rest
  /// that wasn't counting down when tapped (the card offered no ±15 then),
  /// or paused. Once per tap ([RestSnapshot.taps]). Returns whether it took
  /// the tap.
  bool adjustFromCard(int seconds, DateTime tappedAt) {
    if (_disposed || _phase == RestPhase.idle || _pausedLeft != null) return false;
    final end = _endsAt;
    if (end == null) return false;
    final now = clock.now();
    final from = tappedAt.isAfter(now) ? now : tappedAt;
    if (!from.isBefore(end)) return false;
    final id = tappedAt.millisecondsSinceEpoch;
    if (_taps.contains(id)) return false;
    _taps.add(id);
    if (_taps.length > RestSnapshot.maxTaps) _taps.removeAt(0);
    final left = end.difference(from) + Duration(seconds: seconds);
    if (left <= Duration.zero) {
      skip();
      return true;
    }
    const most = Duration(seconds: RestLimits.max);
    final later = from.add(left > most ? most : left);
    _length = math.max(0, _length + (later.difference(end).inMilliseconds / 1000).round());
    _endsAt = later;
    if (later.isAfter(now)) {
      _phase = RestPhase.running;
      _endAlert = _countdownAlert();
      // An overtime that ran past its cap while away stopped the ticker.
      if (_ticker == null) _startTicker();
    } else {
      _phase = RestPhase.overtime;
      _endAlert = null;
    }
    _sync();
    _notify();
    return true;
  }

  /// What comes next changed during the rest (another row or exercise
  /// focused, a set added, a value or the unit changed): the lock-screen
  /// countdown and the alert say [next] from now on, so their Complete set
  /// logs the set they show (`LiveWorkout` follows the workout), offered
  /// only while [completable]. An alert already due (overtime) is left as
  /// it is: posting it again would cancel one that is running late. While
  /// idle the next rest says it; the lock screen's workout between rests
  /// ([workout]) follows the workout from here too (paused, another set
  /// next, all sets done).
  void updateNext(String? next, {bool completable = true}) {
    if (_disposed) return;
    if (_phase == RestPhase.idle || _pausedLeft != null) {
      alerts?.setOngoing(_ongoing());
      if (_phase == RestPhase.idle) return;
    }
    // What its Complete set starts can change with no new label (the rest
    // sheet, Settings' rests): kept again then too.
    if (next == _next && completable == _completable && _afterComplete?.call() == _afterKept) return;
    _next = next;
    _completable = completable;
    if (_phase == RestPhase.running && _pausedLeft == null) _endAlert = _countdownAlert();
    _sync();
  }

  /// The lock screen's Complete set logged the workout's last set while the
  /// app is away, and no rest follows: the countdown's place says so ("All
  /// sets done · Open … to finish", no buttons; design/rest.md §11.1)
  /// rather than going blank. It goes when the app is back, as the countdown
  /// would.
  void showWorkoutDone() {
    if (_disposed || _visible || _phase != RestPhase.idle || !_lockScreenEnabled()) return;
    // The workout's own says it, and stays up until it is finished.
    alerts?.setOngoing(_workout == null ? RestOngoing.workoutDone() : _ongoing());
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
        final end = _endsAt;
        final missed = _endAlert != null &&
            _pausedLeft == null &&
            end != null &&
            !clock.now().isBefore(end) &&
            _alertsEnabled();
        _catchUp();
        _checkBlocked(missed);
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

  /// Reads the permissions again (they may have changed while away); when
  /// a rest ran out meanwhile with its alert wanted ([missed]) and
  /// notifications are blocked, says so ([onBlockedAlert]). Not on a null
  /// answer: the service couldn't say.
  void _checkBlocked(bool missed) {
    final a = alerts;
    if (a == null) return;
    unawaited(a.refreshPermissions().then((status) {
      if (missed && status.notifications == false && !_disposed) onBlockedAlert?.call();
    }, onError: (Object e) => debugPrint('Couldn\'t read the rest alert permissions: $e')));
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
    _skipped = null;
    final id = sessionId;
    if (id == null || snapshot.sessionId != id) return;
    final now = clock.now();
    final end = snapshot.endsAt;
    final paused = snapshot.pausedLeft;
    _length = _initial = snapshot.totalSeconds;
    _title = snapshot.title;
    _next = snapshot.next;
    _completable = snapshot.completable;
    _taps
      ..clear()
      ..addAll(snapshot.taps);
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
    return RestEndAlert(
      endsAt: end,
      exercise: _title,
      next: _next,
      inApp: _visible,
      target: _target(),
      // There is a set to log from the alert (iOS's Complete set).
      canComplete: completable,
    );
  }

  /// The lock screen with the app away: the rest's countdown, with its
  /// buttons (Complete set while there is a next set that can be logged,
  /// [completable]; +15 while counting down; Skip, Done in overtime). Else,
  /// with a [workout] to show, the workout between rests: its clock and the
  /// set that is next, with Complete set, or paused with none. An overtime
  /// that has run its course with the app away is between rests too.
  RestOngoing? _ongoing() {
    if (_visible || !_lockScreenEnabled()) return null;
    final end = _endsAt;
    final resting = end != null &&
        _pausedLeft == null &&
        (_phase == RestPhase.running ||
            (_phase == RestPhase.overtime && clock.now().isBefore(end.add(RestLimits.overtimeCap))));
    if (!resting) return _between();
    return RestOngoing.resting(
      endsAt: end,
      exercise: _title,
      next: _next,
      completable: _completable,
      target: _target(),
      overtime: _phase == RestPhase.overtime,
    );
  }

  /// The workout between rests, or paused ([RestOngoing.between]); null
  /// without a [workout] to show.
  RestOngoing? _between() {
    final w = _workout?.call();
    if (w == null) return null;
    final id = sessionId;
    final next = w.next;
    return RestOngoing.between(
      headline: w.headline,
      detail: w.detail,
      clockStart: w.clockStart,
      // A rest paused is the workout paused.
      pausedAt: w.pausedAt ?? (_pausedLeft != null ? clock.now() : null),
      target: id == null || next == null ? null : RestActionTarget(sessionId: id, generation: _generation, next: next),
      canComplete: next != null,
    );
  }

  RestSnapshot? _snapshot() {
    final id = sessionId;
    if (id == null || _phase == RestPhase.idle) return null;
    _afterKept = _afterComplete?.call();
    return RestSnapshot(
      sessionId: id,
      phase: _phase,
      endsAt: _endsAt,
      pausedLeft: _pausedLeft,
      totalSeconds: _length,
      title: _title,
      next: _next,
      completable: _completable,
      taps: [..._taps],
      after: _afterKept,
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
      // whether it was late before the rest goes idle ([_catchUp]). The
      // lock screen goes back to the workout ([_ongoing]).
      _stopTicker();
      alerts?.setOngoing(_ongoing());
      return;
    }
    _notifyIfShownChanged();
  }

  /// Rest over with the app in front: the buzz (unless vibration is off in
  /// Settings), and the announcement.
  void _restOver() {
    _cancelPulses();
    if (_vibrateEnabled()) {
      _haptics.pulse();
      for (var i = 1; i < pulses; i++) {
        _pulseTimers.add(Timer(pulseGap * i, _haptics.pulse));
      }
    }
    _announcer(_next == null ? tr('Rest over') : tr('Rest over. Next: {0}', [_next]));
  }

  void _toIdle() {
    _phase = RestPhase.idle;
    _startedAt = null;
    _endsAt = null;
    _pausedLeft = null;
    _endAlert = null;
    _decision = null;
    _subject = null;
    _taps.clear();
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
