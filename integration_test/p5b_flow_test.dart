// P5b's progression, calibration, swaps, form cues, "Next time" and
// level-up, walked through the real app on a phone or simulator. On a fresh
// install with the demo data (Alex Demo, Intermediate, who has said yes to
// suggestions on their own routines):
//
//   xcrun simctl uninstall <device> com.csen1114.workoutTracker
//   flutter test integration_test/p5b_flow_test.dart \
//     --dart-define=DEMO_DATA=true -d <device>
//
// 1. Intermediate, Push Day: the chip "Try … · Use", Why?, Use; the ⋮ sheet's
//    Replace exercise before set 1 (in place) and after a set (the card
//    closes, the new exercise goes below); the summary's "Next time" and
//    the change set's replace; the builder's Progression row and sheet;
//    Training settings' readiness line and "Suggestions on your own
//    routines".
// 2. Intermediate who hasn't answered §4.7's question, Leg Day: no chip on
//    their own routine; the summary asks once, and Turn on fills "Next time".
// 3. Beginner (switched in code; P5a's tests cover the switch sheet), Pull
//    Day: the applied chip with Undo, the form cue and "More tips";
//    calibration on an exercise never done ("Finding your weight", Easy
//    moves the next set up); the summary's "Next time" with "Targets
//    updated" and Undo; the level-up card and its Preview & switch sheet;
//    Training settings' "Ready for Intermediate".
//
// Each step prints "P5B ✓ <step>" as it passes. With
// --dart-define=P5B_SHOTS=true each screen worth a picture is shown in dark
// and then light mode; for each it prints "P5B SHOT <name>" and waits (up to
// 30 s, pumping frames) for a file of that name in the app's
// Documents/p5b_shots folder, which the host writes once it has taken the
// screenshot (`xcrun simctl io <udid> screenshot`, then a touch in the app's
// data container). The screenshots in docs/devices/p5b/ were taken so.
//
// The workouts it finishes stay in History (the demo data changes); the
// routines are kept as they were (Keep original, targets put back).
// `flutter test` on a device uninstalls the app when the run ends.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path_provider/path_provider.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:workout_tracker/main.dart' as app;
import 'package:workout_tracker/models/experience_level.dart';
import 'package:workout_tracker/models/feature.dart';
import 'package:workout_tracker/screens/active_session_screen.dart';
import 'package:workout_tracker/screens/home_screen.dart';
import 'package:workout_tracker/screens/main_shell.dart';
import 'package:workout_tracker/screens/routine_builder_screen.dart';
import 'package:workout_tracker/screens/settings_screen.dart';
import 'package:workout_tracker/screens/training_settings_screen.dart';
import 'package:workout_tracker/screens/workout_summary_screen.dart';
import 'package:workout_tracker/services/install_marker.dart';
import 'package:workout_tracker/services/nudge_queue.dart';
import 'package:workout_tracker/state/active_session_controller.dart';
import 'package:workout_tracker/state/library_store.dart';
import 'package:workout_tracker/state/settings_controller.dart';
import 'package:workout_tracker/state/training_profile.dart';
import 'package:workout_tracker/widgets/glass_nav_bar.dart';
import 'package:workout_tracker/widgets/level_up_card.dart';
import 'package:workout_tracker/widgets/main_drawer.dart';
import 'package:workout_tracker/widgets/next_time_list.dart';
import 'package:workout_tracker/widgets/session/effort_row.dart';
import 'package:workout_tracker/widgets/session/exercise_card.dart';
import 'package:workout_tracker/widgets/session/set_dock.dart';
import 'package:workout_tracker/widgets/suggestion_chip.dart';

const _shots = bool.fromEnvironment('P5B_SHOTS');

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

Future<void> _tap(Finder f) async {
  await _t.ensureVisible(f.first);
  await _t.pump();
  await _t.tap(f.first);
  await _settle();
}

/// Taps [f] where it is, as a lifter would (no scrolling first).
Future<void> _tapInPlace(Finder f) async {
  await _t.tap(f.first);
  await _settle();
}

Future<void> _back() async {
  final nav = _t.state<NavigatorState>(find.byType(Navigator).last);
  await nav.maybePop();
  await _settle();
}

