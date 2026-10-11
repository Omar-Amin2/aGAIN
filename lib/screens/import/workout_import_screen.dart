import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../../db/repositories/import_repository.dart';
import '../../services/document_picker.dart';
import '../../services/import/exercise_matcher.dart';
import '../../services/import/import_service.dart';
import '../../services/import/imported_workout.dart';
import '../../state/history_store.dart';
import '../../state/import_controller.dart';
import '../../state/library_store.dart';
import '../../state/live_workout.dart';
import '../../state/routine_store.dart';
import '../../state/settings_controller.dart';
import '../../state/training_profile.dart';
import '../../theme/app_palette.dart';
import '../../theme/app_theme.dart';
import '../../utils/units.dart';
import '../../widgets/buttons.dart';
import '../../widgets/common.dart';
import '../../widgets/glass.dart';
import 'import_mapping_sheet.dart';

/// The line onboarding (P5) and Settings use to offer the import.
const kImportPrompt = 'Coming from Strong or Hevy?';

/// The import's button: Settings › Data's row and the experienced lifter's
/// plan page.
const kImportLabel = 'Import from Strong or Hevy';

/// Opens the Strong / Hevy import (Settings › Data, and onboarding's
/// "Coming from Strong or Hevy?"). It works before onboarding is finished:
/// nothing in it depends on the lifter's level.
Future<void> openWorkoutImport(BuildContext context) => Navigator.of(context)
    .push(MaterialPageRoute<void>(builder: (_) => const WorkoutImportScreen()));

/// Strong, Hevy (and our own) CSV import: pick the file, review how its
/// exercises match the library, import with progress, and undo a batch.
class WorkoutImportScreen extends StatelessWidget {
  const WorkoutImportScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return ChangeNotifierProvider(
      create: (ctx) => ImportController(
        service: ctx.read<ImportService>(),
        picker: ctx.read<DocumentPicker>(),
        library: ctx.read<LibraryStore>(),
        routines: ctx.read<RoutineStore>(),
        history: ctx.read<HistoryStore>(),
        defaultUnit: ctx.read<SettingsController>().unit,
        restFor: ctx.read<TrainingProfile>().restFor,
        inOpenWorkout: ctx.read<LiveWorkout?>()?.holds,
      )..loadBatches(),
      child: const _ImportView(),
    );
  }
}

class _ImportView extends StatelessWidget {
  const _ImportView();

  @override
  Widget build(BuildContext context) {
    final c = context.watch<ImportController>();
    final importing = c.stage == ImportStage.importing;
    final reviewing = c.stage == ImportStage.review;
    return PopScope(
      // An import in progress finishes its chunk first: Stop, then leave.
      // From the review, back means "another file", not "leave".
      canPop: !importing && !reviewing,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        if (importing) showSnack(context, 'Stop the import first.');
        if (reviewing) c.reset();
      },
      child: GlassScaffold(
        appBar: AppBar(title: const Text('Import workouts')),
        body: Column(
          children: [
            Expanded(
              child: AnimatedSwitcher(
                duration: const Duration(milliseconds: 200),
                child: KeyedSubtree(
                  key: ValueKey(c.stage),
                  child: switch (c.stage) {
                    ImportStage.start => const _StartView(),
                    ImportStage.reading => _BusyView(
                        label: 'Reading ${c.fileName ?? 'the file'}…',
                      ),
                    ImportStage.review => const _ReviewView(),
                    ImportStage.importing => const _ProgressView(),
                    ImportStage.done => const _DoneView(),
                  },
                ),
              ),
            ),
          ],
        ),
        bottom: switch (c.stage) {
          ImportStage.review => const _ImportBar(),
          _ => null,
        },
      ),
    );
  }
}

