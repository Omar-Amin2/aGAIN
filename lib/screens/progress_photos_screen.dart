import 'package:clock/clock.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../config/app_info.dart';
import '../models/progress_photo.dart';
import '../services/photo_service.dart';
import '../state/progress_photo_store.dart';
import '../theme/app_palette.dart';
import '../theme/app_theme.dart';
import '../theme/layout.dart';
import '../utils/units.dart';
import '../widgets/adaptive.dart';
import '../widgets/buttons.dart';
import '../widgets/common.dart';
import '../widgets/glass.dart';
import '../widgets/undo_snack.dart';

/// Progress photos (the named route `/progress-photos`, from the drawer): a
/// grid of the lifter's photos, newest first, that follows the Hive box.
/// Photos come from the front camera or, up to ten at once, from the
/// library with one date for the batch. They are copied into the app and
/// never added to the phone's gallery.
class ProgressPhotosScreen extends StatelessWidget {
  const ProgressPhotosScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final store = context.read<ProgressPhotoStore>();
    final ios = AppPlatform.isIOS;
    // Adding is offered only when a photo would still be listed tomorrow.
    final canAdd = store.canSave;
    return GlassScaffold(
      appBar: AppBar(
        title: const Text('Progress photos'),
        // iOS puts the add action in the bar; Android has the button below.
        actions: [
          if (ios && canAdd)
            IconButton(
              icon: Icon(AppIcons.add),
              tooltip: 'Add photos',
              onPressed: () => addProgressPhotos(context),
            ),
          const SizedBox(width: AppSpacing.xs),
        ],
      ),
      floatingActionButton: ios || !canAdd
          ? null
          : Builder(
              builder: (context) => FloatingActionButton.extended(
                onPressed: () => addProgressPhotos(context),
                icon: Icon(AppIcons.addPhoto),
                label: const Text('Add photos'),
              ),
            ),
      body: ValueListenableBuilder(
        valueListenable: store.listenable(),
        builder: (context, _, _) {
          final photos = store.photos;
          if (!canAdd) {
            // The box couldn't be opened: what's on file can't be listed
            // either, so say so rather than show an empty page.
            return ListView(
              padding: const EdgeInsets.all(AppSpacing.lg),
              children: const [
                EmptyState(
                  icon: Icons.sd_card_alert_outlined,
                  title: 'Photos can\'t be opened right now',
                  message: 'The app couldn\'t read its list of progress photos, so adding '
                      'is off until it can: a photo added now would be lost. Your photos '
                      'are still on the phone. Close the app fully and open it again.',
                ),
              ],
            );
          }
          if (photos.isEmpty) {
            return ListView(
              padding: const EdgeInsets.all(AppSpacing.lg),
              children: [
                // Android's floating button is the one way to add; iOS's bar
                // icon is small, so the empty page offers the action too.
                EmptyState(
                  icon: AppIcons.camera,
                  title: 'No progress photos yet',
                  message: 'Take one every few weeks, in the same spot and light: '
                      'changes the mirror hides show up side by side. They stay in '
                      'the app, not in your photo gallery.',
                  actionLabel: ios ? 'Add photos' : null,
                  onAction: ios ? () => addProgressPhotos(context) : null,
                ),
              ],
            );
          }
          return _PhotoGrid(photos: photos, store: store);
        },
      ),
    );
  }
}

class _PhotoGrid extends StatelessWidget {
  const _PhotoGrid({required this.photos, required this.store});

  final List<ProgressPhoto> photos;
  final ProgressPhotoStore store;

