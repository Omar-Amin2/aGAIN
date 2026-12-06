import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../../models/routine.dart';
import '../../models/workout_session.dart';
import '../../screens/routine_builder_screen.dart';
import '../../screens/workout_launcher.dart';
import '../../services/next_workout.dart';
import '../../services/workout_estimate.dart';
import '../../state/history_store.dart';
import '../../state/library_store.dart';
import '../../state/routine_store.dart';
import '../../state/training_profile.dart';
import '../../theme/app_palette.dart';
import '../../theme/app_theme.dart';
import '../../utils/date_grouping.dart';
import '../adaptive.dart';
import '../glass_sheet.dart';
import '../history_calendar.dart' show pickPastWorkoutDay;
import '../press_scale.dart';
import '../program_sheets.dart' show choosePlan;
import '../session_tile.dart' show sessionTitle;
import '../../l10n/l10n.dart';

/// What the Start sheet's rows do.
enum _StartChoice { upNext, routine, freeform, repeat, past, plans, create }

/// Home's Start (workout-ui): every way into a workout in one sheet. Up
/// next first, highlighted (one tap to the usual), then another routine,
/// freeform, a past workout again, one done without the phone, and the
/// starter plans. Rows that have nothing behind them (no routines, no
/// history) are left out. The sheet closes before anything starts.
Future<void> showStartWorkoutSheet(BuildContext context, {required NextWorkout? next}) async {
  final routines = context.read<RoutineStore>();
  final history = context.read<HistoryStore>();
  final withExercises = [
    for (final r in routines.ownRoutines)
      if (routines.itemsFor(r.id).isNotEmpty) r,
  ];
  final upNext = next != null && !next.needsExercises ? next.routine : null;
  final choice = await showGlassSheet<_StartChoice>(
    context,
    builder: (_) => MultiProvider(
      providers: [
        ChangeNotifierProvider.value(value: routines),
        ChangeNotifierProvider.value(value: context.read<LibraryStore>()),
        ChangeNotifierProvider.value(value: context.read<TrainingProfile>()),
      ],
      child: _StartSheet(
        upNext: upNext,
        otherRoutines: withExercises.where((r) => r.id != upNext?.id).length,
        anyRoutine: routines.routines.isNotEmpty,
        anyHistory: history.sessions.isNotEmpty,
      ),
    ),
  );
  if (choice == null || !context.mounted) return;
  switch (choice) {
    case _StartChoice.upNext:
      await startWorkout(context, routine: upNext);
    case _StartChoice.routine:
      final lastDone = NextWorkout.lastDoneByRoutine(history.sessions);
      final picked = await showAdaptiveChooser<String>(
        context,
        sheet: true,
        title: tr('Pick a routine'),
        options: [
          for (final r in withExercises)
            ChooserOption(
              value: r.id,
              label: r.name,
              icon: Icons.fitness_center_rounded,
              detail: [
                if (r.id == upNext?.id) tr('Up next'),
                lastDoneLabel(lastDone[r.id]),
                plural(routines.itemsFor(r.id).length, 'exercise'),
              ].join(' · '),
            ),
        ],
      );
      if (picked == null || !context.mounted) return;
      await startWorkout(context, routine: routines.find(picked));
    case _StartChoice.freeform:
      await startWorkout(context);
    case _StartChoice.repeat:
      final recent = history.sessions.take(8).toList();
      final locale = Localizations.localeOf(context).toString();
      final picked = await showAdaptiveChooser<WorkoutSession>(
        context,
        sheet: true,
        title: tr('Repeat a past workout'),
        message: tr('The same exercises and sets as that day.'),
        options: [
          for (final s in recent)
            ChooserOption(
              value: s,
              label: sessionTitle(context, s),
              icon: Icons.replay_rounded,
              detail: DateFormat.MMMEd(locale).format(s.date),
            ),
        ],
      );
      if (picked == null || !context.mounted) return;
      await startWorkout(context, repeat: picked);
    case _StartChoice.past:
      await pickPastWorkoutDay(context);
    case _StartChoice.plans:
      await choosePlan(context);
    case _StartChoice.create:
      await openRoutineBuilder(context);
  }
}

