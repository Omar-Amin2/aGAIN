import 'dart:math' as math;

import 'package:flutter/material.dart';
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
import 'session/set_labels.dart';

/// What the rest panel above the set dock shows (roadmap §3.9, with
/// hevy-reference H7: nothing while idle).
enum RestBarState {
  /// Not resting, nothing to say: no panel. The header's ⏱ starts a rest.
  hidden,

  /// Counting down: the ring, the time left, what comes next, −15 / +15 /
  /// Skip, and "Keep 1:45" after an adjustment.
  running,

  /// Past zero: "Go · Bench set 3 · +0:12" counting up, and Done. It
  /// clears on the next set, or after [RestLimits.overtimeCap].
  overtime,

  /// The last planned set is in: "All sets done" and Finish.
  workoutDone,

  /// A set was logged with rest timers off in Settings: "Rest timer off"
  /// and a manual start, for [RestLimits.overtimeCap] after the set.
  timersOff,
}

/// The panel's state, from the rest's [phase] and the workout: the rest
/// under way wins, then "All sets done", then the timers-off note.
RestBarState restBarState({
  required RestPhase phase,
  required bool workoutComplete,
  required bool timersOffAfterLog,
}) =>
    switch (phase) {
      RestPhase.running => RestBarState.running,
      RestPhase.overtime => RestBarState.overtime,
      RestPhase.idle when workoutComplete => RestBarState.workoutDone,
      RestPhase.idle when timersOffAfterLog => RestBarState.timersOff,
      RestPhase.idle => RestBarState.hidden,
    };

/// The rest panel (roadmap §3.9, H7), in the glass at the bottom of the
/// workout, right above the set dock: it is there only for [state] other
/// than [RestBarState.hidden]. At least [minHeight] tall and growing with
/// the text; never animated in size (no `AnimatedSize`), and the list's
/// bottom padding is the glass's real height, so nothing in the list moves
/// when it comes and goes.
///
/// [compact] is Hevy's keyboard form, one 48 dp line (`−15 · 02:11 · +15 ·
/// Skip`), for when a text keyboard is up.
class RestTimerBar extends StatelessWidget {
  const RestTimerBar({
    super.key,
    required this.state,
    required this.onFinish,
    required this.onStartRest,
    this.compact = false,
  });

  final RestBarState state;

  /// "All sets done"'s Finish: the header's.
  final VoidCallback onFinish;

  /// "Rest timer off"'s Start: the header's ⏱ (the fallback rest).
  final VoidCallback onStartRest;
  final bool compact;

  static const minHeight = 64.0;

  /// For finding each form in tests.
  static const runningKey = ValueKey('rest-bar-running');
  static const overtimeKey = ValueKey('rest-bar-overtime');
  static const workoutDoneKey = ValueKey('rest-bar-workout-done');
  static const timersOffKey = ValueKey('rest-bar-timers-off');
  static const compactKey = ValueKey('rest-bar-compact');

