import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/routine.dart';
import '../state/library_store.dart';
import '../state/routine_store.dart';
import '../theme/app_palette.dart';
import '../theme/app_theme.dart';
import '../theme/layout.dart';
import '../widgets/buttons.dart';
import '../widgets/common.dart';
import '../widgets/glass.dart';
import '../widgets/glass_nav_bar.dart';
import '../widgets/routine_share_sheets.dart';
import 'exercise_library_screen.dart';
import 'routine_builder_screen.dart';
import 'workout_launcher.dart';

/// Screen 4: list / create / edit / delete routines.
class RoutinesScreen extends StatelessWidget {
  const RoutinesScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final store = context.watch<RoutineStore>();
    final routines = store.routines;
    return ListView(
      padding: EdgeInsets.only(bottom: navClearance(context)),
      children: [
        ScreenHeader(
          title: 'Routines',
          subtitle: routines.isEmpty
              ? null
              : '${routines.length} saved routine${routines.length == 1 ? '' : 's'}',
          actions: [
            GlassIconButton(
              icon: Icons.menu_book_rounded,
              tooltip: 'Exercise library',
              onPressed: () => Navigator.of(context).push(MaterialPageRoute(
                  builder: (_) => const ExerciseLibraryScreen())),
            ),
            GlassIconButton(
              icon: Icons.add_rounded,
              tooltip: 'New routine',
              onPressed: () => openRoutineBuilder(context),
            ),
          ],
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg),
          child: routines.isEmpty
              ? EmptyState(
                  icon: Icons.list_alt_rounded,
                  title: 'No routines yet',
                  message:
                      'A routine is a saved list of exercises with your target sets, '
                      'reps and weight. Create one to start logging.',
                  actionLabel: 'Create your first routine',
                  onAction: () => openRoutineBuilder(context),
                )
              : AdaptiveColumns(
                  minItemWidth: 360,
                  runSpacing: 0,
                  children: [for (final r in routines) _RoutineCard(routine: r)],
                ),
        ),
      ],
    );
  }
}

enum _RoutineAction { start, edit, share, delete }

class _RoutineCard extends StatelessWidget {
  const _RoutineCard({required this.routine});
  final Routine routine;

  Future<void> _delete(BuildContext context) async {
    final ok = await confirmDialog(
      context,
      title: 'Delete "${routine.name}"?',
      message: 'Past workouts stay in your history.',
    );
    if (ok && context.mounted) {
      await context.read<RoutineStore>().delete(routine.id);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final items = context.watch<RoutineStore>().itemsFor(routine.id);
    final library = context.watch<LibraryStore>();
    final names = items
        .map((i) => library.find(i.exerciseId)?.name)
        .whereType<String>()
        .toList();

    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.md),
      child: GlassPanel(
        padding: const EdgeInsets.fromLTRB(AppSpacing.cardInset, AppSpacing.md, AppSpacing.sm, AppSpacing.md),
        onTap: () => openRoutineBuilder(context, routine: routine),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(routine.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
                  const SizedBox(height: 4),
                  Text(
                    '${items.length} exercise${items.length == 1 ? '' : 's'}',
                    style: TextStyle(color: p.accentText, fontSize: 13, fontWeight: FontWeight.w600),
                  ),
                  if (names.isNotEmpty) ...[
                    const SizedBox(height: 2),
                    Text(names.join(', '),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(color: p.textSecondary, fontSize: 13)),
                  ],
                ],
              ),
            ),
            const SizedBox(width: AppSpacing.sm),
            GlassIconButton(
              icon: Icons.play_arrow_rounded,
              tooltip: 'Start workout',
              color: p.primary,
              onPressed: items.isEmpty ? null : () => startWorkout(context, routine: routine),
            ),
            PopupMenuButton<_RoutineAction>(
              tooltip: 'More',
              icon: Icon(Icons.more_vert_rounded, color: p.textSecondary),
              color: Color.alphaBlend(p.glassFillStrong, p.base),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(AppRadii.sm),
                side: BorderSide(color: p.glassBorder),
              ),
              onSelected: (a) => switch (a) {
                _RoutineAction.start => startWorkout(context, routine: routine),
                _RoutineAction.edit => openRoutineBuilder(context, routine: routine),
                _RoutineAction.share => shareRoutine(context, routine),
                _RoutineAction.delete => _delete(context),
              },
              itemBuilder: (_) => [
                if (items.isNotEmpty)
                  const PopupMenuItem(value: _RoutineAction.start, child: Text('Start workout')),
                const PopupMenuItem(value: _RoutineAction.edit, child: Text('Edit')),
                if (items.isNotEmpty)
                  const PopupMenuItem(value: _RoutineAction.share, child: Text('Share')),
                PopupMenuItem(
                  value: _RoutineAction.delete,
                  child: Text('Delete', style: TextStyle(color: p.dangerText)),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
