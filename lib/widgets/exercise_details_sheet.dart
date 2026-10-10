import 'dart:async';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:provider/provider.dart';

import '../config/app_info.dart';
import '../models/exercise.dart';
import '../services/photo_service.dart';
import '../state/active_session_controller.dart';
import '../state/history_store.dart';
import '../state/library_store.dart';
import '../state/live_workout.dart';
import '../theme/app_palette.dart';
import '../theme/app_theme.dart';
import 'buttons.dart';
import 'barbell.dart';
import 'common.dart';
import 'custom_exercise_actions.dart';
import 'exercise_demo.dart';
import 'favorite_button.dart';
import 'glass.dart';
import 'undo_snack.dart';

/// Everything about an exercise: its ★, the demo and how-to, single-side
/// setup with the weaker side to start on, notes and a machine photo
/// (camera or library). Permission problems are explained, never crash.
Future<void> showExerciseDetails(BuildContext context, Exercise exercise) {
  // Opened from a workout or the routine builder, whose screen holds the
  // exercise, or while a minimised workout holds it: no merging or
  // deleting it there (logging.md §13.2).
  final inWorkout = context.read<ActiveSessionController?>() != null ||
      (context.read<LiveWorkout?>()?.holds(exercise.id) ?? false);
  final holder = inWorkout ? ExerciseHolder.workout : ExerciseHolderScope.of(context);
  return showGlassSheet<void>(
    context,
    builder: (_) => _ExerciseDetailsSheet(exerciseId: exercise.id, holder: holder),
  );
}

/// One-tap cues appended to the notes.
const _quickCues = [
  'Start with the weaker side',
  'Stuck? Slow, controlled reps before adding weight',
  'Pause at the bottom',
  '3 seconds down',
];

/// A note emptied in a sheet now closing ([before] had words, the field
/// none): once its save is done, a snackbar says so with Undo (owner
/// feedback, UX round 1: "an undo for removing anything"), which writes
/// [before] back. Nothing when there was no note, or the save failed (the
/// note is still there; the sheet's failure message says so).
void offerClearedNoteUndo(
  ScaffoldMessengerState? messenger,
  LibraryStore library,
  String exerciseId, {
  required String before,
  required Future<bool> saved,
}) {
  if (messenger == null || before.trim().isEmpty) return;
  final name = library.find(exerciseId)?.name ?? 'this exercise';
  saved.then((ok) {
    if (!ok || !messenger.mounted) return;
    // After the frame the sheet closes in: no snackbar while the tree is
    // locked.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!messenger.mounted) return;
      showUndoSnack(messenger, 'Cleared the note for $name', undo: () async {
        final e = library.find(exerciseId);
        if (e == null) return;
        await library.setDetails(exerciseId, notes: before, isUnilateral: e.isUnilateral, weakerSide: e.weakerSide);
      });
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  });
}

class _ExerciseDetailsSheet extends StatefulWidget {
  const _ExerciseDetailsSheet({required this.exerciseId, this.holder});
  final String exerciseId;

  /// The screen it was opened from, when that screen holds the exercise.
  final ExerciseHolder? holder;

  @override
  State<_ExerciseDetailsSheet> createState() => _ExerciseDetailsSheetState();
}

class _ExerciseDetailsSheetState extends State<_ExerciseDetailsSheet> {
  /// Notes save this long after the last keystroke, and when the sheet closes.
  static const _autosaveDelay = Duration(milliseconds: 600);

  bool _busy = false;
  late final LibraryStore _library;
  late final TextEditingController _notes;
  ScaffoldMessengerState? _messenger;
  Timer? _autosave;

  /// The notes as last saved (or as loaded), trimmed.
  late String _savedNotes;

  /// The notes when the sheet opened: cleared, they come back with Undo.
  late final String _opened;

  /// The field's text when the listener last ran, to tell typing from a
  /// cursor move.
  late String _lastText;

  /// Every write, in order. Each reads the stored exercise only when its
  /// turn comes, so a notes save and a single-side change can't undo each
  /// other.
  Future<void> _writes = Future.value();

  /// The notes save still running, if any.
  Future<bool>? _notesInFlight;

  bool _notesFailed = false;
  bool _sideFailed = false;
  String? _photoError;

  /// The machine photo just taken off or replaced, whose Undo shows in the
  /// sheet (its barrier covers the screen's snackbars): its file waits
  /// aside until the Undo goes.
  _PhotoUndo? _photoUndo;

  /// Logged in fewer than 3 workouts: the how-to starts open.
  late final bool _newToIt;

