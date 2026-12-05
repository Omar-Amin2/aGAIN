import 'dart:async';

import 'package:flutter/widgets.dart';

import '../config/rest_limits.dart';
import '../models/set_entry.dart';
import '../services/live_activity_service.dart';
import '../utils/units.dart';
import 'active_session_controller.dart';
import 'history_store.dart';
import 'log_with_rest.dart';
import 'rest_store.dart';
import 'rest_timer_controller.dart';
import 'session_layout_store.dart';
import 'settings_controller.dart';
import 'training_profile.dart';
import 'workout_live_activity.dart';
import '../l10n/l10n.dart';

/// A workout in memory and its rest: the one on screen, or the one kept
/// minimised.
class _Held {
  _Held(this.controller, this.rest, {this.notify, this.onLogged, this.screen});

  final ActiveSessionController controller;
  final RestTimerController rest;

  /// The workout screen that attached it ([LiveWorkout.attach]), if given:
  /// only that screen detaches it.
  final Object? screen;

  /// Tells the lifter something on the workout screen (a snackbar); null
  /// for a minimised workout.
  final void Function(String message)? notify;

  /// The lock screen logged sets on the workout screen's workout: it
  /// celebrates their records once the lifter is back (F264). Null for a
  /// minimised workout, whose screen does so as it opens.
  final VoidCallback? onLogged;
}

/// The workout minimised in this run of the app (H11's chevron-down): its
/// screen is closed, but the workout goes on. Its controller and its rest
/// timer are kept here, so reopening it from the workout-in-progress bar
/// on the tabs (`WorkoutInProgressBar`, UX round 2) finds it as it was
/// left: the rest still counting down, values set on rows not logged yet,
/// the focus. A workout with nothing logged yet is kept too. Its sets are
/// in the database either way, so a workout the app was closed on is
/// rebuilt from there instead (`resumeWorkout`).
///
/// One workout at a time: opening another ends the one kept. A kept
/// workout discarded elsewhere (it leaves [HistoryStore.inProgress]) is
/// ended too, so its rest doesn't go off for a workout that is gone.
///
/// The bar follows it through [changes]: a workout kept, opened again or
/// ended, the workout screen up or gone, and a discard from the bar whose
/// Undo is still up ([discarding]).
///
/// While it keeps a workout it forwards to the kept rest what the workout
/// screen forwards while it is up:
/// - the app's lifecycle (roadmap §3.13): a rest minimised and then left
///   with the phone locked still moves its alert to the heads-up channel
///   and posts the lock-screen countdown;
/// - the rest switches in [SettingsController] (§3.15): Settings is opened
///   from the tabs, so a minimised workout is the one whose rest is
///   running while they change. Rest timer off skips the rest under way;
///   the alert and lock-screen switches apply at once
///   ([RestTimerController.resync]).
///
/// It is also where the lock screen's rest buttons land (roadmap P7,
/// [RestAlerts.actions]): Complete set, +15 and Skip act on the workout in
/// memory, on screen ([attach]) or minimised, if the tap is for its rest
/// ([RestTimerController.generation]); a stale tap is dropped. A tap for an
/// open workout that isn't in memory (the app was closed since) is kept in
/// `rest.actionQueue`, where the background isolate also keeps taps the app
/// wasn't running to take; they are replayed when that workout's screen
/// opens. While a workout is in memory its rest's "Next: …" follows it
/// ([RestTimerController.updateNext]), so the lock screen names the set its
/// Complete set logs.
///
/// On iOS the workout in memory also has its lock-screen card, the Live
/// Activity ([WorkoutLiveActivity], roadmap P8): one per workout, up while
/// the workout is in memory, gone when it finishes, is discarded or ended.
/// Its buttons (iOS 17+: Complete set, −15, +15, Skip) land here too, through
/// the same checks as the notifications' ([_onCardTap]); the taps the app
/// wasn't there to take are kept by the platform, and moved to
/// `rest.actionQueue` for the replay at launch, when the buttons start
/// reaching the app, and whenever it comes back to the front
/// ([drainCardTaps]).
class LiveWorkout {
  /// [layouts] are the open workouts' saved tables, so [holds] also sees a
  /// workout the app was closed on. [settings] holds the rest switches the
  /// kept rest follows, and the store the lock screen's taps wait in.
  /// [alerts] brings those taps. [training] is the level whose fresh draft
  /// an untouched row shows (P5a), so a level changed mid-rest renames the
  /// set the lock screen's Complete set logs. [liveActivities] is the iOS
  /// card's service; null elsewhere (Android's lock screen is the rest
  /// timer's ongoing notification, for the whole workout).
  LiveWorkout(
    this._history, {
    SessionLayoutStore? layouts,
    SettingsController? settings,
    TrainingProfile? training,
    RestAlerts? alerts,
    LiveActivityService? liveActivities,
    String Function()? themeId,
  })  : _layouts = layouts,
        _settings = settings,
        _training = training,
        _alerts = alerts,
        _cards = liveActivities,
        _card = liveActivities == null ? null : WorkoutLiveActivity(liveActivities, settings: settings, themeId: themeId) {
    _history.addListener(_onHistory);
    // The unit is in the rest's "Next: …" too, and so are the level's
    // values for a row with nothing to go by.
    settings?.addListener(_followNext);
    training?.addListener(_followNext);
    _actions = alerts?.actions.listen(_onAction);
    if (liveActivities != null) {
      _stopCardTaps = liveActivities.handleTaps(_onCardTap);
      _cardTapsOnResume = AppLifecycleListener(onResume: () => unawaited(drainCardTaps()));
      // Kept since launch's drain, before the buttons reached the app.
      unawaited(drainCardTaps());
    }
  }

