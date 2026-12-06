import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:video_player/video_player.dart';

import '../models/exercise.dart';
import '../services/demo_media.dart';
import '../services/demo_service.dart';
import '../theme/app_palette.dart';
import '../theme/app_theme.dart';
import 'glass.dart';
import '../l10n/l10n.dart';

/// Whether [e] has a demo to play ([ExerciseDemo]): a licensed pack's
/// animation or video, or the dataset's frames ([DemoService.mediaFor]).
/// Without a [DemoService] (some tests), the frames.
bool hasDemoMedia(BuildContext context, Exercise e) =>
    Provider.of<DemoService?>(context, listen: false)?.mediaFor(e).isNotEmpty ?? e.demoImages.isNotEmpty;

/// Whether [e] has a how-to to show: a demo ([hasDemoMedia]) or its steps.
/// The exercise page's How to, and in a workout the card's "First time?
/// See how it's done" and its ⋮'s "See how it's done", go by it, so an
/// exercise only a pack covers is offered its demo everywhere.
bool hasHowTo(BuildContext context, Exercise e) => e.instructions.isNotEmpty || hasDemoMedia(context, e);

/// An exercise's demo, then the numbered steps in a collapsible "How to do
/// it" section, open when [instructionsExpanded].
///
/// The demo is whatever [DemoService.mediaFor] gives, tried in order: a
/// licensed pack's animation or video, then the dataset's start and end
/// frames looped like a GIF. It plays the first that is on the phone (the
/// app's bundle, or a file downloaded before); with none there it downloads
/// one, showing the start frame straight from the web meanwhile when it is
/// photos. A pack demo not downloaded yet comes down in the background
/// while the photos play, for next time. With Reduce Motion on, frames are
/// shown side by side and an animation or video waits on its first frame;
/// a tap pauses or plays (WCAG 2.2.2).
///
/// Without [showSteps] it is the demo alone: the exercise detail's Summary
/// leads with it (hevy-reference H18) until the exercise has sets, and
/// ends with it after; its How to has the steps.
///
/// Out of sight it stops: under `TickerMode(enabled: false)` (a tab of the
/// exercise page not shown, a route covered by another) the frames hold,
/// an animation holds its frame and a video pauses, each going on when it
/// is back in view.
class ExerciseDemo extends StatefulWidget {
  const ExerciseDemo({
    super.key,
    required this.exercise,
    this.instructionsExpanded = false,
    this.showSteps = true,
    this.bare = false,
    this.startPaused = false,
  });
  final Exercise exercise;

  /// Still on its first frame until tapped, with the play button over it:
  /// the workout's exercise screen (owner, Dec 2026), where a looping demo
  /// pulled the eye off the sets.
  final bool startPaused;

  /// The demo alone, filling its box edge to edge with no frame or
  /// rounding: the workout's exercise screen leads with it (workout-ui).
  final bool bare;

  /// Whether the steps start open (for exercises the lifter is new to).
  final bool instructionsExpanded;

  /// Whether the steps show under the frames.
  final bool showSteps;

  @override
  State<ExerciseDemo> createState() => _ExerciseDemoState();
}

class _ExerciseDemoState extends State<ExerciseDemo> {
  late DemoService _demos;

  /// What can play, in the order tried.
  List<DemoMedia> _options = const [];

  /// What plays: on the phone. Null while downloading, or offline.
  DemoMedia? _playing;

  /// With nothing on the phone: the first of [_options] that downloads,
  /// or null when none does (offline).
  Future<DemoMedia?>? _loading;

  Timer? _timer;
  int _frame = 0;
  late bool _paused = widget.startPaused;

