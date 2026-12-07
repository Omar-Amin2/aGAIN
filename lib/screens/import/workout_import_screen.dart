import 'dart:async';

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../../config/app_info.dart';
import '../../db/repositories/import_repository.dart';
import '../../services/document_picker.dart';
import '../../services/import/exercise_matcher.dart';
import '../../services/import/import_service.dart';
import '../../services/import/imported_workout.dart';
import '../../services/opened_files.dart';
import '../../state/history_store.dart';
import '../../state/import_controller.dart';
import '../../state/library_store.dart';
import '../../state/live_workout.dart';
import '../../state/routine_store.dart';
import '../../state/settings_controller.dart';
import '../../state/training_profile.dart';
import '../../theme/app_palette.dart';
import '../../theme/app_theme.dart';
import '../../utils/unit_default.dart';
import '../../utils/units.dart';
import '../../widgets/adaptive.dart';
import '../../widgets/buttons.dart';
import '../../widgets/common.dart';
import '../../widgets/glass.dart';
import '../../widgets/routine_share_sheets.dart';
import '../backup_screen.dart' show openBackupScreen;
import 'import_mapping_sheet.dart';
import '../../utils/date_grouping.dart' show clockTime;
import '../../l10n/l10n.dart';

/// The line onboarding (P5) and Settings use to offer the import.
const kImportPrompt = 'Coming from Strong or Hevy?';

/// The import's button: Settings › Data's row and the experienced lifter's
/// plan page.
const kImportLabel = 'Import from Strong or Hevy';

/// Opens the Strong / Hevy import (Settings › Data, and onboarding's
/// "Coming from Strong or Hevy?"). It works before onboarding is finished:
/// nothing in it depends on the lifter's level. Before onboarding has
/// chosen a unit (from Welcome), a file without units starts on the
/// phone's default, as the plan page does; the import never writes it to
/// Settings. After onboarding it is the unit the app shows. With [file] (an
/// export shared from another app, or chosen on Back up and restore) it is
/// read at once, as if chosen.
///
/// A backup chosen here by mistake closes the import, and Back up and
/// restore opens on it: never over the import, and with the caller's
/// [onRestored], as its own "Restore from a backup" would (the plan page
/// still leaves after the restore).
Future<void> openWorkoutImport(BuildContext context,
    {PickedDocument? file, void Function(NavigatorState nav)? onRestored}) async {
  final fresh = !context.read<SettingsController>().unitChosen && !context.read<TrainingProfile>().isOnboarded;
  final deviceUnit = fresh ? UnitDefault.device(locale: View.of(context).platformDispatcher.locale) : null;
  final nav = Navigator.of(context);
  final backup = await nav.push(
      MaterialPageRoute<PickedDocument>(builder: (_) => WorkoutImportScreen(file: file, deviceUnit: deviceUnit)));
  if (backup == null || !nav.mounted) return;
  await openBackupScreen(nav.context, file: backup, restoreFirst: true, onRestored: onRestored);
}

/// Strong, Hevy (and our own) CSV import: pick the file, review how its
/// exercises match the library, import with progress, and undo a batch.
class WorkoutImportScreen extends StatelessWidget {
  const WorkoutImportScreen({super.key, this.file, this.deviceUnit});

  /// An export to read as the screen opens: one shared from another app.
  final PickedDocument? file;

  /// The phone's unit, being read, for a file without units before
  /// onboarding chose one; it takes over from Settings' unless the lifter
  /// picked one meanwhile.
  final Future<WeightUnit>? deviceUnit;

