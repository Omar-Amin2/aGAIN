import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:provider/provider.dart';

import '../config/rest_limits.dart';
import '../models/exercise.dart';
import '../services/rest_permission_flow.dart';
import '../state/active_session_controller.dart';
import '../state/history_store.dart';
import '../state/library_store.dart';
import '../state/live_workout.dart';
import '../state/rest_timer_controller.dart';
import '../state/settings_controller.dart';
import '../state/training_profile.dart';
import '../theme/app_palette.dart';
import '../theme/app_theme.dart';
import '../theme/layout.dart';
import '../utils/units.dart';
import '../widgets/buttons.dart';
import '../widgets/common.dart';
import '../widgets/custom_exercise_actions.dart' show ExerciseHolder;
import '../widgets/glass.dart';
import '../widgets/session/duration_sheet.dart';
import '../widgets/session/exercise_card.dart';
import '../widgets/session/pr_toast.dart';
import '../widgets/session/session_actions.dart';
import '../widgets/session/set_dock.dart';
import '../widgets/session/workout_settings_sheet.dart';
import 'exercise_library_screen.dart';
import 'workout_summary_screen.dart';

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
/// tabs while it goes on (H11): it is kept in [LiveWorkout], rest and all,
/// and Home's banner opens it again. Discard sits at the bottom of the
/// list, away from the thumb's path while logging.
class ActiveSessionScreen extends StatefulWidget {
  const ActiveSessionScreen({super.key, required this.controller});
  final ActiveSessionController controller;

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

  /// The PR toast (H6), removed with the screen.
  final _toaster = PrToaster();

  final _scroll = ScrollController();

  /// The app was left (paused or hidden) since it was last in front.
  bool _away = false;

  /// The exercise the dock showed last, to bring a newly focused card into
  /// view.
  SessionExercise? _shownFocus;

  /// Saving or discarding is under way; Finish shows a spinner meanwhile.
  bool _closing = false;

  /// What the rest last followed: the workout's Pause, and the Settings
  /// switch for timers (turned off mid-rest, the rest is skipped).
  bool _pausedBefore = false;
  bool _timersBefore = true;

  ActiveSessionController get _c => widget.controller;

