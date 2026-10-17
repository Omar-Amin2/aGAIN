import 'package:clock/clock.dart';

import '../services/rest_resolver.dart';
import '../utils/units.dart';
import 'active_session_controller.dart';
import 'rest_timer_controller.dart';

/// What the lock screen's Complete set would start, logged now: the rest
/// logging [c]'s current row calls for, the workout done, or neither; null
/// with nothing left to log. A single-side set it logs whole
/// ([ActiveSessionController.wholeSetPartner], as `LiveWorkout` does) starts
/// the rest after both sides; one it logs a side of starts none, as
/// [logWithRest] goes straight to the other side. The timer keeps it with
/// its rest (its `afterComplete`), so a Complete
/// set the app wasn't there for still starts the next rest's countdown and
/// alert (`restActionFallback`).
RestAfter? restAfterComplete(ActiveSessionController c) {
  final f = c.focusedExercise;
  if (f == null || c.workoutComplete) return null;
  final ex = c.exerciseOf(f);
  final d = c.wholeSetPartner(f, exercise: ex) != null
      ? c.previewRest(f, exercise: ex)
      : c.restAfter(f, c.currentRowOf(f, exercise: ex), exercise: ex);
  if (d.startsTimer) return (seconds: d.seconds, workoutDone: false);
  return (seconds: null, workoutDone: d.source == RestSource.workoutComplete);
}

/// The entry whose log started the rest now running, per rest timer, so
/// undoing that log (the set dock's Undo) stops its rest and never one
/// started by hand.
final restStartedBy = Expando<String>('restStartedBy');

/// The set dock's Log and a row's ✓ (`logSet`) without a screen, shared
/// with the lock screen's Complete set (`LiveWorkout`): logs [row] of
/// [item] (its current row when null) and
/// starts the rest it calls for, timed from the log, or ends the rest under
/// way when it calls for none; if the write fails, the rest it started is
/// skipped again. Null when nothing was logged (a set still saving, a row
/// already logged).
///
/// With [at] the set is logged at that time (a tap kept while the app was
/// closed, replayed later), and its rest starts only if it would still be
/// running now.
///
/// The set is the controller's, with the values its row shows: the
/// routine's targets, history, or the level's fresh draft
/// (`TrainingDefaults.freeformDraft`, P5a) when there is neither, so the
/// lock screen logs what the dock would. It has reps and no time or
/// distance, as v6's CHECKs want; a row without reps is refused here as on
/// the dock ([ActiveSessionController.logRefusal]), and the rest it starts
/// offers no Complete set for such a row
/// ([ActiveSessionController.nextUpLoggable]).
LogOutcome? logWithRest(
  ActiveSessionController c,
  RestTimerController rest,
  SessionExercise item, {
  SetRowKey? row,
  required WeightUnit unit,
  DateTime? at,
}) {
  LogOutcome? log() => row == null ? c.logNext(item) : c.logRow(item, row);
  final outcome = at == null ? log() : _loggedAt(at, log);
  if (outcome == null) return null;
  final entry = outcome.entry;
  final decision = outcome.decision;
  final loggedAt = entry?.loggedAt ?? clock.now();
  final started = entry != null &&
      decision != null &&
      decision.startsTimer &&
      loggedAt.add(Duration(seconds: decision.seconds)).isAfter(clock.now());
  if (started) {
    rest.start(
      decision.seconds,
      // From the tap, not from when the write or this frame got here.
      startedAt: loggedAt,
      // In the app's language, as the hourglass's rest names it.
      title: item.exercise.displayName,
      next: c.nextUpLabel(unit),
      completable: c.nextUpLoggable,
      decision: decision,
      subject: item,
    );
    restStartedBy[rest] = entry.id;
  } else if (entry != null) {
    // Single-side sets go straight to the other side, rest after both.
    rest.skip();
  }
  if (started) {
    outcome.saved.then((error) {
      if (error != null && restStartedBy[rest] == entry.id) rest.skip();
    });
  }
  return outcome;
}

/// Runs [body] with `clock.now()` at [at] (never later than now), for
/// that synchronous call only: a timer or a write [body] starts reads the
/// real time once it runs, so nothing outlives the log on a stopped clock.
T _loggedAt<T>(DateTime at, T Function() body) {
  final outer = clock;
  final now = outer.now();
  final when = at.isAfter(now) ? now : at;
  var fixed = true;
  try {
    return withClock(Clock(() => fixed ? when : outer.now()), body);
  } finally {
    fixed = false;
  }
}

