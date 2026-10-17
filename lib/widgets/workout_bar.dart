import 'dart:async';
import 'dart:math' as math;

import 'package:clock/clock.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:provider/provider.dart';

import '../db/repositories/session_repository.dart';
import '../models/workout_session.dart';
import '../screens/active_session_screen.dart' show workoutTitle, workoutTitleFor;
import '../screens/workout_launcher.dart';
import '../services/nudge_queue.dart';
import '../services/session_clock.dart';
import '../services/stats_service.dart';
import '../state/active_session_controller.dart';
import '../state/history_store.dart';
import '../state/live_workout.dart';
import '../state/rest_store.dart';
import '../state/rest_timer_controller.dart';
import '../state/routine_store.dart';
import '../state/settings_controller.dart';
import '../state/workout_hooks.dart';
import '../theme/app_palette.dart';
import '../theme/app_theme.dart';
import '../utils/date_grouping.dart';
import '../utils/units.dart';
import 'adaptive.dart';
import 'buttons.dart';
import 'common.dart';
import 'glass.dart';
import '../utils/set_format.dart' show formatClock;
import 'session/duration_sheet.dart' show TickingBuilder, spokenDuration;
import 'session_tile.dart' show sessionTitle;
import 'undo_snack.dart';
import '../l10n/l10n.dart';

/// The workout-in-progress bar (hevy-reference §1.4 and H11; owner
/// feedback, UX round 2: "when I start a workout and press the button on
/// the top left which closes the workout there is no continue"). Docked
/// above the tab bar on every tab while a workout is open but not on
/// screen: minimised in this run (kept in [LiveWorkout], its rest still
/// counting down), or left open when the app was closed
/// ([HistoryStore.inProgress], the newest first; the others follow once
/// it is finished or discarded).
///
/// It shows the workout's name, its honest time ticking (paused, or
/// paused while away past [SessionClock.awayLimit], as the workout will
/// count it when it opens), the rest left while one runs, and what is
/// saved: "3 sets saved", "No sets yet", or a set the lock screen took
/// while the app was closed (logged on resume, which says so). A workout
/// from an earlier day says when it started.
///
/// - A tap anywhere but the trailing button resumes it as it was left
///   ([resumeWorkout]: the same controller and rest when kept).
/// - The trailing button discards it: a glass sheet asks, then it goes
///   with Undo ([showUndoSnack], made real once the snackbar closes).
/// - The first minimise ever adds one line, [hint], until that workout is
///   opened again ([NudgeQueue.kWorkoutBarHint]); at large text it is said
///   once in a snackbar instead ([hintSnack]), and the details keep to one
///   line, so the bar stays two short lines.
/// - It shows once the workout screen has gone, never while its closing
///   animation still has it up (a tap then would open a second screen on
///   the same workout).
///
/// A workout another phone is logging (its writer isn't this phone,
/// [WorkoutHooks.isWrittenHere]) shows read-only instead: "In progress on
/// another phone", its sets so far and **Continue here**, which makes this
/// phone its writer (the other phone closes it at its next sync) and opens
/// it (money.md §3.6). It has no Resume and no Discard: nothing here
/// changes it until then.
///
/// It sits in the bottom bar's slot ([MainShell]), so the tab pages' list
/// ends, the floating button and snackbars keep clear of it. It is hidden
/// while the keyboard is up, and never on the workout screen (which covers
/// the tabs; a workout on screen isn't shown even under it). It comes and
/// goes with a short size and fade, none with reduced motion. 48 dp
/// targets; one screen-reader node to resume ("Workout in progress, Push
/// Day, 12 minutes"; "Double tap to resume"), one to discard.
class WorkoutInProgressBar extends StatefulWidget {
  const WorkoutInProgressBar({super.key, this.alone = false});

  /// Alone in the bottom bar's slot (beside the tablet's rail): it keeps
  /// clear of the home indicator itself, as the tab bar does.
  final bool alone;