  @override
  void initState() {
    super.initState();
    final library = context.read<LibraryStore>();
    // A workout opened again takes back the rest it was minimised with;
    // any other workout kept is ended.
    final kept = _live?.open(_c);
    final rests = _settings.rest;
    _rest = kept ??
        (RestTimerController(
          sessionId: _c.session.id,
          // The header's ⏱ with no exercise to go by.
          defaultSeconds: context.read<TrainingProfile>().restFor(null),
          alerts: context.read<RestAlerts>(),
          // Read at each sync, so the switches apply at once.
          alertsEnabled: () => _settings.restAlerts,
          lockScreenEnabled: () => _settings.restLockScreen,
          store: rests,
          onLateAlert: context.read<RestPermissionFlow?>()?.noteLateAlert,
        )
          // A rest the app was closed on, if it was this workout's.
          ..restore(rests.loadSnapshot()));
    // Paused workouts keep their rest paused too.
    _pausedBefore = _c.isPaused;
    if (_pausedBefore) _rest.pause();
    _timersBefore = _settings.restTimersEnabled;
    _settings.addListener(_onSettingsChanged);
    _c
      ..resolveExercise = library.find
      ..addListener(_onSessionChanged);
    _shownFocus = _c.focusedExercise;
    WidgetsBinding.instance.addObserver(this);
    // A workout reopened from Home: the time since it was left isn't
    // workout time.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _excludeTimeAway();
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _settings.removeListener(_onSettingsChanged);
    _c.removeListener(_onSessionChanged);
    _toaster.dispose();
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
      case AppLifecycleState.inactive || AppLifecycleState.detached:
        break;
    }
  }

  /// Leaves out the time the phone was put away, if it was long, with a
  /// passive note (no undo: the time wasn't spent working out).
  void _excludeTimeAway() {
    if (_closing) return;
    final gap = _c.excludeTimeAway();
    if (gap == null || !mounted) return;
    showSnack(context, 'Paused while you were away · ${formatWorkoutLength(gap.inSeconds)}');
  }

  /// Settings changed: the rest follows the alert and lock-screen switches
  /// at once, and turning timers off ends the rest under way.
  void _onSettingsChanged() {
    final timers = _settings.restTimersEnabled;
    if (_timersBefore && !timers) _rest.skip();
    _timersBefore = timers;
    _rest.resync();
  }

  /// Pausing the workout pauses its rest; resuming (or logging, which
  /// resumes) carries it on. When the focus moves to another exercise (its
  /// sets are done), its card scrolls into view if it isn't already.
  void _onSessionChanged() {
    final paused = _c.isPaused;
    if (paused != _pausedBefore) {
      _pausedBefore = paused;
      paused ? _rest.pause() : _rest.resume();
    }
    final focus = _c.focusedExercise;
    if (identical(focus, _shownFocus)) return;
    _shownFocus = focus;
    if (focus == null) return;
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
      final target = top.clamp(position.minScrollExtent, position.maxScrollExtent);
      if (MediaQuery.disableAnimationsOf(context)) {
        position.jumpTo(target);
      } else {
        position.animateTo(target,
            duration: const Duration(milliseconds: 300), curve: Curves.easeOutCubic);
      }
    });
  }

  /// Picks exercises to add: at the end, or after [after] ("Add exercise
  /// below" in a card's menu), in the order picked.
  Future<void> _addExercise({SessionExercise? after}) async {
    // `/library` in pick mode, as the workout's: its details sheets offer
    // no Merge or Delete for exercises this workout may hold.
    final picked = await pickExercises(
      context,
      alreadyAdded: _c.exercises.map((e) => e.exercise.id).toSet(),
      holder: ExerciseHolder.workout,
    );
    var at = after;
    for (final e in picked ?? const <Exercise>[]) {
      _c.addExercise(e, after: at);
      if (at != null) at = _c.exercises.where((x) => x.exercise.id == e.id).firstOrNull ?? at;
    }
  }

  /// The header's ⏱ (H7): the rest the focused exercise's next set would
  /// start (`previewRest`, the value its chip shows). With timers off it is
  /// the fallback rest; with nothing in focus, the lifter's rest.
  void _startRest() {
    final focus = _c.focusedExercise;
    if (focus == null) {
      startRestByHand(_rest);
      return;
    }
    startRestByHand(
      _rest,
      decision: _settings.restTimersEnabled ? _c.previewRest(focus) : null,
      seconds: _settings.restTimersEnabled ? focus.restSeconds : RestLimits.fallback,
      exercise: focus.exercise.name,
      next: _c.nextUpLabel(_settings.unit),
      subject: focus,
    );
  }

  /// With nothing logged there is nothing to save: the workout is
  /// discarded without a question (roadmap P3 item 8). Otherwise the
  /// dialog says how many planned sets weren't logged; unlogged sets are
  /// never filled in for the lifter.
  Future<void> _finish() async {
    if (_closing) return;
    if (!_c.hasEntries) {
      await _close(save: false);
      return;
    }
    final unit = context.read<SettingsController>().unit;
    final missed = _c.plannedSetsNotLogged;
    final totals =
        '${plural(_c.totalSets, 'set')}, ${formatCompact(unit.fromKg(_c.totalVolume))} ${unit.label} lifted in total.';
    final ok = await confirmDialog(
      context,
      title: 'Finish workout?',
      message: missed == 0 ? totals : '${plural(missed, 'planned set')} not logged.\n$totals',
      confirmLabel: 'Finish',
      destructive: false,
    );
    if (!ok) return;
    await _close(save: true);
  }

  /// The list's Discard workout (H11), confirmed: its sets are deleted.
  /// With nothing logged there is nothing to lose, so no question.
  Future<void> _discard() async {
    if (_closing) return;
    if (_c.hasEntries) {
      final ok = await confirmDialog(
        context,
        title: 'Discard this workout?',
        message: 'All sets logged in this session will be deleted.',
        confirmLabel: 'Discard',
      );
      if (!ok || !mounted) return;
    }
    await _close(save: false);
  }

  /// The header's chevron and the system Back (H11): back to the tabs
  /// while the workout goes on. Home's banner opens it again, as it was
  /// left. A workout with nothing logged has nothing to come back to, so it
  /// is discarded silently, as roadmap P3 item 8 has it.
  Future<void> _minimise() async {
    if (_closing || _minimised) return;
    if (!_c.hasEntries) {
      await _close(save: false);
      return;
    }
    final history = context.read<HistoryStore>();
    final c = _c;
    final sessionId = c.session.id;
    // Leaving the screen is activity: the time minimised counts as away
    // only past the usual 30 minutes.
    c.touch();
    _minimised = true;
    // Kept before the screen goes, so a Resume tapped during the closing
    // animation already finds it. Without a keeper (a test without the
    // app) it is rebuilt from the database, as after a restart.
    final live = _live;
    if (live != null) {
      live.keep(c, _rest);
      _kept = true;
    }
    ScaffoldMessenger.of(context).hideCurrentSnackBar();
    Navigator.of(context).pop();
    // So Home shows it, with the sets logged so far (the last one may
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
  Future<void> _close({required bool save}) async {
    if (_closing || !mounted) return;
    setState(() => _closing = true);
    final history = context.read<HistoryStore>();
    final nav = Navigator.of(context);
    final route = ModalRoute.of(context);
    final messenger = ScaffoldMessenger.of(context);
    final sessionId = _c.session.id;
    final bool saved;
    try {
      if (save) {
        saved = await _c.finish();
      } else {
        await _c.discard();
        saved = false;
      }
    } catch (_) {
      if (mounted) {
        setState(() => _closing = false);
        showSnack(
          context,
          save
              ? 'Couldn\'t save. Your sets are safe, try again.'
              : 'Couldn\'t discard the workout. Please try again.',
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
    messenger.hideCurrentSnackBar();
    // Close this screen, not whatever is on top of it: anything opened over
    // it meanwhile (a sheet, a dialog) goes too.
    if (route == null || !route.isActive) return;
    nav.popUntil((r) => r == route);
    if (saved) {
      // The summary takes the workout's place; Done there goes Home.
      unawaited(nav.pushReplacementNamed(WorkoutSummaryScreen.routeName,
          arguments: WorkoutSummaryScreen.arguments(sessionId, plan: plan)));
    } else {
      nav.pop();
    }
  }

  @override
  Widget build(BuildContext context) {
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
          if (!didPop && !_closing) _minimise();
        },
        child: GlassScaffold(
          // While the workout is being saved nothing else responds, so
          // nothing new opens over a screen that is about to close.
          body: AbsorbPointer(
            absorbing: _closing,
            child: Column(
              children: [
                _Header(
                  onMinimise: _closing ? null : _minimise,
                  onFinish: _finish,
                  onStartRest: _startRest,
                  onDuration: () => showDurationSheet(context, _c),
                  finishing: _closing,
                ),
                Expanded(
                  child: _ExerciseList(
                    scroll: _scroll,
                    onAddExercise: _addExercise,
                    onSettings: () => showWorkoutSettings(context, _c),
                    onDiscard: _discard,
                  ),
                ),
              ],
            ),
          ),
          // Floats over the bottom of the list, which scrolls under the
          // glass; snackbars (Undo) sit above it, never over Log.
          navigationBar: AbsorbPointer(absorbing: _closing, child: const _BottomBar()),
        ),
      ),
    );
  }
}