  final HistoryStore _history;
  final SessionLayoutStore? _layouts;
  final SettingsController? _settings;
  final TrainingProfile? _training;
  final RestAlerts? _alerts;

  /// The iOS lock-screen card's service (its buttons' taps), and the card of
  /// the workout in memory; null without one.
  final LiveActivityService? _cards;
  final WorkoutLiveActivity? _card;
  VoidCallback? _stopCardTaps;
  AppLifecycleListener? _cardTapsOnResume;
  ActiveSessionController? _kept;
  RestTimerController? _rest;
  AppLifecycleListener? _lifecycle;
  StreamSubscription<RestAction>? _actions;

  /// The workout screen's workout, while it is up ([attach]).
  _Held? _screen;

  /// Ticks whenever what the workout-in-progress bar shows may have
  /// changed: a workout kept ([keep]), opened again ([open]) or ended, the
  /// workout screen up ([attach]) or gone ([detach]), [discarding] changed.
  /// It may tick while a frame is being built (a screen opening), so a
  /// listener rebuilds after the frame.
  Listenable get changes => _changes;
  final _changes = ValueNotifier<int>(0);
  void _changed() => _changes.value++;

  /// The workout minimised and kept here, if any, and its rest.
  ActiveSessionController? get kept => _kept;
  RestTimerController? get keptRest => _rest;

  /// The workout on the workout screen, while it is up.
  String? get onScreenId => _screen?.controller.session.id;

  /// Open workouts discarded from the workout-in-progress bar whose Undo is
  /// still up: out of sight until the discard is made real (they are
  /// deleted then) or undone.
  Set<String> get discarding => Set.unmodifiable(_discarding);
  final _discarding = <String>{};

  /// Hides open workout [sessionId] from the bar while its discard can be
  /// undone ([on]), or shows it again.
  void setDiscarding(String sessionId, {required bool on}) {
    if (on ? _discarding.add(sessionId) : _discarding.remove(sessionId)) _changed();
  }

  bool _replaying = false;

  /// More taps were kept while a replay ran: it goes round again.
  bool _replayAgain = false;

  RestStore? get _rests => _settings?.rest;

  /// The workout the lock screen's taps act on: the one on screen, else
  /// the one minimised.
  _Held? get _held {
    final screen = _screen;
    if (screen != null) return screen;
    final kept = _kept;
    final rest = _rest;
    return kept == null || rest == null ? null : _Held(kept, rest);
  }

  /// The workout screen is up on [c], with [rest]: the lock screen's taps
  /// act on them, and the taps kept for this workout while the app was
  /// closed are replayed once the first frame is up. [notify] tells the
  /// lifter what was replayed, and [onLogged] that the lock screen logged
  /// sets (live, or a replay's). Completes when the replay is over: the
  /// screen leaves out the time away only then, so a set completed on the
  /// lock screen meanwhile counts as activity. [screen] is the screen
  /// attaching, so only it detaches ([detach]).
  Future<void> attach(
    ActiveSessionController c,
    RestTimerController rest, {
    void Function(String message)? notify,
    VoidCallback? onLogged,
    Object? screen,
  }) {
    _screen = _Held(c, rest, notify: notify, onLogged: onLogged, screen: screen);
    _refollow();
    _changed();
    final replayed = Completer<void>();
    WidgetsBinding.instance.addPostFrameCallback((_) => replayed.complete(replayKeptActions()));
    return replayed.future;
  }

