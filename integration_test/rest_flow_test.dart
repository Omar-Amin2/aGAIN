// P4's rest timer and per-set rest, walked through the real app on a phone
// or simulator, in dark and then light mode. On an install with the demo
// data (Alex Demo, Intermediate, so `Feature.restControls` is on):
//
//   flutter test integration_test/rest_flow_test.dart \
//     --dart-define=DEMO_DATA=true -d <device>
//
// Each step prints "REST ✓ <step>" as it passes. With
// --dart-define=REST_SHOTS=true it also stops at each screen worth a
// screenshot: it prints "REST SHOT <name>" and waits (up to 30 s, pumping
// frames) for a file of that name in the app's Documents/rest_shots
// folder, which the host writes once it has taken the screenshot (on a
// simulator: `xcrun simctl io <udid> screenshot`, then a touch in the
// app's data container). The workouts it starts are discarded and the
// routine edits are left unsaved, so the demo data is as it was; the rest
// alert card's answer and the theme are put back at the end.
//
// Note: `flutter test` on a device uninstalls the app when the run ends,
// and the install's data goes with it (whatever this test leaves alone).
// Run it on a simulator kept for testing; `flutter run
// --dart-define=DEMO_DATA=true` afterwards brings the demo data back.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path_provider/path_provider.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:wakelock_plus/wakelock_plus.dart';
import 'package:workout_tracker/main.dart' as app;
import 'package:workout_tracker/screens/active_session_screen.dart';
import 'package:workout_tracker/screens/home_screen.dart';
import 'package:workout_tracker/screens/main_shell.dart';
import 'package:workout_tracker/screens/routine_builder_screen.dart';
import 'package:workout_tracker/screens/settings_screen.dart';
import 'package:workout_tracker/services/install_marker.dart';
import 'package:workout_tracker/state/active_session_controller.dart';
import 'package:workout_tracker/state/rest_store.dart';
import 'package:workout_tracker/state/rest_timer_controller.dart';
import 'package:workout_tracker/state/settings_controller.dart';
import 'package:workout_tracker/widgets/glass_nav_bar.dart';
import 'package:workout_tracker/widgets/main_drawer.dart';
import 'package:workout_tracker/widgets/rest_alert_cards.dart';
import 'package:workout_tracker/widgets/rest_plan_strip.dart';
import 'package:workout_tracker/widgets/rest_timer_bar.dart';
import 'package:workout_tracker/widgets/session/exercise_card.dart';
import 'package:workout_tracker/widgets/session/set_dock.dart';

import '../test/support/builder.dart';

const _shots = bool.fromEnvironment('REST_SHOTS');
const _routine = 'Push Day';
const _bench = 'Barbell Bench Press';

late WidgetTester _t;
late Directory _acks;

/// Pumps frames for [d] of real time (a running rest never lets
/// `pumpAndSettle` finish).
Future<void> _pumpFor(Duration d) async {
  final end = DateTime.now().add(d);
  while (DateTime.now().isBefore(end)) {
    await _t.pump(const Duration(milliseconds: 16));
  }
}

/// [atLeast] of frames, then more while an animation runs, for at most 5 s.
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

/// Taps [f] where it is, as a lifter would: `ensureVisible` lines its
/// target up with the top of the list even when it is already in view,
/// which would leave the screenshots scrolled.
Future<void> _tapInPlace(Finder f) async {
  await _t.tap(f.first);
  await _settle();
}

/// Closes the route on top, as the system back gesture does.
Future<void> _back() async {
  final nav = _t.state<NavigatorState>(find.byType(Navigator).last);
  await nav.maybePop();
  await _settle();
}

Future<void> _step(String name, Future<void> Function() body) async {
  debugPrint('REST ▶ $name');
  await body();
  debugPrint('REST ✓ $name');
}

/// Holds the screen for the host's screenshot [name] (see the file's
/// comment); nothing without REST_SHOTS.
Future<void> _shot(String name) async {
  if (!_shots) return;
  await _settle(const Duration(milliseconds: 400));
  final ack = File('${_acks.path}/$name');
  if (ack.existsSync()) ack.deleteSync();
  debugPrint('REST SHOT $name');
  final end = DateTime.now().add(const Duration(seconds: 30));
  while (!ack.existsSync()) {
    if (DateTime.now().isAfter(end)) fail('No screenshot taken for $name');
    await _t.pump(const Duration(milliseconds: 50));
  }
}