class _Header extends StatelessWidget {
  const _Header({
    required this.onMinimise,
    required this.onFinish,
    required this.onStartRest,
    required this.onDuration,
    required this.finishing,
  });

  /// Back to the tabs, the workout going on; null while it is being saved.
  final VoidCallback? onMinimise;
  final VoidCallback onFinish;
  final VoidCallback onStartRest;

  /// Opens the Duration sheet (Pause, the start time).
  final VoidCallback onDuration;

  /// The workout is being saved: Finish shows a spinner and ignores taps.
  final bool finishing;

  @override
  Widget build(BuildContext context) {
    final c = context.watch<ActiveSessionController>();
    final resting = context.select<RestTimerController, bool>((r) => r.isRunning);
    final unit = context.select<SettingsController, WeightUnit>((s) => s.unit);
    return Padding(
      // 56 dp with its 48 dp buttons (§7.6).
      padding: const EdgeInsets.fromLTRB(AppSpacing.lg, AppSpacing.xs, AppSpacing.lg, AppSpacing.xs),
      child: Row(
        children: [
          GlassIconButton(
            icon: Icons.keyboard_arrow_down_rounded,
            tooltip: 'Minimise workout',
            onPressed: onMinimise,
          ),
          const SizedBox(width: AppSpacing.sm),
          Expanded(
            child: _DurationButton(
              paused: c.isPaused,
              seconds: () => c.activeSeconds,
              totals: '${plural(c.totalSets, 'set')}, ${formatCompact(unit.fromKg(c.totalVolume))} ${unit.label}',
              title: c.title,
              onTap: onDuration,
            ),
          ),
          // Manual rest; while resting, the panel above the dock runs it.
          GlassIconButton(
            icon: Icons.hourglass_bottom_rounded,
            tooltip: 'Start rest',
            onPressed: resting ? null : onStartRest,
          ),
          const SizedBox(width: AppSpacing.xs),
          _FinishButton(loading: finishing, onPressed: onFinish),
        ],
      ),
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
                    strokeWidth: 2.4, valueColor: AlwaysStoppedAnimation(p.textPrimary)),
              )
            : const Text('Finish', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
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
          label: '$title. Duration ${spokenDuration(s)}${paused ? ', paused' : ''}. $totals',
          onTapHint: 'Duration and pause',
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
                  Text(title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.titleLarge),
                  Row(
                    children: [
                      Icon(paused ? Icons.pause_circle_filled_rounded : Icons.timer_outlined,
                          size: 14, color: p.accent),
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
/// while resting, then the set dock. Nothing when none has anything to
/// show. The list scrolls under it and keeps its place, so nothing in it
/// moves when the banner or the panel comes and goes.
class _BottomBar extends StatelessWidget {
  const _BottomBar();

  @override
  Widget build(BuildContext context) {
    final resting = context.select<RestTimerController, bool>((r) => r.isRunning);
    final paused = context.select<ActiveSessionController, bool>((c) => c.isPaused);
    final hasFocus =
        context.select<ActiveSessionController, bool>((c) => c.focusedExercise != null);
    if (!resting && !hasFocus && !paused) return const SizedBox.shrink();
    return DockSurface(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (paused) const PausedBanner(),
          if (paused && (resting || hasFocus)) const SizedBox(height: 6),
          if (resting) const _RestTimerPanel(),
          if (resting && hasFocus) const SizedBox(height: 6),
          if (hasFocus) const SetDock(),
        ],
      ),
    );
  }
}

/// The running rest (H7): countdown, −15 / +15 and Skip, with a progress
/// line along its top. It exists only while resting; the header's ⏱
/// starts one by hand.
class _RestTimerPanel extends StatelessWidget {
  const _RestTimerPanel();

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final rest = context.watch<RestTimerController>();
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(2),
          child: LinearProgressIndicator(
            value: rest.progress,
            minHeight: 3,
            color: p.accentLarge,
            backgroundColor: p.glassBorder,
          ),
        ),
        const SizedBox(height: 2),
        Row(
          children: [
            SizedBox.square(
              dimension: 40,
              child: Stack(
                alignment: Alignment.center,
                children: [
                  CustomPaint(
                    size: const Size.square(40),
                    painter: _RingPainter(progress: rest.progress, track: p.glassBorder, color: p.accentLarge),
                  ),
                  Icon(Icons.hourglass_bottom_rounded, size: 18, color: p.textPrimary),
                ],
              ),
            ),
            const SizedBox(width: AppSpacing.md),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Resting',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: p.textSecondary, fontSize: 13)),
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerLeft,
                    child: Text(formatDuration(rest.remainingSeconds),
                        style: AppType.numeral(30, color: p.accentLarge)),
                  ),
                ],
              ),
            ),
            _TimerButton(
              label: '−${RestLimits.step}',
              semanticLabel: '${RestLimits.step} seconds less rest',
              onTap: () => rest.adjust(-RestLimits.step),
            ),
            const SizedBox(width: 6),
            _TimerButton(
              label: '+${RestLimits.step}',
              semanticLabel: '${RestLimits.step} seconds more rest',
              onTap: () => rest.adjust(RestLimits.step),
            ),
            const SizedBox(width: 6),
            _TimerButton(label: 'Skip', semanticLabel: 'Skip rest', onTap: rest.skip, emphasized: true),
          ],
        ),
      ],
    );
  }
}

