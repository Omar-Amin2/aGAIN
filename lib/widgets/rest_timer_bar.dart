import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../config/rest_limits.dart';
import '../models/feature.dart';
import '../services/rest_resolver.dart';
import '../state/active_session_controller.dart';
import '../state/rest_timer_controller.dart';
import '../state/settings_controller.dart';
import '../theme/app_palette.dart';
import '../theme/app_theme.dart';
import '../utils/units.dart';
import 'common.dart';
import 'feature_gate.dart';
import 'rest_plan_strip.dart';
import 'press_scale.dart';
import 'session/duration_sheet.dart' show spokenDuration;
import 'session/rest_sheet.dart' show showSessionRestSheet;
import 'session/set_labels.dart';
import 'undo_snack.dart' show kUndoDuration;
import '../l10n/l10n.dart';

/// What the rest panel above the set dock shows (roadmap §3.9, with
/// hevy-reference H7: nothing while idle, and with rest timers off nothing
/// but the header's ⏱).
enum RestBarState {
  /// Not resting, nothing to say: no panel. The header's ⏱ starts a rest
  /// (with timers off too: H7's "header ⏱ only").
  hidden,

  /// Counting down: the time left, what comes next, −15 / +15 / Skip, and
  /// "Keep 1:45" after an adjustment, under a progress line along the
  /// panel's top edge.
  running,

  /// Past zero: "+0:12" counting up over "Go · Bench set 3", and Done. It
  /// clears on the next set, or after [RestLimits.overtimeCap].
  overtime,

  /// The last planned set is in: "All sets done" and Finish.
  workoutDone,
}

/// The header's ⏱ while a rest counts down: the rest picker for this rest
/// only, from its length now. Set to another value, the rest is that long
/// from when it started ([RestTimerController.retime]); the panel then offers
/// "Keep" to put it in the plan, as after −15 / +15 (Intermediate and
/// Advanced; a Beginner's change is this rest's only, as their ±15 is).
Future<void> changeThisRest(BuildContext context, RestTimerController rest) async {
  final pick = await showRestPicker(
    context,
    title: tr('This rest'),
    subtitle: tr('Only this rest.'),
    seconds: rest.totalSeconds,
  );
  final seconds = pick?.seconds;
  if (seconds == null || seconds == rest.totalSeconds || !rest.isRunning) return;
  rest.retime(seconds);
}

/// The panel's state, from the rest's [phase] and the workout: the rest
/// under way wins, then "All sets done".
RestBarState restBarState({required RestPhase phase, required bool workoutComplete}) => switch (phase) {
      RestPhase.running => RestBarState.running,
      RestPhase.overtime => RestBarState.overtime,
      RestPhase.idle when workoutComplete => RestBarState.workoutDone,
      RestPhase.idle => RestBarState.hidden,
    };

/// The rest panel (roadmap §3.9, H7), in the glass at the bottom of the
/// workout, right above the set dock: it is there only for [state] other
/// than [RestBarState.hidden]. At least [minHeight] tall and growing with
/// the text; never animated in size (no `AnimatedSize`), and the list's
/// bottom padding is the glass's real height, so nothing in the list moves
/// when it comes and goes. While counting down, the glass draws a
/// [edgeLineHeight] progress line over its top edge ([edgeLineKey]), so the
/// line spans the glass and takes no height.
///
/// [compact] is Hevy's one-line form of a rest (`−15 · 02:11 · +15 ·
/// Skip`, 48 dp), for when a text keyboard is up or the lifter chose
/// "Compact rest bar" (`settings.compactRestBar`). "All sets done" isn't a
/// rest, so it keeps its form.
class RestTimerBar extends StatelessWidget {
  const RestTimerBar({
    super.key,
    required this.state,
    this.onFinish,
    this.compact = false,
  });

  final RestBarState state;

  /// "All sets done"'s Finish: the header's.
  /// Null while the set dock shows its own "Finish workout": the panel
  /// then only says so (owner, 12 Oct).
  final VoidCallback? onFinish;
  final bool compact;

  static const minHeight = 64.0;

  /// The progress line along the panel's top edge (H7: 3 dp, accent).
  static const edgeLineHeight = 3.0;

  /// For finding each form in tests.
  static const runningKey = ValueKey('rest-bar-running');
  static const overtimeKey = ValueKey('rest-bar-overtime');
  static const workoutDoneKey = ValueKey('rest-bar-workout-done');
  static const compactKey = ValueKey('rest-bar-compact');
  static const edgeLineKey = ValueKey('rest-bar-edge-line');

