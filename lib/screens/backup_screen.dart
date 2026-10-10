import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:path/path.dart' as p;
import 'package:provider/provider.dart';

import '../config/app_info.dart';
import '../services/backup/backup_format.dart';
import '../services/backup/backup_service.dart';
import '../services/document_picker.dart';
import '../services/file_sharer.dart';
import '../services/rest_alert_service.dart';
import '../state/body_store.dart';
import '../state/goal_store.dart';
import '../state/history_store.dart';
import '../state/library_store.dart';
import '../state/live_workout.dart';
import '../state/progress_photo_store.dart';
import '../state/rest_store.dart';
import '../state/routine_store.dart';
import '../state/settings_controller.dart';
import '../state/training_profile.dart';
import '../theme/app_palette.dart';
import '../theme/app_theme.dart';
import '../utils/units.dart';
import '../widgets/buttons.dart';
import '../widgets/common.dart';
import '../widgets/glass.dart';

/// The line Welcome and onboarding's plan page use to offer a restore.
const kRestorePrompt = 'Restore from a backup';

/// Opens Settings › Data › Back up and restore (also Welcome's and the
/// plan page's "Restore from a backup"). With [file] (a backup opened from
/// another app) it is checked at once, as if chosen.
///
/// After a restore or a merge, [onRestored] runs once the screen has closed
/// (the plan page pops the questions under it), and only then does a restore
/// that couldn't finish say so in "Almost restored": shown by the screen
/// itself, the dialog went with the routes popped after it, unread.
Future<void> openBackupScreen(BuildContext context,
    {PickedDocument? file, void Function(NavigatorState nav)? onRestored}) async {
  final nav = Navigator.of(context);
  final restored =
      await nav.push(MaterialPageRoute<_Restored>(builder: (_) => BackupScreen(file: file)));
  if (restored == null) return;
  onRestored?.call(nav);
  final incomplete = restored.incomplete;
  if (incomplete == null || !nav.mounted) return;
  await showDialog<void>(
    context: nav.context,
    builder: (ctx) => AlertDialog(
      title: const Text('Almost restored'),
      content: Text(incomplete),
      actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('OK'))],
    ),
  );
}

/// What [BackupScreen] closes with after a restore or a merge: what it
/// couldn't finish, if anything.
class _Restored {
  const _Restored(this.incomplete);
  final String? incomplete;
}

/// "Last backup: Tue, Oct 6, 2026", or null before the first.
String? lastBackupLabel(DateTime? at) =>
    at == null ? null : 'Last backup: ${DateFormat('EEE, MMM d, y').format(at)}';

enum _Stage { overview, checking, preview, restoring }

/// How a backup comes back (logging.md §12.3).
enum RestoreMode {
  /// This phone becomes the backup.
  replace('Replace'),

  /// The backup's workouts, routines and exercises this phone lacks are
  /// added; everything here stays.
  merge('Merge');

  const RestoreMode(this.label);
  final String label;
}

/// Back up everything to one `.wtbackup` file (share sheet), and restore
/// one: pick it, see what it holds next to what this phone has (the dry
/// run), then replace this phone's data, after a safety copy.
class BackupScreen extends StatefulWidget {
  const BackupScreen({super.key, this.file});

  /// A backup to check as the screen opens: one opened from another app.
  final PickedDocument? file;

  @override
  State<BackupScreen> createState() => _BackupScreenState();
}

class _BackupScreenState extends State<BackupScreen> {
  _Stage _stage = _Stage.overview;
  bool _backingUp = false;
  String? _backupError;
  String? _restoreError;
  BackupPreview? _preview;
  RestoreMode _mode = RestoreMode.replace;
  List<File> _safetyCopies = const [];
  List<File> _weeklyCopies = const [];
  final _backupButton = GlobalKey();

  BackupService get _service => context.read<BackupService>();

