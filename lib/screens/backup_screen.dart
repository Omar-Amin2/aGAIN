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
import '../services/opened_files.dart';
import '../services/rest_alert_service.dart';
import '../state/account_controller.dart';
import '../state/body_store.dart';
import '../state/checkin_store.dart';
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
import '../utils/date_grouping.dart' show clockTime;
import '../widgets/buttons.dart';
import '../widgets/common.dart';
import '../widgets/glass.dart';
import '../widgets/routine_share_sheets.dart';
import 'onboarding/welcome_back_screen.dart' show openAccountReturn;
import 'import/workout_import_screen.dart' show openWorkoutImport;
import '../l10n/l10n.dart';

/// The line Welcome and onboarding's plan page use to offer a restore.
const kRestorePrompt = 'Restore from a backup';

/// Opens Settings › Data › Back up and restore (also Welcome's and the
/// plan page's "Restore from a backup"). With [file] (a backup opened from
/// another app) it is checked at once, as if chosen; with [safetyCopy] (a
/// restore's Go back) that copy is. With [restoreFirst] (Welcome, the plan
/// page, an opened file: the lifter came to restore) the Restore card comes
/// first, its button the main one; an empty phone always gets it so.
///
/// After a restore or a merge, [onRestored] runs once the screen has closed
/// (the plan page pops the questions under it), and only then does a restore
/// that couldn't finish say so in "Almost restored": shown by the screen
/// itself, the dialog went with the routes popped after it, unread.
Future<void> openBackupScreen(BuildContext context,
    {PickedDocument? file,
    File? safetyCopy,
    bool restoreFirst = false,
    void Function(NavigatorState nav)? onRestored}) async {
  final nav = Navigator.of(context);
  final result = await nav.push(MaterialPageRoute<Object>(
      builder: (_) => BackupScreen(
          file: file, safetyCopy: safetyCopy, restoreFirst: restoreFirst, offerGoBack: onRestored == null)));
  // A workout export chosen here: the import, in this screen's place, with
  // the same [onRestored] should a backup be chosen there in turn.
  if (result is _ImportInstead) {
    if (nav.mounted) await openWorkoutImport(nav.context, file: result.doc, onRestored: onRestored);
    return;
  }
  if (result is! _Restored) return;
  final restored = result;
  onRestored?.call(nav);
  final incomplete = restored.incomplete;
  if (incomplete == null || !nav.mounted) return;
  await showDialog<void>(
    context: nav.context,
    builder: (ctx) => AlertDialog(
      title: Text(tr('Almost restored')),
      content: Text(incomplete),
      actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: Text(tr('OK')))],
    ),
  );
}

/// Welcome's and the plan page's "Restore from a backup": the lifter's old
/// phone may have backed up to the account (Back up & sync) or to a file,
/// so both are offered. From the account, Back up & sync opens on Sign in;
/// once its workouts are down, Welcome takes the lifter on
/// (`WelcomeScreen`), and [onRestored] runs when they come back from it, as
/// after a file's restore ([openBackupScreen]).
Future<void> openRestoreChoice(BuildContext context, {void Function(NavigatorState nav)? onRestored}) async {
  final nav = Navigator.of(context);
  final fromAccount = await showGlassSheet<bool>(context, builder: (_) => const _RestoreChoiceSheet());
  if (fromAccount == null || !nav.mounted) return;
  if (!fromAccount) {
    await openBackupScreen(nav.context, restoreFirst: true, onRestored: onRestored);
    return;
  }
  // Signed in, Welcome back takes it from there (owner, 21 Oct).
  await openAccountReturn(nav.context);
  if (nav.mounted) onRestored?.call(nav);
}