class _TimerButton extends StatelessWidget {
  const _TimerButton({
    required this.label,
    required this.semanticLabel,
    required this.onTap,
    this.emphasized = false,
  });
  final String label;

  /// What a screen reader says instead of the terse [label].
  final String semanticLabel;
  final VoidCallback onTap;
  final bool emphasized;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Semantics(
      button: true,
      label: semanticLabel,
      onTap: onTap,
      excludeSemantics: true,
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(AppRadii.pill),
          child: Container(
            constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
            padding: const EdgeInsets.symmetric(horizontal: 10),
            alignment: Alignment.center,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(AppRadii.pill),
              // Tonal: the dock's Log stays the one red.
              color: emphasized ? p.glassFillStrong : p.glassFill,
              border: Border.all(color: emphasized ? p.selectionEdge : p.controlBorder),
            ),
            child: Text(label,
                style: TextStyle(
                    fontWeight: FontWeight.w700,
                    fontSize: 13,
                    color: emphasized ? p.accentText : p.textPrimary)),
          ),
        ),
      ),
    );
  }
}

class _RingPainter extends CustomPainter {
  _RingPainter({required this.progress, required this.track, required this.color});
  final double progress;
  final Color track;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final stroke = size.width * 0.09;
    final r = rect.deflate(stroke / 2);
    canvas.drawArc(r, 0, math.pi * 2, false,
        Paint()
          ..color = track
          ..style = PaintingStyle.stroke
          ..strokeWidth = stroke);
    if (progress <= 0) return;
    canvas.drawArc(
      r,
      -math.pi / 2,
      math.pi * 2 * progress,
      false,
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round
        ..strokeWidth = stroke,
    );
  }

  @override
  bool shouldRepaint(_RingPainter old) => old.progress != progress || old.color != color;
}

