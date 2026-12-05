import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../config/app_info.dart';
import '../db/repositories/session_repository.dart';
import '../services/backup/backup_service.dart';
import '../services/routine_share.dart';
import '../services/data_eraser.dart';
import 'account_screen.dart';
import '../state/account_return.dart';
import '../services/export/csv_export_service.dart';
import '../services/export/workout_csv.dart';
import '../services/file_sharer.dart';
import '../services/health_exporter.dart';
import '../state/account_controller.dart';
import '../state/body_store.dart';
import '../state/checkin_store.dart';
import '../state/goal_store.dart';
import '../state/history_store.dart';
import '../state/library_store.dart';
import '../state/live_workout.dart';
import '../state/routine_store.dart';
import '../state/settings_controller.dart';
import '../state/training_profile.dart';
import '../theme/app_palette.dart';
import '../theme/app_theme.dart';
import '../theme/layout.dart';
import '../utils/units.dart';
import '../utils/validators.dart';
import '../widgets/buttons.dart';
import '../widgets/common.dart';
import '../widgets/glass.dart';
import '../widgets/routine_share_sheets.dart';
import 'backup_screen.dart';
import 'import/workout_import_screen.dart';
import 'recently_deleted_screen.dart';
import '../l10n/l10n.dart';

/// Settings › Data: back up and restore, export, import, shared routines,
/// Recently deleted and "Erase all data on this phone". Never paywalled.
class DataSettingsSection extends StatelessWidget {
  const DataSettingsSection({super.key});

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final deleted = context.select<HistoryStore, int>((h) => h.recentlyDeleted.length);
    final routinesDeleted = context.select<RoutineStore, int>((r) => r.recentlyDeleted.length);
    final days = SessionRepository.deletedRetention.inDays;
    TextStyle sub(Color c) => TextStyle(color: c, fontSize: 12);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SectionLabel(tr('Data')),
        GlassPanel(
          padding: const EdgeInsets.symmetric(
              horizontal: AppSpacing.cardInset, vertical: AppSpacing.sm),
          // List tiles paint their ink on the nearest Material, which the
          // panel's fill would hide.
          child: Material(
            type: MaterialType.transparency,
            child: Column(
              children: [
                ValueListenableBuilder<DateTime?>(
                  valueListenable: context.read<BackupService>().lastBackupAt,
                  builder: (context, at, _) => ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.backup_outlined),
                    title: Text(tr('Back up and restore')),
                    subtitle: Text(
                        lastBackupLabel(at) ?? tr('Everything in one file, for safekeeping or a new phone'),
                        style: sub(p.textSecondary)),
                    trailing: const Icon(Icons.chevron_right_rounded),
                    onTap: () => openBackupScreen(context),
                  ),
                ),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.ios_share_rounded),
                  title: Text(tr('Export workouts (CSV)')),
                  subtitle: Text(tr('For a spreadsheet, or Strong, Hevy and other apps'),
                      style: sub(p.textSecondary)),
                  onTap: () => showExportSheet(context),
                ),
                // Its own context: on iPad the share sheet points at the row.
                Builder(
                  builder: (row) => ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.straighten_rounded),
                    title: Text(tr('Export measurements (CSV)')),
                    subtitle: Text(tr('Body weight, tape measurements and InBody scans'), style: sub(p.textSecondary)),
                    onTap: () => exportMeasurements(row),
                  ),
                ),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.download_rounded),
                  title: Text(tr(kImportLabel)),
                  subtitle: Text(tr('Bring your workout history (CSV)'), style: sub(p.textSecondary)),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () => openWorkoutImport(context),
                ),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.playlist_add_rounded),
                  title: Text(tr('Add a shared day')),
                  subtitle: Text(tr('From a message or a {0} file', [SharedRoutine.extension]),
                      style: sub(p.textSecondary)),
                  onTap: () => showAddSharedRoutine(context),
                ),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.restore_from_trash_outlined),
                  title: Text(tr('Recently deleted')),
                  subtitle: Text(
                    deleted == 0 && routinesDeleted == 0
                        ? tr('Deleted workouts and days stay here for {0} days', [days])
                        : tr('{0} · kept for {1} days', [
                            listAnd([
                              if (deleted > 0) plural(deleted, 'workout'),
                              if (routinesDeleted > 0) plural(routinesDeleted, 'day'),
                            ]),
                            days,
                          ]),
                    style: sub(p.textSecondary),
                  ),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () => openRecentlyDeleted(context),
                ),
                Divider(color: p.glassBorder),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(Icons.delete_forever_outlined, color: p.dangerText),
                  title: Text(tr('Erase all data on this phone'),
                      style: TextStyle(color: p.dangerText, fontWeight: FontWeight.w600)),
                  subtitle: Text(tr('Workouts, programs, exercises, photos and settings'),
                      style: sub(p.textSecondary)),
                  onTap: () => eraseAllData(context),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