  @override
  Widget build(BuildContext context) {
    return ChangeNotifierProvider(
      create: (ctx) {
        final c = ImportController(
          service: ctx.read<ImportService>(),
          picker: ctx.read<DocumentPicker>(),
          library: ctx.read<LibraryStore>(),
          routines: ctx.read<RoutineStore>(),
          history: ctx.read<HistoryStore>(),
          defaultUnit: ctx.read<SettingsController>().unit,
          restFor: ctx.read<TrainingProfile>().restFor,
          inOpenWorkout: ctx.read<LiveWorkout?>()?.holds,
        )..loadBatches();
        deviceUnit?.then(c.suggestWeightUnit);
        // Nothing listens yet, so its first notice is harmless.
        if (file case final f?) unawaited(c.openFile(f.name, f.bytes));
        return c;
      },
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
        if (importing) showSnack(context, tr('Stop the import first.'));
        if (reviewing) _backToStart(context, c);
      },
      child: GlassScaffold(
        appBar: AppBar(title: Text(tr('Import workouts'))),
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
                        label: tr('Reading {0}…', [c.fileName ?? tr('the file')]),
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

/// Back from the review: to the start page, after asking when the lifter
/// picked matches, which only an import keeps (as the routine builder asks
/// before dropping edits).
Future<void> _backToStart(BuildContext context, ImportController c) async {
  final changed = c.changedCount;
  if (changed > 0) {
    final ok = await confirmDialog(
      context,
      title: tr('Discard your matches?'),
      message: tr('The exercise matches you changed ({0}) aren\'t saved until you import.', [plural(changed, 'exercise')]),
      // Not "Discard": in Arabic both it and Cancel are إلغاء, two buttons alike.
      confirmLabel: tr('Discard matches'),
    );
    if (!ok || !context.mounted || c.stage != ImportStage.review) return;
  }
  c.reset();
}

/// The steps for exporting again with English dates: Hevy writes its
/// months in the language it runs in, and the import reads English and the
/// main European ones (`WorkoutCsvParser.hevyLanguages`). Hevy's own
/// language, or the per-app one, is tried before the whole phone's. Works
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
              Text(tr('Export in English'), style: Theme.of(ctx).textTheme.titleLarge),
              const SizedBox(height: AppSpacing.xs),
              Text(
                  tr('Hevy writes the dates in the language it runs in, and this import can\'t read that one\'s months. Your workouts are fine; the file just needs English dates.'),
                  style: _secondary(ctx)),
              step(1, tr('Set Hevy to English for now: in Hevy\'s settings if it has a language there, or the app\'s own language in your phone\'s Settings (iPhone: Settings › Hevy › Language; Android 13 and later: Settings › Apps › Hevy › Language). Otherwise set the whole phone to English.')),
              step(2, tr('Open Hevy and export your workouts again from its settings.')),
              step(3, tr('Come back here and choose the new file.')),
              step(4, tr('Set the language back. Your imported workouts keep their dates.')),
              const SizedBox(height: AppSpacing.lg),
              PrimaryButton(label: tr('Got it'), onPressed: () => Navigator.pop(ctx)),
            ],
          ),
        );
      },
    );

TextStyle _secondary(BuildContext context, [double size = 14]) =>
    TextStyle(color: context.palette.textSecondary, fontSize: size);

