import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../data/starter_programs.dart';
import '../models/program.dart';
import '../screens/program_picker_screen.dart';
import '../services/demo_service.dart';
import '../services/program_installer.dart';
import '../state/library_store.dart';
import '../state/routine_store.dart';
import '../state/settings_controller.dart';
import '../state/training_profile.dart';
import '../theme/app_palette.dart';
import '../theme/app_theme.dart';
import '../utils/units.dart';
import 'adaptive.dart';
import 'buttons.dart';
import 'common.dart';

/// Home's "See plans" and the Routines tab's "Starter plans" (Hevy's
/// Explore › Programs, free): the plan picker (`'/programs'`) for the
/// lifter's level, days and equipment, recommended plans first; then the
/// picked plan's preview, and on "Start plan" its installation
/// ([startPlan]). Returns the program started, or null.
Future<InstalledProgram?> choosePlan(BuildContext context) async {
  final training = context.read<TrainingProfile>();
  final template = await pickProgram(
    context,
    level: training.effectiveLevel,
    days: training.daysPerWeek,
    equipment: training.equipment,
  );
  if (template == null || !context.mounted) return null;
  return startPlan(context, template);
}

/// Shows [template] ([ProgramPreviewSheet]) and, on "Start plan", installs
/// it in the lifter's unit (`ProgramInstaller`, one transaction: the
/// program running now ends, the new days join the routines and Up next
/// follows them). A snackbar says what happened. Returns the program, or
/// null when the lifter cancelled or the install failed (nothing changed).
Future<InstalledProgram?> startPlan(BuildContext context, ProgramTemplate template) async {
  final routines = context.read<RoutineStore>();
  final library = context.read<LibraryStore>();
  final unit = context.read<SettingsController>().unit;
  final start = await showGlassSheet<bool>(
    context,
    builder: (_) => ProgramPreviewSheet(template: template, unit: unit),
  );
  if (start != true || !context.mounted) return null;
  final messenger = ScaffoldMessenger.of(context);
  void snack(String text) => messenger
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(text)));
  final installer = ProgramInstaller(
    routines: routines,
    findExercise: library.find,
    prefetch: context.read<DemoService>().prefetch,
  );
  try {
    final installed = await installer.install(template, unit);
    snack('${template.name} is in your routines. Up next: ${installed.first.name}.');
    return installed;
  } catch (e) {
    debugPrint('${template.id} not started: $e');
    snack("Couldn't start ${template.name}. Try again.");
    return null;
  }
}

/// "End program": asks first, then ends [program]. Its days stay in the
/// routines, in its section, and Up next goes back to the lifter's own
/// routines. History doesn't change.
Future<bool> confirmEndProgram(BuildContext context, Program program) async {
  final routines = context.read<RoutineStore>();
  final days = routines.routinesIn(program.id).length;
  final ok = await confirmDialog(
    context,
    title: 'End ${program.name}?',
    message: '${days == 1 ? 'Its workout stays' : 'Its $days workouts stay'} in your '
        "routines, and Up next goes back to your own. Your history doesn't change.",
    confirmLabel: 'End program',
  );
  if (!ok || !context.mounted) return false;
  try {
    await routines.endProgram(program.id);
    if (context.mounted) showSnack(context, '${program.name} ended.');
    return true;
  } catch (e) {
    debugPrint('Program ${program.id} not ended: $e');
    if (context.mounted) showSnack(context, "Couldn't end ${program.name}. Try again.");
    return false;
  }
}

/// "Program details": what [program] is, when it started (or ended), how it
/// progresses, and its days as they are now.
Future<void> showProgramDetails(BuildContext context, Program program) =>
    showGlassSheet<void>(context, builder: (_) => ProgramDetailsSheet(program: program));

/// A plan before it starts: its workouts with their targets and start
/// weights in [unit], how it progresses, and what starting it does. Pops
/// true for "Start plan".
class ProgramPreviewSheet extends StatelessWidget {
  const ProgramPreviewSheet({super.key, required this.template, required this.unit});

