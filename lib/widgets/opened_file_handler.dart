import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../config/app_info.dart';
import '../screens/backup_screen.dart';
import '../screens/import/workout_import_screen.dart';
import '../services/backup/backup_format.dart';
import '../services/document_picker.dart';
import '../services/opened_files.dart';
import '../services/routine_share.dart';
import '../state/live_workout.dart';
import 'routine_share_sheets.dart';
import '../l10n/l10n.dart';

/// Opens what another app hands over ([OpenedFiles], P7): a shared routine
/// in "Add a shared routine", which shows it before anything is added; a
/// backup on Back up and restore, which checks it and shows what it holds
/// before anything changes; a Strong or Hevy export (told by its header) in
/// the import, on its review. Anything else is named and left alone, told
/// by its name and start ([OpenedFiles.peek]) before it is read whole:
/// Android lists the app for every zip, JSON and CSV file.
///
/// It sits in `AppGate`, the first route, for the app's whole run, so it
/// sees the file the app was opened with and every one after.
/// - A routine's sheet opens at once, over whatever shows (a workout too:
///   adding a routine changes nothing there).
/// - A backup or an export waits until the app is back on its first route
///   (Welcome or the tabs, nothing over it), as Settings' own entry does: a
///   restore replaces workouts and an import adds them, so neither runs
///   under a workout's screen or the routine builder. The newest file
///   replaces one still waiting.
class OpenedFileHandler extends StatefulWidget {
  const OpenedFileHandler({super.key, required this.child});

  final Widget child;

  @override
  State<OpenedFileHandler> createState() => _OpenedFileHandlerState();
}

class _OpenedFileHandlerState extends State<OpenedFileHandler> {
  OpenedFiles? _files;
  StreamSubscription<OpenedFile>? _sub;

  /// A backup or an export waiting for the first route to show.
  ({OpenedFileKind kind, PickedDocument doc})? _pending;

  @override
  void initState() {
    super.initState();
    final files = _files = context.read<OpenedFiles?>();
    if (files == null) return;
    _sub = files.opened.listen(_receive);
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      final first = await files.takeInitial();
      if (first != null && mounted) await _receive(first);
    });
  }

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }

  void _say(String text) => ScaffoldMessenger.maybeOf(context)
    ?..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(text)));

  Future<void> _receive(OpenedFile file) async {
    final files = _files;
    if (files == null || !mounted) return;
    switch (file.error) {
      case OpenedFileError.tooLarge:
        _say(tr('{0} is too big to open.', [file.name]));
        return;
      case OpenedFileError.unreadable:
        _say(tr('Couldn\'t open {0}. Save it to Files, then try again.', [file.name]));
        return;
      case null:
    }
    // Told by its start first: Android offers the app for any zip or JSON
    // file, and a large one that isn't ours is never read whole.
    final OpenedFileKind kind;
    final PickedDocument doc;
    try {
      final head = await files.peek(file);
      kind = OpenedFileKind.of(file.name, head.bytes, size: head.size);
      final tooBig = kind == OpenedFileKind.routine && head.size > OpenedFileKind.sniffBytes;
      if (kind == OpenedFileKind.other || tooBig) {
        await files.discard(file);
        if (mounted) {
          _say(tooBig
              ? tr('{0} is too big to open.', [file.name])
              : tr('{0} opens shared days ({1}), backups ({2}) and Strong or Hevy exports (.csv). {3} is none '
                   'of these.', [AppInfo.name, SharedRoutine.extension, BackupFormat.extension, file.name]));
        }
        return;
      }
      doc = await files.read(file);
    } catch (e) {
      debugPrint('Opened file: $e');
      if (mounted) _say(tr('Couldn\'t open {0}. Save it to Files, then try again.', [file.name]));
      return;
    }
    if (!mounted) return;
    if (kind == OpenedFileKind.routine) {
      unawaited(showAddSharedRoutine(context, file: doc));
    } else {
      _pending = (kind: kind, doc: doc);
      _openPending(announce: true);
    }
  }

  /// Opens the waiting file if nothing covers the first route; else it
  /// waits, and with [announce] the lifter is told when it will open.
  void _openPending({bool announce = false}) {
    final pending = _pending;
    if (pending == null || !mounted) return;
    final backup = pending.kind == OpenedFileKind.backup;
    if (!(ModalRoute.isCurrentOf(context) ?? true)) {
      if (announce) {
        final inWorkout = context.read<LiveWorkout?>()?.onScreen ?? false;
        _say(switch ((backup, inWorkout)) {
          (true, true) => tr('The backup opens once you finish or minimise this workout.'),
          (true, false) => tr('The backup opens when you go back.'),
          (false, true) => tr('The import opens once you finish or minimise this workout.'),
          (false, false) => tr('The import opens when you go back.'),
        });
      }
      return;
    }
    _pending = null;
    unawaited(backup
        ? openBackupScreen(context, file: pending.doc, restoreFirst: true)
        : openWorkoutImport(context, file: pending.doc));
  }

  @override
  Widget build(BuildContext context) {
    // Rebuilt when a route over this one comes or goes: the moment a
    // waiting file can open.
    final current = ModalRoute.isCurrentOf(context) ?? true;
    if (current && _pending != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _openPending());
    }
    return widget.child;
  }
}
