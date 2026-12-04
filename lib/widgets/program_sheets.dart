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
import '../services/training_max_raise.dart';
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
import '../l10n/l10n.dart';

/// What a button that opens the starter plans ([choosePlan]) says,
/// wherever it is: Home, the Routines page's Programs, the program editor
/// and the first run (owner feedback, UX round 2: one name for one action).
const kBrowseStarterPlansLabel = 'Browse starter plans';

/// "Browse starter plans" and Create › Starter plan (Hevy's Explore ›
/// Programs, free): the plan picker (`'/programs'`) for the
/// lifter's level, days and equipment, recommended plans first; then the
/// picked plan's preview over the list, so Cancel goes back to it to
/// compare another, and on "Start plan" its installation ([installPlan]).
/// Returns the program started, or null.
Future<InstalledProgram?> choosePlan(BuildContext context) async {
  final training = context.read<TrainingProfile>();
  final template = await pickProgram(
    context,
    level: training.effectiveLevel,
    days: training.daysPerWeek,
    equipment: training.equipment,
    confirm: previewPlan,
  );
  if (template == null || !context.mounted) return null;
  return installPlan(context, template);
}

/// [previewPlan], then on "Start plan" [installPlan]. Returns the program,
/// or null when the lifter cancelled or the install failed (nothing
/// changed).
Future<InstalledProgram?> startPlan(BuildContext context, ProgramTemplate template) async {
  if (!await previewPlan(context, template) || !context.mounted) return null;
  return installPlan(context, template);
}

/// Shows [template] ([ProgramPreviewSheet]) in the lifter's unit; true for
/// "Start plan".
Future<bool> previewPlan(BuildContext context, ProgramTemplate template) async {
  final unit = context.read<SettingsController>().unit;
  final start = await showGlassSheet<bool>(
    context,
    builder: (_) => ProgramPreviewSheet(template: template, unit: unit),
  );
  return start == true;
}

/// Installs [template] in the lifter's unit (`ProgramInstaller`, one
/// transaction: the program running now ends, the new days join the
/// routines and Up next follows them), its training maxes asked first
/// ([askTrainingMaxes]). A snackbar says what happened. Returns the
/// program, or null when the lifter backed out or the install failed
/// (nothing changed).
Future<InstalledProgram?> installPlan(BuildContext context, ProgramTemplate template) async {
  final routines = context.read<RoutineStore>();
  final library = context.read<LibraryStore>();
  final unit = context.read<SettingsController>().unit;
  final maxes = await askTrainingMaxes(context, template, unit);
  if (maxes == null || !context.mounted) return null;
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
    snack(tr('{0} is in your routines. Up next: {1}.', [tr(template.name), installed.first.name]));
    return installed;
  } catch (e) {
    debugPrint('${template.id} not started: $e');
    snack(tr('Couldn\'t start {0}. Try again.', [tr(template.name)]));
    return null;
  }
}

