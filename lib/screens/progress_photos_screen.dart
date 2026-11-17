import 'package:clock/clock.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../config/app_info.dart';
import '../models/coach_link.dart';
import '../models/progress_photo.dart';
import '../services/cloud/coach_api.dart';
import '../services/cloud/photo_sharing.dart';
import '../services/cloud/photo_storage.dart';
import '../services/cloud/sync_remote.dart';
import '../services/live_activity_service.dart';
import '../services/photo_service.dart';
import '../state/account_controller.dart';
import '../state/client_coach_controller.dart' show messageFor;
import '../state/coach_gate.dart';
import '../state/coach_streams.dart';
import '../state/progress_photo_store.dart';
import '../state/sync_controller.dart';
import '../theme/app_palette.dart';
import '../theme/app_theme.dart';
import '../theme/layout.dart';
import '../widgets/adaptive.dart';
import '../widgets/buttons.dart';
import '../widgets/common.dart';
import '../widgets/glass.dart';
import '../widgets/photo_backup_tile.dart';
import '../widgets/progress_photo_image.dart';
import '../widgets/undo_snack.dart';
import '../state/pro_controller.dart';
import '../services/upsell_policy.dart';
import '../widgets/pro_gate.dart';
import 'progress_photo_compare_screen.dart';
import '../l10n/l10n.dart';

/// Progress photos (the named route `/progress-photos`, from the drawer): a
/// grid of the lifter's photos, newest first, that follows the Hive box.
/// Photos come from the front camera or, up to ten at once, from the
/// library with one date for the batch. They are copied into the app and
/// never added to the phone's gallery.
///
/// Compare (H21): the bar's compare button, or Compare beside the header,
/// turns the grid into a pick of two, and "Compare" shows them side by side
/// or as a before/after slider, each with its date and the nearest weigh-in
/// ([ProgressPhotoCompareScreen]). A photo's viewer compares it too.
class ProgressPhotosScreen extends StatefulWidget {
  const ProgressPhotosScreen({super.key});

  @override
  State<ProgressPhotosScreen> createState() => _ProgressPhotosScreenState();
}

class _ProgressPhotosScreenState extends State<ProgressPhotosScreen> {
  /// The photos picked to compare, in the order picked; null when the grid
  /// isn't picking.
  List<String>? _picked;

  bool get _picking => _picked != null;

  /// The photos chosen to share or stop sharing; null when the grid isn't
  /// selecting.
  Set<String>? _chosen;

  bool get _selecting => _chosen != null;

  /// Only the photos shared with the coach show (the Shared chip).
  bool _onlyShared = false;

  /// A share or an unshare is under way.
  bool _working = false;

  void _startPicking() => setState(() {
        _picked = [];
        _onlyShared = false;
      });

  void _stopPicking() => setState(() => _picked = null);

  void _startSelecting() => setState(() => _chosen = {});

  void _stopSelecting() => setState(() => _chosen = null);

  /// Picks or unpicks [id]. A third pick replaces the first, so two stay
  /// picked.
  void _toggle(String id) {
    final picked = [...?_picked];
    if (!picked.remove(id)) {
      picked.add(id);
      if (picked.length > 2) picked.removeAt(0);
    }
    setState(() => _picked = picked);
  }

  /// Chooses or unchooses [id] to share; at most [PhotoSharing.maxPerShare].
  void _choose(String id) {
    final chosen = {...?_chosen};
    if (!chosen.remove(id)) {
      if (chosen.length >= PhotoSharing.maxPerShare) {
        showSnack(context, tr('Share up to {0} photos at a time.', [PhotoSharing.maxPerShare]));
        return;
      }
      chosen.add(id);
    }
    setState(() => _chosen = chosen);
  }

  Future<void> _compare(List<String> picked) async {
    await openPhotoCompare(context, picked[0], picked[1]);
    if (mounted) _stopPicking();
  }