/// The steps for exporting again with English dates: Hevy writes its
/// months in the phone's language, which the import can't read. Works
/// offline.
Future<void> showEnglishExportHelp(BuildContext context) => showGlassSheet<void>(
      context,
      builder: (ctx) {
        final p = ctx.palette;
        Widget step(int n, String text) => Padding(
              padding: const EdgeInsets.only(top: AppSpacing.sm),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(
                    width: 24,
                    child: Text('$n.',
                        style: TextStyle(color: p.accentText, fontWeight: FontWeight.w700)),
                  ),
                  Expanded(child: Text(text)),
                ],
              ),
            );
        return SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('Export in English', style: Theme.of(ctx).textTheme.titleLarge),
              const SizedBox(height: AppSpacing.xs),
              Text(
                  'Hevy writes the dates in your phone\'s language ("22 déc. 2025"), and this '
                  'import reads English months only. Your workouts are fine; the file just '
                  'needs English dates.',
                  style: _secondary(ctx)),
              step(1, 'Open your phone\'s Settings and set its language to English for now '
                  '(iPhone: General › Language & Region; Android: System › Languages).'),
              step(2, 'Open Hevy and export your workouts again from its settings.'),
              step(3, 'Come back here and choose the new file.'),
              step(4, 'Set your phone\'s language back. Your imported workouts keep their dates.'),
              const SizedBox(height: AppSpacing.lg),
              PrimaryButton(label: 'Got it', onPressed: () => Navigator.pop(ctx)),
            ],
          ),
        );
      },
    );

TextStyle _secondary(BuildContext context, [double size = 14]) =>
    TextStyle(color: context.palette.textSecondary, fontSize: size);

String _range(DateTime? first, DateTime? last) {
  if (first == null || last == null) return '';
  final f = DateFormat('MMM y');
  final a = f.format(first), b = f.format(last);
  return a == b ? a : '$a – $b';
}

// ---- Start ----

class _StartView extends StatelessWidget {
  const _StartView();

  @override
  Widget build(BuildContext context) {
    final c = context.watch<ImportController>();
    final p = context.palette;
    Widget step(int n, String text) => Padding(
          padding: const EdgeInsets.only(top: AppSpacing.sm),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                width: 24,
                child: Text('$n.', style: TextStyle(color: p.accentText, fontWeight: FontWeight.w700)),
              ),
              Expanded(child: Text(text)),
            ],
          ),
        );
    return ListView(
      padding: const EdgeInsets.fromLTRB(
          AppSpacing.gutter, 0, AppSpacing.gutter, AppSpacing.xxl),
      children: [
        GlassPanel(
          padding: const EdgeInsets.all(AppSpacing.cardInset),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(kImportPrompt, style: AppType.title(24, color: p.textPrimary)),
              const SizedBox(height: AppSpacing.xs),
              Text('Bring your history with you: every workout, set, RPE and note. '
                  'It stays on this phone.', style: _secondary(context)),
              const SizedBox(height: AppSpacing.sm),
              step(1, 'In Strong or Hevy, export your workouts as a CSV file '
                  '(you\'ll find it in that app\'s settings).'),
              step(2, 'Save the file to your phone, or to Drive or iCloud.'),
              step(3, 'Choose it below. You\'ll see how each exercise is matched before '
                  'anything is saved.'),
              const SizedBox(height: AppSpacing.lg),
              PrimaryButton(
                label: 'Choose CSV file',
                icon: Icons.file_open_outlined,
                onPressed: c.pickFile,
              ),
              if (c.error != null) ...[
                const SizedBox(height: AppSpacing.md),
                InlineError(c.error!),
                if (c.datesNotEnglish)
                  Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: TextButton.icon(
                      icon: const Icon(Icons.help_outline_rounded, size: 20),
                      label: const Text('How to export in English'),
                      onPressed: () => showEnglishExportHelp(context),
                    ),
                  ),
              ],
              const SizedBox(height: AppSpacing.md),
              Text('Also reads this app\'s own full CSV export. Importing a file again '
                  'only adds what\'s new.', style: _secondary(context, 12.5)),
            ],
          ),
        ),
        if (c.batches.isNotEmpty) ...[
          const SectionLabel('Earlier imports'),
          for (final b in c.batches) ...[
            _BatchTile(summary: b),
            const SizedBox(height: AppSpacing.sm),
          ],
        ],
      ],
    );
  }
}

class _BatchTile extends StatelessWidget {
  const _BatchTile({required this.summary});
  final ImportBatchSummary summary;

  @override
  Widget build(BuildContext context) {
    final c = context.watch<ImportController>();
    final source = ImportSource.fromDbName(summary.batch.source)?.label ?? summary.batch.source;
    final when = DateFormat('d MMM y, HH:mm').format(summary.batch.importedAt);
    final range = _range(summary.first, summary.last);
    return GlassPanel(
      radius: AppRadii.md,
      padding: const EdgeInsets.all(AppSpacing.cardInset),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                    summary.workouts == 0 && summary.batch.updateLog != null
                        ? 'From $source · ${plural(summary.batch.updateLog!.addedSetIds.length, 'set')} added'
                        : 'From $source · ${plural(summary.workouts, 'workout')}',
                    style: const TextStyle(fontWeight: FontWeight.w700)),
                const SizedBox(height: 2),
                Text(
                  [
                    'Imported $when',
                    if (range.isNotEmpty) range,
                    ?summary.batch.fileName,
                  ].join(' · '),
                  style: _secondary(context, 12.5),
                ),
              ],
            ),
          ),
          const SizedBox(width: AppSpacing.sm),
          GlassButton(
            label: 'Undo',
            icon: Icons.undo_rounded,
            onPressed: c.busy ? null : () => _confirmUndo(context, summary.batch.id, source),
          ),
        ],
      ),
    );
  }
}

