import 'dart:async';

import 'package:flutter/widgets.dart';

import '../models/set_type.dart';
import '../services/live_activity_service.dart';
import '../services/rest_sounds.dart';
import '../utils/units.dart';
import 'active_session_controller.dart';
import 'log_with_rest.dart' show restAfterComplete;
import 'rest_store.dart';
import 'rest_timer_controller.dart';
import 'settings_controller.dart';
import '../l10n/l10n.dart';

/// What workout [c]'s lock-screen card shows now ([WorkoutCard]), with
/// [rest] its rest timer; null when it shows none: a workout typed in after
/// the fact (`loggedFor`, H19) runs no rest and has no lock-screen timer.
///
/// - The set that is next (the set dock's): its exercise, which set it is
///   among its table's rows of its kind ("Set 3 of 4", "Warm-up 1 of 2",
///   "Drop set", "Set 5" past the planned rows, ", left" for a side), and
///   its values as the dock shows them for the exercise's tracking, in its
///   own unit or the lifter's [unit] ("8 × 60 kg", "8 reps", "−20 kg × 8",
///   "0:45", "5 km · 25:00": [ActiveSessionController.nextUpValues], the
///   tail of what the rest bar and the Android notification say); its
///   superset's pill ("Superset A1").
/// - Resting: the rest's start and end, and what the card says once it is
///   over ("Time for set 3 · 8 × 60 kg"). Paused with the workout: the time
///   left. In overtime, an end that has passed: the card reads "Rest over".
/// - Always the workout's honest clock: where it reads zero, and where it
///   stands while the workout is paused.
/// - All sets done: "All sets done" and how to finish, as the Android note
///   says ([RestOngoing.workoutDone]).
/// - Its buttons (iOS 17+), on [rest]'s generation as the notifications'
///   buttons are: Complete set while the set that is next can be logged as
///   it shows, naming it as the dock does ([ActiveSessionController.nextUpLabel],
///   which a live Complete set is checked against); −15, +15 and Skip while
///   a rest runs. None while the workout is paused (Android's countdown is
///   down then too). And what the card says when it follows a tap by itself
///   ([RestOngoing.setSaved]), and for a Complete set the rest it starts
///   ([restAfterComplete]) and that rest's alert, so it is timed and
///   alerted with the app away, or "All sets done" after the last set.
/// - Its own words (the status line, the clock's caption, the buttons) in
///   the app's language ([WorkoutCardWords]), the exercise by its
///   `displayName`, and right to left in Arabic: every word comes from here
///   (decisions.md, la-a-card), in the language the app and the Android
///   notification use.
WorkoutCard? workoutCardFor(ActiveSessionController c,
    {RestTimerController? rest, required WeightUnit unit, WorkoutCardColors? colors, RestAlertSound? alertSound}) {
  if (c.loggedFor != null) return null;
  final done = c.workoutComplete;
  final focus = done ? null : c.focusedExercise;
  String headline;
  String? detail;
  String? restOver;
  String? group;
  if (focus != null) {
    final exercise = c.exerciseOf(focus);
    final row = c.currentRowOf(focus, exercise: exercise);
    // The set's values as the countdown names them, a set plan's "+" set
    // as "5+ × 85 kg" (F248); nothing to name for a run set to no distance
    // and no time.
    final target = c.nextUpValues(unit) ?? '';
    // A single-side set Complete set logs whole is named whole, as the
    // countdown names it ([ActiveSessionController.nextUpLabel]).
    final partner = c.wholeSetPartner(focus, exercise: exercise);
    final SetRowKey whole = (setNumber: row.setNumber, side: null);
    final label = partner == null ? _setLabel(focus, row) : tr('{0}, both sides', [_setLabel(focus, whole)]);
    final name = partner == null ? _setName(focus, row) : tr('{0}, both sides', [_setName(focus, whole)]);
    headline = focus.exercise.displayName;
    detail = target.isEmpty ? label : '$label · $target';
    restOver = target.isEmpty ? tr('Time for {0}', [name]) : tr('Time for {0} · {1}', [name, target]);
    group = c.supersetOf(focus)?.cardLabel;
  } else if (done) {
    final note = RestOngoing.workoutDone();
    headline = note.title;
    detail = note.body;
  } else {
    // A freeform workout with no exercise yet.
    headline = c.title;
  }
  DateTime? restStart;
  DateTime? restEnd;
  Duration? restPausedLeft;
  if (rest != null && rest.isActive) {
    if (rest.isPaused) {
      restPausedLeft = Duration(seconds: rest.remainingSeconds);
    } else {
      restEnd = rest.endsAt;
      restStart = rest.startedAt;
    }
  }
  final canComplete = focus != null && c.nextUpLoggable;
  RestActionTarget? target;
  RestActionTarget? skipTarget;
  if (rest != null && c.pausedAt == null && restPausedLeft == null && (canComplete || rest.isActive)) {
    final next = focus == null ? null : c.nextUpLabel(unit);
    target = RestActionTarget(
      sessionId: c.session.id,
      generation: rest.generation,
      endsAt: rest.isRunning ? rest.endsAt : null,
      next: next,
    );
    if (rest.isActive) {
      skipTarget = RestActionTarget(sessionId: c.session.id, generation: rest.generationAfterSkip, next: next);
    }
  }
  // What its Complete set starts when the card follows it by itself (the
  // app away): the next rest from the tap, with its alert in [alertSound]
  // (null: Settings' alerts off), or "All sets done" after the last set.
  final after = canComplete && target != null ? restAfterComplete(c) : null;
  final afterSeconds = after?.seconds;
  final saved = canComplete && target != null
      ? ((after?.workoutDone ?? false) ? RestOngoing.workoutDone() : RestOngoing.setSaved())
      : null;
  final sound = alertSound?.sound;
  return WorkoutCard(
    sessionId: c.session.id,
    workout: c.title,
    headline: headline,
    detail: detail,
    group: group,
    restOver: restOver,
    restStart: restStart,
    restEnd: restEnd,
    restPausedLeft: restPausedLeft,
    clockStart: c.activeSince,
    clockPausedAt: c.pausedAt,
    done: done,
    target: target,
    skipTarget: skipTarget,
    canComplete: canComplete && target != null,
    savedHeadline: saved?.title,
    savedDetail: afterSeconds == null ? saved?.body : RestOngoing.savedRestingBody,
    afterSeconds: afterSeconds,
    afterAlert: afterSeconds == null || sound == null
        ? null
        : {
            'title': tr('Rest over'),
            'body': tr('Time for your next set.'),
            'sound': sound.iosFile ?? (sound.plays ? 'default' : ''),
          },
    colors: colors,
    words: WorkoutCardWords.now(),
    rtl: L10n.isArabic,
  );
}

