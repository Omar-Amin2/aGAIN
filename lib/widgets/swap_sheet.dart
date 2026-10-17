import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../data/swap_groups.dart';
import '../models/exercise.dart';
import '../models/experience_level.dart';
import '../screens/exercise_library_screen.dart' show pickExercises;
import '../state/active_session_controller.dart' show ActiveSessionController, SwitchPreview;
import '../state/library_store.dart';
import '../state/training_profile.dart';
import '../theme/app_palette.dart';
import '../theme/app_theme.dart';
import 'buttons.dart';
import 'common.dart';
import 'custom_exercise_actions.dart' show ExerciseHolder;
import '../l10n/l10n.dart';

/// "Replace exercise", the card's ⋮ menu's second entry (hevy-reference H10,
/// §2.10; the roadmap's "Switch exercise", §4.9): the exercises that train
/// the same movement as [exercise] ([SwapGroups.swapsFor]) and that the
/// lifter's equipment allows (Training settings, `training.equipment`), the
/// most guided first, then "Search all exercises" (the library, one pick).
///
/// It says first what the switch does ([preview]): before the first set
/// the new exercise takes over the card; after sets they stay and the new
/// exercise goes below with the sets left. [inWorkout] are the workout's
/// exercises: shown in the list, not pickable. [routineExercise] adds the
/// line about the routine (the finish asks).
///
/// [inBuilder] is the routine builder's own Replace (its card's ⋮): the
/// card's sets, rest and targets carry over, the greyed rows are "In this
/// routine", and there is no finish to ask; [inWorkout] then holds the
/// routine's exercises.
///
/// Completes with the exercise picked, or null.
Future<Exercise?> showSwapSheet(
  BuildContext context, {
  required Exercise exercise,
  required SwitchPreview preview,
  required Set<String> inWorkout,
  bool routineExercise = true,
  bool inBuilder = false,
}) async {
  final choice = await showGlassSheet<_SwapChoice>(
    context,
    builder: (_) => _SwapSheet(
      exercise: exercise,
      preview: preview,
      inWorkout: inWorkout,
      routineExercise: routineExercise,
      inBuilder: inBuilder,
    ),
  );
  if (choice == null || !context.mounted) return null;
  if (choice.exercise case final picked?) return picked;
  final picked = await pickExercises(
    context,
    alreadyAdded: inWorkout,
    holder: inBuilder ? ExerciseHolder.routineBuilder : ExerciseHolder.workout,
    single: true,
    title: tr('Replace {0}', [exercise.displayName]),
    action: tr('Replace with'),
  );
  return picked?.firstOrNull;
}

/// The sheet's answer: an exercise, or "Search all exercises" (none).
class _SwapChoice {
  const _SwapChoice(this.exercise);
  const _SwapChoice.searchAll() : exercise = null;
  final Exercise? exercise;
}

class _SwapSheet extends StatelessWidget {
  const _SwapSheet({
    required this.exercise,
    required this.preview,
    required this.inWorkout,
    required this.routineExercise,
    required this.inBuilder,
  });

  final Exercise exercise;
  final SwitchPreview preview;
  final Set<String> inWorkout;
  final bool routineExercise;
  final bool inBuilder;

  /// What happens to the sets, in a sentence.
  String get _what {
    if (preview.inPlace) {
      return routineExercise || inBuilder
          ? tr('Its sets, rest and targets carry over to the new exercise.')
          : tr('Its sets and rest carry over to the new exercise.');
    }
    final logged = preview.logged;
    return tr('{0} stay{1} on {2}. The new exercise goes below it with {3}.', [plural(logged, 'logged set'), logged == 1 ? 's' : '', exercise.displayName, plural(preview.moving, 'set')]);
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final library = context.watch<LibraryStore>();
    final equipment = context.select<TrainingProfile, EquipmentAccess>((t) => t.equipment);
    final group = SwapGroups.groupOf(exercise.id);
    final allowed = SwapGroups.swapsFor(exercise.id, equipment);
    // Not a hold or cardio while the workout logs reps only (the abs
    // group's Plank on a crunch's "3 × 12").
    final options = [
      for (final id in allowed)
        if (library.find(id) case final e? when !e.isArchived && ActiveSessionController.fitsSwapList(e)) e,
    ];
    // The group has moves the lifter's equipment doesn't allow.
    final narrowed = SwapGroups.swapsFor(exercise.id, EquipmentAccess.gym).length > allowed.length;
    final where = switch (equipment) {
      EquipmentAccess.gym => null,
      EquipmentAccess.dumbbells => tr('with dumbbells'),
      EquipmentAccess.none => tr('without equipment'),
    };

    return SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(tr('Replace {0}', [exercise.displayName]), style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: 4),
          Text(_what, style: context.secondaryText),
          const SizedBox(height: AppSpacing.md),
          if (group != null) ...[
            Semantics(
              header: true,
              child: Text(
                where != null && narrowed ? tr('Same movement · {0} · {1}', [group.name, where]) : tr('Same movement · {0}', [group.name]),
                style: TextStyle(color: p.textPrimary, fontWeight: FontWeight.w700),
              ),
            ),
            const SizedBox(height: AppSpacing.xs),
          ],
          for (final o in options) _OptionRow(exercise: o, inWorkout: inWorkout.contains(o.id), inBuilder: inBuilder),
          if (options.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: AppSpacing.sm),
              child: Text(
                group == null
                    ? tr('No like-for-like swap for {0} yet.', [exercise.displayName])
                    : tr('Nothing else for this movement{0}.', [where == null ? '' : ' $where']),
                style: context.secondaryText,
              ),
            ),
          const SizedBox(height: AppSpacing.md),
          GlassButton(
            label: tr('Search all exercises'),
            icon: Icons.search_rounded,
            expand: true,
            onPressed: () => Navigator.pop(context, const _SwapChoice.searchAll()),
          ),
          if (routineExercise && !inBuilder) ...[
            const SizedBox(height: AppSpacing.sm),
            Text(
              tr('When you finish, you choose whether the routine keeps the new exercise.'),
              style: TextStyle(color: p.textSecondary, fontSize: 13),
            ),
          ],
        ],
      ),
    );
  }
}

/// One exercise to switch to: its picture, name and equipment, a 56 dp
/// row. One already in the workout (the routine, [inBuilder]) shows,
/// greyed, and can't be picked.
class _OptionRow extends StatelessWidget {
  const _OptionRow({required this.exercise, required this.inWorkout, required this.inBuilder});
  final Exercise exercise;
  final bool inWorkout;
  final bool inBuilder;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Opacity(
      opacity: inWorkout ? 0.55 : 1,
      child: Material(
        type: MaterialType.transparency,
        child: ListTile(
          contentPadding: const EdgeInsets.symmetric(horizontal: AppSpacing.xs),
          minTileHeight: 56,
          enabled: !inWorkout,
          leading: ExerciseThumb(exercise: exercise, size: 44, excludeFromSemantics: true),
          title: Text(
            exercise.displayName,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(color: p.textPrimary, fontWeight: FontWeight.w600),
          ),
          subtitle: Text(
            inWorkout ? (inBuilder ? tr('In this routine') : tr('In this workout')) : '${exercise.displayEquipment} · ${exercise.displayMuscle}',
            style: TextStyle(color: p.textSecondary, fontSize: 13),
          ),
          trailing: inWorkout ? null : Icon(Icons.chevron_right_rounded, color: p.textSecondary),
          onTap: inWorkout ? null : () => Navigator.pop(context, _SwapChoice(exercise)),
        ),
      ),
    );
  }
}
