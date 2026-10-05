import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';

/// `--dart-define=PERF_LOG=true`: prints frame build/raster times every
/// 60 frames, to measure smoothness on a device or emulator.
void installPerfLog() {
  if (!const bool.fromEnvironment('PERF_LOG')) return;
  final build = <double>[], raster = <double>[];
  SchedulerBinding.instance.addTimingsCallback((List<FrameTiming> ts) {
    for (final t in ts) {
      build.add(t.buildDuration.inMicroseconds / 1000);
      raster.add(t.rasterDuration.inMicroseconds / 1000);
    }
    if (build.length < 60) return;
    double p(List<double> l, double q) => (l..sort())[(l.length * q).floor().clamp(0, l.length - 1)];
    final slow = List.generate(build.length, (i) => build[i] + raster[i]).where((v) => v > 16.7).length;
    debugPrint('PERF frames=${build.length} build p50=${p(build, .5).toStringAsFixed(1)} '
        'p90=${p(build, .9).toStringAsFixed(1)} raster p50=${p(raster, .5).toStringAsFixed(1)} '
        'p90=${p(raster, .9).toStringAsFixed(1)} ms, over16ms=$slow');
    build.clear();
    raster.clear();
  });
}