class _RestoreChoiceSheet extends StatelessWidget {
  const _RestoreChoiceSheet();

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    Widget option(IconData icon, String title, String subtitle, {required bool account}) => ListTile(
          contentPadding: EdgeInsets.zero,
          minTileHeight: 56,
          leading: Icon(icon, color: p.accentText),
          title: Text(title, style: const TextStyle(fontWeight: FontWeight.w700)),
          subtitle: Text(subtitle, style: TextStyle(color: p.textSecondary, fontSize: 13)),
          trailing: Icon(Icons.chevron_right_rounded, color: p.textTertiary),
          onTap: () => Navigator.pop(context, account),
        );
    return SingleChildScrollView(
      child: Material(
        type: MaterialType.transparency,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(tr(kRestorePrompt), style: Theme.of(context).textTheme.titleLarge),
            const SizedBox(height: AppSpacing.sm),
            option(Icons.cloud_download_outlined, tr('From your account'),
                tr('Sign in, and your workouts download from the account\'s backup.'),
                account: true),
            option(Icons.folder_open_rounded, tr('From a backup file'),
                tr('A {0} file you saved to Drive or Files, or sent to yourself.', [BackupFormat.extension]),
                account: false),
          ],
        ),
      ),
    );
  }
}

/// What [BackupScreen] closes with after a restore or a merge: what it
/// couldn't finish, if anything.
class _Restored {
  const _Restored(this.incomplete);
  final String? incomplete;
}

/// What [BackupScreen] closes with when the file chosen was a workout
/// export: [openBackupScreen] opens the import on it.
class _ImportInstead {
  const _ImportInstead(this.doc);
  final PickedDocument doc;
}

/// "Last backup: Tue, Oct 6, 2026", or null before the first.
String? lastBackupLabel(DateTime? at) =>
    at == null ? null : tr('Last backup: {0}', [DateFormat.yMMMEd().format(at)]);

enum _Stage { overview, checking, preview, restoring }

/// How a backup comes back (logging.md §12.3).
enum RestoreMode {
  /// This phone becomes the backup.
  replace('Replace'),

  /// The backup's workouts, routines and exercises this phone lacks are
  /// added; everything here stays.
  merge('Merge');

  const RestoreMode(this._label);
  final String _label;
  String get label => tr(_label);
}

/// Back up everything to one `.wtbackup` file (share sheet), and restore
/// one: pick it, see what it holds next to what this phone has (the dry
/// run), then replace this phone's data, after a safety copy.
class BackupScreen extends StatefulWidget {
  const BackupScreen(
      {super.key, this.file, this.safetyCopy, this.restoreFirst = false, this.offerGoBack = true});

  /// A backup to check as the screen opens: one opened from another app.
  final PickedDocument? file;

  /// A safety copy to check as the screen opens: a restore's Go back.
  final File? safetyCopy;

  /// The lifter came to restore: the Restore card first, with the main
  /// button (also on a phone with nothing to back up).
  final bool restoreFirst;

  /// Whether a restore's snackbar offers Go back. Not when the restore
  /// finishes onboarding (the plan page's): going back would leave an empty
  /// phone under routes it already closed.
  final bool offerGoBack;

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

  /// Whether this phone has anything a backup would carry
  /// ([BackupService.phoneHasData]); null until read. Without it, there is
  /// nothing to back up and the screen is about restoring.
  bool? _hasData;

  /// The preview is of a file from elsewhere (picked, or opened from
  /// another app), not of a safety or weekly copy on this phone: restoring
  /// it puts every workout here in a file (`BackupService.markCoveredByFile`).
  bool _fromOutsideFile = false;

  /// The refused file is one the app opens elsewhere (a workout export, a
  /// shared routine): the error offers the way there.
  ({OpenedFileKind kind, PickedDocument doc})? _misfiled;

  /// The overview's error, scrolled to once shown: a file can be refused
  /// with the list scrolled anywhere (at 200% "Choose a backup file" sits
  /// far down), or as the screen opens on a file from another app.
  final _restoreErrorKey = GlobalKey();

  BackupService get _service => context.read<BackupService>();