  /// The bar, while it shows (for tests).
  static const barKey = ValueKey('workout-bar');

  /// The trailing Discard button (for tests).
  static const discardKey = ValueKey('workout-bar-discard');

  /// The details line: time, rest, sets saved (for tests).
  static const detailsKey = ValueKey('workout-bar-details');

  /// The first-time line under the bar's details.
  static const hint = 'Your workout keeps going. Tap to return.';

  /// The first-time line at large text, said once in a snackbar instead,
  /// so the bar keeps to two short lines.
  static const hintSnack = 'Your workout keeps going. Tap the bar to return.';

  @override
  State<WorkoutInProgressBar> createState() => _WorkoutInProgressBarState();
}

/// The open workout the bar shows: [controller] and its [rest] when it was
/// minimised in this run, else [stored], as History has it.
class _Shown {
  const _Shown.kept(ActiveSessionController this.controller, RestTimerController this.rest) : stored = null;
  const _Shown.stored(WorkoutSession this.stored)
      : controller = null,
        rest = null;

  final ActiveSessionController? controller;
  final RestTimerController? rest;
  final WorkoutSession? stored;

  /// The workout as it is now (a kept one's clock included).
  WorkoutSession get session => controller?.session ?? stored!;
  String get id => session.id;

  /// As the workout's header calls it: "Workout on Oct 3" for a past
  /// workout (H19), whose day a stored one has in its saved tables.
  String title(BuildContext context) {
    final c = controller;
    if (c != null) return workoutTitle(c);
    final s = stored!;
    final day = context.read<SettingsController>().sessionLayouts.load(s.id)?.loggedFor;
    return workoutTitleFor(sessionTitle(context, s), loggedFor: day, routine: s.routineId != null);
  }

  /// Every set saved, warm-ups too: what a resume brings back.
  int setCount(HistoryStore history) {
    final c = controller;
    return StatsService.loggedCount(c == null ? history.setsFor(id) : c.exercises.expand((e) => e.sets));
  }
}

class _WorkoutInProgressBarState extends State<WorkoutInProgressBar> {
  LiveWorkout? _live;
  late NudgeQueue _nudges;

  /// The kept workout its first-time line is on ([WorkoutInProgressBar.hint]).
  String? _hintFor;

  /// The kept workout the first-time snackbar was shown for, at large text
  /// ([WorkoutInProgressBar.hintSnack]).
  String? _hintSaidFor;

  @override
  void initState() {
    super.initState();
    _live = context.read<LiveWorkout?>()?..changes.addListener(_onLive);
    _nudges = context.read<SettingsController>().nudges;
  }

  @override
  void dispose() {
    _live?.changes.removeListener(_onLive);
    super.dispose();
  }

  /// A workout kept, opened, ended or discarded. A workout screen opening
  /// or closing says so mid-frame, so the bar rebuilds after it.
  void _onLive() {
    if (!mounted) return;
    if (SchedulerBinding.instance.schedulerPhase == SchedulerPhase.persistentCallbacks) {
      SchedulerBinding.instance.addPostFrameCallback((_) {
        if (mounted) setState(() {});
      });
    } else {
      setState(() {});
    }
  }

  _Shown? _pick(LiveWorkout live, HistoryStore history) => _pickShown(live, history);

  /// Whether [shown] carries the first-time line: the first workout ever
  /// minimised, until it leaves the bar. At [large] text the bar keeps to
  /// two short lines, so the line is said once in a snackbar instead.
  bool _hint(_Shown? shown, {required bool large}) {
    if (shown == null || shown.controller == null) {
      _hintFor = null;
      return false;
    }
    if (_hintFor == shown.id) return true;
    _hintFor = null;
    if (_nudges.workoutBarHintShown || _hintSaidFor == shown.id) return false;
    if (large) {
      _hintSaidFor = shown.id;
    } else {
      _hintFor = shown.id;
    }
    SchedulerBinding.instance.addPostFrameCallback((_) {
      if (large && mounted) showSnack(context, tr(WorkoutInProgressBar.hintSnack));
      unawaited(_nudges
          .markWorkoutBarHintShown()
          .catchError((Object e) => debugPrint('Couldn\'t note the workout bar\'s hint: $e')));
    });
    return !large;
  }