String _range(DateTime? first, DateTime? last) {
  if (first == null || last == null) return '';
  final f = DateFormat.yMMM();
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
              Text(tr(kImportPrompt), style: AppType.title(24, color: p.textPrimary)),
              const SizedBox(height: AppSpacing.xs),
              Text(tr('Bring your history with you: every workout, set, RPE and note. It stays on this phone.'), style: _secondary(context)),
              const SizedBox(height: AppSpacing.sm),
              step(1, tr('In Strong or Hevy, export your workouts as a CSV file (you\'ll find it in that app\'s settings).')),
              step(2, tr('Save the file to your phone, or to Drive or iCloud. Or share it to {0} from Strong or Hevy.', [AppInfo.name])),
              step(3, tr('Choose it below. You\'ll see how each exercise is matched before anything is saved.')),
              const SizedBox(height: AppSpacing.lg),
              PrimaryButton(
                label: tr('Choose CSV file'),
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
                      label: Text(tr('How to export in English')),
                      onPressed: () => showEnglishExportHelp(context),
                    ),
                  ),
                // A backup closes the import and opens on Back up and
                // restore (openWorkoutImport); a routine's sheet opens here.
                if (c.misfiled case final m?)
                  Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: TextButton.icon(
                      icon: Icon(
                          m.kind == OpenedFileKind.backup
                              ? Icons.settings_backup_restore_rounded
                              : Icons.playlist_add_rounded,
                          size: 20),
                      label: Text(
                          m.kind == OpenedFileKind.backup ? tr('Open Back up and restore') : tr('Add it')),
                      onPressed: () => m.kind == OpenedFileKind.backup
                          ? Navigator.of(context).pop(m.doc)
                          : showAddSharedRoutine(context, file: m.doc),
                    ),
                  ),
              ],
              const SizedBox(height: AppSpacing.md),
              Text(tr('Also reads this app\'s own full CSV export. Importing a file again only adds what\'s new.'), style: _secondary(context, 12.5)),
            ],
          ),
        ),
        if (c.batches.isNotEmpty) ...[
          SectionLabel(tr('Earlier imports')),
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
    final at = summary.batch.importedAt;
    final when = '${DateFormat.yMMMd().format(at)}$listComma${clockTime(at, use24h: MediaQuery.alwaysUse24HourFormatOf(context))}';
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
                        ? tr('From {0} · {1} added', [source, plural(summary.batch.updateLog!.addedSetIds.length, 'set')])
                        : tr('From {0} · {1}', [source, plural(summary.workouts, 'workout')]),
                    style: const TextStyle(fontWeight: FontWeight.w700)),
                const SizedBox(height: 2),
                Text(
                  [
                    tr('Imported {0}', [when]),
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
            label: tr('Undo'),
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
    title: tr('Undo this import?'),
    message: tr('This removes the workouts it added from {0}, the sets it added to workouts imported '
                'before, and the exercises and days it created that nothing else uses. Workouts you logged '
                'here stay.', [source]),
    confirmLabel: tr('Undo import'),
  );
  if (!ok) return;
  final result = await c.undo(batchId);
  messenger
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(
        content: Text(result.workouts == 0 && result.setsRemoved > 0
            ? tr('Import undone: {0} taken out of {1}.', [plural(result.setsRemoved, 'set'), plural(result.workoutsReverted, 'workout')])
            : tr('Import undone: {0} removed.', [plural(result.workouts, 'workout')]))));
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
              Text(tr('{0} export', [parsed.format]), style: AppType.title(22, color: p.textPrimary)),
              if (c.fileName != null)
                Text(c.fileName!,
                    maxLines: 1, overflow: TextOverflow.ellipsis, style: _secondary(context, 12.5)),
              const SizedBox(height: AppSpacing.sm),
              Text(
                fresh.isEmpty
                    ? tr('Everything in this file is already on this phone.')
                    : '${plural(fresh.length, 'new workout')} · ${plural(preview.newSets, 'set')}'
                        '${range.isEmpty ? '' : ' · $range'}',
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
              if (preview.duplicates > 0 && fresh.isNotEmpty)
                Text(tr('{0} already here will be left alone.', [plural(preview.duplicates, 'workout')]),
                    style: _secondary(context, 13)),
              if (preview.updates.isNotEmpty)
                Text(
                    tr('{0} already here will get {1} an earlier version kept in the notes.', [plural(preview.updates.length, 'workout'), plural(preview.updateSets, 'timed or distance set')]),
                    style: _secondary(context, 13)),
              if (preview.setsKeptInNotes > 0)
                Text(
                    tr('{0} with only a weight (no reps, time or distance) will be kept in the workouts\' notes.', [plural(preview.setsKeptInNotes, 'set')]),
                    style: _secondary(context, 13)),
              if (preview.workoutsWithoutSets > 0)
                Text(
                    tr('{0} with only weights logged ({1}) can\'t be imported: a set needs reps, a time or a distance.', [plural(preview.workoutsWithoutSets, 'workout'), plural(preview.setsInWorkoutsWithoutSets, 'set')]),
                    style: _secondary(context, 13)),
              if (parsed.skipped.total > 0)
                Text(
                    tr('{0} aren\'t sets (rest timers, notes) or couldn\'t be read.', [plural(parsed.skipped.total, 'row')]),
                    style: _secondary(context, 13)),
              // Some months read and some not: whole months would be left out
              // quietly, so the help shows here too, before the import.
              if (parsed.skipped.badDates > 0) ...[
                Text(
                    tr('{0} with a date that couldn\'t be read ("{1}")', [plural(parsed.skipped.badDates, 'row'), parsed.skipped.firstBadDate]),
                    style: TextStyle(color: p.warningText, fontSize: 13)),
                Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: TextButton.icon(
                    icon: const Icon(Icons.help_outline_rounded, size: 20),
                    label: Text(tr('How to export in English')),
                    onPressed: () => showEnglishExportHelp(context),
                  ),
                ),
              ],
            ],
          ),
        ),
        if (fresh.isNotEmpty && parsed.needsWeightUnit) const _UnitPanel(),
        if (preview.items.isNotEmpty) ...[
          SectionLabel(tr('Exercises ({0})', [preview.items.length])),
          SizedBox(
            height: 48,
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(vertical: 4),
              children: [
                GlassChip(
                  label: tr('All ({0})', [preview.items.length]),
                  selected: c.filter == ImportFilter.all,
                  onTap: () => c.setFilter(ImportFilter.all),
                ),
                const SizedBox(width: AppSpacing.sm),
                GlassChip(
                  label: tr('Needs check ({0})', [c.countOf(MatchStatus.check)]),
                  selected: c.filter == ImportFilter.check,
                  onTap: () => c.setFilter(ImportFilter.check),
                ),
                const SizedBox(width: AppSpacing.sm),
                GlassChip(
                  label: tr('New ({0})', [c.countOf(MatchStatus.create)]),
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
              child: Text(tr('Nothing to check here.'), style: _secondary(context)),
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
            Text(tr('Were these weights in kg or lb?'),
                style: TextStyle(fontWeight: FontWeight.w700)),
            const SizedBox(height: 2),
            Text(
              sample == null
                  ? tr('The file doesn\'t say. Distances follow: km with kg, miles with lb.')
                  : tr('The file doesn\'t say. For example: {0}, {1} × {2}.', [sample.exercise, formatNumber(sample.set.weight!), sample.set.reps]),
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
      MatchStatus.matched => (tr('Matched'), Icons.check_circle_outline_rounded, p.successText),
      MatchStatus.check => (tr('Check'), Icons.help_outline_rounded, p.warningText),
      MatchStatus.create => (tr('New'), Icons.add_circle_outline_rounded, p.textSecondary),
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
      CreateExercise(:final spec) => tr('New exercise · {0} · {1}', [trMuscle(spec.muscleGroup), tr(spec.equipment)]),
      UseExercise() => target?.displayName ?? tr('Exercise'),
    };
    return GlassPanel(
      radius: AppRadii.md,
      padding: const EdgeInsets.all(AppSpacing.cardInset),
      onTap: () => showImportMappingSheet(context, item),
      child: Semantics(
        button: true,
        label: tr('{0}, {1}, imports as {2}, {3}', [item.name, plural(item.sets, 'set'), destination, switch (status) {
          MatchStatus.matched => tr('matched'),
          MatchStatus.check => tr('needs a check'),
          MatchStatus.create => tr('new exercise'),
        }]),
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
        r.existingRoutineId == null ? r.title : tr('{0} (your day)', [r.title]),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SectionLabel(tr('Days')),
        GlassPanel(
          padding: const EdgeInsets.symmetric(
              horizontal: AppSpacing.cardInset, vertical: AppSpacing.xs),
          child: Material(
            type: MaterialType.transparency,
            child: SwitchListTile.adaptive(
              contentPadding: EdgeInsets.zero,
              value: c.createRoutines,
              onChanged: c.setCreateRoutines,
              title: Text(tr('Create days from your frequent workouts')),
              subtitle: Text(
                tr('{0}. Each is built from the latest workout with that title, and those workouts are filed under it.', [names.join(listComma)]),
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
    final p = context.palette;
    final fresh = c.preview?.importable ?? 0;
    final adds = c.preview?.updateSets ?? 0;
    // A guess the lifter never opened imports as guessed, PRs and all: said
    // where the import starts, with the way to look (no confirm: ux1a).
    final guesses = fresh > 0 || adds > 0 ? c.countOf(MatchStatus.check) : 0;
    final Widget button = fresh == 0 && adds > 0
          // Only sets for workouts already here (a re-import).
          ? PrimaryButton(
              label: tr('Add {0}', [plural(adds, 'set')]),
              icon: Icons.download_rounded,
              onPressed: c.startImport,
            )
          : fresh == 0
          ? GlassButton(
              label: tr('Choose another file'),
              icon: Icons.file_open_outlined,
              expand: true,
              onPressed: c.pickFile,
            )
          : PrimaryButton(
              label: tr('Import {0}', [plural(fresh, 'workout')]),
              icon: Icons.download_rounded,
              onPressed: c.startImport,
            );
    return Padding(
      padding: const EdgeInsets.fromLTRB(
          AppSpacing.gutter, AppSpacing.sm, AppSpacing.gutter, AppSpacing.md),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (guesses > 0)
            Padding(
              padding: const EdgeInsetsDirectional.only(bottom: AppSpacing.xs),
              child: Row(
                children: [
                  Icon(Icons.help_outline_rounded, size: 18, color: p.warningText),
                  const SizedBox(width: AppSpacing.xs),
                  Expanded(
                    child: Text(tr('Best guesses: {0}', [plural(guesses, 'exercise')]),
                        style: TextStyle(color: p.warningText, fontWeight: FontWeight.w600)),
                  ),
                  AdaptiveTextButton(
                    label: tr('Review'),
                    onPressed: c.filter == ImportFilter.check ? null : () => c.setFilter(ImportFilter.check),
                  ),
                ],
              ),
            ),
          button,
        ],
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
        ? tr('Stopping after this batch…')
        : tr('Imported {0} of {1}…', [c.done, plural(c.total, 'workout')]);
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.xl),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Semantics(
              label: tr('Import progress'),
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
              label: tr('Stop'),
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
      if (r.exercisesCreated > 0) tr('{0} created', [plural(r.exercisesCreated, 'exercise')]),
      if (r.routinesCreated > 0) tr('{0} created', [plural(r.routinesCreated, 'day')]),
    ];
    // Not left out: written into the notes, which History shows.
    final keptInNotes = r.setsKeptInNotes == 0
        ? null
        : tr('{0} kept in the workout\'s notes (open the workout in History to see them).', [plural(r.setsKeptInNotes, 'weight-only set')]);
    final added = r.workoutsUpdated == 0
        ? null
        : tr('{0} added to {1} already here.', [plural(r.setsAdded + r.setsFilled, 'timed or distance set'), plural(r.workoutsUpdated, 'workout')]);
    final skipped = <String>[
      if (r.duplicates > 0) tr('{0} already on this phone', [plural(r.duplicates, 'workout')]),
      if (r.parseSkips.notSets > 0) tr('{0} of rest timers or notes', [plural(r.parseSkips.notSets, 'row')]),
      if (r.parseSkips.empty > 0) tr('{0} with nothing logged', [plural(r.parseSkips.empty, 'row')]),
      if (r.parseSkips.badDates > 0)
        tr('{0} with a date that couldn\'t be read ("{1}")', [plural(r.parseSkips.badDates, 'row'), r.parseSkips.firstBadDate]),
      if (r.workoutsWithoutSets > 0)
        tr('{0} with only weights logged ({1}): a set needs reps, a time or a distance', [plural(r.workoutsWithoutSets, 'workout'), plural(r.setsInWorkoutsWithoutSets, 'set')]),
      if (r.setsOutOfRange > 0)
        tr('{0} over 999 reps, 2000 kg, a day or 1,000 km (likely typos)', [plural(r.setsOutOfRange, 'set')]),
      if (r.rpeDropped > 0) tr('{0} outside 1–10, left out', [plural(r.rpeDropped, 'RPE')]),
    ];
    final title = c.undone
        ? tr('Import undone')
        : r.workouts == 0 && r.workoutsUpdated > 0
            ? tr('Updated {0}', [plural(r.workoutsUpdated, 'workout')])
            : r.workouts == 0
                ? tr('Nothing new to import')
                : tr('Imported {0}', [plural(r.workouts, 'workout')]);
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
                Text(tr('Stopped before the end. Import the same file again to add the rest.'),
                    style: _secondary(context)),
              ],
              if (r.routinesLinked > 0 && !c.undone)
                Text(tr('Workouts filed under {0} you already had.', [plural(r.routinesLinked, 'day')]),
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
        // The guesses taken as they were, while Undo is still a tap away: a
        // wrong one put years of sets on another exercise.
        if (c.guessed.isNotEmpty && !c.undone && r.batchId != null) ...[
          SectionLabel(tr('Imported with a best guess ({0})', [c.guessed.length])),
          GlassPanel(
            padding: const EdgeInsets.all(AppSpacing.cardInset),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final (item, target) in c.guessed)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 3),
                    child: Text(tr('{0} → {1}', [item.name, target?.displayName ?? tr('Exercise')]),
                        style: _secondary(context)),
                  ),
                const SizedBox(height: AppSpacing.xs),
                Text(tr('If one is wrong, undo the import and pick its match.'),
                    style: _secondary(context, 12.5)),
              ],
            ),
          ),
        ],
        if (skipped.isNotEmpty && !c.undone) ...[
          SectionLabel(tr('Left out ({0})', [r.skippedRows + r.duplicates])),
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
          label: tr('Done'),
          icon: Icons.check_rounded,
          onPressed: () => Navigator.of(context).maybePop(),
        ),
        if (r.batchId != null && !c.undone) ...[
          const SizedBox(height: AppSpacing.md),
          GlassButton(
            label: tr('Undo import'),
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
