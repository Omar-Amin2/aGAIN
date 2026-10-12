import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../data/starter_programs.dart';
import '../models/program.dart';
import '../screens/program_picker_screen.dart';
import '../services/demo_service.dart';
import '../services/program_installer.dart';
import '../services/routine_sections.dart';
import '../services/stats_service.dart';
import '../state/history_store.dart';
import '../state/library_store.dart';
import '../state/routine_store.dart';
import '../state/settings_controller.dart';
import '../state/training_profile.dart';
import '../theme/app_palette.dart';
import '../theme/app_theme.dart';
import '../utils/units.dart';
import '../utils/validators.dart';
import 'adaptive.dart';
import 'buttons.dart';
import 'common.dart';
import 'number_entry.dart';
import 'rename_sheet.dart';
import 'undo_snack.dart';

/// What a button that opens the starter plans ([choosePlan]) says,
/// wherever it is: Home, the Routines page's Programs, the program editor
/// and the first run (owner feedback, UX round 2: one name for one action).
const kBrowseStarterPlansLabel = 'Browse starter plans';

/// "Browse starter plans" and Create › Starter plan (Hevy's Explore ›
/// Programs, free): the plan picker (`'/programs'`) for the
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
  // 5/3/1 plans its loads from training maxes: asked for here.
  var maxes = const <String, double>{};
  if (template.trainingMaxLifts.isNotEmpty) {
    final history = context.read<HistoryStore>();
    final records = StatsService.personalRecords(sessions: history.sessions, setsBySession: history.setsBySession);
    final given = await showGlassSheet<Map<String, double>>(
      context,
      builder: (_) => TrainingMaxSheet(
        template: template,
        unit: unit,
        suggested: {
          for (final r in records.records)
            if (template.trainingMaxLifts.contains(r.exerciseId) && r.bestOneRepMax > 0)
              r.exerciseId: TrainingMaxSheet.fromOneRepMax(r.bestOneRepMax, unit),
        },
      ),
    );
    if (given == null || !context.mounted) return null;
    maxes = given;
  }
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
    final installed = await installer.install(template, unit, trainingMaxes: maxes);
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
/// routines. History doesn't change. The snackbar's Undo runs it again.
Future<bool> confirmEndProgram(BuildContext context, Program program) async {
  final routines = context.read<RoutineStore>();
  final messenger = ScaffoldMessenger.of(context);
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
    showUndoSnack(messenger, '${program.name} ended.',
        undo: () => routines.resumeProgram(program.id),
        failed: "Couldn't start ${program.name} again. Try again.");
    return true;
  } catch (e) {
    debugPrint('Program ${program.id} not ended: $e');
    if (context.mounted) showSnack(context, "Couldn't end ${program.name}. Try again.");
    return false;
  }
}

/// An ended program's ⋯ › Start again: it runs again where its rotation
/// left off, and the program running now ends (its workouts stay in the
/// routines). Asks first only when another program runs.
Future<void> startProgramAgain(BuildContext context, Program program) async {
  final routines = context.read<RoutineStore>();
  final messenger = ScaffoldMessenger.of(context);
  final running = routines.activeProgram;
  if (running != null && running.id != program.id) {
    final ok = await confirmDialog(
      context,
      title: 'Start ${program.name} again?',
      message: '${running.name} ends; its workouts stay in your routines. '
          'Up next follows ${program.name}.',
      confirmLabel: 'Start again',
      destructive: false,
    );
    if (!ok || !context.mounted) return;
  }
  try {
    await routines.resumeProgram(program.id);
    _say(messenger, '${program.name} is your plan again. Up next follows it.');
  } catch (e) {
    debugPrint('Program ${program.id} not started again: $e');
    _say(messenger, "Couldn't start ${program.name} again. Try again.");
  }
}