  @override
  Widget build(BuildContext context) {
    if (compact) {
      return switch (state) {
        RestBarState.running || RestBarState.overtime => const _CompactRest(key: compactKey),
        _ => const SizedBox.shrink(),
      };
    }
    final Widget child = switch (state) {
      RestBarState.hidden => const SizedBox.shrink(),
      RestBarState.running => const _Running(key: runningKey),
      RestBarState.overtime => const _Overtime(key: overtimeKey),
      RestBarState.workoutDone => _WorkoutDone(key: workoutDoneKey, onFinish: onFinish),
      RestBarState.timersOff => _TimersOff(key: timersOffKey, onStart: onStartRest),
    };
    if (state == RestBarState.hidden) return child;
    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: minHeight),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: AppSpacing.sm),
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
  return '${f.exercise.name} ${rowName(f, c.currentRowOf(f))}';
}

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
    final unit = context.select<SettingsController, WeightUnit>((s) => s.unit);
    final next = context.select<ActiveSessionController, String?>((c) => c.nextUpLabel(unit));
    // On screen, the exercise's name only when the next set is another
    // exercise's: the room beside the buttons is short, and the set and its
    // load are what changes between sets of one exercise. A screen reader
    // gets it all.
    final shown = context.select<ActiveSessionController, String?>(
        (c) => c.nextUpLabel(unit, withExercise: !identical(c.focusedExercise, rest.subject)));
    final subject = rest.subject;
    final canKeep = rest.adjusted &&
        _keepable(rest.decision) &&
        subject is SessionExercise &&
        // Beginners have no rest controls to keep it in (roadmap §3.14):
        // their ±15 changes this rest only.
        context.feature(Feature.restControls);
    final left = rest.remainingSeconds;
    final idleCaption = rest.title == null ? 'Resting' : 'Rest after ${rest.title}';
    final caption = shown != null ? 'Next: $shown' : idleCaption;
    final spokenCaption = next != null ? 'Next: $next' : idleCaption;
    final kept = 'Keep ${restText(rest.totalSeconds)}';

    final time = Semantics(
      label: 'Resting, ${spokenRest(left)} left. $spokenCaption',
      excludeSemantics: true,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(formatDuration(left), maxLines: 1, style: AppType.numeral(32, color: p.accentLarge)),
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
            button: true,
            label: '$kept for this workout',
            onTap: () => _keep(context, rest),
            excludeSemantics: true,
            child: InkWell(
              onTap: () => _keep(context, rest),
              borderRadius: BorderRadius.circular(AppRadii.sm),
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 48),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    time,
                    Row(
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
                  ],
                ),
              ),
            ),
          );

    final buttons = [
      RestBarButton(
        label: '−${RestLimits.step}',
        semanticLabel: '${RestLimits.step} seconds less rest',
        onTap: () => rest.adjust(-RestLimits.step),
      ),
      RestBarButton(
        label: '+${RestLimits.step}',
        semanticLabel: '${RestLimits.step} seconds more rest',
        onTap: () => rest.adjust(RestLimits.step),
      ),
      RestBarButton(label: 'Skip', semanticLabel: 'Skip rest', onTap: rest.skip, emphasized: true),
    ];
    final ring = RestRing(progress: rest.progress, color: p.accentLarge, icon: Icons.hourglass_bottom_rounded);
    if (_stacked(context)) {
      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(children: [ring, const SizedBox(width: AppSpacing.md), Expanded(child: middle)]),
          const SizedBox(height: AppSpacing.xs),
          Row(children: [
            for (final b in buttons) ...[
              if (b != buttons.first) const SizedBox(width: 6),
              Expanded(child: b),
            ],
          ]),
        ],
      );
    }
    return Row(
      children: [
        ring,
        const SizedBox(width: AppSpacing.sm),
        Expanded(child: middle),
        const SizedBox(width: AppSpacing.xs),
        for (final b in buttons) ...[
          if (b != buttons.first) const SizedBox(width: AppSpacing.xs),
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
    final go = up == null ? 'Go' : 'Go · $up';
    final text = Semantics(
      label: 'Rest over ${spokenRest(over)} ago. $go',
      excludeSemantics: true,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text('+${formatDuration(over)}', maxLines: 1, style: AppType.numeral(32, color: p.successText)),
          ),
          // One line, so the panel keeps its height in every state.
          Text(go,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: p.successText, fontWeight: FontWeight.w700, fontSize: 12.5, height: 1.2)),
        ],
      ),
    );
    final done = RestBarButton(label: 'Done', semanticLabel: 'Done resting', onTap: rest.skip, emphasized: true);
    return Row(
      children: [
        RestRing(progress: 1, color: p.success, icon: Icons.arrow_forward_rounded),
        const SizedBox(width: AppSpacing.sm),
        Expanded(child: text),
        const SizedBox(width: AppSpacing.xs),
        done,
      ],
    );
  }
}

class _WorkoutDone extends StatelessWidget {
  const _WorkoutDone({super.key, required this.onFinish});
  final VoidCallback onFinish;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return _NoteRow(
      icon: Icons.check_circle_rounded,
      iconColor: p.success,
      title: 'All sets done',
      detail: 'Finish when you\'re ready.',
      action: RestBarButton(label: 'Finish', semanticLabel: 'Finish workout', onTap: onFinish, emphasized: true),
    );
  }
}

class _TimersOff extends StatelessWidget {
  const _TimersOff({super.key, required this.onStart});
  final VoidCallback onStart;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final start = 'Start ${formatDuration(RestLimits.fallback)}';
    return _NoteRow(
      icon: Icons.timer_off_outlined,
      iconColor: p.textSecondary,
      title: 'Rest timer off',
      detail: 'Turn it back on in Settings.',
      action: RestBarButton(
        label: start,
        semanticLabel: 'Start a ${spokenRest(RestLimits.fallback)} rest',
        onTap: onStart,
      ),
    );
  }
}

/// An icon in the ring's place, a title over a line of detail, and one
/// button: "All sets done" and "Rest timer off".
class _NoteRow extends StatelessWidget {
  const _NoteRow({
    required this.icon,
    required this.iconColor,
    required this.title,
    required this.detail,
    required this.action,
  });