  /// Whether [state] is a rest under way: the states [compact] changes.
  static bool isRest(RestBarState state) => state == RestBarState.running || state == RestBarState.overtime;

  @override
  Widget build(BuildContext context) {
    if (state == RestBarState.hidden) return const SizedBox.shrink();
    if (compact && isRest(state)) return const _CompactRest(key: compactKey);
    final Widget child = switch (state) {
      RestBarState.running => const _Running(key: runningKey),
      RestBarState.overtime => const _Overtime(key: overtimeKey),
      _ => _WorkoutDone(key: workoutDoneKey, onFinish: onFinish),
    };
    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: minHeight),
      child: Padding(
        // The countdown and its line take 55 dp of the 64.
        padding: EdgeInsets.symmetric(vertical: isRest(state) ? AppSpacing.xs : AppSpacing.sm),
        child: Center(heightFactor: 1, child: child),
      ),
    );
  }
}

/// Whether the text is large enough that the panel's buttons go on a line
/// of their own below the time.
bool _stacked(BuildContext context) => MediaQuery.textScalerOf(context).scale(10) > 13.5;

/// "Back Squat set 2": the set the dock is on, for "Go · …".
String? _upNext(ActiveSessionController c) {
  final f = c.focusedExercise;
  if (f == null || c.workoutComplete) return null;
  return '${f.exercise.displayName} ${rowName(f, c.currentRowOf(f))}';
}

/// The countdown's size (H7's `numeral(40)`), the same past zero, so the
/// time stays where it was when it turns green.
const _timeSize = 40.0;

class _Running extends StatelessWidget {
  const _Running({super.key});

  /// The rules whose field "Keep" can write (`keepAdjusted`).
  static bool _keepable(RestDecision? d) => switch (d?.source) {
        RestSource.setOverride => d!.setIndex != null,
        RestSource.exerciseDefault || RestSource.beforeNext || RestSource.warmup => true,
        _ => false,
      };

  void _keep(BuildContext context, RestTimerController rest) {
    final c = context.read<ActiveSessionController>();
    final subject = rest.subject;
    final decision = rest.decision;
    if (subject is! SessionExercise || decision == null) return;
    final message = c.keepAdjusted(subject, decision, rest.totalSeconds);
    if (message == null) return;
    rest.markKept();
    showSnack(context, message);
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final rest = context.watch<RestTimerController>();
    final unit = context.select<SettingsController, WeightUnit>((s) => s.workoutUnit);
    // Side by side, as the dock below logs it.
    final next = context.select<ActiveSessionController, String?>((c) => c.nextUpLabel(unit, perSide: true));
    // On screen, the exercise's name only when the next set is another
    // exercise's: the room beside the buttons is short, and the set and its
    // load are what changes between sets of one exercise. A screen reader
    // gets it all.
    final shown = context.select<ActiveSessionController, String?>(
        (c) => c.nextUpLabel(unit, withExercise: !identical(c.focusedExercise, rest.subject), perSide: true));
    final subject = rest.subject;
    final canKeep = rest.adjusted &&
        _keepable(rest.decision) &&
        subject is SessionExercise &&
        // Beginners have no rest controls to keep it in (roadmap §3.14):
        // their ±15 changes this rest only.
        context.feature(Feature.restControls);
    final left = rest.remainingSeconds;
    final idleCaption = rest.title == null ? tr('Resting') : tr('Rest after {0}', [rest.title]);
    final caption = shown != null ? tr('Next: {0}', [shown]) : idleCaption;
    final spokenCaption = next != null ? tr('Next: {0}', [next]) : idleCaption;
    final kept = tr('Keep {0}', [restText(rest.totalSeconds)]);

    // A node of its own, so a screen reader still has the countdown when
    // "Keep" (a button around it) is offered.
    final time = Semantics(
      container: true,
      label: tr('Resting, {0} left. {1}', [spokenRest(left), spokenCaption]),
      excludeSemantics: true,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: AlignmentDirectional.centerStart,
            child: Text(formatDuration(left), maxLines: 1, style: AppType.numeral(_timeSize, color: p.accentLarge)),
          ),
          if (!canKeep)
            Text(caption,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: p.textSecondary, fontSize: 12, height: 1.2)),
        ],
      ),
    );
    // "Keep 1:45" takes the caption's line, so the panel keeps its height;
    // the whole block is its 48 dp target.
    final Widget middle = !canKeep
        ? time
        : Semantics(
            container: true,
            button: true,
            label: tr('{0} for this workout', [kept]),
            onTap: () => _keep(context, rest),
            child: InkWell(
              onTap: () => _keep(context, rest),
              excludeFromSemantics: true,
              borderRadius: BorderRadius.circular(AppRadii.sm),
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 48),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    time,
                    ExcludeSemantics(
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.push_pin_outlined, size: 14, color: p.accentText),
                          const SizedBox(width: 3),
                          Flexible(
                            child: Text(kept,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                    color: p.accentText,
                                    fontWeight: FontWeight.w700,
                                    fontSize: 12.5,
                                    height: 1.2)),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );

    final buttons = [
      RestBarButton(
        label: '−${RestLimits.step}',
        semanticLabel: tr('{0} seconds less rest', [RestLimits.step]),
        onTap: () => _minus15(rest),
        ltr: true,
      ),
      RestBarButton(
        label: '+${RestLimits.step}',
        semanticLabel: tr('{0} seconds more rest', [RestLimits.step]),
        onTap: () => rest.adjust(RestLimits.step),
        ltr: true,
      ),
      RestBarButton(
          label: tr('Skip'), semanticLabel: tr('Skip rest'), onTap: () => _skipByHand(rest)),
    ];
    // Apart enough that a thumb on +15 doesn't catch Skip, the widest gap
    // before it (Skip has an Undo too: RestSkippedLine).
    double gapBefore(RestBarButton b) => b == buttons.last ? AppSpacing.md : AppSpacing.sm;
    if (_stacked(context)) {
      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          middle,
          const SizedBox(height: AppSpacing.xs),
          Row(children: [
            for (final b in buttons) ...[
              if (b != buttons.first) SizedBox(width: gapBefore(b)),
              Expanded(child: b),
            ],
          ]),
        ],
      );
    }
    return Row(
      children: [
        Expanded(child: middle),
        const SizedBox(width: AppSpacing.xs),
        for (final b in buttons) ...[
          if (b != buttons.first) SizedBox(width: gapBefore(b)),
          b,
        ],
      ],
    );
  }
}

