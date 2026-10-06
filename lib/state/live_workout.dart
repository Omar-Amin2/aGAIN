import 'package:flutter/widgets.dart';

import 'active_session_controller.dart';
import 'history_store.dart';
import 'rest_timer_controller.dart';
import 'session_layout_store.dart';

/// The workout minimised in this run of the app (H11's chevron-down): its
/// screen is closed, but the workout goes on. Its controller and its rest
/// timer are kept here, so reopening it from Home finds it as it was left:
/// the rest still counting down, values set on rows not logged yet, the
/// focus. Its sets are in the database either way, so a workout the app
/// was closed on is rebuilt from there instead (`resumeWorkout`).
///
/// One workout at a time: opening another ends the one kept. A kept
/// workout discarded from Home (it leaves [HistoryStore.inProgress]) is
/// ended too, so its rest doesn't go off for a workout that is gone.
///
/// While it keeps a workout it forwards the app's lifecycle to the kept
/// rest, as the workout screen does while it is up (roadmap §3.13): a rest
/// minimised and then left with the phone locked still moves its alert to
/// the heads-up channel and posts the lock-screen countdown.
class LiveWorkout {
  /// [layouts] are the open workouts' saved tables, so [holds] also sees a
  /// workout the app was closed on.
  LiveWorkout(this._history, {SessionLayoutStore? layouts}) : _layouts = layouts {
    _history.addListener(_onHistory);
  }

  final HistoryStore _history;
  final SessionLayoutStore? _layouts;
  ActiveSessionController? _kept;
  RestTimerController? _rest;
  AppLifecycleListener? _lifecycle;

  /// Whether the kept workout has shown in [HistoryStore.inProgress]: it
  /// is read back there when minimised, so until then its absence means
  /// nothing.
  bool _listed = false;

  /// The workout [sessionId], if it was minimised in this run and is kept.
  ActiveSessionController? minimised(String sessionId) {
    final c = _kept;
    return c != null && c.session.id == sessionId ? c : null;
  }

  /// Whether a workout is kept here: minimised, and still going (its rest
  /// timer too). The shell then treats the lifter as in a workout, as with
  /// its screen open (no store messages, roadmap §5.3).
  bool get keeping => _kept != null;

  /// Whether an open workout has exercise [exerciseId] on its list, logged
  /// or not: the one kept here (its controller holds the id), or any
  /// unfinished one whose saved tables list it ([SessionLayoutStore]: one
  /// the app was closed on, an exercise added before its first set). The
  /// library's details sheet then offers no Merge or Delete for it, and an
  /// import's Undo keeps it, until the workout is finished or discarded
  /// (`ExerciseHolder.workout`, the data track's merge checklist). Logged
  /// sets and the routine's items are the database's own guard
  /// (`ExerciseInWorkoutException`, `ExerciseRepository.usage`).
  bool holds(String exerciseId) {
    if (_kept?.exercises.any((e) => e.exercise.id == exerciseId) ?? false) return true;
    final layouts = _layouts;
    return layouts != null &&
        _history.inProgress.any((s) => layouts.load(s.id)?.forExercise(exerciseId) != null);
  }

  /// Ends the kept workout without touching its sets: "Erase all data" and
  /// a replacing restore call it before they change the database, so no
  /// controller writes to a workout that is gone and its rest alert is
  /// cancelled. A workout still in the database can be resumed from Home
  /// as after a relaunch.
  void end() => _end();

  /// The workout screen opens on [c]: the rest timer kept with it, if [c]
  /// was minimised (the screen owns both again). Any other workout kept is
  /// ended.
  RestTimerController? open(ActiveSessionController c) {
    if (!identical(c, _kept)) {
      _end();
      return null;
    }
    final rest = _rest;
    _stopForwarding();
    _kept = null;
    _rest = null;
    _listed = false;
    return rest;
  }

  /// The screen closes on [c] without ending the workout (minimised):
  /// keeps it and [rest] until it is opened again.
  void keep(ActiveSessionController c, RestTimerController rest) {
    if (!identical(c, _kept)) _end();
    _kept = c;
    _rest = rest;
    _listed = false;
    _stopForwarding();
    _lifecycle = AppLifecycleListener(onStateChange: rest.onLifecycle);
    _onHistory();
  }

  void _stopForwarding() {
    _lifecycle?.dispose();
    _lifecycle = null;
  }

  void _onHistory() {
    final c = _kept;
    if (c == null) return;
    final listed = _history.inProgress.any((s) => s.id == c.session.id);
    if (listed) {
      _listed = true;
    } else if (_listed) {
      // Discarded from Home.
      _end();
    }
  }

  void _end() {
    _stopForwarding();
    _rest?.dispose();
    _kept?.dispose();
    _kept = null;
    _rest = null;
    _listed = false;
  }

  void dispose() {
    _history.removeListener(_onHistory);
    _end();
  }
}
