import 'dart:async';
import 'dart:math' as math;

import 'package:clock/clock.dart';
import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart' show DateFormat;
import 'package:provider/provider.dart';

import '../config/rest_limits.dart';
import '../db/repositories/session_repository.dart';
import '../models/exercise.dart';
import '../models/feature.dart';
import '../services/health_exporter.dart';
import '../services/rest_permission_flow.dart';
import '../services/screen_awake.dart';
import '../services/stats_service.dart';
import '../state/active_session_controller.dart';
import '../state/hold_timer.dart';
import '../state/history_store.dart';
import '../state/library_store.dart';
import '../state/live_workout.dart';
import '../state/log_with_rest.dart' show restAfterComplete;
import '../state/workout_live_activity.dart' show ongoingWorkoutFor;
import '../state/rest_timer_controller.dart';
import '../state/settings_controller.dart';
import '../state/tips.dart';
import '../state/training_profile.dart';
import '../theme/app_palette.dart';
import '../theme/app_theme.dart';
import '../theme/layout.dart';
import '../utils/units.dart';
import '../widgets/adaptive.dart' show AdaptiveTextButton, AppIcons;
import '../widgets/buttons.dart';
import '../widgets/common.dart';
import '../widgets/custom_exercise_actions.dart' show ExerciseHolder;
import '../widgets/exercise_reorder.dart';
import '../widgets/feature_gate.dart';
import '../widgets/glass.dart';
import '../widgets/rest_alert_cards.dart';
import '../widgets/rest_timer_bar.dart';
import '../widgets/session/duration_sheet.dart';
import '../widgets/session/exercise_card.dart';
import '../widgets/session/focus_strip.dart';
import '../widgets/session/workout_menu.dart';
import '../widgets/session/workout_overview.dart';
import '../widgets/session/past_workout_finish_sheet.dart';
import '../widgets/session/pr_toast.dart';
import '../widgets/session/session_actions.dart';
import '../widgets/session/set_dock.dart';
import '../widgets/session/set_keypad.dart';
import '../widgets/tip_card.dart';
import '../widgets/session/workout_settings_sheet.dart';
import '../widgets/volume_context.dart';
import '../widgets/workout_bar.dart' show DiscardWorkoutSheet, discardOpenWorkout;
import '../widgets/workout_notes.dart';
import 'exercise_library_screen.dart';
import 'workout_summary_screen.dart';
import '../l10n/l10n.dart';

/// Screen 7: log sets against a routine (or freeform) with a rest timer.
///
/// Hevy's layout (§7.6): each exercise is a set table pre-allocated to its
/// plan, where ✓ on any row logs it in one tap; the set dock at the bottom
/// edits and logs the current row (adjusting reps or weight is +1–2 taps)
/// and never moves; the rest panel sits above the dock only while resting.
///
/// The header's duration is the honest one (`SessionClock`): tapping it
/// opens the Duration sheet with Pause (Hevy's pattern, H12). While paused
/// a banner sits above the dock, so no row moves when it comes or goes.
///
/// The header's chevron (and the system Back) minimises the workout to the
/// tabs while it goes on (H11), with nothing logged yet too (owner
/// feedback, UX round 2): it is kept in [LiveWorkout], rest and all, and
/// the workout-in-progress bar above the tab bar opens it again. Discard
/// sits at the bottom of the list, away from the thumb's path while
/// logging.
///
/// While it is mounted the screen stays on, unless Settings' "Keep screen
/// awake" is off (H22).
class ActiveSessionScreen extends StatefulWidget {
  const ActiveSessionScreen({super.key, required this.controller});
  final ActiveSessionController controller;

  /// The rest-alert card's empty place after the first set, until the list
  /// scrolls it out of view (for tests).
  static const heldAlertsKey = ValueKey('held-rest-alerts');

  /// The header's "+" (Add exercise), where the header has room: the
  /// workout's one way to add then (for tests).
  static const addHeaderKey = ValueKey('workout-add-header');

  /// "Add exercise" at the end of the list, beside the header's "+" (for
  /// tests).
  static const addEndKey = ValueKey('workout-add-end');

  /// The header's button between the focus view and the list.
  static const viewToggleKey = ValueKey('workout-view-toggle');

  /// "Add exercise" above a freeform workout's first card, only where the
  /// header has no room for its "+" (for tests).
  static const addTopKey = ValueKey('workout-add-top');

  /// "Add workout note", or the note, at the bottom of the list (for
  /// tests).
  static const notesKey = ValueKey('workout-notes');

  /// How long after the last log the dock's "Finish workout", which takes
  /// Log's place, ignores a tap.
  static const dockFinishGuard = Duration(seconds: 1);

  @override
  State<ActiveSessionScreen> createState() => _ActiveSessionScreenState();
}

/// One lifecycle observer for the workout (roadmap §3.13): leaving the app
/// marks the workout active ([ActiveSessionController.touch]); coming back
/// leaves out any long time away. The rest timer hears the same events
/// ([RestTimerController.onLifecycle]): its alert moves between the in-app
/// and heads-up channels, and a rest that ran out while away is caught up.
class _ActiveSessionScreenState extends State<ActiveSessionScreen> with WidgetsBindingObserver {
  late final SettingsController _settings = context.read<SettingsController>();
  late final TrainingProfile _training = context.read<TrainingProfile>();

  /// Where a minimised workout is kept; null only in tests without the app.
  late final LiveWorkout? _live = context.read<LiveWorkout?>();

  /// The workout's rest: the one kept with it when it was minimised, else
  /// a new one.
  late final RestTimerController _rest;

  /// The screen is closing on a workout that goes on (minimised).
  bool _minimised = false;

  /// [LiveWorkout] keeps the controller and the rest now; the screen
  /// doesn't dispose them.
  bool _kept = false;

  /// The PR toast (H6), removed with the screen, under the header.
  late final _toaster = PrToaster(below: _headerBottom);
  final _headerKey = GlobalKey();

  /// The header's bottom edge, globally.
  double? _headerBottom() {
    final box = _headerKey.currentContext?.findRenderObject();
    return box is RenderBox && box.hasSize ? box.localToGlobal(Offset(0, box.size.height)).dy : null;
  }

  /// Keeps the screen on while this screen is mounted (H22); null only in
  /// tests without the app.
  late final KeepScreenAwake? _awake = context.read<KeepScreenAwake?>();

  final _scroll = ScrollController();

  /// The app was left (paused or hidden) since it was last in front.
  bool _away = false;

  /// The exercise the dock showed last, to bring a newly focused card into
  /// view.
  SessionExercise? _shownFocus;

  /// Its current row the dock showed last, to keep the next one in view as
  /// the exercise goes on ([_followRow]); null for none.
  SetRowKey? _shownRow;

  /// [_followRow] waits for the frame (or for the keypad to go) on this
  /// exercise; null when nothing is waiting.
  SessionExercise? _followFor;

  /// Taps on the list are held for a moment after it jumps under the finger
  /// (reduced motion): a quick second tap on a ✓ would land on the row
  /// moved there and log it, and a double tap never logs twice (logging.md
  /// B4). An animated scroll holds them itself while it runs.
  final _tapsHeld = ValueNotifier(false);
  Timer? _tapsTimer;

  /// The list is moving by [_scrollTo]'s animation (the newest is
  /// [_scrollRun]), not the lifter's finger.
  bool _scrolling = false;
  int _scrollRun = 0;

  /// Saving or discarding is under way; Finish shows a spinner meanwhile.
  bool _closing = false;

  /// What the rest last followed: the workout's Pause, and the Settings
  /// switch for timers (turned off mid-rest, the rest is skipped).
  bool _pausedBefore = false;
  bool _timersBefore = true;

  /// The focus view shows the workout's overview (every exercise as a
  /// row) rather than one exercise's screen. A workout opens on its
  /// exercise, one with nothing in it on the overview.
  late final _overview = ValueNotifier<bool>(_c.exercises.isEmpty);

  /// One exercise at a time with an overview, rather than every card.
  bool get _focusView => _settings.workoutView == WorkoutView.focus;

  ActiveSessionController get _c => widget.controller;