  @override
  Widget build(BuildContext context) {
    final columns = switch (context.windowSize) {
      WindowSize.compact => 3,
      WindowSize.medium => 4,
      WindowSize.expanded => 5,
    };
    const spacing = AppSpacing.sm;
    return LayoutBuilder(builder: (context, constraints) {
      final tile = (constraints.maxWidth - 2 * AppSpacing.lg - (columns - 1) * spacing) / columns;
      // Decoded at the tile's size, not the camera's.
      final cacheWidth = (tile * MediaQuery.devicePixelRatioOf(context)).ceil();
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(
                AppSpacing.cardInset + AppSpacing.xs, AppSpacing.md, AppSpacing.lg, AppSpacing.sm),
            child: Text(
              '${plural(photos.length, 'photo')} · kept in the app, not in your gallery',
              style: context.secondaryText,
            ),
          ),
          Expanded(
            child: GridView.builder(
              // Clear of the add button at the end.
              padding: const EdgeInsets.fromLTRB(AppSpacing.lg, 0, AppSpacing.lg, 96),
              gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: columns,
                mainAxisSpacing: spacing,
                crossAxisSpacing: spacing,
                childAspectRatio: 3 / 4,
              ),
              itemCount: photos.length,
              itemBuilder: (context, i) => _PhotoTile(
                photo: photos[i],
                store: store,
                cacheWidth: cacheWidth,
              ),
            ),
          ),
        ],
      );
    });
  }
}

/// "Oct 3, 2026".
String _date(DateTime d) => DateFormat.yMMMd().format(d);

class _PhotoTile extends StatelessWidget {
  const _PhotoTile({required this.photo, required this.store, required this.cacheWidth});

  final ProgressPhoto photo;
  final ProgressPhotoStore store;
  final int cacheWidth;

  @override
  Widget build(BuildContext context) {
    final file = store.fileOf(photo);
    final note = photo.note;
    return Semantics(
      button: true,
      image: true,
      label: 'Progress photo, ${_date(photo.takenAt)}${note == null ? '' : ', $note'}'
          '${file == null ? ', file missing' : ''}',
      // The label replaces the InkWell's node, so the tap is given here too:
      // without it a screen reader hears a button it can't activate.
      onTap: () => _openPhoto(context, photo.id),
      excludeSemantics: true,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(AppRadii.md),
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (file == null)
              const _MissingFile()
            else
              Image.file(
                file,
                cacheWidth: cacheWidth,
                fit: BoxFit.cover,
                errorBuilder: (_, _, _) => const _MissingFile(),
              ),
            // The date on every photo, over a shade that keeps it legible.
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              child: DecoratedBox(
                decoration: const BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [Color(0x00000000), Color(0xB3000000)],
                  ),
                ),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(8, 18, 8, 6),
                  child: Text(
                    _date(photo.takenAt),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                        color: Colors.white, fontSize: 12, fontWeight: FontWeight.w600),
                  ),
                ),
              ),
            ),
            Positioned.fill(
              child: Material(
                type: MaterialType.transparency,
                child: InkWell(onTap: () => _openPhoto(context, photo.id)),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _MissingFile extends StatelessWidget {
  const _MissingFile();

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return ColoredBox(
      color: p.glassFillStrong,
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(Icons.broken_image_outlined, color: p.textSecondary),
          const SizedBox(height: AppSpacing.xs),
          Text('File missing', style: TextStyle(color: p.textSecondary, fontSize: 12)),
        ],
      ),
    );
  }
}

/// Where a new photo comes from.
enum _Source { camera, library }

/// "Add photos": asks camera or library, then adds what the lifter picks.
/// The camera's shot is dated now; a pick from the library gets one date
/// for the whole batch, asked with [showDatePicker].
Future<void> addProgressPhotos(BuildContext context) async {
  final photos = context.read<PhotoService>();
  final store = context.read<ProgressPhotoStore>();
  final source = photos.cameraSupported
      ? await showAdaptiveChooser<_Source>(
          context,
          title: 'Add progress photos',
          options: [
            ChooserOption(value: _Source.camera, label: 'Take a photo', icon: AppIcons.camera),
            ChooserOption(
                value: _Source.library, label: 'Choose from library', icon: AppIcons.gallery),
          ],
        )
      : _Source.library;
  if (source == null || !context.mounted) return;
  try {
    final added = source == _Source.camera
        ? await _fromCamera(photos, store)
        : await _fromLibrary(context, photos, store);
    if (added.count > 0 && context.mounted) {
      final what = added.count == 1 ? 'Photo added' : 'Added ${plural(added.count, 'photo')}';
      showSnack(context, added.capped ? '$what, the most at once' : what);
    }
  } on PhotoException catch (e) {
    if (context.mounted) await _explain(context, e.failure);
  } catch (e) {
    debugPrint('Progress photos: adding failed: $e');
    if (context.mounted) showSnack(context, 'Couldn\'t add the photo. Try again.');
  }
}

