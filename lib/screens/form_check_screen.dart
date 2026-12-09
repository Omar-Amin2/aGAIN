import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:video_player/video_player.dart';

import '../app_routes.dart';
import '../l10n/l10n.dart';
import '../models/exercise.dart';
import '../models/form_check.dart';
import '../services/cloud/form_check_api.dart';
import '../services/cloud/mcp_pairing.dart';
import '../services/form_video_service.dart';
import '../services/live_activity_service.dart';
import '../state/account_controller.dart';
import '../state/library_store.dart';
import '../theme/app_palette.dart';
import '../theme/app_theme.dart';
import '../widgets/adaptive.dart';
import '../widgets/buttons.dart';
import '../widgets/common.dart';
import '../widgets/glass.dart';
import 'account_screen.dart';

enum _FormCheckStage { idle, preparing, reviewing }

class _FormErrorState {
  const _FormErrorState({
    required this.message,
    this.icon = Icons.error_outline_rounded,
    this.actionLabel,
    this.onAction,
  });

  final String message;
  final IconData icon;
  final String? actionLabel;
  final VoidCallback? onAction;
}

/// Two-step AI form critique screen:
/// 1. Record or pick & compress a clip so the lifter can preview it immediately.
/// 2. Tap Analyze form to send it to `/api/form/check` (cancelable) and inspect
///    timestamped checkpoints against the player.
class FormCheckScreen extends StatefulWidget {
  const FormCheckScreen({super.key, required this.exerciseId});

  factory FormCheckScreen.fromArguments(Map<Object?, Object?> args) =>
      FormCheckScreen(exerciseId: args['exerciseId'] as String? ?? '');

  static Future<void> open(BuildContext context, Exercise exercise) =>
      Navigator.of(context).pushNamed(
        AppRoutes.formCheck,
        arguments: {'exerciseId': exercise.id},
      );

  final String exerciseId;

  @override
  State<FormCheckScreen> createState() => _FormCheckScreenState();
}

class _FormCheckScreenState extends State<FormCheckScreen> {
  _FormCheckStage _stage = _FormCheckStage.idle;
  double _prepProgress = 0;
  _FormErrorState? _error;
  PreparedFormVideo? _clip;
  FormCritique? _critique;
  int? _remainingToday;
  int? _remainingMonth;
  FormCheckCancelToken? _cancelToken;
  VideoPlayerController? _player;
  bool _playerReady = false;

  @override
  void dispose() {
    _cancelToken?.cancel();
    unawaited(_player?.dispose());
    super.dispose();
  }

  Future<void> _pickVideo({required bool camera}) async {
    if (_stage != _FormCheckStage.idle) return;
    final videoService = context.read<FormVideoService>();

    setState(() {
      _stage = _FormCheckStage.preparing;
      _prepProgress = 0;
      _error = null;
    });

    void onProgress(double progress) {
      if (!mounted) return;
      if ((progress - _prepProgress).abs() >= 0.03 || progress >= 1) {
        setState(() => _prepProgress = progress);
      }
    }

    final PreparedFormVideo? clip;
    try {
      clip = camera
          ? await videoService.recordVideo(onProgress: onProgress)
          : await videoService.pickFromLibrary(onProgress: onProgress);
    } on FormVideoException catch (e) {
      if (!mounted) return;
      setState(() {
        _stage = _FormCheckStage.idle;
        _error = _videoError(e.failure);
      });
      return;
    }

    if (!mounted) return;
    if (clip == null) {
      setState(() => _stage = _FormCheckStage.idle);
      return;
    }

    _clip = clip;
    _critique = null;
    await _initPlayer(clip.path);
    if (!mounted) return;
    setState(() => _stage = _FormCheckStage.idle);
  }

