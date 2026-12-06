import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../l10n/l10n.dart';
import '../../state/active_session_controller.dart';
import '../../state/library_store.dart';
import '../../state/settings_controller.dart';
import '../../theme/app_palette.dart';
import '../../theme/app_theme.dart';
import '../../utils/units.dart';
import '../buttons.dart';
import '../exercise_reorder.dart';
import '../exercise_thumb.dart';
import '../superset_tag.dart';
import 'exercise_card.dart';
import 'focus_strip.dart' show workoutSteps;

/// The workout at a glance (workout-ui, Dec 2026): one row per step (an
/// exercise, or a superset's members together), how many of its sets are
/// in, and the one to do now marked. A tap opens that step on its own
/// screen; nothing here logs a set, so a stray tap costs nothing.
///
/// Rows only, no set tables: the list answers "where am I in this
/// workout?", the exercise screen answers "what do I do now?".
class WorkoutOverview extends StatelessWidget {
  const WorkoutOverview({super.key, required this.onOpen, required this.onAddExercise});

  /// Opens step [int] ([workoutSteps]) on the exercise screen.
  final ValueChanged<int> onOpen;

  /// Picks exercises to add at the end.
  final VoidCallback onAddExercise;

  static const addKey = ValueKey('workout-overview-add');

  /// Row [i]'s key (for tests).
  static ValueKey<String> rowKey(int i) => ValueKey('workout-overview-row-$i');

  /// One row's height: room for the picture to read as one.
  static const rowHeight = 112.0;

  @override
  Widget build(BuildContext context) {
    final c = context.watch<ActiveSessionController>();
    final p = context.palette;
    final steps = workoutSteps(c);
    final focused = c.focusedExercise;
    final current = steps.indexWhere((s) => s.contains(focused));
    // Edge to edge (owner, Dec 2026): the rows are the screen, not a card
    // floating on it, and the pictures make each exercise known at a glance.
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (var i = 0; i < steps.length; i++) ...[
          if (i > 0) Divider(height: 1, thickness: 1, color: p.glassBorder),
          _StepRow(key: rowKey(i), step: steps[i], current: i == current, onTap: () => onOpen(i)),
        ],
        Divider(height: 1, thickness: 1, color: p.glassBorder),
        const SizedBox(height: AppSpacing.xl),
        // A real button (owner, Dec 2026: the link was too easy to miss),
        // tonal so Continue stays the one solid red button.
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: AppSpacing.gutter),
          child: GlassButton(
            key: addKey,
            label: tr('Add exercise'),
            icon: Icons.add_rounded,
            expand: true,
            height: 56,
            onPressed: onAddExercise,
          ),
        ),
      ],
    );
  }
}

/// One step of the overview: the thumbnail, the name (a superset's members
/// joined) with its target under it, and "1/3" or a ✓ at the end. The step
/// to do now is tinted; done steps step back to secondary text.
class _StepRow extends StatelessWidget {
  const _StepRow({super.key, required this.step, required this.current, required this.onTap});

  final List<SessionExercise> step;
  final bool current;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final c = context.read<ActiveSessionController>();
    final library = context.watch<LibraryStore>();
    final settingsUnit = context.select<SettingsController, WeightUnit>((s) => s.unit);
    final first = step.first;
    final exercise = library.find(first.exercise.id) ?? first.exercise;
    final unit = exercise.unitOverride ?? settingsUnit;
    final logged = step.fold<int>(0, (n, e) => n + e.groups.length);
    final total = step.fold<int>(0, (n, e) => n + e.rowCount);
    final done = !step.any(c.hasPending);
    final name = step.map((e) => e.exercise.displayName).join(' + ');
    final target = first.target;
    final superset = step.length > 1 ? c.supersetOf(first) : null;
    final subtitle = superset != null
        ? null
        : target == null
        ? first.exercise.displayMuscle
        : SessionExerciseCard.targetLine(first, target, exercise, unit);