/// What Android's lock screen shows of workout [c] between rests
/// ([OngoingWorkout], `RestTimerController.workout`): the iOS card's words
/// for the set that is next, in the lifter's [unit], and its clock; null
/// where the card shows none (a workout typed in after the fact). Complete
/// set names the set as the dock does, while it can be logged as it shows.
OngoingWorkout? ongoingWorkoutFor(ActiveSessionController c, {required WeightUnit unit}) {
  final card = workoutCardFor(c, unit: unit);
  if (card == null) return null;
  final loggable = !card.done && c.focusedExercise != null && c.nextUpLoggable;
  return (
    headline: card.headline,
    detail: card.detail,
    clockStart: card.clockStart,
    pausedAt: card.clockPausedAt,
    next: loggable ? c.nextUpLabel(unit) : null,
  );
}

/// How many of [e]'s rows up to [setNumber] are of [type] (the table counts
/// rows past its end as normal).
int _rowsOf(SessionExercise e, SetType type, int setNumber) {
  var n = 0;
  for (var i = 1; i <= setNumber; i++) {
    if (e.typeOf(i) == type) n++;
  }
  return n;
}

/// "Set 3 of 4": [row] among the rows of its kind, as the SET column numbers
/// them (W W 1 2 3 F), "of" the table's rows of that kind; a set past them
/// is "Set 5". A drop or failure set says so. Whole phrases, so Arabic can
/// put the words where it needs them.
String _setLabel(SessionExercise e, SetRowKey row) {
  final n = row.setNumber;
  final type = e.typeOf(n);
  final String label;
  switch (type) {
    case SetType.normal || SetType.warmup:
      final k = _rowsOf(e, type, n);
      final of = _rowsOf(e, type, e.rowCount);
      label = type == SetType.normal
          ? (k <= of ? tr('Set {0} of {1}', [k, of]) : tr('Set {0}', [k]))
          : (k <= of ? tr('Warm-up {0} of {1}', [k, of]) : tr('Warm-up {0}', [k]));
    case SetType.drop:
      label = tr('Drop set');
    case SetType.failure:
      label = tr('Failure set');
  }
  final side = row.side;
  // The whole side phrase after the locale's comma, as the rest bar's next-up line says it (F219).
  return side == null ? label : tr('{0}, {1}', [label, side.sideName]);
}

