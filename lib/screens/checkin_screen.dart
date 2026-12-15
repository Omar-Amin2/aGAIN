import 'dart:async';

import 'package:clock/clock.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../app_routes.dart';
import '../l10n/l10n.dart';
import '../models/body_measurement.dart';
import '../models/checkin.dart';
import '../models/inbody_scan.dart';
import '../models/progress_photo.dart';
import '../services/cloud/checkin_requests.dart';
import '../services/cloud/coach_api.dart';
import '../services/cloud/coach_links.dart';
import '../services/cloud/network_watch.dart';
import '../services/cloud/photo_sharing.dart';
import '../services/photo_service.dart';
import '../state/account_controller.dart';
import '../state/body_store.dart';
import '../state/checkin_draft_store.dart';
import '../state/checkin_store.dart';
import '../state/client_coach_controller.dart';
import '../state/coach_gate.dart';
import '../state/coach_streams.dart';
import '../state/progress_photo_store.dart';
import '../state/settings_controller.dart';
import '../state/sync_controller.dart';
import '../theme/app_palette.dart';
import '../theme/app_theme.dart';
import '../theme/layout.dart';
import '../utils/units.dart';
import '../utils/validators.dart';
import '../widgets/buttons.dart';
import '../widgets/common.dart';
import '../widgets/glass.dart';
import '../widgets/pose_outline.dart';
import '../widgets/progress_photo_image.dart';
import '../widgets/progress_photo_picker.dart';
import 'inbody_scan_screen.dart';
import 'progress_photos_screen.dart' show explainPhotoFailure;

/// The client's answer to a check-in a coach asked for (spec §6): only the
/// parts asked, in order InBody, photos (front, side, back), weight, note,
/// then Send to Coach Karim.
///
/// What is filled in is kept as a draft (`CheckinDraftStore`) after every
/// change, so closing the screen or the app loses nothing, and an offline
/// Send keeps it. A photo taken or picked here is an ordinary progress photo,
/// tagged with the check-in and its pose, and shared with the coach on Send.
/// The weight and InBody sent here reach the coach even when they don't see
/// the client's other body data (Ruling R4(b)): the screen says so.
class CheckinScreen extends StatefulWidget {
  const CheckinScreen({super.key, required this.requestId});

  /// The request answered: `users/{client}/checkinRequests/{id}`.
  final String requestId;

  static const sendKey = ValueKey('checkin.send');
  static const closeKey = ValueKey('checkin.close');
  static const weightKey = ValueKey('checkin.weight');
  static const noteKey = ValueKey('checkin.note');
  static const scanKey = ValueKey('checkin.inbody.scan');
  static const typeKey = ValueKey('checkin.inbody.type');
  static ValueKey<String> takeKey(PhotoPose pose) => ValueKey('checkin.take.${pose.name}');
  static ValueKey<String> pickKey(PhotoPose pose) => ValueKey('checkin.pick.${pose.name}');
  static ValueKey<String> libraryKey(PhotoPose pose) => ValueKey('checkin.library.${pose.name}');
  static const shootKey = ValueKey('checkin.pose.shoot');

  /// The most characters of a note (the rules' too).
  static const maxNote = 1000;

  @override
  State<CheckinScreen> createState() => _CheckinScreenState();
}

class _CheckinScreenState extends State<CheckinScreen> {
  late final ClientCoachController _controller;
  late final CheckinDraftStore _drafts = context.read<CheckinDraftStore>();
  final _weight = TextEditingController();
  final _note = TextEditingController();

  /// The draft, once the account and the request are known; whose it is.
  CheckinDraft? _draft;
  String? _draftUid;

  /// The coach's link this screen may answer for: the signed-in account's
  /// own active link, while Coach is on and settled (null otherwise).
  String? _linkId;
  String? _weightError;

  /// A photo being taken or picked: one at a time.
  var _adding = false;

