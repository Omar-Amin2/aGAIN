import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/exercise.dart';
import '../services/demo_service.dart';
import '../theme/app_palette.dart';
import '../theme/app_theme.dart';
import 'glass.dart';

/// Start/end frames looped like a GIF, then the numbered steps in a
/// collapsible "How to do it" section, open when [instructionsExpanded].
///
/// The frames come from the first place that has them ([DemoService]): the
/// app's own bundle (the starter programs' exercises), then the files kept
/// on the phone, then the web. The first time an exercise that isn't
/// bundled is opened its frames are still downloading, so its start frame
/// is shown straight from the web meanwhile. With Reduce Motion on, both
/// frames are shown side by side instead of looping; a tap pauses the loop.
///
/// Without [showSteps] it is the frames alone: the exercise detail's
/// Summary leads with them (hevy-reference H18), its How to has the steps.
class ExerciseDemo extends StatefulWidget {
  const ExerciseDemo({
    super.key,
    required this.exercise,
    this.instructionsExpanded = false,
    this.showSteps = true,
  });
  final Exercise exercise;

  /// Whether the steps start open (for exercises the lifter is new to).
  final bool instructionsExpanded;

  /// Whether the steps show under the frames.
  final bool showSteps;

  @override
  State<ExerciseDemo> createState() => _ExerciseDemoState();
}

class _ExerciseDemoState extends State<ExerciseDemo> {
  /// The frames' asset names when the app ships them; null when they are
  /// files on the phone or still on the web ([_frames]).
  List<String>? _assets;
  late Future<List<File>?> _frames;

  /// Whether every frame was on the phone already when the demo opened.
  late bool _cached;
  Timer? _timer;
  int _frame = 0;
  bool _paused = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  void _load() {
    final demos = context.read<DemoService>();
    _assets = demos.bundledAssets(widget.exercise);
    _cached = demos.isCached(widget.exercise);
    _frames = _assets != null ? Future.value(const []) : demos.frames(widget.exercise);
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  void _ensureLooping(int count, bool reduceMotion) {
    if (_timer != null || count < 2 || reduceMotion) return;
    _timer = Timer.periodic(const Duration(milliseconds: 1100), (_) {
      if (mounted && !_paused) setState(() => _frame = (_frame + 1) % count);
    });
  }

  String _frameLabel(int i) =>
      '${widget.exercise.name}, ${i == 0 ? 'start' : 'end'} position';

  @override
  Widget build(BuildContext context) {
    final e = widget.exercise;
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (e.demoImages.isNotEmpty) _frameBox(context, reduceMotion),
        if (widget.showSteps && e.instructions.isNotEmpty) ...[
          if (e.demoImages.isNotEmpty) const SizedBox(height: AppSpacing.md),
          _HowTo(steps: e.instructions, initiallyExpanded: widget.instructionsExpanded),
        ],
      ],
    );
  }

  Widget _frameBox(BuildContext context, bool reduceMotion) {
    final p = context.palette;
    final images = widget.exercise.demoImages;
    // Dataset photos are 3:2.
    final aspectRatio = reduceMotion ? 3.0 : 3 / 2;
    Widget framed(Widget child) => Container(
          decoration: BoxDecoration(
            color: p.base,
            borderRadius: BorderRadius.circular(AppRadii.md),
            border: Border.all(color: p.glassBorder),
          ),
          clipBehavior: Clip.antiAlias,
          child: child,
        );
    final assets = _assets;
    if (assets != null) {
      // Bundled: no download, nothing to wait for.
      return AspectRatio(
        aspectRatio: aspectRatio,
        child: framed(_player([for (final a in assets) AssetImage(a)], reduceMotion)),
      );
    }
    return FutureBuilder<List<File>?>(
      future: _frames,
      builder: (context, snap) {
        final done = snap.connectionState == ConnectionState.done;
        final files = snap.data;
        if (done && (files == null || files.isEmpty)) {
          // Text, not a picture: the box is a frame's height or, at large
          // text sizes, as tall as the message and Try again need.
          return LayoutBuilder(
            builder: (context, constraints) => ConstrainedBox(
              constraints: BoxConstraints(minHeight: constraints.maxWidth / aspectRatio),
              child: framed(_Offline(onRetry: () => setState(_load))),
            ),
          );
        }
        return AspectRatio(
          aspectRatio: aspectRatio,
          child: framed(Builder(builder: (context) {
            if (!done) {
              // Already on the phone: the files are a moment away.
              if (_cached) return ColoredBox(color: p.glassFill);
              return _NetworkFrame(url: DemoService.urlFor(images.first), label: _frameLabel(0));
            }
            // Done, with frames: none is the offline box above.
            return _player([for (final f in files!) FileImage(f)], reduceMotion);
          })),
        );
      },
    );
  }

  /// The frames looped (a tap pauses), or side by side with Reduce Motion.
  Widget _player(List<ImageProvider> frames, bool reduceMotion) {
    if (reduceMotion) {
      return Row(
        children: [
          for (var i = 0; i < frames.length; i++)
            Expanded(
              child: Image(
                  image: frames[i],
                  fit: BoxFit.cover,
                  height: double.infinity,
                  semanticLabel: _frameLabel(i)),
            ),
        ],
      );
    }
    _ensureLooping(frames.length, reduceMotion);
    final i = _frame % frames.length;
    return Semantics(
      button: frames.length > 1,
      label: frames.length > 1 ? (_paused ? 'Play demo' : 'Pause demo') : null,
      child: GestureDetector(
        onTap: frames.length > 1 ? () => setState(() => _paused = !_paused) : null,
        child: Stack(
          fit: StackFit.expand,
          children: [
            AnimatedSwitcher(
              duration: const Duration(milliseconds: 350),
              child: Image(
                image: frames[i],
                key: ValueKey(i),
                fit: BoxFit.cover,
                width: double.infinity,
                height: double.infinity,
                gaplessPlayback: true,
                semanticLabel: _frameLabel(i),
              ),
            ),
            if (_paused)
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
            'Connect to the internet once to download this demo. '
            'It stays on your phone after that.',
            textAlign: TextAlign.center,
            style: TextStyle(color: p.textSecondary),
          ),
          TextButton(onPressed: onRetry, child: const Text('Try again')),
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
      shadow: false,
      // The tile's ink paints on the nearest Material, which the panel's
      // fill would hide.
      child: Material(
        type: MaterialType.transparency,
        child: ExpansionTile(
          initiallyExpanded: initiallyExpanded,
          title: Text(
            'How to do it · ${steps.length} ${steps.length == 1 ? 'step' : 'steps'}',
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
                      child: Text(steps[i],
                          style: TextStyle(color: p.textSecondary, fontSize: 15, height: 1.4)),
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