  /// In view ([TickerMode]): the frames loop only then.
  bool _inView = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _inView = TickerMode.valuesOf(context).enabled;
    if (!_inView) {
      _timer?.cancel();
      _timer = null;
    }
  }

  void _load() {
    _demos = context.read<DemoService>();
    _options = _demos.mediaFor(widget.exercise);
    _playing = null;
    _loading = null;
    for (final m in _options) {
      if (_demos.isReady(m)) {
        _playing = m;
        break;
      }
    }
    if (_options.isEmpty) return;
    final playing = _playing;
    if (playing == null) {
      _loading = _downloadFirst();
    } else if (!identical(playing, _options.first)) {
      // The pack's demo isn't on the phone yet: the photos play now, and it
      // is there next time.
      unawaited(_demos.download(_options.first));
    }
  }

  Future<DemoMedia?> _downloadFirst() async {
    for (final m in _options) {
      if (await _demos.download(m)) return m;
    }
    return null;
  }

  void _retry() => setState(() {
    _timer?.cancel();
    _timer = null;
    _load();
  });

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  void _ensureLooping(int count, bool reduceMotion) {
    if (_timer != null || count < 2 || reduceMotion || !_inView) return;
    _timer = Timer.periodic(const Duration(milliseconds: 1100), (_) {
      if (mounted && !_paused) setState(() => _frame = (_frame + 1) % count);
    });
  }

  String get _label => tr('{0} demo', [widget.exercise.displayName]);

  String _frameLabel(int i, int count) {
    final name = widget.exercise.displayName;
    if (count == 1) return _label;
    if (i == 0) return tr('{0}, start position', [name]);
    if (i == count - 1) return tr('{0}, end position', [name]);
    return tr('{0}, step {1} of {2}', [name, i + 1, count]);
  }

  @override
  Widget build(BuildContext context) {
    final e = widget.exercise;
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final hasDemo = _options.isNotEmpty;
    // Bare: the demo fills the box it is given, nothing under it.
    if (widget.bare) return hasDemo ? _box(context, reduceMotion) : const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (hasDemo) _box(context, reduceMotion),
        if (widget.showSteps && e.instructions.isNotEmpty) ...[
          if (hasDemo) const SizedBox(height: AppSpacing.md),
          _HowTo(steps: e.displayInstructions, initiallyExpanded: widget.instructionsExpanded),
        ],
      ],
    );
  }

  Widget _box(BuildContext context, bool reduceMotion) {
    final p = context.palette;
    final bare = widget.bare;
    Widget framed(Widget child) => bare
        ? child
        : Container(
            decoration: BoxDecoration(
              color: p.base,
              borderRadius: BorderRadius.circular(AppRadii.md),
              border: Border.all(color: p.glassBorder),
            ),
            clipBehavior: Clip.antiAlias,
            child: child,
          );
    Widget sized(DemoMedia media, Widget child) {
      if (bare) {
        final credit = media.fromPack ? _demos.pack.credit : null;
        return Stack(
          fit: StackFit.expand,
          children: [
            child,
            if (credit != null)
              PositionedDirectional(
                top: AppSpacing.sm,
                start: AppSpacing.sm,
                child: Text(credit, style: TextStyle(color: p.textTertiary, fontSize: 11)),
              ),
          ],
        );
      }
      Widget box = AspectRatio(aspectRatio: _aspectOf(media, reduceMotion), child: framed(child));
      // A square animation or video stays within reach on a wide sheet.
      if (media is! DemoFrames) {
        box = Center(
          child: ConstrainedBox(constraints: const BoxConstraints(maxHeight: 360), child: box),
        );
      }
      // A pack's credit line, which its licence usually asks for.
      final credit = media.fromPack ? _demos.pack.credit : null;
      if (credit == null) return box;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          box,
          const SizedBox(height: AppSpacing.xs),
          Text(credit, style: TextStyle(color: p.textTertiary, fontSize: 12)),
        ],
      );
    }

    final playing = _playing;
    if (playing != null) return sized(playing, _player(playing, reduceMotion));
    final first = _options.first;
    return FutureBuilder<DemoMedia?>(
      future: _loading,
      builder: (context, snap) {
        final done = snap.connectionState == ConnectionState.done;
        final media = snap.data;
        if (done && media == null) {
          // Text, not a picture: the box is a demo's height or, at large
          // text sizes, as tall as the message and Try again need.
          final aspectRatio = _aspectOf(first, reduceMotion);
          return LayoutBuilder(
            builder: (context, constraints) => ConstrainedBox(
              constraints: BoxConstraints(minHeight: constraints.maxWidth / aspectRatio),
              child: framed(_Offline(onRetry: _retry)),
            ),
          );
        }
        // Landed: it plays from the phone.
        if (media != null) return sized(media, _player(media, reduceMotion));
        return sized(first, _waiting(first));
      },
    );
  }

  /// Frames side by side with Reduce Motion are as wide as they are many.
  static double _aspectOf(DemoMedia media, bool reduceMotion) =>
      media is DemoFrames && reduceMotion ? media.aspectRatio * media.frames.length : media.aspectRatio;

  /// While the first demo downloads: the dataset's start frame from the web
  /// (a photo is small), else a spinner.
  Widget _waiting(DemoMedia media) {
    if (media case DemoFrames(frames: [DemoDownload(:final url), ...]) when !media.fromPack) {
      return _NetworkFrame(url: url, label: _frameLabel(0, media.frames.length));
    }
    return ColoredBox(
      color: context.palette.glassFill,
      child: const Center(child: CircularProgressIndicator.adaptive()),
    );
  }

  Widget _player(DemoMedia media, bool reduceMotion) => switch (media) {
    DemoFrames(:final frames) => _framesPlayer([for (final f in frames) _demos.imageOf(f)!], reduceMotion),
    DemoAnimation(:final source) => _AnimationPlayer(
      key: ValueKey(source),
      image: _demos.imageOf(source)!,
      label: _label,
      startPaused: reduceMotion || widget.startPaused,
    ),
    DemoVideo(:final source) => _VideoPlayerBox(
      key: ValueKey(source),
      controller: () => switch (source) {
        DemoAsset(:final name) => VideoPlayerController.asset(name, videoPlayerOptions: _videoOptions),
        DemoDownload() => VideoPlayerController.file(_demos.fileOf(source), videoPlayerOptions: _videoOptions),
      },
      label: _label,
      startPaused: reduceMotion || widget.startPaused,
    ),
  };

  /// Muted demos never stop the lifter's music.
  static final _videoOptions = VideoPlayerOptions(mixWithOthers: true);

  /// The frames looped (a tap pauses), or side by side with Reduce Motion.
  Widget _framesPlayer(List<ImageProvider> frames, bool reduceMotion) {
    if (reduceMotion) {
      return Row(
        children: [
          for (var i = 0; i < frames.length; i++)
            Expanded(
              child: Image(
                image: frames[i],
                fit: BoxFit.cover,
                height: double.infinity,
                semanticLabel: _frameLabel(i, frames.length),
              ),
            ),
        ],
      );
    }
    _ensureLooping(frames.length, reduceMotion);
    final i = _frame % frames.length;
    final picture = AnimatedSwitcher(
      duration: const Duration(milliseconds: 350),
      child: Image(
        image: frames[i],
        key: ValueKey(i),
        fit: BoxFit.cover,
        width: double.infinity,
        height: double.infinity,
        gaplessPlayback: true,
        semanticLabel: _frameLabel(i, frames.length),
      ),
    );
    if (frames.length < 2) return picture;
    return _Playable(paused: _paused, onToggle: () => setState(() => _paused = !_paused), child: picture);
  }
}