  Future<void> _share(_Sharing sharing, List<String> ids) async {
    final link = sharing.link;
    final uid = context.read<AccountController>().user?.uid;
    if (link == null || uid == null || _working) return;
    // Without live sync, another phone is the backed-up one: what this phone
    // shares wouldn't come with its check-ins (coach-4 final review I2).
    if (_maybe<SyncController>(context, listen: false)?.status == BackupStatus.otherPhone) {
      showSnack(context, messageFor(CoachApiError.otherPhoneBacksUp));
      return;
    }
    setState(() => _working = true);
    try {
      final shared = await sharing.service.share(uid, link.id, ids);
      if (!mounted) return;
      _stopSelecting();
      if (shared > 0) {
        final name = sharing.coachName;
        final count = plural(shared, 'photo');
        showSnack(context, name == null ? tr('Shared {0} with your coach.', [count]) : tr('Shared {0} with Coach {1}.', [count, name]));
      }
    } catch (e) {
      debugPrint('Progress photos: sharing failed: $e');
      if (mounted) showSnack(context, _failureLine(e, tr('Couldn\'t share the photos. Try again.')));
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  Future<void> _unshare(List<String> ids) async {
    if (_working) return;
    setState(() => _working = true);
    try {
      if (!await stopSharing(context, ids)) return;
      if (mounted) _stopSelecting();
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final store = context.read<ProgressPhotoStore>();
    final sharing = _Sharing.of(context);
    return ValueListenableBuilder(
      valueListenable: store.listenable(),
      builder: (context, _, _) {
        final all = store.photos;
        // The Shared filter drops away once nothing is shared.
        final onlyShared = sharing != null && _onlyShared && all.any((p) => p.sharedWith != null);
        final photos = onlyShared ? [for (final p in all) if (p.sharedWith != null) p] : all;
        // A photo deleted while picking (from another screen) drops out.
        final picked = _picked?.where((id) => store.find(id) != null).toList();
        final chosen = sharing == null ? null : _chosen?.where((id) => store.find(id) != null).toSet();
        return PopScope(
          // Back leaves the pick first, then the screen.
          canPop: !_picking && !_selecting,
          onPopInvokedWithResult: (didPop, _) {
            if (didPop) return;
            if (_picking) {
              _stopPicking();
            } else {
              _stopSelecting();
            }
          },
          child: picked != null
              ? _pick(context, store, photos, picked)
              : chosen != null && sharing != null
                  ? _select(context, store, photos, chosen, sharing)
                  : _grid(context, store, photos, sharing, onlyShared: onlyShared, anyShared: all.any((p) => p.sharedWith != null)),
        );
      },
    );
  }

  Widget _grid(
    BuildContext context,
    ProgressPhotoStore store,
    List<ProgressPhoto> photos,
    _Sharing? sharing, {
    required bool onlyShared,
    required bool anyShared,
  }) {
    final ios = AppPlatform.isIOS;
    // Adding is offered only when a photo would still be listed tomorrow.
    final canAdd = store.canSave;
    final Widget body;
    if (!canAdd) {
      // The box couldn't be opened: what's on file can't be listed
      // either, so say so rather than show an empty page.
      body = ListView(
        padding: const EdgeInsets.all(AppSpacing.lg),
        children: [
          EmptyState(
            icon: Icons.sd_card_alert_outlined,
            title: tr('Photos can\'t be opened right now'),
            message: tr('The app couldn\'t read its list of progress photos, so adding is off until it can: a photo added now would be lost. Your photos are still on the phone. Close the app fully and open it again.'),
          ),
        ],
      );
    } else if (photos.isEmpty) {
      body = ListView(
        padding: const EdgeInsets.all(AppSpacing.lg),
        children: [
          // Backup's switch, off unless the lifter turns it on (Pro).
          const PhotoBackupTile(),
          // Android's floating button is the one way to add; iOS's bar
          // icon is small, so the empty page offers the action too.
          EmptyState(
            icon: AppIcons.camera,
            title: tr('No progress photos yet'),
            message: tr('Take one every few weeks, in the same spot and light: changes the mirror hides show up side by side. They stay in the app, not in your photo gallery.'),
            actionLabel: ios ? tr('Add photos') : null,
            onAction: ios ? () => addProgressPhotos(context) : null,
          ),
        ],
      );
    } else {
      // Select is offered while a coach is linked, or marks are left to take off.
      final canSelect = sharing != null && (sharing.link != null || anyShared);
      body = _PhotoGrid(
        photos: photos,
        store: store,
        sharing: sharing,
        top: const PhotoBackupTile(),
        header: tr('{0} · kept in the app, not in your gallery', [plural(photos.length, 'photo')]),
        // Said in words, beside the bar's icon: comparing is what the
        // photos are for.
        headerAction: photos.length >= 2 || canSelect
            ? Wrap(
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  if (photos.length >= 2) AdaptiveTextButton(label: tr('Compare'), onPressed: _startPicking),
                  if (canSelect) AdaptiveTextButton(label: tr('Select'), onPressed: _startSelecting),
                ],
              )
            : null,
        chips: sharing != null && anyShared
            ? GlassChip.filter(
                label: tr('Shared'),
                selected: onlyShared,
                onTap: () => setState(() => _onlyShared = !onlyShared),
              )
            : null,
        onTap: (photo) => openProgressPhoto(context, photo.id),
      );
    }
    return GlassScaffold(
      appBar: AppBar(
        title: Text(tr('Progress photos')),
        // iOS puts the add action in the bar; Android has the button below.
        actions: [
          if (canAdd && photos.length >= 2)
            IconButton(
              icon: Icon(AppIcons.compare),
              tooltip: tr('Compare photos'),
              onPressed: _startPicking,
            ),
          if (ios && canAdd)
            IconButton(
              icon: Icon(AppIcons.add),
              tooltip: tr('Add photos'),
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
                label: Text(tr('Add photos')),
              ),
            ),
      body: body,
    );
  }

  /// The grid as a pick of two, with Compare at the bottom (Hevy's pick
  /// mode: a sticky button that says what it does).
  Widget _pick(
      BuildContext context, ProgressPhotoStore store, List<ProgressPhoto> photos, List<String> picked) {
    final title = switch (picked.length) {
      0 => tr('Pick 2 photos'),
      1 => tr('Pick 1 more'),
      _ => tr('2 photos picked'),
    };
    return GlassScaffold(
      appBar: AppBar(
        leading: IconButton(
          icon: const Icon(Icons.close_rounded),
          tooltip: tr('Stop comparing'),
          onPressed: _stopPicking,
        ),
        title: Text(title),
      ),
      bottom: Padding(
        padding: const EdgeInsets.fromLTRB(AppSpacing.lg, AppSpacing.sm, AppSpacing.lg, AppSpacing.lg),
        child: PrimaryButton(
          label: tr('Compare'),
          icon: AppIcons.compare,
          onPressed: picked.length == 2 ? () => _compare(picked) : null,
        ),
      ),
      body: _PhotoGrid(
        photos: photos,
        store: store,
        sharing: _Sharing.of(context),
        header: tr('Pick two to see them side by side, each with its nearest weigh-in.'),
        picked: picked,
        onTap: (photo) => _toggle(photo.id),
      ),
    );
  }

  /// The grid as a choice of photos to share, with the buttons at the bottom.
  Widget _select(BuildContext context, ProgressPhotoStore store, List<ProgressPhoto> photos, Set<String> chosen,
      _Sharing sharing) {
    final link = sharing.link;
    final ids = [for (final p in photos) if (chosen.contains(p.id)) p.id];
    final toShare = [
      for (final p in photos)
        if (chosen.contains(p.id) && p.sharedWith != link?.id) p.id,
    ];
    final marked = [
      for (final p in photos)
        if (chosen.contains(p.id) && p.sharedWith != null) p.id,
    ];
    return GlassScaffold(
      appBar: AppBar(
        leading: IconButton(
          icon: const Icon(Icons.close_rounded),
          tooltip: tr('Stop selecting'),
          onPressed: _stopSelecting,
        ),
        title: Text(ids.isEmpty ? tr('Select photos') : tr('{0} selected', [plural(ids.length, 'photo')])),
      ),
      // One under the other: a long Arabic label at large text still fits.
      bottom: Padding(
        padding: const EdgeInsets.fromLTRB(AppSpacing.lg, AppSpacing.sm, AppSpacing.lg, AppSpacing.lg),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (link != null)
              PrimaryButton(
                label: tr('Share with coach'),
                icon: Icons.ios_share_rounded,
                wrap: true,
                loading: _working,
                onPressed: toShare.isEmpty ? null : () => _share(sharing, toShare),
              ),
            if (link != null && marked.isNotEmpty) const SizedBox(height: AppSpacing.sm),
            if (marked.isNotEmpty || link == null)
              GlassButton(
                label: tr('Stop sharing'),
                expand: true,
                onPressed: marked.isEmpty || _working ? null : () => _unshare(marked),
              ),
          ],
        ),
      ),
      body: _PhotoGrid(
        photos: photos,
        store: store,
        sharing: sharing,
        header: tr('Your coach sees only the photos you share.'),
        picked: ids,
        onTap: (photo) => _choose(photo.id),
      ),
    );
  }
}

/// What the gallery needs to share: the service, the active link and the
/// coach's name; null unless Coach is on ([CoachGate]) and a service exists.
class _Sharing {
  const _Sharing(this.service, this.link, this.coachName);