Future<void> _step(String name, Future<void> Function() body) async {
  debugPrint('P5B ▶ $name');
  await body();
  debugPrint('P5B ✓ $name');
}

BuildContext get _root => _t.element(find.byType(Navigator).first);
T _read<T>() => Provider.of<T>(_root, listen: false);
ActiveSessionController get _c =>
    Provider.of<ActiveSessionController>(_t.element(find.byType(SetDock)), listen: false);

/// Dark, then light: holds still for the host's screenshot of each (see
/// the file's comment); nothing without P5B_SHOTS.
Future<void> _shot(String name) async {
  if (!_shots) return;
  final settings = _read<SettingsController>();
  for (final mode in [ThemeMode.dark, ThemeMode.light]) {
    await settings.setThemeMode(mode);
    await _settle(const Duration(milliseconds: 700));
    final tag = '${name}_${mode.name}';
    final ack = File('${_acks.path}/$tag');
    if (ack.existsSync()) ack.deleteSync();
    debugPrint('P5B SHOT $tag');
    final end = DateTime.now().add(const Duration(seconds: 30));
    while (!ack.existsSync()) {
      if (DateTime.now().isAfter(end)) fail('No screenshot taken for $tag');
      await _t.pump(const Duration(milliseconds: 50));
    }
  }
  await settings.setThemeMode(ThemeMode.dark);
  await _settle(const Duration(milliseconds: 400));
}

String _name(String id) => _read<LibraryStore>().find(id)?.name ?? id;

Future<void> _tab(String label) =>
    _tap(find.descendant(of: find.byType(GlassNavBar), matching: find.text(label)));

Future<void> _trainingSettings() async {
  final avatar = find.byTooltip('Open navigation menu');
  if (avatar.evaluate().isEmpty) {
    await _tab('Home');
    await _t.scrollUntilVisible(avatar, -300,
        scrollable: find.descendant(of: find.byType(HomeScreen), matching: find.byType(Scrollable)).first);
  }
  await _tap(avatar);
  await _waitFor(find.byType(MainDrawer));
  await _tap(find.descendant(of: find.byType(MainDrawer), matching: find.text('Settings')));
  await _waitFor(find.byType(SettingsScreen));
  await _tap(find.byType(TrainingSettingsEntry));
  await _waitFor(find.byType(TrainingSettingsScreen));
}

/// Leaves Training settings and Settings for the tabs.
Future<void> _leaveSettings() async {
  await _back();
  await _waitFor(find.byType(SettingsScreen));
  await _back();
  await _waitFor(find.byType(MainShell));
}

/// The card of [exerciseName] in the workout.
Finder _card(String exerciseName) =>
    find.ancestor(of: find.byTooltip('Options for $exerciseName'), matching: find.byType(SessionExerciseCard));

Finder _chipOf(String exerciseName) =>
    find.descendant(of: _card(exerciseName), matching: find.byType(SuggestionChip));

/// The card's chip's Use or Undo.
Finder _chipAction(String exerciseName, String label) =>
    find.descendant(of: _chipOf(exerciseName), matching: find.text(label));

/// The chip's words (they open Why?).
Finder _chipWords(String exerciseName) =>
    find.descendant(of: _chipOf(exerciseName), matching: find.byType(InkWell)).first;

Future<void> _log() async {
  await _t.tap(find.byType(LogSetButton));
  await _settle(const Duration(milliseconds: 900));
}

String get _logLabel => _t.widget<LogSetButton>(find.byType(LogSetButton)).label;

/// Logs [exerciseName]'s planned sets with the dock, from its focused row
/// (the last card keeps the focus once its sets are done, and Log there
/// would add a set). [before] runs before each log (a ± on the dock).
Future<void> _logAllOf(String exerciseName, {Future<void> Function(int set)? before}) async {
  for (var i = 0; i < 8; i++) {
    final e = _c.exercises.firstWhere((e) => e.exercise.name == exerciseName && e.switchedTo == null);
    if (!identical(_c.focusedExercise, e)) return;
    if (e.completedSets >= (e.plannedSets ?? e.rowCount)) return;
    await before?.call(i);
    await _log();
  }
}