  @override
  void initState() {
    super.initState();
    _loadSafetyCopies();
    if (widget.file case final file?) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _inspect(file.bytes, file.name);
      });
    }
  }

  Future<void> _loadSafetyCopies() async {
    // Read before the first await: the screen can be closed meanwhile.
    final service = _service;
    try {
      final copies = await service.safetyCopies();
      final weekly = await service.weeklyCopies();
      if (mounted) {
        setState(() {
          _safetyCopies = copies;
          _weeklyCopies = weekly;
        });
      }
    } catch (e) {
      debugPrint('Safety copies: $e');
    }
  }

  Future<void> _backUp() async {
    final sharer = context.read<FileSharer>();
    final messenger = ScaffoldMessenger.of(context);
    setState(() {
      _backingUp = true;
      _backupError = null;
    });
    try {
      final backup = await _service.createBackup();
      // On iPad the share sheet points at the button.
      final box = _backupButton.currentContext?.findRenderObject() as RenderBox?;
      final origin = box == null || !box.hasSize ? null : box.localToGlobal(Offset.zero) & box.size;
      final outcome = await sharer.shareFile(backup.file,
          mimeType: BackupFormat.mimeType, subject: '${AppInfo.name} backup', origin: origin);
      // A closed sheet saved nothing: no date, no "Backed up".
      if (outcome == ShareOutcome.dismissed) return;
      await _service.markBackedUp(backup);
      final what = '${plural(backup.count('workouts'), 'workout')} '
          'and ${plural(backup.count('routines'), 'routine')}';
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(
            content: Text(outcome == ShareOutcome.shared
                ? 'Backed up $what.'
                // The platform can't say where it went.
                : 'Backup file of $what handed over. Check that it was saved.')));
    } catch (e) {
      debugPrint('Backup failed: $e');
      if (mounted) _backupError = 'Couldn\'t make the backup. Try again.';
    } finally {
      if (mounted) setState(() => _backingUp = false);
    }
  }

  Future<void> _chooseFile() async {
    final picker = context.read<DocumentPicker>();
    setState(() => _restoreError = null);
    final PickedDocument? picked;
    try {
      picked = await picker.pickDocument();
    } catch (e) {
      debugPrint('Backup picker: $e');
      if (mounted) setState(() => _restoreError = 'Couldn\'t open that file. Try again.');
      return;
    }
    if (picked == null || !mounted) return;
    await _inspect(picked.bytes, picked.name);
  }

  Future<void> _openSafetyCopy(File file) async {
    setState(() => _restoreError = null);
    try {
      await _inspect(await file.readAsBytes(), p.basename(file.path));
    } on FileSystemException catch (e) {
      debugPrint('Safety copy: $e');
      if (mounted) setState(() => _restoreError = 'Couldn\'t open that safety copy.');
    }
  }

  Future<void> _inspect(Uint8List bytes, String name) async {
    setState(() => _stage = _Stage.checking);
    try {
      final preview = await _service.inspect(bytes, fileName: name);
      if (!mounted) return;
      setState(() {
        _preview = preview;
        _mode = RestoreMode.replace;
        _stage = _Stage.preview;
      });
    } on BackupException catch (e) {
      debugPrint('Backup rejected: $e');
      if (mounted) {
        setState(() {
          _stage = _Stage.overview;
          _restoreError = e.message;
        });
      }
    } catch (e) {
      debugPrint('Backup check failed: $e');
      if (mounted) {
        setState(() {
          _stage = _Stage.overview;
          _restoreError = 'Couldn\'t read that file. Nothing on this phone was changed.';
        });
      }
    }
  }

  Future<void> _restore() async {
    final preview = _preview!;
    final mode = _mode;
    final ok = await confirmDialog(
      context,
      title: mode == RestoreMode.merge
          ? 'Add the backup to this phone?'
          : 'Replace this phone\'s data?',
      message: mode == RestoreMode.merge
          ? 'The backup\'s workouts, routines, exercises and goals that this phone doesn\'t '
              'have are added; what\'s here stays as it is. A safety copy is saved first.'
          : 'Workouts, routines, exercises, goals, settings and photos on this phone are '
              'replaced by the backup\'s. A safety copy of what\'s here now is saved first.',
      confirmLabel: mode.label,
      destructive: mode == RestoreMode.replace,
    );
    if (!ok || !mounted) return;
    final nav = Navigator.of(context);
    final messenger = ScaffoldMessenger.of(context);
    final live = context.read<LiveWorkout?>();
    final restAlerts = context.read<RestAlerts>();
    final settings = context.read<SettingsController>();
    final training = context.read<TrainingProfile>();
    final stores = (
      context.read<LibraryStore>(),
      context.read<RoutineStore>(),
      context.read<HistoryStore>(),
      context.read<GoalStore>(),
      context.read<BodyStore>(),
    );
    setState(() {
      _stage = _Stage.restoring;
      _restoreError = null;
    });

    String? incomplete;
    MergeResult? merged;
    try {
      if (mode == RestoreMode.merge) {
        merged = await _service.merge(preview);
      } else {
        // The restore replaces an unfinished workout (the summary warns),
        // so a minimised one ends first; a merge leaves it alone.
        live?.end();
        await _service.restore(preview);
      }
    } on RestoreIncompleteException catch (e) {
      incomplete = 'Your workouts and routines were restored, but not everything else '
          '(${e.failedSteps.join(', ')}). Restore the backup again to finish.';
    } catch (e) {
      debugPrint('Restore failed: $e');
      if (mounted) {
        setState(() {
          _stage = _Stage.preview;
          _restoreError = switch (e) {
            BackupException() => e.message,
            SafetyCopyFailedException() => 'Couldn\'t save a safety copy of this phone\'s data '
                'first, so nothing was restored. Free some space and try again.',
            _ => 'Couldn\'t restore the backup. Nothing on this phone was changed.',
          };
        });
      }
      return;
    }

    if (mode == RestoreMode.replace) {
      // The workouts it was for were replaced: a rest left by an earlier
      // run goes too (the minimised workout's went with `end` above).
      await stopRest(alerts: restAlerts, store: settings.rest);
    }
    settings.reload();
    training.reload();
    // A backup always comes from a lifter past Welcome; this one is too.
    if (!training.isOnboarded) await training.completeOnboarding();
    final (library, routines, history, goals, body) = stores;
    await Future.wait([library.load(), routines.load(), history.load(), goals.load(), body.load()]);
    // What couldn't be restored is said by openBackupScreen once this is
    // closed and its caller has moved on.
    nav.pop(_Restored(incomplete));
    if (incomplete != null) return;
    final when = DateFormat('EEE, MMM d, y').format(preview.createdAt);
    final text = merged == null
        ? 'Restored the backup from $when.'
        : merged.count('workouts') + merged.count('routines') == 0
            ? 'Nothing to add: this phone already had everything in the backup from $when.'
            : 'Added ${plural(merged.count('workouts'), 'workout')} and '
                '${plural(merged.count('routines'), 'routine')} from the backup of $when.';
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(text)));
  }

  @override
  Widget build(BuildContext context) {
    final busy = _stage == _Stage.checking || _stage == _Stage.restoring;
    return PopScope(
      // Back from the summary returns to the start; nothing leaves mid-way.
      canPop: _stage == _Stage.overview && !_backingUp,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop || busy || _backingUp) return;
        setState(() {
          _stage = _Stage.overview;
          _restoreError = null;
        });
      },
      child: GlassScaffold(
        appBar: AppBar(
          title: Text(_stage == _Stage.preview ? 'Restore this backup?' : 'Back up and restore'),
          // Nothing leaves while a backup is checked or restored.
          automaticallyImplyLeading: !busy,
        ),
        body: Column(
          children: [
            Expanded(
              child: AnimatedSwitcher(
                duration: const Duration(milliseconds: 200),
                child: KeyedSubtree(
                  key: ValueKey(_stage),
                  child: switch (_stage) {
                    _Stage.overview => _overview(context),
                    _Stage.checking => const _Busy(label: 'Checking the backup…'),
                    _Stage.preview => _PreviewView(
                        preview: _preview!,
                        error: _restoreError,
                        mode: _mode,
                        onMode: (m) => setState(() => _mode = m),
                      ),
                    _Stage.restoring => const _Busy(label: 'Restoring…'),
                  },
                ),
              ),
            ),
          ],
        ),
        bottom: _stage == _Stage.preview
            ? _RestoreBar(mode: _mode, onRestore: _restore, onAnother: _chooseFile)
            : null,
      ),
    );
  }

  Widget _overview(BuildContext context) {
    final p = context.palette;
    final workouts = context.select<HistoryStore, int>((h) => h.sessions.length);
    final routines = context.select<RoutineStore, int>((r) => r.routines.length);
    return ListView(
      padding: const EdgeInsets.fromLTRB(AppSpacing.lg, 0, AppSpacing.lg, AppSpacing.xxl),
      children: [
        GlassPanel(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('Back up', style: AppType.title(22, color: p.textPrimary)),
              const SizedBox(height: AppSpacing.sm),
              const Text(
                'One file with everything on this phone: workouts (Recently deleted too), '
                'routines, exercises, goals, settings, favourites, machine photos and progress '
                'photos. Save it to Drive or Files, or send it to yourself, then restore it '
                'here or on a new phone.',
              ),
              const SizedBox(height: AppSpacing.md),
              _Counts(workouts: workouts, routines: routines),
              ValueListenableBuilder<DateTime?>(
                valueListenable: _service.lastBackupAt,
                builder: (_, at, _) => Text(lastBackupLabel(at) ?? 'No backup from this phone yet',
                    style: TextStyle(color: p.textSecondary)),
              ),
              if (_backupError != null) ...[
                const SizedBox(height: AppSpacing.md),
                InlineError(_backupError!),
              ],
              const SizedBox(height: AppSpacing.lg),
              PrimaryButton(
                key: _backupButton,
                label: 'Back up to a file',
                icon: Icons.save_alt_rounded,
                loading: _backingUp,
                onPressed: _backingUp ? null : _backUp,
              ),
            ],
          ),
        ),
        const SizedBox(height: AppSpacing.lg),
        GlassPanel(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('Restore', style: AppType.title(22, color: p.textPrimary)),
              const SizedBox(height: AppSpacing.sm),
              const Text(
                'Replaces what\'s on this phone with a backup file, or adds what it has that '
                'this phone doesn\'t. You see what it holds before anything changes, and a '
                'safety copy of what\'s here is saved first.',
              ),
              if (_restoreError != null) ...[
                const SizedBox(height: AppSpacing.md),
                InlineError(_restoreError!),
              ],
              const SizedBox(height: AppSpacing.lg),
              GlassButton(
                label: 'Choose a backup file',
                icon: Icons.folder_open_rounded,
                expand: true,
                onPressed: _backingUp ? null : _chooseFile,
              ),
              if (_safetyCopies.isNotEmpty) ...[
                const SizedBox(height: AppSpacing.lg),
                const Text('Safety copies on this phone',
                    style: TextStyle(fontWeight: FontWeight.w600)),
                const SizedBox(height: 2),
                Text('Saved before each restore. The newest '
                    '${BackupService.safetyCopiesKept} are kept.',
                    style: TextStyle(color: p.textSecondary, fontSize: 13)),
                Material(
                  type: MaterialType.transparency,
                  child: Column(
                    children: [
                      for (final f in _safetyCopies)
                        ListTile(
                          contentPadding: EdgeInsets.zero,
                          leading: const Icon(Icons.history_rounded),
                          title: Text(_safetyLabel(f)),
                          trailing: const Icon(Icons.chevron_right_rounded),
                          onTap: _backingUp ? null : () => _openSafetyCopy(f),
                        ),
                    ],
                  ),
                ),
              ],
              if (_weeklyCopies.isNotEmpty) ...[
                const SizedBox(height: AppSpacing.lg),
                const Text('Weekly copies on this phone',
                    style: TextStyle(fontWeight: FontWeight.w600)),
                const SizedBox(height: 2),
                Text('Made once a week; the newest ${BackupService.weeklyCopiesKept} are kept. '
                    'They stay on this phone, so they don\'t replace a backup file.',
                    style: TextStyle(color: p.textSecondary, fontSize: 13)),
                Material(
                  type: MaterialType.transparency,
                  child: Column(
                    children: [
                      for (final f in _weeklyCopies)
                        ListTile(
                          contentPadding: EdgeInsets.zero,
                          leading: const Icon(Icons.event_repeat_rounded),
                          title: Text(_weeklyLabel(f)),
                          trailing: const Icon(Icons.chevron_right_rounded),
                          onTap: _backingUp ? null : () => _openSafetyCopy(f),
                        ),
                    ],
                  ),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }

  /// "Before the restore of Oct 6, 18:15", from the file's name.
  static String _safetyLabel(File f) {
    final at = BackupFormat.timeOf(p.basename(f.path));
    if (at == null) return p.basename(f.path);
    return 'Before the restore of ${DateFormat('MMM d, y, HH:mm').format(at)}';
  }

  /// "Copy of Tue, Oct 6, 2026", from the file's name.
  static String _weeklyLabel(File f) {
    final at = BackupFormat.timeOf(p.basename(f.path));
    if (at == null) return p.basename(f.path);
    return 'Copy of ${DateFormat('EEE, MMM d, y').format(at)}';
  }
}

/// "12 workouts · 3 routines", and the progress photos when there are any:
/// the file carries those body photos too, so the lifter sees that before
/// sharing it.
class _Counts extends StatelessWidget {
  const _Counts({required this.workouts, required this.routines});
  final int workouts;
  final int routines;

  @override
  Widget build(BuildContext context) {
    final photos = context.read<ProgressPhotoStore?>();
    Widget line(int photoCount) => Text(
          [
            plural(workouts, 'workout'),
            plural(routines, 'routine'),
            if (photoCount > 0) plural(photoCount, 'progress photo'),
          ].join(' · '),
          style: const TextStyle(fontWeight: FontWeight.w600),
        );
    if (photos == null) return line(0);
    return ValueListenableBuilder(
      valueListenable: photos.listenable(),
      builder: (_, _, _) => line(photos.length),
    );
  }
}

class _Busy extends StatelessWidget {
  const _Busy({required this.label});
  final String label;

  @override
  Widget build(BuildContext context) => Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const CircularProgressIndicator.adaptive(),
            const SizedBox(height: AppSpacing.lg),
            Text(label, style: context.secondaryText),
          ],
        ),
      );
}