class _Overtime extends StatelessWidget {
  const _Overtime({super.key});

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final rest = context.watch<RestTimerController>();
    final up = context.select<ActiveSessionController, String?>(_upNext);
    final over = rest.overtimeSeconds;
    final go = up == null ? tr('Go') : tr('Go · {0}', [up]);
    final text = Semantics(
      label: tr('Rest over {0} ago. {1}', [spokenRest(over), go]),
      excludeSemantics: true,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: AlignmentDirectional.centerStart,
            // Left to right in Arabic too, or the sign lands after the time.
            child: Text('+${formatDuration(over)}',
                maxLines: 1,
                textDirection: TextDirection.ltr,
                style: AppType.numeral(_timeSize, color: p.successText)),
          ),
          // One line, so the panel keeps its height in every state.
          Text(go,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: p.successText, fontWeight: FontWeight.w700, fontSize: 12.5, height: 1.2)),
        ],
      ),
    );
    return Row(
      children: [
        Expanded(child: text),
        const SizedBox(width: AppSpacing.xs),
        RestBarButton(label: tr('Done'), semanticLabel: tr('Done resting'), onTap: rest.skip, emphasized: true),
      ],
    );
  }
}

class _WorkoutDone extends StatelessWidget {
  const _WorkoutDone({super.key, this.onFinish});
  final VoidCallback? onFinish;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final text = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(tr('All sets done'),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(color: p.textPrimary, fontWeight: FontWeight.w700, fontSize: 16)),
        Text(onFinish == null ? tr('Finish below when you\'re ready.') : tr('Finish when you\'re ready.'),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(color: p.textSecondary, fontSize: 12.5, height: 1.2)),
      ],
    );
    final glyph = SizedBox.square(dimension: 44, child: Icon(Icons.check_circle_rounded, color: p.success, size: 28));
    final onTap = onFinish;
    if (onTap == null) {
      return Row(children: [glyph, const SizedBox(width: AppSpacing.sm), Expanded(child: text)]);
    }
    final finish = RestBarButton(label: tr('Finish'), semanticLabel: tr('Finish workout'), onTap: onTap, emphasized: true);
    if (_stacked(context)) {
      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(children: [glyph, const SizedBox(width: AppSpacing.md), Expanded(child: text)]),
          const SizedBox(height: AppSpacing.xs),
          finish,
        ],
      );
    }
    return Row(
      children: [
        glyph,
        const SizedBox(width: AppSpacing.sm),
        Expanded(child: text),
        const SizedBox(width: AppSpacing.xs),
        finish,
      ],
    );
  }
}

