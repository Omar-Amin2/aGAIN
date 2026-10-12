import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../models/exercise.dart';
import '../../state/library_store.dart';
import '../../theme/app_palette.dart';
import '../../theme/app_theme.dart';
import '../buttons.dart';
import '../common.dart';
import '../exercise_details_sheet.dart';
import '../../l10n/l10n.dart';

/// The exercise's sticky note, edited mid-workout (H12): the card's note
/// line and its ⋮ menu open it. It saves as the lifter types, as the
/// exercise page's How to does (LibraryStore), and shows next time too. A one-off
/// note for this workout only is the workout's own ("Add workout note" at
/// the bottom of the list, `showWorkoutNotesSheet`).
Future<void> showExerciseNotes(BuildContext context, Exercise exercise) => showGlassSheet<void>(
  context,
  builder: (_) => _NotesSheet(
    exerciseId: exercise.id,
    // From the card, which outlives this sheet.
    onDetails: () => showExerciseDetails(context, exercise),
  ),
);

class _NotesSheet extends StatefulWidget {
  const _NotesSheet({required this.exerciseId, required this.onDetails});
  final String exerciseId;

  /// Opens the exercise's page on How to (single side, machine photo).
  final VoidCallback onDetails;

  @override
  State<_NotesSheet> createState() => _NotesSheetState();
}

class _NotesSheetState extends State<_NotesSheet> {
  /// Saved this long after the last keystroke, and when the sheet closes.
  static const _autosaveDelay = Duration(milliseconds: 600);

  late final LibraryStore _library = context.read<LibraryStore>();
  late final TextEditingController _text;
  ScaffoldMessengerState? _messenger;
  Timer? _autosave;

  /// The notes as last saved (or loaded), trimmed.
  late String _saved;

  /// The notes when the sheet opened: cleared, they come back with Undo.
  late final String _opened;

  /// Saves in order, each on the exercise as stored when its turn comes,
  /// so a save never undoes a single-side change made meanwhile.
  Future<bool> _writes = Future.value(true);
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    _saved = _library.find(widget.exerciseId)?.notes ?? '';
    _opened = _saved.trim();
    _text = TextEditingController(text: _saved)..addListener(_changed);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _messenger = ScaffoldMessenger.maybeOf(context);
  }

  @override
  void dispose() {
    _autosave?.cancel();
    // Whatever the debounce hadn't saved yet; a failure is told once the
    // sheet is gone.
    final last = _text.text.trim() != _saved ? _save() : null;
    final name = _library.find(widget.exerciseId)?.displayName ?? tr('this exercise');
    final messenger = _messenger;
    if (_text.text.trim().isEmpty) {
      offerClearedNoteUndo(messenger, _library, widget.exerciseId, before: _opened, saved: last ?? _writes);
    }
    last?.then((ok) {
      if (!ok && messenger != null && messenger.mounted) {
        messenger.showSnackBar(SnackBar(content: Text(tr('Couldn\'t save your notes for {0}.', [name]))));
      }
    });
    _text.dispose();
    super.dispose();
  }

  void _changed() {
    _autosave?.cancel();
    _autosave = _text.text.trim() == _saved ? null : Timer(_autosaveDelay, _save);
  }

  Future<bool> _save() {
    _autosave?.cancel();
    _autosave = null;
    final text = _text.text.trim();
    if (text == _saved) return _writes;
    final before = _saved;
    _saved = text;
    final id = widget.exerciseId;
    final done = _writes.then((_) async {
      final e = _library.find(id);
      if (e == null) return true; // deleted meanwhile
      try {
        await _library.setDetails(id, notes: text, isUnilateral: e.isUnilateral, weakerSide: e.weakerSide);
        return true;
      } catch (err) {
        debugPrint('Exercise notes: save failed: $err');
        return false;
      }
    });
    _writes = done;
    done.then((ok) {
      if (!ok && _saved == text) _saved = before;
      if (mounted && _failed == ok) setState(() => _failed = !ok);
    });
    return done;
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final exercise = context.watch<LibraryStore>().find(widget.exerciseId);
    final name = exercise?.displayName ?? tr('Exercise');
    // Scrolls with the keyboard up, or at large text.
    return SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(tr('Notes for {0}', [name]), style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: 4),
          Text(tr('Seat height, grip, cues: they show every time you do it.'), style: context.secondaryText),
          const SizedBox(height: AppSpacing.md),
          TextField(
            controller: _text,
            autofocus: true,
            minLines: 3,
            maxLines: 6,
            textCapitalization: TextCapitalization.sentences,
            decoration: InputDecoration(hintText: tr('Add a note')),
          ),
          if (_failed) ...[
            const SizedBox(height: AppSpacing.sm),
            InlineError(tr('Couldn\'t save your notes. They\'ll save again as you type.')),
          ],
          const SizedBox(height: AppSpacing.sm),
          if (exercise != null)
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: TextButton.icon(
                style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
                onPressed: () {
                  Navigator.pop(context);
                  widget.onDetails();
                },
                icon: Icon(Icons.tune_rounded, size: 18, color: p.accentText),
                label: Text(tr('Single side and machine photo'), style: TextStyle(color: p.accentText)),
              ),
            ),
          const SizedBox(height: AppSpacing.sm),
          PrimaryButton(label: tr('Done'), onPressed: () => Navigator.pop(context)),
        ],
      ),
    );
  }
}