/// The dry run: what the backup holds next to what this phone has, and
/// what restoring it changes.
class _PreviewView extends StatelessWidget {
  const _PreviewView({
    required this.preview,
    required this.mode,
    required this.onMode,
    this.error,
  });

  final BackupPreview preview;
  final String? error;
  final RestoreMode mode;
  final ValueChanged<RestoreMode> onMode;

  /// Rows of the comparison, the in-progress count left for the warning.
  List<(String, int, int)> _rows() {
    final rows = <(String, int, int)>[];
    for (final s in preview.sections) {
      for (final c in s.backup) {
        if (c.key == 'in_progress') continue;
        final current = s.current.where((x) => x.key == c.key).fold(0, (n, x) => n + x.value);
        rows.add((c.label, c.value, current));
      }
    }
    return rows;
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final when = DateFormat('EEE, MMM d, y, HH:mm').format(preview.createdAt);
    final numbers =
        TextStyle(fontFeatures: const [FontFeature.tabularFigures()], color: p.textPrimary);
    final head = TextStyle(color: p.textSecondary, fontSize: 12.5, fontWeight: FontWeight.w600);
    return ListView(
      padding: const EdgeInsets.fromLTRB(AppSpacing.lg, 0, AppSpacing.lg, AppSpacing.xxl),
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(
              AppSpacing.cardInset, 0, AppSpacing.cardInset, AppSpacing.md),
          child: Text('Backup from $when${preview.fileName == null ? '' : '\n${preview.fileName}'}',
              style: TextStyle(color: p.textSecondary)),
        ),
        GlassPanel(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  const Expanded(child: SizedBox()),
                  SizedBox(width: 76, child: Text('Backup', textAlign: TextAlign.end, style: head)),
                  SizedBox(
                      width: 92, child: Text('This phone', textAlign: TextAlign.end, style: head)),
                ],
              ),
              for (final (label, backup, current) in _rows())
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  child: MergeSemantics(
                    child: Row(
                      children: [
                        Expanded(child: Text(label)),
                        SizedBox(
                          width: 76,
                          child: Text('$backup', textAlign: TextAlign.end,
                              style: numbers.copyWith(fontWeight: FontWeight.w700)),
                        ),
                        SizedBox(
                          width: 92,
                          child: Text('$current', textAlign: TextAlign.end,
                              style: numbers.copyWith(color: p.textSecondary)),
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: AppSpacing.lg),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: AppSpacing.cardInset),
          child: GlassSegmented<RestoreMode>(
            values: RestoreMode.values,
            selected: mode,
            labelOf: (m) => m.label,
            onChanged: onMode,
          ),
        ),
        if (mode == RestoreMode.replace)
          _Note(
            icon: Icons.swap_horiz_rounded,
            text: 'Replace: this phone\'s workouts, routines, exercises, goals, settings and '
                'photos become the backup\'s. A safety copy of what\'s here now is saved '
                'first, so you can go back.',
          )
        else
          _Note(
            icon: Icons.merge_rounded,
            text: 'Merge: the backup\'s workouts, routines, exercises, goals and photos that '
                'this phone doesn\'t have are added. Everything here stays as it is, your '
                'settings included. A safety copy is saved first.',
          ),
        if (preview.replacesWorkoutInProgress && mode == RestoreMode.replace)
          _Note(
            icon: Icons.warning_amber_rounded,
            color: p.dangerText,
            text: 'The workout you haven\'t finished on this phone will be replaced too.',
          ),
        if (preview.kept.isNotEmpty)
          _Note(
            icon: Icons.info_outline_rounded,
            text: 'Not in this backup, so this phone keeps its own: ${preview.kept.join(', ')}.',
          ),
        if (preview.skipped.isNotEmpty)
          _Note(
            icon: Icons.info_outline_rounded,
            text: 'Made with a newer version of the app, so left out: '
                '${preview.skipped.join(', ')}.',
          ),
        if (error != null) ...[
          const SizedBox(height: AppSpacing.md),
          InlineError(error!),
        ],
      ],
    );
  }
}