/// A demo that plays and pauses on a tap, with a play button over it while
/// paused (WCAG 2.2.2), read as "Pause demo" / "Play demo".
class _Playable extends StatelessWidget {
  const _Playable({required this.paused, required this.onToggle, required this.child});
  final bool paused;
  final VoidCallback onToggle;
  final Widget child;

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    label: paused ? tr('Play demo') : tr('Pause demo'),
    child: GestureDetector(
      onTap: onToggle,
      child: Stack(
        fit: StackFit.expand,
        children: [
          child,
          if (paused)
            Center(
              child: DecoratedBox(
                decoration: const BoxDecoration(color: Colors.black54, shape: BoxShape.circle),
                child: Padding(
                  padding: const EdgeInsets.all(AppSpacing.md),
                  child: Icon(Icons.play_arrow_rounded, size: 32, color: PlateColors.white),
                ),
              ),
            ),
        ],
      ),
    ),
  );
}

/// A GIF or animated WebP, played by `Image` itself; paused, it holds the
/// frame it is on. With Reduce Motion it waits on its first frame until
/// played.
class _AnimationPlayer extends StatefulWidget {
  const _AnimationPlayer({super.key, required this.image, required this.label, required this.startPaused});
  final ImageProvider image;
  final String label;
  final bool startPaused;

  @override
  State<_AnimationPlayer> createState() => _AnimationPlayerState();
}

class _AnimationPlayerState extends State<_AnimationPlayer> {
  late bool _paused = widget.startPaused;

  @override
  Widget build(BuildContext context) {
    final image = Image(
      image: widget.image,
      fit: BoxFit.cover,
      width: double.infinity,
      height: double.infinity,
      gaplessPlayback: true,
      semanticLabel: widget.label,
    );
    return _Playable(
      paused: _paused,
      onToggle: () => setState(() => _paused = !_paused),
      // `Image` stops on its current frame when its tickers are off, and on
      // its first with Reduce Motion: played anyway once the lifter asks.
      child: MediaQuery(
        data: MediaQuery.of(context).copyWith(disableAnimations: false),
        child: TickerMode(enabled: !_paused, child: image),
      ),
    );
  }
}

/// A looping, muted video ([DemoVideo]), cropped to its box.
class _VideoPlayerBox extends StatefulWidget {
  const _VideoPlayerBox({super.key, required this.controller, required this.label, required this.startPaused});

  /// Makes the player for the file; called once.
  final VideoPlayerController Function() controller;
  final String label;
  final bool startPaused;

  @override
  State<_VideoPlayerBox> createState() => _VideoPlayerBoxState();
}

class _VideoPlayerBoxState extends State<_VideoPlayerBox> {
  late final VideoPlayerController _controller = widget.controller();
  late bool _paused = widget.startPaused;
  bool _ready = false;
  bool _failed = false;