  @override
  void initState() {
    super.initState();
    final network = context.read<NetworkWatch?>();
    final account = context.read<AccountController>();
    final requests = context.read<CheckinRequests>();
    _controller = ClientCoachController(
      api: context.read<CoachApi>(),
      links: context.read<CoachLinks>(),
      account: context.read<AccountController>(),
      linkId: () => _linkId,
      syncNow: context.read<SyncController>().syncNow,
      otherPhoneBacksUp: () => context.read<SyncController>().status == BackupStatus.otherPhone,
      checkins: context.read<CheckinStore>(),
      drafts: _drafts,
      body: context.read<BodyStore>(),
      photoSharing: context.read<PhotoSharing?>(),
      isOnline: network?.isOnline,
      requestOpen: (id) {
        final uid = account.user?.uid;
        if (uid == null) throw const CoachApiException(CoachApiError.notYourLink);
        return requests.isOpen(uid, id);
      },
    );
  }

  @override
  void dispose() {
    _controller.dispose();
    _weight.dispose();
    _note.dispose();
    super.dispose();
  }

  WeightUnit get _unit => context.read<SettingsController>().bodyWeightUnit;

  /// [uid]'s draft for this request, made (and kept) when there is none or
  /// the one kept is another request's.
  void _loadDraft(String uid) {
    if (_draftUid == uid) return;
    var draft = _drafts.of(uid);
    if (draft == null || draft.requestId != widget.requestId) {
      draft = CheckinDraft.start(widget.requestId);
      unawaited(_drafts.save(uid, draft));
    }
    final reload = _draftUid != null;
    _draft = draft;
    _draftUid = uid;
    _weightError = null;
    void fill() {
      final kg = draft!.weightKg;
      _weight.text = kg == null ? '' : formatNumber(MeasurementKind.weight.toDisplay(kg, _unit));
      _note.text = draft.note ?? '';
    }

    // Called from build: fields already on screen take their text after it.
    if (reload) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _draftUid == uid) fill();
      });
    } else {
      fill();
    }
  }

  void _change(CheckinDraft Function(CheckinDraft d) edit) {
    final draft = _draft, uid = _draftUid;
    if (draft == null || uid == null) return;
    setState(() => _draft = edit(draft));
    unawaited(_drafts.save(uid, _draft!));
  }

  void _weightChanged(String text) {
    final trimmed = text.trim();
    double? kg;
    String? error;
    if (trimmed.isNotEmpty) {
      final shown = Validators.parseDouble(trimmed);
      if (shown == null) {
        error = tr('Enter a number');
      } else if (shown <= 0) {
        error = tr('Must be above 0');
      } else {
        final stored = MeasurementKind.weight.fromDisplay(shown, _unit);
        if (MeasurementKind.weight.accepts(stored)) {
          kg = stored;
        } else {
          error = tr('Too high for {0}', [MeasurementKind.weight.label.toLowerCase()]);
        }
      }
    }
    _weightError = error;
    _change((d) => d.copyWith(weightKg: () => kg));
  }

  void _noteChanged(String text) => _change((d) => d.copyWith(note: () => text.trim().isEmpty ? null : text));

  Future<void> _inBody({required bool scan, required bool asksWeight}) async {
    // A weight typed here is already in the scan's weight row, and the
    // scan's weight fills this one: it is entered once.
    final typed = _draft?.weightKg;
    final saved = scan
        ? await scanInBodySheet(context, forCheckin: true, initialWeightKg: typed)
        : await typeInBodyScan(context, forCheckin: true, initialWeightKg: typed);
    if (saved == null || !mounted) return;
    final weight = saved.valueOf(MeasurementKind.weight);
    if (weight != null && asksWeight) {
      _weight.text = formatNumber(MeasurementKind.weight.toDisplay(weight, _unit));
      _weightError = null;
      _change((d) => d.copyWith(scanId: () => saved.id, weightKg: () => weight));
    } else {
      _change((d) => d.copyWith(scanId: () => saved.id));
    }
  }

  /// The pose sheet, with its outline, then the camera; the new photo goes
  /// into the gallery tagged with this check-in and [pose].
  Future<void> _take(PhotoPose pose) async {
    final draft = _draft;
    if (draft == null || _adding) return;
    final store = context.read<ProgressPhotoStore>();
    final photos = context.read<PhotoService>();
    final go = await showGlassSheet<bool>(context, builder: (context) => _PoseSheet(pose: pose));
    if (go != true || !mounted) return;
    setState(() => _adding = true);
    try {
      final shot = await photos.takeProgressPhoto();
      if (shot == null || !mounted) return;
      final added = await store.add([shot.path], takenAt: clock.now(), checkinId: draft.checkinId, pose: pose);
      if (!mounted) return;
      await _place(store, pose, added.single.id);
    } on PhotoException catch (e) {
      if (mounted) await explainPhotoFailure(context, e.failure);
    } catch (e) {
      debugPrint('Check-in: adding a photo failed: $e');
      if (mounted) showSnack(context, tr("Couldn't add the photo. Try again."));
    } finally {
      if (mounted) setState(() => _adding = false);
    }
  }

  /// A photo from the phone's library (a shot taken earlier, or one the lifter
  /// was sent), added to the Progress photos gallery tagged as [_take]'s is.
  /// It is dated now, like the check-in it joins.
  Future<void> _choose(PhotoPose pose) async {
    final draft = _draft;
    if (draft == null || _adding) return;
    final store = context.read<ProgressPhotoStore>();
    final photos = context.read<PhotoService>();
    setState(() => _adding = true);
    try {
      final shot = await photos.chooseProgressPhoto();
      if (shot == null || !mounted) return;
      final added = await store.add([shot.path], takenAt: clock.now(), checkinId: draft.checkinId, pose: pose);
      if (!mounted) return;
      await _place(store, pose, added.single.id);
    } on PhotoException catch (e) {
      if (mounted) await explainPhotoFailure(context, e.failure);
    } catch (e) {
      debugPrint('Check-in: adding a library photo failed: $e');
      if (mounted) showSnack(context, tr("Couldn't add the photo. Try again."));
    } finally {
      if (mounted) setState(() => _adding = false);
    }
  }

  /// A photo from the Progress photos gallery, tagged as [take]'s is.
  Future<void> _pick(PhotoPose pose) async {
    final draft = _draft;
    if (draft == null || _adding) return;
    final store = context.read<ProgressPhotoStore>();
    final photo = await pickProgressPhoto(context);
    if (photo == null || !mounted) return;
    setState(() => _adding = true);
    try {
      await store.tag(photo.id, checkinId: draft.checkinId, pose: pose);
      if (!mounted) return;
      await _place(store, pose, photo.id);
    } catch (e) {
      debugPrint('Check-in: tagging a photo failed: $e');
      if (mounted) showSnack(context, tr("Couldn't add the photo. Try again."));
    } finally {
      if (mounted) setState(() => _adding = false);
    }
  }

  /// [id] as [pose]'s photo: the photo it replaces leaves the check-in (its
  /// tags cleared; it stays in the gallery), and [id] leaves any other pose.
  Future<void> _place(ProgressPhotoStore store, PhotoPose pose, String id) async {
    final draft = _draft;
    if (draft == null) return;
    final replaced = draft.photoIds[pose];
    _change((d) => d.copyWith(photoIds: {
          for (final e in d.photoIds.entries)
            if (e.key != pose && e.value != id) e.key: e.value,
          pose: id,
        }));
    if (replaced != null && replaced != id) await store.untag(replaced, checkinId: draft.checkinId);
  }

  /// [draft]'s photos that are still in the gallery, by pose.
  Map<PhotoPose, ProgressPhoto> _photos(CheckinDraft draft, ProgressPhotoStore store) => {
        for (final MapEntry(key: pose, value: id) in draft.photoIds.entries) pose: ?store.find(id),
      };

  /// Whether every part [request] asks for has a value: the photos, one pose.
  bool _ready(PendingCheckin request, CheckinDraft draft, Map<PhotoPose, ProgressPhoto> photos, InBodyScan? scan) =>
      request.parts.every((part) => switch (part) {
            CheckinPart.inbody => scan != null,
            CheckinPart.photos => photos.isNotEmpty,
            CheckinPart.weight => draft.weightKg != null && _weightError == null,
            CheckinPart.note => (draft.note ?? '').trim().isNotEmpty,
          });

  /// Back where it was opened from; Home when a notification opened it
  /// with nothing underneath.
  void _close() {
    final nav = Navigator.of(context);
    if (nav.canPop()) {
      nav.pop();
    } else {
      unawaited(nav.pushReplacementNamed(AppRoutes.home));
    }
  }

  Future<void> _send(PendingCheckin request, CheckinDraft draft, Map<PhotoPose, ProgressPhoto> photos) async {
    FocusScope.of(context).unfocus();
    final nav = Navigator.of(context);
    final messenger = ScaffoldMessenger.of(context);
    // Only the photos still in the gallery go.
    final sent = draft.copyWith(photoIds: {for (final e in photos.entries) e.key: e.value.id});
    if (!await _controller.submitCheckin(request, sent)) return;
    final name = request.coachName.trim();
    nav.pop();
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(
        content: Text(name.isEmpty ? tr('Sent. Your coach will see it shortly.') : tr('Sent. Coach {0} will see it shortly.', [name])),
      ));
  }

  @override
  Widget build(BuildContext context) {
    final account = context.watch<AccountController>();
    final gate = context.watch<CoachGate>();
    final coach = context.watch<MyCoach>();
    final open = context.watch<List<PendingCheckin>?>();
    final checkins = context.watch<CheckinStore>();
    final body = context.watch<BodyStore>();
    final store = context.read<ProgressPhotoStore>();
    final uid = account.user?.uid;
    // Answers only for a settled gate and this account's own coach (never a
    // stream's answer about the account before).
    _linkId = gate.settled && gate.enabled && uid != null && coach is HasCoach && coach.link.clientUid == uid
        ? coach.link.id
        : null;
    final loading = uid == null || open == null || coach is MyCoachLoading || coach is MyCoachError;
    // Answerable only while this account's coach is the request's.
    final request = coach is HasCoach && coach.link.clientUid == uid
        ? open?.where((r) => r.id == widget.requestId && r.linkId == coach.link.id).firstOrNull
        : null;
    final answered = checkins.forRequest(widget.requestId) != null;
    if (!loading && request != null && !answered) _loadDraft(uid);
    final name = request?.coachName.trim() ?? '';

    return ListenableBuilder(
      listenable: Listenable.merge([_controller, store.listenable()]),
      builder: (context, _) {
        final draft = _draft;
        final busy = _controller.busy;
        Widget? bottom;
        List<Widget> children;
        if (loading) {
          children = const [
            Padding(
              padding: EdgeInsetsDirectional.only(top: AppSpacing.xxl),
              child: Center(child: CircularProgressIndicator.adaptive()),
            ),
          ];
        } else if (answered && !busy) {
          children = [GlassPanel(child: Text(messageFor(CoachApiError.checkinAnswered)))];
        } else if (request == null || draft == null) {
          children = [GlassPanel(child: Text(tr("This check-in isn't open any more.")))];
          // Not while its draft loads: only when there is nothing to answer.
          if (request == null) {
            bottom = Padding(
              padding: const EdgeInsetsDirectional.fromSTEB(AppSpacing.lg, AppSpacing.sm, AppSpacing.lg, AppSpacing.md),
              child: PrimaryButton(key: CheckinScreen.closeKey, label: tr('Close'), wrap: true, onPressed: _close),
            );
          }
        } else {
          final photos = _photos(draft, store);
          final scanId = draft.scanId;
          final scan = scanId == null ? null : body.scan(scanId);
          final error = _controller.error;
          final ready = _ready(request, draft, photos, scan) && _linkId == request.linkId;
          children = _parts(context, request, draft, photos, scan, coach as HasCoach, busy);
          bottom = Padding(
            padding: const EdgeInsetsDirectional.fromSTEB(AppSpacing.lg, AppSpacing.sm, AppSpacing.lg, AppSpacing.md),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (error != null) ...[InlineError(messageFor(error)), const SizedBox(height: AppSpacing.sm)],
                PrimaryButton(
                  key: CheckinScreen.sendKey,
                  label: name.isEmpty ? tr('Send to your coach') : tr('Send to Coach {0}', [name]),
                  loading: busy,
                  wrap: true,
                  onPressed: ready && !busy && !_adding ? () => _send(request, draft, photos) : null,
                ),
              ],
            ),
          );
        }
        return GlassScaffold(
          maxWidth: kFormMaxWidth,
          appBar: AppBar(title: Text(name.isEmpty ? tr('Check-in') : tr('Check-in for Coach {0}', [name]))),
          bottom: bottom,
          // A short form: built whole, so every part is there to scroll to.
          body: SingleChildScrollView(
            padding: const EdgeInsetsDirectional.fromSTEB(AppSpacing.lg, AppSpacing.sm, AppSpacing.lg, AppSpacing.xl),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: children),
          ),
        );
      },
    );
  }

  List<Widget> _parts(
    BuildContext context,
    PendingCheckin request,
    CheckinDraft draft,
    Map<PhotoPose, ProgressPhoto> photos,
    InBodyScan? scan,
    HasCoach coach,
    bool busy,
  ) {
    final p = context.palette;
    final parts = request.parts;
    final account = context.read<AccountController>();
    final bodyData = parts.contains(CheckinPart.weight) || parts.contains(CheckinPart.inbody);
    final secondary = TextStyle(color: p.textSecondary);
    final enabled = !busy && !_adding;
    Widget title(String text) => Padding(
          padding: const EdgeInsetsDirectional.only(bottom: AppSpacing.sm),
          child: Text(text, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
        );
    return [
      Text(tr('Your coach sees what you send here, and these photos in your gallery as shared.'), style: secondary),
      if (bodyData) ...[
        const SizedBox(height: AppSpacing.sm),
        // Ruling R4(b): a check-in's weight and InBody reach the coach even
        // with body data off on the link.
        if (!coach.link.shareBody)
          Text(tr("The weight and InBody you send here go to your coach, though they don't see your other body data."),
              style: secondary),
        if (!(account.consent?.includesBodyData ?? false)) ...[
          const SizedBox(height: AppSpacing.sm),
          Text(tr('Sending your weight or InBody stores it in your cloud backup so your coach can see it.'),
              style: secondary),
        ],
      ],
      if (parts.contains(CheckinPart.inbody)) ...[
        const SizedBox(height: AppSpacing.md),
        GlassPanel(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              title(tr('InBody')),
              if (scan != null) ...[
                Text(tr('Scan saved: {0}', [plural(scan.values.length, 'value')])),
                Text(DateFormat.yMMMd().add_jm().format(scan.measuredAt), style: secondary),
                const SizedBox(height: AppSpacing.sm),
              ],
              Wrap(
                spacing: AppSpacing.sm,
                runSpacing: AppSpacing.sm,
                children: [
                  GlassButton(
                    key: CheckinScreen.scanKey,
                    label: tr('Scan a sheet'),
                    icon: Icons.document_scanner_outlined,
                    onPressed: enabled ? () => _inBody(scan: true, asksWeight: parts.contains(CheckinPart.weight)) : null,
                  ),
                  GlassButton(
                    key: CheckinScreen.typeKey,
                    label: tr('Type it in'),
                    icon: Icons.keyboard_outlined,
                    onPressed: enabled ? () => _inBody(scan: false, asksWeight: parts.contains(CheckinPart.weight)) : null,
                  ),
                ],
              ),
            ],
          ),
        ),
      ],
      if (parts.contains(CheckinPart.photos)) ...[
        const SizedBox(height: AppSpacing.md),
        GlassPanel(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              title(tr('Photos')),
              for (final pose in PhotoPose.values) ...[
                _PoseRow(
                  pose: pose,
                  photo: photos[pose],
                  onTake: enabled ? () => _take(pose) : null,
                  onPick: enabled ? () => _pick(pose) : null,
                  onChoose: enabled ? () => _choose(pose) : null,
                ),
                if (pose != PhotoPose.values.last) const SizedBox(height: AppSpacing.md),
              ],
            ],
          ),
        ),
      ],
      if (parts.contains(CheckinPart.weight)) ...[
        const SizedBox(height: AppSpacing.md),
        TextField(
          key: CheckinScreen.weightKey,
          controller: _weight,
          enabled: !busy,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.,]'))],
          onChanged: _weightChanged,
          decoration: InputDecoration(
            labelText: tr('Weight'),
            suffixText: MeasurementKind.weight.displayUnit(_unit),
            errorText: _weightError,
          ),
        ),
      ],
      if (parts.contains(CheckinPart.note)) ...[
        const SizedBox(height: AppSpacing.md),
        TextField(
          key: CheckinScreen.noteKey,
          controller: _note,
          enabled: !busy,
          minLines: 2,
          maxLines: 6,
          maxLength: CheckinScreen.maxNote,
          textCapitalization: TextCapitalization.sentences,
          onChanged: _noteChanged,
          decoration: InputDecoration(labelText: tr('Note')),
        ),
      ],
    ];
  }
}