  @override
  void initState() {
    super.initState();
    _library = context.read<LibraryStore>();
    _savedNotes = _library.find(widget.exerciseId)?.notes ?? '';
    _opened = _savedNotes.trim();
    _lastText = _savedNotes;
    _notes = TextEditingController(text: _savedNotes)..addListener(_notesChanged);
    final history = context.read<HistoryStore>();
    _newToIt = history.sessions
            .where((s) => history.setsFor(s.id).any((e) => e.exerciseId == widget.exerciseId))
            .take(3)
            .length <
        3;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _messenger = ScaffoldMessenger.maybeOf(context);
  }

  @override
  void dispose() {
    // Closing the sheet saves whatever the debounce hadn't yet. Once the
    // sheet is gone a snackbar can be seen, so a failure (of that save or of
    // one still running) is reported there.
    final last = _notes.text.trim() != _savedNotes ? _saveNotes() : _notesInFlight;
    if (_notes.text.trim().isEmpty) {
      offerClearedNoteUndo(_messenger, _library, widget.exerciseId,
          before: _opened, saved: last ?? Future.value(true));
    }
    if (last != null) {
      final name = _library.find(widget.exerciseId)?.name ?? 'this exercise';
      final messenger = _messenger;
      last.then((ok) {
        // Not when the whole app went away with the sheet.
        if (!ok && messenger != null && messenger.mounted) {
          messenger.showSnackBar(
              SnackBar(content: Text('Couldn\'t save your notes for $name.')));
        }
      });
    }
    // Closed with a photo's Undo up: the old photo goes for good.
    _commitPhoto();
    _autosave?.cancel();
    _notes.dispose();
    super.dispose();
  }

  void _notesChanged() {
    if (_notes.text == _lastText) return; // only the cursor moved
    _lastText = _notes.text;
    _autosave?.cancel();
    _autosave = null;
    if (_notes.text.trim() != _savedNotes) {
      _autosave = Timer(_autosaveDelay, _saveNotes);
    } else if (_notesFailed && _notesInFlight == null) {
      // Back to what is stored: nothing is left unsaved.
      setState(() => _notesFailed = false);
    }
  }

  /// Queues [write] behind every earlier one and runs it on the exercise as
  /// stored by then. Completes with false if the write failed.
  Future<bool> _write(Future<void> Function(Exercise e) write) {
    final id = widget.exerciseId;
    final done = _writes.then((_) async {
      final e = _library.find(id);
      if (e == null) return true; // deleted meanwhile: nothing left to save
      try {
        await write(e);
        return true;
      } catch (error) {
        debugPrint('Exercise details: save failed: $error');
        return false;
      }
    });
    _writes = done;
    return done;
  }

  Future<void> _saveSide({required bool unilateral, Side? side}) async {
    final ok = await _write((e) => _library.setDetails(
          e.id,
          notes: e.notes,
          isUnilateral: unilateral,
          weakerSide: side,
        ));
    if (mounted && _sideFailed == ok) setState(() => _sideFailed = !ok);
  }

  /// Writes the notes if they changed since the last save. False if that
  /// failed; the next edit, a retry or closing the sheet tries again.
  Future<bool> _saveNotes() async {
    _autosave?.cancel();
    _autosave = null;
    final text = _notes.text.trim();
    if (text == _savedNotes) return true;
    final previous = _savedNotes;
    _savedNotes = text;
    final save = _notesInFlight = _write((e) => _library.setDetails(
          e.id,
          notes: text,
          isUnilateral: e.isUnilateral,
          weakerSide: e.weakerSide,
        ));
    final ok = await save;
    if (identical(_notesInFlight, save)) _notesInFlight = null;
    if (!ok && _savedNotes == text) _savedNotes = previous;
    if (mounted && _notesFailed == ok) setState(() => _notesFailed = !ok);
    return ok;
  }

  void _addCue(String cue) {
    final t = _notes.text.trim();
    _notes.text = t.isEmpty ? cue : '$t\n$cue';
    _notes.selection = TextSelection.collapsed(offset: _notes.text.length);
  }

