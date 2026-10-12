import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../services/routine_sections.dart' show FolderNames;
import '../theme/app_theme.dart';
import 'buttons.dart';
import 'common.dart';
import '../l10n/l10n.dart';

/// Rename for a routine or a program (its ⋯ › Rename): a glass sheet with
/// one name field, focused with the old name selected so typing replaces
/// it, and Save. [problem] says why a name can't be used (Save waits until
/// it can); [save] stores the cleaned name (trimmed, one space between
/// words), and a failure is shown in the sheet with [failed]. Completes
/// with the new name, or null when closed or nothing changed.
Future<String?> showRenameSheet(
  BuildContext context, {
  required String title,
  required String label,
  required String initial,
  required String? Function(String raw) problem,
  required Future<void> Function(String name) save,
  String failed = "Couldn't rename it. Try again.",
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
    required this.failed,
    required this.maxLength,
  });

  final String title;
  final String label;
  final String initial;
  final String? Function(String raw) problem;
  final Future<void> Function(String name) save;
  final String failed;
  final int? maxLength;

  @override
  State<_RenameSheet> createState() => _RenameSheetState();
}

class _RenameSheetState extends State<_RenameSheet> {
  late final _name = TextEditingController(text: widget.initial)
    ..selection = TextSelection(baseOffset: 0, extentOffset: widget.initial.length);
  bool _busy = false;
  String? _failed;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_busy || widget.problem(_name.text) != null) return;
    final nav = Navigator.of(context);
    final name = FolderNames.clean(_name.text);
    if (name == widget.initial) {
      nav.pop();
      return;
    }
    setState(() {
      _busy = true;
      _failed = null;
    });
    try {
      await widget.save(name);
      nav.pop(name);
    } catch (e) {
      debugPrint('Rename: $e');
      if (mounted) {
        setState(() {
          _busy = false;
          _failed = widget.failed;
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