/// A program's ⋯ › Rename (the editor renames it too).
Future<void> renameProgram(BuildContext context, Program program) async {
  final routines = context.read<RoutineStore>();
  final messenger = ScaffoldMessenger.of(context);
  final name = await showRenameSheet(
    context,
    title: 'Rename program',
    label: 'Program name',
    initial: program.name,
    problem: ProgramNames.problem,
    save: (name) => routines.renameProgram(program.id, name),
    failed: "Couldn't rename the program. Try again.",
    maxLength: ProgramNames.maxLength,
  );
  if (name != null) _say(messenger, 'Renamed "${program.name}" to "$name".');
}

/// A program's ⋯ › Delete program (and the editor's Delete), a starter
/// program installed or one of the lifter's own: a sheet asks whether its
/// routines stay ("Keep its routines in My routines", the default) or go
/// too, then it goes, with Undo. Workout history is never deleted.
/// Completes with whether it was deleted.
Future<bool> confirmDeleteProgram(BuildContext context, Program program,
    {ScaffoldMessengerState? messenger}) async {
  final routines = context.read<RoutineStore>();
  final history = context.read<HistoryStore>();
  final m = messenger ?? ScaffoldMessenger.of(context);
  final withRoutines = await showGlassSheet<bool>(
    context,
    builder: (_) => DeleteProgramSheet(program: program),
  );
  if (withRoutines == null) return false;
  try {
    final removed = await routines.deleteProgram(program.id, withRoutines: withRoutines);
    await history.reread(removed.sessions.keys);
    final count = removed.routines.length;
    showUndoSnack(
      m,
      withRoutines && count > 0
          ? 'Deleted ${program.name} and ${count == 1 ? 'its routine' : 'its $count routines'}.'
          : 'Deleted ${program.name}. Its routines are in ${RoutineSection.mineTitle}.',
      undo: () async {
        await routines.restore(removed);
        await history.reread(removed.sessions.keys);
      },
      failed: "Couldn't bring back ${program.name}. Try again.",
    );
    return true;
  } catch (e) {
    debugPrint('Program ${program.id} not deleted: $e');
    _say(m, "Couldn't delete ${program.name}. Try again.");
    return false;
  }
}

void _say(ScaffoldMessengerState messenger, String text) => messenger
  ..hideCurrentSnackBar()
  ..showSnackBar(SnackBar(content: Text(text)));

/// Delete program's question: keep its routines (the default) or delete
/// them too. Pops true to delete them, false to keep them, null for
/// Cancel.
class DeleteProgramSheet extends StatefulWidget {
  const DeleteProgramSheet({super.key, required this.program});

  final Program program;

  @override
  State<DeleteProgramSheet> createState() => _DeleteProgramSheetState();
}