    final rtl = Directionality.of(context) == TextDirection.rtl;
    // Held, a row lifts and drags into a new order (owner, Dec 2026), as a
    // card's header does in the list view ([ExerciseReorderHost]); a
    // superset moves by its first member, the others following.
    final entry = ObjectKey(first);
    return Semantics(
      button: true,
      selected: current,
      label: '$name, ${tr('{0} of {1} logged', [logged, plural(total, 'set')])}',
      excludeSemantics: true,
      onTap: onTap,
      customSemanticsActions: ReorderActions.of(context, entry),
      child: ReorderGrip(
        entry: entry,
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            onTap: onTap,
            child: SizedBox(
              height: WorkoutOverview.rowHeight,
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final pictureWidth = constraints.maxWidth * 0.5;
                  return Stack(
                    children: [
                      // The exercise's picture at the start, fading into the
                      // background toward the name.
                      PositionedDirectional(
                        start: 0,
                        top: 0,
                        bottom: 0,
                        width: pictureWidth,
                        child: Opacity(
                          opacity: done ? 0.35 : 1,
                          child: ShaderMask(
                            blendMode: BlendMode.dstIn,
                            shaderCallback: (r) => LinearGradient(
                              begin: rtl ? Alignment.centerRight : Alignment.centerLeft,
                              end: rtl ? Alignment.centerLeft : Alignment.centerRight,
                              colors: const [Colors.black, Colors.black, Colors.transparent],
                              stops: const [0, 0.4, 1],
                            ).createShader(r),
                            child: ExerciseThumb(
                              exercise: first.exercise,
                              size: WorkoutOverview.rowHeight,
                              width: pictureWidth,
                              excludeFromSemantics: true,
                            ),
                          ),
                        ),
                      ),
                      // The step to do now: a yellow edge and a warm wash.
                      if (current) ...[
                        Positioned.fill(
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              gradient: LinearGradient(
                                begin: rtl ? Alignment.centerLeft : Alignment.centerRight,
                                end: rtl ? Alignment.centerRight : Alignment.centerLeft,
                                colors: [p.accent.withValues(alpha: 0.16), p.accent.withValues(alpha: 0)],
                              ),
                            ),
                          ),
                        ),
                        PositionedDirectional(
                          start: 0,
                          top: 0,
                          bottom: 0,
                          width: 4,
                          child: ColoredBox(color: p.accent),
                        ),
                      ],
                      PositionedDirectional(
                        start: pictureWidth * 0.8,
                        end: 0,
                        top: 0,
                        bottom: 0,
                        child: Padding(
                          padding: const EdgeInsetsDirectional.only(end: AppSpacing.sm),
                          child: Row(
                            children: [
                              Expanded(
                                child: Column(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      name,
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: 18,
                                        height: 1.15,
                                        fontWeight: FontWeight.w800,
                                        color: done ? p.textSecondary : p.textPrimary,
                                        shadows: const [Shadow(color: Colors.black54, blurRadius: 8)],
                                      ),
                                    ),
                                    if (superset != null) ...[
                                      const SizedBox(height: AppSpacing.xs),
                                      SupersetPill(tag: superset),
                                    ] else if (subtitle != null) ...[
                                      const SizedBox(height: AppSpacing.xs),
                                      Text(
                                        subtitle,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(color: p.textSecondary, fontSize: 13.5),
                                      ),
                                    ],
                                    const SizedBox(height: AppSpacing.sm),
                                    _Progress(logged: logged, total: total, done: done, current: current),
                                  ],
                                ),
                              ),
                              if (done && total > 0)
                                Icon(Icons.check_circle_rounded, color: p.success, size: 26)
                              else
                                Icon(Icons.chevron_right_rounded, color: p.textSecondary),
                            ],
                          ),
                        ),
                      ),
                    ],
                  );
                },
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A step's sets as dots, filled as they are logged, with "1/3" after
/// them: how far along it is, read at a glance.
class _Progress extends StatelessWidget {
  const _Progress({required this.logged, required this.total, required this.done, required this.current});
  final int logged;
  final int total;
  final bool done;
  final bool current;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final on = done
        ? p.success
        : current
        ? p.accent
        : p.textPrimary;
    return Row(
      children: [
        if (total <= 8)
          for (var i = 0; i < total; i++)
            Container(
              width: 8,
              height: 8,
              margin: const EdgeInsetsDirectional.only(end: 4),
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: i < logged ? on : Colors.transparent,
                border: Border.all(color: i < logged ? on : p.textTertiary, width: 1.5),
              ),
            ),
        const SizedBox(width: AppSpacing.xs),
        Text(
          '$logged/$total',
          style: TextStyle(
            color: current ? p.accentText : p.textSecondary,
            fontSize: 13,
            fontWeight: FontWeight.w700,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
      ],
    );
  }
}

/// The overview's one solid button, where the exercise screen's Log is:
/// "Continue: Bench Press" back into the exercise the dock is on, or
/// "Finish workout" once every planned set is in.
class OverviewContinueButton extends StatelessWidget {
  const OverviewContinueButton({super.key, required this.onContinue, required this.onFinish});

  final VoidCallback onContinue;
  final VoidCallback onFinish;

  static const continueKey = ValueKey('workout-overview-continue');

  @override
  Widget build(BuildContext context) {
    final focused = context.select<ActiveSessionController, SessionExercise?>((c) => c.focusedExercise);
    final complete = context.select<ActiveSessionController, bool>((c) => c.workoutComplete);
    if (complete) {
      return PrimaryButton(
        key: continueKey,
        label: tr('Finish workout'),
        icon: Icons.flag_rounded,
        onPressed: onFinish,
      );
    }
    if (focused == null) return const SizedBox.shrink();
    return PrimaryButton(
      key: continueKey,
      label: tr('Continue: {0}', [focused.exercise.displayName]),
      icon: Icons.arrow_forward_rounded,
      onPressed: onContinue,
    );
  }
}