/// How many photos were added, and whether a pick over the batch limit was
/// cut down to it.
typedef _Added = ({int count, bool capped});

Future<_Added> _fromCamera(PhotoService photos, ProgressPhotoStore store) async {
  final shot = await photos.takeProgressPhoto();
  if (shot == null) return (count: 0, capped: false);
  return (count: (await store.add([shot.path], takenAt: clock.now())).length, capped: false);
}

Future<_Added> _fromLibrary(
    BuildContext context, PhotoService photos, ProgressPhotoStore store) async {
  const limit = ProgressPhotoStore.batchLimit;
  final chosen = await photos.chooseProgressPhotos(limit: limit);
  if (chosen.isEmpty || !context.mounted) return (count: 0, capped: false);
  // Android before 13 has no photo picker, and its fallback can't enforce
  // the limit.
  final picked = chosen.take(limit).toList();
  final now = clock.now();
  final today = DateUtils.dateOnly(now);
  final day = await showDatePicker(
    context: context,
    initialDate: today,
    firstDate: DateTime(2000),
    lastDate: today,
    currentDate: now,
    helpText: picked.length == 1 ? 'When was it taken?' : 'When were these taken?',
    confirmText: 'Add',
  );
  if (day == null) return (count: 0, capped: false);
  // A past day is stored at midday, clear of either midnight.
  final takenAt = DateUtils.isSameDay(day, now) ? now : DateTime(day.year, day.month, day.day, 12);
  final added = await store.add([for (final f in picked) f.path], takenAt: takenAt);
  return (count: added.length, capped: chosen.length > limit);
}

Future<void> _explain(BuildContext context, PhotoFailure failure) {
  final (title, body) = switch (failure) {
    PhotoFailure.cameraDenied => (
        'Camera access is off',
        'To take a progress photo, allow camera access for ${AppInfo.name} in your '
            'phone\'s Settings. You can still choose photos from your library.'
      ),
    PhotoFailure.libraryDenied => (
        'Photo access is off',
        'To add photos from your library, allow photo access for ${AppInfo.name} in '
            'your phone\'s Settings (Limited access is fine).'
      ),
    PhotoFailure.cameraUnavailable => (
        'No camera available',
        'This device has no usable camera. Choose photos from your library instead.'
      ),
    PhotoFailure.unknown => (
        'Couldn\'t open photos',
        'Something went wrong opening the picker. Please try again.'
      ),
  };
  return showDialog<void>(
    context: context,
    builder: (ctx) => AlertDialog.adaptive(
      title: Text(title),
      content: Text(body),
      actions: [
        AdaptiveTextButton.dialogAction(
          label: 'OK',
          isDefaultAction: true,
          onPressed: () => Navigator.pop(ctx),
        ),
      ],
    ),
  );
}

/// What Delete photo says, with Undo: earlier backups still have it.
const kPhotoDeletedMessage = 'Photo deleted. Backups made before now still have it.';

void _openPhoto(BuildContext context, String id) => Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => _PhotoViewer(id: id)),
    );

/// One photo, full size and zoomable, with its note and Delete.
class _PhotoViewer extends StatelessWidget {
  const _PhotoViewer({required this.id});

  final String id;