  /// The workout screen on [c] closed (finished, discarded or minimised:
  /// [keep] has it then). With [screen], only if that screen is the one
  /// attached: a screen on its way out never detaches one opened since on
  /// the same workout.
  void detach(ActiveSessionController c, {Object? screen}) {
    final held = _screen;
    if (held == null || !identical(held.controller, c)) return;
    if (screen != null && held.screen != null && !identical(held.screen, screen)) return;
    _screen = null;
    _refollow();
    _changed();
  }

  /// The workout whose next set its rest follows ([_followNext]): the one
  /// in memory ([_held]), if any.
  ActiveSessionController? _followed;

  void _refollow() {
    final held = _held;
    _card?.follow(held?.controller, held?.rest);
    final c = held?.controller;
    if (identical(c, _followed)) return;
    _followed?.removeListener(_followNext);
    _followed = c?..addListener(_followNext);
    _followNext();
  }

  /// The workout in memory changed (another row focused, a set added, a
  /// value or the unit changed): its rest names the set that is next now,
  /// on the lock screen and in the alert, with Complete set only while that
  /// set can be logged as it shows ([ActiveSessionController.nextUpLoggable]).
  void _followNext() {
    // The card hears the workout itself; Settings and the level reach it
    // here.
    _card?.refresh();
    final held = _held;
    if (held == null) return;
    final c = held.controller;
    held.rest.updateNext(c.nextUpLabel(_settings?.workoutUnit ?? WeightUnit.kg), completable: c.nextUpLoggable);
  }

  /// The Rest timer switch when the kept rest last followed it: turned off,
  /// the rest under way is skipped.
  bool _timersBefore = true;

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

  /// The routine of the workout kept here, if it is one's: its next workout
  /// is the one under way, so the exercise page lists no "Next time" for it,
  /// also before [HistoryStore.inProgress] has read the workout back.
  String? get keptRoutineId => _kept?.session.routineId;