/// Asks, then undoes [batchId].
Future<void> _confirmUndo(BuildContext context, String batchId, String source) async {
  final c = context.read<ImportController>();
  final messenger = ScaffoldMessenger.of(context);
  final ok = await confirmDialog(
    context,
    title: 'Undo this import?',
    message: 'This removes the workouts it added from $source, the sets it added to workouts '
        'imported before, and the exercises and routines it created that nothing else uses. '
        'Workouts you logged here stay.',
    confirmLabel: 'Undo import',
  );
  if (!ok) return;
  final result = await c.undo(batchId);
  messenger
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(
        content: Text(result.workouts == 0 && result.setsRemoved > 0
            ? 'Import undone: ${plural(result.setsRemoved, 'set')} taken out of '
                '${plural(result.workoutsReverted, 'workout')}.'
            : 'Import undone: ${plural(result.workouts, 'workout')} removed.')));
}

class _BusyView extends StatelessWidget {
  const _BusyView({required this.label});
  final String label;

  @override
  Widget build(BuildContext context) => Center(
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.xl),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const CircularProgressIndicator.adaptive(),
              const SizedBox(height: AppSpacing.lg),
              Text(label, textAlign: TextAlign.center, style: _secondary(context)),
            ],
          ),
        ),
      );
}

// ---- Review ----

class _ReviewView extends StatelessWidget {
  const _ReviewView();

  @override
  Widget build(BuildContext context) {
    final c = context.watch<ImportController>();
    final p = context.palette;
    // Null while this view fades out after "back to the start".
    final preview = c.preview;
    if (preview == null) return const SizedBox.shrink();
    final parsed = preview.parsed;
    final fresh = preview.newWorkouts;
    final range = fresh.isEmpty ? '' : _range(fresh.first.startedAt, fresh.last.startedAt);
    final items = c.visibleItems;

    return ListView(
      padding: const EdgeInsets.fromLTRB(AppSpacing.gutter, 0, AppSpacing.gutter, AppSpacing.xl),
      children: [
        GlassPanel(
          padding: const EdgeInsets.all(AppSpacing.cardInset),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('${parsed.format} export', style: AppType.title(22, color: p.textPrimary)),
              if (c.fileName != null)
                Text(c.fileName!,
                    maxLines: 1, overflow: TextOverflow.ellipsis, style: _secondary(context, 12.5)),
              const SizedBox(height: AppSpacing.sm),
              Text(
                fresh.isEmpty
                    ? 'Everything in this file is already on this phone.'
                    : '${plural(fresh.length, 'new workout')} · ${plural(preview.newSets, 'set')}'
                        '${range.isEmpty ? '' : ' · $range'}',
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
              if (preview.duplicates > 0 && fresh.isNotEmpty)
                Text('${plural(preview.duplicates, 'workout')} already here will be left alone.',
                    style: _secondary(context, 13)),
              if (preview.updates.isNotEmpty)
                Text(
                    '${plural(preview.updates.length, 'workout')} already here will get '
                    '${plural(preview.updateSets, 'timed or distance set')} an earlier version '
                    'kept in the notes.',
                    style: _secondary(context, 13)),
              if (preview.setsKeptInNotes > 0)
                Text(
                    '${plural(preview.setsKeptInNotes, 'set')} with only a weight (no reps, time or '
                    'distance) will be kept in the workouts\' notes.',
                    style: _secondary(context, 13)),
              if (preview.workoutsWithoutSets > 0)
                Text(
                    '${plural(preview.workoutsWithoutSets, 'workout')} with only weights logged '
                    '(${plural(preview.setsInWorkoutsWithoutSets, 'set')}) can\'t be imported: a set '
                    'needs reps, a time or a distance.',
                    style: _secondary(context, 13)),
              if (parsed.skipped.total > 0)
                Text(
                    '${plural(parsed.skipped.total, 'row')} aren\'t sets (rest timers, notes) '
                    'or couldn\'t be read.',
                    style: _secondary(context, 13)),
            ],
          ),
        ),
        if (fresh.isNotEmpty && parsed.needsWeightUnit) const _UnitPanel(),
        if (preview.items.isNotEmpty) ...[
          SectionLabel('Exercises (${preview.items.length})'),
          SizedBox(
            height: 48,
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(vertical: 4),
              children: [
                GlassChip(
                  label: 'All (${preview.items.length})',
                  selected: c.filter == ImportFilter.all,
                  onTap: () => c.setFilter(ImportFilter.all),
                ),
                const SizedBox(width: AppSpacing.sm),
                GlassChip(
                  label: 'Needs check (${c.countOf(MatchStatus.check)})',
                  selected: c.filter == ImportFilter.check,
                  onTap: () => c.setFilter(ImportFilter.check),
                ),
                const SizedBox(width: AppSpacing.sm),
                GlassChip(
                  label: 'New (${c.countOf(MatchStatus.create)})',
                  selected: c.filter == ImportFilter.create,
                  onTap: () => c.setFilter(ImportFilter.create),
                ),
              ],
            ),
          ),
          const SizedBox(height: AppSpacing.sm),
          if (items.isEmpty)
            Padding(
              padding: const EdgeInsets.all(AppSpacing.cardInset),
              child: Text('Nothing to check here.', style: _secondary(context)),
            ),
          for (final item in items) ...[
            _ItemTile(item: item),
            const SizedBox(height: AppSpacing.sm),
          ],
        ],
        if (fresh.isNotEmpty && preview.routines.isNotEmpty) const _RoutinesPanel(),
      ],
    );
  }
}