  @override
  Widget build(BuildContext context) {
    final history = context.watch<HistoryStore>();
    // Renaming the routine renames the workout.
    context.watch<RoutineStore>();
    final live = _live;
    final shown = live == null ? null : _pick(live, history);
    final typing = MediaQuery.viewInsetsOf(context).bottom > 0;
    // Out of sight while typing, the first-time line stays where it was.
    final hint = !typing && _hint(shown, large: isLargeText(context));
    // Nothing to show. Beside the rail the slot still keeps the system
    // inset (the home indicator, Android's buttons), so the tab pages'
    // list ends (`navClearance`) and the floating button clear it, as they
    // would with no bottom bar at all.
    Widget child = widget.alone
        ? const SafeArea(
            key: ValueKey('none'),
            top: false,
            left: false,
            right: false,
            child: SizedBox(width: double.infinity),
          )
        : const SizedBox(width: double.infinity, key: ValueKey('none'));
    if (shown != null && !typing) {
      child = _Bar(key: ValueKey(shown.id), shown: shown, hint: hint, alone: widget.alone);
    }
    final still = MediaQuery.disableAnimationsOf(context);
    return AnimatedSwitcher(
      duration: still ? Duration.zero : const Duration(milliseconds: 220),
      switchInCurve: Curves.easeOutCubic,
      switchOutCurve: Curves.easeInCubic,
      transitionBuilder: (child, animation) => SizeTransition(
        sizeFactor: animation,
        alignment: Alignment.bottomCenter,
        child: FadeTransition(opacity: animation, child: child),
      ),
      layoutBuilder: (current, previous) => Stack(
        alignment: Alignment.bottomCenter,
        children: [...previous, ?current],
      ),
      child: child,
    );
  }
}

/// What the bar is for now, if anything: the workout kept, else the newest
/// one left open that isn't on screen. Neither while its discard can still
/// be undone, nor while its screen is still closing (the minimise's
/// animation): the bar shows once it is gone, so a tap can't open a second
/// screen on the workout. A Start asks about the same one
/// ([workoutOnBar]), so the two always agree on what is open.
_Shown? _pickShown(LiveWorkout live, HistoryStore history) {
  final hidden = live.discarding;
  final kept = live.kept;
  final rest = live.keptRest;
  final keptId = kept?.session.id;
  final onScreen = live.onScreenId;
  if (kept != null && rest != null && !hidden.contains(keptId) && keptId != onScreen) {
    return _Shown.kept(kept, rest);
  }
  for (final s in history.inProgress) {
    if (s.id != keptId && s.id != onScreen && !hidden.contains(s.id)) return _Shown.stored(s);
  }
  return null;
}

/// The open workout a Start asks about first ([startWorkout]): the one the
/// bar shows, named and counted as there, unless another phone is logging
/// it (that one never stops a Start). Null when there is none.
({WorkoutSession session, String title, int sets})? workoutOnBar(BuildContext context) {
  final live = context.read<LiveWorkout?>();
  if (live == null) return null;
  final history = context.read<HistoryStore>();
  final shown = _pickShown(live, history);
  if (shown == null) return null;
  if (shown.controller == null && !_hooksOf(context).isWrittenHere(shown.session)) return null;
  return (session: shown.session, title: shown.title(context), sets: shown.setCount(history));
}

/// What the bar says is saved: "3 sets saved", "No sets yet".
String savedLabel(int sets) => sets == 0 ? tr('No sets yet') : tr('{0} saved', [plural(sets, 'set')]);