/// "set 3", "warm-up 2", "the drop set": [row] as "Time for …" says it.
String _setName(SessionExercise e, SetRowKey row) {
  final n = row.setNumber;
  final type = e.typeOf(n);
  final name = switch (type) {
    SetType.normal => tr('set {0}', [_rowsOf(e, type, n)]),
    SetType.warmup => tr('warm-up {0}', [_rowsOf(e, type, n)]),
    SetType.drop => tr('the drop set'),
    SetType.failure => tr('the failure set'),
  };
  final side = row.side;
  return side == null ? name : tr('{0}, {1}', [name, side.sideName]);
}

/// Moves the taps on the iOS card's buttons that the app wasn't there to
/// take (the platform keeps them in the App Group: the app wasn't running,
/// or didn't have their workout in memory) to `rest.actionQueue`, where the
/// notifications' kept taps wait, for their workout to replay once it is in
/// memory (`LiveWorkout.replayKeptActions`): through the same checks (the
/// rest's generation, +15 once per tap), with a Complete set logged when it
/// was tapped. Each tap is handed over once ([LiveActivityService.drainTaps]).
///
/// A tap for a workout [isOpen] says isn't open any more (finished,
/// discarded) is dropped; without [isOpen] (launch, before the workouts are
/// read) all are kept, and the launch drops those of closed workouts
/// (`restColdStart`). A ±15 on a rest no timer holds ([inMemory] says which
/// workout one does) moves the stored rest as the card moved its countdown,
/// from when it was tapped ([RestStore.followPlus15],
/// [RestStore.followMinus15]), so the workout restores the rest the card
/// showed, however late it is opened. Launch runs this before anything is
/// pruned, so a workout whose set the card took stays
/// ([RestStore.workoutsAwaitingSet]), with a rest under way or not.
///
/// Returns the workouts it kept taps for.
Future<Set<String>> keepCardTaps(
  LiveActivityService cards,
  RestStore store, {
  bool Function(String sessionId)? isOpen,
  bool Function(String sessionId)? inMemory,
}) async {
  final kept = <String>{};
  await cards.drainTaps((taps) async {
    for (final tap in taps) {
      if (isOpen != null && !isOpen(tap.sessionId)) continue;
      if (!(inMemory?.call(tap.sessionId) ?? false)) {
        switch (tap.kind) {
          case RestActionKind.plus15:
            await store.followPlus15(tap);
          case RestActionKind.minus15:
            await store.followMinus15(tap);
          case RestActionKind.complete || RestActionKind.skip:
            break;
        }
      }
      await store.queueAction(tap);
      kept.add(tap.sessionId);
    }
  });
  return kept;
}