  Future<void> _pick(ImageSource source) async {
    final photos = context.read<PhotoService>();
    setState(() {
      _busy = true;
      _photoError = null;
    });
    try {
      final path = await photos.pickAndStore(source, widget.exerciseId);
      if (path != null) {
        _commitPhoto();
        final previous = await _library.replacePhoto(widget.exerciseId, path);
        if (previous != null) _offerPhotoUndo(previous, 'Photo replaced');
      }
    } on PhotoException catch (e) {
      if (mounted) await _explain(e.failure);
    } catch (_) {
      if (mounted) _photoError = 'Couldn\'t save the photo. Please try again.';
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Remove photo, with Undo rather than at once for good: the photo goes
  /// and its file waits aside ([LibraryStore.replacePhoto]) until the
  /// Undo in the sheet goes, or the sheet closes.
  Future<void> _removePhoto() async {
    setState(() {
      _busy = true;
      _photoError = null;
    });
    try {
      _commitPhoto();
      final previous = await _library.replacePhoto(widget.exerciseId, null);
      if (previous != null) _offerPhotoUndo(previous, 'Photo removed');
    } catch (_) {
      if (mounted) _photoError = 'Couldn\'t remove the photo. Please try again.';
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _offerPhotoUndo(String previous, String message) {
    if (!mounted) {
      unawaited(_library.forgetPhoto(previous));
      return;
    }
    setState(() => _photoUndo = _PhotoUndo(previous, message));
  }

  /// The photo's Undo is gone without a tap: its old file is deleted.
  void _commitPhoto() {
    final pending = _photoUndo;
    if (pending == null) return;
    _photoUndo = null;
    if (!pending.undone) unawaited(_library.forgetPhoto(pending.previous));
  }

  Future<void> _undoPhoto(_PhotoUndo pending) async {
    pending.undone = true;
    try {
      await _library.restorePhoto(widget.exerciseId, pending.previous);
    } catch (_) {
      if (mounted) setState(() => _photoError = 'Couldn\'t put the photo back. Please try again.');
    }
  }

  Future<void> _explain(PhotoFailure f) {
    final (title, body) = switch (f) {
      PhotoFailure.cameraDenied => (
          'Camera access is off',
          'To photograph a machine, allow camera access for ${AppInfo.name} in '
              'your phone\'s Settings. You can still choose a photo from your library.'
        ),
      PhotoFailure.libraryDenied => (
          'Photo access is off',
          'To attach an existing photo, allow photo library access for '
              '${AppInfo.name} in your phone\'s Settings (Limited access is fine).'
        ),
      PhotoFailure.cameraUnavailable => (
          'No camera available',
          'This device has no usable camera. Choose a photo from your library instead.'
        ),
      PhotoFailure.unknown => (
          'Couldn\'t open photos',
          'Something went wrong opening the picker. Please try again.'
        ),
    };
    return showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: Text(body),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('OK')),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final exercise = context.watch<LibraryStore>().find(widget.exerciseId);
    if (exercise == null) return const SizedBox.shrink();
    final file = context.read<PhotoService>().resolve(exercise.machinePhotoUrl);
    final photos = context.read<PhotoService>();
    final photoUndo = _photoUndo;

    final content = SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Padding(
                  // Level with the buttons' icons.
                  padding: const EdgeInsets.only(top: AppSpacing.sm),
                  child: Text(exercise.name, style: Theme.of(context).textTheme.titleLarge),
                ),
              ),
              FavoriteButton(exercise: exercise),
              if (exercise.isCustom) CustomExerciseMenu(exercise: exercise, holder: widget.holder),
            ],
          ),
          Wrap(
            spacing: 10,
            runSpacing: 2,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              MuscleTag(exercise.muscleGroup),
              Text(exercise.equipmentType, style: context.secondaryText),
              if (exercise.level case final level?)
                Text(level[0].toUpperCase() + level.substring(1), style: context.secondaryText),
            ],
          ),
          if (exercise.isCustom) CustomExerciseNote(exercise: exercise, holder: widget.holder),
          const SizedBox(height: AppSpacing.lg),
          if (exercise.hasDemo) ...[
            ExerciseDemo(exercise: exercise, instructionsExpanded: _newToIt),
            const SizedBox(height: AppSpacing.md),
          ],
          _SideSection(
            exercise: exercise,
            onChanged: (unilateral, side) => _saveSide(unilateral: unilateral, side: side),
          ),
          if (_sideFailed) ...[
            const SizedBox(height: AppSpacing.sm),
            const InlineError('Couldn\'t save the single-side setting. Try again.'),
          ],
          const SizedBox(height: AppSpacing.xl),
          Text('Notes', style: AppType.title(22, color: p.textPrimary)),
          const SizedBox(height: AppSpacing.sm),
          TextField(
            controller: _notes,
            minLines: 2,
            maxLines: 5,
            textCapitalization: TextCapitalization.sentences,
            decoration: InputDecoration(
              hintText: 'Cues, seat settings, what to do when you stall…',
              helperText: 'Saves automatically',
              errorText: _notesFailed ? 'Couldn\'t save your notes.' : null,
              suffixIcon: _notesFailed
                  ? IconButton(
                      tooltip: 'Try saving the notes again',
                      icon: const Icon(Icons.refresh_rounded),
                      onPressed: _saveNotes,
                    )
                  : null,
            ),
          ),
          const SizedBox(height: AppSpacing.sm),
          Wrap(
            spacing: AppSpacing.sm,
            runSpacing: AppSpacing.sm,
            children: [
              for (final cue in _quickCues)
                GlassChip.action(label: '+ $cue', onTap: () => _addCue(cue)),
            ],
          ),
          const SizedBox(height: AppSpacing.xl),
          Text('Machine photo', style: AppType.title(22, color: p.textPrimary)),
          const SizedBox(height: 4),
          Text(
            'Photograph the machine or its seat and pin settings so you can set it up fast next time.',
            style: context.secondaryText,
          ),
          const SizedBox(height: AppSpacing.md),
          AspectRatio(
            aspectRatio: 4 / 3,
            child: Container(
              decoration: BoxDecoration(
                color: p.glassFill,
                borderRadius: BorderRadius.circular(AppRadii.md),
                border: Border.all(color: p.glassBorder),
              ),
              clipBehavior: Clip.antiAlias,
              child: _busy
                  ? const Center(child: CircularProgressIndicator.adaptive())
                  : file != null
                      ? Image.file(file, fit: BoxFit.cover)
                      : Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Icon(Icons.photo_camera_outlined,
                                size: 40, color: p.textTertiary),
                            const SizedBox(height: 8),
                            Text('No photo yet',
                                style: TextStyle(color: p.textTertiary)),
                          ],
                        ),
            ),
          ),
          const SizedBox(height: AppSpacing.lg),
          Row(
            children: [
              if (photos.cameraSupported) ...[
                Expanded(
                  child: GlassButton(
                    label: 'Take photo',
                    icon: Icons.photo_camera_rounded,
                    expand: true,
                    onPressed: _busy ? null : () => _pick(ImageSource.camera),
                  ),
                ),
                const SizedBox(width: AppSpacing.md),
              ],
              Expanded(
                child: GlassButton(
                  label: 'From library',
                  icon: Icons.photo_library_outlined,
                  expand: true,
                  onPressed: _busy ? null : () => _pick(ImageSource.gallery),
                ),
              ),
            ],
          ),
          if (file != null) ...[
            const SizedBox(height: AppSpacing.md),
            GlassButton(
              label: 'Remove photo',
              icon: Icons.delete_outline_rounded,
              color: p.dangerText,
              expand: true,
              onPressed: _busy ? null : _removePhoto,
            ),
          ],
          if (_photoError != null) ...[
            const SizedBox(height: AppSpacing.md),
            InlineError(_photoError!, textAlign: TextAlign.center),
          ],
        ],
      ),
    );
    return UndoBannerSlot(
      banner: photoUndo == null
          ? null
          : UndoBanner(
              key: ObjectKey(photoUndo),
              message: photoUndo.message,
              onUndo: () => _undoPhoto(photoUndo),
              onDone: () {
                if (mounted && identical(_photoUndo, photoUndo)) setState(_commitPhoto);
              },
            ),
      child: content,
    );
  }
}