/// Taps the dock's + for [what] ('Weight' or 'Reps') [times] times.
Future<void> _plus(String what, int times) async {
  for (var i = 0; i < times; i++) {
    await _t.tap(find.bySemanticsLabel(RegExp('^Increase $what')).first);
    await _pumpFor(const Duration(milliseconds: 150));
  }
  await _settle(const Duration(milliseconds: 300));
}

/// The card's ⋮ sheet, then one of its rows.
Future<void> _menu(String exerciseName) async {
  await _t.ensureVisible(find.byTooltip('Options for $exerciseName'));
  await _settle(const Duration(milliseconds: 300));
  await _tapInPlace(find.byTooltip('Options for $exerciseName'));
  await _waitFor(find.text('Replace exercise'));
}

/// Picks [exerciseName] in the open swap sheet.
Future<void> _pickSwap(String exerciseName) async {
  final row = find.widgetWithText(ListTile, exerciseName);
  await _t.ensureVisible(row.first);
  await _settle(const Duration(milliseconds: 300));
  await _tapInPlace(row);
  await _settle(const Duration(seconds: 1));
}

Future<void> _finishWorkout() async {
  await _t.tap(find.text('Finish').first);
  await _settle(const Duration(seconds: 1));
  if (find.byType(WorkoutSummaryScreen).evaluate().isEmpty && find.text('Finish').evaluate().length > 1) {
    await _t.tap(find.text('Finish').last);
  }
  await _waitFor(find.byType(WorkoutSummaryScreen));
  await _settle(const Duration(seconds: 2));
}

Finder get _summaryScroll =>
    find.descendant(of: find.byType(WorkoutSummaryScreen), matching: find.byType(Scrollable)).first;

/// Scrolls the summary until [f] is in view, a little below the top.
Future<void> _summaryShow(Finder f) async {
  await _t.scrollUntilVisible(f, 250, scrollable: _summaryScroll);
  await _settle(const Duration(milliseconds: 300));
}

Future<void> _summaryDone() async {
  final keep = find.text('Keep original');
  if (keep.evaluate().isNotEmpty) {
    await _summaryShow(keep);
    await _tapInPlace(keep);
    await _settle(const Duration(seconds: 1));
  }
  await _tapInPlace(find.text('Done'));
  await _waitFor(find.byType(MainShell));
  await _settle();
}

Future<void> _startUpNext(String routine) async {
  await _tab('Home');
  await _t.scrollUntilVisible(find.widgetWithText(ElevatedButton, 'Start workout'), -300,
      scrollable: find.descendant(of: find.byType(HomeScreen), matching: find.byType(Scrollable)).first);
  expect(find.text(routine), findsWidgets, reason: 'Up next is $routine');
  await _tap(find.widgetWithText(ElevatedButton, 'Start workout'));
  await _waitFor(find.byType(ActiveSessionScreen));
  await _waitFor(find.byType(SetDock));
  await _settle(const Duration(seconds: 2));
  final route = ModalRoute.of(_t.element(find.byType(ActiveSessionScreen)))!;
  expect(route.isCurrent, isTrue);
}

