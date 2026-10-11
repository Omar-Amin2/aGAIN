import 'dart:async';

import 'package:clock/clock.dart';
import 'package:flutter/foundation.dart';

/// One hold being timed (logging.md §14.2): a row of a duration exercise's
/// card, counted up on the wall clock from [startedAt], less the time the
/// workout was paused meanwhile.
class HoldRun<C, R> {
  HoldRun._(this.card, this.row, this.targetSeconds, this.startedAt);

  /// The card it runs on, and its row ("set 2").
  final C card;
  final R row;

  /// The time the row aims at: what the button read ("Start 0:45 hold").
  final int targetSeconds;
  final DateTime startedAt;

  Duration _paused = Duration.zero;
  DateTime? _pausedAt;

  /// Whether [targetSeconds] was reached (once: the haptic fires once).
  bool get targetReached => _targetReached;
  bool _targetReached = false;

  bool get isPaused => _pausedAt != null;

  /// Whole seconds held by [now]; the open pause doesn't count.
  int elapsedSeconds(DateTime now) {
    final end = _pausedAt ?? now;
    final held = end.difference(startedAt) - _paused;
    return held.isNegative ? 0 : held.inSeconds;
  }
}

/// The holds of a workout's duration exercises (logging.md §14.2), at most
/// one per card: "Start 0:45 hold" counts up "0:23 / 0:45", Done logs the
/// time held. A hold keeps running on its own card while the lifter logs
/// another exercise (§14.6), and pauses with the workout.
///
/// It ticks once a second while a hold runs, so the card and the dock
/// redraw the time; [onTargetReached] is called once per hold when it
/// reaches its target (the screen's heavy haptic), and the hold carries on
/// past it.
class HoldTimer<C, R> extends ChangeNotifier {
  HoldTimer({this.onTargetReached});

  /// Called once when a hold reaches its target.
  void Function(HoldRun<C, R> run)? onTargetReached;

  final Map<C, HoldRun<C, R>> _runs = {};
  Timer? _ticker;
  bool _disposed = false;

  /// The hold running on [card]; null when none.
  HoldRun<C, R>? runOf(C card) => _runs[card];

  /// Whether a hold runs on [card], on [row] when given.
  bool isRunning(C card, [R? row]) {
    final run = _runs[card];
    return run != null && (row == null || run.row == row);
  }

  bool get isEmpty => _runs.isEmpty;

  /// Starts timing [row] of [card] against [targetSeconds], replacing a
  /// hold already on that card. [paused] starts it stopped (the workout is
  /// paused): it counts from the resume.
  HoldRun<C, R> start(C card, R row, int targetSeconds, {bool paused = false}) {
    final now = clock.now();
    final run = HoldRun<C, R>._(card, row, targetSeconds, now);
    if (paused) run._pausedAt = now;
    _runs[card] = run;
    _tick();
    return run;
  }

  /// Stops [card]'s hold and returns the seconds held (at least 1: Done on
  /// a hold just started still logs a set); null when none runs.
  int? stop(C card) {
    final run = _runs.remove(card);
    if (run == null) return null;
    final held = run.elapsedSeconds(clock.now());
    _tick();
    return held < 1 ? 1 : held;
  }

  /// Drops [card]'s hold without logging it.
  void cancel(C card) {
    if (_runs.remove(card) == null) return;
    _tick();
  }

  /// Drops every hold (the workout finished or was discarded).
  void cancelAll() {
    if (_runs.isEmpty) return;
    _runs.clear();
    _tick();
  }

  /// The workout was paused at [at]: every hold stops counting.
  void pause(DateTime at) {
    var changed = false;
    for (final run in _runs.values) {
      if (run._pausedAt != null) continue;
      run._pausedAt = at;
      changed = true;
    }
    if (changed) _tick();
  }

  /// The workout runs again at [at]: the holds count on from where they
  /// stopped.
  void resume(DateTime at) {
    var changed = false;
    for (final run in _runs.values) {
      final since = run._pausedAt;
      if (since == null) continue;
      if (at.isAfter(since)) run._paused += at.difference(since);
      run._pausedAt = null;
      changed = true;
    }
    if (changed) _tick();
  }

  /// Notifies, fires [onTargetReached] for each hold that just reached its
  /// target, and keeps the once-a-second ticker running only while a hold
  /// counts.
  void _tick() {
    if (_disposed) return;
    final now = clock.now();
    for (final run in [..._runs.values]) {
      if (!run._targetReached && run.targetSeconds > 0 && run.elapsedSeconds(now) >= run.targetSeconds) {
        run._targetReached = true;
        onTargetReached?.call(run);
      }
    }
    final counting = _runs.values.any((r) => !r.isPaused);
    if (counting && _ticker == null) {
      _ticker = Timer.periodic(const Duration(seconds: 1), (_) => _tick());
    } else if (!counting) {
      _ticker?.cancel();
      _ticker = null;
    }
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _ticker?.cancel();
    _ticker = null;
    super.dispose();
  }
}
