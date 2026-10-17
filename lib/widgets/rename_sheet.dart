import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../services/routine_sections.dart' show FolderNames;
import '../theme/app_theme.dart';
import 'buttons.dart';
import 'common.dart';
import 'undo_snack.dart';
import '../l10n/l10n.dart';

/// Rename for a routine or a program (its ⋯ › Rename): a glass sheet with
/// one name field, focused with the old name selected so typing replaces
/// it, and Save. [problem] says why a name can't be used (Save waits until
/// it can); [save] stores the cleaned name (trimmed, one space between
/// words), and a failure is shown in the sheet with [failed]. Completes
/// with the new name, or null when closed or nothing changed.
///
/// A rename closed with the X, a drag or a tap outside keeps a usable new
/// name, saved as the sheet goes with Undo on a snackbar, as the workout's
/// keypad and notes keep theirs (one rule for closing a sheet). A sheet that
/// names something new ([initial] empty, "Add a gym") adds nothing then.
Future<String?> showRenameSheet(
  BuildContext context, {
  required String title,
  required String label,
  required String initial,
  required String? Function(String raw) problem,
  required Future<void> Function(String name) save,
  String? failed,
  int? maxLength,
}) => showGlassSheet<String>(
  context,
  builder: (_) => _RenameSheet(
    title: title,
    label: label,
    initial: initial,
    problem: problem,
    save: save,
    failed: failed,
    maxLength: maxLength,
  ),
);

class _RenameSheet extends StatefulWidget {
  const _RenameSheet({
    required this.title,
    required this.label,
    required this.initial,
    required this.problem,
    required this.save,
    this.failed,
    required this.maxLength,
  });

  final String title;
  final String label;
  final String initial;
  final String? Function(String raw) problem;
  final Future<void> Function(String name) save;
  final String? failed;
  final int? maxLength;

  @override
  State<_RenameSheet> createState() => _RenameSheetState();
}

class _RenameSheetState extends State<_RenameSheet> {
  late final _name = TextEditingController(text: widget.initial)
    ..selection = TextSelection(baseOffset: 0, extentOffset: widget.initial.length);
  bool _busy = false;
  String? _failed;

  /// Save closed the sheet: nothing is left to keep.
  bool _closed = false;
  ScaffoldMessengerState? _messenger;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _messenger = ScaffoldMessenger.maybeOf(context);
  }

  @override
  void dispose() {
    if (!_closed && widget.initial.isNotEmpty) _keep();
    _name.dispose();
    super.dispose();
  }

  /// A changed name saved as the sheet closes, with Undo; or why it can't be.
  void _keep() {
    final messenger = _messenger;
    final name = FolderNames.clean(_name.text);
    if (messenger == null || name == widget.initial || name.isEmpty) return;
    final problem = widget.problem(_name.text);
    if (problem != null) {
      final message = tr('Not renamed: {0}', [problem]);
      // After this frame: the tree is locked while the sheet goes.
      Future.microtask(() {
        if (!messenger.mounted) return;
        messenger
          ..hideCurrentSnackBar()
          ..showSnackBar(SnackBar(content: Text(message)));
      });
      return;
    }
    final initial = widget.initial;
    final save = widget.save;
    final failed = widget.failed ?? tr('Couldn\'t rename it. Try again.');
    // After this frame: the tree is locked while the sheet goes.
    Future.microtask(() => save(name)).then((_) {
      if (!messenger.mounted) return;
      showUndoSnack(messenger, tr('Renamed "{0}" to "{1}".', [initial, name]), undo: () => save(initial));
    }, onError: (Object e) {
      debugPrint('Rename on close: $e');
      if (!messenger.mounted) return;
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(failed)));
    });
  }

  Future<void> _save() async {
    if (_busy || widget.problem(_name.text) != null) return;
    final nav = Navigator.of(context);
    final name = FolderNames.clean(_name.text);
    if (name == widget.initial) {
      _closed = true;
      nav.pop();
      return;
    }
    setState(() {
      _busy = true;
      _failed = null;
    });
    try {
      await widget.save(name);
      _closed = true;
      nav.pop(name);
    } catch (e) {
      debugPrint('Rename: $e');
      if (mounted) {
        setState(() {
          _busy = false;
          _failed = widget.failed ?? tr('Couldn\'t rename it. Try again.');
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: _name,
    builder: (context, _, _) {
      final problem = widget.problem(_name.text);
      return SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(widget.title, style: Theme.of(context).textTheme.titleLarge),
            const SizedBox(height: AppSpacing.md),
            TextField(
              controller: _name,
              autofocus: true,
              textCapitalization: TextCapitalization.sentences,
              textInputAction: TextInputAction.done,
              inputFormatters: [
                if (widget.maxLength case final max?) LengthLimitingTextInputFormatter(max),
              ],
              decoration: InputDecoration(
                labelText: widget.label,
                errorText: problem,
                errorMaxLines: 3,
              ),
              onSubmitted: (_) => _save(),
            ),
            if (_failed != null) ...[const SizedBox(height: AppSpacing.sm), InlineError(_failed!)],
            const SizedBox(height: AppSpacing.lg),
            PrimaryButton(
              label: tr('Save'),
              loading: _busy,
              onPressed: problem == null && !_busy ? _save : null,
            ),
          ],
        ),
      );
    },
  );
}
