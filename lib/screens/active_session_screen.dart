import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:provider/provider.dart';

import '../config/rest_limits.dart';
import '../models/exercise.dart';
import '../state/active_session_controller.dart';
import '../state/history_store.dart';
import '../state/library_store.dart';
import '../state/rest_timer_controller.dart';
import '../state/settings_controller.dart';
import '../state/training_profile.dart';
import '../theme/app_palette.dart';
import '../theme/app_theme.dart';
import '../theme/layout.dart';
import '../utils/units.dart';
import '../widgets/buttons.dart';
import '../widgets/common.dart';
import '../widgets/glass.dart';
import '../widgets/session/duration_sheet.dart';
import '../widgets/session/exercise_card.dart';
import '../widgets/session/pr_toast.dart';
import '../widgets/session/session_actions.dart';
import '../widgets/session/set_dock.dart';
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
class ActiveSessionScreen extends StatefulWidget {
  const ActiveSessionScreen({super.key, required this.controller});
  final ActiveSessionController controller;

  @override
  State<ActiveSessionScreen> createState() => _ActiveSessionScreenState();
}

enum _ExitChoice { finish, discard }

/// One lifecycle observer for the workout (roadmap §3.13): leaving the app
/// marks the workout active ([ActiveSessionController.touch]); coming back
/// leaves out any long time away. P4 forwards rest-timer events through
/// this same observer.
class _ActiveSessionScreenState extends State<ActiveSessionScreen> with WidgetsBindingObserver {
  late final SettingsController _settings = context.read<SettingsController>();
  late final _rest = RestTimerController(
    // The header's ⏱ with no exercise to go by.
    defaultSeconds: context.read<TrainingProfile>().restFor(null),
    alerts: context.read<RestAlerts>(),
    // Read at each rest, so the switch applies without a restart.
    alertsEnabled: () => _settings.restAlerts,
  );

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

  ActiveSessionController get _c => widget.controller;