/// 5/3/1 plans its loads from training maxes: [TrainingMaxSheet] asks for
/// [template]'s, in [unit], suggested from the lifter's history. Starting
/// the plan from Home, the Routines page or onboarding's plan page asks the
/// same. Completes with them in kg, `const {}` for a plan without any, or
/// null when the lifter backed out (start nothing).
Future<Map<String, double>?> askTrainingMaxes(BuildContext context, ProgramTemplate template, WeightUnit unit) {
  if (template.trainingMaxLifts.isEmpty) return Future.value(const <String, double>{});
  final history = context.read<HistoryStore>();
  final records = StatsService.personalRecords(sessions: history.sessions, setsBySession: history.setsBySession);
  return showGlassSheet<Map<String, double>>(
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
}

/// "End program": asks first, then ends [program]. Its days stay in the
/// routines, in its section, and Up next waits for another program to
/// start (owner, 4 Dec: `offeredNext`). History doesn't change. The
/// snackbar's Undo runs it again.
Future<bool> confirmEndProgram(BuildContext context, Program program) async {
  final routines = context.read<RoutineStore>();
  final messenger = ScaffoldMessenger.of(context);
  final days = routines.routinesIn(program.id).length;
  final ok = await confirmDialog(
    context,
    title: tr('End {0}?', [program.name]),
    // Whole sentences, so Arabic has no English in the middle.
    message: days == 1
        ? tr('Its routine stays in Routines, and Up next waits until you start a program. '
            'Your history doesn\'t change.')
        : tr('Its {0} stay in Routines, and Up next waits until you start a program. '
            'Your history doesn\'t change.', [plural(days, 'routine')]),
    confirmLabel: tr('End program'),
  );
  if (!ok || !context.mounted) return false;
  try {
    await routines.endProgram(program.id);
    showUndoSnack(messenger, tr('{0} ended.', [program.name]),
        undo: () => routines.resumeProgram(program.id),
        failed: tr('Couldn\'t start {0} again. Try again.', [program.name]));
    return true;
  } catch (e) {
    debugPrint('Program ${program.id} not ended: $e');
    if (context.mounted) showSnack(context, tr('Couldn\'t end {0}. Try again.', [program.name]));
    return false;
  }
}

/// An ended program's ⋯ › Start again: it runs again where its rotation
/// left off, and the program running now ends (its routines stay). Asks
/// first only when another program runs.
Future<void> startProgramAgain(BuildContext context, Program program) async {
  final routines = context.read<RoutineStore>();
  final messenger = ScaffoldMessenger.of(context);
  final running = routines.activeProgram;
  if (running != null && running.id != program.id) {
    final ok = await confirmDialog(
      context,
      title: tr('Start {0} again?', [program.name]),
      message: tr('{0} ends; you keep its routines. Up next follows {1}.', [running.name, program.name]),
      confirmLabel: tr('Start again'),
      destructive: false,
    );
    if (!ok || !context.mounted) return;
  }
  try {
    await routines.resumeProgram(program.id);
    _say(messenger, tr('{0} is your plan again. Up next follows it.', [program.name]));
  } catch (e) {
    debugPrint('Program ${program.id} not started again: $e');
    _say(messenger, tr('Couldn\'t start {0} again. Try again.', [program.name]));
  }
}

/// A program's ⋯ › Rename (the editor renames it too).
Future<void> renameProgram(BuildContext context, Program program) async {
  final routines = context.read<RoutineStore>();
  final messenger = ScaffoldMessenger.of(context);
  final name = await showRenameSheet(
    context,
    title: tr('Rename program'),
    label: tr('Program name'),
    initial: program.name,
    problem: ProgramNames.problem,
    save: (name) => routines.renameProgram(program.id, name),
    failed: tr('Couldn\'t rename the program. Try again.'),
    maxLength: ProgramNames.maxLength,
  );
  if (name != null) _say(messenger, tr('Renamed "{0}" to "{1}".', [program.name, name]));
}

/// A program's ⋯ › Delete program (and the editor's Delete), a starter
/// program installed or one of the lifter's own: a sheet asks whether its
/// routines stay ("Keep its routines in My workouts", the default) or go
/// too, then it goes, with Undo. My workouts goes only with its routines
/// (nothing comes after it). Workout history is never deleted. Completes
/// with whether it was deleted.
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
    // Kept days go to My workouts (RoutineRepository.removeIn).
    showUndoSnack(
      m,
      withRoutines && count > 0
          ? count == 1
              ? tr('Deleted {0} and its routine.', [program.name])
              : tr('Deleted {0} and its {1}.', [program.name, plural(count, 'routine')])
          : tr('Deleted {0}. Its routines are in {1}.', [program.name, tr('My workouts')]),
      undo: () async {
        await routines.restore(removed);
        await history.reread(removed.sessions.keys);
      },
      failed: tr('Couldn\'t bring back {0}. Try again.', [program.name]),
    );
    return true;
  } catch (e) {
    debugPrint('Program ${program.id} not deleted: $e');
    _say(m, tr('Couldn\'t delete {0}. Try again.', [program.name]));
    return false;
  }
}