/// "Export measurements (CSV)": every measurement to the share sheet, in one
/// tap (one layout, nothing to choose). [context] is the row's, which the
/// share sheet points at on iPad.
Future<void> exportMeasurements(BuildContext context) async {
  final exporter = context.read<CsvExportService>();
  final sharer = context.read<FileSharer>();
  final messenger = ScaffoldMessenger.of(context);
  try {
    final export = await exporter.exportMeasurements();
    if (export.rows == 0) {
      messenger.showSnackBar(SnackBar(content: Text(tr('Nothing to export yet: log a measurement first.'))));
      return;
    }
    final box = context.mounted ? context.findRenderObject() as RenderBox? : null;
    final origin = box == null || !box.hasSize ? null : box.localToGlobal(Offset.zero) & box.size;
    final outcome = await sharer.shareFile(export.file,
        mimeType: 'text/csv', subject: '${AppInfo.name} measurements', origin: origin);
    if (outcome == ShareOutcome.dismissed) return;
    messenger.showSnackBar(SnackBar(content: Text(tr('Exported {0}.', [plural(export.rows, 'measurement')]))));
  } catch (e) {
    debugPrint('Measurements export failed: $e');
    messenger.showSnackBar(SnackBar(content: Text(tr("Couldn't export your measurements. Try again."))));
  }
}

/// The export sheet: pick a format, then the file goes to the share sheet.
Future<void> showExportSheet(BuildContext context) =>
    showGlassSheet<void>(context, builder: (_) => const _ExportSheet());

class _ExportSheet extends StatefulWidget {
  const _ExportSheet();

  @override
  State<_ExportSheet> createState() => _ExportSheetState();
}

class _ExportSheetState extends State<_ExportSheet> {
  CsvFormat _format = CsvFormat.full;
  bool _busy = false;
  String? _error;
  final _button = GlobalKey();

  Future<void> _export() async {
    final exporter = context.read<CsvExportService>();
    final sharer = context.read<FileSharer>();
    final unit = context.read<SettingsController>().unit;
    final nav = Navigator.of(context);
    final messenger = ScaffoldMessenger.of(context);
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final export = await exporter.export(_format, unit: unit);
      // On iPad the share sheet points at the button.
      final box = _button.currentContext?.findRenderObject() as RenderBox?;
      final origin = box == null || !box.hasSize ? null : box.localToGlobal(Offset.zero) & box.size;
      final outcome = await sharer.shareFile(export.file,
          mimeType: 'text/csv', subject: '${AppInfo.name} export', origin: origin);
      // A closed share sheet exported nothing: stay, to try again.
      if (outcome == ShareOutcome.dismissed) {
        if (mounted) setState(() => _busy = false);
        return;
      }
      nav.pop();
      messenger.showSnackBar(SnackBar(
          content: Text(tr('Exported {0}, {1}.', [plural(export.workouts, 'workout'), plural(export.rows, 'row')]))));
    } catch (e) {
      debugPrint('Export failed: $e');
      if (mounted) {
        setState(() {
          _busy = false;
          _error = tr('Couldn\'t export your workouts. Try again.');
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final finished = context.select<HistoryStore, int>((h) => h.sessions.length);
    final unit = context.select<SettingsController, WeightUnit>((s) => s.unit);
    final description = switch (_format) {
      CsvFormat.full => tr('Every detail, one row per set: set types, sides, RPE and effort, and exact times. Best for a spreadsheet or a backup.'),
      CsvFormat.strong => tr('Strong\'s layout, which Strong, Hevy and most other apps import. Weights are in {0}.', [unit.label]),
    };
    return SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(tr('Export workouts'), style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: 4),
          Text(tr('Every finished workout, as a CSV file you can save or send.'),
              style: context.secondaryText),
          const SizedBox(height: AppSpacing.lg),
          GlassSegmented<CsvFormat>(
            values: CsvFormat.values,
            selected: _format,
            labelOf: (f) => f.label,
            onChanged: (f) => setState(() => _format = f),
          ),
          const SizedBox(height: AppSpacing.md),
          Text(description, style: TextStyle(color: p.textSecondary)),
          const SizedBox(height: AppSpacing.md),
          Text(
            finished == 0
                ? tr('Nothing to export yet: finish a workout first.')
                : tr('{0} will be exported.', [plural(finished, 'finished workout')]),
            style: const TextStyle(fontWeight: FontWeight.w600),
          ),
          if (_error != null) ...[
            const SizedBox(height: AppSpacing.md),
            InlineError(_error!),
          ],
          const SizedBox(height: AppSpacing.xl),
          PrimaryButton(
            key: _button,
            label: tr('Export CSV'),
            icon: Icons.ios_share_rounded,
            loading: _busy,
            onPressed: finished == 0 ? null : _export,
          ),
        ],
      ),
    );
  }
}

