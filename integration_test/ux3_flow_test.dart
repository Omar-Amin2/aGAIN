// ux3 on a simulator, dark then light: the workout's set table with its
// weights and reps in the dock's numerals on every row, and the set dock
// open, resting and folded to its Log row. On an install with the demo
// data:
//
//   flutter test integration_test/ux3_flow_test.dart \
//     --dart-define=DEMO_DATA=true --dart-define=UX3_SHOTS=true -d <simulator>
//
// "UX3 SHOT <name>" waits for Documents/ux3_shots/<name>. What it changes
// is put back: the workout is discarded, the dock opened again and the
// theme restored.
//
// Note: `flutter test` on a device uninstalls the app when the run ends.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path_provider/path_provider.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:workout_tracker/db/demo_seeder.dart';
import 'package:workout_tracker/main.dart' as app;
import 'package:workout_tracker/screens/active_session_screen.dart';
import 'package:workout_tracker/screens/main_shell.dart';
import 'package:workout_tracker/screens/workout_launcher.dart';
import 'package:workout_tracker/services/install_marker.dart';
import 'package:workout_tracker/state/rest_store.dart';
import 'package:workout_tracker/state/routine_store.dart';
import 'package:workout_tracker/state/settings_controller.dart';
import 'package:workout_tracker/widgets/session/set_dock.dart';
import 'package:workout_tracker/widgets/workout_bar.dart';

const _shots = bool.fromEnvironment('UX3_SHOTS');

late WidgetTester _t;
late Directory _acks;

Future<void> _pumpFor(Duration d) async {
  final end = DateTime.now().add(d);
  while (DateTime.now().isBefore(end)) {
    await _t.pump(const Duration(milliseconds: 16));
  }
}

Future<void> _settle([Duration atLeast = const Duration(milliseconds: 600)]) async {
  await _pumpFor(atLeast);
  final end = DateTime.now().add(const Duration(seconds: 5));
  while (SchedulerBinding.instance.transientCallbackCount > 0 && DateTime.now().isBefore(end)) {
    await _t.pump(const Duration(milliseconds: 16));
  }
}

Future<void> _waitFor(Finder f, {Duration timeout = const Duration(seconds: 20)}) async {
  final end = DateTime.now().add(timeout);
  while (f.evaluate().isEmpty) {
    if (DateTime.now().isAfter(end)) fail('Timed out waiting for $f');
    await _t.pump(const Duration(milliseconds: 100));
  }
}

Future<void> _waitGone(Finder f, {Duration timeout = const Duration(seconds: 20)}) async {
  final end = DateTime.now().add(timeout);
  while (f.evaluate().isNotEmpty) {
    if (DateTime.now().isAfter(end)) fail('Timed out waiting for $f to go');
    await _t.pump(const Duration(milliseconds: 100));
  }
}

Future<void> _tap(Finder f) async {
  await _t.ensureVisible(f.first);
  await _t.pump();
  await _t.tap(f.first);
  await _settle();
}

var _failures = 0;
String _current = 'launch';

Future<void> _step(String name, Future<void> Function() body) async {
  _current = name;
  debugPrint('UX3 ▶ $name');
  try {
    await body();
  } catch (_) {
    await _shot('zz_failed_${++_failures}');
    rethrow;
  }
  debugPrint('UX3 ✓ $name');
}

Future<void> _shot(String name) async {
  if (!_shots) return;
  await _settle(const Duration(milliseconds: 400));
  final ack = File('${_acks.path}/$name');
  if (ack.existsSync()) ack.deleteSync();
  debugPrint('UX3 SHOT $name');
  final end = DateTime.now().add(const Duration(seconds: 60));
  while (!ack.existsSync()) {
    if (DateTime.now().isAfter(end)) fail('No screenshot taken for $name');
    await _t.pump(const Duration(milliseconds: 50));
  }
}

BuildContext get _shell => _t.element(find.byType(MainShell, skipOffstage: false));
late SettingsController _settings;
late RoutineStore _routines;

Future<void> _pass(String mode) async {
  debugPrint('UX3 MODE $mode');
  await _settings.setThemeMode(mode == 'dark' ? ThemeMode.dark : ThemeMode.light);
  await _settings.setCompactDock(false);
  await _settle(const Duration(seconds: 1));

  await _step('$mode: Leg Day: every row reads, the dock open', () async {
    startWorkout(_shell, routine: _routines.routines.firstWhere((r) => r.name == 'Leg Day')).ignore();
    await _waitFor(find.byType(ActiveSessionScreen));
    await _settle(const Duration(seconds: 1));
    expect(find.byType(DockStepper), findsNWidgets(2));
    await _shot('${mode}_01_table_open');
    await _tap(find.textContaining('Log set 1'));
    await _shot('${mode}_02_resting_open');
  });

  await _step('$mode: the grabber folds the dock to its Log row', () async {
    await _tap(find.bySemanticsLabel(DockGrabber.foldLabel));
    expect(find.byType(DockStepper), findsNothing);
    await _shot('${mode}_03_resting_folded');
    await _tap(find.text('Skip'));
    await _shot('${mode}_04_folded');
    await _tap(find.bySemanticsLabel(DockGrabber.openLabel));
    expect(find.byType(DockStepper), findsNWidgets(2));
  });

  await _step('$mode: the workout is discarded', () async {
    await _tap(find.byTooltip('Minimise workout'));
    await _waitGone(find.byType(ActiveSessionScreen));
    await _tap(find.byKey(WorkoutInProgressBar.discardKey));
    final sheet = find.byType(DiscardWorkoutSheet);
    await _waitFor(sheet);
    await _tap(find.descendant(of: sheet, matching: find.text('Discard workout')));
    await _waitGone(sheet);
  });
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('ux3: clearer weights and reps, the set dock folds', (tester) async {
    _t = tester;
    final prefs = await SharedPreferences.getInstance();
    await InstallMarker.resetIfNewInstall(prefs, await InstallMarker.directory());
    final theme = prefs.get(SettingsController.themeModeKey);
    await prefs.setBool(RestStore.permissionAskedKey, true);
    await prefs.setBool(RestStore.exactAskedKey, true);
    _acks = Directory('${(await getApplicationDocumentsDirectory()).path}/ux3_shots')..createSync(recursive: true);
    await app.main();
    final report = FlutterError.onError;
    FlutterError.onError = (details) {
      debugPrint('UX3 ERROR in "$_current": ${details.exceptionAsString()}');
      report?.call(details);
    };
    await _waitFor(find.byType(MainShell));
    _settings = _shell.read<SettingsController>();
    _routines = _shell.read<RoutineStore>();
    await _settle();
    expect(DemoSeeder.enabled, isTrue, reason: 'run with --dart-define=DEMO_DATA=true');
    try {
      for (final mode in ['dark', 'light']) {
        await _pass(mode);
      }
    } finally {
      await _settings.setCompactDock(false);
      if (theme is String) {
        await prefs.setString(SettingsController.themeModeKey, theme);
      } else {
        await prefs.remove(SettingsController.themeModeKey);
      }
    }
  });
}