class _UnitPanel extends StatelessWidget {
  const _UnitPanel();

  @override
  Widget build(BuildContext context) {
    final c = context.watch<ImportController>();
    final sample = c.preview?.parsed.unitSample;
    return Padding(
      padding: const EdgeInsets.only(top: AppSpacing.md),
      child: GlassPanel(
        padding: const EdgeInsets.all(AppSpacing.cardInset),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text('Were these weights in kg or lb?',
                style: TextStyle(fontWeight: FontWeight.w700)),
            const SizedBox(height: 2),
            Text(
              sample == null
                  ? 'The file doesn\'t say. Distances follow: km with kg, miles with lb.'
                  : 'The file doesn\'t say. For example: ${sample.exercise}, '
                      '${formatNumber(sample.set.weight!)} × ${sample.set.reps}.',
              style: _secondary(context, 13),
            ),
            const SizedBox(height: AppSpacing.md),
            GlassSegmented<WeightUnit>(
              values: WeightUnit.values,
              selected: c.weightUnit,
              labelOf: (u) => u.label,
              onChanged: c.setWeightUnit,
            ),
          ],
        ),
      ),
    );
  }
}

/// "Matched", "Check" or "New", always with an icon as well as a colour.
class _StatusChip extends StatelessWidget {
  const _StatusChip(this.status);
  final MatchStatus status;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final (label, icon, color) = switch (status) {
      MatchStatus.matched => ('Matched', Icons.check_circle_outline_rounded, p.successText),
      MatchStatus.check => ('Check', Icons.help_outline_rounded, p.warningText),
      MatchStatus.create => ('New', Icons.add_circle_outline_rounded, p.textSecondary),
    };
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 16, color: color),
        const SizedBox(width: 4),
        Text(label, style: TextStyle(color: color, fontSize: 12.5, fontWeight: FontWeight.w700)),
      ],
    );
  }
}

class _ItemTile extends StatelessWidget {
  const _ItemTile({required this.item});
  final ImportItem item;

