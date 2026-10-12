import 'dart:async';

import 'package:flutter/material.dart';

import '../state/history_store.dart';
import '../theme/app_palette.dart';
import '../theme/app_theme.dart';
import 'buttons.dart';
import 'common.dart';
import 'undo_snack.dart';
import '../l10n/l10n.dart';

/// Saves a workout's notes (null clears them): null when saved, else what
/// to tell the lifter.
typedef SaveWorkoutNotes = Future<String?> Function(String? notes);

/// The workout's own notes (hevy-reference H12, H13; `workout_sessions.notes`
/// since v5): one-off, for this workout only, where an exercise's sticky
/// note shows every time. Written during the workout ("Add workout note" at
/// the bottom of the list), on the summary, and in History's workout.
///
/// A glass sheet with one field, its text kept however the sheet closes:
/// Done saves and closes (a failed save says so in the sheet, which stays),
/// and the X, a drag or a tap on the dimmed screen save what was typed too
/// (a failure is told in a snackbar). Notes cleared come back with Undo:
/// [onCleared] shows it (a sheet underneath shows its own banner), else a
/// snackbar on the screen's messenger ([showUndoSnack]).
Future<void> showWorkoutNotesSheet(
  BuildContext context, {
  required String? initial,
  required SaveWorkoutNotes save,
  void Function(String previous)? onCleared,
}) =>
    showGlassSheet<void>(
      context,
      builder: (_) => _WorkoutNotesSheet(initial: initial, save: save, onCleared: onCleared),
    );

/// Saves the notes of finished workout [sessionId] through [history] (the
/// summary, History's workout): [SaveWorkoutNotes]'s answer.
Future<String?> saveHistoryNotes(HistoryStore history, String sessionId, String? notes) async {
  try {
    await history.updateNotes(sessionId, notes);
    return null;
  } catch (e) {
    debugPrint('Couldn\'t save the notes of $sessionId: $e');
    return tr('Couldn\'t save the note. Please try again.');
  }
}

/// What a [WorkoutNotesTile] says when there are no notes yet.
const kAddWorkoutNote = 'Add workout note';

/// A workout's notes, or "Add workout note" while it has none: the bottom
/// of the workout's list (H12), the summary (H13) and History's workout.
/// The notes show under "Notes" with Edit beside them; without [onEdit]
/// they are read-only and nothing shows while there are none. [maxLines]
/// cuts long notes short (the workout's list); without it they show whole
/// and can be selected (History's workout, where imports keep the other
/// app's notes).
class WorkoutNotesTile extends StatelessWidget {
  const WorkoutNotesTile({super.key, required this.notes, this.onEdit, this.maxLines});

  final String? notes;
  final VoidCallback? onEdit;
  final int? maxLines;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final text = notes?.trim();
    if (text == null || text.isEmpty) {
      if (onEdit == null) return const SizedBox.shrink();
      return GlassButton(
        label: tr(kAddWorkoutNote),
        icon: Icons.edit_note_rounded,
        expand: true,
        onPressed: onEdit,
      );
    }
    final style = TextStyle(color: p.textPrimary, fontSize: 14);
    return Container(
      padding: const EdgeInsetsDirectional.fromSTEB(AppSpacing.md, AppSpacing.xs, AppSpacing.xs, AppSpacing.md),
      decoration: BoxDecoration(
        color: p.glassFill,
        borderRadius: BorderRadius.circular(AppRadii.sm),
        border: Border.all(color: p.glassBorder),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.notes_rounded, size: 16, color: p.textSecondary),
              const SizedBox(width: 6),
              Expanded(
                child: Semantics(
                  header: true,
                  child: Text(tr('Notes'),
                      style: TextStyle(color: p.textSecondary, fontSize: 13, fontWeight: FontWeight.w600)),
                ),
              ),
              if (onEdit != null)
                TextButton(
                  style: TextButton.styleFrom(minimumSize: const Size(48, 48), foregroundColor: p.accentText),
                  onPressed: onEdit,
                  child: Text(tr('Edit'),
                      semanticsLabel: tr('Edit workout note'), style: TextStyle(fontWeight: FontWeight.w700)),
                )
              else
                const SizedBox(height: 40),
            ],
          ),
          if (maxLines == null)
            SelectableText(text, style: style)
          else
            Text(text, maxLines: maxLines, overflow: TextOverflow.ellipsis, style: style),
        ],
      ),
    );
  }
}