/// The workout screen's rest (workout-ui): a large countdown with a line
/// draining under it, and Skip beside it; `Go · +0:12` and Done past zero.
/// No ±15 here: a tap on the time opens the exercise's rest sheet, where
/// the rest is changed ([showSessionRestSheet]).
class _CompactRest extends StatelessWidget {
  const _CompactRest({super.key});

  /// Still under the full panel's [RestTimerBar.minHeight].
  static const height = 60.0;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final rest = context.watch<RestTimerController>();
    if (rest.isOvertime) {
      final over = rest.overtimeSeconds;
      return SizedBox(
        height: height,
        child: Row(
          children: [
            Expanded(
              child: Semantics(
                label: tr('Rest over {0} ago', [spokenRest(over)]),
                excludeSemantics: true,
                child: Center(
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(tr('Go · +{0}', [formatDuration(over)]),
                        maxLines: 1, style: AppType.numeral(_compactTime - 6, color: p.successText)),
                  ),
                ),
              ),
            ),
            const SizedBox(width: AppSpacing.md),
            _PanelAction(label: tr('Done'), semanticLabel: tr('Done resting'), onTap: rest.skip, icon: Icons.check_rounded),
          ],
        ),
      );
    }
    final left = rest.remainingSeconds;
    final subject = rest.subject;
    final open = subject is SessionExercise ? () => showSessionRestSheet(context, subject) : null;
    return SizedBox(
      height: height,
      child: Row(
        children: [
          Expanded(
            child: Semantics(
              button: open != null,
              label: tr('Resting, {0} left', [spokenRest(left)]),
              hint: open == null ? null : tr('Change this rest'),
              onTap: open,
              excludeSemantics: true,
              child: InkWell(
                onTap: open,
                borderRadius: BorderRadius.circular(AppRadii.md),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: AppSpacing.sm),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      // Bounded both ways, so large text shrinks it to fit.
                      Flexible(
                        child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text(_twoDigits(left),
                            maxLines: 1, style: AppType.numeral(_compactTime, color: p.accentLarge).copyWith(height: 1.05)),
                        ),
                      ),
                      const SizedBox(height: 5),
                      ClipRRect(
                        borderRadius: BorderRadius.circular(2),
                        child: SizedBox(
                          height: 4,
                          child: ColoredBox(
                            color: p.textPrimary.withValues(alpha: 0.1),
                            child: Align(
                              alignment: AlignmentDirectional.centerStart,
                              child: FractionallySizedBox(
                                widthFactor: rest.progress,
                                heightFactor: 1,
                                child: ColoredBox(color: p.accentLarge),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(width: AppSpacing.md),
          _PanelAction(
              label: tr('Skip'), semanticLabel: tr('Skip rest'), onTap: () => _skipByHand(rest), icon: Icons.skip_next_rounded),
        ],
      ),
    );
  }

  /// "02:11", as Hevy's row has it.
  static String _twoDigits(int seconds) =>
      '${(seconds ~/ 60).toString().padLeft(2, '0')}:${(seconds % 60).toString().padLeft(2, '0')}';
}

/// The compact rest's countdown size.
const _compactTime = 38.0;

/// Skip and Done beside the compact rest: tonal, 48 tall, with a glyph,
/// so they read as the panel's one action and not as a label.
class _PanelAction extends StatelessWidget {
  const _PanelAction({required this.label, required this.semanticLabel, required this.onTap, required this.icon});

  final String label;
  final String semanticLabel;
  final VoidCallback onTap;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final br = BorderRadius.circular(AppRadii.md);
    return Semantics(
      button: true,
      label: semanticLabel,
      onTap: onTap,
      excludeSemantics: true,
      child: PressScale(
        child: Material(
          color: p.accent.withValues(alpha: 0.16),
          shape: RoundedRectangleBorder(borderRadius: br, side: BorderSide(color: p.selectionEdge, width: 1.2)),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap,
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 48, minWidth: 96),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(icon, size: 20, color: p.textPrimary),
                    const SizedBox(width: 6),
                    Text(label,
                        maxLines: 1,
                        style: TextStyle(fontWeight: FontWeight.w800, fontSize: 15, color: p.textPrimary)),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The bar's Skip: kept a while for its Undo ([RestSkippedLine]), with a
/// tick under the thumb, as the dock's Undo has.
void _skipByHand(RestTimerController rest) {
  HapticFeedback.selectionClick();
  rest.skipByHand();
}

/// The bar's −15: down to zero it skips, and the Skip can be undone too.
void _minus15(RestTimerController rest) {
  final skips = rest.remainingSeconds <= RestLimits.step;
  if (skips) HapticFeedback.selectionClick();
  rest.adjust(-RestLimits.step, byHand: true);
}

/// "Rest skipped · 1:10 left" with Undo, in the rest panel's place for
/// [kUndoDuration] after the bar's Skip (or its −15 down to zero), or until
/// dismissed while a screen reader is on (as [UndoBanner]): the rest comes
/// back as it ran on ([RestTimerController.resumeSkipped]). Undo is at the
/// line's start, away from where Skip was, so a second tap on Skip doesn't
/// undo it at once. A live region, at least 48 dp tall and growing with the
/// text; [compact] is its one line above a text keyboard. Gone with a set
/// logged or a rest started ([RestTimerController.canResumeSkipped]).
class RestSkippedLine extends StatefulWidget {
  const RestSkippedLine({super.key, this.compact = false});

  final bool compact;

  /// For finding it in tests.
  static const lineKey = ValueKey('rest-skipped');

  @override
  State<RestSkippedLine> createState() => _RestSkippedLineState();
}

class _RestSkippedLineState extends State<RestSkippedLine> {
  Timer? _timer;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _timer?.cancel();
    final reader = MediaQuery.maybeAccessibleNavigationOf(context) ?? false;
    final rest = context.read<RestTimerController>();
    _timer = reader ? null : Timer(kUndoDuration, rest.dismissSkipped);
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final rest = context.read<RestTimerController>();
    final left = context.select<RestTimerController, int?>((r) => r.skippedLeft?.inSeconds);
    if (left == null) return const SizedBox.shrink();
    final message = tr('Rest skipped · {0} left', [formatDuration(left)]);
    return Semantics(
      key: RestSkippedLine.lineKey,
      container: true,
      liveRegion: true,
      child: ConstrainedBox(
        constraints: BoxConstraints(minHeight: widget.compact ? 48 : RestTimerBar.minHeight),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: AppSpacing.xs),
          child: Row(
            children: [
              RestBarButton(
                label: tr('Undo'),
                semanticLabel: tr('Undo the skip: {0} left', [spokenDuration(left)]),
                emphasized: true,
                onTap: () {
                  _timer?.cancel();
                  rest.resumeSkipped();
                },
              ),
              const SizedBox(width: AppSpacing.md),
              Expanded(
                child: Text(message,
                    maxLines: widget.compact ? 1 : 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: p.textSecondary, fontSize: 13)),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The rest's progress as a thin accent line (H7), drawn over an edge so it
/// takes no room: the workout header's bottom edge ([height], so the
/// countdown stays in sight when the panel is compact or out of view), and
/// the panel's top edge ([RestTimerBar.edgeLineHeight]).
class RestProgressLine extends StatelessWidget {
  const RestProgressLine({super.key, this.thickness = height});

  /// The header's.
  static const height = 2.0;

  /// The header's line, for tests.
  static const headerKey = ValueKey('rest-header-line');

  final double thickness;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final progress = context.select<RestTimerController, double?>((r) => r.isRunning ? r.progress : null);
    if (progress == null) return const SizedBox.shrink();
    return ExcludeSemantics(
      child: SizedBox(
        height: thickness,
        child: Align(
          alignment: AlignmentDirectional.centerStart,
          child: FractionallySizedBox(
            widthFactor: progress,
            heightFactor: 1,
            child: ColoredBox(color: p.accentLarge),
          ),
        ),
      ),
    );
  }
}

/// A 48 dp pill for the panel: −15, +15, Skip, Done, Finish.
/// [emphasized] is tonal with an accent edge; the dock's Log stays the one
/// solid red (§7.1).
class RestBarButton extends StatelessWidget {
  const RestBarButton({
    super.key,
    required this.label,
    required this.semanticLabel,
    required this.onTap,
    this.emphasized = false,
    this.ltr = false,
  });
  final String label;

  /// What a screen reader says instead of the terse [label].
  final String semanticLabel;
  final VoidCallback onTap;
  final bool emphasized;

  /// [label] reads left to right whatever the language: a signed number
  /// ("−15", "+15"), which right to left would draw as "15−".
  final bool ltr;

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
            padding: const EdgeInsets.symmetric(horizontal: AppSpacing.sm),
            alignment: Alignment.center,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(AppRadii.pill),
              color: emphasized ? p.glassFillStrong : p.glassFill,
              border: Border.all(color: emphasized ? p.selectionEdge : p.controlBorder),
            ),
            child: Text(label,
                maxLines: 1,
                textDirection: ltr ? TextDirection.ltr : null,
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
