// Frame timings while moving exercises (UX round 1: "the moving of exercises
// position could be more smooth"): a 12-exercise routine in the builder,
// its first card lifted by a long press and dragged down through the lines,
// up again, and dropped. In profile mode it fails over budget (60 Hz): the
// 90th-percentile build and raster times each under 16 ms, and at most 2% of
// frames missing either budget. Run it in profile mode on a device or
// emulator, on a fresh install with the demo data:
//
//   flutter drive --profile --dart-define=DEMO_DATA=true \
//     --driver=test_driver/integration_test.dart \
//     --target=integration_test/reorder_perf_test.dart -d <device>
//
// The summary (build and raster times, missed frames) lands in
// build/integration_response_data.json under "reorder". In a debug build
// (no meaningful frame times) it only reports.
import 'dart:async';

import 'package:flutter/foundation.dart' show kProfileMode;
import 'package:flutter/gestures.dart' show kLongPressTimeout;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:workout_tracker/main.dart' as app;
import 'package:workout_tracker/models/routine.dart';
import 'package:workout_tracker/models/routine_exercise.dart';
import 'package:workout_tracker/screens/main_shell.dart';
import 'package:workout_tracker/screens/routine_builder_screen.dart';
import 'package:workout_tracker/services/install_marker.dart';
import 'package:workout_tracker/state/library_store.dart';
import 'package:workout_tracker/state/routine_store.dart';
import 'package:workout_tracker/widgets/exercise_reorder.dart';

Future<void> _pumpFor(WidgetTester tester, Duration d) async {
  final end = DateTime.now().add(d);
  while (DateTime.now().isBefore(end)) {
    await tester.pump(const Duration(milliseconds: 16));
  }
}

Future<void> _waitFor(WidgetTester tester, Finder f, {Duration timeout = const Duration(seconds: 30)}) async {
  final end = DateTime.now().add(timeout);
  while (f.evaluate().isEmpty) {
    if (DateTime.now().isAfter(end)) fail('Timed out waiting for $f');
    await tester.pump(const Duration(milliseconds: 100));
  }
}

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  binding.framePolicy = LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;

  testWidgets('moving the first of 12 exercises in the builder', (tester) async {
    final prefs = await SharedPreferences.getInstance();
    await InstallMarker.resetIfNewInstall(prefs, await InstallMarker.directory());
    await app.main();
    await _waitFor(tester, find.byType(MainShell));
    await _pumpFor(tester, const Duration(seconds: 2));

    final shell = tester.element(find.byType(MainShell));
    final library = shell.read<LibraryStore>().all.where((e) => !e.isArchived).take(12).toList();
    final routine = Routine(id: 'perf-twelve', name: 'Twelve', createdAt: DateTime.now());
    await shell.read<RoutineStore>().save(routine, [
      for (var i = 0; i < library.length; i++)
        RoutineExercise(
          id: 'perf-$i',
          routineId: routine.id,
          exerciseId: library[i].id,
          targetSets: 3,
          targetReps: 10,
          targetWeight: 20,
          orderInRoutine: i,
        ),
    ]);
    unawaited(openRoutineBuilder(shell, routine: routine));
    await _waitFor(tester, find.byType(RoutineBuilderScreen));
    await _pumpFor(tester, const Duration(seconds: 1));

    final line = CompactReorderList.extentFor(MediaQuery.textScalerOf(tester.element(find.byType(RoutineBuilderScreen))));
    await binding.watchPerformance(() async {
      for (var round = 0; round < 2; round++) {
        final gesture = await tester.startGesture(tester.getCenter(find.text(library.first.name).first));
        await _pumpFor(tester, kLongPressTimeout + const Duration(milliseconds: 100));
        for (var i = 0; i < 40; i++) {
          await gesture.moveBy(Offset(0, line * 8 / 40));
          await tester.pump(const Duration(milliseconds: 16));
        }
        for (var i = 0; i < 40; i++) {
          await gesture.moveBy(Offset(0, -line * 8 / 40));
          await tester.pump(const Duration(milliseconds: 16));
        }
        await gesture.up();
        await _pumpFor(tester, const Duration(seconds: 1));
      }
    }, reportKey: 'reorder');

    final summary = binding.reportData!['reorder'] as Map<String, dynamic>;
    final frames = summary['frame_count'] as int;
    final missed = (summary['missed_frame_build_budget_count'] as int) +
        (summary['missed_frame_rasterizer_budget_count'] as int);
    debugPrint('Reorder: $frames frames, p90 build ${summary['90th_percentile_frame_build_time_millis']} ms, '
        'p90 raster ${summary['90th_percentile_frame_rasterizer_time_millis']} ms, $missed over budget');
    if (kProfileMode) {
      expect(frames, greaterThan(100), reason: 'the drag was measured');
      expect(summary['90th_percentile_frame_build_time_millis'] as num, lessThan(16));
      expect(summary['90th_percentile_frame_rasterizer_time_millis'] as num, lessThan(16));
      expect(missed / frames, lessThanOrEqualTo(0.02), reason: 'at most 2% of frames over 16 ms');
    }

    // Leave without saving.
    await tester.pageBack();
    await _pumpFor(tester, const Duration(seconds: 1));
    await shell.read<RoutineStore>().delete(routine.id);
  });
}