/// One pose: its photo, or "No back photo", with Take and From your photos.
class _PoseRow extends StatelessWidget {
  const _PoseRow({required this.pose, required this.photo, required this.onTake, required this.onPick, required this.onChoose});

  final PhotoPose pose;
  final ProgressPhoto? photo;
  final VoidCallback? onTake, onPick, onChoose;

  String get _none => poseMissing(pose);

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final photo = this.photo;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            SizedBox(
              width: 56,
              height: 72,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(AppRadii.sm),
                child: photo == null
                    ? ColoredBox(color: p.glassFillStrong, child: Icon(Icons.person_outline, color: p.textSecondary))
                    : ProgressPhotoImage(photo: photo, cacheWidth: 168),
              ),
            ),
            const SizedBox(width: AppSpacing.md),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(poseName(pose), style: const TextStyle(fontWeight: FontWeight.w600)),
                  if (photo == null) Text(_none, style: TextStyle(color: p.textSecondary)),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: AppSpacing.sm),
        Wrap(
          spacing: AppSpacing.sm,
          runSpacing: AppSpacing.sm,
          children: [
            GlassButton(key: CheckinScreen.takeKey(pose), label: tr('Take'), icon: Icons.photo_camera_outlined, onPressed: onTake),
            GlassButton(
              key: CheckinScreen.pickKey(pose),
              label: tr('From your photos'),
              icon: Icons.photo_library_outlined,
              onPressed: onPick,
            ),
            GlassButton(
              key: CheckinScreen.libraryKey(pose),
              label: tr('Choose from library'),
              icon: Icons.photo_outlined,
              onPressed: onChoose,
            ),
          ],
        ),
      ],
    );
  }
}

/// Before the camera: how to stand for [pose], with its outline.
class _PoseSheet extends StatelessWidget {
  const _PoseSheet({required this.pose});

  final PhotoPose pose;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    return SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(poseName(pose), style: t.titleLarge),
          const SizedBox(height: AppSpacing.md),
          Center(child: PoseOutline(pose: pose)),
          const SizedBox(height: AppSpacing.md),
          Text(poseHowTo(pose), style: const TextStyle(fontWeight: FontWeight.w600)),
          const SizedBox(height: AppSpacing.xs),
          Text(poseTips, style: TextStyle(color: context.palette.textSecondary)),
          const SizedBox(height: AppSpacing.lg),
          PrimaryButton(
            key: CheckinScreen.shootKey,
            label: tr('Take a photo'),
            icon: Icons.photo_camera_outlined,
            wrap: true,
            onPressed: () => Navigator.of(context).pop(true),
          ),
        ],
      ),
    );
  }
}