/// Keeps the iOS lock-screen card ([LiveActivityService]) on the workout in
/// memory: the one on screen or the one minimised, which `LiveWorkout`
/// hands over ([follow]). It hears every change the Android countdown
/// follows and more: a rest started, moved by ±15, skipped or run out
/// (overtime); a set logged, another row or exercise in focus, a value
/// edited, a superset changed; the unit and the level's drafts
/// ([refresh]); Pause, and time away left out.
///
/// Changes in one frame (a workout opened as another is ended, a set
/// logged and its rest started) are one wish: the card is worked out once,
/// after them. Settings' lock-screen switch (`settings.restLockScreen`) off
/// is no card; turning it off and on brings back a card that was swiped
/// away. Coming back to the app starts a card that couldn't start while it
/// was away.
class WorkoutLiveActivity {
  WorkoutLiveActivity(this._service, {SettingsController? settings, String Function()? themeId})
      : _settings = settings,
        _themeId = themeId {
    _on = _lockScreenOn;
    _lifecycle = AppLifecycleListener(onResume: _service.onForeground);
  }

  final LiveActivityService _service;
  final SettingsController? _settings;

  /// The theme the app is drawn in (a Pro look falls back without Pro);
  /// Settings' choice when not given.
  final String Function()? _themeId;
  late final AppLifecycleListener _lifecycle;

  ActiveSessionController? _c;
  RestTimerController? _rest;

  /// What of the rest the card shows when it last changed: the timer's
  /// listeners hear every second, the card only these.
  Object? _restShown;

  /// Settings' switch when last read.
  late bool _on;
  bool _scheduled = false;
  bool _disposed = false;

  bool get _lockScreenOn => _settings?.restLockScreen ?? true;

  /// The workout in memory is now [c], with its rest [rest] (both null for
  /// none: finished, discarded, or no workout open).
  void follow(ActiveSessionController? c, RestTimerController? rest) {
    if (identical(c, _c) && identical(rest, _rest)) return;
    _c?.removeListener(_changed);
    _rest?.removeListener(_onRest);
    _c = c?..addListener(_changed);
    _rest = rest?..addListener(_onRest);
    _restShown = _restNow();
    _changed();
  }

  /// Settings or the level changed (the unit, the lock-screen switch, a
  /// fresh draft's values).
  void refresh() => _changed();

  /// The open workouts now: an earlier run's card for one that is gone
  /// goes.
  void retain(Iterable<String> open) => _service.retain(open.toSet());

  Object? _restNow() {
    final r = _rest;
    if (r == null) return null;
    // The generation is what the buttons act on: a set logged that starts
    // no rest moves it on with nothing else.
    return (r.phase, r.startedAt, r.endsAt, r.isPaused ? r.remainingSeconds : null, r.generation);
  }

  void _onRest() {
    final now = _restNow();
    if (now == _restShown) return;
    _restShown = now;
    _changed();
  }

  void _changed() {
    if (_scheduled || _disposed) return;
    _scheduled = true;
    scheduleMicrotask(_push);
  }

  void _push() {
    _scheduled = false;
    if (_disposed) return;
    final on = _lockScreenOn;
    if (_on && !on) {
      _service
        ..forgetDismissed()
        // An earlier run's card for a workout still open isn't the one
        // shown: it goes as well.
        ..endAdopted();
    }
    _on = on;
    final c = _c;
    if (c == null || !on) return _service.show(null);
    try {
      final theme = _themeId?.call() ?? _settings?.palette.id;
      final settings = _settings;
      _service.show(workoutCardFor(c,
          rest: _rest,
          unit: settings?.workoutUnit ?? WeightUnit.kg,
          colors: theme == null ? null : WorkoutCardColors.of(theme),
          // Settings' alert switch, as the app's own alert follows it.
          alertSound: settings == null
              ? RestAlertSound.fallback
              : settings.restAlerts
                  ? settings.restAlertSound
                  : null));
    } catch (e) {
      // The card keeps what it showed; the next change tries again.
      debugPrint('Couldn\'t work out the Live Activity: $e');
    }
  }

  void dispose() {
    follow(null, null);
    _disposed = true;
    _lifecycle.dispose();
    _service.show(null);
  }
}