/// "Started yesterday", "Started Mon": a workout from an earlier day says
/// when it began (by the calendar, not by a word compared in English).
String? startedLabel(DateTime date, DateTime now) {
  final days = calendarDaysBetween(date, now);
  if (days == 0) return null;
  return tr('Started {0}', [days == 1 ? tr('yesterday') : relativeDay(date, now: now)]);
}

/// The bar for [shown]: rebuilt every second (the clock), and as the kept
/// workout and its rest change.
class _Bar extends StatelessWidget {
  const _Bar({super.key, required this.shown, required this.hint, required this.alone});

  final _Shown shown;
  final bool hint;
  final bool alone;

  @override
  Widget build(BuildContext context) {
    final c = shown.controller;
    final rest = shown.rest;
    // Named once per change, not per tick (a stored workout's saved tables
    // are read for it).
    final title = shown.title(context);
    Widget ticking() => TickingBuilder(builder: (context) => _BarBody(shown: shown, title: title, hint: hint));
    // Each listened to as itself, never through a merge made per build: a
    // bar on its way out keeps the workout it showed, which may be ended
    // (disposed) by then, and must not subscribe to it again.
    final body = c == null || rest == null
        ? ticking()
        : ListenableBuilder(
            listenable: c,
            builder: (context, _) => ListenableBuilder(listenable: rest, builder: (context, _) => ticking()),
          );
    final bar = Padding(
      padding: EdgeInsets.fromLTRB(AppSpacing.gutter, AppSpacing.xs, AppSpacing.gutter, alone ? AppSpacing.xs : 0),
      child: Center(
        heightFactor: 1,
        // As wide as the tab bar under it.
        child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 520), child: body),
      ),
    );
    return SafeArea(
      top: false,
      bottom: alone,
      minimum: alone ? const EdgeInsets.only(bottom: AppSpacing.sm) : EdgeInsets.zero,
      child: bar,
    );
  }
}

class _BarBody extends StatelessWidget {
  const _BarBody({required this.shown, required this.title, required this.hint});

  final _Shown shown;

  /// The workout's name ([_Shown.title]).
  final String title;
  final bool hint;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final history = context.watch<HistoryStore>();
    final large = isLargeText(context);
    final now = clock.now();
    final session = shown.session;

    // The honest time, as the workout will count it once it opens: a gap
    // past the away limit since anything happened is left out then, so
    // the clock stops here too.
    final timing = SessionClock.of(session);
    final away = timing.awayGap(now);
    final paused = timing.isPaused || away > Duration.zero;
    final seconds = math.max(0, timing.activeSeconds(now) - away.inSeconds);

    final rest = shown.rest;
    final resting = rest != null && !paused && rest.isRunning && !rest.isPaused;
    final restOver = rest != null && !paused && rest.isOvertime;

    if (shown.controller == null && !_hooksOf(context).isWrittenHere(session)) {
      return _ElsewhereBody(session: session, title: title, sets: shown.setCount(history));
    }

    final lockScreenSet = shown.controller == null && history.awaitsLockScreenSet(shown.id);
    final sets = shown.setCount(history);
    final saved = lockScreenSet ? tr('Set from the lock screen waiting') : savedLabel(sets);
    final started = startedLabel(session.date, now);

    final spoken = [
      tr('Workout in progress, {0}, {1}', [title, _spokenMinutes(seconds)]),
      if (paused) tr('paused'),
      if (resting) tr('resting, {0} left', [spokenDuration(rest.remainingSeconds)]),
      if (restOver) tr('rest over'),
      if (lockScreenSet) tr('Your set from the lock screen is logged when you resume') else saved.toLowerCase(),
      ?started?.toLowerCase(),
    ].join(listComma);
    final label = hint ? '$spoken. ${tr(WorkoutInProgressBar.hint)}' : spoken;

