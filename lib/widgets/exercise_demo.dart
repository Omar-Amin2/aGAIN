import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/exercise.dart';
import '../services/demo_service.dart';
import '../theme/app_palette.dart';
import '../theme/app_theme.dart';

/// Start/end frames looped like a GIF, plus numbered steps.
/// With Reduce Motion on, both frames are shown side by side instead.
class ExerciseDemo extends StatefulWidget {
  const ExerciseDemo({super.key, required this.exercise});
  final Exercise exercise;

  @override
  State<ExerciseDemo> createState() => _ExerciseDemoState();
}

class _ExerciseDemoState extends State<ExerciseDemo> {
  late Future<List<File>?> _frames;
  Timer? _timer;
  int _frame = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  void _load() {
    _frames = context.read<DemoService>().frames(widget.exercise);
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  void _ensureLooping(int count, bool reduceMotion) {
    if (_timer != null || count < 2 || reduceMotion) return;
    _timer = Timer.periodic(const Duration(milliseconds: 1100), (_) {
      if (mounted) setState(() => _frame = (_frame + 1) % count);
    });
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final e = widget.exercise;
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (e.demoImages.isNotEmpty)
          AspectRatio(
            // Dataset photos are 3:2.
            aspectRatio: reduceMotion ? 3.0 : 3 / 2,
            child: Container(
              decoration: BoxDecoration(
                color: p.base,
                borderRadius: BorderRadius.circular(AppRadii.md),
                border: Border.all(color: p.glassBorder),
              ),
              clipBehavior: Clip.antiAlias,
              child: FutureBuilder<List<File>?>(
                future: _frames,
                builder: (context, snap) {
                  if (snap.connectionState != ConnectionState.done) {
                    return Container(
                      color: p.glassFill,
                      alignment: Alignment.center,
                      child: const CircularProgressIndicator.adaptive(),
                    );
                  }
                  final files = snap.data;
                  if (files == null || files.isEmpty) {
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
                          TextButton(
                            onPressed: () => setState(_load),
                            child: const Text('Try again'),
                          ),
                        ],
                      ),
                    );
                  }
                  if (reduceMotion) {
                    return Row(
                      children: [
                        for (final f in files)
                          Expanded(child: Image.file(f, fit: BoxFit.cover, height: double.infinity)),
                      ],
                    );
                  }
                  _ensureLooping(files.length, reduceMotion);
                  return AnimatedSwitcher(
                    duration: const Duration(milliseconds: 350),
                    child: Image.file(
                      files[_frame % files.length],
                      key: ValueKey(_frame % files.length),
                      fit: BoxFit.cover,
                      width: double.infinity,
                      height: double.infinity,
                      gaplessPlayback: true,
                    ),
                  );
                },
              ),
            ),
          ),
        if (e.instructions.isNotEmpty) ...[
          const SizedBox(height: AppSpacing.lg),
          for (var i = 0; i < e.instructions.length; i++)
            Padding(
              padding: const EdgeInsets.only(bottom: AppSpacing.md),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(
                    width: 28,
                    child: Text('${i + 1}', style: AppType.numeral(22, color: p.accent)),
                  ),
                  Expanded(
                    child: Text(e.instructions[i],
                        style: TextStyle(color: p.textSecondary, fontSize: 15, height: 1.4)),
                  ),
                ],
              ),
            ),
        ],
      ],
    );
  }
}