  Future<void> _analyzeClip(Exercise exercise) async {
    final clip = _clip;
    if (clip == null || _stage != _FormCheckStage.idle) return;
    final api = context.read<FormCheckApi>();
    final locale = L10n.isArabic ? 'ar' : 'en';
    final token = FormCheckCancelToken();
    _cancelToken = token;

    // Pause local playback while uploading so decoding does not compete for CPU.
    if (_player != null && _playerReady && _player!.value.isPlaying) {
      await _player!.pause();
    }
    if (!mounted) return;

    setState(() {
      _stage = _FormCheckStage.reviewing;
      _error = null;
    });

    try {
      final critique = await api.checkForm(
        videoBytes: clip.bytes,
        durationSec: clip.durationSec,
        exercise: exercise,
        locale: locale,
        cancelToken: token,
      );
      if (!mounted) return;
      setState(() {
        _stage = _FormCheckStage.idle;
        _cancelToken = null;
        _critique = critique;
        if (critique.remainingToday != null) _remainingToday = critique.remainingToday;
        if (critique.remainingMonth != null) _remainingMonth = critique.remainingMonth;
      });
    } on FormCheckApiException catch (e) {
      if (!mounted) return;
      if (e.error == FormCheckApiError.cancelled) {
        setState(() {
          _stage = _FormCheckStage.idle;
          _cancelToken = null;
        });
        return;
      }
      setState(() {
        _stage = _FormCheckStage.idle;
        _cancelToken = null;
        if (e.error == FormCheckApiError.dailyLimitReached) _remainingToday = 0;
        if (e.error == FormCheckApiError.monthlyLimitReached) _remainingMonth = 0;
        _error = _apiError(e.error, exercise);
      });
    }
  }

  void _cancelReview() {
    _cancelToken?.cancel();
  }

  Future<void> _initPlayer(String path) async {
    final previous = _player;
    _player = null;
    _playerReady = false;
    if (previous != null) unawaited(previous.dispose());

    final controller = VideoPlayerController.file(
      File(path),
      videoPlayerOptions: VideoPlayerOptions(mixWithOthers: true),
    );
    _player = controller;
    try {
      await controller.setLooping(true);
      await controller.initialize();
      if (!mounted || !identical(_player, controller)) {
        unawaited(controller.dispose());
        return;
      }
      setState(() => _playerReady = true);
    } catch (e) {
      debugPrint('FormCheckScreen player init failed: $e');
      if (identical(_player, controller)) {
        _player = null;
        unawaited(controller.dispose());
      }
    }
  }

  Future<void> _seekTo(double timestampSec) async {
    final controller = _player;
    if (controller == null || !_playerReady) return;
    final target = Duration(milliseconds: (timestampSec * 1000).round());
    await controller.seekTo(target);
    await controller.play();
  }

  Future<void> _togglePlayback() async {
    final controller = _player;
    if (controller == null || !_playerReady) return;
    if (controller.value.isPlaying) {
      await controller.pause();
    } else {
      await controller.play();
    }
  }

  _FormErrorState _videoError(FormVideoFailure failure) {
    final iosSettings =
        failure == FormVideoFailure.cameraDenied && AppPlatform.isIOS ? context.read<LiveActivityService?>() : null;
    return switch (failure) {
      FormVideoFailure.cameraDenied => _FormErrorState(
          message: tr('Camera access is off. Allow camera access in your phone\'s Settings to record a clip.'),
          icon: Icons.videocam_off_outlined,
          actionLabel: iosSettings != null ? tr('Open settings') : null,
          onAction: iosSettings != null ? () => unawaited(iosSettings.openSettings()) : null,
        ),
      FormVideoFailure.cameraUnavailable => _FormErrorState(
          message: tr('This device has no usable camera. Pick a video from your library instead.'),
          icon: Icons.videocam_off_outlined,
          actionLabel: tr('Pick video from library'),
          onAction: () => _pickVideo(camera: false),
        ),
      FormVideoFailure.cameraRestricted => _FormErrorState(
          message: tr('Camera access is restricted on this phone. Pick a video from your library instead.'),
          icon: Icons.videocam_off_outlined,
          actionLabel: tr('Pick video from library'),
          onAction: () => _pickVideo(camera: false),
        ),
      FormVideoFailure.libraryDenied => _FormErrorState(
          message: tr('Photo library access is off. Allow access in your phone\'s Settings to pick a video.'),
        ),
      FormVideoFailure.videoTooLong => _FormErrorState(
          message: tr('That clip is longer than 30 seconds. Trim it to 30 seconds or less and try again.'),
          actionLabel: tr('Choose another video'),
          onAction: () => _pickVideo(camera: false),
        ),
      FormVideoFailure.videoTooLarge => _FormErrorState(
          message: tr('That clip is still over 12 MB after compression. Try a shorter clip.'),
          actionLabel: tr('Choose another video'),
          onAction: () => _pickVideo(camera: false),
        ),
      FormVideoFailure.unsupported => _FormErrorState(
          message: tr('Couldn\'t read that video. Please choose another MP4 or MOV clip.'),
          actionLabel: tr('Choose another video'),
          onAction: () => _pickVideo(camera: false),
        ),
      FormVideoFailure.cancelled || FormVideoFailure.failed => _FormErrorState(
          message: tr('Couldn\'t prepare the video. Please try again.'),
        ),
    };
  }