  /// In view ([TickerMode]): its tab shown, its route not covered.
  bool _inView = true;

  /// What the player was last told: playing or paused.
  bool _playing = false;

  @override
  void initState() {
    super.initState();
    _start();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _inView = TickerMode.valuesOf(context).enabled;
    _apply();
  }

  Future<void> _start() async {
    try {
      // Before it opens, so it never makes a sound or stops at the end.
      await _controller.setLooping(true);
      await _controller.setVolume(0);
      await _controller.initialize();
      if (!mounted) return;
      setState(() => _ready = true);
      _apply();
    } catch (e) {
      debugPrint('Demo video: $e');
      if (mounted) setState(() => _failed = true);
    }
  }

  /// Plays once open, unless paused (a tap, Reduce Motion) or out of
  /// view: a kept tab's demo doesn't decode a second copy of the clip.
  void _apply() {
    final play = _ready && !_paused && _inView;
    if (play == _playing) return;
    _playing = play;
    unawaited(play ? _controller.play() : _controller.pause());
  }

  void _toggle() {
    setState(() => _paused = !_paused);
    _apply();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    if (_failed) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.lg),
          child: Text(
            tr('This demo couldn\'t play.'),
            textAlign: TextAlign.center,
            style: TextStyle(color: p.textSecondary),
          ),
        ),
      );
    }
    if (!_ready) {
      return ColoredBox(
        color: p.glassFill,
        child: const Center(child: CircularProgressIndicator.adaptive()),
      );
    }
    final size = _controller.value.size;
    return _Playable(
      paused: _paused,
      onToggle: _toggle,
      child: Semantics(
        image: true,
        label: widget.label,
        child: ClipRect(
          child: FittedBox(
            fit: BoxFit.cover,
            child: SizedBox(
              width: size.width > 0 ? size.width : 1,
              height: size.height > 0 ? size.height : 1,
              child: VideoPlayer(_controller),
            ),
          ),
        ),
      ),
    );
  }
}

/// The start frame from the web while the files download.
class _NetworkFrame extends StatelessWidget {
  const _NetworkFrame({required this.url, required this.label});
  final String url;
  final String label;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    Widget waiting([double? progress]) => ColoredBox(
      color: p.glassFill,
      child: Center(child: CircularProgressIndicator.adaptive(value: progress)),
    );
    return Image.network(
      url,
      fit: BoxFit.cover,
      width: double.infinity,
      height: double.infinity,
      semanticLabel: label,
      loadingBuilder: (context, child, progress) {
        if (progress == null) return child;
        final total = progress.expectedTotalBytes;
        return waiting(total == null ? null : progress.cumulativeBytesLoaded / total);
      },
      // The download is still trying; it says so if it fails too.
      errorBuilder: (_, _, _) => waiting(),
    );
  }
}

class _Offline extends StatelessWidget {
  const _Offline({required this.onRetry});
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Container(
      color: Color.alphaBlend(p.glassFill, p.base),
      padding: const EdgeInsets.all(AppSpacing.lg),
      alignment: Alignment.center,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.cloud_off_rounded, color: p.textTertiary, size: 32),
          const SizedBox(height: AppSpacing.sm),
          Text(
            tr('Connect to the internet once to download this demo. It stays on your phone after that.'),
            textAlign: TextAlign.center,
            style: TextStyle(color: p.textSecondary),
          ),
          TextButton(onPressed: onRetry, child: Text(tr('Try again'))),
        ],
      ),
    );
  }
}

/// "How to do it · 5 steps": the numbered steps, collapsed unless the
/// lifter is new to the exercise. Some library exercises have 20+ steps,
/// which buried the notes below them.
class _HowTo extends StatelessWidget {
  const _HowTo({required this.steps, required this.initiallyExpanded});
  final List<String> steps;
  final bool initiallyExpanded;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return GlassPanel(
      padding: EdgeInsets.zero,
      radius: AppRadii.md,
      // The tile's ink paints on the nearest Material, which the panel's
      // fill would hide.
      child: Material(
        type: MaterialType.transparency,
        child: ExpansionTile(
          initiallyExpanded: initiallyExpanded,
          title: Text(
            tr('How to do it · {0}', [plural(steps.length, 'step')]),
            style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 16),
          ),
          expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (var i = 0; i < steps.length; i++)
              Padding(
                padding: const EdgeInsets.only(bottom: AppSpacing.md),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SizedBox(
                      width: 28,
                      child: Text('${i + 1}', style: AppType.numeral(22, color: p.accentText)),
                    ),
                    Expanded(
                      child: Text(steps[i], style: TextStyle(color: p.textSecondary, fontSize: 15, height: 1.4)),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}