BuildContext get _shell => _t.element(find.byType(MainShell));
BuildContext get _session => _t.element(find.byType(SetDock));
ActiveSessionController get _c => Provider.of<ActiveSessionController>(_session, listen: false);
RestTimerController get _rest => Provider.of<RestTimerController>(_session, listen: false);

Future<void> _tab(String label) =>
    _tap(find.descendant(of: find.byType(GlassNavBar), matching: find.text(label)));

/// The Routines tab's card for [name].
Finder _routineCard(String name) => find.ancestor(
    of: find.text(name), matching: find.byWidgetPredicate((w) => w.runtimeType.toString() == '_RoutineCard'));

/// [exercise]'s card in the workout.
Finder _sessionCard(String exercise) =>
    find.ancestor(of: find.text(exercise), matching: find.byType(SessionExerciseCard));

Finder get _restRow => find.bySemanticsLabel(RegExp(r'^Rest .*, change$'));

Future<void> _openDrawer() async {
  final avatar = find.byTooltip('Open navigation menu');
  if (avatar.evaluate().isEmpty) {
    await _tab('Home');
    await _t.scrollUntilVisible(avatar, -300,
        scrollable: find.descendant(of: find.byType(HomeScreen), matching: find.byType(Scrollable)).first);
  }
  await _tap(avatar);
  await _waitFor(find.byType(MainDrawer));
}

/// Taps the dock's Log once and lets the set land.
Future<void> _log() async {
  await _t.tap(find.byType(LogSetButton));
  await _settle(const Duration(milliseconds: 900));
}

String get _logLabel => _t.widget<LogSetButton>(find.byType(LogSetButton)).label;

/// Scrolls [f] (in a lazily built list) to near the top of [scrollable].
Future<void> _scrollTo(Finder f, Finder scrollable) async {
  await _t.scrollUntilVisible(f, 200, scrollable: scrollable);
  await Scrollable.ensureVisible(_t.element(f.first), alignment: 0.05);
  await _settle();
}