class _ExerciseList extends StatefulWidget {
  const _ExerciseList({
    required this.scroll,
    required this.onAddExercise,
    required this.onSettings,
    required this.onDiscard,
  });
  final ScrollController scroll;

  /// Picks exercises to add at the end, or after the one given.
  final void Function({SessionExercise? after}) onAddExercise;
  final VoidCallback onSettings;
  final VoidCallback onDiscard;

  @override
  State<_ExerciseList> createState() => _ExerciseListState();
}

class _ExerciseListState extends State<_ExerciseList> {
  /// The cards, made again only when exercises come or go. The same
  /// widgets otherwise, so a rebuild of the list (the dock growing while
  /// resting changes its padding) leaves every card alone; each rebuilds on
  /// its own revision.
  List<Widget> _cards = const [];
  int? _cardsFor;

  @override
  Widget build(BuildContext context) {
    final revision = context.select<ActiveSessionController, int>((c) => c.listRevision);
    final c = context.read<ActiveSessionController>();
    if (revision != _cardsFor) {
      _cardsFor = revision;
      _cards = [
        for (final e in c.exercises)
          Padding(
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
      ];
    }
    return ListView(
      controller: widget.scroll,
      // The dock floats over the end of the list; MediaQuery's bottom
      // padding is its height.
      padding: EdgeInsets.fromLTRB(
          AppSpacing.lg, 0, AppSpacing.lg, MediaQuery.paddingOf(context).bottom + AppSpacing.lg),
      children: [
        if (c.exercises.isEmpty)
          EmptyState(
            icon: Icons.bolt_rounded,
            title: 'Freeform workout',
            message: 'Add the exercises you\'re doing as you go.',
            actionLabel: 'Add exercise',
            onAction: widget.onAddExercise,
          )
        else ...[
          // Two exercise cards side by side on tablets.
          AdaptiveColumns(minItemWidth: 420, maxColumns: 2, runSpacing: 0, children: _cards),
          _AddExerciseButton(onPressed: widget.onAddExercise),
        ],
        const SizedBox(height: AppSpacing.md),
        _ListEndActions(onSettings: widget.onSettings, onDiscard: widget.onDiscard),
      ],
    );
  }
}

/// Hevy's accent "+ Add exercise" at the end of the list (H11).
class _AddExerciseButton extends StatelessWidget {
  const _AddExerciseButton({required this.onPressed});
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return GlassButton(
      label: 'Add exercise',
      icon: Icons.add_rounded,
      color: p.accentText,
      expand: true,
      onPressed: onPressed,
    );
  }
}

/// [Workout settings] and [Discard workout] under Add exercise (H11):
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
    final settings = GlassButton(
      label: _settings,
      icon: Icons.tune_rounded,
      expand: true,
      onPressed: onSettings,
    );
    final discard = GlassButton(
      label: _discard,
      icon: Icons.delete_outline_rounded,
      color: p.dangerText,
      expand: true,
      onPressed: onDiscard,
    );
    return LayoutBuilder(builder: (context, constraints) {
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
      final fits = [_settings, _discard].every((l) => widthOf(l) + _chrome <= half);
      if (!fits) {
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [settings, const SizedBox(height: AppSpacing.sm), discard],
        );
      }
      return Row(
        children: [
          Expanded(child: settings),
          const SizedBox(width: AppSpacing.sm),
          Expanded(child: discard),
        ],
      );
    });
  }
}