class _DeleteProgramSheetState extends State<DeleteProgramSheet> {
  bool _withRoutines = false;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final days = context.watch<RoutineStore>().routinesIn(widget.program.id);
    final names = days.map((r) => r.name).join(', ');
    final n = days.length;
    return SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('Delete ${widget.program.name}?', style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: AppSpacing.xs),
          Text('Your workout history stays either way.', style: context.secondaryText),
          const SizedBox(height: AppSpacing.sm),
          Material(
            type: MaterialType.transparency,
            child: RadioGroup<bool>(
              groupValue: _withRoutines,
              onChanged: (v) => setState(() => _withRoutines = v ?? false),
              child: Column(
                children: [
                  RadioListTile<bool>.adaptive(
                    value: false,
                    contentPadding: EdgeInsets.zero,
                    title: Text('Keep its routines in ${RoutineSection.mineTitle}'),
                    subtitle: Text(n == 0
                        ? 'It has no routines left.'
                        : '${n == 1 ? 'Its routine stays' : 'Its $n routines stay'}, '
                            'to start or edit like any other.'),
                  ),
                  RadioListTile<bool>.adaptive(
                    value: true,
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Delete its routines too'),
                    subtitle: n == 0
                        ? null
                        : Text(names, maxLines: 2, overflow: TextOverflow.ellipsis),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: AppSpacing.lg),
          GlassButton(
            label: 'Delete program',
            icon: Icons.delete_outline_rounded,
            color: p.dangerText,
            expand: true,
            onPressed: () => Navigator.of(context).pop(_withRoutines),
          ),
          const SizedBox(height: AppSpacing.xs),
          Center(
            child: AdaptiveTextButton(
              label: 'Cancel',
              onPressed: () => Navigator.of(context).pop(),
            ),
          ),
        ],
      ),
    );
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
          Text(
              [
                status,
                plural(days.length, 'workout'),
                if (current.daysPerWeek case final n?) '${plural(n, 'day')} a week',
              ].join(' · '),
              style: TextStyle(color: p.accentText, fontWeight: FontWeight.w600)),
          if (template != null) ...[
            const SizedBox(height: AppSpacing.sm),
            Text(template.blurb, style: context.secondaryText),
          ] else if (current.isCustom) ...[
            const SizedBox(height: AppSpacing.sm),
            Text('Your own program: its routines, in the order you set.',
                style: context.secondaryText),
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

/// Starting a program that plans loads from training maxes (5/3/1): one
/// per lift, each prefilled from the lifter's history ([suggested]: 90% of
/// the best estimated 1RM, [fromOneRepMax]) and changed by a tap. Returns
/// them in kg, or null when the lifter backs out.
class TrainingMaxSheet extends StatefulWidget {
  const TrainingMaxSheet({super.key, required this.template, required this.unit, this.suggested = const {}});

  final ProgramTemplate template;
  final WeightUnit unit;

  /// Kilograms by exercise id.
  final Map<String, double> suggested;

  /// 90% of [oneRepMaxKg], rounded down to [unit]'s step: Wendler's
  /// training max.
  static double fromOneRepMax(double oneRepMaxKg, WeightUnit unit) {
    final steps = (unit.fromKg(oneRepMaxKg * 0.9) / unit.step).floor();
    return unit.toKg(steps * unit.step);
  }

  @override
  State<TrainingMaxSheet> createState() => _TrainingMaxSheetState();
}

class _TrainingMaxSheetState extends State<TrainingMaxSheet> {
  late final Map<String, double> _maxes = {...widget.suggested};

  Future<void> _edit(String id, String name) async {
    final unit = widget.unit;
    final now = _maxes[id];
    final value = await showNumberEntry(
      context,
      title: '$name training max',
      initial: now == null ? 0 : unit.fromKg(now),
      kind: NumberKind.decimal,
      min: unit.step,
      max: Validators.maxWeight,
      suffix: unit.label,
    );
    if (value == null || !mounted) return;
    setState(() => _maxes[id] = unit.toKg(value.toDouble()));
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final library = context.read<LibraryStore>();
    final lifts = widget.template.trainingMaxLifts;
    final ready = lifts.every((id) => (_maxes[id] ?? 0) > 0);
    return SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('Your training maxes', style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: 4),
          Text(
            "${widget.template.name}'s weights are percentages of these: about 90% of the most "
            'you can lift once. Start light; you can change them in each routine.',
            style: TextStyle(color: p.textSecondary),
          ),
          const SizedBox(height: AppSpacing.md),
          for (final id in lifts)
            Material(
              type: MaterialType.transparency,
              child: ListTile(
                contentPadding: const EdgeInsets.symmetric(horizontal: AppSpacing.sm),
                minTileHeight: 56,
                title: Text(library.find(id)?.name ?? id,
                    style: TextStyle(color: p.textPrimary, fontWeight: FontWeight.w600)),
                subtitle: widget.suggested.containsKey(id) && _maxes[id] == widget.suggested[id]
                    ? Text('From your history', style: TextStyle(color: p.textSecondary))
                    : null,
                trailing: Text(
                  _maxes[id] == null ? 'Set' : widget.unit.format(_maxes[id]!),
                  style: TextStyle(color: p.accentText, fontWeight: FontWeight.w700, fontSize: 16),
                ),
                onTap: () => _edit(id, library.find(id)?.name ?? id),
              ),
            ),
          const SizedBox(height: AppSpacing.lg),
          PrimaryButton(
            label: ready ? 'Start ${widget.template.name}' : 'Set every training max',
            onPressed: ready ? () => Navigator.pop(context, Map<String, double>.of(_maxes)) : null,
          ),
        ],
      ),
    );
  }
}