  final PhotoSharing service;

  /// The client's active link, or null with no coach.
  final CoachLink? link;
  final String? coachName;

  static _Sharing? of(BuildContext context) {
    final gate = _maybe<CoachGate>(context);
    final service = _maybe<PhotoSharing?>(context);
    if (gate == null || !gate.enabled || service == null) return null;
    final me = _maybe<MyCoach>(context);
    final has = me is HasCoach ? me : null;
    final name = has?.coach?.name;
    return _Sharing(service, has?.link, name == null || name.isEmpty ? null : name);
  }

  /// "Shared with Coach Karim" for a photo with the mark.
  String markOf(ProgressPhoto photo) =>
      coachName != null && photo.sharedWith == link?.id
          ? tr('Shared with Coach {0}', [coachName])
          : tr('Shared with your coach');
}

T? _maybe<T>(BuildContext context, {bool listen = true}) {
  try {
    return Provider.of<T>(context, listen: listen);
  } on ProviderNotFoundException {
    return null;
  }
}

/// Why sharing or stopping didn't work, in a line: offline says so.
String _failureLine(Object e, String other) {
  final offline = switch (e) {
    SyncRemoteException(:final kind) => kind == SyncErrorKind.network,
    PhotoStorageException(:final kind) => kind == PhotoStorageErrorKind.network,
    _ => false,
  };
  return offline ? tr("You're offline. Connect and try again.") : other;
}

/// Takes the photos [ids] back from the coach, with the snack that says so;
/// whether it worked (a failure says why, in a snack).
Future<bool> stopSharing(BuildContext context, List<String> ids) async {
  final service = _maybe<PhotoSharing?>(context, listen: false);
  final uid = context.read<AccountController>().user?.uid;
  if (service == null || uid == null) return false;
  final messenger = ScaffoldMessenger.of(context);
  try {
    await service.unshare(uid, ids);
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(tr('Stopped sharing {0}.', [plural(ids.length, 'photo')]))));
    return true;
  } catch (e) {
    debugPrint('Progress photos: stopping sharing failed: $e');
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(_failureLine(e, tr('Couldn\'t stop sharing. Try again.')))));
    return false;
  }
}