void _say(ScaffoldMessengerState messenger, String text) => messenger
  ..hideCurrentSnackBar()
  ..showSnackBar(SnackBar(content: Text(text)));

/// Delete program's question: keep its routines (the default; they go to
/// My workouts) or delete them too. My workouts has no question: nothing
/// comes after it, so its routines go with it (to Recently deleted), as
/// keeping them would only make it again. Pops true to delete them, false
/// to keep them, null for Cancel.
class DeleteProgramSheet extends StatefulWidget {
  const DeleteProgramSheet({super.key, required this.program});

  final Program program;

  @override
  State<DeleteProgramSheet> createState() => _DeleteProgramSheetState();
}

class _DeleteProgramSheetState extends State<DeleteProgramSheet> {
  late final bool _mine = context.read<RoutineStore>().isMyWorkouts(widget.program);
  late bool _withRoutines = _mine;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final days = context.watch<RoutineStore>().routinesIn(widget.program.id);
    final names = days.map((r) => r.name).join(listComma);
    final n = days.length;
    return SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(tr('Delete {0}?', [widget.program.name]), style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: AppSpacing.xs),
          Text(tr('Your workout history stays either way.'), style: context.secondaryText),
          // My workouts keeps the routines in no other program: there is
          // nowhere for them to go but with it.
          if (_mine) ...[
            const SizedBox(height: AppSpacing.xs),
            Text(
                tr('It holds your routines that are in no other program, so they go with it. '
                    'Recently deleted keeps them for {0} days.', [RoutineStore.deletedRetention.inDays]),
                style: context.secondaryText),
          ],
          const SizedBox(height: AppSpacing.sm),
          Material(
            type: MaterialType.transparency,
            child: RadioGroup<bool>(
              groupValue: _withRoutines,
              onChanged: (v) => setState(() => _withRoutines = v ?? false),
              child: Column(
                children: [
                  if (!_mine)
                    RadioListTile<bool>.adaptive(
                      value: false,
                      contentPadding: EdgeInsets.zero,
                      title: Text(tr('Keep its routines in {0}', [tr('My workouts')])),
                      subtitle: Text(n == 0
                          ? tr('It has no routines left.')
                          : n == 1
                          ? tr('Its routine stays, to start or edit like any other.')
                          : tr('Its {0} stay, to start or edit like any other.', [plural(n, 'routine')])),
                    ),
                  RadioListTile<bool>.adaptive(
                    value: true,
                    contentPadding: EdgeInsets.zero,
                    title: Text(tr('Delete its routines too')),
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
            label: tr('Delete program'),
            icon: Icons.delete_outline_rounded,
            color: p.dangerText,
            expand: true,
            onPressed: () => Navigator.of(context).pop(_withRoutines),
          ),
          const SizedBox(height: AppSpacing.xs),
          Center(
            child: AdaptiveTextButton(
              label: tr('Cancel'),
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
      plural(days.length, 'routine'),
      if (minutes > 0) tr('about {0} min each', [minutes]),
    ].join(' · ');
    return SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Semantics(
            header: true,
            child: Text(tr(template.name), style: AppType.title(26, color: p.textPrimary)),
          ),
          const SizedBox(height: AppSpacing.xs),
          Text(facts, style: TextStyle(color: p.accentText, fontWeight: FontWeight.w600)),
          const SizedBox(height: AppSpacing.sm),
          Text(tr(template.blurb), style: context.secondaryText),
          for (final day in days) ...[
            const SizedBox(height: AppSpacing.lg),
            Text(tr(day.name), style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 17)),
            const SizedBox(height: AppSpacing.xs),
            for (final item in day.items)
              _Line(item.exercise.displayName, '${item.targetLabel} · ${item.weightLabel(unit)}'),
          ],
          if (days.isEmpty) ...[
            const SizedBox(height: AppSpacing.md),
            Text(tr('This plan\'s exercises aren\'t in your library.'),
                style: TextStyle(color: p.dangerText)),
          ],
          const SizedBox(height: AppSpacing.lg),
          Text(tr('How it progresses'), style: TextStyle(fontWeight: FontWeight.w700)),
          const SizedBox(height: AppSpacing.xs),
          Text(TrainingMaxRaise.progressIn(template.howItProgresses, unit), style: context.secondaryText),
          const SizedBox(height: AppSpacing.lg),
          Text(
            already
                ? tr('It\'s your plan now.')
                : [
                    tr('Its routines are added to yours and Up next follows them.'),
                    if (running != null)
                      tr('{0} ends; you keep its routines.', [running.name]),
                  ].join(' '),
            style: context.secondaryText,
          ),
          const SizedBox(height: AppSpacing.lg),
          if (!already && days.isNotEmpty)
            PrimaryButton(
              label: tr('Start plan'),
              icon: Icons.play_arrow_rounded,
              height: 48,
              onPressed: () => Navigator.of(context).pop(true),
            ),
          const SizedBox(height: AppSpacing.xs),
          Center(
            child: AdaptiveTextButton(
              label: already || days.isEmpty ? tr('Close') : tr('Cancel'),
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
    final unit = context.select<SettingsController, WeightUnit>((s) => s.unit);
    // The store's copy: it may have ended since the sheet opened.
    final current = routines.findProgram(program.id) ?? program;
    final template = StarterPrograms.byId(current.templateId);
    final days = routines.routinesIn(current.id);
    final date = DateFormat.yMMMd();
    final archived = current.archivedAt;
    final status = archived == null
        ? tr('Running since {0}', [date.format(current.startedAt)])
        : tr('Ended {0}', [date.format(archived)]);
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
                plural(days.length, 'routine'),
                if (current.daysPerWeek case final n?) tr('{0} a week', [plural(n, 'day')]),
              ].join(' · '),
              style: TextStyle(color: p.accentText, fontWeight: FontWeight.w600)),
          if (template != null) ...[
            const SizedBox(height: AppSpacing.sm),
            Text(tr(template.blurb), style: context.secondaryText),
          ] else if (current.isCustom) ...[
            const SizedBox(height: AppSpacing.sm),
            Text(tr('Your own program: its routines, in the order you set.'),
                style: context.secondaryText),
          ],
          for (final (i, day) in days.indexed) ...[
            const SizedBox(height: AppSpacing.lg),
            Text('${i + 1}. ${day.name}',
                style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 17)),
            const SizedBox(height: AppSpacing.xs),
            for (final item in routines.itemsFor(day.id))
              _Line(
                library.find(item.exerciseId)?.displayName ?? tr('Unknown exercise'),
                // As the preview showed it: a plan's sets and top load, so
                // 5/3/1's weeks don't all read "3 × 5".
                routineItemTargetLabel(item, unit),
              ),
          ],
          if (template != null) ...[
            const SizedBox(height: AppSpacing.lg),
            Text(tr('How it progresses'), style: TextStyle(fontWeight: FontWeight.w700)),
            const SizedBox(height: AppSpacing.xs),
            Text(TrainingMaxRaise.progressIn(template.howItProgresses, context.read<SettingsController>().unit),
                style: context.secondaryText),
          ],
          const SizedBox(height: AppSpacing.lg),
          Text(
            archived == null
                ? tr('Up next rotates through these in order. Edit them like any routine.')
                // Not filed or picked by Up next while it is there.
                : tr('Start or edit them here; Start again picks up where you left off. To file one in a folder or another program, use its ⋯ › Move to…, which takes it out of this one.'),
            style: context.secondaryText,
          ),
          const SizedBox(height: AppSpacing.md),
          Center(
            child: AdaptiveTextButton(
              label: tr('Close'),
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
  const TrainingMaxSheet({
    super.key,
    required this.template,
    required this.unit,
    this.suggested = const {},
    this.lifts,
    this.nextCycle = false,
    this.edit = false,
  });

  /// The program's template; null for a lifter's own program, asked only
  /// with [lifts] and [nextCycle] or [edit].
  final ProgramTemplate? template;
  final WeightUnit unit;

  /// Kilograms by exercise id.
  final Map<String, double> suggested;

  /// The lifts asked for; [template]'s by default.
  final List<String>? lifts;

  /// The next cycle's maxes, from this cycle's ([suggested]): a free
  /// lifter's "Cycle done" on the summary (F253), by hand where Pro's raise
  /// proposes them.
  final bool nextCycle;

  /// The program's maxes as they are ([suggested]), changed by hand from
  /// its ⋯ in Routines, all in one sheet (F253): free, as a max set in the
  /// builder is; the raise worked out from the "+" sets stays Pro's.
  final bool edit;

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
      title: tr('{0} training max', [name]),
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
    final lifts = widget.lifts ?? widget.template!.trainingMaxLifts;
    final ready = lifts.every((id) => (_maxes[id] ?? 0) > 0);
    final unit = widget.unit;
    return SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(widget.nextCycle ? tr('Next cycle') : tr('Your training maxes'),
              style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: 4),
          Text(
            widget.nextCycle
                ? tr('Raise your training maxes for the next one: about {0} on upper-body lifts, {1} on lower.',
                    [for (final lower in [false, true]) unit.format(TrainingMaxRaise.stepKg(lower, unit))])
                : widget.edit
                    ? tr('Every day of the program takes its weights from these. After each deload, raise them: about {0} on upper-body lifts, {1} on lower.',
                        [for (final lower in [false, true]) unit.format(TrainingMaxRaise.stepKg(lower, unit))])
                    : tr('{0}\'s weights are percentages of these: about 90% of the most you can lift once. Start light; you can change them in each routine.', [tr(widget.template!.name)]),
            style: TextStyle(color: p.textSecondary),
          ),
          const SizedBox(height: AppSpacing.md),
          for (final id in lifts)
            Material(
              type: MaterialType.transparency,
              child: ListTile(
                contentPadding: const EdgeInsets.symmetric(horizontal: AppSpacing.sm),
                minTileHeight: 56,
                title: Text(library.find(id)?.displayName ?? id,
                    style: TextStyle(color: p.textPrimary, fontWeight: FontWeight.w600)),
                subtitle: !widget.nextCycle &&
                        !widget.edit &&
                        widget.suggested.containsKey(id) &&
                        _maxes[id] == widget.suggested[id]
                    ? Text(tr('From your history'), style: TextStyle(color: p.textSecondary))
                    : null,
                trailing: Text(
                  // "Add", not "Set": in Arabic that key is the noun (a set of reps).
                  _maxes[id] == null ? tr('Add') : widget.unit.format(_maxes[id]!),
                  style: TextStyle(color: p.accentText, fontWeight: FontWeight.w700, fontSize: 16),
                ),
                onTap: () => _edit(id, library.find(id)?.displayName ?? id),
              ),
            ),
          const SizedBox(height: AppSpacing.lg),
          PrimaryButton(
            label: !ready
                ? tr('Set every training max')
                : widget.nextCycle
                    ? tr('Start the next cycle')
                    : widget.edit
                        ? tr('Save')
                        : tr('Start {0}', [tr(widget.template!.name)]),
            onPressed: ready ? () => Navigator.pop(context, Map<String, double>.of(_maxes)) : null,
          ),
        ],
      ),
    );
  }
}

