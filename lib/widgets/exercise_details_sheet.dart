import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:provider/provider.dart';

import '../models/exercise.dart';
import '../services/photo_service.dart';
import '../state/library_store.dart';
import '../theme/app_palette.dart';
import '../theme/app_theme.dart';
import 'buttons.dart';
import 'common.dart';
import 'exercise_demo.dart';
import 'glass.dart';

/// Everything the lifter keeps about an exercise: machine photo (camera or
/// library), single-side setup with the weaker side to start on, and notes.
/// Permission problems are explained, never crash.
Future<void> showExerciseDetails(BuildContext context, Exercise exercise) {
  return showGlassSheet<void>(
    context,
    builder: (_) => _ExerciseDetailsSheet(exerciseId: exercise.id),
  );
}

/// One-tap cues appended to the notes.
const _quickCues = [
  'Start with the weaker side',
  'Stuck? Slow, controlled reps before adding weight',
  'Pause at the bottom',
  '3 seconds down',
];

class _ExerciseDetailsSheet extends StatefulWidget {
  const _ExerciseDetailsSheet({required this.exerciseId});
  final String exerciseId;

  @override
  State<_ExerciseDetailsSheet> createState() => _ExerciseDetailsSheetState();
}

class _ExerciseDetailsSheetState extends State<_ExerciseDetailsSheet> {
  bool _busy = false;
  late final TextEditingController _notes;
  bool _notesDirty = false;

  @override
  void initState() {
    super.initState();
    final e = context.read<LibraryStore>().find(widget.exerciseId);
    _notes = TextEditingController(text: e?.notes ?? '')
      ..addListener(() {
        final dirty = _notes.text.trim() != (e?.notes ?? '');
        if (dirty != _notesDirty) setState(() => _notesDirty = dirty);
      });
  }

  @override
  void dispose() {
    _notes.dispose();
    super.dispose();
  }

  Exercise? get _exercise => context.read<LibraryStore>().find(widget.exerciseId);

  Future<void> _saveSide({required bool unilateral, Side? side}) {
    final e = _exercise!;
    return context.read<LibraryStore>().setDetails(
          e.id,
          notes: e.notes,
          isUnilateral: unilateral,
          weakerSide: side,
        );
  }

  Future<void> _saveNotes() async {
    final e = _exercise!;
    FocusScope.of(context).unfocus();
    await context.read<LibraryStore>().setDetails(
          e.id,
          notes: _notes.text,
          isUnilateral: e.isUnilateral,
          weakerSide: e.weakerSide,
        );
    if (mounted) setState(() => _notesDirty = false);
  }

  void _addCue(String cue) {
    final t = _notes.text.trim();
    _notes.text = t.isEmpty ? cue : '$t\n$cue';
    _notes.selection = TextSelection.collapsed(offset: _notes.text.length);
  }

  Future<void> _pick(ImageSource source) async {
    final photos = context.read<PhotoService>();
    final library = context.read<LibraryStore>();
    setState(() => _busy = true);
    try {
      final path = await photos.pickAndStore(source, widget.exerciseId);
      if (path != null) await library.setPhoto(widget.exerciseId, path);
    } on PhotoException catch (e) {
      if (mounted) await _explain(e.failure);
    } catch (_) {
      if (mounted) showSnack(context, 'Couldn\'t save the photo. Please try again.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _explain(PhotoFailure f) {
    final (title, body) = switch (f) {
      PhotoFailure.cameraDenied => (
          'Camera access is off',
          'To photograph a machine, allow camera access for Workout Tracker in '
              'your phone\'s Settings. You can still choose a photo from your library.'
        ),
      PhotoFailure.libraryDenied => (
          'Photo access is off',
          'To attach an existing photo, allow photo library access for Workout '
              'Tracker in your phone\'s Settings (Limited access is fine).'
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

    return SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(exercise.name, style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: AppSpacing.lg),
          if (exercise.hasDemo) ...[
            ExerciseDemo(exercise: exercise),
            const SizedBox(height: AppSpacing.md),
          ],
          _SideSection(
            exercise: exercise,
            onChanged: (unilateral, side) => _saveSide(unilateral: unilateral, side: side),
          ),
          const SizedBox(height: AppSpacing.xl),
          Text('Notes', style: AppType.title(22, color: p.textPrimary)),
          const SizedBox(height: AppSpacing.sm),
          TextField(
            controller: _notes,
            minLines: 2,
            maxLines: 5,
            textCapitalization: TextCapitalization.sentences,
            decoration: const InputDecoration(
              hintText: 'Cues, seat settings, what to do when you stall…',
            ),
          ),
          const SizedBox(height: AppSpacing.sm),
          Wrap(
            spacing: AppSpacing.sm,
            runSpacing: AppSpacing.sm,
            children: [
              for (final cue in _quickCues)
                GlassChip(label: '+ $cue', selected: false, onTap: () => _addCue(cue)),
            ],
          ),
          if (_notesDirty) ...[
            const SizedBox(height: AppSpacing.md),
            PrimaryButton(label: 'Save notes', height: 46, onPressed: _saveNotes),
          ],
          const SizedBox(height: AppSpacing.xl),
          Text('Machine photo', style: AppType.title(22, color: p.textPrimary)),
          const SizedBox(height: 4),
          Text(
            'Photograph the machine or its seat and pin settings so you can set it up fast next time.',
            style: Theme.of(context).textTheme.bodyMedium,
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
              color: p.danger,
              expand: true,
              onPressed: _busy
                  ? null
                  : () => context
                      .read<LibraryStore>()
                      .setPhoto(widget.exerciseId, null),
            ),
          ],
        ],
      ),
    );
  }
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
          SwitchListTile.adaptive(
            contentPadding: EdgeInsets.zero,
            activeTrackColor: p.success,
            title: const Text('Single side',
                style: TextStyle(fontWeight: FontWeight.w600, fontSize: 16)),
            subtitle: Text('One arm or leg at a time',
                style: TextStyle(color: p.textSecondary, fontSize: 13)),
            value: exercise.isUnilateral,
            onChanged: (v) => onChanged(v, v ? exercise.weakerSide : null),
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