  /// Delete, with Undo rather than a question first (owner feedback, UX
  /// round 1): the photo leaves the grid at once and its file waits aside
  /// (in no backup made meanwhile) until the snackbar closes, so Undo
  /// brings it back as it was. Backups made before keep it either way,
  /// and the snackbar says so, as the question used to.
  Future<void> _delete(BuildContext context) async {
    final store = context.read<ProgressPhotoStore>();
    final messenger = ScaffoldMessenger.of(context);
    // Leave first, so the page doesn't go blank on its way out.
    Navigator.of(context).pop();
    try {
      final photo = await store.remove(id);
      if (photo == null) return;
      showUndoSnack(
        messenger,
        kPhotoDeletedMessage,
        undo: () => store.restore(photo),
        commit: () => store.purge(photo),
        failed: 'Couldn\'t bring the photo back. Try again.',
      );
    } catch (e) {
      debugPrint('Progress photos: delete failed: $e');
      messenger.showSnackBar(const SnackBar(content: Text('Couldn\'t delete the photo. Try again.')));
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final store = context.read<ProgressPhotoStore>();
    return ValueListenableBuilder(
      valueListenable: store.listenable(keys: [id]),
      builder: (context, _, _) {
        final photo = store.find(id);
        // Deleted: the page is on its way out.
        if (photo == null) return const SizedBox.shrink();
        final file = store.fileOf(photo);
        final date = DateFormat.yMMMMd().format(photo.takenAt);
        final note = photo.note;
        return GlassScaffold(
          appBar: AppBar(
            title: Text(date),
            actions: [
              IconButton(
                icon: Icon(AppIcons.delete),
                tooltip: 'Delete photo',
                onPressed: () => _delete(context),
              ),
              const SizedBox(width: AppSpacing.xs),
            ],
          ),
          body: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.all(AppSpacing.lg),
                  child: file == null
                      ? const ClipRRect(
                          borderRadius: BorderRadius.all(Radius.circular(AppRadii.md)),
                          child: _MissingFile(),
                        )
                      : InteractiveViewer(
                          maxScale: 4,
                          child: Center(
                            child: Image.file(
                              file,
                              fit: BoxFit.contain,
                              semanticLabel: 'Progress photo, $date',
                              errorBuilder: (_, _, _) => const _MissingFile(),
                            ),
                          ),
                        ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(
                    AppSpacing.lg + AppSpacing.xs, 0, AppSpacing.md, AppSpacing.lg),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        note ?? 'No note',
                        style: note == null
                            ? context.secondaryText
                            : TextStyle(color: p.textPrimary, fontSize: 15),
                      ),
                    ),
                    AdaptiveTextButton(
                      label: note == null ? 'Add note' : 'Edit note',
                      onPressed: () => showGlassSheet<void>(
                        context,
                        builder: (_) => _NoteForm(photo: photo),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _NoteForm extends StatefulWidget {
  const _NoteForm({required this.photo});
  final ProgressPhoto photo;

  @override
  State<_NoteForm> createState() => _NoteFormState();
}

class _NoteFormState extends State<_NoteForm> {
  late final _note = TextEditingController(text: widget.photo.note ?? '');
  String? _error;

  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final store = context.read<ProgressPhotoStore>();
    final nav = Navigator.of(context);
    final messenger = ScaffoldMessenger.of(context);
    final before = widget.photo.note?.trim() ?? '';
    try {
      await store.setNote(widget.photo.id, _note.text);
      nav.pop();
      // A note cleared comes back with Undo.
      if (before.isNotEmpty && _note.text.trim().isEmpty) {
        showUndoSnack(messenger, 'Note cleared', undo: () => store.setNote(widget.photo.id, before));
      }
    } catch (_) {
      if (mounted) setState(() => _error = 'Couldn\'t save the note. Try again.');
    }
  }

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('Note', style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: AppSpacing.lg),
          TextField(
            controller: _note,
            autofocus: true,
            maxLength: 140,
            textCapitalization: TextCapitalization.sentences,
            decoration: const InputDecoration(
              labelText: 'Note',
              hintText: 'e.g. End of cut, morning, same lighting',
            ),
            onSubmitted: (_) => _save(),
          ),
          if (_error != null) ...[
            const SizedBox(height: AppSpacing.sm),
            InlineError(_error!),
          ],
          const SizedBox(height: AppSpacing.lg),
          PrimaryButton(label: 'Save note', onPressed: _save),
        ],
      ),
    );
  }
}
