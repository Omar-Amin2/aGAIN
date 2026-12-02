import 'dart:async';

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../config/app_info.dart';
import '../db/repositories/session_repository.dart';
import '../l10n/l10n.dart';
import '../services/backup/backup_service.dart';
import '../services/data_eraser.dart';
import '../services/export/csv_export_service.dart';
import '../services/export/workout_csv.dart';
import '../services/file_sharer.dart';
import '../services/health_exporter.dart';
import '../state/account_controller.dart';
import '../state/account_return.dart';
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
import '../widgets/cloud_backup_panel.dart';
import '../widgets/common.dart';
import '../widgets/glass.dart';
import '../widgets/routine_share_sheets.dart';
import '../widgets/settings_primitives.dart';
import 'account_screen.dart';
import 'backup_screen.dart';
import 'import/workout_import_screen.dart';
import 'recently_deleted_screen.dart';

/// Settings › Backup & data sections 2–5: Offline backup, Import & export,
/// Recovery (Recently deleted) and Danger zone (conditional cloud withdraw +
/// Erase all data on this phone). Never paywalled.
class DataSettingsSection extends StatelessWidget {
  const DataSettingsSection({super.key});

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final deleted = context.select<HistoryStore, int>((h) => h.recentlyDeleted.length);
    final routinesDeleted = context.select<RoutineStore, int>((r) => r.recentlyDeleted.length);
    final totalDeleted = deleted + routinesDeleted;
    final days = SessionRepository.deletedRetention.inDays;
    final account = context.watch<AccountController?>();
    final canWithdrawCloud =
        account != null && account.status == AccountStatus.signedIn && account.hasConsent;
    final rowDivider = Divider(height: 1, indent: 56, endIndent: 16, color: p.glassBorder);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // 2. Offline backup
        SectionLabel(tr('Offline backup')),
        GlassPanel(
          padding: EdgeInsets.zero,
          child: ValueListenableBuilder<DateTime?>(
            valueListenable: context.read<BackupService>().lastBackupAt,
            builder: (context, at, _) => SettingsRow(
              icon: Icons.inventory_2_outlined,
              title: tr('Offline backup files (.wtbackup)'),
              subtitle: at == null ? null : tr('Last file backup: {0}', [DateFormat.yMMMEd().format(at)]),
              onTap: () => openBackupScreen(context),
            ),
          ),
        ),

        // 3. Import & export
        SectionLabel(tr('Import & export')),
        GlassPanel(
          padding: EdgeInsets.zero,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SettingsRow(
                icon: Icons.file_download_outlined,
                title: tr(kImportLabel),
                onTap: () => openWorkoutImport(context),
              ),
              rowDivider,
              SettingsRow(
                icon: Icons.playlist_add_outlined,
                title: tr('Add a shared routine'),
                onTap: () => showAddSharedRoutine(context),
              ),
              rowDivider,
              SettingsRow(
                icon: Icons.file_upload_outlined,
                title: tr('Export workouts (CSV)'),
                onTap: () => showExportSheet(context),
              ),
              rowDivider,
              // Its own context: on iPad the share sheet points at the row.
              Builder(
                builder: (row) => SettingsRow(
                  icon: Icons.table_chart_outlined,
                  title: tr('Export measurements (CSV)'),
                  onTap: () => exportMeasurements(row),
                ),
              ),
            ],
          ),
        ),

        // 4. Recovery
        SectionLabel(tr('Recovery')),
        GlassPanel(
          padding: EdgeInsets.zero,
          child: SettingsRow(
            icon: Icons.restore_from_trash_outlined,
            title: tr('Recently deleted'),
            subtitle: tr('Kept for {0} days', [days]),
            trailing: totalDeleted > 0
                ? Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      _CountPill(count: totalDeleted),
                      const SizedBox(width: AppSpacing.xs),
                      ExcludeSemantics(
                        child: Icon(Icons.chevron_right_rounded, size: 22, color: p.textSecondary),
                      ),
                    ],
                  )
                : null,
            onTap: () => openRecentlyDeleted(context),
          ),
        ),

        // 5. Danger zone
        const SizedBox(height: AppSpacing.xl),
        SettingsDangerPanel(
          title: tr('Danger zone'),
          child: Material(
            type: MaterialType.transparency,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (canWithdrawCloud) ...[
                  SettingsRow(
                    destructive: true,
                    showChevron: false,
                    icon: Icons.cloud_off_rounded,
                    title: tr('Turn off backup and erase the cloud copy'),
                    subtitle: tr('Keeps data on this phone'),
                    onTap: account.isBusy ? null : () => withdrawCloudBackup(context),
                  ),
                  Divider(
                    height: 1,
                    indent: 56,
                    endIndent: 16,
                    color: p.danger.withValues(alpha: 0.28),
                  ),
                ],
                SettingsRow(
                  destructive: true,
                  showChevron: false,
                  icon: Icons.delete_forever_outlined,
                  title: tr('Erase all data on this phone'),
                  subtitle: tr('Clears workouts, routines, photos & settings'),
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

class _CountPill extends StatelessWidget {
  const _CountPill({required this.count});
  final int count;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: AppSpacing.sm, vertical: 2),
      decoration: BoxDecoration(
        color: p.glassFillStrong,
        borderRadius: BorderRadius.circular(AppRadii.pill),
        border: Border.all(color: p.glassBorder),
      ),
      child: Text(
        NumberFormat.decimalPattern().format(count),
        style: TextStyle(
          color: p.textPrimary,
          fontSize: 12.5,
          fontWeight: FontWeight.w700,
          fontFeatures: const [FontFeature.tabularFigures()],
        ),
      ),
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
                tr('This deletes every workout, routine, custom exercise, goal, photo and setting on this phone, Recently deleted included. It can\'t be undone.'),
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