  _FormErrorState _apiError(FormCheckApiError error, Exercise exercise) => switch (error) {
        FormCheckApiError.signedOut => _FormErrorState(
            message: tr('Sign in in Settings › Account to check your form.'),
            icon: Icons.person_outline_rounded,
            actionLabel: tr('Sign in'),
            onAction: () => unawaited(AccountScreen.push(context)),
          ),
        FormCheckApiError.dailyLimitReached => _FormErrorState(
            message: tr('You\'ve reached today\'s form check limit. Come back tomorrow (UTC).'),
            icon: Icons.hourglass_empty_rounded,
          ),
        FormCheckApiError.monthlyLimitReached => _FormErrorState(
            message: tr('You\'ve reached this month\'s form check limit. It resets on the 1st (UTC).'),
            icon: Icons.hourglass_empty_rounded,
          ),
        FormCheckApiError.offline => _FormErrorState(
            message: tr('Couldn\'t reach the server. Check your connection and try again.'),
            icon: Icons.wifi_off_rounded,
            actionLabel: tr('Try again'),
            onAction: () => _analyzeClip(exercise),
          ),
        FormCheckApiError.timedOut => _FormErrorState(
            message: tr('Form check took too long. Try again or use a shorter clip.'),
            icon: Icons.timer_off_outlined,
            actionLabel: tr('Try again'),
            onAction: () => _analyzeClip(exercise),
          ),
        FormCheckApiError.refused => _FormErrorState(
            message: tr('Couldn\'t review that video. Make sure the clip clearly shows your exercise.'),
            actionLabel: tr('Choose another video'),
            onAction: () => _pickVideo(camera: false),
          ),
        FormCheckApiError.wrongExercise => _FormErrorState(
            message: tr('That clip shows a different exercise. Choose a clip of this lift.'),
            actionLabel: tr('Choose another video'),
            onAction: () => _pickVideo(camera: false),
          ),
        FormCheckApiError.formCheckOff => _FormErrorState(
            message: tr('Form check isn\'t turned on yet.'),
          ),
        FormCheckApiError.videoTooLong => _FormErrorState(
            message: tr('That clip is longer than 30 seconds. Trim it to 30 seconds or less and try again.'),
            actionLabel: tr('Choose another video'),
            onAction: () => _pickVideo(camera: false),
          ),
        FormCheckApiError.videoTooLarge => _FormErrorState(
            message: tr('That clip is still over 12 MB after compression. Try a shorter clip.'),
            actionLabel: tr('Choose another video'),
            onAction: () => _pickVideo(camera: false),
          ),
        FormCheckApiError.notAVideo => _FormErrorState(
            message: tr('Couldn\'t read that video. Please choose another MP4 or MOV clip.'),
            actionLabel: tr('Choose another video'),
            onAction: () => _pickVideo(camera: false),
          ),
        FormCheckApiError.cancelled || FormCheckApiError.server => _FormErrorState(
            message: tr('Couldn\'t check your form right now. Please try again.'),
            actionLabel: _clip != null ? tr('Try again') : null,
            onAction: _clip != null ? () => _analyzeClip(exercise) : null,
          ),
      };