  @override
  void initState() {
    super.initState();
    final library = context.read<LibraryStore>();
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
    _c.removeListener(_onSessionChanged);
    _toaster.dispose();
    _scroll.dispose();
    _rest.dispose();
    _c.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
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

  /// When the focus moves to another exercise (its sets are done), its card
  /// scrolls into view if it isn't already.
  void _onSessionChanged() {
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

  Future<void> _addExercise() async {
    final picked = await Navigator.of(context).push<List<Exercise>>(
      MaterialPageRoute(
        builder: (_) => ExerciseLibraryScreen(
          pickMode: true,
          alreadyAdded: _c.exercises.map((e) => e.exercise.id).toSet(),
        ),
      ),
    );
    for (final e in picked ?? const <Exercise>[]) {
      _c.addExercise(e);
    }
  }

  /// The header's ⏱: rest now, as long as the focused exercise rests (H7).
  void _startRest() {
    final focus = _c.focusedExercise;
    if (focus == null) {
      startRestByHand(_rest);
    } else {
      startRestByHand(_rest, focus.restSeconds, focus.exercise.name);
    }
  }

  /// [skipConfirm]: the leave sheet's "Finish & save" was the confirmation.
  ///
  /// With nothing logged there is nothing to save: the workout is
  /// discarded without a question (roadmap P3 item 8). Otherwise the
  /// dialog says how many planned sets weren't logged; unlogged sets are
  /// never filled in for the lifter.
  Future<void> _finish({bool skipConfirm = false}) async {
    if (_closing) return;
    if (!_c.hasEntries) {
      await _close(save: false);
      return;
    }
    if (!skipConfirm) {
      final unit = context.read<SettingsController>().unit;
      final missed = _c.plannedSetsNotLogged;
      final totals =
          '${plural(_c.totalSets, 'set')}, ${formatCompact(unit.fromKg(_c.totalVolume))} ${unit.label} lifted in total.';
      final ok = await confirmDialog(
        context,
        title: 'Finish workout?',
        message: missed == 0
            ? totals
            : '${plural(missed, 'planned set')} not logged.\n$totals',
        confirmLabel: 'Finish',
        destructive: false,
      );
      if (!ok) return;
    }
    await _close(save: true);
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
      unawaited(nav.pushReplacement(WorkoutSummaryScreen.route(sessionId, plan: plan)));
    } else {
      nav.pop();
    }
  }

  Future<void> _onBack() async {
    if (_closing) return;
    // Nothing logged: leaving discards the workout without asking.
    if (!_c.hasEntries) {
      await _close(save: false);
      return;
    }
    final p = context.palette;
    final choice = await showGlassSheet<_ExitChoice>(
      context,
      builder: (ctx) => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('Leave workout?', style: Theme.of(ctx).textTheme.titleLarge),
          const SizedBox(height: 4),
          Text('Sets you\'ve logged are already saved.', style: ctx.secondaryText),
          const SizedBox(height: AppSpacing.xl),
          PrimaryButton(
            label: 'Finish & save',
            icon: Icons.check_rounded,
            onPressed: () => Navigator.pop(ctx, _ExitChoice.finish),
          ),
          const SizedBox(height: AppSpacing.md),
          GlassButton(
            label: 'Discard workout',
            icon: Icons.delete_outline_rounded,
            color: p.dangerText,
            expand: true,
            onPressed: () => Navigator.pop(ctx, _ExitChoice.discard),
          ),
          const SizedBox(height: AppSpacing.sm),
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text('Keep going', style: TextStyle(color: p.textSecondary)),
          ),
        ],
      ),
    );
    if (!mounted) return;
    switch (choice) {
      case _ExitChoice.finish:
        await _finish(skipConfirm: true);
      case _ExitChoice.discard:
        final ok = await confirmDialog(
          context,
          title: 'Discard this workout?',
          message: 'All sets logged in this session will be deleted.',
          confirmLabel: 'Discard',
        );
        if (ok) await _close(save: false);
      case null:
        break;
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
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop && !_closing) _onBack();
        },
        child: GlassScaffold(
          // While the workout is being saved nothing else responds, so
          // nothing new opens over a screen that is about to close.
          body: AbsorbPointer(
            absorbing: _closing,
            child: Column(
              children: [
                _Header(
                  onClose: _closing ? null : _onBack,
                  onFinish: _finish,
                  onStartRest: _startRest,
                  onDuration: () => showDurationSheet(context, _c),
                  finishing: _closing,
                ),
                Expanded(child: _ExerciseList(scroll: _scroll, onAddExercise: _addExercise)),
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
    required this.onClose,
    required this.onFinish,
    required this.onStartRest,
    required this.onDuration,
    required this.finishing,
  });

  /// Null while the workout is being saved.
  final VoidCallback? onClose;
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
      padding: const EdgeInsets.fromLTRB(AppSpacing.lg, AppSpacing.sm, AppSpacing.lg, AppSpacing.sm),
      child: Row(
        children: [
          GlassIconButton(icon: Icons.close_rounded, tooltip: 'Leave workout', onPressed: onClose),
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
          if (paused && (resting || hasFocus)) const SizedBox(height: AppSpacing.sm),
          if (resting) const _RestTimerPanel(),
          if (resting && hasFocus) const SizedBox(height: AppSpacing.sm),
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
            color: p.accent,
            backgroundColor: p.glassBorder,
          ),
        ),
        const SizedBox(height: AppSpacing.xs),
        Row(
          children: [
            SizedBox.square(
              dimension: 40,
              child: Stack(
                alignment: Alignment.center,
                children: [
                  CustomPaint(
                    size: const Size.square(40),
                    painter: _RingPainter(progress: rest.progress, track: p.glassBorder, color: p.accent),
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
                        style: AppType.numeral(30, color: p.accent)),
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
              border: Border.all(color: emphasized ? p.accent : p.controlBorder),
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
  const _ExerciseList({required this.scroll, required this.onAddExercise});
  final ScrollController scroll;
  final VoidCallback onAddExercise;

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
              builder: (_, selected, _) => SessionExerciseCard(item: selected.$1),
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
          GlassButton(
            label: 'Add exercise',
            icon: Icons.add_rounded,
            expand: true,
            onPressed: widget.onAddExercise,
          ),
        ],
      ],
    );
  }
}
