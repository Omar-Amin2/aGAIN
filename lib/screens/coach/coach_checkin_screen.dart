import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../l10n/l10n.dart';
import '../../models/body_measurement.dart';
import '../../models/checkin.dart';
import '../../services/cloud/client_data.dart';
import '../../services/cloud/shared_photos.dart';
import '../../state/backoff.dart';
import '../../state/client_data_store.dart';
import '../../state/coach_streams.dart' show ClientSummary;
import '../../state/settings_controller.dart';
import '../../theme/app_palette.dart';
import '../../theme/app_theme.dart';
import '../../utils/units.dart' show WeightUnit;
import '../../widgets/buttons.dart';
import '../../widgets/glass.dart';
import '../../widgets/pose_outline.dart' show poseMissing;
import 'chart_date.dart';
import 'client_checkins_tab.dart' show ClientCheckinsTab, SharedPhotoTile;
import 'client_screen.dart' show ClientScreen;

/// A client's check-in on the coach's phone ([AppRoutes.coachCheckin]),
/// beside the one before it of the same link generation (the next older by
/// `submittedAt`): photos by pose side by side, the weight with its change,
/// each InBody value with its change where the previous one has it too, and
/// the note.
///
/// The check-ins are read as the Check-ins tab reads them (Ruling R5); a
/// photo's pose is its shared record's, so the photos stream is watched.
/// A failed read or watch is tried again, 2 s then twice as long, and when
/// the app is resumed.
class CoachCheckinScreen extends StatefulWidget {
  const CoachCheckinScreen({super.key, required this.client, required this.checkinId});

  final ClientSummary client;
  final String checkinId;

  /// The start of a key on the cell of a photo whose shared record isn't
  /// known yet (the watch hasn't answered, or failed).
  static const pendingPhotoKey = 'checkin.photo.pending';

  @override
  State<CoachCheckinScreen> createState() => _CoachCheckinScreenState();
}

class _CoachCheckinScreenState extends State<CoachCheckinScreen> with WidgetsBindingObserver {
  late final ClientDataSource _data;
  late final SharedPhotos _photoSource;
  StreamSubscription<List<SharedPhoto>>? _photoSub;

  /// The link's check-ins, newest first, once read.
  List<Checkin>? _checkins;
  Object? _readError;

  /// Whether the read brought as many check-ins as it asks for: the oldest
  /// of them may have one before it that wasn't read.
  bool _full = false;

  /// The shared photo records by id; null until the watch first answers.
  Map<String, SharedPhoto>? _shared;
  Object? _photoError;

  final _readBackoff = Backoff(), _photoBackoff = Backoff();
  Timer? _readRetry, _photoRetry;

