import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../models/routine.dart';
import '../services/next_workout.dart';
import '../services/stats_service.dart';
import '../state/history_store.dart';
import '../state/library_store.dart';
import '../state/routine_store.dart';
import '../state/settings_controller.dart';
import '../theme/app_palette.dart';
import '../theme/app_theme.dart';
import '../theme/layout.dart';
import '../utils/date_grouping.dart';
import '../utils/units.dart';
import '../widgets/adaptive.dart';
import '../widgets/backup_nudge.dart';
import '../widgets/barbell.dart';
import '../widgets/buttons.dart';
import '../widgets/common.dart';
import '../widgets/glass.dart';
import '../widgets/glass_nav_bar.dart';
import '../widgets/main_drawer.dart';
import '../widgets/resume_banner.dart';
import '../widgets/session_tile.dart';
import 'main_shell.dart';
import 'routine_builder_screen.dart';
import 'workout_launcher.dart';

/// Screen 3: what to do today. Up next (the routine in rotation, or one the
/// lifter picks with "Change"), a freeform start, this week, and recent
/// activity. The routine list itself is the Routines tab.
class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  /// The routine picked with "Change", and the newest finished workout
  /// when it was picked: finishing another one brings the rotation back.
  String? _pickedId;
  String? _pickedAfter;

  NextWorkout? _upNext(RoutineStore routines, HistoryStore history, Set<String> withExercises) {
    final picked = routines.find(_pickedId);
    if (picked != null && withExercises.contains(picked.id) &&
        _pickedAfter == history.sessions.firstOrNull?.id) {
      return NextWorkout(
        routine: picked,
        lastDone: NextWorkout.lastDoneByRoutine(history.sessions)[picked.id],
      );
    }
    return NextWorkout.resolve(
      routines: routines.routines,
      withExercises: withExercises,
      sessions: history.sessions,
      now: DateTime.now(),
    );
  }

  Future<void> _change(Routine current, Set<String> withExercises) async {
    final routines = context.read<RoutineStore>();
    final history = context.read<HistoryStore>();
    final chosen = await showGlassSheet<Routine>(
      context,
      builder: (_) => _ChangeSheet(
        routines: [
          for (final r in routines.routines)
            if (withExercises.contains(r.id)) r,
        ],
        current: current,
        lastDone: NextWorkout.lastDoneByRoutine(history.sessions),
      ),
    );
    if (chosen == null || !mounted) return;
    setState(() {
      _pickedId = chosen.id;
      _pickedAfter = history.sessions.firstOrNull?.id;
    });
  }

  @override
  Widget build(BuildContext context) {
    final name = context.select<SettingsController, String>((s) => s.displayName);
    final routines = context.watch<RoutineStore>();
    final history = context.watch<HistoryStore>();
    final unit = context.select<SettingsController, WeightUnit>((s) => s.unit);
    final now = DateTime.now();

    final firstName = name.split(' ').first;
    final withExercises = {
      for (final r in routines.routines)
        if (routines.itemsFor(r.id).isNotEmpty) r.id,
    };
    final next = _upNext(routines, history, withExercises);
    final recent = history.sessions.take(5).toList();
    final weekStart = StatsService.startOfWeek(now,
        firstWeekday: context.select<SettingsController, int>((s) => s.weekStart));
    final thisWeek = history.sessions.where((s) => !s.date.isBefore(weekStart));
    final weekVolume = thisWeek.fold<double>(
        0, (v, s) => v + StatsService.totalVolume(history.setsFor(s.id)));

    final noData = routines.routines.isEmpty &&
        history.sessions.isEmpty &&
        history.inProgress.isEmpty;

    final freeform = GlassButton(
      label: 'Freeform workout',
      icon: Icons.bolt_rounded,
      expand: true,
      onPressed: () => startWorkout(context),
    );

    return ListView(
      padding: EdgeInsets.only(bottom: navClearance(context)),
      children: [
        ScreenHeader(
          title: firstName.isEmpty ? 'Hello' : 'Hi, $firstName',
          subtitle: DateFormat('EEEE, MMMM d').format(now),
          actions: const [MenuAvatarButton()],
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final open in history.inProgress) ...[
                ResumeBanner(session: open),
                const SizedBox(height: AppSpacing.md),
              ],
              const BackupNudge(),
              if (noData) ...[
                EmptyState(
                  icon: Icons.fitness_center_rounded,
                  title: 'Let\'s build your first routine',
                  message:
                      'Group the exercises you do together, set your targets, '
                      'and start logging in a tap.',
                  actionLabel: 'Create a routine',
                  onAction: () => openRoutineBuilder(context),
                ),
                const SizedBox(height: AppSpacing.md),
                freeform,
              ] else
                // Tablets: plan on the left, recent activity on the right.
                AdaptiveSplit(
                  breakpoint: 820,
                  startFlex: 5,
                  endFlex: 4,
                  start: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      SectionLabel(
                        'Up next',
                        trailing: next != null && !next.needsExercises && withExercises.length > 1
                            ? AdaptiveTextButton(
                                label: 'Change',
                                onPressed: () => _change(next.routine, withExercises),
                              )
                            : null,
                      ),
                      if (next != null)
                        _UpNextCard(next: next)
                      else
                        EmptyState(
                          icon: Icons.list_alt_rounded,
                          title: 'No routines yet',
                          message: 'Save your go-to workouts as routines to start them in one tap.',
                          actionLabel: 'Create a routine',
                          onAction: () => openRoutineBuilder(context),
                        ),
                      const SizedBox(height: AppSpacing.md),
                      freeform,
                      const SectionLabel('This week'),
                      Row(
                        children: [
                          Expanded(
                            child: StatTile(
                              label: 'Workouts',
                              value: '${thisWeek.length}',
                              icon: Icons.event_available_rounded,
                            ),
                          ),
                          const SizedBox(width: AppSpacing.md),
                          Expanded(
                            child: StatTile(
                              label: '${unit.label} lifted',
                              value: formatCompact(unit.fromKg(weekVolume)),
                              icon: Icons.stacked_bar_chart_rounded,
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                  end: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      SectionLabel(
                        'Recent activity',
                        trailing: recent.isEmpty
                            ? null
                            : AdaptiveTextButton(
                                label: 'See all',
                                onPressed: () => MainShell.goTo(context, AppTab.history),
                              ),
                      ),
                      if (recent.isEmpty)
                        GlassPanel(
                          child: Text(
                            'No workouts logged yet. Start one above — it\'ll show up here.',
                            style: context.secondaryText,
                          ),
                        )
                      else
                        for (final s in recent) SessionTile(session: s),
                    ],
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

/// The routine to do next: what it holds, when it was last done, and Start.
/// A routine with no exercises offers to add some instead.
class _UpNextCard extends StatelessWidget {
  const _UpNextCard({required this.next});
  final NextWorkout next;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final routine = next.routine;
    final items = context.watch<RoutineStore>().itemsFor(routine.id);
    final library = context.watch<LibraryStore>();
    final exercises = items.map((i) => library.find(i.exerciseId)).nonNulls.toList();
    final groups = exercises.map((e) => e.muscleGroup).toSet();

    return GlassPanel(
      padding: const EdgeInsets.all(AppSpacing.cardInset),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(routine.name,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: AppType.title(40, color: p.textPrimary)),
          const SizedBox(height: AppSpacing.sm),
          Text(
            '${lastDoneLabel(next.lastDone)} · ${plural(items.length, 'exercise')}',
            style: context.secondaryText,
          ),
          if (groups.isNotEmpty) ...[
            const SizedBox(height: AppSpacing.md),
            Wrap(
              spacing: 14,
              runSpacing: 6,
              children: [for (final g in groups) MuscleTag(g)],
            ),
          ],
          if (exercises.isNotEmpty) ...[
            const SizedBox(height: AppSpacing.sm),
            Text(
              exercises.map((e) => e.name).join(', '),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: context.secondaryText.copyWith(fontSize: 13),
            ),
          ],
          const SizedBox(height: AppSpacing.lg),
          if (next.needsExercises)
            GlassButton(
              label: 'Add exercises to start',
              icon: Icons.add_rounded,
              expand: true,
              onPressed: () => openRoutineBuilder(context, routine: routine),
            )
          else
            PrimaryButton(
              label: 'Start workout',
              icon: Icons.play_arrow_rounded,
              onPressed: () => startWorkout(context, routine: routine),
            ),
        ],
      ),
    );
  }
}

/// "Change": pick another routine for Up next. Picking doesn't start it,
/// so a stray tap never opens a workout.
class _ChangeSheet extends StatelessWidget {
  const _ChangeSheet({required this.routines, required this.current, required this.lastDone});

  final List<Routine> routines;
  final Routine current;
  final Map<String, DateTime> lastDone;

  @override
  Widget build(BuildContext context) {
    final store = context.watch<RoutineStore>();
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('Up next', style: Theme.of(context).textTheme.titleLarge),
        const SizedBox(height: AppSpacing.xs),
        Text('Choose the routine to start from Home.', style: context.secondaryText),
        const SizedBox(height: AppSpacing.sm),
        Flexible(
          // Rows paint their ink on this, above the sheet's glass.
          child: Material(
            type: MaterialType.transparency,
            child: RadioGroup<String>(
              groupValue: current.id,
              onChanged: (id) => Navigator.of(context).pop(store.find(id)),
              child: ListView(
                shrinkWrap: true,
                children: [
                  for (final r in routines)
                    RadioListTile<String>.adaptive(
                      value: r.id,
                      contentPadding: EdgeInsets.zero,
                      title: Text(r.name, maxLines: 1, overflow: TextOverflow.ellipsis),
                      subtitle: Text(
                        '${lastDoneLabel(lastDone[r.id])} · '
                        '${plural(store.itemsFor(r.id).length, 'exercise')}',
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }
}