  @override
  Widget build(BuildContext context) {
    final c = context.watch<ImportController>();
    final p = context.palette;
    final status = c.statusOf(item);
    final target = c.targetOf(item);
    final choice = c.choiceFor(item);
    final destination = switch (choice) {
      CreateExercise(:final spec) => 'New exercise · ${spec.muscleGroup} · ${spec.equipment}',
      UseExercise() => target?.name ?? 'Exercise',
    };
    return GlassPanel(
      radius: AppRadii.md,
      padding: const EdgeInsets.all(AppSpacing.cardInset),
      onTap: () => showImportMappingSheet(context, item),
      child: Semantics(
        button: true,
        label: '${item.name}, ${plural(item.sets, 'set')}, imports as $destination, '
            '${switch (status) {
          MatchStatus.matched => 'matched',
          MatchStatus.check => 'needs a check',
          MatchStatus.create => 'new exercise',
        }}',
        excludeSemantics: true,
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(item.name,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontWeight: FontWeight.w700)),
                  const SizedBox(height: 2),
                  Text(plural(item.sets, 'set'), style: _secondary(context, 12.5)),
                  const SizedBox(height: AppSpacing.xs),
                  Row(
                    children: [
                      Icon(Icons.arrow_forward_rounded, size: 14, color: p.textTertiary),
                      const SizedBox(width: 4),
                      Expanded(
                        child: Text(destination,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(color: p.textSecondary, fontSize: 13.5)),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(width: AppSpacing.sm),
            _StatusChip(status),
            Icon(Icons.chevron_right_rounded, color: p.textTertiary),
          ],
        ),
      ),
    );
  }
}

class _RoutinesPanel extends StatelessWidget {
  const _RoutinesPanel();