Future<void> _pass(String mode) async {
  await _shell.read<SettingsController>().setThemeMode(mode == 'dark' ? ThemeMode.dark : ThemeMode.light);
  await _settle();

  await _step('$mode: builder: the rest row, the per-set strip and the rest picker', () async {
    await _tab('Routines');
    await _tap(find.text(_routine));
    await _waitFor(find.byType(RoutineBuilderScreen));
    expect(find.text('Edit routine'), findsOneWidget);
    // H9/H16: the card's rest row opens the per-set strip in a sheet.
    await _tap(find.descendant(of: builderCard(_bench), matching: _restRow));
    await _waitFor(find.text('Rest for $_bench'));
    final boxes = _t.widgetList<RestBox>(find.byType(RestBox)).toList();
    // 4 working sets: after 1, after 2, after 3, → Next.
    expect(boxes.length, 4, reason: 'max(1, n − 1) boxes plus → Next');
    await _tap(find.bySemanticsLabel(RegExp(r'^Rest after set 3,')));
    await _waitFor(find.byType(RestPresetChips));
    expect(find.text('Rest after set 3'), findsWidgets);
    await _shot('${mode}_03_builder_rest_picker');
    // A preset picks at once: set 3 becomes custom, only it.
    await _t.tap(find.descendant(of: find.byType(RestPresetChips).last, matching: find.text('2:00')));
    await _settle();
    expect(find.text('Rest for $_bench'), findsOneWidget);
    // Box 1 the default, box 2 following it, box 3 the 2:00 picked. (The
    // demo seed's → Next is custom; an older install's follows Settings.)
    final after = _t.widgetList<RestBox>(find.byType(RestBox)).toList();
    expect([for (final b in after.take(3)) b.style],
        [RestBoxStyle.standard, RestBoxStyle.ghost, RestBoxStyle.custom]);
    expect(after[2].seconds, 120);
    expect(after[1].seconds, after[0].seconds, reason: 'a ghost shows set 1\'s rest');
    await _shot('${mode}_02_builder_per_set_strip');
    await _back();
    await _waitGone(find.text('Rest for $_bench'));
    expect(find.descendant(of: builderCard(_bench), matching: find.textContaining(' custom')), findsOneWidget);
    // The whole card from its header down.
    await Scrollable.ensureVisible(_t.element(builderCard(_bench)));
    await _settle();
    await _shot('${mode}_01_builder_card_rest_row');
    // Unsaved: leaving asks, and Discard keeps the routine as it was.
    await _back();
    await _waitFor(find.text('Discard changes?'));
    await _tap(find.text('Discard').last);
    await _waitGone(find.byType(RoutineBuilderScreen));
  });

  await _step('$mode: the permission card before set 1', () async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(RestStore.permissionAskedKey);
    await prefs.remove(RestStore.permissionDeclinedKey);
    await _tab('Routines');
    await _tap(find.descendant(of: _routineCard(_routine), matching: find.text('Start workout')));
    await _waitFor(find.byType(ActiveSessionScreen));
    await _settle(const Duration(seconds: 1));
    expect(find.byType(RestPermissionCard), findsOneWidget);
    expect(find.textContaining('Hear when rest is over'), findsOneWidget);
    expect(find.text('Allow'), findsOneWidget);
    expect(find.text('Not now'), findsOneWidget);
    expect(await WakelockPlus.enabled, isTrue, reason: 'H22: the screen stays awake in a workout');
    await _shot('${mode}_04_permission_card');
    await _tapInPlace(find.text('Not now'));
    await _waitGone(find.textContaining('Hear when rest is over'));
  });

  await _step('$mode: idle: no rest panel; the header ⏱ starts previewRest(focus)', () async {
    // The card went with Not now: the exercise's header is in view.
    expect(_t.getTopLeft(find.descendant(of: _sessionCard(_bench), matching: _restRow)).dy,
        greaterThan(_t.getBottomLeft(find.byTooltip('Start rest')).dy));
    expect(find.byKey(RestTimerBar.runningKey), findsNothing);
    expect(find.byKey(RestTimerBar.overtimeKey), findsNothing);
    expect(find.byKey(RestTimerBar.workoutDoneKey), findsNothing);
    expect(find.byTooltip('Start rest'), findsOneWidget);
    await _shot('${mode}_05_workout_idle');
    final focus = _c.focusedExercise!;
    final preview = _c.previewRest(focus);
    await _t.tap(find.byTooltip('Start rest'));
    await _settle();
    expect(_rest.isRunning, isTrue);
    expect(_rest.totalSeconds, preview.seconds, reason: 'the ⏱ starts the rest the card row shows');
    await _t.tap(find.bySemanticsLabel('Skip rest'));
    await _settle();
    expect(find.byKey(RestTimerBar.runningKey), findsNothing);
  });

  await _step('$mode: resting after set 1: countdown, Next, −15 / +15 / Skip', () async {
    expect(_logLabel, 'Log warm-up');
    await _log();
    await _log();
    expect(_logLabel, 'Log set 1');
    await _log();
    await _waitFor(find.byKey(RestTimerBar.runningKey));
    expect(_rest.totalSeconds, 180, reason: 'the bench rests 3:00 after each set');
    expect(find.textContaining('Next: Set 2'), findsOneWidget);
    for (final l in ['15 seconds less rest', '15 seconds more rest', 'Skip rest']) {
      expect(find.bySemanticsLabel(l), findsOneWidget);
    }
    expect(find.byKey(RestTimerBar.edgeLineKey), findsOneWidget);
    expect(find.byKey(RestProgressLine.headerKey), findsOneWidget);
    await _shot('${mode}_06_resting');
  });

  await _step('$mode: −15 offers "Keep 2:45"', () async {
    await _t.tap(find.bySemanticsLabel('15 seconds less rest'));
    await _settle();
    expect(find.text('Keep 2:45'), findsOneWidget);
    await _shot('${mode}_07_resting_keep');
  });

  await _step('$mode: the card\'s rest sheet (this workout only)', () async {
    await _tapInPlace(find.descendant(of: _sessionCard(_bench), matching: _restRow));
    await _waitFor(find.text('Rest for $_bench'));
    expect(find.textContaining('Applies to this workout'), findsOneWidget);
    final boxes = _t.widgetList<RestBox>(find.byType(RestBox)).toList();
    expect(boxes.first.enabled, isFalse, reason: 'set 1 is done');
    expect(boxes.where((b) => b.highlighted).length, 1, reason: 'the next set\'s box');
    await _shot('${mode}_08_card_rest_sheet');
    await _back();
    await _waitGone(find.text('Rest for $_bench'));
  });

  await _step('$mode: overtime: "Go" counting up, Done', () async {
    while (_rest.isRunning && _rest.remainingSeconds > 17) {
      await _t.tap(find.bySemanticsLabel('15 seconds less rest'));
      await _pumpFor(const Duration(milliseconds: 150));
    }
    expect(_rest.isRunning, isTrue);
    await _waitFor(find.byKey(RestTimerBar.overtimeKey), timeout: const Duration(seconds: 25));
    await _pumpFor(const Duration(milliseconds: 2500));
    expect(find.textContaining('Go · $_bench set 2'), findsOneWidget);
    expect(find.bySemanticsLabel('Done resting'), findsOneWidget);
    await _shot('${mode}_09_overtime');
  });

  await _step('$mode: the final set: no rest, "All sets done"', () async {
    var logs = 0;
    while (find.byKey(RestTimerBar.workoutDoneKey).evaluate().isEmpty) {
      if (++logs > 40) fail('Still not done after 40 sets');
      await _log();
    }
    expect(_c.workoutComplete, isTrue);
    expect(_rest.isRunning || _rest.isOvertime, isFalse, reason: 'no rest after the final set');
    expect(find.text('All sets done'), findsOneWidget);
    expect(find.bySemanticsLabel('Finish workout'), findsOneWidget);
    await _shot('${mode}_10_all_sets_done');
  });

  await _step('$mode: discard the test workout', () async {
    final list = find.descendant(of: find.byType(ActiveSessionScreen), matching: find.byType(Scrollable)).first;
    await _t.scrollUntilVisible(find.text('Discard workout'), 300, scrollable: list);
    await _tap(find.text('Discard workout'));
    await _waitFor(find.text('Discard this workout?'));
    await _tap(find.text('Discard').last);
    await _waitGone(find.byType(ActiveSessionScreen));
    expect(await WakelockPlus.enabled, isFalse, reason: 'the screen may sleep again');
  });

  await _step('$mode: Settings › Rest timer', () async {
    await _openDrawer();
    await _tap(find.descendant(of: find.byType(MainDrawer), matching: find.text('Settings')));
    await _waitFor(find.byType(SettingsScreen));
    final list = find.descendant(of: find.byType(SettingsScreen), matching: find.byType(Scrollable)).first;
    await _scrollTo(find.text('Rest timer').first, list);
    expect(find.text('For new routines and freeform workouts.'), findsOneWidget);
    expect(find.text('Big lifts'), findsOneWidget, reason: 'Intermediate: two default rests');
    await _shot('${mode}_11_settings_rest_timer');
    await _scrollTo(find.text('Before next exercise'), list);
    expect(find.text('Alert when rest ends'), findsOneWidget);
    await _shot('${mode}_12_settings_rest_timer_more');
    await _back();
    await _waitGone(find.byType(SettingsScreen));
  });
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('P4 rest flows, dark and light', (tester) async {
    _t = tester;
    final prefs = await SharedPreferences.getInstance();
    await InstallMarker.resetIfNewInstall(prefs, await InstallMarker.directory());
    final askedBefore = prefs.getBool(RestStore.permissionAskedKey);
    final declinedBefore = prefs.getBool(RestStore.permissionDeclinedKey);
    final exactBefore = prefs.getBool(RestStore.exactAskedKey);
    final themeBefore = prefs.getString(SettingsController.themeModeKey);
    // No exact-alarm step on top of the card (it doesn't exist on iOS; on
    // Android 12+ it would open a system page).
    await prefs.setBool(RestStore.exactAskedKey, true);
    _acks = Directory('${(await getApplicationDocumentsDirectory()).path}/rest_shots')..createSync(recursive: true);
    await app.main();
    await _waitFor(find.byType(MainShell));
    await _settle();
    try {
      for (final mode in ['dark', 'light']) {
        await _pass(mode);
      }
    } finally {
      Future<void> put(String key, Object? v) => switch (v) {
            null => prefs.remove(key),
            final bool b => prefs.setBool(key, b),
            final String s => prefs.setString(key, s),
            _ => Future.value(),
          };
      await put(RestStore.permissionAskedKey, askedBefore);
      await put(RestStore.permissionDeclinedKey, declinedBefore);
      await put(RestStore.exactAskedKey, exactBefore);
      await put(SettingsController.themeModeKey, themeBefore);
    }
  });
}