  @override
  void initState() {
    super.initState();
    _loadSafetyCopies();
    _loadHasData();
    if (widget.file case final file?) {
      _fromOutsideFile = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _inspect(file.bytes, file.name);
      });
    } else if (widget.safetyCopy case final copy?) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _openSafetyCopy(copy);
      });
    }
  }

  Future<void> _loadHasData() async {
    final service = _service;
    try {
      final has = await service.phoneHasData();
      if (mounted) setState(() => _hasData = has);
    } catch (e) {
      debugPrint('Backup: $e');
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
          mimeType: BackupFormat.mimeType, subject: tr('{0} backup', [AppInfo.name]), origin: origin);
      // A closed sheet saved nothing: no date, no "Backed up".
      if (outcome == ShareOutcome.dismissed) return;
      await _service.markBackedUp(backup);
      final what = listAnd([plural(backup.count('workouts'), 'workout'), plural(backup.count('routines'), 'routine')]);
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(
            content: Text(outcome == ShareOutcome.shared
                ? tr('Backed up {0}.', [what])
                // The platform can't say where it went.
                : tr('Backup file of {0} handed over. Check that it was saved.', [what]))));
    } catch (e) {
      debugPrint('Backup failed: $e');
      if (mounted) _backupError = tr('Couldn\'t make the backup. Try again.');
    } finally {
      if (mounted) setState(() => _backingUp = false);
    }
  }

  /// Shows [error] where the lifter is: in the preview's bar, or in the
  /// overview's Restore card, scrolled into view.
  void _showRestoreError(String error,
      {_Stage? stage, ({OpenedFileKind kind, PickedDocument doc})? misfiled}) {
    setState(() {
      _restoreError = error;
      _misfiled = misfiled;
      if (stage != null) _stage = stage;
    });
    if (_stage != _Stage.overview) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final at = _restoreErrorKey.currentContext;
      if (at != null && at.mounted) {
        Scrollable.ensureVisible(at, alignment: 0.3, duration: const Duration(milliseconds: 200));
      }
    });
  }

  Future<void> _chooseFile() async {
    final picker = context.read<DocumentPicker>();
    setState(() => _restoreError = null);
    final PickedDocument? picked;
    try {
      picked = await picker.pickDocument();
    } catch (e) {
      debugPrint('Backup picker: $e');
      if (mounted) _showRestoreError(tr('Couldn\'t open that file. Try again.'));
      return;
    }
    if (picked == null || !mounted) return;
    _fromOutsideFile = true;
    await _inspect(picked.bytes, picked.name);
  }

  Future<void> _openSafetyCopy(File file) async {
    setState(() => _restoreError = null);
    _fromOutsideFile = false;
    try {
      await _inspect(await file.readAsBytes(), p.basename(file.path));
    } on FileSystemException catch (e) {
      debugPrint('Safety copy: $e');
      if (mounted) _showRestoreError(tr('Couldn\'t open that safety copy.'));
    }
  }

  Future<void> _inspect(Uint8List bytes, String name) async {
    setState(() {
      _stage = _Stage.checking;
      _restoreError = null;
    });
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
      if (!mounted) return;
      // Told as an opened file is: an export or a routine is named, with
      // the way to where it opens.
      final kind = e is NotABackupException ? OpenedFileKind.of(name, bytes) : OpenedFileKind.other;
      final elsewhere = kind == OpenedFileKind.workoutCsv || kind == OpenedFileKind.routine;
      _showRestoreError(
          switch (kind) {
            OpenedFileKind.workoutCsv => tr('This is a workout export, not a backup.'),
            OpenedFileKind.routine => tr('This is a shared routine, not a backup.'),
            _ => e.message,
          },
          stage: _Stage.overview,
          misfiled: elsewhere ? (kind: kind, doc: PickedDocument(name: name, bytes: bytes)) : null);
    } catch (e) {
      debugPrint('Backup check failed: $e');
      if (mounted) {
        _showRestoreError(tr('Couldn\'t read that file. Nothing on this phone was changed.'),
            stage: _Stage.overview);
      }
    }
  }

  Future<void> _restore() async {
    final preview = _preview!;
    final mode = _mode;
    // What Replace takes for good, said again at the moment of commitment.
    final lost =
        replaceLossNote(preview, backsUp: context.read<AccountController?>()?.backupEnabled ?? false);
    // A phone with nothing on it has nothing to warn about: the safety copy
    // is still saved.
    final ok = preview.phoneIsEmpty || await confirmDialog(
      context,
      title: mode == RestoreMode.merge
          ? tr('Add the backup to this phone?')
          : tr('Replace this phone\'s data?'),
      message: mode == RestoreMode.merge
          ? tr('The backup\'s workouts, routines, exercises, goals and measurements that this phone doesn\'t have are added; what\'s here stays as it is. A safety copy is saved first.')
          : [
              ?lost,
              tr('Workouts, routines, exercises, goals, measurements, settings and photos on this phone are replaced by the backup\'s. A safety copy of what\'s here now is saved first.'),
            ].join('\n\n'),
      confirmLabel: mode.label,
      destructive: mode == RestoreMode.replace,
    );
    if (!ok || !mounted) return;
    final nav = Navigator.of(context);
    final messenger = ScaffoldMessenger.of(context);
    final reader = MediaQuery.maybeAccessibleNavigationOf(context) ?? false;
    final offerGoBack = widget.offerGoBack;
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
      context.read<CheckinStore>(),
    );
    setState(() {
      _stage = _Stage.restoring;
      _restoreError = null;
    });

    String? incomplete;
    MergeResult? merged;
    // What was here before: Go back opens it.
    File? safety;
    try {
      if (mode == RestoreMode.merge) {
        merged = await _service.merge(preview);
        safety = merged.safetyCopy;
      } else {
        // The restore replaces an unfinished workout (the summary warns),
        // so a minimised one ends first; a merge leaves it alone.
        live?.end();
        safety = await _service.restore(preview);
      }
    } on RestoreIncompleteException catch (e) {
      incomplete = tr('Your workouts and routines were restored, but not everything else ({0}). Restore the backup again to finish.', [e.failedSteps.map(tr).join(listComma)]);
    } catch (e) {
      debugPrint('Restore failed: $e');
      if (mounted) {
        setState(() {
          _stage = _Stage.preview;
          _restoreError = switch (e) {
            BackupException() => e.message,
            SafetyCopyFailedException() => tr('Couldn\'t save a safety copy of this phone\'s data first, so nothing was restored. Free some space and try again.'),
            _ => tr('Couldn\'t restore the backup. Nothing on this phone was changed.'),
          };
        });
      }
      return;
    }

    // Every workout here is now in that file: Home's "live only on this
    // phone" would be false. Before the stores reload, so Home's first
    // build after this screen never shows it.
    if (_fromOutsideFile && (mode == RestoreMode.replace || preview.currentCount('workouts') == 0)) {
      await _service.markCoveredByFile();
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
    final (library, routines, history, goals, body, checkins) = stores;
    await Future.wait([
      library.load(),
      routines.load(),
      history.load(),
      goals.load(),
      body.load(),
      checkins.load(),
    ]);
    // What couldn't be restored is said by openBackupScreen once this is
    // closed and its caller has moved on.
    nav.pop(_Restored(incomplete));
    if (incomplete != null) return;
    final when = DateFormat.yMMMEd().format(preview.createdAt);
    final text = merged == null
        ? tr('Restored the backup from {0}.', [when])
        : merged.count('workouts') + merged.count('routines') == 0
            ? tr('Nothing to add: this phone already had everything in the backup from {0}.', [when])
            : tr('Added {0} and {1} from the backup of {2}.', [plural(merged.count('workouts'), 'workout'), plural(merged.count('routines'), 'routine'), when]);
    // Go back, not Undo: it opens the safety copy's preview and asks, where
    // the app's Undo (showUndoSnack) puts things back at once. Only when the
    // phone had something to go back to.
    final hadData = preview.currentCount('workouts') + preview.currentCount('routines') > 0;
    final goBack = offerGoBack && hadData && safety != null;
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(
        content: Text(text),
        // Long enough to reach, and kept while a screen reader is on.
        duration: Duration(seconds: goBack ? 10 : 4),
        persist: goBack && reader,
        action: goBack
            ? SnackBarAction(
                label: tr('Go back'),
                onPressed: () {
                  if (nav.mounted) openBackupScreen(nav.context, safetyCopy: safety);
                },
              )
            : null,
      ));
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
          title: Text(_stage == _Stage.preview
              ? tr('Restore this backup?')
              : _restoreFirst
                  ? tr(kRestorePrompt)
                  : tr('Back up and restore')),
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
                    _Stage.checking => _Busy(label: tr('Checking the backup…')),
                    _Stage.preview => _PreviewView(
                        preview: _preview!,
                        mode: _mode,
                        // A failed restore's error was about the other way.
                        onMode: (m) => setState(() {
                          _mode = m;
                          _restoreError = null;
                        }),
                      ),
                    _Stage.restoring => _Busy(label: tr('Restoring…')),
                  },
                ),
              ),
            ),
          ],
        ),
        bottom: _stage == _Stage.preview
            ? _RestoreBar(
                mode: _mode,
                choice: !_preview!.phoneIsEmpty,
                error: _restoreError,
                onRestore: _restore,
                onAnother: _chooseFile)
            : null,
      ),
    );
  }

  /// The lifter came to restore, or there is nothing to back up.
  bool get _restoreFirst => widget.restoreFirst || _hasData == false;

  Widget _overview(BuildContext context) {
    final p = context.palette;
    final workouts = context.select<HistoryStore, int>((h) => h.sessions.length);
    final routines = context.select<RoutineStore, int>((r) => r.routines.length);
    final restoreFirst = _restoreFirst;
    final empty = _hasData == false;
    final backUp = GlassPanel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(tr('Back up'), style: AppType.title(22, color: p.textPrimary)),
          const SizedBox(height: AppSpacing.sm),
          Text(
            tr('One file with everything on this phone: workouts (Recently deleted too), routines, exercises, goals, settings, favourites, machine photos and progress photos. Save it to Drive or Files, or send it to yourself, then restore it here or on a new phone.'),
            style: TextStyle(color: p.textSecondary, height: 1.35),
          ),
          const SizedBox(height: AppSpacing.md),
          if (empty)
            Text(tr('Nothing to back up yet'), style: const TextStyle(fontWeight: FontWeight.w600))
          else
            _Counts(workouts: workouts, routines: routines),
          const SizedBox(height: AppSpacing.xs),
          ValueListenableBuilder<DateTime?>(
            valueListenable: _service.lastBackupAt,
            builder: (_, at, _) => Text(lastBackupLabel(at) ?? tr('No backup from this phone yet'),
                style: TextStyle(color: p.textSecondary, fontSize: 13)),
          ),
          if (_backupError != null) ...[
            const SizedBox(height: AppSpacing.md),
            InlineError(_backupError!),
          ],
          const SizedBox(height: AppSpacing.lg),
          // The main button only when backing up is what the lifter came
          // for; the key stays on whichever, for the iPad's share sheet.
          if (restoreFirst)
            GlassButton(
              key: _backupButton,
              label: tr('Back up to a file'),
              icon: Icons.save_alt_rounded,
              expand: true,
              onPressed: _backingUp || empty ? null : _backUp,
            )
          else
            PrimaryButton(
              key: _backupButton,
              label: tr('Back up to a file'),
              icon: Icons.save_alt_rounded,
              loading: _backingUp,
              onPressed: _backingUp || empty ? null : _backUp,
            ),
        ],
      ),
    );
    final restore = GlassPanel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(tr('Restore'), style: AppType.title(22, color: p.textPrimary)),
          const SizedBox(height: AppSpacing.sm),
          Text(
            tr('Replaces what\'s on this phone with a backup file, or adds what it has that this phone doesn\'t. You see what it holds before anything changes, and a safety copy of what\'s here is saved first.'),
            style: TextStyle(color: p.textSecondary, height: 1.35),
          ),
          if (_restoreError != null) ...[
            const SizedBox(height: AppSpacing.md),
            InlineError(_restoreError!, key: _restoreErrorKey),
            if (_misfiled case final m?)
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: TextButton.icon(
                  style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
                  icon: Icon(m.kind == OpenedFileKind.workoutCsv ? Icons.download_rounded : Icons.playlist_add_rounded,
                      size: 20),
                  label: Text(m.kind == OpenedFileKind.workoutCsv ? tr('Import it') : tr('Add it')),
                  // The import takes this screen's place: no second pick.
                  onPressed: () => m.kind == OpenedFileKind.workoutCsv
                      ? Navigator.of(context).pop(_ImportInstead(m.doc))
                      : showAddSharedRoutine(context, file: m.doc),
                ),
              ),
          ],
          const SizedBox(height: AppSpacing.lg),
          if (restoreFirst)
            PrimaryButton(
              label: tr('Choose a backup file'),
              icon: Icons.folder_open_rounded,
              onPressed: _backingUp ? null : _chooseFile,
            )
          else
            GlassButton(
              label: tr('Choose a backup file'),
              icon: Icons.folder_open_rounded,
              expand: true,
              onPressed: _backingUp ? null : _chooseFile,
            ),
          if (_safetyCopies.isNotEmpty) ...[
            Divider(color: p.glassBorder, height: AppSpacing.xl),
            Text(tr('Safety copies on this phone'),
                style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 15)),
            const SizedBox(height: 2),
            Text(tr('Saved before each restore. The newest {0} are kept.', [BackupService.safetyCopiesKept]),
                style: TextStyle(color: p.textSecondary, fontSize: 13)),
            Material(
              type: MaterialType.transparency,
              child: Column(
                children: [
                  for (final f in _safetyCopies)
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      minTileHeight: 48,
                      leading: Icon(Icons.history_rounded, color: p.accentText),
                      title: Text(_safetyLabel(f, use24h: MediaQuery.alwaysUse24HourFormatOf(context))),
                      trailing: ExcludeSemantics(
                        child: Icon(Icons.chevron_right_rounded, color: p.textSecondary),
                      ),
                      onTap: _backingUp ? null : () => _openSafetyCopy(f),
                    ),
                ],
              ),
            ),
          ],
          if (_weeklyCopies.isNotEmpty) ...[
            Divider(color: p.glassBorder, height: AppSpacing.xl),
            Text(tr('Weekly copies on this phone'),
                style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 15)),
            const SizedBox(height: 2),
            Text(tr('Made once a week; the newest {0} are kept. They stay on this phone, so they don\'t replace a backup file.', [BackupService.weeklyCopiesKept]),
                style: TextStyle(color: p.textSecondary, fontSize: 13)),
            Material(
              type: MaterialType.transparency,
              child: Column(
                children: [
                  for (final f in _weeklyCopies)
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      minTileHeight: 48,
                      leading: Icon(Icons.event_repeat_rounded, color: p.accentText),
                      title: Text(_weeklyLabel(f)),
                      trailing: ExcludeSemantics(
                        child: Icon(Icons.chevron_right_rounded, color: p.textSecondary),
                      ),
                      onTap: _backingUp ? null : () => _openSafetyCopy(f),
                    ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
    return ListView(
      // A check that outlasts the switch's fade comes back where it was.
      key: const PageStorageKey('backup-overview'),
      padding: const EdgeInsetsDirectional.fromSTEB(
          AppSpacing.lg, AppSpacing.sm, AppSpacing.lg, AppSpacing.xxl),
      children: [
        if (restoreFirst) restore else backUp,
        const SizedBox(height: AppSpacing.md),
        if (restoreFirst) backUp else restore,
      ],
    );
  }

  /// "Before the restore of Oct 6, 2026, 6:15 PM", from the file's name,
  /// on the phone's 12- or 24-hour clock ([use24h]).
  static String _safetyLabel(File f, {required bool use24h}) {
    final at = BackupFormat.timeOf(p.basename(f.path));
    if (at == null) return p.basename(f.path);
    return tr('Before the restore of {0}', ['${DateFormat.yMMMd().format(at)}$listComma${clockTime(at, use24h: use24h)}']);
  }

  /// "Copy of Tue, Oct 6, 2026", from the file's name.
  static String _weeklyLabel(File f) {
    final at = BackupFormat.timeOf(p.basename(f.path));
    if (at == null) return p.basename(f.path);
    return tr('Copy of {0}', [DateFormat.yMMMEd().format(at)]);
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
  });

  final BackupPreview preview;
  final RestoreMode mode;
  final ValueChanged<RestoreMode> onMode;

  /// Rows of the comparison: the counts a lifter weighs up (the in-progress
  /// one is left for the warning, settings and Routines tab state out).
  List<(String, int, int)> _rows() {
    final rows = <(String, int, int)>[];
    for (final s in preview.sections) {
      for (final c in s.backup) {
        if (!c.shown) continue;
        final current = s.current.where((x) => x.key == c.key).fold(0, (n, x) => n + x.value);
        rows.add((tr(c.label), c.value, current));
      }
    }
    return rows;
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final when = '${DateFormat.yMMMEd().format(preview.createdAt)}$listComma'
        '${clockTime(preview.createdAt, use24h: MediaQuery.alwaysUse24HourFormatOf(context))}';
    final lost = mode == RestoreMode.replace
        ? replaceLossNote(preview,
            backsUp: context.select<AccountController?, bool>((a) => a?.backupEnabled ?? false))
        : null;
    final numbers =
        TextStyle(fontFeatures: const [FontFeature.tabularFigures()], color: p.textPrimary);
    final head = TextStyle(color: p.textSecondary, fontSize: 12.5, fontWeight: FontWeight.w600);
    return ListView(
      padding: const EdgeInsetsDirectional.fromSTEB(
          AppSpacing.lg, AppSpacing.sm, AppSpacing.lg, AppSpacing.xxl),
      children: [
        Padding(
          padding: const EdgeInsetsDirectional.fromSTEB(
              AppSpacing.cardInset, 0, AppSpacing.cardInset, AppSpacing.md),
          child: Text(tr('Backup from {0}{1}', [when, preview.fileName == null ? '' : '\n${preview.fileName}']),
              style: TextStyle(color: p.textSecondary)),
        ),
        GlassPanel(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  const Expanded(child: SizedBox()),
                  SizedBox(width: 76, child: Text(tr('Backup'), textAlign: TextAlign.end, style: head)),
                  SizedBox(
                      width: 92, child: Text(tr('This phone'), textAlign: TextAlign.end, style: head)),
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
        // On an empty phone both ways end the same, so there is no choice:
        // Replace (a merge would keep what a fresh phone has written).
        if (preview.phoneIsEmpty)
          _Note(
            icon: Icons.settings_backup_restore_rounded,
            text: tr('This phone has nothing yet, so it becomes the backup.'),
          )
        else
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: AppSpacing.cardInset),
            child: GlassSegmented<RestoreMode>(
              values: RestoreMode.values,
              selected: mode,
              labelOf: (m) => m.label,
              onChanged: onMode,
            ),
          ),
        // Right under the choice it is about: the control above is the way
        // to keep them.
        if (lost != null)
          _Note(icon: Icons.warning_amber_rounded, color: p.dangerText, text: lost),
        if (preview.phoneIsEmpty)
          const SizedBox.shrink()
        else if (mode == RestoreMode.replace)
          _Note(
            icon: Icons.swap_horiz_rounded,
            text: tr('Replace: this phone\'s workouts, routines, exercises, goals, measurements, settings and photos become the backup\'s. A safety copy of what\'s here now is saved first, so you can go back.'),
          )
        else
          _Note(
            icon: Icons.merge_rounded,
            text: tr('Merge: the backup\'s workouts, routines, exercises, goals, measurements and photos that this phone doesn\'t have are added. Everything here stays as it is, your settings included. A safety copy is saved first.'),
          ),
        if (preview.replacesWorkoutInProgress && mode == RestoreMode.replace)
          _Note(
            icon: Icons.warning_amber_rounded,
            color: p.dangerText,
            text: tr('The workout you haven\'t finished on this phone will be replaced too.'),
          ),
        if (preview.kept.isNotEmpty)
          _Note(
            icon: Icons.info_outline_rounded,
            text: tr('Not in this backup, so this phone keeps its own: {0}.', [preview.kept.map(tr).join(listComma)]),
          ),
        // Their ids are a newer build's, with no name this one can show.
        if (preview.skipped.isNotEmpty)
          _Note(
            icon: Icons.info_outline_rounded,
            text: tr('Some data made by a newer version of the app was left out.'),
          ),
      ],
    );
  }
}