  final IconData icon;
  final Color iconColor;
  final String title;
  final String detail;
  final Widget action;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final text = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(title,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(color: p.textPrimary, fontWeight: FontWeight.w700, fontSize: 16)),
        Text(detail,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(color: p.textSecondary, fontSize: 12.5, height: 1.2)),
      ],
    );
    final glyph = SizedBox.square(dimension: RestRing.size, child: Icon(icon, color: iconColor, size: 28));
    if (_stacked(context)) {
      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(children: [glyph, const SizedBox(width: AppSpacing.md), Expanded(child: text)]),
          const SizedBox(height: AppSpacing.xs),
          action,
        ],
      );
    }
    return Row(
      children: [
        glyph,
        const SizedBox(width: AppSpacing.sm),
        Expanded(child: text),
        const SizedBox(width: AppSpacing.xs),
        action,
      ],
    );
  }
}

/// The keyboard form (H7, Hevy's accessory row): `−15 · 02:11 · +15 ·
/// Skip`, or `+0:12 · Done` past zero, on one 48 dp line.
class _CompactRest extends StatelessWidget {
  const _CompactRest({super.key});

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final rest = context.watch<RestTimerController>();
    if (rest.isOvertime) {
      final over = rest.overtimeSeconds;
      return Row(
        children: [
          Expanded(
            child: Semantics(
              label: 'Rest over ${spokenRest(over)} ago',
              excludeSemantics: true,
              child: Text('Go · +${formatDuration(over)}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppType.numeral(24, color: p.successText)),
            ),
          ),
          RestBarButton(label: 'Done', semanticLabel: 'Done resting', onTap: rest.skip, emphasized: true),
        ],
      );
    }
    final left = rest.remainingSeconds;
    return Row(
      children: [
        RestBarButton(
          label: '−${RestLimits.step}',
          semanticLabel: '${RestLimits.step} seconds less rest',
          onTap: () => rest.adjust(-RestLimits.step),
        ),
        Expanded(
          child: Semantics(
            label: 'Resting, ${spokenRest(left)} left',
            excludeSemantics: true,
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(_twoDigits(left), maxLines: 1, style: AppType.numeral(26, color: p.accentLarge)),
            ),
          ),
        ),
        RestBarButton(
          label: '+${RestLimits.step}',
          semanticLabel: '${RestLimits.step} seconds more rest',
          onTap: () => rest.adjust(RestLimits.step),
        ),
        const SizedBox(width: 6),
        RestBarButton(label: 'Skip', semanticLabel: 'Skip rest', onTap: rest.skip, emphasized: true),
      ],
    );
  }

  /// "02:11", as Hevy's row has it.
  static String _twoDigits(int seconds) =>
      '${(seconds ~/ 60).toString().padLeft(2, '0')}:${(seconds % 60).toString().padLeft(2, '0')}';
}

/// The rest's progress as a thin accent line, for the bottom edge of the
/// workout's header while resting (H7): the countdown stays in sight when
/// the panel is compact or out of view. It takes no room of its own.
class RestProgressLine extends StatelessWidget {
  const RestProgressLine({super.key});

  static const height = 2.0;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final progress = context.select<RestTimerController, double?>((r) => r.isRunning ? r.progress : null);
    if (progress == null) return const SizedBox.shrink();
    return ExcludeSemantics(
      child: SizedBox(
        height: height,
        child: Align(
          alignment: Alignment.centerLeft,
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

/// The rest's ring: [progress] of a circle in [color] around [icon].
class RestRing extends StatelessWidget {
  const RestRing({super.key, required this.progress, required this.color, required this.icon});

  static const size = 44.0;

  final double progress;
  final Color color;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return ExcludeSemantics(
      child: SizedBox.square(
        dimension: size,
        child: Stack(
          alignment: Alignment.center,
          children: [
            CustomPaint(
              size: const Size.square(size),
              painter: _RingPainter(progress: progress, track: p.glassBorder, color: color),
            ),
            Icon(icon, size: 20, color: p.textPrimary),
          ],
        ),
      ),
    );
  }
}

/// A 48 dp pill for the panel: −15, +15, Skip, Done, Finish, Start.
/// [emphasized] is tonal with an accent edge; the dock's Log stays the one
/// solid red (§7.1).
class RestBarButton extends StatelessWidget {
  const RestBarButton({
    super.key,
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
            padding: const EdgeInsets.symmetric(horizontal: AppSpacing.sm),
            alignment: Alignment.center,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(AppRadii.pill),
              color: emphasized ? p.glassFillStrong : p.glassFill,
              border: Border.all(color: emphasized ? p.selectionEdge : p.controlBorder),
            ),
            child: Text(label,
                maxLines: 1,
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