class _WorkoutNotesSheet extends StatefulWidget {
  const _WorkoutNotesSheet({required this.initial, required this.save, required this.onCleared});

  final String? initial;
  final SaveWorkoutNotes save;
  final void Function(String previous)? onCleared;

  @override
  State<_WorkoutNotesSheet> createState() => _WorkoutNotesSheetState();
}

class _WorkoutNotesSheetState extends State<_WorkoutNotesSheet> {
  late final TextEditingController _text = TextEditingController(text: widget.initial ?? '');

  /// The notes when the sheet opened, trimmed: cleared, they come back
  /// with Undo.
  late final String _opened = (widget.initial ?? '').trim();
  ScaffoldMessengerState? _messenger;

  /// Done has saved them: closing has nothing left to save.
  bool _saved = false;
  bool _saving = false;
  String? _error;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _messenger = ScaffoldMessenger.maybeOf(context);
  }

  @override
  void dispose() {
    final text = _text.text.trim();
    _text.dispose();
    // Closed by the X, a drag or the dimmed screen: what was typed stays.
    if (!_saved && text != _opened) {
      final messenger = _messenger;
      final (save, onCleared, before) = (widget.save, widget.onCleared, _opened);
      unawaited(save(text.isEmpty ? null : text).then((error) {
        if (error != null) {
          if (messenger != null && messenger.mounted) messenger.showSnackBar(SnackBar(content: Text(error)));
        } else if (text.isEmpty) {
          _offerUndo(before, save: save, onCleared: onCleared, messenger: messenger);
        }
      }));
    }
    super.dispose();
  }

  /// Notes [before] cleared and saved: Undo writes them back, through
  /// [onCleared] (a sheet's own banner) or a snackbar on [messenger].
  static void _offerUndo(
    String before, {
    required SaveWorkoutNotes save,
    required void Function(String previous)? onCleared,
    required ScaffoldMessengerState? messenger,
  }) {
    if (before.isEmpty) return;
    if (onCleared != null) {
      onCleared(before);
      return;
    }
    if (messenger == null || !messenger.mounted) return;
    showUndoSnack(messenger, tr('Workout note cleared.'), undo: () async {
      final error = await save(before);
      if (error != null) throw StateError(error);
    });
  }

  Future<void> _done() async {
    if (_saving) return;
    final nav = Navigator.of(context);
    final text = _text.text.trim();
    if (text == _opened) {
      _saved = true;
      nav.pop();
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    final error = await widget.save(text.isEmpty ? null : text);
    if (!mounted) return;
    if (error != null) {
      setState(() {
        _saving = false;
        _error = error;
      });
      return;
    }
    _saved = true;
    nav.pop();
    if (text.isEmpty) _offerUndo(_opened, save: widget.save, onCleared: widget.onCleared, messenger: _messenger);
  }

  @override
  Widget build(BuildContext context) {
    // Scrolls with the keyboard up, or at large text.
    return SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(tr('Workout note'), style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: 4),
          Text(tr('Only for this workout. A note for an exercise goes on its card, and shows every time.'),
              style: context.secondaryText),
          const SizedBox(height: AppSpacing.md),
          TextField(
            controller: _text,
            autofocus: true,
            minLines: 3,
            maxLines: 8,
            textCapitalization: TextCapitalization.sentences,
            decoration: InputDecoration(hintText: tr('How it went, what to change next time')),
          ),
          if (_error case final error?) ...[
            const SizedBox(height: AppSpacing.sm),
            InlineError(error),
          ],
          const SizedBox(height: AppSpacing.lg),
          PrimaryButton(label: tr('Done'), onPressed: _saving ? null : _done),
        ],
      ),
    );
  }
}