/// What a Replace of [preview] takes off this phone that the backup doesn't
/// bring back ("3 workouts on this phone aren't in this backup…"), or null
/// when nothing. With [backsUp] (Back up & sync on), those already in the
/// account aren't lost: a restore deletes nothing there, and the next sync
/// brings them back (`erase_restore_sync_test`).
String? replaceLossNote(BackupPreview preview, {required bool backsUp}) {
  final workouts = preview.replaceRemoves('workouts');
  final routines = preview.replaceRemoves('routines');
  if (workouts + routines == 0) return null;
  final what = listAnd([
    if (workouts > 0) plural(workouts, 'workout'),
    if (routines > 0) plural(routines, 'routine'),
  ]);
  return [
    workouts + routines == 1
        ? tr('{0} on this phone isn\'t in this backup. Replace removes it; Merge keeps it.', [what])
        : tr('{0} on this phone aren\'t in this backup. Replace removes them; Merge keeps them.', [what]),
    if (backsUp) tr('Those already in your account come back at the next sync.'),
  ].join(' ');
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
      padding: const EdgeInsetsDirectional.fromSTEB(
          AppSpacing.cardInset, AppSpacing.sm, AppSpacing.cardInset, 0),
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

/// Restore (or Merge) and Another file, with a failed restore's [error]
/// above them: next to the button that failed, never off-screen at the end
/// of the preview (as the import's error sits by its button).
class _RestoreBar extends StatelessWidget {
  const _RestoreBar(
      {required this.mode,
      required this.onRestore,
      required this.onAnother,
      this.choice = true,
      this.error});
  final RestoreMode mode;

  /// Whether the preview offers Replace | Merge: the button is then named
  /// as the choice, as the confirm's is. Without it, it is "Restore".
  final bool choice;
  final String? error;
  final VoidCallback onRestore;
  final VoidCallback onAnother;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final restore = GlassButton(
      label: choice ? mode.label : tr('Restore'),
      icon: mode == RestoreMode.merge ? Icons.merge_rounded : Icons.settings_backup_restore_rounded,
      color: mode == RestoreMode.merge ? null : p.dangerText,
      expand: true,
      onPressed: onRestore,
    );
    final another = GlassButton(label: tr('Another file'), expand: true, onPressed: onAnother);
    return Padding(
      padding: const EdgeInsetsDirectional.fromSTEB(
          AppSpacing.lg, AppSpacing.sm, AppSpacing.lg, AppSpacing.md),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (error != null) ...[
            InlineError(error!),
            const SizedBox(height: AppSpacing.sm),
          ],
          // Large text: two half-width buttons cut their labels short, so
          // they stack, the one that restores first.
          if (isLargeText(context)) ...[
            restore,
            const SizedBox(height: AppSpacing.sm),
            another,
          ] else
            Row(
              children: [
                Expanded(child: another),
                const SizedBox(width: AppSpacing.md),
                Expanded(child: restore),
              ],
            ),
        ],
      ),
    );
  }
}
