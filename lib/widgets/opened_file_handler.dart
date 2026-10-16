import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../config/app_info.dart';
import '../screens/backup_screen.dart';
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
/// before anything changes. Anything else is named and left alone, told by
/// its name and start ([OpenedFiles.peek]) before it is read whole: Android
/// lists the app for every zip and JSON file.
///
/// It sits in `AppGate`, the first route, for the app's whole run, so it
/// sees the file the app was opened with and every one after.
/// - A routine's sheet opens at once, over whatever shows (a workout too:
///   adding a routine changes nothing there).
/// - A backup waits until the app is back on its first route (Welcome or
///   the tabs, nothing over it), as Settings' own entry does: a restore
///   replaces workouts, so it must never run under a workout's screen or
///   the routine builder. A second backup replaces one still waiting.
class OpenedFileHandler extends StatefulWidget {
  const OpenedFileHandler({super.key, required this.child});

  final Widget child;

  @override
  State<OpenedFileHandler> createState() => _OpenedFileHandlerState();
}

class _OpenedFileHandlerState extends State<OpenedFileHandler> {
  OpenedFiles? _files;
  StreamSubscription<OpenedFile>? _sub;

  /// A backup waiting for the first route to show.
  PickedDocument? _backup;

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
              : tr('{0} opens shared routines ({1}) and backups ({2}). {3} is neither.', [AppInfo.name, SharedRoutine.extension, BackupFormat.extension, file.name]));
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
      _backup = doc;
      _openBackup(announce: true);
    }
  }

  /// Opens the waiting backup if nothing covers the first route; else it
  /// waits, and with [announce] the lifter is told when it will open.
  void _openBackup({bool announce = false}) {
    final doc = _backup;
    if (doc == null || !mounted) return;
    if (!(ModalRoute.isCurrentOf(context) ?? true)) {
      if (announce) {
        final inWorkout = context.read<LiveWorkout?>()?.onScreen ?? false;
        _say(inWorkout
            ? tr('The backup opens once you finish or minimise this workout.')
            : tr('The backup opens when you go back.'));
      }
      return;
    }
    _backup = null;
    unawaited(openBackupScreen(context, file: doc, restoreFirst: true));
  }

  @override
  Widget build(BuildContext context) {
    // Rebuilt when a route over this one comes or goes: the moment a
    // waiting backup can open.
    final current = ModalRoute.isCurrentOf(context) ?? true;
    if (current && _backup != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _openBackup());
    }
    return widget.child;
  }
}
