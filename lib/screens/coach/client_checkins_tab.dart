import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../app_routes.dart';
import '../../l10n/l10n.dart';
import '../../models/checkin.dart';
import '../../models/public_profile.dart' show ProfileLimits;
import '../../services/cloud/checkin_requests.dart';
import '../../services/cloud/client_data.dart';
import '../../services/cloud/coach_api.dart';
import '../../services/cloud/shared_photos.dart';
import '../../state/backoff.dart';
import '../../state/client_coach_controller.dart' show messageFor;
import '../../state/client_data_store.dart';
import '../../state/coach_controller.dart';
import '../../state/coach_streams.dart';
import '../../theme/app_palette.dart';
import '../../theme/app_theme.dart';
import '../../widgets/buttons.dart';
import '../../widgets/common.dart' show InlineError, confirmDialog;
import '../../widgets/glass.dart';
import '../../widgets/pose_outline.dart' show poseName;
import 'ask_checkin_sheet.dart';
import 'chart_date.dart';

/// A client's Check-ins: Ask for a check-in, the weekly repeat with Stop, the
/// requests of this link (newest first, an answered one opens the check-in)
/// and the photos the client shares with the coach.
///
/// Live by the requests stream: each change reads the link's check-ins
/// again (for when an answer came), and the photos stream is live because an
/// unshare pushes nothing.
class ClientCheckinsTab extends StatefulWidget {
  const ClientCheckinsTab({super.key, required this.client, required this.name});

  final ClientSummary client;

  /// The client's name for "{0} hasn't shared any photos." and the like.
  final String name;

  /// The check-ins read of a link: the newest of its generation.
  static const checkinLimit = 50;

  /// Try again after the check-ins read failed.
  static const readAgainKey = ValueKey('checkins.readAgain');

  /// Whether the rules refused [e]: the link has ended, so trying again won't help.
  static bool refused(Object e) => isRefusal(e);

  /// What a failed watch or read says: the link having ended is not "offline".
  static String errorLine(Object e) => messageFor(refused(e) ? CoachApiError.notLinked : CoachApiError.offline);

  @override
  State<ClientCheckinsTab> createState() => _ClientCheckinsTabState();
}

class _ClientCheckinsTabState extends State<ClientCheckinsTab> with WidgetsBindingObserver {
  late final CoachController _controller;
  late final ClientDataSource _data;
  late final CheckinRequests _requestSource;
  late final SharedPhotos _photoSource;
  StreamSubscription<List<PendingCheckin>>? _requestSub;
  StreamSubscription<List<SharedPhoto>>? _photoSub;

  List<PendingCheckin>? _requests;
  Object? _requestsError;
  List<SharedPhoto>? _sharedPhotos;
  Object? _photosError;
  var _checkins = const <String, Checkin>{};
  bool _reading = false, _readAgain = false, _readFailed = false;
  Object? _readError;

  // A watch or read that failed is tried again, 2 s then twice as long
  // (Backoff), and when the app is resumed.
  final _requestBackoff = Backoff(), _photoBackoff = Backoff(), _readBackoff = Backoff();
  Timer? _requestRetry, _photoRetry, _readRetry;