class _Note extends StatelessWidget {
  const _Note({required this.icon, required this.text, this.color});
  final IconData icon;
  final String text;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final c = color ?? context.palette.textSecondary;
    return Padding(
      padding:
          const EdgeInsets.fromLTRB(AppSpacing.cardInset, AppSpacing.sm, AppSpacing.cardInset, 0),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 18, color: c),
          const SizedBox(width: AppSpacing.sm),
          Expanded(child: Text(text, style: TextStyle(color: c))),
        ],
      ),
    );
  }
}

class _RestoreBar extends StatelessWidget {
  const _RestoreBar({required this.mode, required this.onRestore, required this.onAnother});
  final RestoreMode mode;
  final VoidCallback onRestore;
  final VoidCallback onAnother;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Padding(
      padding:
          const EdgeInsets.fromLTRB(AppSpacing.lg, AppSpacing.sm, AppSpacing.lg, AppSpacing.md),
      child: Row(
        children: [
          Expanded(
            child: GlassButton(label: 'Another file', expand: true, onPressed: onAnother),
          ),
          const SizedBox(width: AppSpacing.md),
          Expanded(
            child: GlassButton(
              label: mode == RestoreMode.merge ? 'Merge' : 'Restore',
              icon: mode == RestoreMode.merge
                  ? Icons.merge_rounded
                  : Icons.settings_backup_restore_rounded,
              color: mode == RestoreMode.merge ? null : p.dangerText,
              expand: true,
              onPressed: onRestore,
            ),
          ),
        ],
      ),
    );
  }
}
