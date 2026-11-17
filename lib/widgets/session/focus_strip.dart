import 'package:flutter/material.dart';

import '../../l10n/l10n.dart';
import '../../state/active_session_controller.dart';
import '../../theme/app_palette.dart';
import '../../theme/app_theme.dart';

/// The workout's exercises as the focus view steps through them (tester
/// feedback, 17 Nov): a superset is one step, with all its members, since
/// the dock goes round them; every other exercise is a step of its own.
List<List<SessionExercise>> workoutSteps(ActiveSessionController c) {
  final steps = <List<SessionExercise>>[];
  final seen = <SessionExercise>{};
  for (final e in c.exercises) {
    if (seen.contains(e)) continue;
    final members = c.membersOf(e);
    final step = members.isEmpty ? [e] : members;
    seen.addAll(step);
    steps.add(step);
  }
  return steps;
}

/// Above the focus view's card: where this exercise is in the workout
/// ("Exercise 2 of 5"), a dot per exercise (filled once its sets are all
/// logged), and ‹ › to step to the one before or after. One quiet line, so
/// the card and the dock's Log stay what the eye goes to.
class FocusStrip extends StatelessWidget {
  const FocusStrip({
    super.key,
    required this.index,
    required this.done,
    required this.onStep,
    this.onAll,
  });

  /// The step shown, from 0.
  final int index;

  /// Per step, whether all its sets are logged.
  final List<bool> done;

  /// Go to step [int].
  final ValueChanged<int> onStep;

  /// Shows every exercise: here only where the header has no room for its
  /// button (a small phone at large text).
  final VoidCallback? onAll;

  static const previousKey = ValueKey('focus.previous');
  static const nextKey = ValueKey('focus.next');

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final count = done.length;
    final label = tr('Exercise {0} of {1}', [index + 1, count]);
    Widget arrow(Key key, IconData icon, String tooltip, int? to) => IconButton(
          key: key,
          tooltip: tooltip,
          constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
          icon: Icon(icon, size: 28),
          color: p.textPrimary,
          disabledColor: p.textDisabled,
          onPressed: to == null ? null : () => onStep(to),
        );
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.sm),
      child: Row(
        children: [
          // Chevrons mirror themselves in Arabic.
          arrow(previousKey, Icons.chevron_left_rounded, tr('Previous exercise'), index > 0 ? index - 1 : null),
          Expanded(
            child: Semantics(
              label: label,
              excludeSemantics: true,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: p.textSecondary, fontSize: 13, fontWeight: FontWeight.w700),
                  ),
                  if (count > 1 && count <= 12) ...[
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 6,
                      children: [
                        for (var i = 0; i < count; i++)
                          AnimatedContainer(
                            duration: const Duration(milliseconds: 200),
                            width: i == index ? 18 : 6,
                            height: 6,
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(3),
                              color: i == index
                                  ? p.accentLarge
                                  : done[i]
                                      ? p.success
                                      : p.textDisabled,
                            ),
                          ),
                      ],
                    ),
                  ],
                ],
              ),
            ),
          ),
          arrow(nextKey, Icons.chevron_right_rounded, tr('Next exercise'), index < count - 1 ? index + 1 : null),
          if (onAll != null)
            IconButton(
              tooltip: tr('Show all exercises'),
              constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
              icon: const Icon(Icons.view_agenda_outlined, size: 22),
              color: p.textPrimary,
              onPressed: onAll,
            ),
        ],
      ),
    );
  }
}