  String get _clientUid => widget.client.link.clientUid;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _data = context.read<ClientDataStore>().source;
    _photoSource = context.read<SharedPhotos>();
    _read();
    _watchPhotos();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) return;
    if (_readError case final e? when !ClientCheckinsTab.refused(e)) _read();
    if (_photoSub == null) _watchPhotos();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _readRetry?.cancel();
    _photoRetry?.cancel();
    _photoSub?.cancel();
    super.dispose();
  }

  Future<void> _read() async {
    _readRetry?.cancel();
    _readRetry = null;
    try {
      final link = widget.client.link;
      final docs = await _data.whereEqualsNewest(
        _clientUid,
        'checkins',
        'linkId',
        link.id,
        orderBy: 'submittedAt',
        atLeast: link.createdAt.millisecondsSinceEpoch,
        limit: ClientCheckinsTab.checkinLimit,
      );
      final found = [for (final d in docs) ?Checkin.fromFields(d.id, d.data)];
      if (!mounted) return;
      _readBackoff.reset();
      setState(() {
        _checkins = found;
        _full = docs.length >= ClientCheckinsTab.checkinLimit;
        _readError = null;
      });
    } on Object catch (e) {
      debugPrint('Check-in: $e');
      if (!mounted) return;
      setState(() => _readError = e);
      // Refused: the link has ended, and the gate takes the coach back.
      if (!ClientCheckinsTab.refused(e)) _readRetry ??= Timer(_readBackoff.next(null), _read);
    }
  }

  void _watchPhotos() {
    _photoRetry?.cancel();
    _photoRetry = null;
    _photoSub?.cancel();
    _photoSub = _photoSource
        .watch(_clientUid, widget.client.link.id)
        .listen(
          (list) {
            _photoBackoff.reset();
            if (mounted) {
              setState(() {
                _shared = {for (final p in list) p.id: p};
                _photoError = null;
              });
            }
          },
          onError: (Object e) {
            // What was known stays; the line under the photos says why it may be old.
            debugPrint('Check-in photos: $e');
            if (mounted) setState(() => _photoError = e);
            _photoSub?.cancel();
            _photoSub = null;
            _photoRetry ??= Timer(_photoBackoff.next(null), _watchPhotos);
          },
        );
  }

  String get _name {
    final name = (widget.client.profile?.name ?? '').trim();
    return name.isEmpty ? tr('Lifter') : name;
  }

  @override
  Widget build(BuildContext context) {
    final list = _checkins;
    final at = list?.indexWhere((c) => c.id == widget.checkinId) ?? -1;
    Widget? body;
    if (list == null) {
      body = Center(
        child: _readError == null
            ? const CircularProgressIndicator.adaptive()
            : Padding(
                padding: const EdgeInsetsDirectional.all(AppSpacing.xl),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(ClientCheckinsTab.errorLine(_readError!), textAlign: TextAlign.center),
                    // Refused: the link has ended, and trying again won't help.
                    if (!ClientCheckinsTab.refused(_readError!)) ...[
                      const SizedBox(height: AppSpacing.md),
                      PrimaryButton(
                        label: tr('Try again'),
                        wrap: true,
                        onPressed: () {
                          setState(() => _readError = null);
                          _read();
                        },
                      ),
                    ],
                  ],
                ),
              ),
      );
    } else if (at < 0) {
      body = Center(
        child: Padding(
          padding: const EdgeInsetsDirectional.all(AppSpacing.xl),
          child: Text(tr("This check-in isn't available."), textAlign: TextAlign.center),
        ),
      );
    }
    return GlassScaffold(
      maxWidth: ClientScreen.maxWidth,
      appBar: AppBar(title: Text(tr('Check-in'))),
      body:
          body ??
          _review(
            context,
            list![at],
            at + 1 < list.length ? list[at + 1] : null,
            first: at + 1 == list.length && !_full,
          ),
    );
  }

  /// [c] beside [before]; [first] when there is none before it at all
  /// (not merely none in what was read).
  Widget _review(BuildContext context, Checkin c, Checkin? before, {required bool first}) {
    final p = context.palette;
    final unit = context.select<SettingsController, WeightUnit>((s) => s.unit);
    const heading = TextStyle(fontWeight: FontWeight.w700, fontSize: 17);
    final weight = _weightLine(c, before, unit);
    final inbody = [
      for (final kind in MeasurementKind.values)
        if (kind != MeasurementKind.weight)
          if (c.inbody[kind] case final value?) _inbodyLine(kind, value, before?.inbody[kind], unit),
    ];
    final note = (c.note ?? '').trim();
    final shared = _shared;
    final poses = shared == null
        ? const <PhotoPose>[]
        : [
            for (final pose in PhotoPose.values)
              if (_photoOf(shared, c, pose) != null || (before != null && _photoOf(shared, before, pose) != null)) pose,
          ];
    // Records not known yet: a row a photo, by its place in each check-in.
    final pendingRows = shared == null ? [c.photoIds.length, before?.photoIds.length ?? 0].reduce(math.max) : 0;
    final anyPhotos = c.photoIds.isNotEmpty || (before?.photoIds.isNotEmpty ?? false);
    return ListView(
      padding: const EdgeInsetsDirectional.fromSTEB(AppSpacing.lg, AppSpacing.sm, AppSpacing.lg, AppSpacing.xl),
      children: [
        Text(shortDate(c.submittedAt), style: const TextStyle(fontWeight: FontWeight.w600)),
        if (first) Text(tr("This is {0}'s first check-in.", [_name]), style: TextStyle(color: p.textSecondary)),
        for (final pose in poses) ...[
          const SizedBox(height: AppSpacing.md),
          _poseRow(context, pose, c, before, shared!),
        ],
        for (var i = 0; i < pendingRows; i++) ...[
          const SizedBox(height: AppSpacing.md),
          _pendingRow(context, i, c, before),
        ],
        if (_photoError case final e? when anyPhotos) ...[
          const SizedBox(height: AppSpacing.sm),
          Text(ClientCheckinsTab.errorLine(e), style: TextStyle(color: p.textSecondary)),
        ],
        if (weight != null) ...[
          const SizedBox(height: AppSpacing.lg),
          Text(tr('Weight'), style: heading),
          const SizedBox(height: AppSpacing.xs),
          Text(weight, style: const TextStyle(fontSize: 15)),
        ],
        if (inbody.isNotEmpty) ...[
          const SizedBox(height: AppSpacing.lg),
          Text(tr('InBody'), style: heading),
          const SizedBox(height: AppSpacing.xs),
          for (final line in inbody)
            Padding(
              padding: const EdgeInsetsDirectional.only(bottom: AppSpacing.xs),
              child: Text(line, style: const TextStyle(fontSize: 15)),
            ),
        ],
        if (note.isNotEmpty) ...[
          const SizedBox(height: AppSpacing.lg),
          Text(tr('Note'), style: heading),
          const SizedBox(height: AppSpacing.xs),
          Text(note),
        ],
      ],
    );
  }

  /// [c]'s photo of [pose], among its photos still shared.
  static SharedPhoto? _photoOf(Map<String, SharedPhoto> shared, Checkin c, PhotoPose pose) =>
      _posesOf(shared, c)[pose];

  /// [c]'s shared photos by pose. A check-in's own [Checkin.photoIds] say
  /// which photos are its; a record's pose says where one goes only while
  /// the record is still tagged with [c] (coach-4 M3). A gallery photo
  /// picked into a later check-in is re-tagged with that one's id and pose,
  /// and one replaced there loses its tags: it still shows here, in its
  /// record's pose when that is free, else in the first free one (the ids
  /// are kept in pose order).
  static Map<PhotoPose, SharedPhoto> _posesOf(Map<String, SharedPhoto> shared, Checkin c) {
    final byPose = <PhotoPose, SharedPhoto>{};
    final retagged = <SharedPhoto>[];
    for (final id in c.photoIds) {
      final photo = shared[id];
      if (photo == null) continue;
      final pose = photo.pose;
      if (photo.checkinId == c.id && pose != null && !byPose.containsKey(pose)) {
        byPose[pose] = photo;
      } else {
        retagged.add(photo);
      }
    }
    for (final photo in retagged) {
      final pose = photo.pose != null && !byPose.containsKey(photo.pose)
          ? photo.pose!
          : PhotoPose.values.where((p) => !byPose.containsKey(p)).firstOrNull;
      if (pose == null) break;
      byPose[pose] = photo;
    }
    return byPose;
  }

  /// The previous check-in's photo of [pose] (when there is one), then
  /// [c]'s, side by side; a missing one says "No front photo".
  Widget _poseRow(BuildContext context, PhotoPose pose, Checkin c, Checkin? before, Map<String, SharedPhoto> shared) {
    Widget cell(Checkin of) {
      final photo = _photoOf(shared, of, pose);
      return Expanded(
        child: AspectRatio(
          aspectRatio: 0.75,
          child: photo == null
              ? _missing(context, pose)
              : SharedPhotoTile(key: ValueKey(photo.id), photo: photo, images: _photoSource, clientUid: _clientUid),
        ),
      );
    }

    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (before != null) ...[cell(before), const SizedBox(width: AppSpacing.sm)],
        cell(c),
      ],
    );
  }

  /// Row [i] while the photos' records aren't known: the previous check-in's
  /// [i]th photo and [c]'s, each a blank until its pose is known.
  Widget _pendingRow(BuildContext context, int i, Checkin c, Checkin? before) {
    final p = context.palette;
    Widget cell(Checkin of) => Expanded(
      child: AspectRatio(
        aspectRatio: 0.75,
        child: i < of.photoIds.length
            ? ClipRRect(
                key: ValueKey('${CoachCheckinScreen.pendingPhotoKey}/${of.id}/$i'),
                borderRadius: BorderRadius.circular(AppRadii.sm),
                child: ColoredBox(color: p.textSecondary.withValues(alpha: 0.12)),
              )
            : const SizedBox.shrink(),
      ),
    );
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (before != null) ...[cell(before), const SizedBox(width: AppSpacing.sm)],
        cell(c),
      ],
    );
  }

  Widget _missing(BuildContext context, PhotoPose pose) {
    final p = context.palette;
    return ClipRRect(
      borderRadius: BorderRadius.circular(AppRadii.sm),
      child: ColoredBox(
        color: p.textSecondary.withValues(alpha: 0.12),
        child: Center(
          child: Padding(
            padding: const EdgeInsetsDirectional.all(AppSpacing.sm),
            child: Text(poseMissing(pose), textAlign: TextAlign.center, style: TextStyle(color: p.textSecondary)),
          ),
        ),
      ),
    );
  }

  /// "80.4 kg, −0.8 kg since Oct 30" in the coach's [unit]; the weight alone
  /// when the previous check-in has none. The weight typed in, else the
  /// InBody's.
  static String? _weightLine(Checkin c, Checkin? before, WeightUnit unit) {
    double? kg(Checkin? of) => of == null ? null : of.weightKg ?? of.inbody[MeasurementKind.weight];
    final now = kg(c);
    if (now == null) return null;
    const w = MeasurementKind.weight;
    final then = kg(before);
    if (then == null) return w.format(now, unit);
    return tr('{0}, {1} since {2}', [
      w.format(now, unit),
      w.formatChange(now - then, unit),
      shortDate(before!.submittedAt),
    ]);
  }

  /// "Body fat 18.2% (−0.6)": with the change when the previous check-in
  /// has the value too.
  static String _inbodyLine(MeasurementKind kind, double value, double? before, WeightUnit unit) {
    final text = '${kind.label} ${kind.format(value, unit)}';
    if (before == null) return text;
    return '$text (${kind.formatChange(value - before, unit, withUnit: false)})';
  }
}