class _PhotoGrid extends StatelessWidget {
  const _PhotoGrid({
    required this.photos,
    required this.store,
    required this.header,
    required this.onTap,
    this.sharing,
    this.picked,
    this.headerAction,
    this.chips,
    this.top,
  });

  final List<ProgressPhoto> photos;
  final ProgressPhotoStore store;
  final String header;

  /// Set while Coach is on: shared photos carry their mark.
  final _Sharing? sharing;

  /// Under the header (the Shared filter).
  final Widget? chips;

  /// Above the header (photo backup's switch).
  final Widget? top;

  /// At the header's end (under it at large text).
  final Widget? headerAction;
  final ValueChanged<ProgressPhoto> onTap;

  /// While picking two to compare: the ones picked.
  final List<String>? picked;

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
          if (top case final top?)
            Padding(
              padding: const EdgeInsetsDirectional.fromSTEB(AppSpacing.lg, AppSpacing.sm, AppSpacing.lg, 0),
              child: top,
            ),
          Padding(
            padding: const EdgeInsetsDirectional.fromSTEB(
                AppSpacing.cardInset + AppSpacing.xs, AppSpacing.md, AppSpacing.lg, AppSpacing.sm),
            child: switch (headerAction) {
              null => Text(header, style: context.secondaryText),
              final action when isLargeText(context) => Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [Text(header, style: context.secondaryText), action],
                ),
              final action => Row(children: [Expanded(child: Text(header, style: context.secondaryText)), action]),
            },
          ),
          if (chips case final chips?)
            Padding(
              padding: const EdgeInsetsDirectional.fromSTEB(AppSpacing.lg, 0, AppSpacing.lg, AppSpacing.sm),
              child: Align(alignment: AlignmentDirectional.centerStart, child: chips),
            ),
          Expanded(
            child: GridView.builder(
              // Clear of the add button at the end; the pick's button sits
              // under the grid instead.
              padding: EdgeInsets.fromLTRB(
                  AppSpacing.lg, 0, AppSpacing.lg, picked == null ? 96 : AppSpacing.lg),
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
                sharedLabel: photos[i].sharedWith == null ? null : sharing?.markOf(photos[i]),
                cacheWidth: cacheWidth,
                picking: picked != null,
                picked: picked?.contains(photos[i].id) ?? false,
                onTap: () => onTap(photos[i]),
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
  const _PhotoTile({
    required this.photo,
    required this.store,
    required this.cacheWidth,
    required this.onTap,
    this.sharedLabel,
    this.picking = false,
    this.picked = false,
  });

  final ProgressPhoto photo;
  final ProgressPhotoStore store;

  /// "Shared with Coach Karim" on a photo shared with the coach, while
  /// Coach is on; null otherwise.
  final String? sharedLabel;
  final int cacheWidth;
  final VoidCallback onTap;

  /// Whether the grid is picking two to compare, and this one is picked.
  final bool picking;
  final bool picked;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final missing = store.fileOf(photo) == null;
    // On its way from the account (photo backup), not lost.
    final downloading = missing && (maybePhotoBackup(context)?.downloads(photo) ?? false);
    final note = photo.note;
    return Semantics(
      button: true,
      image: true,
      selected: picking ? picked : null,
      label: tr('Progress photo, {0}{1}{2}', [
        _date(photo.takenAt),
        note == null ? '' : '$listComma$note',
        downloading ? tr(', downloading from your backup') : (missing ? tr(', file missing') : ''),
      ]) + (sharedLabel == null ? '' : '$listComma${sharedLabel!}'),
      // The label replaces the InkWell's node, so the tap is given here too:
      // without it a screen reader hears a button it can't activate.
      onTap: onTap,
      excludeSemantics: true,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(AppRadii.md),
        child: Stack(
          fit: StackFit.expand,
          children: [
            ProgressPhotoImage(photo: photo, cacheWidth: cacheWidth),
            // The date on every photo, over a shade that keeps it legible.
            PhotoDateCaption(_date(photo.takenAt)),
            if (sharedLabel case final label?)
              // At the start corner; the pick's check is at the end.
              PositionedDirectional(
                top: AppSpacing.xs,
                start: AppSpacing.xs,
                child: Tooltip(
                  message: label,
                  child: DecoratedBox(
                    decoration: BoxDecoration(color: p.base.withValues(alpha: 0.7), shape: BoxShape.circle),
                    child: Padding(
                      padding: const EdgeInsets.all(3),
                      child: Icon(Icons.visibility_rounded, size: 14, color: p.textPrimary),
                    ),
                  ),
                ),
              ),
            if (picked) ...[
              DecoratedBox(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(AppRadii.md),
                  border: Border.all(color: p.selectionEdge, width: 3),
                ),
              ),
              // At the end corner, mirrored in Arabic (F224).
              PositionedDirectional(
                top: AppSpacing.xs,
                end: AppSpacing.xs,
                child: DecoratedBox(
                  decoration: BoxDecoration(color: p.selectionEdge, shape: BoxShape.circle),
                  child: Padding(
                    padding: const EdgeInsets.all(2),
                    child: Icon(Icons.check_rounded, size: 18, color: p.base),
                  ),
                ),
              ),
            ],
            Positioned.fill(
              child: Material(
                type: MaterialType.transparency,
                child: InkWell(onTap: onTap),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Where a new photo comes from.
enum _Source { camera, library }

/// "Add photos": asks camera or library, then adds what the lifter picks.
/// The camera's shot is dated now; a pick from the library gets one date
/// for the whole batch, asked with [showDatePicker].
///
/// Once Pro is on sale, adding a photo is Pro ([EarlyAccess]): a free
/// lifter's tap opens Pro, and the photos they took stay theirs to see,
/// compare and export.
Future<void> addProgressPhotos(BuildContext context) async {
  if (!context.read<ProController>().earlyAccessUsable) return ProGate.open(context, from: UpsellPlace.measures);
  final photos = context.read<PhotoService>();
  final store = context.read<ProgressPhotoStore>();
  final source = photos.cameraSupported
      ? await showAdaptiveChooser<_Source>(
          context,
          title: tr('Add progress photos'),
          options: [
            ChooserOption(value: _Source.camera, label: tr('Take a photo'), icon: AppIcons.camera),
            ChooserOption(
                value: _Source.library, label: tr('Choose from library'), icon: AppIcons.gallery),
          ],
        )
      : _Source.library;
  if (source == null || !context.mounted) return;
  try {
    final added = source == _Source.camera
        ? await _fromCamera(photos, store)
        : await _fromLibrary(context, photos, store);
    if (added.count > 0 && context.mounted) {
      final what = added.count == 1 ? tr('Photo added') : tr('Added {0}', [plural(added.count, 'photo')]);
      showSnack(context, added.capped ? tr('{0}, the most at once', [what]) : what);
    }
  } on PhotoException catch (e) {
    if (context.mounted) await explainPhotoFailure(context, e.failure);
  } catch (e) {
    debugPrint('Progress photos: adding failed: $e');
    if (context.mounted) showSnack(context, tr('Couldn\'t add the photo. Try again.'));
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
    helpText: picked.length == 1 ? tr('When was it taken?') : tr('When were these taken?'),
    confirmText: tr('Add'),
  );
  if (day == null) return (count: 0, capped: false);
  // A past day is stored at midday, clear of either midnight.
  final takenAt = DateUtils.isSameDay(day, now) ? now : DateTime(day.year, day.month, day.day, 12);
  final added = await store.add([for (final f in picked) f.path], takenAt: takenAt);
  return (count: added.length, capped: chosen.length > limit);
}

/// Why the camera or the library didn't open, in a dialog (adding progress
/// photos here, and one from Measures' sheet). A camera denied on iOS
/// offers Open settings, the app's page with its Camera switch; Android has
/// no camera permission to turn on, so it says OK only.
Future<void> explainPhotoFailure(BuildContext context, PhotoFailure failure) {
  final settings = failure == PhotoFailure.cameraDenied && AppPlatform.isIOS
      ? context.read<LiveActivityService?>()
      : null;
  final (title, body) = switch (failure) {
    PhotoFailure.cameraDenied => (
        tr('Camera access is off'),
        tr('To take a photo, allow camera access for {0} in your phone\'s Settings. You can still choose photos from your library.', [AppInfo.name])
      ),
    PhotoFailure.libraryDenied => (
        tr('Photo access is off'),
        tr('To add photos from your library, allow photo access for {0} in your phone\'s Settings (Limited access is fine).', [AppInfo.name])
      ),
    PhotoFailure.cameraUnavailable => (
        tr('No camera available'),
        tr('This device has no usable camera. Choose photos from your library instead.')
      ),
    PhotoFailure.cameraRestricted => (
        tr('Camera blocked on this phone'),
        tr('Screen Time or a device profile blocks the camera. You can still choose photos from your library.')
      ),
    PhotoFailure.unknown => (
        tr('Couldn\'t open photos'),
        tr('Something went wrong opening the picker. Please try again.')
      ),
  };
  return showDialog<void>(
    context: context,
    builder: (ctx) => AlertDialog.adaptive(
      title: Text(title),
      content: Text(body),
      actions: [
        if (settings != null) ...[
          AdaptiveTextButton.dialogAction(label: tr('Not now'), onPressed: () => Navigator.pop(ctx)),
          AdaptiveTextButton.dialogAction(
            label: tr('Open settings'),
            isDefaultAction: true,
            onPressed: () {
              Navigator.pop(ctx);
              settings.openSettings();
            },
          ),
        ] else
          AdaptiveTextButton.dialogAction(
            label: tr('OK'),
            isDefaultAction: true,
            onPressed: () => Navigator.pop(ctx),
          ),
      ],
    ),
  );
}

/// What Delete photo says, with Undo: earlier backups still have it.
const kPhotoDeletedMessage = 'Photo deleted. Backups made before now still have it.';

/// Opens progress photo [id] full size, with its date (and Change date),
/// its note, its weigh-in and Delete (from the grid, and from a measurement
/// it was logged with).
Future<void> openProgressPhoto(BuildContext context, String id) => Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => _PhotoViewer(id: id)),
    );

/// One photo, full size and zoomable, with its note, the weigh-in nearest
/// to it and Delete.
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
        tr(kPhotoDeletedMessage),
        undo: () => store.restore(photo),
        commit: () => store.purge(photo),
        failed: tr('Couldn\'t bring the photo back. Try again.'),
      );
    } catch (e) {
      debugPrint('Progress photos: delete failed: $e');
      messenger.showSnackBar(SnackBar(content: Text(tr('Couldn\'t delete the photo. Try again.'))));
    }
  }

  /// Compare from the photo on screen (Hevy's photo tap offers it): the
  /// other one picked in a sheet, then the two side by side. The same from
  /// the grid and from a measurement's photo, with no grid under it.
  Future<void> _compare(BuildContext context, ProgressPhoto photo) async {
    final store = context.read<ProgressPhotoStore>();
    final other = await showGlassSheet<String>(
      context,
      builder: (_) => ProgressPhotoPicker(
        photos: [for (final p in store.photos) if (p.id != photo.id) p],
        title: tr('Compare with'),
        day: photo.takenAt,
      ),
    );
    if (other == null || !context.mounted) return;
    await openPhotoCompare(context, photo.id, other);
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final store = context.read<ProgressPhotoStore>();
    return ValueListenableBuilder(
      // Every photo, not just this one: Compare needs a second.
      valueListenable: store.listenable(),
      builder: (context, _, _) {
        final photo = store.find(id);
        // Deleted: the page is on its way out.
        if (photo == null) return const SizedBox.shrink();
        final file = store.fileOf(photo);
        final date = DateFormat.yMMMMd().format(photo.takenAt);
        final note = photo.note;
        final sharing = _Sharing.of(context);
        return GlassScaffold(
          appBar: AppBar(
            title: Text(date),
            actions: [
              if (store.length >= 2)
                IconButton(
                  icon: Icon(AppIcons.compare),
                  tooltip: tr('Compare with another photo'),
                  onPressed: () => _compare(context, photo),
                ),
              IconButton(
                icon: Icon(AppIcons.delete),
                tooltip: tr('Delete photo'),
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
                      ? ClipRRect(
                          borderRadius: const BorderRadius.all(Radius.circular(AppRadii.md)),
                          child: maybePhotoBackup(context)?.downloads(photo) ?? false
                              ? const PhotoDownloading()
                              : const MissingPhoto(),
                        )
                      : InteractiveViewer(
                          maxScale: 4,
                          child: Center(
                            child: Image.file(
                              file,
                              fit: BoxFit.contain,
                              semanticLabel: tr('Progress photo, {0}', [date]),
                              errorBuilder: (_, _, _) => const MissingPhoto(),
                            ),
                          ),
                        ),
                ),
              ),
              Padding(
                padding: const EdgeInsetsDirectional.fromSTEB(AppSpacing.lg + AppSpacing.xs, 0, AppSpacing.md, 0),
                child: _DateRow(photo: photo, onChange: store.canSave ? () => _changeDate(context, photo) : null),
              ),
              Padding(
                padding: const EdgeInsetsDirectional.fromSTEB(
                    AppSpacing.lg + AppSpacing.xs, 0, AppSpacing.md, AppSpacing.xs),
                child: PhotoWeighInLine(photo: photo),
              ),
              if (sharing != null && photo.sharedWith != null)
                Padding(
                  padding: const EdgeInsetsDirectional.fromSTEB(AppSpacing.lg + AppSpacing.xs, 0, AppSpacing.md, 0),
                  child: _SharedRow(label: sharing.markOf(photo), onStop: () => stopSharing(context, [photo.id])),
                ),
              Padding(
                padding: const EdgeInsetsDirectional.fromSTEB(
                    AppSpacing.lg + AppSpacing.xs, 0, AppSpacing.md, AppSpacing.lg),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        note ?? tr('No note'),
                        style: note == null
                            ? context.secondaryText
                            : TextStyle(color: p.textPrimary, fontSize: 15),
                      ),
                    ),
                    AdaptiveTextButton(
                      label: note == null ? tr('Add note') : tr('Edit note'),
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

/// "Shared with Coach Karim   Stop sharing" under the photo, the button
/// under the line at large text.
class _SharedRow extends StatelessWidget {
  const _SharedRow({required this.label, required this.onStop});

  final String label;
  final VoidCallback onStop;

  @override
  Widget build(BuildContext context) {
    final text = Text(label, style: context.secondaryText);
    final button = AdaptiveTextButton(label: tr('Stop sharing'), onPressed: onStop);
    if (isLargeText(context)) {
      return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [text, button]);
    }
    return Row(children: [Expanded(child: text), button]);
  }
}

/// Change date: the day [photo] was taken, for one dated wrong (a library
/// batch shares one date; Compare's "days apart" and the nearest weigh-in
/// follow it). Today is now and a past day midday, as adding does; a cancel
/// or the same day changes nothing. Not Pro: like its note, the lifter's to
/// correct after Pro ends.
Future<void> _changeDate(BuildContext context, ProgressPhoto photo) async {
  final store = context.read<ProgressPhotoStore>();
  final now = clock.now();
  final today = DateUtils.dateOnly(now);
  final first = DateTime(2000);
  // A date from a phone whose clock was wrong (in its backup) is outside
  // the picker's range, which it would refuse.
  final taken = DateUtils.dateOnly(photo.takenAt);
  final initial = taken.isAfter(today) ? today : (taken.isBefore(first) ? first : taken);
  final day = await showDatePicker(
    context: context,
    initialDate: initial,
    firstDate: first,
    lastDate: today,
    currentDate: now,
    helpText: tr('When was it taken?'),
  );
  if (day == null || DateUtils.isSameDay(day, photo.takenAt)) return;
  final at = DateUtils.isSameDay(day, now) ? now : DateTime(day.year, day.month, day.day, 12);
  try {
    await store.setTakenAt(photo.id, at);
  } catch (e) {
    debugPrint('Progress photos: date change failed: $e');
    if (context.mounted) showSnack(context, tr('Couldn\'t change the date. Try again.'));
  }
}

/// "October 3, 2026   Change date" under the photo (History's date line),
/// the button under the date at large text.
class _DateRow extends StatelessWidget {
  const _DateRow({required this.photo, required this.onChange});

  final ProgressPhoto photo;
  final VoidCallback? onChange;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final date = Text(DateFormat.yMMMMd().format(photo.takenAt),
        style: TextStyle(color: p.textPrimary, fontWeight: FontWeight.w600, fontSize: 15));
    if (onChange == null) return date;
    final button = AdaptiveTextButton(label: tr('Change date'), onPressed: onChange);
    if (isLargeText(context)) {
      return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [date, button]);
    }
    return Row(children: [Expanded(child: date), button]);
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
        showUndoSnack(messenger, tr('Note cleared'), undo: () => store.setNote(widget.photo.id, before));
      }
    } catch (_) {
      if (mounted) setState(() => _error = tr('Couldn\'t save the note. Try again.'));
    }
  }

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(tr('Note'), style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: AppSpacing.lg),
          TextField(
            controller: _note,
            autofocus: true,
            maxLength: 140,
            textCapitalization: TextCapitalization.sentences,
            decoration: InputDecoration(
              labelText: tr('Note'),
              hintText: tr('e.g. End of cut, morning, same lighting'),
            ),
            onSubmitted: (_) => _save(),
          ),
          if (_error != null) ...[
            const SizedBox(height: AppSpacing.sm),
            InlineError(_error!),
          ],
          const SizedBox(height: AppSpacing.lg),
          PrimaryButton(label: tr('Save note'), onPressed: _save),
        ],
      ),
    );
  }
}
