// Frame timings on the workout screen, the P2 acceptance check "no
// frame-time regression on the session screen". Run it in profile mode on
// a device or emulator, on a fresh install with the demo data:
//
//   flutter drive --profile --dart-define=DEMO_DATA=true \
//     --driver=test_driver/integration_test.dart \
//     --target=integration_test/session_perf_test.dart -d <device>
//
// The summary (build and raster times, missed frames) lands in
// build/integration_response_data.json under "session". It uses only what
// the phase-1 tree also has, so the same file run in a copy of that tag gives
// the "before" numbers.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:workout_tracker/main.dart' as app;
import 'package:workout_tracker/screens/active_session_screen.dart';
import 'package:workout_tracker/screens/main_shell.dart';
import 'package:workout_tracker/screens/workout_launcher.dart';
import 'package:workout_tracker/services/install_marker.dart';
import 'package:workout_tracker/state/routine_store.dart';

/// Pumps frames for [d] of real time: a running rest timer never lets
/// `pumpAndSettle` finish.
Future<void> _pumpFor(WidgetTester tester, Duration d) async {
  final end = DateTime.now().add(d);
  while (DateTime.now().isBefore(end)) {
    await tester.pump(const Duration(milliseconds: 16));
  }
}

/// Pumps until [f] finds something, for up to [timeout].
Future<void> _waitFor(WidgetTester tester, Finder f,
    {Duration timeout = const Duration(seconds: 30)}) async {
  final end = DateTime.now().add(timeout);
  while (f.evaluate().isEmpty) {
    if (DateTime.now().isAfter(end)) fail('Timed out waiting for $f');
    await tester.pump(const Duration(milliseconds: 100));
  }
}

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  binding.framePolicy = LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;

  testWidgets('the workout screen: log, step and scroll', (tester) async {
    // The rest-alert card answered before, both steps: it would take the
    // top of the first workout's list (and, on Android 12+ with exact
    // alarms off, offer "Exact timing"), moving what the script taps, and
    // its Allow would put a system dialog over the app. Nothing prompts by
    // itself any more (P4). The install marker goes down first: on a fresh
    // install the app would otherwise forget the keys at launch
    // (InstallMarker.deviceLocalKeys).
    final prefs = await SharedPreferences.getInstance();
    await InstallMarker.resetIfNewInstall(prefs, await InstallMarker.directory());
    await prefs.setBool('rest.permissionAsked', true);
    await prefs.setBool('rest.exactAsked', true);
    await app.main();
    await _waitFor(tester, find.byType(MainShell));
    await _pumpFor(tester, const Duration(seconds: 2));

    final shell = tester.element(find.byType(MainShell));
    final routine = shell.read<RoutineStore>().routines.first;
    unawaited(startWorkout(shell, routine: routine));
    await _waitFor(tester, find.text('Log set 1'));
    await _pumpFor(tester, const Duration(seconds: 1));

    final list = find
        .descendant(of: find.byType(ActiveSessionScreen), matching: find.byType(Scrollable))
        .first;
    await binding.watchPerformance(() async {
      for (var n = 1; n <= 3; n++) {
        await tester.tap(find.bySemanticsLabel(RegExp(r'^Increase Weight')).first);
        await _pumpFor(tester, const Duration(milliseconds: 400));
        await tester.tap(find.text('Log set $n').first);
        await _pumpFor(tester, const Duration(seconds: 1));
      }
      for (var i = 0; i < 3; i++) {
        await tester.fling(list, const Offset(0, -600), 2000);
        await _pumpFor(tester, const Duration(seconds: 1));
        await tester.fling(list, const Offset(0, 600), 2000);
        await _pumpFor(tester, const Duration(seconds: 1));
      }
      // A few seconds of the rest countdown ticking.
      await _pumpFor(tester, const Duration(seconds: 3));
    }, reportKey: 'session');
  });
}