/// "Erase all data on this phone": a typed confirmation, then the erase,
/// then the app starts over on Welcome.
Future<void> eraseAllData(BuildContext context) async {
  final choice = await showDialog<_EraseChoice>(
    context: context,
    builder: (_) => const _EraseConfirmDialog(),
  );
  if (choice == null || !context.mounted) return;
  // "Back up first": the backup screen, from this row (the dialog is gone);
  // Erase waits on its row for afterwards.
  if (choice == _EraseChoice.backUp) return openBackupScreen(context);
  // The backup too: Delete account, on the account page (owner, 21 Oct).
  if (choice == _EraseChoice.deleteAccount) return AccountScreen.push(context);

  final eraser = context.read<DataEraser>();
  final live = context.read<LiveWorkout?>();
  final settings = context.read<SettingsController>();
  final training = context.read<TrainingProfile>();
  final library = context.read<LibraryStore>();
  final routines = context.read<RoutineStore>();
  final history = context.read<HistoryStore>();
  final goals = context.read<GoalStore>();
  final body = context.read<BodyStore>();
  final checkins = context.read<CheckinStore>();
  final nav = Navigator.of(context);
  final messenger = ScaffoldMessenger.of(context);
  final account = context.read<AccountController>();
  final back = context.read<AccountReturn>();

  unawaited(showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (_) => const PopScope(
      canPop: false,
      child: Center(child: CircularProgressIndicator.adaptive()),
    ),
  ));
  // Welcome is the confirmation; only a partial erase needs words.
  String? incomplete;
  // A minimised workout goes with the data: nothing of it may write after.
  live?.end();
  try {
    // Signed in, the erase signs out first (owner, 21 Oct): otherwise the
    // backup came straight back down. The account keeps it.
    if (account.accountUid != null && !await account.signOut()) {
      nav.pop(); // the progress indicator
      messenger.showSnackBar(SnackBar(content: Text(tr('Couldn\'t sign out, so nothing was erased. Try again.'))));
      return;
    }
    await eraser.eraseAll();
  } on EraseIncompleteException catch (e) {
    incomplete = tr('Your workouts and settings were erased, but some files couldn\'t be removed ({0}). Erase again from Settings to finish.', [e.failedSteps.map(tr).join(listComma)]);
  } catch (e) {
    debugPrint('Erase failed: $e');
    nav.pop(); // the progress indicator
    messenger.showSnackBar(
        SnackBar(content: Text(tr('Couldn\'t erase your data. Nothing was deleted.'))));
    return;
  }
  settings.reload();
  training.reload();
  back.clear();
  await Future.wait([library.load(), routines.load(), history.load(), goals.load(), body.load(), checkins.load()]);
  // Back to the root, which now shows Welcome.
  nav.popUntil((route) => route.isFirst);
  final root = nav.context;
  if (incomplete != null && root.mounted) {
    await showDialog<void>(
      context: root,
      builder: (ctx) => AlertDialog(
        title: Text(tr('Almost erased')),
        content: Text(incomplete!),
        actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: Text(tr('OK')))],
      ),
    );
  }
}