  final ProgramTemplate template;
  final WeightUnit unit;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final routines = context.read<RoutineStore>();
    final running = routines.activeProgram;
    final days = ProgramInstaller.plan(
      template,
      unit: unit,
      findExercise: context.read<LibraryStore>().find,
      takenNames: routines.routines.map((r) => r.name),
    );
    final already = running != null &&
        running.templateId == template.id &&
        routines.routinesIn(running.id).isNotEmpty;
    final minutes = days.isEmpty ? 0 : (days.first.estimate.inSeconds / 300).round() * 5;
    final facts = [
      plural(days.length, 'workout'),
      if (minutes > 0) 'about $minutes min each',
    ].join(' · ');
    return SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Semantics(
            header: true,
            child: Text(template.name, style: AppType.title(26, color: p.textPrimary)),
          ),
          const SizedBox(height: AppSpacing.xs),
          Text(facts, style: TextStyle(color: p.accentText, fontWeight: FontWeight.w600)),
          const SizedBox(height: AppSpacing.sm),
          Text(template.blurb, style: context.secondaryText),
          for (final day in days) ...[
            const SizedBox(height: AppSpacing.lg),
            Text(day.name, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 17)),
            const SizedBox(height: AppSpacing.xs),
            for (final item in day.items)
              _Line(item.exercise.name, '${item.targetLabel} · ${item.weightLabel(unit)}'),
          ],
          if (days.isEmpty) ...[
            const SizedBox(height: AppSpacing.md),
            Text("This plan's exercises aren't in your library.",
                style: TextStyle(color: p.dangerText)),
          ],
          const SizedBox(height: AppSpacing.lg),
          const Text('How it progresses', style: TextStyle(fontWeight: FontWeight.w700)),
          const SizedBox(height: AppSpacing.xs),
          Text(template.howItProgresses, style: context.secondaryText),
          const SizedBox(height: AppSpacing.lg),
          Text(
            already
                ? "It's your plan now."
                : [
                    'Its workouts join your routines and Up next follows them. Yours stay.',
                    if (running != null)
                      '${running.name} ends; its workouts stay in your routines.',
                  ].join(' '),
            style: context.secondaryText,
          ),
          const SizedBox(height: AppSpacing.lg),
          if (!already && days.isNotEmpty)
            PrimaryButton(
              label: 'Start plan',
              icon: Icons.play_arrow_rounded,
              height: 48,
              onPressed: () => Navigator.of(context).pop(true),
            ),
          const SizedBox(height: AppSpacing.xs),
          Center(
            child: AdaptiveTextButton(
              label: already || days.isEmpty ? 'Close' : 'Cancel',
              onPressed: () => Navigator.of(context).pop(false),
            ),
          ),
        ],
      ),
    );
  }
}

/// A program the lifter enrolled in: running or ended, since when, how it
/// progresses (when this build ships its template) and the days it has
/// left, with their exercises.
class ProgramDetailsSheet extends StatelessWidget {
  const ProgramDetailsSheet({super.key, required this.program});

  final Program program;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final routines = context.watch<RoutineStore>();
    final library = context.watch<LibraryStore>();
    // The store's copy: it may have ended since the sheet opened.
    final current = routines.findProgram(program.id) ?? program;
    final template = StarterPrograms.byId(current.templateId);
    final days = routines.routinesIn(current.id);
    final date = DateFormat.yMMMd();
    final archived = current.archivedAt;
    final status = archived == null
        ? 'Running since ${date.format(current.startedAt)}'
        : 'Ended ${date.format(archived)}';
    return SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Semantics(
            header: true,
            child: Text(current.name, style: AppType.title(26, color: p.textPrimary)),
          ),
          const SizedBox(height: AppSpacing.xs),
          Text('$status · ${plural(days.length, 'workout')}',
              style: TextStyle(color: p.accentText, fontWeight: FontWeight.w600)),
          if (template != null) ...[
            const SizedBox(height: AppSpacing.sm),
            Text(template.blurb, style: context.secondaryText),
          ],
          for (final (i, day) in days.indexed) ...[
            const SizedBox(height: AppSpacing.lg),
            Text('${i + 1}. ${day.name}',
                style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 17)),
            const SizedBox(height: AppSpacing.xs),
            for (final item in routines.itemsFor(day.id))
              _Line(
                library.find(item.exerciseId)?.name ?? 'Unknown exercise',
                '${item.targetSets} × ${item.targetRepsLabel}',
              ),
          ],
          if (template != null) ...[
            const SizedBox(height: AppSpacing.lg),
            const Text('How it progresses', style: TextStyle(fontWeight: FontWeight.w700)),
            const SizedBox(height: AppSpacing.xs),
            Text(template.howItProgresses, style: context.secondaryText),
          ],
          const SizedBox(height: AppSpacing.lg),
          Text(
            archived == null
                ? 'Up next rotates through these in order. Edit them like any routine.'
                : 'These are your routines now. Edit, start or delete them like any other.',
            style: context.secondaryText,
          ),
          const SizedBox(height: AppSpacing.md),
          Center(
            child: AdaptiveTextButton(
              label: 'Close',
              onPressed: () => Navigator.of(context).pop(),
            ),
          ),
        ],
      ),
    );
  }
}

/// An exercise and its target, the target on the right.
class _Line extends StatelessWidget {
  const _Line(this.name, this.target);

  final String name;
  final String target;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(vertical: AppSpacing.xs),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(child: Text(name)),
            const SizedBox(width: AppSpacing.sm),
            Flexible(
              child: Text(target, textAlign: TextAlign.end, style: context.secondaryText),
            ),
          ],
        ),
      );
}