  @override
  void initState() {
    super.initState();
    final library = context.read<LibraryStore>();
    // A workout opened again takes back the rest it was minimised with;
    // any other workout kept is ended.
    final kept = _live?.open(_c);
    final rests = _settings.rest;
    _rest =
        kept ??
        (RestTimerController(
            sessionId: _c.session.id,
            // The header's ⏱ with no exercise to go by.
            defaultSeconds: context.read<TrainingProfile>().restFor(null),
            alerts: context.read<RestAlerts>(),
            // Read at each sync, so the switches apply at once.
            alertsEnabled: () => _settings.restAlerts,
            lockScreenEnabled: () => _settings.restLockScreen,
            vibrateEnabled: () => _settings.restVibrate,
            store: rests,
            onLateAlert: context.read<RestPermissionFlow?>()?.noteLateAlert,
            onBlockedAlert: context.read<RestPermissionFlow?>()?.noteBlockedAlert,
            // The next rest, for a Complete set the app isn't there for.
            afterComplete: () => restAfterComplete(_c),
            // Android's lock screen between rests, as the iOS card shows it.
            workout: () => ongoingWorkoutFor(_c, unit: _settings.unit),
          )
          // A rest the app was closed on, if it was this workout's.
          ..restore(rests.loadSnapshot()));
    // Settings may have moved it while the workout was minimised.
    _rest.defaultSeconds = context.read<TrainingProfile>().restFor(null);
    // Paused workouts keep their rest paused too.
    _pausedBefore = _c.isPaused;
    if (_pausedBefore) _rest.pause();
    _timersBefore = _settings.restTimersEnabled;
    _settings.addListener(_onSettingsChanged);
    // And while it is up: Rest timer opens over the workout too.
    _training.addListener(_onTrainingChanged);
    _holdScreenAwake();
    _c
      ..resolveExercise = library.find
      ..addListener(_onSessionChanged);
    // A hold reaching its target (logging.md §14.2): a heavy haptic, and a
    // screen reader is told; the hold carries on until Done.
    _c.holds.onTargetReached = _onHoldTarget;
    _shownFocus = _c.focusedExercise;
    _shownRow = _shownFocus == null ? null : _c.currentRowOf(_shownFocus!);
    WidgetsBinding.instance.addObserver(this);
    // The lock screen's rest buttons act on this workout now, and the taps
    // kept while the app was closed are replayed after the first frame.
    final replayed = _live?.attach(
      _c,
      _rest,
      screen: this,
      onLogged: _celebrateLockScreen,
      notify: (message) {
        if (mounted) showSnack(context, message);
      },
    );
    // A workout reopened from the bar: the time since it was left isn't
    // workout time. Once the replay is over, so a set completed on the lock
    // screen meanwhile counts as activity.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(
        (replayed ?? Future<void>.value()).whenComplete(() {
          if (!mounted) return;
          _excludeTimeAway();
          // Records the lock screen logged while it was minimised (F264).
          _celebrateLockScreen();
        }),
      );
    });
    // A workout opened again, from the bar or rebuilt after the app was
    // closed, opens where the lifter was: the focused exercise's current
    // row in view, at once, not the top of the list. A first card with
    // nothing logged stays under the rest-alert card and the tip (§3.12).
    if (kept != null || _c.hasEntries) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final f = _c.focusedExercise;
        if (!mounted || f == null || (identical(f, _c.exercises.firstOrNull) && !_c.hasEntries)) return;
        _revealMember(f, animate: false);
      });
    }
  }

  /// A record logged with the lock screen's Complete set (F264), celebrated
  /// once the lifter is back on the workout, not while away, when the
  /// haptic and the announcement go nowhere: the newest still standing,
  /// once, as a ✓ is. The snackbar of a replay stays as it is.
  void _celebrateLockScreen() {
    if (!mounted || _away) return;
    final best = _c.takeLockScreenRecord();
    if (best == null) return;
    final (:exercise, :entry) = best;
    celebrateRecords(
      context,
      exercise,
      entry,
      _c.recordsOf(exercise, entry.id),
      check: _c.recordCheck(exercise, entry.id),
      controller: _c,
      toaster: _toaster,
    );
  }

  void _onHoldTarget(HoldRun<SessionExercise, SetRowKey> run) {
    HapticFeedback.heavyImpact();
    final view = View.maybeOf(context);
    if (view != null) {
      SemanticsService.sendAnnouncement(
        view,
        tr('{0}: target time reached', [run.card.exercise.displayName]),
        Directionality.of(context),
      );
    }
  }

  @override
  void dispose() {
    if (_c.holds.onTargetReached == _onHoldTarget) _c.holds.onTargetReached = null;
    WidgetsBinding.instance.removeObserver(this);
    _live?.detach(_c, screen: this);
    _settings.removeListener(_onSettingsChanged);
    _training.removeListener(_onTrainingChanged);
    _c.removeListener(_onSessionChanged);
    _awake?.release(this);
    _toaster.dispose();
    _tapsTimer?.cancel();
    _tapsHeld.dispose();
    _overview.dispose();
    _scroll.dispose();
    if (!_kept) {
      _rest.dispose();
      _c.dispose();
    }
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Idempotent on its side: hidden then paused is one leave.
    _rest.onLifecycle(state);
    switch (state) {
      // Handled alike: leaving passes through hidden to paused, so the
      // first of them is when the lifter left. Coming back passes through
      // hidden again, which must not count as activity.
      case AppLifecycleState.paused || AppLifecycleState.hidden:
        if (_away) return;
        _away = true;
        _c.touch();
      case AppLifecycleState.resumed:
        // Only after the app was really left: a pulled-down shade is
        // `inactive`, not time away.
        if (!_away) return;
        _away = false;
        _excludeTimeAway();
        _celebrateLockScreen();
      case AppLifecycleState.inactive || AppLifecycleState.detached:
        break;
    }
  }

  /// A tablet turned, a split screen or a fold: the window's width changed,
  /// the cards go from one column to two or back, and the offset as it was
  /// would land far from the lifter's exercise. The card at the top of the
  /// view stays where it was. Not for the keyboard or insets (the width is
  /// the same), so the workout note stays by its keyboard.
  @override
  void didChangeMetrics() {
    final view = View.maybeOf(context);
    if (view == null || !_scroll.hasClients) return;
    // MediaQuery still has the old size: it follows on the next build.
    if ((view.physicalSize.width / view.devicePixelRatio - MediaQuery.sizeOf(context).width).abs() < 1) return;
    final position = _scroll.position;
    if (position.pixels <= position.minScrollExtent) return;
    // A drag under way shows the reorder lines over the cards: they keep it.
    final first = _c.exercises.firstOrNull;
    final host = first == null ? null : GlobalObjectKey(first).currentContext;
    if (host?.findAncestorStateOfType<ExerciseReorderHostState>()?.reordering ?? false) return;
    // Taken now, from the layout still in place.
    (SessionExercise, double)? anchor;
    for (final e in _c.exercises) {
      final box = _cardBox(e);
      final top = box == null ? null : _offsetOf(box);
      if (box == null || top == null) continue;
      if (top + box.size.height > position.pixels) {
        anchor = (e, top - position.pixels);
        break;
      }
    }
    if (anchor == null) return;
    final (card, gap) = anchor;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scroll.hasClients) return;
      final box = _cardBox(card);
      final top = box == null ? null : _offsetOf(box);
      if (top == null) {
        final f = _c.focusedExercise;
        if (f != null) _revealMember(f, animate: false);
        return;
      }
      final p = _scroll.position;
      p.jumpTo((top - gap).clamp(p.minScrollExtent, p.maxScrollExtent));
    });
  }

  /// [e]'s card's render box, if laid out.
  RenderBox? _cardBox(SessionExercise e) {
    final box = GlobalObjectKey(e).currentContext?.findRenderObject();
    return box is RenderBox && box.attached && box.hasSize ? box : null;
  }

  /// The list offset that puts [box]'s top at the top of the view.
  double? _offsetOf(RenderBox box) => RenderAbstractViewport.maybeOf(box)?.getOffsetToReveal(box, 0).offset;

  /// Leaves out the time the phone was put away, if it was long, with a
  /// passive note (no undo: the time wasn't spent working out).
  void _excludeTimeAway() {
    if (_closing) return;
    final gap = _c.excludeTimeAway();
    if (gap == null || !mounted) return;
    showSnack(context, tr('Paused while you were away · {0}', [formatWorkoutLength(gap.inSeconds)]));
  }

  /// Settings changed: the rest follows the alert and lock-screen switches
  /// at once, and turning timers off ends the rest under way.
  void _onSettingsChanged() {
    final timers = _settings.restTimersEnabled;
    if (_timersBefore && !timers) _rest.skip();
    _timersBefore = timers;
    _rest.resync();
    _holdScreenAwake();
  }

  /// The header's ⏱ with no exercise to go by follows the default rest.
  void _onTrainingChanged() => _rest.defaultSeconds = _training.restFor(null);

  /// The screen stays on while this screen is up, if the lifter wants it
  /// (H22). Released when it goes, minimised or closed.
  void _holdScreenAwake() {
    final awake = _awake;
    if (awake == null) return;
    _settings.keepScreenAwake ? awake.hold(this) : awake.release(this);
  }

  /// Pausing the workout pauses its rest; resuming (or logging, which
  /// resumes) carries it on. When the focus moves to another exercise (its
  /// sets are done), its card scrolls into view if it isn't already; when
  /// it moves on to the same exercise's next row, that row is kept above
  /// the dock ([_followRow]).
  void _onSessionChanged() {
    final paused = _c.isPaused;
    if (paused != _pausedBefore) {
      _pausedBefore = paused;
      paused ? _rest.pause() : _rest.resume();
    }
    final focus = _c.focusedExercise;
    final row = focus == null ? null : _c.currentRowOf(focus);
    if (identical(focus, _shownFocus)) {
      if (focus != null && row != _shownRow) {
        _shownRow = row;
        _scheduleFollow(focus);
      }
      return;
    }
    final before = _shownFocus;
    _shownFocus = focus;
    _shownRow = row;
    _followFor = null;
    if (focus == null) return;
    // Smart superset scrolling (hevy-reference §2.8): on to the next
    // member of the round, or back to the first.
    final group = focus.supersetGroup;
    if (group != null && before != null && before.supersetGroup == group && _c.exercises.contains(before)) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _revealMember(focus);
      });
      return;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final card = GlobalObjectKey(focus).currentContext;
      final box = card?.findRenderObject();
      if (card == null || box is! RenderBox || !box.attached) return;
      final viewport = RenderAbstractViewport.maybeOf(box);
      if (viewport == null || !_scroll.hasClients) return;
      final position = _scroll.position;
      final top = viewport.getOffsetToReveal(box, 0).offset;
      // Already showing its top: leave the list where it is.
      if (top >= position.pixels && top <= position.pixels + position.viewportDimension * 0.6) {
        return;
      }
      _scrollTo(position, top.clamp(position.minScrollExtent, position.maxScrollExtent));
    });
  }

  /// [_followRow] on [e] after this frame, once the row is laid out.
  void _scheduleFollow(SessionExercise e) {
    final waiting = _followFor != null;
    _followFor = e;
    if (!waiting) WidgetsBinding.instance.addPostFrameCallback(_follow);
  }

  void _follow(Duration _) {
    final e = _followFor;
    if (!mounted || e == null) return;
    // The keypad sits over the dock and the list's end, so what is in view
    // is known once it has gone: the row is followed then.
    if (SetKeypad.isOpen) {
      WidgetsBinding.instance.addPostFrameCallback(_follow);
      return;
    }
    _followFor = null;
    if (identical(_c.focusedExercise, e)) _followRow(e);
  }

  /// Keeps [e]'s current row in view as it moves on within the exercise (a
  /// single-side one has two lines a set): when the row has gone under the
  /// dock, the list scrolls up just enough, or to the set's top when it is
  /// taller than the room above the dock (large text). Nothing while the
  /// lifter is scrolling, nor for a row above the view: Undo and a row
  /// tapped put it there on purpose.
  void _followRow(SessionExercise e) {
    final card = GlobalObjectKey(e).currentContext;
    if (card == null || !card.mounted || !_scroll.hasClients) return;
    final position = _scroll.position;
    if (position.isScrollingNotifier.value && !_scrolling) return;
    final row = _rowBox(card, e);
    final top = row == null ? null : _offsetOf(row);
    if (row == null || top == null) return;
    // The dock floats over the list's end: the list's own bottom padding.
    final visible = position.viewportDimension - MediaQuery.paddingOf(card).bottom;
    final bottom = top + row.size.height;
    if (bottom <= position.pixels + visible) return;
    final target = row.size.height + AppSpacing.md > visible ? top - AppSpacing.sm : bottom + AppSpacing.md - visible;
    _scrollTo(position, target.clamp(position.minScrollExtent, position.maxScrollExtent));
  }

  /// Scrolls the list to [target]: at once with reduced motion or without
  /// [animate], the list's taps held a moment after a jump while logging.
  void _scrollTo(ScrollPosition position, double target, {bool animate = true}) {
    if ((target - position.pixels).abs() < 1) return;
    if (animate && !MediaQuery.disableAnimationsOf(context)) {
      _scrolling = true;
      final run = ++_scrollRun;
      // Ends early when a drag takes over: the lifter's scrolling again.
      position
          .animateTo(target, duration: const Duration(milliseconds: 300), curve: Curves.easeOutCubic)
          .whenComplete(() => _scrolling = _scrolling && run != _scrollRun);
      return;
    }
    position.jumpTo(target);
    if (!animate) return;
    _tapsHeld.value = true;
    _tapsTimer?.cancel();
    _tapsTimer = Timer(const Duration(milliseconds: 300), () => _tapsHeld.value = false);
  }

  /// Brings superset member [e]'s card into view once the round moves to
  /// it (logging.md §15.4, hevy-reference §2.8): its top a tenth of the way
  /// down the list, its current row above the dock. Nothing moves when its
  /// current row is in view already (the card wholly, if the row isn't
  /// built), so a row tapped on another member never jumps away. No
  /// animation with reduced motion, nor without [animate] (a workout
  /// opened again).
  void _revealMember(SessionExercise e, {bool animate = true}) {
    final card = GlobalObjectKey(e).currentContext;
    final box = card?.findRenderObject();
    if (card == null || box is! RenderBox || !box.attached || !_scroll.hasClients) return;
    final viewport = RenderAbstractViewport.maybeOf(box);
    if (viewport == null) return;
    final position = _scroll.position;
    // The dock floats over the list's end: the list's own bottom padding.
    final visible = position.viewportDimension - MediaQuery.paddingOf(card).bottom;
    bool inView(double top, double height) => top >= position.pixels && top + height <= position.pixels + visible;
    final top = viewport.getOffsetToReveal(box, 0).offset;
    final row = _rowBox(card, e);
    final rowTop = row == null ? null : viewport.getOffsetToReveal(row, 0).offset;
    if (row == null ? inView(top, box.size.height) : inView(rowTop!, row.size.height)) return;
    var target = top - 0.1 * visible;
    // A long card: its current row in view, above the dock.
    if (row != null) {
      final rowBottom = rowTop! + row.size.height;
      if (rowBottom > target + visible) target = rowBottom + AppSpacing.md - visible;
    }
    _scrollTo(position, target.clamp(position.minScrollExtent, position.maxScrollExtent), animate: animate);
  }

  /// The render box of [e]'s current row in its [card], if built.
  RenderBox? _rowBox(BuildContext card, SessionExercise e) {
    final key = ObjectKey(e.rowToken(_c.currentRowOf(e).setNumber));
    RenderBox? found;
    void visit(Element el) {
      if (found != null) return;
      if (el.widget.key == key) {
        final r = el.findRenderObject();
        if (r is RenderBox && r.attached) found = r;
        return;
      }
      el.visitChildren(visit);
    }

    (card as Element).visitChildren(visit);
    return found;
  }

  /// Picks exercises to add: at the end, or after [after] ("Add exercise
  /// below" in a card's menu), in the order picked. From the top of the
  /// list ([reveal]) the first of them scrolls into view.
  Future<void> _addExercise({SessionExercise? after, bool reveal = false, bool open = false}) async {
    // `/library` in pick mode, as the workout's: its details sheets offer
    // no Merge or Delete for exercises this workout may hold.
    // Those in the workout say "Added", and can be added again: the same
    // exercise twice (P7) is a card of its own.
    final picked = await pickExercises(
      context,
      added: _c.exercises.map((e) => e.exercise.id).toSet(),
      holder: ExerciseHolder.workout,
    );
    var at = after;
    SessionExercise? first;
    for (final e in picked ?? const <Exercise>[]) {
      final added = _c.addExercise(e, after: at);
      first ??= added;
      if (at != null) at = added;
    }
    // From the overview or the ⋯ menu, in the focus view: straight on to
    // the first one added, ready to log.
    if (open && first != null && _focusView) {
      _c.focusRow(first, _c.currentRowOf(first));
      _overview.value = false;
      return;
    }
    if (reveal && first != null) {
      await WidgetsBinding.instance.endOfFrame;
      if (mounted) _revealCard(first);
    }
  }

  /// Scrolls [e]'s card into view, its top near the top of the list.
  void _revealCard(SessionExercise e) {
    final card = GlobalObjectKey(e).currentContext;
    if (card == null || !card.mounted) return;
    Scrollable.ensureVisible(
      card,
      alignment: 0.05,
      duration: MediaQuery.disableAnimationsOf(context) ? Duration.zero : const Duration(milliseconds: 300),
      curve: Curves.easeOutCubic,
    );
  }

  /// The header's ⏱ (H7): the rest the focused exercise's next set would
  /// start (`previewRest`, the value its chip shows). With timers off it is
  /// always the fallback rest ([RestLimits.fallback]); with nothing in
  /// focus, the lifter's rest.
  void _startRest() {
    if (_rest.isRunning) {
      unawaited(changeThisRest(context, _rest));
      return;
    }
    final timersOn = _settings.restTimersEnabled;
    final focus = _c.focusedExercise;
    if (focus == null) {
      startRestByHand(_rest, seconds: timersOn ? null : RestLimits.fallback);
      return;
    }
    startRestByHand(
      _rest,
      decision: timersOn ? _c.previewRest(focus) : null,
      seconds: timersOn ? focus.restSeconds : RestLimits.fallback,
      exercise: focus.exercise.displayName,
      next: _c.nextUpLabel(_settings.unit),
      completable: _c.nextUpLoggable,
      subject: focus,
    );
  }

  /// The header's ⋯: rest, add, the note, the view, settings and Discard,
  /// everything the workout does besides logging (workout-ui).
  Future<void> _openMenu() async {
    final view = _settings.workoutView;
    final action = await showWorkoutMenu(
      context,
      resting: _rest.isRunning,
      hasNote: (_c.notes ?? '').trim().isNotEmpty,
      listView: view == WorkoutView.list,
      canSwitchView: _c.exercises.length > 1,
    );
    if (action == null || !mounted) return;
    switch (action) {
      case WorkoutMenuAction.rest:
        _startRest();
      case WorkoutMenuAction.addExercise:
        await _addExercise(reveal: true, open: true);
      case WorkoutMenuAction.note:
        await showWorkoutNotesSheet(context, initial: _c.notes, save: _c.setNotes);
      case WorkoutMenuAction.view:
        await _settings.setWorkoutView(view == WorkoutView.list ? WorkoutView.focus : WorkoutView.list);
      case WorkoutMenuAction.settings:
        await showWorkoutSettings(context, _c);
      case WorkoutMenuAction.discard:
        await _discard();
    }
  }

  /// Back on the exercise screen goes to the overview; anywhere else it
  /// minimises the workout.
  void _back() {
    if (_closing) return;
    if (_focusView && !_overview.value && _c.exercises.isNotEmpty) {
      _overview.value = true;
      return;
    }
    _minimise();
  }

  /// With nothing logged there is nothing to save: the workout is
  /// discarded without a question (roadmap P3 item 8), unless sets were
  /// filled in without their ✓ (the keypad's Next walks the table without
  /// logging): then it asks to mark them done, and goes on as for logged
  /// sets (F196, over decisions.md's "Nothing is lost but a start time").
  /// Cancel keeps the rows as typed. Otherwise the
  /// dialog says how many planned sets weren't logged; unlogged sets are
  /// never filled in for the lifter. The dock's "Finish workout"
  /// ([fromDock]) shows only once every planned set is in, so it asks
  /// nothing: the summary comes next with the totals, which the question
  /// only said again. It takes Log's place, so a tap within
  /// [ActiveSessionScreen.dockFinishGuard] of the last log (a double tap on
  /// the last set's Log) is ignored; with a screen reader it still asks,
  /// since nothing reads out the label Log changed to.
  Future<void> _finish({bool fromDock = false}) async {
    if (_closing) return;
    // What the keypad holds typed is the row's, and counted: it is saved (a
    // logged set's correction is written) and the keypad gone before
    // anything is asked. A value out of range stays up with its message.
    if (SetKeypad.isOpen && (!await SetKeypad.hide() || !mounted)) return;
    if (!_c.hasEntries) {
      final drafts = _c.draftSetCount;
      if (drafts == 0) {
        await _close(save: false);
        return;
      }
      final ok = await confirmDialog(
        context,
        title: tr('No sets marked done'),
        message: tr('A set is saved once you tap its ✓. Mark the {0} you filled in as done?', [plural(drafts, 'set')]),
        confirmLabel: tr('Mark done'),
        destructive: false,
      );
      if (!ok || !mounted) return;
      if (await _c.logDrafts() == 0 || !mounted) return;
    }
    final unit = context.read<SettingsController>().unit;
    final missed = _c.plannedSetsNotLogged;
    final totals = tr('{0}, {1} {2} lifted in total.', [
      plural(_c.totalSets, 'set'),
      formatCompact(unit.fromKg(_c.totalVolume)),
      unit.label,
    ]);
    final message = missed == 0 ? totals : tr('{0} not logged.\n{1}', [plural(missed, 'planned set'), totals]);
    // A past workout (H19) was typed in after the fact: it asks how long
    // it took, offering what its sets and rests suggest, and when it
    // started, offering when logging began (F59).
    if (_c.loggedFor != null) {
      final picked = await showPastWorkoutFinishSheet(
        context,
        message: message,
        estimate: _c.estimatedLength,
        start: TimeOfDay.fromDateTime(_c.startedAt),
        max: ActiveSessionController.maxLength,
      );
      if (picked == null || !mounted) return;
      final (:start, :length) = picked;
      await _close(save: true, length: length, startTime: (hour: start.hour, minute: start.minute));
      return;
    }
    // Read at the tap: a last set whose write failed takes it back.
    if (fromDock && _c.workoutComplete && !MediaQuery.accessibleNavigationOf(context)) {
      final last = _c.lastLogged?.entry.loggedAt;
      if (last != null && clock.now().difference(last) < ActiveSessionScreen.dockFinishGuard) return;
      HapticFeedback.mediumImpact();
      await _close(save: true);
      return;
    }
    final ok = await confirmDialog(
      context,
      title: tr('Finish workout?'),
      message: message,
      confirmLabel: tr('Finish'),
      destructive: false,
    );
    if (!ok) return;
    await _close(save: true);
  }

  /// The list's Discard workout (H11). With nothing logged there is
  /// nothing to lose, so no question. Otherwise it asks as the bar's
  /// Discard does ([DiscardWorkoutSheet]), and is as safe: back to the
  /// tabs, the workout leaves at once with Undo and is deleted once that
  /// runs out ([discardOpenWorkout]; it was deleted at once, with no way
  /// back, over decisions.md's "kept as questions").
  Future<void> _discard() async {
    if (_closing) return;
    if (!_c.hasEntries) {
      await _close(save: false);
      return;
    }
    final title = workoutTitle(_c);
    final ok = await showGlassSheet<bool>(
      context,
      builder: (_) =>
          DiscardWorkoutSheet(title: title, sets: StatsService.loggedCount(_c.exercises.expand((e) => e.sets))),
    );
    if (ok != true || !mounted || _closing || _minimised) return;
    final live = _live;
    // Without a keeper (a test without the app) it goes at once.
    if (live == null) {
      await _close(save: false);
      return;
    }
    final history = context.read<HistoryStore>();
    final repo = context.read<SessionRepository>();
    final alerts = context.read<RestAlerts>();
    final messenger = ScaffoldMessenger.of(context);
    final id = _c.session.id;
    _closing = true;
    _minimised = true;
    // Out of the bar's sight before it is kept, so the bar never shows it
    // (or its first-time line) as this screen goes.
    live.setDiscarding(id, on: true);
    live.keep(_c, _rest);
    _kept = true;
    Navigator.of(context).popUntil((r) => r.isFirst);
    discardOpenWorkout(
      live: live,
      history: history,
      repo: repo,
      settings: _settings,
      alerts: alerts,
      messenger: messenger,
      id: id,
      title: title,
    );
  }

  /// The header's chevron and the system Back (H11): back to the tabs
  /// while the workout goes on. The workout-in-progress bar on every tab
  /// opens it again, as it was left. A workout with nothing logged yet is
  /// kept as well (owner feedback, UX round 2, over roadmap P3 item 8's
  /// silent discard): minimising never ends a workout; Discard and Finish
  /// do.
  Future<void> _minimise() async {
    if (_closing || _minimised) return;
    final history = context.read<HistoryStore>();
    final c = _c;
    final sessionId = c.session.id;
    // Leaving the screen is activity: the time minimised counts as away
    // only past the usual 30 minutes.
    c.touch();
    _minimised = true;
    // Kept before the screen goes (the bar shows it once the screen is
    // gone). Without a keeper (a test without the app) it is rebuilt from
    // the database, as after a restart.
    final live = _live;
    if (live != null) {
      live.keep(c, _rest);
      _kept = true;
    }
    ScaffoldMessenger.of(context).hideCurrentSnackBar();
    // An exercise taken out, its Undo gone with the snackbar: its sets go
    // before History reads the workout.
    unawaited(c.commitRemovals());
    // Back to the tabs, where the workout-in-progress bar is: also from a
    // workout started on a screen over them (an exercise page's History ›
    // Repeat workout), which has no bar.
    Navigator.of(context).popUntil((r) => r.isFirst);
    // So History has it, with the sets logged so far (the last one may
    // still be being written).
    try {
      await c.idle;
      await history.applyFinished(sessionId);
    } catch (err) {
      debugPrint('Couldn\'t read back the minimised workout: $err');
    }
  }

  /// Saves (or discards) the workout and leaves: to the summary when it was
  /// saved, back where it was started from otherwise. If the write fails
  /// the screen stays, with Finish working again, so nothing is stuck.
  Future<void> _close({required bool save, Duration? length, ({int hour, int minute})? startTime}) async {
    if (_closing || !mounted) return;
    setState(() => _closing = true);
    final history = context.read<HistoryStore>();
    final nav = Navigator.of(context);
    final route = ModalRoute.of(context);
    final messenger = ScaffoldMessenger.of(context);
    final sessionId = _c.session.id;
    final health = context.read<HealthExport?>();
    // What Health is told, taken before the workout closes.
    final healthTitle = workoutTitle(_c);
    final healthSets = _c.totalSets;
    final healthVolume = _c.totalVolume;
    final bool saved;
    try {
      if (save) {
        saved = await _c.finish(lengthSeconds: length?.inSeconds, startTime: startTime);
      } else {
        await _c.discard();
        saved = false;
      }
    } catch (_) {
      if (mounted) {
        setState(() => _closing = false);
        showSnack(
          context,
          save ? tr('Couldn\'t save. Your sets are safe, try again.') : tr('Couldn\'t discard the workout. Try again.'),
        );
      }
      return;
    }
    // The tables as they stood, for the routine's change set: rows added,
    // removed or retyped aren't in the stored sets.
    final plan = saved ? _c.finalPlan : null;
    try {
      // Only this workout is read back, however long the history.
      if (saved) {
        await history.applyFinished(sessionId);
      } else {
        history.applyDelete(sessionId);
      }
    } catch (_) {
      // Saved already; History catches up the next time it loads.
    }
    if (saved && health != null) {
      final stored = history.sessions.where((s) => s.id == sessionId).firstOrNull;
      if (stored != null) {
        unawaited(health.send(HealthWorkout.of(stored, title: healthTitle, sets: healthSets, volumeKg: healthVolume)));
      } else {
        // History couldn't read it back: it waits, and goes as History has
        // it at the next launch (F274).
        unawaited(
          health.later(HealthWorkout.of(_c.session, title: healthTitle, sets: healthSets, volumeKg: healthVolume)),
        );
      }
    }
    messenger.hideCurrentSnackBar();
    // Close this screen, not whatever is on top of it: anything opened over
    // it meanwhile (a sheet, a dialog) goes too.
    if (route == null || !route.isActive) return;
    nav.popUntil((r) => r == route);
    if (saved) {
      // The summary takes the workout's place; Done there goes Home.
      unawaited(
        nav.pushReplacementNamed(
          WorkoutSummaryScreen.routeName,
          arguments: WorkoutSummaryScreen.arguments(sessionId, plan: plan),
        ),
      );
    } else {
      nav.pop();
    }
  }

  @override
  Widget build(BuildContext context) {
    // The header's total and the finish dialog's count volume as the
    // summary and History will (bodyweight work, per-dumbbell weights); a
    // weigh-in or the library changing rebuilds them.
    _c.volumeRules = context.watchVolumeRules();
    return MultiProvider(
      providers: [
        ChangeNotifierProvider.value(value: _c),
        ChangeNotifierProvider.value(value: _rest),
        Provider.value(value: _toaster),
      ],
      child: PopScope(
        canPop: false,
        // Back minimises, as the chevron does: nothing is lost either way.
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop && !_closing) _back();
        },
        child: GlassScaffold(
          // While the workout is being saved nothing else responds, so
          // nothing new opens over a screen that is about to close.
          body: AbsorbPointer(
            absorbing: _closing,
            child: Column(
              children: [
                ValueListenableBuilder<bool>(
                  valueListenable: _overview,
                  builder: (context, overview, _) => _Header(
                    key: _headerKey,
                    onMinimise: _closing ? null : _minimise,
                    onBack: _closing || overview ? null : () => _overview.value = true,
                    onAddExercise: () => _addExercise(reveal: true),
                    onFinish: _finish,
                    onMenu: _openMenu,
                    onDuration: () => showDurationSheet(context, _c),
                    finishing: _closing,
                  ),
                ),
                Expanded(
                  child: _ExerciseList(
                    scroll: _scroll,
                    tapsHeld: _tapsHeld,
                    overview: _overview,
                    onAddExercise: _addExercise,
                    onSettings: () => showWorkoutSettings(context, _c),
                    onDiscard: _discard,
                    onReordered: (i) {
                      if (i < _c.exercises.length) _revealCard(_c.exercises[i]);
                    },
                  ),
                ),
              ],
            ),
          ),
          // Floats over the bottom of the list, which scrolls under the
          // glass; snackbars (Undo) sit above it, never over Log.
          navigationBar: AbsorbPointer(
            absorbing: _closing,
            child: ListenableBuilder(
              listenable: Listenable.merge([SetKeypad.changes, _overview]),
              builder: (_, _) => _BottomBar(
                overview: _overview.value,
                onContinue: () => _overview.value = false,
                onFinish: _finish,
                onDockFinish: () => _finish(fromDock: true),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// What the workout's header (and the workout-in-progress bar) calls it:
/// its title, or for a past workout from History's calendar (H19) the day
/// it is logged for, "Workout on Oct 3", so it reads as that day's while
/// it is put together; a routine's keeps its name, "Push Day · Oct 3"
/// (F58).
String workoutTitle(ActiveSessionController c) =>
    workoutTitleFor(c.title, loggedFor: c.loggedFor, routine: c.session.routineId != null);

/// [workoutTitle] for a workout not in memory: [title], or "Workout on
/// Oct 3" for one [loggedFor] a past day (its saved tables say so), "Push
/// Day · Oct 3" for a [routine]'s; earlier today, "Earlier today".
String workoutTitleFor(String title, {DateTime? loggedFor, bool routine = false}) {
  if (loggedFor == null) return title;
  final day = DateUtils.isSameDay(loggedFor, clock.now()) ? null : DateFormat.MMMd().format(loggedFor);
  if (routine) return day == null ? tr('{0} · earlier today', [title]) : tr('{0} · {1}', [title, day]);
  return day == null ? tr('Earlier today') : tr('Workout on {0}', [day]);
}

/// The workout's header, the same on every screen of it (workout-ui):
/// the way out (⌄ minimises; on an exercise's screen ‹ goes back to the
/// overview), the title with the honest duration, ⋯ for everything else,
/// and Finish. The list view keeps its "+" where there is room: it has no
/// overview to add from.
class _Header extends StatelessWidget {
  const _Header({
    super.key,
    required this.onMinimise,
    required this.onBack,
    required this.onAddExercise,
    required this.onFinish,
    required this.onMenu,
    required this.onDuration,
    required this.finishing,
  });

  /// Back to the tabs, the workout going on; null while it is being saved.
  final VoidCallback? onMinimise;

  /// Back to the overview from an exercise's screen; null elsewhere.
  final VoidCallback? onBack;

  /// Picks exercises to add at the end, the first scrolled into view.
  final VoidCallback onAddExercise;
  final VoidCallback onFinish;

  /// Opens the ⋯ sheet ([showWorkoutMenu]).
  final VoidCallback onMenu;

  /// Opens the Duration sheet (Pause, the start time).
  final VoidCallback onDuration;

  /// The workout is being saved: Finish shows a spinner and ignores taps.
  final bool finishing;

  /// The ‹ back to the overview (for tests).
  static const backKey = ValueKey('workout-back-to-overview');

  /// The ⋯ (for tests).
  static const menuKey = ValueKey('workout-menu');

  /// Whether a header [width] wide has room for the list view's "+" with
  /// the title keeping at least its duration line whole: every phone at
  /// its usual text size, not a small one at large text, where "Add
  /// exercise" is above a freeform workout's first card or at the end of
  /// the list instead. The ⋯ adds too, on every phone.
  static bool hasRoomForAdd(BuildContext context, double width) {
    final scaler = MediaQuery.textScalerOf(context);
    final base = DefaultTextStyle.of(context).style;
    double measure(String text, TextStyle style) {
      final painter = TextPainter(
        text: TextSpan(text: text, style: base.merge(style)),
        textDirection: TextDirection.ltr,
        textScaler: scaler,
        maxLines: 1,
      )..layout();
      final w = painter.width;
      painter.dispose();
      return w;
    }

    final finish = measure(tr('Finish'), const TextStyle(fontWeight: FontWeight.w700, fontSize: 16)) + 32;
    // The icon, its gap, the longest time, the gap before the totals.
    final durationLine = 14 + 4 + measure('0:00:00', const TextStyle(fontSize: 13)) + AppSpacing.sm;
    // Minimise, "+" and ⋯.
    final buttons = 3 * GlassIconButton.minTarget + AppSpacing.sm + 2 * AppSpacing.xs;
    final title = width - 2 * AppSpacing.lg - buttons - finish;
    return title >= math.max(durationLine, 80);
  }

  @override
  Widget build(BuildContext context) {
    final c = context.watch<ActiveSessionController>();
    final unit = context.select<SettingsController, WeightUnit>((s) => s.unit);
    final view = context.select<SettingsController, WorkoutView>((s) => s.workoutView);
    final focus = view == WorkoutView.focus;
    final withAdd = !focus && hasRoomForAdd(context, MediaQuery.sizeOf(context).width);
    final back = focus ? onBack : null;
    final row = Padding(
      // 56 dp with its 48 dp buttons (§7.6).
      padding: const EdgeInsets.fromLTRB(AppSpacing.lg, AppSpacing.xs, AppSpacing.lg, AppSpacing.xs),
      child: Row(
        children: [
          if (back != null)
            GlassIconButton(
              key: backKey,
              // Chevrons mirror themselves in Arabic.
              icon: Icons.chevron_left_rounded,
              tooltip: tr('All exercises'),
              onPressed: back,
            )
          else
            GlassIconButton(
              icon: Icons.keyboard_arrow_down_rounded,
              tooltip: tr('Minimise workout'),
              onPressed: onMinimise,
            ),
          const SizedBox(width: AppSpacing.sm),
          Expanded(
            child: _DurationButton(
              paused: c.isPaused,
              seconds: () => c.activeSeconds,
              totals: '${plural(c.totalSets, 'set')}, ${formatCompact(unit.fromKg(c.totalVolume))} ${unit.label}',
              title: workoutTitle(c),
              onTap: onDuration,
            ),
          ),
          if (withAdd) ...[
            GlassIconButton(
              key: ActiveSessionScreen.addHeaderKey,
              icon: Icons.add_rounded,
              tooltip: tr('Add exercise'),
              onPressed: onAddExercise,
            ),
            const SizedBox(width: AppSpacing.xs),
          ],
          GlassIconButton(
            key: menuKey,
            // The card's ⋯ is the exercise's; this one names the workout,
            // so two menus on a screen say which is which (workout-ui).
            icon: AppIcons.more,
            tooltip: tr('Workout options'),
            onPressed: onMenu,
          ),
          const SizedBox(width: AppSpacing.xs),
          _FinishButton(loading: finishing, onPressed: onFinish),
        ],
      ),
    );
    // While resting, a thin accent line along the header's bottom edge
    // (H7): the countdown in sight with the panel compact or scrolled
    // past. Drawn over the edge, so the header keeps its height.
    return Stack(
      children: [
        row,
        const PositionedDirectional(
          start: 0,
          end: 0,
          bottom: 0,
          child: RestProgressLine(key: RestProgressLine.headerKey),
        ),
      ],
    );
  }
}

/// Finish is tonal, so the dock's Log is the one solid red on screen
/// (§7.1).
class _FinishButton extends StatelessWidget {
  const _FinishButton({required this.loading, required this.onPressed});
  final bool loading;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return SizedBox(
      height: 48,
      child: FilledButton.tonal(
        onPressed: loading ? null : onPressed,
        style: FilledButton.styleFrom(
          backgroundColor: p.glassFillStrong,
          foregroundColor: p.textPrimary,
          disabledBackgroundColor: p.glassFill,
          padding: const EdgeInsets.symmetric(horizontal: 16),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppRadii.md)),
          side: BorderSide(color: p.controlBorder),
        ),
        child: loading
            ? SizedBox.square(
                dimension: 20,
                child: CircularProgressIndicator.adaptive(
                  strokeWidth: 2.4,
                  valueColor: AlwaysStoppedAnimation(p.textPrimary),
                ),
              )
            : Text(tr('Finish'), style: TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
      ),
    );
  }
}

/// The title, the honest duration and the totals: one button that opens
/// the Duration sheet (Hevy's header, H12). The whole block is the target,
/// so it is 48 dp tall without making the header taller.
class _DurationButton extends StatelessWidget {
  const _DurationButton({
    required this.paused,
    required this.seconds,
    required this.totals,
    required this.title,
    required this.onTap,
  });

  final bool paused;

  /// The active seconds, read at each tick.
  final int Function() seconds;

  /// "3 sets, 2.4k kg".
  final String totals;
  final String title;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return TickingBuilder(
      builder: (context) {
        final s = seconds();
        return Semantics(
          button: true,
          label: tr('{0}. Duration {1}. {2}', [
            title,
            [spokenDuration(s), if (paused) tr('paused')].join(listComma),
            totals,
          ]),
          onTapHint: tr('Duration and pause'),
          onTap: onTap,
          excludeSemantics: true,
          child: InkWell(
            onTap: onTap,
            borderRadius: BorderRadius.circular(AppRadii.sm),
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 48),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                  Row(
                    children: [
                      Icon(
                        paused ? Icons.pause_circle_filled_rounded : Icons.timer_outlined,
                        size: 14,
                        color: p.accent,
                      ),
                      const SizedBox(width: 4),
                      Text(
                        formatDuration(s),
                        style: TextStyle(
                          color: paused ? p.accentText : p.textSecondary,
                          fontWeight: paused ? FontWeight.w700 : null,
                          fontSize: 13,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                      const SizedBox(width: AppSpacing.sm),
                      Flexible(
                        child: Text(
                          totals,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(color: p.textSecondary, fontSize: 13),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

/// The glass at the bottom: the paused banner while paused, the rest panel
/// ([RestTimerBar]) when it has something to show, then the set dock.
/// Nothing when none has anything to show. The list scrolls under it and
/// keeps its place, so nothing in it moves when the banner or the panel
/// comes and goes; the list's bottom padding is the glass's real height
/// (the scaffold's `extendBody`).
///
/// While resting the panel takes the dock's top gap, so the panel and the
/// dock together leave the current row and four set rows in view on a 360
/// × 640 phone (§7.6), with the rest's progress line over the glass's top
/// edge (H7). A rest is Hevy's one line (H7's compact form) with a text
/// keyboard up, just above the keys, or always with "Compact rest bar"
/// on; the dock, behind the keyboard anyway, stays mounted. Under the
/// workout's keypad ([SetKeypad.isOpen]) the dock folds to its Log row and
/// a rest is that one line (F24); the bar keeps its safe-area inset, which
/// the keypad above it doesn't get.
class _BottomBar extends StatelessWidget {
  const _BottomBar({
    required this.overview,
    required this.onContinue,
    required this.onFinish,
    required this.onDockFinish,
  });

  /// The focus view's overview is up: its Continue takes the dock's place.
  final bool overview;

  /// The overview's Continue: back to the exercise the dock is on.
  final VoidCallback onContinue;

  /// "All sets done"'s Finish.
  final VoidCallback onFinish;

  /// The dock's "Finish workout", every planned set in.
  final VoidCallback onDockFinish;

  @override
  Widget build(BuildContext context) {
    final phase = context.select<RestTimerController, RestPhase>((r) => r.phase);
    final paused = context.select<ActiveSessionController, bool>((c) => c.isPaused);
    final hasFocus = context.select<ActiveSessionController, bool>((c) => c.focusedExercise != null);
    final complete = context.select<ActiveSessionController, bool>((c) => c.workoutComplete);
    final oneLine = context.select<SettingsController, bool>((s) => s.compactRestBar);
    // A rest skipped by hand, for its Undo: in the panel's place, before
    // "All sets done".
    final skipped = context.select<RestTimerController, bool>((r) => r.canResumeSkipped);
    final state = restBarState(phase: phase, workoutComplete: complete);
    final panel = state != RestBarState.hidden;
    final focusView = context.select<SettingsController, bool>((s) => s.workoutView == WorkoutView.focus);
    final empty = context.select<ActiveSessionController, bool>((c) => c.exercises.isEmpty);
    if (focusView && (overview || empty)) {
      return _OverviewBar(
        state: state,
        paused: paused,
        skipped: skipped,
        oneLine: oneLine,
        onContinue: onContinue,
        onFinish: onFinish,
      );
    }
    if (!panel && !skipped && !hasFocus && !paused) return const SizedBox.shrink();
    // A text keyboard is up (a note, a typed value): only a rest under way
    // shows, as one line right above the keys (H7's compact form).
    final keyboard = MediaQuery.viewInsetsOf(context).bottom;
    final typing = keyboard > 0;
    final resting = RestTimerBar.isRest(state);
    final keypad = SetKeypad.isOpen;
    // The exercise screen keeps a rest to one line (workout-ui): with the
    // effort chips asked after a log, the full panel made the bottom of the
    // screen its busiest part just when the lifter is catching their breath.
    final compact = typing || oneLine || keypad || (focusView && hasFocus);
    // With the dock up, its Log has become "Finish workout": one Finish.
    final bar = RestTimerBar(state: state, onFinish: hasFocus ? null : onFinish, compact: compact);
    // One tree in every case, so the dock keeps its place in it (and
    // whatever it opened, a value's dialog, keeps its opener) while the
    // keyboard comes and goes; hidden parts are offstage, not gone.
    return Offstage(
      offstage: typing && !resting && !skipped,
      child: Stack(
        children: [
          DockSurface(
            child: Padding(
              padding: EdgeInsets.only(bottom: typing ? keyboard : 0),
              // The grabber folds the dock's steppers and effort row
              // (workout-ui), dragged anywhere on the panel; its handle is
              // the panel's gap from its top edge.
              child: DockGrabber(
                enabled: !typing && hasFocus,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (paused && !typing && !keypad) const PausedBanner(),
                    if (skipped && !resting)
                      RestSkippedLine(compact: typing || keypad)
                    else if (compact && resting)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: AppSpacing.xs),
                        child: bar,
                      )
                    else if (!typing && !keypad && panel)
                      bar,
                    if (hasFocus)
                      Offstage(
                        offstage: typing,
                        child: Padding(
                          padding: EdgeInsets.zero,
                          child: SetDock(onFinish: onDockFinish, folded: keypad),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
          // The panel's progress line (H7), over the glass's top edge.
          if (state == RestBarState.running && !compact)
            const PositionedDirectional(
              start: 0,
              end: 0,
              top: 0,
              child: RestProgressLine(key: RestTimerBar.edgeLineKey, thickness: RestTimerBar.edgeLineHeight),
            ),
        ],
      ),
    );
  }
}

/// The overview's glass at the bottom (workout-ui): the paused banner, a
/// rest under way, and Continue (or Finish workout) where the exercise
/// screen's Log is, so the thumb finds the next step in the same place.
class _OverviewBar extends StatelessWidget {
  const _OverviewBar({
    required this.state,
    required this.paused,
    required this.skipped,
    required this.oneLine,
    required this.onContinue,
    required this.onFinish,
  });

  final RestBarState state;
  final bool paused;
  final bool skipped;
  final bool oneLine;
  final VoidCallback onContinue;
  final VoidCallback onFinish;

  @override
  Widget build(BuildContext context) {
    final keyboard = MediaQuery.viewInsetsOf(context).bottom;
    final typing = keyboard > 0;
    final resting = RestTimerBar.isRest(state);
    final compact = typing || oneLine;
    final hasCta = context.select<ActiveSessionController, bool>((c) => c.workoutComplete || c.focusedExercise != null);
    if (!hasCta && !resting && !skipped && !paused) return const SizedBox.shrink();
    return Offstage(
      offstage: typing && !resting && !skipped,
      child: Stack(
        children: [
          DockSurface(
            child: Padding(
              padding: EdgeInsets.only(bottom: typing ? keyboard : 0),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (paused && !typing) const Padding(padding: EdgeInsets.only(top: 6), child: PausedBanner()),
                  if (skipped && !resting)
                    RestSkippedLine(compact: typing)
                  else if (resting)
                    Padding(
                      padding: EdgeInsets.symmetric(vertical: compact ? AppSpacing.xs : 0),
                      child: RestTimerBar(state: state, compact: compact),
                    ),
                  if (!typing && hasCta)
                    Padding(
                      padding: EdgeInsets.only(top: resting || skipped ? 0 : AppSpacing.md),
                      child: OverviewContinueButton(onContinue: onContinue, onFinish: onFinish),
                    ),
                ],
              ),
            ),
          ),
          // No progress line of its own (workout-ui): the header's runs
          // already, and one yellow line is enough.
        ],
      ),
    );
  }
}

class _ExerciseList extends StatefulWidget {
  const _ExerciseList({
    required this.scroll,
    required this.tapsHeld,
    required this.overview,
    required this.onAddExercise,
    required this.onSettings,
    required this.onDiscard,
    required this.onReordered,
  });
  final ScrollController scroll;

  /// The list's taps are held for a moment after it jumped under the finger.
  final ValueNotifier<bool> tapsHeld;

  /// The focus view shows its overview, not one exercise's screen.
  final ValueNotifier<bool> overview;

  /// Picks exercises to add at the end, or after the one given; [reveal]
  /// scrolls to the first one added, [open] opens it in the focus view.
  final void Function({SessionExercise? after, bool reveal, bool open}) onAddExercise;
  final VoidCallback onSettings;
  final VoidCallback onDiscard;

  /// A card was dragged to [index] (the cards are back).
  final ValueChanged<int> onReordered;

  @override
  State<_ExerciseList> createState() => _ExerciseListState();
}

class _ExerciseListState extends State<_ExerciseList> {
  /// The cards, made again only when exercises come or go. The same
  /// widgets otherwise, so a rebuild of the list (the dock growing while
  /// resting changes its padding) leaves every card alone; each rebuilds on
  /// its own revision.
  List<Widget> _cards = const [];
  Map<SessionExercise, Widget> _cardOf = const {};
  int? _cardsFor;

  /// The focus view's exercise when the lifter stepped to one with nothing
  /// left to log (the dock stays where it was); null to follow the dock.
  /// Cleared once the dock moves.
  SessionExercise? _pinned;
  SessionExercise? _lastFocused;

  /// The step the focus view showed last, so a new one starts at the top.
  int? _shownStep;

  /// Steps the focus view to [step]: the dock moves to its first exercise
  /// with a set left, or, all logged, the view just shows it.
  void _goTo(ActiveSessionController c, List<SessionExercise> step) {
    final pending = step.where(c.hasPending).firstOrNull;
    if (pending != null) {
      setState(() => _pinned = null);
      c.focusRow(pending, c.currentRowOf(pending));
    } else {
      setState(() => _pinned = step.first);
    }
    widget.overview.value = false;
  }

  /// Which way the content slid in last: a step further on (or into an
  /// exercise from the overview) comes from the end, back from the start.
  int _enterFrom = 1;
  Object? _shownScreen;

  /// Counts the screens shown, so a new one is a new [_SlideIn].
  int _screenRun = 0;

  @override
  void initState() {
    super.initState();
    widget.overview.addListener(_onOverview);
  }

  @override
  void dispose() {
    widget.overview.removeListener(_onOverview);
    super.dispose();
  }

  void _onOverview() {
    if (mounted) setState(() {});
  }

  /// The rest-alert card's place at the top (roadmap §3.12): the card only
  /// before the workout's first set, so nothing asks mid-set; once a set is
  /// in it is gone for good, an undone set or not. Its height stays, empty
  /// ([_AlertsSlot.held]), until the list has scrolled it out of view, and
  /// then goes with the scroll offset moved by as much: nothing in the list
  /// moves when the first set is logged (§3.9, H7).
  late _AlertsSlot _alerts = context.read<ActiveSessionController>().hasEntries ? _AlertsSlot.gone : _AlertsSlot.card;
  final _alertsKey = GlobalKey();
  double _heldHeight = 0;

  /// The first set is in: the card makes way for an empty box of its
  /// height (none if it showed nothing).
  void _holdAlertsSlot() {
    final box = _alertsKey.currentContext?.findRenderObject();
    final height = box is RenderBox && box.hasSize ? box.size.height : 0.0;
    _heldHeight = height;
    _alerts = height > 0 ? _AlertsSlot.held : _AlertsSlot.gone;
  }

  /// A scroll came to rest with the held box wholly above the view: it
  /// goes, and the offset moves up by its height in the same frame.
  bool _onScrollEnd(ScrollEndNotification n) {
    if (_alerts != _AlertsSlot.held || n.depth != 0) return false;
    final position = widget.scroll.position;
    if (position.pixels < _heldHeight) return false;
    // After this notification, not inside it; before the next frame, so the
    // removal and the jump land together.
    scheduleMicrotask(() {
      if (!mounted || _alerts != _AlertsSlot.held || !widget.scroll.hasClients) return;
      final p = widget.scroll.position;
      if (p.pixels < _heldHeight) return;
      final height = _heldHeight;
      setState(() {
        _alerts = _AlertsSlot.gone;
        _heldHeight = 0;
      });
      p.jumpTo(p.pixels - height);
    });
    return false;
  }

  /// The moving lines' "1 of 3 sets logged".
  static String _detail(SessionExercise e) => tr('{0} of {1} logged', [e.groups.length, plural(e.rowCount, 'set')]);

  @override
  Widget build(BuildContext context) {
    final revision = context.select<ActiveSessionController, int>((c) => c.listRevision);
    // The moving lines say how far each exercise is: read again as sets
    // come and go (cheap; the cards are kept).
    context.select<ActiveSessionController, int>(
      (c) => c.exercises.fold(0, (n, e) => n + e.groups.length * 1000 + e.rowCount),
    );
    final c = context.read<ActiveSessionController>();
    final logged = context.select<ActiveSessionController, bool>((c) => c.hasEntries);
    if (logged && _alerts == _AlertsSlot.card) _holdAlertsSlot();
    if (revision != _cardsFor) {
      _cardsFor = revision;
      _cardOf = {
        for (final e in c.exercises)
          e: Padding(
            key: GlobalObjectKey(e),
            padding: const EdgeInsets.only(bottom: AppSpacing.md),
            child: Selector<ActiveSessionController, (SessionExercise, int)>(
              selector: (_, _) => (e, e.revision),
              builder: (_, selected, _) => SessionExerciseCard(
                item: selected.$1,
                onAddBelow: () => widget.onAddExercise(after: e),
              ),
            ),
          ),
      };
      _cards = [for (final e in c.exercises) _cardOf[e]!];
    }
    final view = context.select<SettingsController, WorkoutView>((s) => s.workoutView);
    final focused = context.select<ActiveSessionController, SessionExercise?>((c) => c.focusedExercise);
    if (!identical(focused, _lastFocused)) {
      _lastFocused = focused;
      _pinned = null;
    }
    if (_pinned != null && !c.exercises.contains(_pinned)) _pinned = null;
    final overview =
        context.select<SettingsController, bool>((s) => s.workoutView == WorkoutView.focus) &&
        c.exercises.isNotEmpty &&
        widget.overview.value;
    // The overview steps back from any exercise opened from it: Continue
    // goes to where the dock is.
    if (overview) _pinned = null;
    final focusMode = view == WorkoutView.focus && c.exercises.isNotEmpty && !overview;
    final steps = focusMode ? workoutSteps(c) : const <List<SessionExercise>>[];
    var stepAt = focusMode ? steps.indexWhere((s) => s.contains(_pinned ?? focused)) : -1;
    if (focusMode && stepAt < 0) stepAt = 0;
    if (focusMode && stepAt != _shownStep) {
      final first = _shownStep == null;
      _shownStep = stepAt;
      // A new exercise starts at its top.
      if (!first) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && widget.scroll.hasClients) widget.scroll.jumpTo(0);
        });
      }
    } else if (!focusMode) {
      _shownStep = null;
    }
    // Which screen this is: the overview, one step, or every card. A new
    // one slides in, from the end going on, from the start going back.
    final Object screen = overview
        ? #overview
        : focusMode
        ? steps[stepAt].first
        : #list;
    if (!identical(screen, _shownScreen)) {
      final before = _shownScreen;
      _shownScreen = screen;
      if (before != null) {
        _screenRun++;
        _enterFrom = switch ((before, screen)) {
          _ when overview => -1,
          (final SessionExercise b, final SessionExercise n) =>
            c.exercises.indexOf(b) > c.exercises.indexOf(n) ? -1 : 1,
          _ => 1,
        };
        if (overview || before == #overview) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted && widget.scroll.hasClients) widget.scroll.jumpTo(0);
          });
        }
      }
    }
    final roomInHeader = _Header.hasRoomForAdd(context, MediaQuery.sizeOf(context).width);
    final resting = context.select<RestTimerController, bool>((r) => r.isRunning);
    // Off at Beginner, so the set number opens nothing: no tip teaching it.
    final setTypes = context.feature(Feature.setTypePicker);
    final list = ListView(
      controller: widget.scroll,
      // The dock floats over the end of the list; MediaQuery's bottom
      // padding is its height.
      // The overview's rows and the exercise screen's demo run edge to
      // edge (owner, Dec 2026), each a little clear of the header.
      padding: focusMode || overview
          ? EdgeInsets.fromLTRB(
              0,
              overview ? AppSpacing.xl : AppSpacing.lg,
              0,
              MediaQuery.paddingOf(context).bottom + AppSpacing.lg,
            )
          : EdgeInsets.fromLTRB(AppSpacing.lg, 0, AppSpacing.lg, MediaQuery.paddingOf(context).bottom + AppSpacing.lg),
      children: [
        if (!overview)
          switch (_alerts) {
            _AlertsSlot.card => KeyedSubtree(
              key: _alertsKey,
              child: Padding(
                padding: EdgeInsets.symmetric(horizontal: focusMode ? AppSpacing.lg : 0),
                child: const RestPermissionCard(),
              ),
            ),
            _AlertsSlot.held => SizedBox(key: ActiveSessionScreen.heldAlertsKey, height: _heldHeight),
            _AlertsSlot.gone => const SizedBox.shrink(),
          },
        // A first-time tip (owner, 11 Oct), one at a time: not with the
        // rest-alert card, nor while a rest counts down. Each only where its
        // gesture works (left out, not marked seen, so it shows once it does).
        if (c.exercises.isNotEmpty && !overview)
          TipSlot(
            candidates: [
              for (final t in Tip.workout)
                if (((t != Tip.previous && t != Tip.best) || c.exercises.any((e) => e.previous != null)) &&
                    (t != Tip.setType || setTypes))
                  // Pausing a past workout typed in afterwards means nothing.
                  if (t != Tip.pause || c.loggedFor == null) t,
            ],
            hidden:
                resting ||
                // The rest-alert card asking (its first step): it goes first.
                (_alerts == _AlertsSlot.card && (context.read<RestPermissionFlow?>()?.shouldOffer ?? false)),
            padding: EdgeInsets.fromLTRB(
              focusMode ? AppSpacing.lg : 0,
              0,
              focusMode ? AppSpacing.lg : 0,
              AppSpacing.md,
            ),
          ),
        // Where the header has no room for its "+" (a small phone at large
        // text), a freeform workout's one Add is above its first card: put
        // together as it goes, it is added to while seeing the top (owner
        // feedback, UX round 1). A routine's is at the end of the list
        // (H11): a line above would cost its first card a set row (§7.6).
        if (view == WorkoutView.list && !roomInHeader && c.isFreeform && c.exercises.isNotEmpty)
          _TopAddExercise(onPressed: () => widget.onAddExercise(reveal: true)),
        if (overview)
          WorkoutOverview(
            onOpen: (i) => _goTo(c, workoutSteps(c)[i]),
            onAddExercise: () => widget.onAddExercise(open: true),
          )
        else if (focusMode)
          // The exercise's screen: its card and nothing else. The overview
          // (‹ in the header) has every other exercise and Add.
          if (steps[stepAt].length == 1)
            // One exercise: its demo leads, the table under it.
            Selector<ActiveSessionController, (SessionExercise, int)>(
              key: ObjectKey(steps[stepAt].single),
              selector: (_, _) => (steps[stepAt].single, steps[stepAt].single.revision),
              builder: (_, selected, _) => SessionExerciseCard(
                item: selected.$1,
                hero: true,
                onAddBelow: () => widget.onAddExercise(after: selected.$1),
              ),
            )
          else
            // A superset: its members' cards together, as in the list.
            for (final e in steps[stepAt])
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg),
                child: _cardOf[e]!,
              )
        else if (c.exercises.isEmpty)
          EmptyState(
            icon: c.loggedFor == null ? Icons.bolt_rounded : Icons.event_available_rounded,
            title: c.loggedFor == null ? tr('Freeform workout') : tr('Past workout'),
            message: switch (c.loggedFor) {
              null => tr('Add the exercises you\'re doing as you go.'),
              final day => tr('Add the exercises you did. It\'s saved on {0} when you finish.', [
                DateFormat.MMMMEEEEd().format(day),
              ]),
            },
            actionLabel: tr('Add exercise'),
            onAction: () => widget.onAddExercise(open: true),
          )
        else ...[
          // Two exercise cards side by side on tablets.
          AdaptiveColumns(minItemWidth: 420, maxColumns: 2, runSpacing: 0, children: _cards),
          // Add at both ends (owner, after UX round 2): the header's "+"
          // for the top, and this button where the thumb is after the last
          // exercise (H11), the same name for the same action.
          _AddExerciseButton(onPressed: widget.onAddExercise),
        ],
        // The workout's own note (H12), under the exercises, out of the way
        // of the logging. Only in the list view: the focus view is the
        // exercise and nothing else.
        if (!focusMode && !overview && view == WorkoutView.list) ...[
          if (c.exercises.length > 1)
            Center(
              child: AdaptiveTextButton(
                key: ActiveSessionScreen.viewToggleKey,
                label: tr('Show one exercise at a time'),
                onPressed: () => context.read<SettingsController>().setWorkoutView(WorkoutView.focus),
              ),
            ),
          const SizedBox(height: AppSpacing.md),
          const _WorkoutNote(),
          const SizedBox(height: AppSpacing.md),
          _ListEndActions(onSettings: widget.onSettings, onDiscard: widget.onDiscard),
        ],
        // The keypad's height, while it is up over the dock (F24).
        const SetKeypadRoom(),
      ],
    );
    // Always there, so the list keeps its element (and its scroll). A long
    // press on a card's header moves it ([ExerciseReorderHost]).
    return ExerciseReorderHost(
      entries: [
        for (final e in c.exercises)
          ReorderEntry(key: ObjectKey(e), exercise: e.exercise, detail: _detail(e), superset: c.supersetOf(e)),
      ],
      onMove: (from, to) {
        // A member moved away from the others leaves its superset: said,
        // with Undo.
        final left = c.moveExercise(from, to);
        if (left != null) offerSupersetUndo(ScaffoldMessenger.of(context), c, left);
      },
      onSettled: widget.onReordered,
      padding: const EdgeInsets.fromLTRB(AppSpacing.lg, AppSpacing.sm, AppSpacing.lg, AppSpacing.lg),
      child: ValueListenableBuilder<bool>(
        valueListenable: widget.tapsHeld,
        builder: (_, held, child) => IgnorePointer(ignoring: held, child: child),
        child: NotificationListener<ScrollEndNotification>(
          onNotification: _onScrollEnd,
          child: _EdgeSwipeBack(
            enabled: focusMode && !overview,
            onBack: () => widget.overview.value = true,
            child: _SlideIn(key: ValueKey(_screenRun), from: _enterFrom, animate: _screenRun > 0, child: list),
          ),
        ),
      ),
    );
  }
}

/// The exercise screen's way back by hand (workout-ui): a drag from the
/// screen's start edge pulls the exercise toward the end, glued to the
/// finger. Let go past a third of the width, or with a flick that way, and
/// it carries on out at the finger's speed and the overview comes in from
/// the start, the way it came; short of that it springs back. Either can
/// be grabbed again mid-flight. Only the edge listens, so a set row's
/// swipe to delete keeps the rest of the width.
class _EdgeSwipeBack extends StatefulWidget {
  const _EdgeSwipeBack({required this.enabled, required this.onBack, required this.child});
  final bool enabled;
  final VoidCallback onBack;
  final Widget child;

  /// The strip along the start edge that starts the drag.
  static const edgeWidth = 20.0;
  static const stripKey = ValueKey('workout-edge-swipe');

  @override
  State<_EdgeSwipeBack> createState() => _EdgeSwipeBackState();
}

class _EdgeSwipeBackState extends State<_EdgeSwipeBack> with SingleTickerProviderStateMixin {
  /// How far the exercise is pulled toward the end, in logical pixels.
  late final _offset = AnimationController.unbounded(vsync: this)..addListener(() => setState(() {}));
  double _width = 1;

  double get _dir => Directionality.of(context) == TextDirection.rtl ? -1 : 1;

  @override
  void dispose() {
    _offset.dispose();
    super.dispose();
  }

  void _start(DragStartDetails _) => _offset.stop();

  void _update(DragUpdateDetails d) => _offset.value = math.max(0, _offset.value + d.delta.dx * _dir);

  void _end(DragEndDetails d) {
    final v = d.velocity.pixelsPerSecond.dx * _dir;
    final commit = v > 600 || (v > -200 && _offset.value > _width / 3);
    final reduced = MediaQuery.disableAnimationsOf(context);
    if (commit) {
      if (reduced) {
        _offset.value = 0;
        widget.onBack();
        return;
      }
      // Out at the finger's speed, then the overview takes its place.
      _offset
          .animateWith(
            SpringSimulation(
              const SpringDescription(mass: 1, stiffness: 400, damping: 40),
              _offset.value,
              _width,
              math.max(v, 800),
            ),
          )
          .whenCompleteOrCancel(() {
            if (!mounted || _offset.value < _width * 0.9) return;
            _offset.value = 0;
            widget.onBack();
          });
    } else {
      _offset.animateWith(
        SpringSimulation(const SpringDescription(mass: 1, stiffness: 400, damping: 40), _offset.value, 0, v),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.enabled) return widget.child;
    return LayoutBuilder(
      builder: (context, constraints) {
        _width = math.max(constraints.maxWidth, 1);
        return Stack(
          children: [
            Transform.translate(offset: Offset(_offset.value * _dir, 0), child: widget.child),
            PositionedDirectional(
              start: 0,
              top: 0,
              bottom: 0,
              width: _EdgeSwipeBack.edgeWidth,
              child: GestureDetector(
                key: _EdgeSwipeBack.stripKey,
                // Opaque: the edge is the swipe's alone, so a set row's own
                // swipe there doesn't take it.
                behavior: HitTestBehavior.opaque,
                onHorizontalDragStart: _start,
                onHorizontalDragUpdate: _update,
                onHorizontalDragEnd: _end,
              ),
            ),
          ],
        );
      },
    );
  }
}

/// A screen of the workout arriving (workout-ui): it slides a little from
/// [from]'s side (1 the end, -1 the start, mirrored in Arabic) and fades
/// in, critically damped, nothing to overshoot. With reduced motion it is
/// simply there. Only the arrival is drawn: the screen it replaces is gone
/// at once, so one card never shows twice.
class _SlideIn extends StatelessWidget {
  const _SlideIn({super.key, required this.from, required this.animate, required this.child});
  final int from;

  /// False for the workout's first screen, which is simply there.
  final bool animate;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (!animate || MediaQuery.disableAnimationsOf(context)) return child;
    final rtl = Directionality.of(context) == TextDirection.rtl;
    final dx = (rtl ? -from : from) * 32.0;
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: const Duration(milliseconds: 260),
      curve: Curves.easeOutCubic,
      child: child,
      builder: (context, t, child) => Opacity(
        opacity: t,
        child: Transform.translate(offset: Offset(dx * (1 - t), 0), child: child),
      ),
    );
  }
}

/// A freeform workout's "+ Add exercise" above its first card, where the
/// header has no room for its "+": a text button on one 48 dp line.
class _TopAddExercise extends StatelessWidget {
  const _TopAddExercise({required this.onPressed});
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Align(
      alignment: AlignmentDirectional.centerEnd,
      child: TextButton.icon(
        key: ActiveSessionScreen.addTopKey,
        style: TextButton.styleFrom(
          foregroundColor: p.accentText,
          minimumSize: const Size(48, 48),
          padding: const EdgeInsets.symmetric(horizontal: AppSpacing.sm),
        ),
        onPressed: onPressed,
        icon: const Icon(Icons.add_rounded, size: 20),
        label: Text(tr('Add exercise'), style: TextStyle(fontWeight: FontWeight.w700)),
      ),
    );
  }
}

/// "Add workout note" at the bottom of the list (H12), or the note with
/// Edit once there is one: for this workout only, saved with it
/// ([ActiveSessionController.setNotes]).
class _WorkoutNote extends StatelessWidget {
  const _WorkoutNote();

  @override
  Widget build(BuildContext context) {
    final notes = context.select<ActiveSessionController, String?>((c) => c.notes);
    final c = context.read<ActiveSessionController>();
    return WorkoutNotesTile(
      key: ActiveSessionScreen.notesKey,
      notes: notes,
      maxLines: 4,
      onEdit: () => showWorkoutNotesSheet(context, initial: c.notes, save: c.setNotes),
    );
  }
}

/// Where the rest-alert card is in the list ([_ExerciseListState._alerts]).
enum _AlertsSlot {
  card,

  /// Its height, empty, after the first set: until scrolled out of view.
  held,
  gone,
}

/// Hevy's accent "+ Add exercise" at the end of the list (H11), with the
/// header's "+" at the top (owner feedback: both ends).
class _AddExerciseButton extends StatelessWidget {
  const _AddExerciseButton({required this.onPressed});
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return GlassButton(
      key: ActiveSessionScreen.addEndKey,
      label: tr('Add exercise'),
      icon: Icons.add_rounded,
      color: p.accentText,
      expand: true,
      onPressed: onPressed,
    );
  }
}

/// [Workout settings] and [Discard workout] at the end of the list (H11):
/// Discard is here, never in the header, so a tap while logging can't
/// reach it. Side by side when both labels fit whole, stacked otherwise (a
/// 360 dp phone, large text), so neither is cut.
class _ListEndActions extends StatelessWidget {
  const _ListEndActions({required this.onSettings, required this.onDiscard});
  final VoidCallback onSettings;
  final VoidCallback onDiscard;

  static const _settings = 'Workout settings';
  static const _discard = 'Discard workout';

  /// A GlassButton's padding, icon and gap around its label.
  static const _chrome = 16 * 2 + 18 + 8.0;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final settings = GlassButton(label: tr(_settings), icon: Icons.tune_rounded, expand: true, onPressed: onSettings);
    final discard = GlassButton(
      label: tr(_discard),
      icon: Icons.delete_outline_rounded,
      color: p.dangerText,
      expand: true,
      onPressed: onDiscard,
    );
    return LayoutBuilder(
      builder: (context, constraints) {
        final style = DefaultTextStyle.of(context).style.copyWith(fontWeight: FontWeight.w600);
        double widthOf(String label) {
          final painter = TextPainter(
            text: TextSpan(text: label, style: style),
            textDirection: Directionality.of(context),
            textScaler: MediaQuery.textScalerOf(context),
            maxLines: 1,
          )..layout();
          final w = painter.width;
          painter.dispose();
          return w;
        }

        final half = (constraints.maxWidth - AppSpacing.sm) / 2;
        final fits = [tr(_settings), tr(_discard)].every((l) => widthOf(l) + _chrome <= half);
        if (!fits) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              settings,
              const SizedBox(height: AppSpacing.sm),
              discard,
            ],
          );
        }
        return Row(
          children: [
            Expanded(child: settings),
            const SizedBox(width: AppSpacing.sm),
            Expanded(child: discard),
          ],
        );
      },
    );
  }
}