  static String _formatTimestamp(double sec) {
    final total = sec.round().clamp(0, 3599);
    final mins = total ~/ 60;
    final rem = (total % 60).toString().padLeft(2, '0');
    return ltrIsolate('$mins:$rem');
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final exercise = context.select<LibraryStore, Exercise?>((l) => l.find(widget.exerciseId));
    if (exercise == null) {
      return GlassScaffold(
        appBar: AppBar(title: Text(tr('Check my form'))),
        body: Center(child: Text(tr('This exercise is no longer in your library.'))),
      );
    }

    final account = context.watch<AccountController?>();
    final needsSignIn =
        account != null && !account.isSignedIn && FormCheckApi.defaultOrigin == McpConnect.origin;
    final cameraSupported = context.read<FormVideoService>().cameraSupported;
    final busy = _stage != _FormCheckStage.idle;
    final clip = _clip;
    final critique = _critique;
    final prepLabel = _prepProgress > 0 && _prepProgress < 1
        ? '${tr('Preparing clip…')} ${ltrIsolate('${(_prepProgress * 100).round()}%')}'
        : tr('Preparing clip…');

    return GlassScaffold(
      appBar: AppBar(title: Text(tr('Check my form'))),
      body: ListView(
        padding: const EdgeInsetsDirectional.fromSTEB(
          AppSpacing.lg,
          AppSpacing.md,
          AppSpacing.lg,
          AppSpacing.xxl,
        ),
        children: [
          Row(
            children: [
              Expanded(
                child: Text(exercise.displayName, style: Theme.of(context).textTheme.titleLarge),
              ),
              if (_remainingToday != null || _remainingMonth != null) ...[
                const SizedBox(width: AppSpacing.sm),
                _QuotaPill(remainingToday: _remainingToday, remainingMonth: _remainingMonth),
              ],
            ],
          ),
          const SizedBox(height: AppSpacing.xs),
          Text(
            tr('Pick a 5–30 second clip of your set from your library, preview it, then tap Analyze form.'),
            style: context.secondaryText,
          ),
          if (needsSignIn) ...[
            const SizedBox(height: AppSpacing.md),
            _SignedOutNotice(onSignIn: () => unawaited(AccountScreen.push(context))),
          ],
          const SizedBox(height: AppSpacing.lg),
          if (busy)
            // Single status indicator while preparing or reviewing (no duplicate button spinner).
            // blur: false avoids BackdropFilter recompositing alongside video/progress animation.
            GlassPanel(
              blur: false,
              child: Row(
                children: [
                  SizedBox(
                    width: 22,
                    height: 22,
                    child: CircularProgressIndicator.adaptive(
                      strokeWidth: 2.4,
                      value: _stage == _FormCheckStage.preparing && _prepProgress > 0 && _prepProgress < 1
                          ? _prepProgress
                          : null,
                    ),
                  ),
                  const SizedBox(width: AppSpacing.md),
                  Expanded(
                    child: Text(
                      _stage == _FormCheckStage.preparing ? prepLabel : tr('Reviewing form…'),
                      style: TextStyle(color: p.textPrimary, fontWeight: FontWeight.w600),
                    ),
                  ),
                  if (_stage == _FormCheckStage.reviewing)
                    AdaptiveTextButton(
                      label: tr('Cancel'),
                      onPressed: _cancelReview,
                    ),
                ],
              ),
            )
          else if (clip == null) ...[
            if (cameraSupported) ...[
              PrimaryButton(
                label: tr('Record video'),
                icon: Icons.videocam_outlined,
                wrap: true,
                onPressed: () => _pickVideo(camera: true),
              ),
              const SizedBox(height: AppSpacing.sm),
              SizedBox(
                height: 48,
                width: double.infinity,
                child: OutlinedButton.icon(
                  onPressed: () => _pickVideo(camera: false),
                  icon: const Icon(Icons.video_library_outlined),
                  label: Text(tr('Pick video from library'), overflow: TextOverflow.ellipsis),
                ),
              ),
            ] else
              PrimaryButton(
                label: tr('Pick video from library'),
                icon: Icons.video_library_outlined,
                wrap: true,
                onPressed: () => _pickVideo(camera: false),
              ),
          ],
          if (_error != null) ...[
            const SizedBox(height: AppSpacing.lg),
            _FormErrorCard(error: _error!),
          ],
          if (_playerReady && _player != null) ...[
            const SizedBox(height: AppSpacing.lg),
            _VideoPreview(controller: _player!, onToggle: _togglePlayback),
          ],
          if (!busy && clip != null && critique == null) ...[
            const SizedBox(height: AppSpacing.lg),
            PrimaryButton(
              label: tr('Analyze form'),
              icon: Icons.auto_awesome_rounded,
              wrap: true,
              onPressed: needsSignIn
                  ? () => unawaited(AccountScreen.push(context))
                  : () => _analyzeClip(exercise),
            ),
            const SizedBox(height: AppSpacing.sm),
            Wrap(
              alignment: WrapAlignment.center,
              spacing: AppSpacing.md,
              children: [
                if (cameraSupported)
                  AdaptiveTextButton(
                    label: tr('Record again'),
                    onPressed: () => _pickVideo(camera: true),
                  ),
                AdaptiveTextButton(
                  label: tr('Choose another video'),
                  onPressed: () => _pickVideo(camera: false),
                ),
              ],
            ),
          ],
          if (critique != null) ...[
            const SizedBox(height: AppSpacing.lg),
            _CritiqueSummaryCard(critique: critique),
            if (critique.checkpoints.isNotEmpty) ...[
              SectionLabel(tr('Checkpoints')),
              for (final cp in critique.checkpoints) ...[
                _CheckpointTile(
                  checkpoint: cp,
                  formattedTime: _formatTimestamp(cp.timestampSec),
                  onTap: _playerReady ? () => _seekTo(cp.timestampSec) : null,
                ),
                const SizedBox(height: AppSpacing.sm),
              ],
            ],
            if (!busy) ...[
              const SizedBox(height: AppSpacing.md),
              Wrap(
                alignment: WrapAlignment.center,
                spacing: AppSpacing.md,
                children: [
                  if (cameraSupported)
                    AdaptiveTextButton(
                      label: tr('Record video'),
                      onPressed: () => _pickVideo(camera: true),
                    ),
                  AdaptiveTextButton(
                    label: tr('Choose another video'),
                    onPressed: () => _pickVideo(camera: false),
                  ),
                ],
              ),
            ],
          ],
          if (critique == null) ...[
            const SizedBox(height: AppSpacing.lg),
            const _FilmingTipsCard(),
          ],
          const SizedBox(height: AppSpacing.lg),
          Text(
            tr('Clips are analyzed using Google\'s Gemini free tier and are not saved on our servers. Form feedback is training guidance only, not medical advice.'),
            style: context.secondaryText.copyWith(fontSize: 12),
          ),
        ],
      ),
    );
  }
}