  @override
  Widget build(BuildContext context) {
    final c = context.watch<ImportController>();
    final routines = c.preview?.routines ?? const <RoutineSuggestion>[];
    final names = [
      for (final r in routines)
        r.existingRoutineId == null ? r.title : '${r.title} (your routine)',
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SectionLabel('Routines'),
        GlassPanel(
          padding: const EdgeInsets.symmetric(
              horizontal: AppSpacing.cardInset, vertical: AppSpacing.xs),
          child: Material(
            type: MaterialType.transparency,
            child: SwitchListTile.adaptive(
              contentPadding: EdgeInsets.zero,
              value: c.createRoutines,
              onChanged: c.setCreateRoutines,
              title: const Text('Create routines from your frequent workouts'),
              subtitle: Text(
                '${names.join(', ')}. Each is built from the latest workout with that title, '
                'and those workouts are filed under it.',
                style: _secondary(context, 12.5),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _ImportBar extends StatelessWidget {
  const _ImportBar();

  @override
  Widget build(BuildContext context) {
    final c = context.watch<ImportController>();
    final fresh = c.preview?.importable ?? 0;
    final adds = c.preview?.updateSets ?? 0;
    return Padding(
      padding: const EdgeInsets.fromLTRB(
          AppSpacing.gutter, AppSpacing.sm, AppSpacing.gutter, AppSpacing.md),
      child: fresh == 0 && adds > 0
          // Only sets for workouts already here (a re-import).
          ? PrimaryButton(
              label: 'Add ${plural(adds, 'set')}',
              icon: Icons.download_rounded,
              onPressed: c.startImport,
            )
          : fresh == 0
          ? GlassButton(
              label: 'Choose another file',
              icon: Icons.file_open_outlined,
              expand: true,
              onPressed: c.pickFile,
            )
          : PrimaryButton(
              label: 'Import ${plural(fresh, 'workout')}',
              icon: Icons.download_rounded,
              onPressed: c.startImport,
            ),
    );
  }
}

// ---- Importing ----

class _ProgressView extends StatelessWidget {
  const _ProgressView();

  @override
  Widget build(BuildContext context) {
    final c = context.watch<ImportController>();
    final fraction = c.total == 0 ? null : c.done / c.total;
    final label = c.stopping
        ? 'Stopping after this batch…'
        : 'Imported ${c.done} of ${plural(c.total, 'workout')}…';
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.xl),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Semantics(
              label: 'Import progress',
              value: fraction == null ? null : '${(fraction * 100).round()}%',
              child: ClipRRect(
                borderRadius: BorderRadius.circular(AppRadii.pill),
                child: LinearProgressIndicator(value: fraction, minHeight: 8),
              ),
            ),
            const SizedBox(height: AppSpacing.md),
            Text(label, textAlign: TextAlign.center, style: _secondary(context)),
            const SizedBox(height: AppSpacing.xl),
            GlassButton(
              label: 'Stop',
              icon: Icons.stop_rounded,
              onPressed: c.stopping ? null : c.stop,
            ),
          ],
        ),
      ),
    );
  }
}

// ---- Done ----

class _DoneView extends StatelessWidget {
  const _DoneView();

  @override
  Widget build(BuildContext context) {
    final c = context.watch<ImportController>();
    final p = context.palette;
    final r = c.report;
    if (r == null) return const SizedBox.shrink();
    final lines = <String>[
      if (r.sets > 0) plural(r.sets, 'set'),
      if (r.exercisesCreated > 0) '${plural(r.exercisesCreated, 'exercise')} created',
      if (r.routinesCreated > 0) '${plural(r.routinesCreated, 'routine')} created',
    ];
    // Not left out: written into the notes, which History shows.
    final keptInNotes = r.setsKeptInNotes == 0
        ? null
        : '${plural(r.setsKeptInNotes, 'weight-only set')} kept in the workout\'s notes '
            '(open the workout in History to see them).';
    final added = r.workoutsUpdated == 0
        ? null
        : '${plural(r.setsAdded + r.setsFilled, 'timed or distance set')} added to '
            '${plural(r.workoutsUpdated, 'workout')} already here.';
    final skipped = <String>[
      if (r.duplicates > 0) '${plural(r.duplicates, 'workout')} already on this phone',
      if (r.parseSkips.notSets > 0) '${plural(r.parseSkips.notSets, 'row')} of rest timers or notes',
      if (r.parseSkips.empty > 0) '${plural(r.parseSkips.empty, 'row')} with nothing logged',
      if (r.parseSkips.badDates > 0)
        '${plural(r.parseSkips.badDates, 'row')} with a date that couldn\'t be read '
            '("${r.parseSkips.firstBadDate}")',
      if (r.workoutsWithoutSets > 0)
        '${plural(r.workoutsWithoutSets, 'workout')} with only weights logged '
            '(${plural(r.setsInWorkoutsWithoutSets, 'set')}): a set needs reps, a time or a distance',
      if (r.setsOutOfRange > 0)
        '${plural(r.setsOutOfRange, 'set')} over 999 reps, 2000 kg, a day or 1,000 km (likely typos)',
      if (r.rpeDropped > 0) '${plural(r.rpeDropped, 'RPE')} outside 1–10, left out',
    ];
    final title = c.undone
        ? 'Import undone'
        : r.workouts == 0 && r.workoutsUpdated > 0
            ? 'Updated ${plural(r.workoutsUpdated, 'workout')}'
            : r.workouts == 0
                ? 'Nothing new to import'
                : 'Imported ${plural(r.workouts, 'workout')}';
    return ListView(
      padding: const EdgeInsets.fromLTRB(AppSpacing.gutter, 0, AppSpacing.gutter, AppSpacing.xl),
      children: [
        GlassPanel(
          padding: const EdgeInsets.all(AppSpacing.cardInset),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Icon(c.undone ? Icons.undo_rounded : Icons.check_circle_rounded,
                  size: 40, color: c.undone ? p.textSecondary : p.successText),
              const SizedBox(height: AppSpacing.sm),
              Text(title, style: AppType.title(26, color: p.textPrimary)),
              if (lines.isNotEmpty && !c.undone)
                Text(lines.join(' · '), style: const TextStyle(fontWeight: FontWeight.w600)),
              if (r.cancelled && !c.undone) ...[
                const SizedBox(height: AppSpacing.sm),
                Text('Stopped before the end. Import the same file again to add the rest.',
                    style: _secondary(context)),
              ],
              if (r.routinesLinked > 0 && !c.undone)
                Text('Workouts filed under ${plural(r.routinesLinked, 'routine')} you already had.',
                    style: _secondary(context, 13)),
              if (added != null && !c.undone) ...[
                const SizedBox(height: AppSpacing.xs),
                Text(added, style: _secondary(context, 13)),
              ],
              if (keptInNotes != null && !c.undone && r.workouts > 0) ...[
                const SizedBox(height: AppSpacing.xs),
                Text(keptInNotes, style: _secondary(context, 13)),
              ],
            ],
          ),
        ),
        if (skipped.isNotEmpty && !c.undone) ...[
          SectionLabel('Left out (${r.skippedRows + r.duplicates})'),
          GlassPanel(
            padding: const EdgeInsets.all(AppSpacing.cardInset),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final s in skipped)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 3),
                    child: Text('• $s', style: _secondary(context)),
                  ),
              ],
            ),
          ),
        ],
        const SizedBox(height: AppSpacing.xl),
        PrimaryButton(
          label: 'Done',
          icon: Icons.check_rounded,
          onPressed: () => Navigator.of(context).maybePop(),
        ),
        if (r.batchId != null && !c.undone) ...[
          const SizedBox(height: AppSpacing.md),
          GlassButton(
            label: 'Undo import',
            icon: Icons.undo_rounded,
            expand: true,
            onPressed: c.busy
                ? null
                : () => _confirmUndo(context, r.batchId!, r.source.label),
          ),
        ],
      ],
    );
  }
}