class _StartSheet extends StatelessWidget {
  const _StartSheet({
    required this.upNext,
    required this.otherRoutines,
    required this.anyRoutine,
    required this.anyHistory,
  });

  final Routine? upNext;
  final int otherRoutines;
  final bool anyRoutine;
  final bool anyHistory;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    void pick(_StartChoice c) => Navigator.of(context).pop(c);
    final next = upNext;
    String? nextFacts;
    if (next != null) {
      final store = context.watch<RoutineStore>();
      final items = store.itemsFor(next.id);
      final estimate = WorkoutEstimate.labelFor(
        items,
        library: context.watch<LibraryStore>(),
        training: context.watch<TrainingProfile>(),
      );
      nextFacts = [tr('Up next'), plural(items.length, 'exercise'), ?estimate].join(' · ');
    }
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(tr('Start a workout'), style: AppType.title(26, color: p.textPrimary)),
        const SizedBox(height: AppSpacing.md),
        Flexible(
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (next != null)
                  StartOption(
                    icon: Icons.play_arrow_rounded,
                    title: next.name,
                    subtitle: nextFacts!,
                    highlighted: true,
                    onTap: () => pick(_StartChoice.upNext),
                  ),
                if (otherRoutines > 0)
                  StartOption(
                    icon: Icons.list_alt_rounded,
                    title: next == null ? tr('Start a routine') : tr('Pick another routine'),
                    subtitle: plural(otherRoutines + (next == null ? 0 : 1), 'routine'),
                    onTap: () => pick(_StartChoice.routine),
                  ),
                StartOption(
                  icon: Icons.bolt_rounded,
                  title: tr('Freeform workout'),
                  subtitle: tr('Start empty, add as you go'),
                  onTap: () => pick(_StartChoice.freeform),
                ),
                if (anyHistory)
                  StartOption(
                    icon: Icons.replay_rounded,
                    title: tr('Repeat a past workout'),
                    subtitle: tr('Do a workout you logged again'),
                    onTap: () => pick(_StartChoice.repeat),
                  ),
                StartOption(
                  icon: Icons.history_rounded,
                  title: tr('Log a past workout'),
                  subtitle: tr('One you did without the app'),
                  onTap: () => pick(_StartChoice.past),
                ),
                StartOption(
                  icon: Icons.auto_awesome_rounded,
                  title: tr('Starter plans'),
                  subtitle: tr('Follow a ready-made program'),
                  onTap: () => pick(_StartChoice.plans),
                ),
                if (!anyRoutine)
                  StartOption(
                    icon: Icons.add_rounded,
                    title: tr(kCreateRoutineLabel),
                    subtitle: tr('Save the exercises you do together'),
                    onTap: () => pick(_StartChoice.create),
                  ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

/// A row of the Start sheet: an icon in a disc, a large title and one
/// line under it. [highlighted] is Up next's, tinted, the sheet's first.
class StartOption extends StatelessWidget {
  const StartOption({
    super.key,
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onTap,
    this.highlighted = false,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback onTap;
  final bool highlighted;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final br = BorderRadius.circular(AppRadii.md);
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.sm),
      child: Semantics(
        button: true,
        label: '$title. $subtitle',
        excludeSemantics: true,
        child: PressScale(
          scale: 0.97,
          child: Material(
            color: highlighted ? p.primary : p.textPrimary.withValues(alpha: 0.06),
            shape: RoundedRectangleBorder(borderRadius: br),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: onTap,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md, vertical: 14),
                child: Row(
                  children: [
                    Container(
                      width: 44,
                      height: 44,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: highlighted ? p.onPrimary.withValues(alpha: 0.18) : p.accent.withValues(alpha: 0.18),
                      ),
                      child: Icon(icon, color: highlighted ? p.onPrimary : p.accentLarge),
                    ),
                    const SizedBox(width: AppSpacing.md),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 18,
                              fontWeight: FontWeight.w800,
                              color: highlighted ? p.onPrimary : p.textPrimary,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            subtitle,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 13.5,
                              color: highlighted ? p.onPrimary.withValues(alpha: 0.85) : p.textSecondary,
                            ),
                          ),
                        ],
                      ),
                    ),
                    Icon(
                      Icons.chevron_right_rounded,
                      color: highlighted ? p.onPrimary : p.textTertiary,
                    ),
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