class _QuotaPill extends StatelessWidget {
  const _QuotaPill({required this.remainingToday, required this.remainingMonth});
  final int? remainingToday;
  final int? remainingMonth;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final useMonth = remainingMonth != null && (remainingToday == null || remainingMonth! < remainingToday!);
    final label = useMonth
        ? tr('{0} left this month', [ltrIsolate('$remainingMonth')])
        : tr('{0} left today', [ltrIsolate('$remainingToday')]);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: p.glassFill,
        borderRadius: BorderRadius.circular(AppRadii.pill),
        border: Border.all(color: p.glassBorder),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        child: Text(
          label,
          style: TextStyle(color: p.textSecondary, fontSize: 12, fontWeight: FontWeight.w600),
        ),
      ),
    );
  }
}

class _SignedOutNotice extends StatelessWidget {
  const _SignedOutNotice({required this.onSignIn});
  final VoidCallback onSignIn;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return GlassPanel(
      blur: false,
      child: Row(
        children: [
          Icon(Icons.person_outline_rounded, size: 22, color: p.accentText),
          const SizedBox(width: AppSpacing.md),
          Expanded(
            child: Text(
              tr('Sign in to analyze your form clips.'),
              style: TextStyle(color: p.textPrimary, fontSize: 14, fontWeight: FontWeight.w500),
            ),
          ),
          const SizedBox(width: AppSpacing.sm),
          AdaptiveTextButton(label: tr('Sign in'), onPressed: onSignIn),
        ],
      ),
    );
  }
}