/// A machine photo taken off or replaced in the sheet, while its Undo
/// shows: [previous] is the old photo's path, its file aside.
class _PhotoUndo {
  _PhotoUndo(this.previous, this.message);
  final String previous;
  final String message;

  /// Undo was tapped: the old photo is back, nothing to delete.
  bool undone = false;
}

/// "Single side" switch plus which side to start with.
class _SideSection extends StatelessWidget {
  const _SideSection({required this.exercise, required this.onChanged});
  final Exercise exercise;
  final void Function(bool unilateral, Side? side) onChanged;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return GlassPanel(
      padding: const EdgeInsets.fromLTRB(
          AppSpacing.cardInset, AppSpacing.sm, AppSpacing.sm, AppSpacing.cardInset),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // The tile's ink paints on the nearest Material, which the panel's
          // fill would hide (a debug-mode error since the Flutter upgrade).
          Material(
            type: MaterialType.transparency,
            child: SwitchListTile.adaptive(
              contentPadding: EdgeInsets.zero,
              activeTrackColor: p.success,
              title: const Text('Single side',
                  style: TextStyle(fontWeight: FontWeight.w600, fontSize: 16)),
              subtitle: Text('One arm or leg at a time',
                  style: TextStyle(color: p.textSecondary, fontSize: 13)),
              value: exercise.isUnilateral,
              onChanged: (v) => onChanged(v, v ? exercise.weakerSide : null),
            ),
          ),
          if (exercise.isUnilateral) ...[
            Text('Start with your weaker side',
                style: TextStyle(color: p.textSecondary, fontSize: 13)),
            const SizedBox(height: AppSpacing.sm),
            Padding(
              padding: const EdgeInsets.only(right: AppSpacing.sm),
              child: GlassSegmented<Side?>(
                values: const [Side.left, Side.right, null],
                selected: exercise.weakerSide,
                labelOf: (s) => s?.label ?? 'Not sure',
                onChanged: (s) => onChanged(true, s),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
