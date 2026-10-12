// p8d on a simulator, dark then light: starting 5/3/1 asks for the training
// maxes, its W1 Squat in the workout (65/75/85% under the weights, "5+" on
// the last set), the builder's plan set by set with its training max line,
// and Settings' Apple Health switch. On an install with the demo data:
//
//   flutter test integration_test/p8d_flow_test.dart \
//     --dart-define=DEMO_DATA=true --dart-define=P8D_SHOTS=true -d <simulator>
//
// Each step prints "P8D ✓ <step>". With P8D_SHOTS it stops at each screen
// worth a screenshot: it prints "P8D SHOT <name>" and waits (up to 60 s) for
// a file of that name in the app's Documents/p8d_shots folder, which the host
// writes once it has taken the screenshot.
//
// What it changes is put back: 5/3/1 is deleted with its routines, the
// workout it starts is discarded, and the theme is restored. It never turns
// the Health switch on (that opens the system's sheet).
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
import 'package:workout_tracker/data/starter_programs.dart';
import 'package:workout_tracker/db/demo_seeder.dart';
import 'package:workout_tracker/main.dart' as app;
import 'package:workout_tracker/models/routine.dart';
import 'package:workout_tracker/screens/active_session_screen.dart';
import 'package:workout_tracker/screens/main_shell.dart';
import 'package:workout_tracker/screens/program_picker_screen.dart';
import 'package:workout_tracker/screens/routine_builder_screen.dart';
import 'package:workout_tracker/screens/settings_screen.dart';
import 'package:workout_tracker/screens/workout_launcher.dart';
import 'package:workout_tracker/services/install_marker.dart';
import 'package:workout_tracker/state/rest_store.dart';
import 'package:workout_tracker/state/routine_store.dart';
import 'package:workout_tracker/state/settings_controller.dart';
import 'package:workout_tracker/widgets/adaptive.dart';
import 'package:workout_tracker/widgets/glass_nav_bar.dart';
import 'package:workout_tracker/widgets/glass_sheet.dart';
import 'package:workout_tracker/widgets/main_drawer.dart';
import 'package:workout_tracker/widgets/program_sheets.dart';
import 'package:workout_tracker/widgets/workout_bar.dart';

const _shots = bool.fromEnvironment('P8D_SHOTS');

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
  debugPrint('P8D ▶ $name');
  try {
    await body();
  } catch (_) {
    await _shot('zz_failed_${++_failures}');
    rethrow;
  }
  debugPrint('P8D ✓ $name');
}

Future<void> _shot(String name) async {
  if (!_shots) return;
  await _settle(const Duration(milliseconds: 400));
  final ack = File('${_acks.path}/$name');
  if (ack.existsSync()) ack.deleteSync();
  debugPrint('P8D SHOT $name');
  final end = DateTime.now().add(const Duration(seconds: 60));
  while (!ack.existsSync()) {
    if (DateTime.now().isAfter(end)) fail('No screenshot taken for $name');
    await _t.pump(const Duration(milliseconds: 50));
  }
}

BuildContext get _shell => _t.element(find.byType(MainShell, skipOffstage: false));
late SettingsController _settings;
late RoutineStore _routines;

Finder get _close =>
    find.descendant(of: find.byType(SheetCloseButton).last, matching: find.byType(IconButton));

Routine _day(String name) => _routines.routines.singleWhere((r) => r.name == name);

/// Each training max the sheet has no suggestion for, typed in.
Future<void> _fillMaxes() async {
  const typed = {'Barbell Back Squat': '100', 'Barbell Bench Press': '80', 'Barbell Deadlift': '140',
      'Overhead Press': '50'};
  while (find.descendant(of: find.byType(TrainingMaxSheet), matching: find.text('Set')).evaluate().isNotEmpty) {
    final set = find.descendant(of: find.byType(TrainingMaxSheet), matching: find.text('Set')).first;
    final tile = find.ancestor(of: set, matching: find.byType(ListTile)).first;
    final name = _t.widget<ListTile>(tile).title is Text ? (_t.widget<ListTile>(tile).title as Text).data : null;
    await _tap(set);
    await _waitFor(find.byType(TextField));
    await _t.enterText(find.byType(TextField).last, typed[name] ?? '60');
    await _tap(find.widgetWithText(TextButton, 'Set'));
  }
}