/// What the erase dialog closed with; Cancel closes with null.
enum _EraseChoice { erase, backUp, deleteAccount }

class _EraseConfirmDialog extends StatefulWidget {
  const _EraseConfirmDialog();

  /// What the lifter types to confirm: any case, in English or the app's
  /// Arabic (مسح), so an Arabic keyboard needs no switch.
  static const word = 'ERASE';

  @override
  State<_EraseConfirmDialog> createState() => _EraseConfirmDialogState();
}

class _EraseConfirmDialogState extends State<_EraseConfirmDialog> {
  final _typed = TextEditingController();

  bool get _confirmed => Validators.typedConfirmMatches(_typed.text, _EraseConfirmDialog.word);

  @override
  void dispose() {
    _typed.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    // Signed in, the erase signs out and leaves the account's backup alone;
    // deleting that too is Delete account's (owner, 21 Oct).
    final hasAccount = context.select<AccountController, bool>((a) => a.accountUid != null);
    // Nor Health's copies: the app only writes there (p8d), so the lifter is
    // told how to remove them too (F277).
    final health = context.read<HealthExport?>();
    final inHealth = health != null && health.available.value && (health.enabled || health.hasSent);
    return AlertDialog(
      title: Text(tr('Erase all data?')),
      content: SizedBox(
        width: kFormMaxWidth,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                tr('This deletes every workout, program, custom exercise, goal, photo and setting on this '
                   'phone, Recently deleted included. It can\'t be undone.'),
              ),
              if (hasAccount) ...[
                const SizedBox(height: AppSpacing.sm),
                Text(tr('You\'ll be signed out, so nothing downloads back. Your account keeps its backup; sign in again to restore it.')),
                Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: TextButton(
                    style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
                    onPressed: () => Navigator.pop(context, _EraseChoice.deleteAccount),
                    child: Text(tr('Erase my account\'s backup too'), style: TextStyle(color: p.dangerText)),
                  ),
                ),
              ],
              if (inHealth) ...[
                const SizedBox(height: AppSpacing.sm),
                Text(tr('Workouts saved to {0} stay there. To remove them too, in the Health app: Sharing › Apps › {1} › Delete All Data.',
                    [health.exporter.name, AppInfo.name])),
              ],
              // The one moment the app urges a backup: a button for it, and
              // whether one is needed.
              const SizedBox(height: AppSpacing.sm),
              ValueListenableBuilder<DateTime?>(
                valueListenable: context.read<BackupService>().lastBackupAt,
                builder: (context, at, _) => Text(lastBackupLabel(at) ?? tr('No backup yet'),
                    style: TextStyle(color: p.textSecondary)),
              ),
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: TextButton.icon(
                  style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
                  icon: const Icon(Icons.backup_outlined),
                  label: Text(tr('Back up first')),
                  onPressed: () => Navigator.pop(context, _EraseChoice.backUp),
                ),
              ),
              const SizedBox(height: AppSpacing.md),
              TextField(
                controller: _typed,
                autofocus: true,
                autocorrect: false,
                enableSuggestions: false,
                textCapitalization: TextCapitalization.characters,
                textInputAction: TextInputAction.done,
                decoration: InputDecoration(
                  labelText: tr('Type {0} to confirm', [tr(_EraseConfirmDialog.word)]),
                ),
                onChanged: (_) => setState(() {}),
                onSubmitted: (_) {
                  if (_confirmed) Navigator.pop(context, _EraseChoice.erase);
                },
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(tr('Cancel'), style: TextStyle(color: p.textSecondary)),
        ),
        TextButton(
          onPressed: _confirmed ? () => Navigator.pop(context, _EraseChoice.erase) : null,
          child: Text(
            hasAccount ? tr('Erase this phone') : tr('Erase everything'),
            style: TextStyle(
              color: _confirmed ? p.dangerText : p.textDisabled,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
      ],
    );
  }
}