class _FilmingTipsCard extends StatelessWidget {
  const _FilmingTipsCard();

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final tips = [
      tr('Film from a side or 45° angle so joints and depth are clear.'),
      tr('Keep your full body in frame for the whole set.'),
      tr('Aim for 5–25 seconds (30 seconds max).'),
    ];
    return GlassPanel(
      blur: false,
      radius: AppRadii.md,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(tr('Filming tips'), style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 15)),
          const SizedBox(height: AppSpacing.sm),
          for (final tip in tips)
            Padding(
              padding: const EdgeInsets.only(bottom: AppSpacing.xs),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding: const EdgeInsetsDirectional.only(top: 2, end: AppSpacing.sm),
                    child: Icon(Icons.check_rounded, size: 16, color: p.accentText),
                  ),
                  Expanded(child: Text(tip, style: context.secondaryText)),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

class _FormErrorCard extends StatelessWidget {
  const _FormErrorCard({required this.error});
  final _FormErrorState error;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return GlassPanel(
      blur: false,
      borderColor: p.dangerText.withValues(alpha: 0.45),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(error.icon, size: 20, color: p.dangerText),
              const SizedBox(width: AppSpacing.sm),
              Expanded(
                child: Text(
                  error.message,
                  style: TextStyle(color: p.dangerText, fontSize: 14, height: 1.35),
                ),
              ),
            ],
          ),
          if (error.actionLabel != null && error.onAction != null) ...[
            const SizedBox(height: AppSpacing.xs),
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: AdaptiveTextButton(
                label: error.actionLabel!,
                onPressed: error.onAction,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// Video surface isolated in its own [RepaintBoundary] so frame decoding never
/// triggers widget rebuilds or BackdropFilter passes on the rest of the page.
class _VideoPreview extends StatelessWidget {
  const _VideoPreview({required this.controller, required this.onToggle});
  final VideoPlayerController controller;
  final VoidCallback onToggle;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final ratio = controller.value.aspectRatio > 0 ? controller.value.aspectRatio : 16 / 9;
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxHeight: 320),
        child: AspectRatio(
          aspectRatio: ratio,
          child: Container(
            decoration: BoxDecoration(
              color: p.base,
              borderRadius: BorderRadius.circular(AppRadii.md),
              border: Border.all(color: p.glassBorder),
            ),
            clipBehavior: Clip.antiAlias,
            child: GestureDetector(
              onTap: onToggle,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  RepaintBoundary(child: VideoPlayer(controller)),
                  _PlayPauseOverlay(controller: controller),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Only rebuilds when [VideoPlayerValue.isPlaying] flips, ignoring per-frame
/// position ticks so playback stays smooth.
class _PlayPauseOverlay extends StatefulWidget {
  const _PlayPauseOverlay({required this.controller});
  final VideoPlayerController controller;

  @override
  State<_PlayPauseOverlay> createState() => _PlayPauseOverlayState();
}

class _PlayPauseOverlayState extends State<_PlayPauseOverlay> {
  late bool _playing = widget.controller.value.isPlaying;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_onValue);
  }

  @override
  void didUpdateWidget(_PlayPauseOverlay oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.controller, widget.controller)) {
      oldWidget.controller.removeListener(_onValue);
      _playing = widget.controller.value.isPlaying;
      widget.controller.addListener(_onValue);
    }
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onValue);
    super.dispose();
  }

  void _onValue() {
    final playing = widget.controller.value.isPlaying;
    if (playing != _playing && mounted) {
      setState(() => _playing = playing);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_playing) return const SizedBox.shrink();
    return const Center(
      child: DecoratedBox(
        decoration: BoxDecoration(color: Colors.black54, shape: BoxShape.circle),
        child: Padding(
          padding: EdgeInsets.all(AppSpacing.md),
          child: Icon(Icons.play_arrow_rounded, size: 32, color: PlateColors.white),
        ),
      ),
    );
  }
}

class _CritiqueSummaryCard extends StatelessWidget {
  const _CritiqueSummaryCard({required this.critique});
  final FormCritique critique;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return GlassPanel(
      blur: false,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            spacing: AppSpacing.sm,
            runSpacing: AppSpacing.xs,
            crossAxisAlignment: WrapCrossAlignment.center,
            alignment: WrapAlignment.spaceBetween,
            children: [
              Text(
                tr('Form score: {0}/10', [ltrIsolate('${critique.score}')]),
                style: AppType.title(22, color: p.textPrimary),
              ),
              DecoratedBox(
                decoration: BoxDecoration(
                  color: p.glassFill,
                  borderRadius: BorderRadius.circular(AppRadii.pill),
                  border: Border.all(color: p.glassBorder),
                ),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  child: Text(
                    critique.cameraAngle.label,
                    style: TextStyle(color: p.textSecondary, fontSize: 12, fontWeight: FontWeight.w600),
                  ),
                ),
              ),
            ],
          ),
          if (critique.angleNote.isNotEmpty) ...[
            const SizedBox(height: AppSpacing.xs),
            Text(critique.angleNote, style: context.secondaryText),
          ],
          const SizedBox(height: AppSpacing.md),
          Text(critique.summary, style: TextStyle(color: p.textPrimary, fontSize: 15, height: 1.4)),
          if (critique.topFix.isNotEmpty) ...[
            const SizedBox(height: AppSpacing.md),
            Container(
              padding: const EdgeInsets.all(AppSpacing.md),
              decoration: BoxDecoration(
                color: p.glassFill,
                borderRadius: BorderRadius.circular(AppRadii.sm),
                border: Border.all(color: p.glassBorder),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    tr('Top fix'),
                    style: TextStyle(color: p.accentText, fontSize: 13, fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(height: 2),
                  Text(critique.topFix, style: TextStyle(color: p.textPrimary, fontSize: 14, height: 1.35)),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _CheckpointTile extends StatelessWidget {
  const _CheckpointTile({
    required this.checkpoint,
    required this.formattedTime,
    required this.onTap,
  });

  final FormCheckpoint checkpoint;
  final String formattedTime;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final (icon, iconColor) = switch (checkpoint.status) {
      CheckpointStatus.good => (Icons.check_circle_outline_rounded, p.success),
      CheckpointStatus.needsWork => (Icons.error_outline_rounded, p.accentText),
      CheckpointStatus.unclear => (Icons.help_outline_rounded, p.textTertiary),
    };

    return GlassPanel(
      blur: false,
      padding: EdgeInsets.zero,
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          borderRadius: BorderRadius.circular(AppRadii.md),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(AppSpacing.md),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Icon(icon, size: 20, color: iconColor),
                    const SizedBox(width: AppSpacing.sm),
                    Expanded(
                      child: Text(
                        checkpoint.name,
                        style: TextStyle(color: p.textPrimary, fontWeight: FontWeight.w600, fontSize: 15),
                      ),
                    ),
                    const SizedBox(width: AppSpacing.sm),
                    DecoratedBox(
                      decoration: BoxDecoration(
                        color: p.glassFill,
                        borderRadius: BorderRadius.circular(AppRadii.pill),
                        border: Border.all(color: p.glassBorder),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                        child: Text(
                          formattedTime,
                          style: TextStyle(color: p.accentText, fontSize: 12, fontWeight: FontWeight.w700),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: AppSpacing.xs),
                Text(
                  checkpoint.note.isEmpty ? checkpoint.status.label : checkpoint.note,
                  style: TextStyle(color: p.textSecondary, fontSize: 14, height: 1.35),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