  /// Whether the workout screen is up ([attach]): a backup opened from
  /// another app waits until it closes, since a restore replaces workouts.
  bool get onScreen => _screen != null;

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
  /// cancelled. A workout still in the database can be resumed from the bar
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
    _refollow();
    _changed();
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
    _refollow();
    _lifecycle = AppLifecycleListener(onStateChange: rest.onLifecycle);
    final settings = _settings;
    if (settings != null) {
      _timersBefore = settings.restTimersEnabled;
      settings.addListener(_onSettings);
      _listening = true;
    }
    _onHistory();
    _changed();
  }

  /// Whether [_onSettings] is listening (from [keep] until the workout is
  /// opened again or ended).
  bool _listening = false;

  void _stopForwarding() {
    if (_listening) _settings?.removeListener(_onSettings);
    _listening = false;
    _lifecycle?.dispose();
    _lifecycle = null;
  }

  void _onSettings() {
    final settings = _settings;
    final rest = _rest;
    if (settings == null || rest == null) return;
    final timers = settings.restTimersEnabled;
    if (_timersBefore && !timers) rest.skip();
    _timersBefore = timers;
    rest.resync();
  }

  void _onHistory() {
    _card?.retain(_history.inProgress.map((s) => s.id));
    final c = _kept;
    if (c == null) return;
    final listed = _history.inProgress.any((s) => s.id == c.session.id);
    if (listed) {
      _listed = true;
    } else if (_listed) {
      // Discarded elsewhere (the bar, a restore).
      _end();
    }
  }

  void _end() {
    _stopForwarding();
    _rest?.dispose();
    final kept = _kept;
    _kept = null;
    _rest = null;
    _listed = false;
    _refollow();
    kept?.dispose();
    if (kept != null) _changed();
  }

  /// A lock-screen tap reached the app.
  void _onAction(RestAction action) {
    final held = _held;
    if (held != null && held.controller.session.id == action.sessionId) {
      unawaited(_apply(held, action, replayed: false));
      return;
    }
    // Its workout isn't in memory (the app was closed since it was left):
    // kept for when it opens from the bar. One no longer open is gone.
    if (_history.inProgress.any((s) => s.id == action.sessionId)) {
      unawaited(_rests?.queueAction(action).catchError((Object e) => debugPrint('Couldn\'t keep the tap: $e')));
    }
  }

  /// Replays the taps kept for the workout in memory (the background
  /// isolate's, when the app wasn't there to take them), in the order they
  /// were made; stale ones are dropped. On screen, says how many sets it
  /// logged.
  ///
  /// A tap on the iOS card from before the workout started can't be for it,
  /// and is dropped.
  Future<void> replayKeptActions() async {
    final held = _held;
    final rests = _rests;
    if (held == null || rests == null) return;
    if (_replaying) {
      _replayAgain = true;
      return;
    }
    _replaying = true;
    try {
      // A reopened workout's switched cards read their plans as it opens:
      // a kept Complete set logs what their rows show once those are in.
      await held.controller.plansSettled;
      var logged = 0;
      do {
        _replayAgain = false;
        final kept = await rests.takeQueuedActions(held.controller.session.id);
        for (final action in kept) {
          if (!identical(_held?.controller, held.controller)) break;
          if (action.id != null && action.at.isBefore(held.controller.startedAt)) continue;
          if (await _apply(held, action, replayed: true)) logged++;
        }
      } while (_replayAgain && identical(_held?.controller, held.controller));
      if (logged > 0) {
        held.notify?.call(tr('Logged {0} from the lock screen.', [plural(logged, 'set')]));
        held.onLogged?.call();
      }
    } catch (e) {
      debugPrint('Couldn\'t replay the lock-screen taps: $e');
    } finally {
      _replaying = false;
      _replayAgain = false;
    }
  }

  /// A tap on the iOS card's buttons while the app runs (iOS 17+), handed
  /// over by the platform, which waits for the answer before it lets iOS
  /// suspend the app again. Taken when it is for the workout in memory: it
  /// goes through the same checks as the notifications' buttons ([_apply]:
  /// its rest's generation; for Complete set, the set the card named), and
  /// the answer goes back once the card and the rest-over alert follow.
  /// Null for any other tap (no workout in memory, or another): the
  /// platform keeps it and follows it on the lock screen by itself, until
  /// [drainCardTaps] moves it here.
  Future<void>? _onCardTap(RestAction tap) {
    final held = _held;
    if (held == null || held.controller.session.id != tap.sessionId) return null;
    return () async {
      try {
        await _apply(held, tap, replayed: false);
      } catch (e) {
        debugPrint('Couldn\'t take the Live Activity\'s tap: $e');
      }
      // The card hears the change in a microtask; then both are on their
      // way to the phone.
      await Future<void>.microtask(() {});
      await Future.wait([?_alerts?.settled, ?_cards?.settled]);
    }();
  }

  /// Moves the taps the iOS card's buttons left with the platform (the app
  /// wasn't there to take them) to the replay's queue ([keepCardTaps]), and
  /// replays them now if their workout is in memory ([replayKeptActions]);
  /// one not in memory replays them when it opens. A tap for a workout no
  /// longer open is dropped. Run when the buttons start reaching the app,
  /// whenever it comes back to the front, and at launch by `main`
  /// ([keepCardTaps] there, before anything reads the queue).
  Future<void> drainCardTaps() async {
    final cards = _cards;
    final rests = _rests;
    if (cards == null || rests == null) return;
    bool inMemory(String id) => _held?.controller.session.id == id;
    final kept = await keepCardTaps(cards, rests,
        isOpen: (id) => inMemory(id) || _history.inProgress.any((s) => s.id == id), inMemory: inMemory);
    final held = _held;
    if (held == null || !kept.contains(held.controller.session.id)) return;
    // The platform followed them on the card by itself: the card goes back
    // to the workout, as the replay leaves it.
    cards.shownChanged();
    await replayKeptActions();
  }

  /// Acts on [action] for [held] if it is for its rest as it is now (the
  /// generation it was posted with). A +15 counts once per tap, however
  /// often it arrives ([RestTimerController.plus15FromLockScreen]). The iOS
  /// card's ±15 (a tap with an id) is worked out from when it was tapped, as
  /// the card moved its own countdown ([RestTimerController.adjustFromCard]),
  /// so a tap taken late ends the rest where the card did. Returns whether
  /// a set was logged.
  Future<bool> _apply(_Held held, RestAction action, {required bool replayed}) async {
    final rest = held.rest;
    if (action.generation != rest.generation) return false;
    switch (action.kind) {
      case RestActionKind.plus15:
        if (action.id != null) {
          rest.adjustFromCard(RestLimits.step, action.at);
        } else {
          rest.plus15FromLockScreen(action.at);
        }
        return false;
      case RestActionKind.minus15:
        // Only the card has it.
        if (action.id != null) rest.adjustFromCard(-RestLimits.step, action.at);
        return false;
      case RestActionKind.skip:
        rest.skip();
        return false;
      case RestActionKind.complete:
        return _complete(held, action, replayed: replayed);
    }
  }

  /// Complete set: logs the set the workout shows next, with the values it
  /// shows, and starts its rest, as the set dock's Log would; nothing when
  /// the workout is done ([ActiveSessionController.workoutComplete]). Once
  /// an exercise's rows are all logged with nothing left elsewhere (a
  /// freeform workout past its planned sets), that is a new set after the
  /// last, the one the dock's "Log set N" and the countdown's "Next: … Set
  /// N" name. A single-side set is both its sides: the lock
  /// screen has no rest between them to show the second on, so the tap
  /// logs the first, then the other, and the rest after both starts. A
  /// replayed tap logs the set when it was tapped.
  ///
  /// A live tap whose notification named another set than the one next now
  /// is dropped (it was posted before the workout changed, and reached the
  /// app late): it never logs a set the lifter didn't see. A replayed one
  /// isn't held to that: the workout was rebuilt from its sets since, so
  /// its values can read differently, and the lock screen said the set
  /// would be logged. The rebuild keeps what decides them: the lifter's
  /// Use or Undo (`PlanChoice`, with the
  /// tables), and the plans of the cards switched in, read before the
  /// replay ([ActiveSessionController.plansSettled]).
  ///
  /// The workout's last set logged this way with the app away leaves "All
  /// sets done" on the lock screen ([RestTimerController.showWorkoutDone]).
  Future<bool> _complete(_Held held, RestAction action, {required bool replayed}) async {
    final c = held.controller;
    final focus = c.focusedExercise;
    if (focus == null || c.workoutComplete) return false;
    final exercise = c.exerciseOf(focus);
    final unit = _settings?.workoutUnit ?? WeightUnit.kg;
    final shown = action.target.next;
    if (!replayed && shown != null && shown != c.nextUpLabel(unit)) return false;
    // A set the workout can't log as it shows (a hold planned by time, 0
    // reps): no button was offered for it, and an older one logs nothing.
    if (!c.nextUpLoggable) return false;
    final at = replayed ? action.at : null;
    // Read before the first side logs: the label said "both sides" for
    // exactly this.
    final other = c.wholeSetPartner(focus, exercise: exercise)?.row;
    final first = await _logOne(c, held.rest, focus, unit: unit, at: at);
    if (first == null) return false;
    if (other != null && !focus.isLogged(other)) {
      await _logOne(c, held.rest, focus, row: other, unit: unit, at: at);
    }
    if (c.workoutComplete) held.rest.showWorkoutDone();
    // A replay's are told once, when it is over.
    if (!replayed) held.onLogged?.call();
    // Minimised: History has the sets logged so far.
    if (!identical(_screen?.controller, c) && identical(_kept, c)) {
      try {
        await c.idle;
        await _history.applyFinished(c.session.id);
      } catch (e) {
        debugPrint('Couldn\'t read back the workout: $e');
      }
    }
    return true;
  }

  /// One row through [logWithRest], once it is written; null when nothing
  /// was logged or the write failed. A record it broke is kept on [c] for
  /// the workout screen to celebrate when the lifter is back (F264), not
  /// now: with the phone locked the haptic and the announcement go nowhere.
  Future<SetEntry?> _logOne(
    ActiveSessionController c,
    RestTimerController rest,
    SessionExercise item, {
    SetRowKey? row,
    required WeightUnit unit,
    DateTime? at,
  }) async {
    final outcome = logWithRest(c, rest, item, row: row, unit: unit, at: at);
    final entry = outcome?.entry;
    if (outcome == null || entry == null) return null;
    final error = await outcome.saved;
    if (error != null) {
      debugPrint('Couldn\'t log the set from the lock screen: $error');
      return null;
    }
    if (outcome.records.isNotEmpty) c.noteLockScreenRecord(entry.id);
    return entry;
  }

  void dispose() {
    _history.removeListener(_onHistory);
    _settings?.removeListener(_followNext);
    _training?.removeListener(_followNext);
    unawaited(_actions?.cancel());
    _stopCardTaps?.call();
    _cardTapsOnResume?.dispose();
    _screen = null;
    _end();
    _card?.dispose();
    _changes.dispose();
  }
}