Future<void> _pass(String mode) async {
  debugPrint('P8D MODE $mode');
  await _settings.setThemeMode(mode == 'dark' ? ThemeMode.dark : ThemeMode.light);
  await _settle(const Duration(seconds: 1));
  final installed = _routines.activeProgram?.templateId == StarterPrograms.fiveThreeOne.id;

  await _step('$mode: starting 5/3/1 asks for the four training maxes', () async {
    if (!installed) {
      await _tap(find.descendant(of: find.byType(GlassNavBar), matching: find.text('Routines')));
      await _tap(find.byTooltip('Create a routine, program or folder'));
      await _tap(find.descendant(of: find.byWidgetPredicate((w) => w is ChooserSheet), matching: find.text('Starter plan')));
      await _waitFor(find.byType(ProgramPickerScreen));
      await _tap(find.textContaining('Show all'));
      await _t.scrollUntilVisible(find.text('5/3/1'), 200,
          scrollable: find.descendant(of: find.byType(ProgramPickerScreen), matching: find.byType(Scrollable)).first);
      await _tap(find.text('5/3/1'));
      await _shot('${mode}_01_531_preview');
      await _tap(find.text('Start plan'));
      await _waitFor(find.byType(TrainingMaxSheet));
      await _shot('${mode}_02_training_maxes');
      await _fillMaxes();
      await _tap(find.text('Start 5/3/1'));
      await _waitGone(find.byType(TrainingMaxSheet));
      expect(_routines.activeProgram?.templateId, StarterPrograms.fiveThreeOne.id);
    } else {
      // Already running: the sheet alone, as the start shows it.
      showGlassSheet<Map<String, double>>(_shell,
              builder: (_) => TrainingMaxSheet(
                  template: StarterPrograms.fiveThreeOne, unit: _settings.unit, suggested: const {'seed-back-squat': 105}))
          .ignore();
      await _waitFor(find.byType(TrainingMaxSheet));
      await _shot('${mode}_02_training_maxes');
      await _tap(_close);
      await _waitGone(find.byType(TrainingMaxSheet));
    }
  });

  await _step('$mode: W1 Squat: each set its share of the training max, the last "5+"', () async {
    startWorkout(_shell, routine: _day('5/3/1 W1 Squat')).ignore();
    await _waitFor(find.byType(ActiveSessionScreen));
    await _settle(const Duration(seconds: 1));
    expect(find.text('65%'), findsOneWidget);
    expect(find.text('85%'), findsOneWidget);
    expect(find.text('5+'), findsOneWidget);
    await _shot('${mode}_03_531_workout');
    await _tap(find.textContaining('Log set 1'));
    await _shot('${mode}_04_531_set_logged');
    await _tap(find.byTooltip('Minimise workout'));
    await _waitGone(find.byType(ActiveSessionScreen));
    await _tap(find.byKey(WorkoutInProgressBar.discardKey));
    final sheet = find.byType(DiscardWorkoutSheet);
    await _waitFor(sheet);
    await _tap(find.descendant(of: sheet, matching: find.text('Discard workout')));
    await _waitGone(sheet);
  });

  await _step('$mode: the builder plans W3 Squat set by set from the training max', () async {
    Navigator.of(_shell)
        .push(MaterialPageRoute<void>(builder: (_) => RoutineBuilderScreen(routine: _day('5/3/1 W3 Squat'))))
        .ignore();
    await _waitFor(find.byType(RoutineBuilderScreen));
    await _settle(const Duration(seconds: 1));
    await _shot('${mode}_05_builder_plan');
    await _back();
    await _waitGone(find.byType(RoutineBuilderScreen));
  });

  await _step('$mode: Settings has the Apple Health switch, off', () async {
    await _tap(find.descendant(of: find.byType(GlassNavBar), matching: find.text('Home')));
    await _tap(find.byType(MenuAvatarButton));
    await _tap(find.descendant(of: find.byType(Drawer), matching: find.text('Settings')));
    await _waitFor(find.byType(SettingsScreen));
    final row = find.text('Save workouts to Apple Health');
    await _waitFor(row);
    await _t.ensureVisible(row);
    await _settle();
    await _shot('${mode}_06_health_setting');
    await _back();
    await _waitGone(find.byType(SettingsScreen));
  });
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('p8d: 5/3/1 with training maxes, plans set by set, Apple Health', (tester) async {
    _t = tester;
    final prefs = await SharedPreferences.getInstance();
    await InstallMarker.resetIfNewInstall(prefs, await InstallMarker.directory());
    final theme = prefs.get(SettingsController.themeModeKey);
    await prefs.setBool(RestStore.permissionAskedKey, true);
    await prefs.setBool(RestStore.exactAskedKey, true);
    _acks = Directory('${(await getApplicationDocumentsDirectory()).path}/p8d_shots')..createSync(recursive: true);
    await app.main();
    final report = FlutterError.onError;
    FlutterError.onError = (details) {
      debugPrint('P8D ERROR in "$_current": ${details.exceptionAsString()}');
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
      final program = _routines.activeProgram;
      if (program != null && program.templateId == StarterPrograms.fiveThreeOne.id) {
        await _routines.deleteProgram(program.id, withRoutines: true);
      }
      if (theme is String) {
        await prefs.setString(SettingsController.themeModeKey, theme);
      } else {
        await prefs.remove(SettingsController.themeModeKey);
      }
    }
  });
}