void _dumpChips() {
  for (final e in _c.exercises) {
    final s = _c.suggestionOf(e);
    debugPrint('P5B   ${e.exercise.name}: '
        '${s == null ? 'no plan' : '${s.suggestion.action.name} ${s.suggestion.weightKg} kg × ${s.suggestion.reps}, '
            'applied ${s.plan.applied}, canToggle ${s.canToggle}, calibrating ${s.plan.calibration != null}'}');
  }
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('P5b: suggestions, swaps, cues, calibration, Next time, level-up', (tester) async {
    _t = tester;
    final prefs = await SharedPreferences.getInstance();
    await InstallMarker.resetIfNewInstall(prefs, await InstallMarker.directory());
    // The rest-alert card answered before (as the demo script does).
    await prefs.setBool('rest.permissionAsked', true);
    await prefs.setBool('rest.exactAsked', true);
    _acks = Directory('${(await getApplicationDocumentsDirectory()).path}/p5b_shots')..createSync(recursive: true);
    await app.main();
    await _waitFor(find.byType(MainShell));
    await _settle();
    final training = _read<TrainingProfile>();
    expect(training.effectiveLevel, ExperienceLevel.intermediate, reason: 'the demo lifter');
    expect(training.suggestOwnRoutines, isTrue);

    final bench = _name('seed-bench-press');
    final dbBench = _name('fedb-Dumbbell_Bench_Press');
    final ohp = _name('seed-overhead-press');
    final dbOhp = _name('fedb-Dumbbell_Shoulder_Press');
    final pushdown = _name('seed-tricep-pushdown');

    // ---- 1. Intermediate, Push Day -------------------------------------
    // The lift whose chip offers Use (the demo's numbers decide which).
    late String useOn;
    await _step('Intermediate: Push Day opens with "Try … · Use"', () async {
      await _startUpNext('Push Day');
      _dumpChips();
      expect(find.byType(SuggestionChip), findsWidgets, reason: 'the demo lifter said yes');
      useOn = [bench, ohp, pushdown].firstWhere((n) => _chipAction(n, 'Use').evaluate().isNotEmpty,
          orElse: () => fail('no chip offers Use'));
      debugPrint('P5B Use is offered on $useOn');
      expect(find.descendant(of: _chipOf(useOn), matching: find.textContaining('Try ')), findsOneWidget);
      expect(find.byType(EffortRow), findsOneWidget);
      if (useOn != bench) {
        await _t.ensureVisible(_card(useOn));
        await _settle(const Duration(milliseconds: 300));
      }
      await _shot('01_i_chip_try_use');
    });

    await _step('Why?: the reason, the last two workouts, the rule and the cap', () async {
      await _tapInPlace(_chipWords(useOn));
      await _waitFor(find.text('Not today'));
      expect(find.text('How it moves'), findsOneWidget);
      await _shot('02_i_why_sheet');
      await _tapInPlace(find.text('Not today'));
      expect(find.text('Not today'), findsNothing);
    });

    await _step('Use: the rows take the suggestion, the chip offers Undo', () async {
      await _tapInPlace(_chipAction(useOn, 'Use'));
      expect(_chipAction(useOn, 'Undo'), findsOneWidget);
      expect(find.descendant(of: _chipOf(useOn), matching: find.textContaining('Why?')), findsOneWidget);
      await _shot('03_i_chip_used_undo');
    });

    await _step('⋮ sheet: Replace exercise second, after Reorder', () async {
      await _menu(ohp);
      expect(find.text('Reorder exercises'), findsOneWidget);
      expect(find.text('More tips'), findsNothing, reason: 'form cues are off for Intermediates');
      final reorderY = tester.getTopLeft(find.text('Reorder exercises')).dy;
      expect(tester.getTopLeft(find.text('Replace exercise')).dy, greaterThan(reorderY));
      await _shot('04_i_exercise_menu');
    });

    await _step('Replace before set 1: the swaps for the movement, picked in place', () async {
      await _tapInPlace(find.text('Replace exercise'));
      await _waitFor(find.text('Replace $ohp'));
      expect(find.text('Its sets, rest and targets carry over to the new exercise.'), findsOneWidget);
      expect(find.textContaining('Same movement · '), findsOneWidget);
      expect(find.text('Search all exercises'), findsOneWidget);
      await _shot('05_i_swap_sheet_before_set');
      await _pickSwap(dbOhp);
      expect(find.byTooltip('Options for $ohp'), findsNothing);
      expect(find.byTooltip('Options for $dbOhp'), findsOneWidget);
      await _t.ensureVisible(_card(dbOhp));
      await _settle(const Duration(milliseconds: 300));
      _dumpChips();
      await _shot('06_i_swapped_in_place');
    });

    await _step('Replace after a set: the card keeps it and closes, the new one goes below', () async {
      await _t.ensureVisible(_card(bench));
      await _settle(const Duration(milliseconds: 300));
      // Push Day's bench: two warm-ups, then set 1.
      for (var i = 0; i < 3; i++) {
        await _log();
      }
      expect(_c.exercises.first.sets.length, 3);
      await _menu(bench);
      await _tapInPlace(find.text('Replace exercise'));
      await _waitFor(find.text('Replace $bench'));
      // The two warm-ups and set 1 stay; the 3 working sets left move.
      expect(find.textContaining(RegExp('logged sets? stays? on $bench\\. The new exercise goes below it with')),
          findsOneWidget);
      await _shot('07_i_swap_sheet_after_set');
      await _pickSwap(dbBench);
      expect(find.text('Switched to $dbBench'), findsOneWidget);
      expect(find.byTooltip('Options for $dbBench'), findsOneWidget);
      expect(_c.focusedExercise?.exercise.name, dbBench, reason: 'the dock moves to the new card');
      await _shot('08_i_switched_after_set');
    });

    await _step('Log the rest; Finish: "Next time" and the change set\'s replace', () async {
      // Their weights from nothing (Intermediate: 0 with a hint): set 1 by
      // hand, the sets after it follow.
      await _logAllOf(dbBench, before: (i) async => i == 0 ? _plus('Weight', 8) : null);
      await _logAllOf(dbOhp, before: (i) async => i == 0 ? _plus('Weight', 6) : null);
      await _logAllOf(pushdown);
      expect(_c.exercises.last.completedSets, 3, reason: 'no set past the plan');
      await _finishWorkout();
      await _waitFor(find.byType(NextTimeList), timeout: const Duration(seconds: 10));
      await _shot('09_i_summary_top');
      await _summaryShow(find.byType(NextTimeList));
      await _shot('10_i_summary_next_time');
      // The change set opens on a tap ("N changes · M selected · Details").
      final details = find.textContaining(' selected · Details');
      await _summaryShow(details);
      await _tapInPlace(details);
      final replace = find.textContaining('Replace $bench with $dbBench');
      expect(replace, findsOneWidget);
      await _summaryShow(replace);
      await _shot('11_i_summary_change_set_replace');
      await _summaryDone();
    });

    await _step('Builder: "Progression: Auto" and its sheet', () async {
      await _tab('Routines');
      await _tap(find.text('Push Day'));
      await _waitFor(find.byType(RoutineBuilderScreen));
      await _settle(const Duration(seconds: 1));
      final row = find.text('Progression: Auto');
      expect(row, findsWidgets);
      await _t.ensureVisible(row.first);
      await _settle(const Duration(milliseconds: 300));
      await _shot('12_i_builder_progression_row');
      await _tapInPlace(row);
      await _waitFor(find.text('Rep range'));
      expect(find.text('Linear'), findsWidgets);
      expect(find.text('Off'), findsWidgets);
      await _shot('13_i_builder_progression_sheet');
      await _back();
      await _back();
      if (find.byType(RoutineBuilderScreen).evaluate().isNotEmpty) {
        debugPrint('P5B the builder asked before leaving');
        await _tapInPlace(find.textContaining('Discard'));
      }
      expect(find.byType(RoutineBuilderScreen), findsNothing, reason: 'nothing was changed');
    });

    await _step('Training settings: the readiness line and the suggestions switch', () async {
      await _trainingSettings();
      expect(find.textContaining('Toward Advanced:'), findsOneWidget);
      await _shot('14_i_training_settings_readiness');
      final sw = find.text('Suggestions on your own routines');
      await _t.scrollUntilVisible(sw, 250,
          scrollable:
              find.descendant(of: find.byType(TrainingSettingsScreen), matching: find.byType(Scrollable)).first);
      await _settle(const Duration(milliseconds: 300));
      await _shot('15_i_training_settings_suggestions');
      await _leaveSettings();
    });

    // ---- 2. The opt-in question ----------------------------------------
    await _step("Unanswered: no chip on their own routine; the summary asks once", () async {
      await prefs.remove('training.suggestOwnRoutines');
      await prefs.remove('training.suggestOwnRoutinesAsked');
      expect(training.suggestOwnRoutinesAsked, isFalse);
      await _startUpNext('Leg Day');
      _dumpChips();
      expect(find.byType(SuggestionChip), findsNothing, reason: 'no suggestions until they opt in');
      // Every set at least a rep up on last time: a hit (§4.7), so the
      // Beginner's Leg Day below adds weight.
      await _logAllOf(_name('seed-back-squat'), before: (_) => _plus('Reps', 1));
      await _finishWorkout();
      final ask = find.text('Want weight suggestions on your own routines?');
      await _waitFor(ask);
      await _summaryShow(ask);
      await _shot('16_q_summary_question');
      await _tapInPlace(find.text('Turn on'));
      await _waitFor(find.byType(NextTimeList), timeout: const Duration(seconds: 10));
      expect(training.suggestOwnRoutines, isTrue);
      await _summaryShow(find.textContaining('Suggestions are on for your own routines'));
      await _shot('17_q_summary_turned_on');
      await _summaryDone();
    });

    // ---- 3. Beginner ---------------------------------------------------
    await _step('Beginner: Pull Day opens with the suggestion applied, a cue, the faces', () async {
      await training.setLevel(ExperienceLevel.beginner);
      // Seven weeks at the level and no switch-down pause, so the level-up
      // rule can be met from the demo's history (§4.10).
      await prefs.setInt('training.levelSetAt',
          DateTime.now().subtract(const Duration(days: 49)).millisecondsSinceEpoch);
      await prefs.remove('training.levelUp.switchedDownAt');
      debugPrint('P5B effort scale: ${training.effortScale.name}');
      await _startUpNext('Pull Day');
      _dumpChips();
      final pulldown = _name('seed-lat-pulldown');
      expect(_chipOf(pulldown), findsOneWidget);
      expect(find.bySemanticsLabel(RegExp(r'^Rest .*, change$')), findsNothing, reason: 'no rest controls');
      expect(find.bySemanticsLabel(RegExp(r'^Form tip: ')), findsWidgets);
      await _shot('18_b_session_applied_cue');
    });

    final pulldown = _name('seed-lat-pulldown');
    final closeGrip = _name('fedb-Close-Grip_Front_Lat_Pulldown');
    final row = _name('seed-seated-cable-row');
    final curl = _name('seed-bicep-curl');

    await _step('Why? for a Beginner', () async {
      await _t.ensureVisible(_card(row));
      await _settle(const Duration(milliseconds: 300));
      await _tapInPlace(_chipWords(row));
      await _waitFor(find.text('Got it'));
      await _shot('19_b_why_sheet');
      await _tapInPlace(find.text('Got it'));
    });

    await _step('⋮ sheet: "More tips" first, closed until tapped', () async {
      await _menu(pulldown);
      expect(find.text('More tips'), findsOneWidget);
      expect(find.textContaining('•  '), findsNothing, reason: 'never opens by itself');
      await _tapInPlace(find.text('More tips'));
      expect(find.textContaining('•  '), findsWidgets);
      await _shot('20_b_menu_more_tips');
    });

    await _step('Replace with an exercise never done: "Finding your weight"', () async {
      await _t.ensureVisible(find.text('Replace exercise'));
      await _tapInPlace(find.text('Replace exercise'));
      await _waitFor(find.text('Replace $pulldown'));
      await _pickSwap(closeGrip);
      _dumpChips();
      expect(find.byTooltip('Options for $closeGrip'), findsOneWidget);
      expect(
          find.descendant(
              of: _card(closeGrip), matching: find.textContaining(RegExp('Pick a weight or pin|Finding your weight'))),
          findsOneWidget);
      await _t.ensureVisible(_card(closeGrip));
      await _settle(const Duration(milliseconds: 300));
      await _shot('21_b_calibrating');
    });

    await _step('Calibration: set 1 rated Easy moves the next set up a step', () async {
      expect(_logLabel, 'Log set 1');
      final before = _c.exercises.first;
      await _log();
      final easy = find.descendant(of: find.byType(EffortRow), matching: find.text('Easy'));
      expect(easy, findsOneWidget);
      await _tapInPlace(easy);
      await _settle(const Duration(seconds: 1));
      _dumpChips();
      expect(find.descendant(of: _card(closeGrip), matching: find.textContaining('Next set: ')), findsOneWidget);
      expect(before.sets, hasLength(1));
      await _shot('22_b_calibration_next_set');
    });

    await _step('The rest of Pull Day; two controls on by hand; Finish', () async {
      await _logAllOf(closeGrip);
      await _logAllOf(row);
      await _logAllOf(curl);
      // Two of Intermediate's controls turned on by hand: with 7 weeks and
      // the demo's workouts, ready for Intermediate (§4.10).
      await training.setFlag(Feature.restControls, true);
      await training.setFlag(Feature.strengthCharts, true);
      // Home's backup card was today's one nudge (NudgeQueue); the level-up
      // card waits for another day, so the run makes it one.
      await prefs.remove(NudgeQueue.kLastShownDay);
      await prefs.remove(NudgeQueue.kLastShown);
      await _finishWorkout();
      await _waitFor(find.byType(NextTimeList), timeout: const Duration(seconds: 10));
      await _waitFor(find.textContaining('Targets updated: '), timeout: const Duration(seconds: 10));
      await _shot('23_b_summary_top');
      await _summaryShow(find.textContaining('Targets updated: '));
      await _shot('24_b_summary_next_time_targets');
    });

    await _step('Targets: Undo puts them back, and says so', () async {
      final undo = find.descendant(of: find.byType(TargetsLine), matching: find.text('Undo'));
      await _tapInPlace(undo);
      await _waitFor(find.text('Targets kept as they were'));
      await _shot('25_b_summary_targets_undone');
    });

    await _step('The level-up card: Ready for Intermediate?, Preview & switch, Cancel', () async {
      final card = find.byType(LevelUpCard);
      await _waitFor(card);
      await _summaryShow(find.text('Preview & switch'));
      expect(find.text('Ready for Intermediate?'), findsOneWidget);
      await _shot('26_b_summary_level_up_card');
      await _tapInPlace(find.text('Preview & switch'));
      await _waitFor(find.text('Switch to Intermediate?'));
      await _shot('27_b_level_switch_sheet');
      await _tapInPlace(find.text('Cancel'));
      expect(training.level, ExperienceLevel.beginner, reason: 'Cancel writes nothing');
      expect(card, findsOneWidget, reason: 'Cancel keeps the card');
      await _summaryDone();
    });

    await _step('Training settings: "Ready for Intermediate"', () async {
      await _trainingSettings();
      expect(find.textContaining('Ready for Intermediate:'), findsOneWidget);
      await _shot('28_b_training_settings_ready');
      await _leaveSettings();
    });

    await _step('Beginner, Leg Day (Routines tab): "↑ 5 kg · Why? · Undo", then Undo offers Use', () async {
      final squat = _name('seed-back-squat');
      await _tab('Routines');
      // The routine cards read Push, Pull (the folder), then Leg Day: its
      // Start workout is the first one under its name.
      final leg = find.text('Leg Day');
      await _t.ensureVisible(leg.first);
      await _settle(const Duration(milliseconds: 300));
      final legY = _t.getTopLeft(leg.first).dy;
      final below = find.text('Start workout').evaluate().where((e) {
        final box = e.renderObject! as RenderBox;
        return box.localToGlobal(Offset.zero).dy > legY;
      }).toList()
        ..sort((a, b) => (a.renderObject! as RenderBox)
            .localToGlobal(Offset.zero)
            .dy
            .compareTo((b.renderObject! as RenderBox).localToGlobal(Offset.zero).dy));
      expect(below, isNotEmpty, reason: "Leg Day's Start workout");
      final startLeg = find.byElementPredicate((e) => e == below.first);
      await _t.ensureVisible(startLeg);
      await _settle(const Duration(milliseconds: 300));
      await _tapInPlace(startLeg);
      await _waitFor(find.byType(SetDock));
      await _settle(const Duration(seconds: 2));
      _dumpChips();
      expect(_chipOf(squat), findsOneWidget);
      expect(find.descendant(of: _chipOf(squat), matching: find.textContaining('↑')), findsOneWidget);
      expect(_chipAction(squat, 'Undo'), findsOneWidget);
      await _shot('29_b_chip_increase_undo');
      await _tapInPlace(_chipAction(squat, 'Undo'));
      expect(_chipAction(squat, 'Use'), findsOneWidget, reason: "a Beginner's Undo offers Use");
      await _shot('30_b_chip_after_undo_use');
      final list =
          find.descendant(of: find.byType(ActiveSessionScreen), matching: find.byType(Scrollable)).first;
      await _t.scrollUntilVisible(find.text('Discard workout'), 300, scrollable: list);
      // Nothing logged: nothing to lose, so no question.
      await _tap(find.text('Discard workout'));
      final end = DateTime.now().add(const Duration(seconds: 10));
      while (find.byType(ActiveSessionScreen).evaluate().isNotEmpty) {
        if (DateTime.now().isAfter(end)) fail('The workout did not close');
        await _t.pump(const Duration(milliseconds: 100));
      }
      expect(find.text('Discard this workout?'), findsNothing);
      await _settle();
    });

    await _read<SettingsController>().setThemeMode(ThemeMode.dark);
    await _settle();
  });
}