  String get _clientUid => widget.client.link.clientUid;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _controller = CoachController(api: context.read<CoachApi>())..addListener(_changed);
    _data = context.read<ClientDataStore>().source;
    _requestSource = context.read<CheckinRequests>();
    _photoSource = context.read<SharedPhotos>();
    _watchRequests();
    _watchPhotos();
  }

  void _watchRequests() {
    _requestRetry?.cancel();
    _requestRetry = null;
    _requestSub?.cancel();
    _requestSub = _requestSource.ofLink(_clientUid, widget.client.link.id).listen(
      (list) {
        _requests = list;
        _requestsError = null;
        _requestBackoff.reset();
        _changed();
        _readCheckins();
      },
      onError: (Object e) {
        debugPrint('Check-in requests: $e');
        _requestsError = e;
        _requestSub?.cancel();
        _requestSub = null;
        _requestRetry ??= Timer(_requestBackoff.next(null), _watchRequests);
        _changed();
      },
    );
  }

  void _watchPhotos() {
    _photoRetry?.cancel();
    _photoRetry = null;
    _photoSub?.cancel();
    _photoSub = _photoSource.watch(_clientUid, widget.client.link.id).listen(
      (list) {
        _sharedPhotos = list;
        _photosError = null;
        _photoBackoff.reset();
        _changed();
      },
      onError: (Object e) {
        debugPrint('Shared photos: $e');
        _photosError = e;
        _photoSub?.cancel();
        _photoSub = null;
        _photoRetry ??= Timer(_photoBackoff.next(null), _watchPhotos);
        _changed();
      },
    );
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) return;
    if (_requestSub == null) _watchRequests();
    if (_photoSub == null) _watchPhotos();
    if (_readFailed) _readCheckins();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _requestRetry?.cancel();
    _photoRetry?.cancel();
    _readRetry?.cancel();
    _requestSub?.cancel();
    _photoSub?.cancel();
    _controller
      ..removeListener(_changed)
      ..dispose();
    super.dispose();
  }

  static String? _validTz(String? tz) => tz != null && ProfileLimits.tz.hasMatch(tz) ? tz : null;

  void _changed() {
    if (mounted) setState(() {});
  }

  /// Reads the link's check-ins (this generation only, Ruling R5) when some
  /// request has been answered; a read under way is followed by one more.
  Future<void> _readCheckins() async {
    if (_reading) {
      _readAgain = true;
      return;
    }
    if (!(_requests ?? const []).any((r) => r.status == 'answered')) return;
    _readRetry?.cancel();
    _readRetry = null;
    _reading = true;
    try {
      do {
        _readAgain = false;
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
        final found = <String, Checkin>{};
        for (final d in docs) {
          if (Checkin.fromFields(d.id, d.data) case final c?) found[c.id] = c;
        }
        if (!mounted) return;
        _readFailed = false;
        _readError = null;
        _readBackoff.reset();
        setState(() => _checkins = found);
      } while (_readAgain && mounted);
    } on Object catch (e) {
      // The rows then say "Answered" without a date, and can't be opened:
      // a line above them says why, with Try again.
      debugPrint('Check-ins: $e');
      _readFailed = true;
      _readError = e;
      _changed();
      if (mounted) _readRetry ??= Timer(_readBackoff.next(null), _readCheckins);
    } finally {
      _reading = false;
    }
  }

  Future<void> _stop() async {
    final ok = await confirmDialog(
      context,
      title: tr('Stop the weekly check-in?'),
      message: tr("{0} won't be asked for a check-in each week. Check-ins already sent stay.", [widget.name]),
      confirmLabel: tr('Stop asking'),
    );
    if (!ok || !mounted) return;
    await _controller.requestCheckin(_clientUid, stopRepeat: true);
  }

  void _open(PendingCheckin r) {
    Navigator.of(context).pushNamed(
      AppRoutes.coachCheckin,
      arguments: {'linkId': widget.client.link.id, 'checkinId': r.checkinId},
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final link = widget.client.link;
    final repeat = link.checkinRepeat;
    // Requests of an earlier generation of the link are not this coach's.
    final requests = [
      for (final r in _requests ?? const <PendingCheckin>[])
        if (!r.createdAt.isBefore(link.createdAt)) r,
    ];
    {
      {
        final shared = _sharedPhotos;
        return CustomScrollView(
          slivers: [
            SliverPadding(
              padding: const EdgeInsetsDirectional.fromSTEB(AppSpacing.lg, AppSpacing.md, AppSpacing.lg, 0),
              sliver: SliverList.list(
                children: [
                  PrimaryButton(
                    label: tr('Ask for a check-in'),
                    icon: Icons.fact_check_rounded,
                    onPressed: () => showAskCheckinSheet(context, widget.client),
                    wrap: true,
                  ),
                  if (repeat != null) ...[const SizedBox(height: AppSpacing.md), _repeat(context, repeat)],
                  if (_controller.error case final e?) ...[
                    const SizedBox(height: AppSpacing.sm),
                    InlineError(messageFor(e)),
                  ],
                  const SizedBox(height: AppSpacing.lg),
                  if (_requestsError != null && _requests == null)
                    Text(ClientCheckinsTab.errorLine(_requestsError!), style: TextStyle(color: p.textSecondary))
                  else if (_requests == null)
                    const Padding(
                      padding: EdgeInsetsDirectional.symmetric(vertical: AppSpacing.lg),
                      child: Center(child: CircularProgressIndicator.adaptive()),
                    )
                  else if (requests.isEmpty)
                    Text(tr("You haven't asked {0} for a check-in yet.", [widget.name]),
                        style: TextStyle(color: p.textSecondary))
                  else ...[
                    if (_readError case final e?) ...[
                      InlineError(ClientCheckinsTab.errorLine(e)),
                      Align(
                        alignment: AlignmentDirectional.centerStart,
                        child: TextButton(
                          key: ClientCheckinsTab.readAgainKey,
                          onPressed: _reading ? null : _readCheckins,
                          child: Text(tr('Try again')),
                        ),
                      ),
                    ],
                    for (final r in requests) _requestRow(context, r),
                  ],
                  const SizedBox(height: AppSpacing.lg),
                  Text(tr('Shared photos'), style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 17)),
                  const SizedBox(height: AppSpacing.sm),
                  if (shared == null && _photosError != null)
                    Text(ClientCheckinsTab.errorLine(_photosError!), style: TextStyle(color: p.textSecondary))
                  else if (shared == null)
                    const Padding(
                      padding: EdgeInsetsDirectional.symmetric(vertical: AppSpacing.lg),
                      child: Center(child: CircularProgressIndicator.adaptive()),
                    )
                  else if (shared.isEmpty)
                    Text(tr("{0} hasn't shared any photos.", [widget.name]), style: TextStyle(color: p.textSecondary)),
                ],
              ),
            ),
            if (shared != null && shared.isNotEmpty)
              SliverPadding(
                padding: const EdgeInsetsDirectional.fromSTEB(AppSpacing.lg, 0, AppSpacing.lg, AppSpacing.xl),
                sliver: SliverGrid.builder(
                  gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                    maxCrossAxisExtent: 140,
                    mainAxisSpacing: AppSpacing.sm,
                    crossAxisSpacing: AppSpacing.sm,
                    childAspectRatio: 0.75,
                  ),
                  itemCount: shared.length,
                  itemBuilder: (context, i) => SharedPhotoTile(
                    key: ValueKey(shared[i].id),
                    photo: shared[i],
                    images: _photoSource,
                    clientUid: _clientUid,
                  ),
                ),
              )
            else
              const SliverToBoxAdapter(child: SizedBox(height: AppSpacing.xl)),
          ],
        );
      }
    }
  }

  Widget _repeat(BuildContext context, CheckinRepeatInfo repeat) {
    final p = context.palette;
    return GlassPanel(
      radius: AppRadii.md,
      padding: const EdgeInsetsDirectional.all(AppSpacing.cardInset),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  tr('Every {0} at {1}', [weekdayName(repeat.weekday), minuteOfDayLabel(context, repeat.minute)]),
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
                // Whose clock that is (Ruling R8).
                Text(
                  repeatZoneLine(widget.name, clientTz: _validTz(widget.client.profile?.tz), coachTz: repeat.tz),
                  style: TextStyle(color: p.textSecondary, fontSize: 12.5),
                ),
                Text(
                  checkinPartsLine(repeat.parts),
                  style: TextStyle(color: p.textSecondary, fontSize: 12.5),
                ),
              ],
            ),
          ),
          TextButton(onPressed: _controller.busy ? null : _stop, child: Text(tr('Stop'))),
        ],
      ),
    );
  }

  Widget _requestRow(BuildContext context, PendingCheckin r) {
    final p = context.palette;
    final answer = r.checkinId == null ? null : _checkins[r.checkinId];
    final status = switch (r.status) {
      'open' => tr('Waiting'),
      'answered' =>
        answer == null ? tr('Answered') : tr('Answered {0}', [shortDate(answer.submittedAt)]),
      'replaced' => tr('Replaced'),
      _ => '',
    };
    final openable = r.status == 'answered' && answer != null;
    return Padding(
      padding: const EdgeInsetsDirectional.only(bottom: AppSpacing.sm),
      child: GlassPanel(
        radius: AppRadii.md,
        padding: EdgeInsets.zero,
        child: InkWell(
          borderRadius: BorderRadius.circular(AppRadii.md),
          onTap: openable ? () => _open(r) : null,
          child: Padding(
            padding: const EdgeInsetsDirectional.all(AppSpacing.cardInset),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        tr('Asked {0}: {1}', [shortDate(r.createdAt), checkinPartsLine(r.parts)]),
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                      if (status.isNotEmpty) Text(status, style: TextStyle(color: p.textSecondary, fontSize: 12.5)),
                    ],
                  ),
                ),
                if (openable) Icon(Icons.chevron_right_rounded, color: p.textSecondary),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// One shared photo with its pose and date: its image from
/// [SharedPhotos.image], read once. The coach's check-in review shows them too.
class SharedPhotoTile extends StatefulWidget {
  const SharedPhotoTile({super.key, required this.photo, required this.images, required this.clientUid});

  final SharedPhoto photo;
  final SharedPhotos images;
  final String clientUid;

  @override
  State<SharedPhotoTile> createState() => _SharedPhotoTileState();
}

class _SharedPhotoTileState extends State<SharedPhotoTile> {
  late final Future<Uint8List> _image = widget.images.image(widget.clientUid, widget.photo.id);

  String get _caption {
    final date = shortDate(widget.photo.takenAt);
    return switch (widget.photo.pose) {
      null => date,
      final pose => tr('{0} · {1}', [poseName(pose), date]),
    };
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Semantics(
      label: _caption,
      image: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: ClipRRect(
              borderRadius: BorderRadius.circular(AppRadii.sm),
              child: FutureBuilder<Uint8List>(
                future: _image,
                builder: (context, snap) {
                  final bytes = snap.data;
                  if (bytes != null) {
                    return Image.memory(
                      bytes,
                      fit: BoxFit.cover,
                      gaplessPlayback: true,
                      errorBuilder: (_, _, _) => _placeholder(p, Icons.broken_image_outlined),
                    );
                  }
                  if (snap.hasError) return _placeholder(p, Icons.broken_image_outlined);
                  return _placeholder(p, null);
                },
              ),
            ),
          ),
          const SizedBox(height: AppSpacing.xs),
          Text(
            _caption,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(color: p.textSecondary, fontSize: 12),
          ),
        ],
      ),
    );
  }

  Widget _placeholder(AppPalette p, IconData? icon) => ColoredBox(
    color: p.textSecondary.withValues(alpha: 0.12),
    child: Center(child: icon == null ? const SizedBox.shrink() : Icon(icon, color: p.textSecondary)),
  );
}
