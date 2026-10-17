// First-time tips on a simulator, dark then light: the workout's tip over
// the first card, Routines' and the History calendar's, and Settings › Tips
// & gestures. On an install with the demo data (where tips start off, so
// this turns them on and puts the switch back):
//
//   flutter test integration_test/tips_flow_test.dart \
//     --dart-define=DEMO_DATA=true --dart-define=TIPS_SHOTS=true -d <simulator>
//
// "TIPS SHOT <name>" waits for Documents/tips_shots/<name>, as p8d_flow_test.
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
import 'package:workout_tracker/models/routine.dart';
import 'package:workout_tracker/screens/active_session_screen.dart';
import 'package:workout_tracker/screens/main_shell.dart';
import 'package:workout_tracker/screens/settings_screen.dart';
import 'package:workout_tracker/screens/tips_screen.dart';
import 'package:workout_tracker/screens/workout_launcher.dart';
import 'package:workout_tracker/services/install_marker.dart';
import 'package:workout_tracker/state/rest_store.dart';
import 'package:workout_tracker/state/routine_store.dart';
import 'package:workout_tracker/state/settings_controller.dart';
import 'package:workout_tracker/state/tips.dart';
import 'package:workout_tracker/widgets/glass_nav_bar.dart';
import 'package:workout_tracker/widgets/settings_button.dart';
import 'package:workout_tracker/widgets/tip_card.dart';
import 'package:workout_tracker/widgets/workout_bar.dart';

const _shots = bool.fromEnvironment('TIPS_SHOTS');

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
  debugPrint('TIPS ▶ $name');
  try {
    await body();
  } catch (_) {
    await _shot('zz_failed_${++_failures}');
    rethrow;
  }
  debugPrint('TIPS ✓ $name');
}

Future<void> _shot(String name) async {
  if (!_shots) return;
  await _settle(const Duration(milliseconds: 400));
  final ack = File('${_acks.path}/$name');
  if (ack.existsSync()) ack.deleteSync();
  debugPrint('TIPS SHOT $name');
  final end = DateTime.now().add(const Duration(seconds: 60));
  while (!ack.existsSync()) {
    if (DateTime.now().isAfter(end)) fail('No screenshot taken for $name');
    await _t.pump(const Duration(milliseconds: 50));
  }
}

BuildContext get _shell => _t.element(find.byType(MainShell, skipOffstage: false));
late SettingsController _settings;

/// A tab by its label. History, Trends and Measures are the Progress tab's
/// pages (owner, 17 Oct): Progress, then the page's segment.
Future<void> _tab(String label) async {
  final page = ProgressSegment.values.any((s) => s.label == label);
  await _tap(find.descendant(of: find.byType(GlassNavBar), matching: find.text(page ? 'Progress' : label)));
  if (page) {
    await _tap(find
        .descendant(
            of: find.byWidgetPredicate((w) => w.runtimeType.toString() == 'ProgressScreen'),
            matching: find.text(label))
        .first);
  }
}

Future<void> _pass(String mode) async {
  debugPrint('TIPS MODE $mode');
  await _settings.setThemeMode(mode == 'dark' ? ThemeMode.dark : ThemeMode.light);
  await _settings.tips.showAgain();
  await _settle(const Duration(seconds: 1));

  await _step('$mode: the workout shows one tip over its first card', () async {
    await _tab('Routines');
    startWorkout(_shell, routine: _push()).ignore();
    await _waitFor(find.byType(ActiveSessionScreen));
    final tip = find.descendant(of: find.byType(ActiveSessionScreen), matching: find.byType(TipCard));
    await _waitFor(tip);
    await _settle(const Duration(seconds: 1));
    expect(tip, findsOneWidget, reason: 'one at a time');
    await _shot('${mode}_01_workout_tip');
    await _tap(find.descendant(of: find.byType(ActiveSessionScreen), matching: find.text('Got it')));
    await _waitFor(tip);
    await _shot('${mode}_02_workout_next_tip');
    await _tap(find.byTooltip('Minimise workout'));
    await _waitGone(find.byType(ActiveSessionScreen));
    await _tap(find.byKey(WorkoutInProgressBar.discardKey));
    await _tap(find.descendant(of: find.byType(DiscardWorkoutSheet), matching: find.text('Discard workout')));
    await _waitGone(find.byType(DiscardWorkoutSheet));
  });

  await _step('$mode: Routines shows its tip', () async {
    await _tab('Routines');
    await _waitFor(find.text(Tip.routineMenu.text));
    await _shot('${mode}_03_routines_tip');
  });

  await _step('$mode: the History calendar shows its tip', () async {
    await _tab('History');
    await _tap(find.text('Calendar'));
    await _waitFor(find.text(Tip.pastDay.text));
    await _shot('${mode}_04_calendar_tip');
    await _tap(find.text('Day'));
  });

  await _step('$mode: Settings › Tips & gestures', () async {
    await _tab('Home');
    await _tap(find.byType(SettingsButton));
    await _waitFor(find.byType(SettingsScreen));
    await _tap(find.text('Tips & gestures'));
    await _waitFor(find.byType(TipsScreen));
    await _shot('${mode}_05_tips_screen');
    await _back();
    await _back();
  });
}

Routine _push() => _shell.read<RoutineStore>().routines.firstWhere((r) => r.name == 'Push Day');

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('first-time tips', (tester) async {
    _t = tester;
    final prefs = await SharedPreferences.getInstance();
    await InstallMarker.resetIfNewInstall(prefs, await InstallMarker.directory());
    await prefs.setBool(RestStore.permissionAskedKey, true);
    await prefs.setBool(RestStore.exactAskedKey, true);
    final theme = prefs.get(SettingsController.themeModeKey);
    _acks = Directory('${(await getApplicationDocumentsDirectory()).path}/tips_shots')..createSync(recursive: true);
    await app.main();
    final report = FlutterError.onError;
    FlutterError.onError = (details) {
      debugPrint('TIPS ERROR in "$_current": ${details.exceptionAsString()}');
      report?.call(details);
    };
    await _waitFor(find.byType(MainShell));
    _settings = _shell.read<SettingsController>();
    await _settle();
    expect(DemoSeeder.enabled, isTrue, reason: 'run with --dart-define=DEMO_DATA=true');
    try {
      for (final mode in ['dark', 'light']) {
        await _pass(mode);
      }
    } finally {
      await prefs.remove(Tips.enabledKey);
      await prefs.remove(Tips.seenKey);
      if (theme is String) {
        await prefs.setString(SettingsController.themeModeKey, theme);
      } else {
        await prefs.remove(SettingsController.themeModeKey);
      }
    }
  });
}