    final secondary = TextStyle(color: p.textSecondary, fontSize: 13);
    final details = Text.rich(
      key: WorkoutInProgressBar.detailsKey,
      TextSpan(
        style: secondary,
        children: [
          TextSpan(
            text: paused ? tr('Paused {0}', [formatDuration(seconds)]) : formatDuration(seconds),
            style: TextStyle(
              color: paused ? p.accentText : p.textSecondary,
              fontWeight: paused ? FontWeight.w700 : null,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
          if (resting)
            TextSpan(
              text: tr(' · Rest {0}', [formatClock(rest.remainingSeconds)]),
              style: TextStyle(
                  color: p.accentText,
                  fontWeight: FontWeight.w700,
                  fontFeatures: const [FontFeature.tabularFigures()]),
            ),
          if (restOver)
            TextSpan(text: tr(' · Rest over'), style: TextStyle(color: p.successText, fontWeight: FontWeight.w700)),
          // At large text one short line: the time, then the rest while
          // there is one, else what is saved (all of it is read out).
          if (!large || !(resting || restOver)) TextSpan(text: ' · $saved'),
          if (started != null && !large) TextSpan(text: ' · $started'),
        ],
      ),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
    );
    // The chevron-down minimised it; up brings it back. At large text the
    // word goes (the bar is read as "resume"), so the name keeps its room
    // and the bar stays two short lines.
    final resume = large
        ? Icon(Icons.keyboard_arrow_up_rounded, color: p.accentText, size: 28)
        : Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(tr('Resume'), style: TextStyle(color: p.accentText, fontWeight: FontWeight.w700, fontSize: 14)),
              Icon(Icons.keyboard_arrow_up_rounded, color: p.accentText, size: 20),
            ],
          );
    final content = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: p.textPrimary, fontWeight: FontWeight.w700, fontSize: 16),
              ),
            ),
            const SizedBox(width: AppSpacing.sm),
            resume,
          ],
        ),
        const SizedBox(height: 2),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsetsDirectional.only(top: 2, end: 4),
              // The accent's text shade: 3:1 and more on chalk too.
              child: Icon(paused ? Icons.pause_circle_filled_rounded : Icons.timer_outlined,
                  size: 14, color: p.accentText),
            ),
            Flexible(child: details),
          ],
        ),
        if (hint)
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Text(
              tr(WorkoutInProgressBar.hint),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: p.accentText, fontWeight: FontWeight.w600, fontSize: 12.5),
            ),
          ),
      ],
    );

    void open() => unawaited(resumeWorkout(context, shown.session));
    final br = BorderRadius.circular(AppRadii.lg);
    return DecoratedBox(
      key: WorkoutInProgressBar.barKey,
      decoration: BoxDecoration(
        borderRadius: br,
        boxShadow: p.floatShadow,
      ),
      child: ClipRRect(
        borderRadius: br,
        child: BackdropFilter(
          filter: glassFilter(blur: 26, saturation: 1.9),
          child: DecoratedBox(
            // As a sheet's glass: nearly opaque, so its text reads over
            // whatever scrolls under it.
            decoration: BoxDecoration(
              color: Color.alphaBlend(p.glassFill, p.base).withValues(alpha: 0.92),
              borderRadius: br,
              // The accent's text shade on chalk, where the yellow fades.
              border: Border.all(color: p.selectionEdge.withValues(alpha: 0.7)),
            ),
            child: Material(
              type: MaterialType.transparency,
              child: Row(
                children: [
                  Expanded(
                    child: Semantics(
                      container: true,
                      button: true,
                      label: label,
                      // VoiceOver reads the hint; TalkBack says "Double tap
                      // to resume" from the tap's own hint.
                      hint: AppPlatform.isIOS ? tr('Double tap to resume') : null,
                      onTapHint: tr('resume'),
                      onTap: open,
                      excludeSemantics: true,
                      child: InkWell(
                        onTap: open,
                        borderRadius: br,
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(minHeight: 56),
                          child: Padding(
                            padding: const EdgeInsetsDirectional.fromSTEB(
                                AppSpacing.lg, AppSpacing.sm, AppSpacing.xs, AppSpacing.sm),
                            child: Align(alignment: AlignmentDirectional.centerStart, heightFactor: 1, child: content),
                          ),
                        ),
                      ),
                    ),
                  ),
                  GlassIconButton(
                    key: WorkoutInProgressBar.discardKey,
                    icon: AppIcons.delete,
                    tooltip: tr('Discard workout'),
                    color: p.dangerText,
                    size: 40,
                    onPressed: () => _discard(context, shown),
                  ),
                  const SizedBox(width: AppSpacing.xs),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Sync's hooks, or none without sync (tests, a phone where it never
/// starts).
WorkoutHooks _hooksOf(BuildContext context) {
  try {
    return Provider.of<WorkoutHooks>(context, listen: false);
  } on ProviderNotFoundException {
    return WorkoutHooks.none;
  }
}

/// The bar for another phone's workout in progress: its name, "In progress
/// on another phone" with its sets so far, and Continue here.
class _ElsewhereBody extends StatelessWidget {
  const _ElsewhereBody({required this.session, required this.title, required this.sets});

  final WorkoutSession session;
  final String title;
  final int sets;

  Future<void> _continueHere(BuildContext context) async {
    final history = context.read<HistoryStore>();
    final hooks = _hooksOf(context);
    final ok = await confirmDialog(
      context,
      title: tr('Continue here?'),
      message: tr('This phone takes over the workout. The other phone closes it the next time it syncs, and its sets are kept.'),
      confirmLabel: tr('Continue here'),
      destructive: false,
    );
    if (!ok || !context.mounted) return;
    try {
      await hooks.continueHere(session.id);
      await history.applyFinished(session.id);
    } catch (e) {
      debugPrint('Continue here failed: $e');
      if (context.mounted) showSnack(context, tr('Couldn\'t take over the workout. Try again.'));
      return;
    }
    final now = history.sessionById(session.id);
    if (now != null && context.mounted) await resumeWorkout(context, now);
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final secondary = TextStyle(color: p.textSecondary, fontSize: 13);
    final br = BorderRadius.circular(AppRadii.lg);
    return DecoratedBox(
      key: WorkoutInProgressBar.barKey,
      decoration: BoxDecoration(
        borderRadius: br,
        boxShadow: p.floatShadow,
      ),
      child: ClipRRect(
        borderRadius: br,
        child: BackdropFilter(
          filter: glassFilter(blur: 26, saturation: 1.9),
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: Color.alphaBlend(p.glassFill, p.base).withValues(alpha: 0.92),
              borderRadius: br,
              border: Border.all(color: p.glassBorder),
            ),
            child: Padding(
              padding: const EdgeInsetsDirectional.fromSTEB(AppSpacing.lg, AppSpacing.sm, AppSpacing.sm, AppSpacing.sm),
              child: Row(
                children: [
                  Expanded(
                    child: Semantics(
                      container: true,
                      label: tr('Workout in progress on another phone, {0}, {1} so far', [title, plural(sets, 'set')]),
                      excludeSemantics: true,
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(color: p.textPrimary, fontWeight: FontWeight.w700, fontSize: 16)),
                          const SizedBox(height: 2),
                          Row(
                            children: [
                              Padding(
                                padding: const EdgeInsetsDirectional.only(end: 4),
                                child: Icon(Icons.devices_rounded, size: 14, color: p.textSecondary),
                              ),
                              Flexible(
                                child: Text(tr('In progress on another phone'),
                                    maxLines: 1, overflow: TextOverflow.ellipsis, style: secondary),
                              ),
                              Flexible(
                                child: Text(tr(' · {0} so far', [plural(sets, 'set')]),
                                    maxLines: 1, overflow: TextOverflow.ellipsis, style: secondary),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(width: AppSpacing.sm),
                  GlassButton(label: tr('Continue here'), height: 44, onPressed: () => _continueHere(context)),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// [seconds] to the minute, as the bar is read: "12 minutes", "1 hour 5
/// minutes", "under a minute".
String _spokenMinutes(int seconds) =>
    seconds < 60 ? tr('under a minute') : spokenDuration(seconds - seconds % 60);

/// The bar's Discard: [DiscardWorkoutSheet] asks, then
/// [discardOpenWorkoutIn].
Future<void> _discard(BuildContext context, _Shown shown) async {
  final history = context.read<HistoryStore>();
  final title = shown.title(context);
  final ok = await showGlassSheet<bool>(
    context,
    builder: (_) => DiscardWorkoutSheet(title: title, sets: shown.setCount(history)),
  );
  if (ok != true || !context.mounted) return;
  discardOpenWorkoutIn(context, shown.id, title: title);
}

/// The bar's discard once it is answered (its sheet, or a Start's "Discard
/// and start"): [discardOpenWorkout], with what it needs read from
/// [context] now.
void discardOpenWorkoutIn(BuildContext context, String id, {required String title}) => discardOpenWorkout(
      live: context.read<LiveWorkout>(),
      history: context.read<HistoryStore>(),
      repo: context.read<SessionRepository>(),
      settings: context.read<SettingsController>(),
      alerts: context.read<RestAlerts>(),
      messenger: ScaffoldMessenger.of(context),
      id: id,
      title: title,
    );

/// Discards open workout [id] (the bar's Discard, and the workout list's
/// once it has gone back to the tabs): it leaves the bar at once with Undo,
/// and is deleted (its sets, tables, rest edits and rest with it) once the
/// snackbar closes without Undo. Its rest stops counting meanwhile, so no
/// alert goes off for a workout on its way out; Undo starts it again. If
/// the app is closed first the workout is still open, never lost: the bar
/// shows it again. What it needs is read before, as the screen asking may
/// be gone by then.
void discardOpenWorkout({
  required LiveWorkout live,
  required HistoryStore history,
  required SessionRepository repo,
  required SettingsController settings,
  required RestAlerts alerts,
  required ScaffoldMessengerState messenger,
  required String id,
  required String title,
}) {
  // Still open? (An erase or a restore may have ended it meanwhile.)
  final kept = live.kept;
  final isKept = kept != null && kept.session.id == id;
  if (!isKept && !history.inProgress.any((s) => s.id == id)) return;

  live.setDiscarding(id, on: true);
  final rest = isKept ? live.keptRest : null;
  final heldRest = rest != null && rest.isRunning && !rest.isPaused;
  if (heldRest) rest.pause();
  void restore() {
    live.setDiscarding(id, on: false);
    if (heldRest && identical(live.keptRest, rest)) rest.resume();
  }

  showUndoSnack(
    messenger,
    tr('Discarded {0}.', [title]),
    undo: restore,
    commit: () async {
      final now = live.kept;
      final inMemory = now != null && now.session.id == id;
      try {
        if (inMemory) {
          // Its writes settle first; its tables and rest edits go too.
          await now.discard();
        } else {
          await repo.deleteSession(id);
        }
      } catch (e) {
        // Still there: shown again, to try again.
        debugPrint('Workout $id not discarded: $e');
        restore();
        messenger
          ..hideCurrentSnackBar()
          ..showSnackBar(SnackBar(content: Text(tr('Couldn\'t discard the workout. Try again.'))));
        return;
      }
      // Gone from the database: gone from the app at once, whatever the
      // tidying below does.
      if (inMemory) live.end();
      history.applyDelete(id);
      live.setDiscarding(id, on: false);
      if (inMemory) return;
      // What a workout not in memory leaves in the preferences. Each is
      // tidied on its own; one left behind is never read again (nothing
      // opens a workout that is gone) and launch's rest check drops a rest
      // whose workout isn't open.
      await _tidy('tables', () => settings.sessionLayouts.clear(id));
      await _tidy(tr('rest edits'), () => settings.rest.clearSessionPlan(id));
      // A rest an earlier run left for it, whose alarm launch kept.
      await _tidy('rest', () async {
        if (settings.rest.loadSnapshot()?.sessionId == id) {
          await stopRest(alerts: alerts, store: settings.rest);
        }
      });
    },
  );
}

/// Runs one of a discard's tidy-ups, saying in the log if it failed.
Future<void> _tidy(String what, Future<void> Function() step) async {
  try {
    await step();
  } catch (e) {
    debugPrint('Couldn\'t clear a discarded workout\'s $what: $e');
  }
}

/// Discard's question, in a glass sheet with its X: pops true to discard.
class DiscardWorkoutSheet extends StatelessWidget {
  const DiscardWorkoutSheet({super.key, required this.title, required this.sets});

  final String title;

  /// Sets saved (warm-ups too).
  final int sets;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(tr('Discard {0}?', [title]), style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: AppSpacing.xs),
          Text(
            sets == 0 ? tr('Nothing is logged in it yet.') : tr('Its {0} will be deleted.', [plural(sets, 'logged set')]),
            style: context.secondaryText,
          ),
          const SizedBox(height: AppSpacing.lg),
          GlassButton(
            label: tr('Discard workout'),
            icon: AppIcons.delete,
            color: p.dangerText,
            expand: true,
            onPressed: () => Navigator.of(context).pop(true),
          ),
          const SizedBox(height: AppSpacing.xs),
          Center(
            child: AdaptiveTextButton(
              label: tr('Cancel'),
              onPressed: () => Navigator.of(context).pop(),
            ),
          ),
        ],
      ),
    );
  }
}

/// What a Start does about a workout still open ([StillOpenSheet]).
enum StillOpenChoice { resume, startAnyway, discardAndStart }

/// A Start while a workout is open (Hevy and Strong ask too): Resume it,
/// start the new one anyway (the open one stays in the bar, as before), or
/// discard it and start. Finishing is the workout's own screen's (its
/// summary, its routine changes), so Resume covers that.
class StillOpenSheet extends StatelessWidget {
  const StillOpenSheet({
    super.key,
    required this.title,
    required this.sets,
    required this.started,
    required this.startLabel,
  });

  /// The open workout, as the bar names it.
  final String title;

  /// Sets saved in it, warm-ups too.
  final int sets;

  /// When it began, once that isn't today ([startedLabel]).
  final String? started;

  /// The new workout's button: "Start Legs anyway", "Start a new Push".
  final String startLabel;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(tr('{0} is still open', [title]), style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: AppSpacing.xs),
          // In the bar's words.
          Text([savedLabel(sets), ?started].join(' · '), style: context.secondaryText),
          const SizedBox(height: AppSpacing.lg),
          PrimaryButton(
            label: tr('Resume {0}', [title]),
            icon: Icons.keyboard_arrow_up_rounded,
            onPressed: () => Navigator.of(context).pop(StillOpenChoice.resume),
          ),
          const SizedBox(height: AppSpacing.sm),
          GlassButton(
            label: startLabel,
            icon: Icons.play_arrow_rounded,
            expand: true,
            onPressed: () => Navigator.of(context).pop(StillOpenChoice.startAnyway),
          ),
          const SizedBox(height: AppSpacing.xs),
          Text(tr('{0} stays open in the bar.', [title]), style: context.secondaryText, textAlign: TextAlign.center),
          const SizedBox(height: AppSpacing.md),
          GlassButton(
            label: tr('Discard {0} and start', [title]),
            icon: AppIcons.delete,
            color: p.dangerText,
            expand: true,
            onPressed: () => Navigator.of(context).pop(StillOpenChoice.discardAndStart),
          ),
          const SizedBox(height: AppSpacing.xs),
          Center(
            child: AdaptiveTextButton(
              label: tr('Cancel'),
              onPressed: () => Navigator.of(context).pop(),
            ),
          ),
        ],
      ),
    );
  }
}
