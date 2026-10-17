// The routine editor's reps presets on a simulator, dark then light: the
// sheet from a reps cell (counts, ranges, schemes, set by set, typed). On an
// install with the demo data:
//
//   flutter test integration_test/reps_flow_test.dart \
//     --dart-define=DEMO_DATA=true --dart-define=REPS_SHOTS=true -d <simulator>
//
// "REPS SHOT <name>" waits for Documents/reps_shots/<name>. Nothing is saved:
// the editor is left with Discard.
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
import 'package:workout_tracker/screens/main_shell.dart';
import 'package:workout_tracker/screens/routine_builder_screen.dart';
import 'package:workout_tracker/services/install_marker.dart';
import 'package:workout_tracker/state/routine_store.dart';
import 'package:workout_tracker/state/settings_controller.dart';
import 'package:workout_tracker/widgets/glass_sheet.dart';
import 'package:workout_tracker/widgets/routine_builder/reps_presets_sheet.dart';

const _shots = bool.fromEnvironment('REPS_SHOTS');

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

Future<void> _back() async {
  final nav = _t.state<NavigatorState>(find.byType(Navigator).last);
  await nav.maybePop();
  await _settle();
}

var _failures = 0;
String _current = 'launch';

Future<void> _step(String name, Future<void> Function() body) async {
  _current = name;
  debugPrint('REPS ▶ $name');
  try {
    await body();
  } catch (_) {
    await _shot('zz_failed_${++_failures}');
    rethrow;
  }
  debugPrint('REPS ✓ $name');
}

Future<void> _shot(String name) async {
  if (!_shots) return;
  await _settle(const Duration(milliseconds: 400));
  final ack = File('${_acks.path}/$name');
  if (ack.existsSync()) ack.deleteSync();
  debugPrint('REPS SHOT $name');
  final end = DateTime.now().add(const Duration(seconds: 60));
  while (!ack.existsSync()) {
    if (DateTime.now().isAfter(end)) fail('No screenshot taken for $name');
    await _t.pump(const Duration(milliseconds: 50));
  }
}

Finder get _close =>
    find.descendant(of: find.byType(SheetCloseButton).last, matching: find.byType(IconButton));

BuildContext get _shell => _t.element(find.byType(MainShell, skipOffstage: false));

Future<void> _pass(String mode, SettingsController settings) async {
  await settings.setThemeMode(mode == 'dark' ? ThemeMode.dark : ThemeMode.light);
  await _settle(const Duration(seconds: 1));
  await _step('$mode: a reps cell opens the presets', () async {
    final push = _shell.read<RoutineStore>().routines.firstWhere((r) => r.name == 'Push Day');
    openRoutineBuilder(_shell, routine: push).ignore();
    await _waitFor(find.byType(RoutineBuilderScreen));
    await _settle(const Duration(seconds: 1));
    await _tap(find.bySemanticsLabel(RegExp(r'^Set 1 reps')));
    await _waitFor(find.byType(RepsPresetSheet));
    await _shot('${mode}_01_reps_sheet');
    await _t.drag(find.byType(RepsPresetSheet), const Offset(0, -400));
    await _settle();
    await _shot('${mode}_02_reps_sheet_end');
    await _tap(_close);
    await _waitGone(find.byType(RepsPresetSheet));
    await _back();
    final discard = find.text('Discard changes');
    if (discard.evaluate().isNotEmpty) await _tap(discard);
    await _waitGone(find.byType(RoutineBuilderScreen));
  });
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('reps presets', (tester) async {
    _t = tester;
    final semantics = tester.ensureSemantics();
    final prefs = await SharedPreferences.getInstance();
    await InstallMarker.resetIfNewInstall(prefs, await InstallMarker.directory());
    final theme = prefs.get(SettingsController.themeModeKey);
    _acks = Directory('${(await getApplicationDocumentsDirectory()).path}/reps_shots')..createSync(recursive: true);
    await app.main();
    final report = FlutterError.onError;
    FlutterError.onError = (details) {
      debugPrint('REPS ERROR in "$_current": ${details.exceptionAsString()}');
      report?.call(details);
    };
    await _waitFor(find.byType(MainShell));
    final settings = _shell.read<SettingsController>();
    await _settle();
    expect(DemoSeeder.enabled, isTrue, reason: 'run with --dart-define=DEMO_DATA=true');
    try {
      for (final mode in ['dark', 'light']) {
        await _pass(mode, settings);
      }
    } finally {
      if (theme is String) {
        await prefs.setString(SettingsController.themeModeKey, theme);
      } else {
        await prefs.remove(SettingsController.themeModeKey);
      }
      semantics.dispose();
    }
  });
}
