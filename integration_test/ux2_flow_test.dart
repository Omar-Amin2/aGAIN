// UX round 2 (the owner's feedback, 11 Oct) walked through the real app on a
// simulator or phone, in dark and then light mode. Chunk ux2-a, one home per
// action: the Routines page's one "+" and its Create sheet (Routine,
// Program, Starter plan, Folder, Shared routine, each opening its screen or
// sheet); its empty groups' buttons only while a group is empty (a starter
// plan started from the empty Programs takes its panel away, deleting it
// brings it back); the routine builder's one Add; Home's "Start freeform
// workout"; Settings' "Rate each set" only in Training; the workout's one Add
// (the header's "+"). Chunk ux2-b, the workout-in-progress bar: a workout
// started from Routines and minimised with nothing logged is kept, and the
// bar shows on Routines (both pages), Home, History and Trends, not over
// Settings; tapping it resumes the same workout; the rest counting down on
// it; its Discard asks in a sheet with an X, then goes with Undo; Finish
// takes the bar away; a freeform workout minimised and discarded from the
// bar for good. On an install with the demo data:
//
//   flutter test integration_test/ux2_flow_test.dart \
//     --dart-define=DEMO_DATA=true --dart-define=UX2_SHOTS=true -d <simulator>
//
// Each step prints "UX2 ✓ <step>". With UX2_SHOTS it stops at each screen
// worth a screenshot: it prints "UX2 SHOT <name>" and waits (up to 60 s) for
// a file of that name in the app's Documents/ux2_shots folder, which the host
// writes once it has taken the screenshot. Before each pass it prints
// "UX2 MODE <dark|light>".
//
// What it changes is put back: the starter plan it starts is deleted with
// its routines, the workout it finishes is deleted for good, the workouts it
// discards are gone, and the theme and the preferences it touches are
// restored.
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
import 'package:workout_tracker/screens/exercise_library_screen.dart';
import 'package:workout_tracker/screens/history_screen.dart';
import 'package:workout_tracker/screens/home_screen.dart';
import 'package:workout_tracker/widgets/home/start_workout_sheet.dart';
import 'package:workout_tracker/screens/main_shell.dart';
import 'package:workout_tracker/screens/program_editor_screen.dart';
import 'package:workout_tracker/screens/program_picker_screen.dart';
import 'package:workout_tracker/screens/routine_builder_screen.dart';
import 'package:workout_tracker/screens/routines_screen.dart';
import 'package:workout_tracker/screens/settings_screen.dart';
import 'package:workout_tracker/screens/training_settings_screen.dart';
import 'package:workout_tracker/screens/trends_screen.dart';
import 'package:workout_tracker/screens/workout_summary_screen.dart';
import 'package:workout_tracker/services/install_marker.dart';
import 'package:workout_tracker/state/active_session_controller.dart';
import 'package:workout_tracker/state/history_store.dart';
import 'package:workout_tracker/state/live_workout.dart';
import 'package:workout_tracker/state/rest_store.dart';
import 'package:workout_tracker/state/rest_timer_controller.dart';
import 'package:workout_tracker/state/routine_store.dart';
import 'package:workout_tracker/state/settings_controller.dart';
import 'package:workout_tracker/widgets/adaptive.dart';
import 'package:workout_tracker/widgets/glass_nav_bar.dart';
import 'package:workout_tracker/widgets/glass_sheet.dart';
import 'package:workout_tracker/widgets/program_sheets.dart';
import 'package:workout_tracker/widgets/session/set_dock.dart';
import 'package:workout_tracker/widgets/workout_bar.dart';

const _shots = bool.fromEnvironment('UX2_SHOTS');
const _push = 'Push Day';
const _createTooltip = 'Create a routine, program or folder';
const _programsLine = 'None yet. A program is routines that take turns on Home, in order.';
const _routinesLine = 'None yet. A routine is one workout you can start any time.';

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

Future<void> _until(bool Function() test, String what, {Duration timeout = const Duration(seconds: 10)}) async {
  final end = DateTime.now().add(timeout);
  while (!test()) {
    if (DateTime.now().isAfter(end)) fail('Timed out waiting for $what');
    await _t.pump(const Duration(milliseconds: 100));
  }
}

Future<void> _tap(Finder f) async {
  await _t.ensureVisible(f.first);
  await _t.pump();
  await _t.tap(f.first);
  await _settle();
}

Future<void> _tapInPlace(Finder f) async {
  await _t.tap(f.first);
  await _settle();
}

Future<void> _back() async {
  final nav = _t.state<NavigatorState>(find.byType(Navigator).last);
  await nav.maybePop();
  await _settle();
}

var _failures = 0;

/// The step running, for an error's report.
String _current = 'launch';

Future<void> _step(String name, Future<void> Function() body) async {
  _current = name;
  debugPrint('UX2 ▶ $name');
  try {
    await body();
  } catch (_) {
    // What the screen showed, for the report.
    await _shot('zz_failed_${++_failures}');
    rethrow;
  }
  debugPrint('UX2 ✓ $name');
}

/// A screenshot by the host. [quick] for a snackbar with Undo, which times
/// out after `kUndoDuration`: no extra settle first.
Future<void> _shot(String name, {bool quick = false}) async {
  if (!_shots) return;
  if (!quick) await _settle(const Duration(milliseconds: 400));
  final ack = File('${_acks.path}/$name');
  if (ack.existsSync()) ack.deleteSync();
  debugPrint('UX2 SHOT $name');
  final end = DateTime.now().add(const Duration(seconds: 60));
  while (!ack.existsSync()) {
    if (DateTime.now().isAfter(end)) fail('No screenshot taken for $name');
    await _t.pump(const Duration(milliseconds: 50));
  }
}

BuildContext get _shell => _t.element(find.byType(MainShell, skipOffstage: false));
late SettingsController _settings;
late RoutineStore _routines;
late LiveWorkout _live;
late HistoryStore _history;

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

Finder _routineCard(String name) => find.ancestor(
  of: find.text(name),
  matching: find.byWidgetPredicate((w) => w.runtimeType.toString() == '_RoutineCard'),
);

Finder get _routinesList =>
    find.descendant(of: find.byKey(RoutinesScreen.listKey), matching: find.byType(Scrollable)).first;

Future<void> _toTop() async {
  for (var i = 0; i < 3; i++) {
    await _t.drag(_routinesList, const Offset(0, 1500));
    await _settle(const Duration(milliseconds: 300));
  }
}

/// The X of the sheet on top.
Finder get _close =>
    find.descendant(of: find.byType(SheetCloseButton).last, matching: find.byType(IconButton));

Finder get _createSheet => find.byWidgetPredicate((w) => w is ChooserSheet);

/// The page's "+" (iOS: the header's; Android: the floating Create).
Finder get _createButton {
  final fab = find.byType(FloatingActionButton);
  return fab.evaluate().isNotEmpty ? fab : find.byTooltip(_createTooltip);
}

Future<void> _create(String row) async {
  await _tapInPlace(_createButton);
  await _waitFor(_createSheet);
  final target = find.descendant(of: _createSheet, matching: find.text(row));
  await _t.ensureVisible(target);
  await _settle();
  await _tapInPlace(target);
}

/// The workout's controller and rest, provided inside its screen.
BuildContext get _session => _t.element(find.byType(SetDock));
ActiveSessionController get _c => Provider.of<ActiveSessionController>(_session, listen: false);
RestTimerController get _rest => Provider.of<RestTimerController>(_session, listen: false);

int _entries(ActiveSessionController c) => c.exercises.fold(0, (n, e) => n + e.sets.length);

Future<void> _log() async {
  await _t.tap(find.byType(LogSetButton));
  await _settle(const Duration(milliseconds: 900));
}

Finder get _bar => find.byKey(WorkoutInProgressBar.barKey);

/// The bar's details line: "12:04 · Rest 1:10 · 3 sets saved".
String _barText() => _t
    .widget<RichText>(find.descendant(
        of: find.byKey(WorkoutInProgressBar.detailsKey), matching: find.byType(RichText)))
    .text
    .toPlainText();

/// The rest left on the bar, in seconds, or null.
int? _barRest() {
  final m = RegExp(r'Rest (\d+):(\d\d)').firstMatch(_barText());
  return m == null ? null : int.parse(m.group(1)!) * 60 + int.parse(m.group(2)!);
}

Future<void> _minimise() async {
  await _tapInPlace(find.byTooltip('Minimise workout'));
  await _waitGone(find.byType(ActiveSessionScreen));
  await _waitFor(_bar);
  await _settle();
}

Future<void> _openSettings() async {
  await _tab('Home');
  final avatar = find.byTooltip('Settings');
  await _t.scrollUntilVisible(
    avatar,
    -300,
    scrollable: find.descendant(of: find.byType(HomeScreen), matching: find.byType(Scrollable)).first,
  );
  await _tap(avatar);
  
  await _waitFor(find.byType(SettingsScreen));
  await _settle();
}

/// Picks [name] in the open exercise picker and adds it.
Future<void> _pick(String name) async {
  await _waitFor(find.byType(ExerciseLibraryScreen));
  // Lower case, so the search field's own text isn't the row's name.
  await _t.enterText(find.byType(TextField).first, name.toLowerCase());
  await _settle(const Duration(milliseconds: 800));
  FocusManager.instance.primaryFocus?.unfocus();
  await _settle();
  await _tapInPlace(find.byWidgetPredicate((w) => w is Text && w.data == name).hitTestable().first);
  await _tapInPlace(find.text('Add 1 exercise'));
}

/// The top of [f] on screen.
double _top(Finder f) => _t.getTopLeft(f).dy;

Future<void> _pass(String mode) async {
  debugPrint('UX2 MODE $mode');
  await _settings.setThemeMode(mode == 'dark' ? ThemeMode.dark : ThemeMode.light);
  await _settle(const Duration(seconds: 1));

  // ---------------------------------------------------------------- ux2-a

  await _step('$mode: Routines: one "+", nothing else in the page that makes things', () async {
    await _tab('Routines');
    await _toTop();
    expect(find.byTooltip(_createTooltip), findsOneWidget, reason: 'the header\'s one "+" (iOS)');
    // What chunk ux2-a removed: the header's ⋯ and folder icon, the
    // headings' yellow buttons, the link under the list.
    expect(find.byTooltip('Routines menu'), findsNothing);
    expect(find.byTooltip('New folder'), findsNothing);
    expect(find.text('New program'), findsNothing);
    expect(find.text('New routine'), findsNothing);
    expect(find.text('Add a shared routine', skipOffstage: false), findsNothing);
    // Each item's own ⋯ stays.
    expect(find.descendant(of: _routineCard(_push), matching: find.byTooltip('More')), findsOneWidget);
    expect(find.byTooltip('${DemoSeeder.upperFolder} options'), findsOneWidget);
    await _shot('${mode}_01_routines_top');
  });

  await _step('$mode: Create: five rows, each with its line, and an X', () async {
    await _tapInPlace(_createButton);
    await _waitFor(_createSheet);
    const rows = {
      'Routine': 'One workout you can start any time',
      'Program': 'Routines that take turns on Home, in order',
      'Starter plan': 'A ready-made program to begin with',
      'Folder': 'Only groups routines',
      'Shared routine': 'One someone sent you',
    };
    for (final MapEntry(key: row, value: line) in rows.entries) {
      expect(find.descendant(of: _createSheet, matching: find.text(row)), findsOneWidget, reason: row);
      expect(find.descendant(of: _createSheet, matching: find.text(line)), findsOneWidget, reason: line);
    }
    expect(find.descendant(of: _createSheet, matching: find.text('Create')), findsOneWidget);
    expect(_close, findsOneWidget);
    expect(_t.getSize(_close).height, greaterThanOrEqualTo(48));
    await _shot('${mode}_02_create_sheet');
    await _tapInPlace(_close);
    await _waitGone(_createSheet);
  });

  await _step('$mode: Create › Routine: a new routine, its one Add under the name', () async {
    await _create('Routine');
    await _waitFor(find.byType(RoutineBuilderScreen));
    await _settle();
    expect(find.text('New routine'), findsOneWidget, reason: 'the builder\'s title');
    expect(find.byKey(RoutineBuilderScreen.addEmptyKey), findsOneWidget);
    expect(find.byKey(RoutineBuilderScreen.addKey), findsOneWidget);
    await _shot('${mode}_03_create_routine_builder');
    await _back();
    await _waitGone(find.byType(RoutineBuilderScreen));
  });

  await _step('$mode: Create › Program: the editor, "Or browse starter plans"', () async {
    await _create('Program');
    await _waitFor(find.byType(ProgramEditorScreen));
    await _settle();
    expect(find.text('New program'), findsOneWidget, reason: 'the editor\'s title');
    expect(find.text('Or browse starter plans'), findsOneWidget);
    expect(find.text('Or start a ready-made plan'), findsNothing);
    await _shot('${mode}_04_create_program_editor');
    await _back();
    await _waitGone(find.byType(ProgramEditorScreen));
  });

  await _step('$mode: Create › Starter plan: the picker titled "Starter plans"', () async {
    await _create('Starter plan');
    await _waitFor(find.byType(ProgramPickerScreen));
    await _settle();
    expect(find.text('Starter plans'), findsOneWidget);
    expect(find.text('Plans'), findsNothing);
    await _shot('${mode}_05_create_starter_plans');
    await _back();
    await _waitGone(find.byType(ProgramPickerScreen));
  });

  await _step('$mode: Create › Folder: New folder\'s sheet, closed by its X', () async {
    await _create('Folder');
    await _waitFor(find.text('New folder'));
    expect(_close, findsOneWidget);
    await _shot('${mode}_06_create_folder_sheet');
    await _tapInPlace(_close);
    await _waitGone(find.text('New folder'));
  });

  await _step('$mode: Create › Shared routine: its sheet, closed by its X', () async {
    await _create('Shared routine');
    await _waitFor(find.text('Add a shared routine'));
    expect(_close, findsOneWidget);
    await _shot('${mode}_07_create_shared_routine_sheet');
    await _tapInPlace(_close);
    await _waitGone(find.text('Add a shared routine'));
  });

  await _step('$mode: empty groups: Programs\' panel (no program), none for Routines', () async {
    await _toTop();
    expect(_routines.programs, isEmpty);
    // The demo's routines: no empty Routines panel.
    expect(find.text(_routinesLine, skipOffstage: false), findsNothing);
    expect(find.text(kCreateRoutineLabel, skipOffstage: false), findsNothing);
    // Routines lead; Programs, empty, after them.
    final routinesTop = _top(find.byKey(RoutinesScreen.routinesHeadingKey));
    final programsHeading = find.byKey(RoutinesScreen.programsHeadingKey, skipOffstage: false);
    if (programsHeading.evaluate().isNotEmpty) {
      expect(_top(programsHeading), greaterThan(routinesTop), reason: 'Programs after the routines');
    }
    await _t.scrollUntilVisible(find.text(_programsLine), 200, scrollable: _routinesList);
    await Scrollable.ensureVisible(_t.element(find.text(_programsLine)), alignment: 0.4);
    await _settle();
    expect(find.text(kCreateProgramLabel), findsOneWidget);
    expect(find.text(kBrowseStarterPlansLabel), findsOneWidget);
    await _shot('${mode}_08_programs_empty_panel');
  });

  late String planName;
  await _step('$mode: a starter plan from the panel: Programs leads, its panel gone', () async {
    await _tap(find.text(kBrowseStarterPlansLabel));
    await _waitFor(find.byType(ProgramPickerScreen));
    await _settle();
    final picker =
        find.descendant(of: find.byType(ProgramPickerScreen), matching: find.byType(Scrollable)).first;
    const plan = 'Upper/Lower';
    if (find.text(plan).evaluate().isEmpty) {
      await _tap(find.textContaining('Show all'));
    }
    await _t.scrollUntilVisible(find.text(plan), 200, scrollable: picker);
    await _tap(find.text(plan));
    await _waitFor(find.text('Start plan'));
    await _tap(find.text('Start plan'));
    await _until(() => _routines.activeProgram != null, 'the plan to start');
    await _waitGone(find.byType(ProgramPickerScreen));
    planName = _routines.activeProgram!.name;
    await _settle(const Duration(seconds: 1));
    await _toTop();
    expect(find.text(_programsLine, skipOffstage: false), findsNothing);
    expect(find.text(kCreateProgramLabel, skipOffstage: false), findsNothing);
    expect(find.text(kBrowseStarterPlansLabel, skipOffstage: false), findsNothing);
    // A running program leads.
    final programsTop = _top(find.byKey(RoutinesScreen.programsHeadingKey));
    final routinesHeading = find.byKey(RoutinesScreen.routinesHeadingKey, skipOffstage: false);
    if (routinesHeading.evaluate().isNotEmpty) {
      expect(programsTop, lessThan(_top(routinesHeading)), reason: 'a running program leads');
    }
    expect(find.text('$planName · ${_routines.routinesIn(_routines.activeProgram!.id).length}'),
        findsOneWidget);
    await _shot('${mode}_09_program_started_no_panel');
  });

  await _step('$mode: the plan deleted with its routines: the panel is back', () async {
    await _tap(find.byTooltip('$planName options'));
    await _tapInPlace(find.text('Delete program').last);
    final sheet = find.byType(DeleteProgramSheet);
    await _waitFor(sheet);
    await _tapInPlace(find.descendant(of: sheet, matching: find.text('Delete its routines too')));
    await _tapInPlace(find.descendant(of: sheet, matching: find.text('Delete program')));
    await _waitGone(sheet);
    await _waitGone(find.text('Undo'), timeout: const Duration(seconds: 15));
    await _settle();
    expect(_routines.programs, isEmpty);
    await _toTop();
    await _t.scrollUntilVisible(find.text(_programsLine), 200, scrollable: _routinesList);
    expect(find.text(kCreateProgramLabel), findsOneWidget);
    await _toTop();
  });

  await _step('$mode: the builder: the bar\'s "+" and the same Add under the list', () async {
    await _tap(find.descendant(of: _routineCard(_push), matching: find.text(_push)));
    await _waitFor(find.byType(RoutineBuilderScreen));
    await _settle();
    expect(find.text('Edit routine'), findsOneWidget);
    expect(find.byKey(RoutineBuilderScreen.addKey), findsOneWidget);
    expect(find.byKey(RoutineBuilderScreen.addEmptyKey, skipOffstage: false), findsNothing);
    // Nothing beside "Exercises (n)"; under the last card, "Add exercises"
    // (owner: both ends, one name).
    final builder = find.byType(RoutineBuilderScreen);
    expect(find.descendant(of: builder, matching: find.textContaining('Exercises (')), findsOneWidget);
    await _shot('${mode}_10_builder_one_add');
    final list = find.descendant(of: find.byKey(RoutineBuilderScreen.listKey), matching: find.byType(Scrollable)).first;
    final end = find.byKey(RoutineBuilderScreen.addEndKey);
    for (var i = 0; i < 6 && end.hitTestable().evaluate().isEmpty; i++) {
      await _t.drag(list, const Offset(0, -1500));
      await _settle(const Duration(milliseconds: 300));
    }
    expect(end.hitTestable(), findsOneWidget, reason: 'under the last card');
    expect(find.descendant(of: end, matching: find.text('Add exercises')), findsOneWidget);
    expect(find.byKey(RoutineBuilderScreen.addKey), findsOneWidget, reason: 'in reach from the end');
    await _shot('${mode}_10b_builder_list_end');
    await _back();
    await _waitGone(find.byType(RoutineBuilderScreen));
  });

  await _step('$mode: Home: Start asks how, Freeform among the ways, no banner', () async {
    await _tab('Home');
    final home = find.descendant(of: find.byType(HomeScreen), matching: find.byType(Scrollable)).first;
    await _t.scrollUntilVisible(find.byKey(HomeScreen.startKey), 200, scrollable: home);
    await _settle();
    expect(find.text('Train without a plan'), findsNothing);
    expect(find.text('See plans'), findsNothing);
    expect(_bar, findsNothing, reason: 'no workout open');
    await _tap(find.byKey(HomeScreen.startKey));
    expect(find.widgetWithText(StartOption, 'Freeform workout'), findsOneWidget);
    await _shot('${mode}_11_home_freeform_name');
    Navigator.of(_t.element(find.byType(StartOption).first)).pop();
    await _settle();
    await _t.scrollUntilVisible(find.byTooltip('Settings'), -300, scrollable: home);
    await _settle();
  });

  await _step('$mode: Settings: "Rate each set" only in Training', () async {
    await _openSettings();
    final list = find.descendant(of: find.byType(SettingsScreen), matching: find.byType(Scrollable)).first;
    await _t.scrollUntilVisible(find.text('Pre-fill sets from'), 200, scrollable: list);
    await Scrollable.ensureVisible(_t.element(find.text('Pre-fill sets from')), alignment: 0.5);
    await _settle();
    expect(find.text('Rate each set', skipOffstage: false), findsNothing);
    await _shot('${mode}_12_settings_preferences');
    await _t.scrollUntilVisible(find.text('Training'), -200, scrollable: list);
    await _tap(find.text('Training'));
    await _waitFor(find.byType(TrainingSettingsScreen));
    final training =
        find.descendant(of: find.byType(TrainingSettingsScreen), matching: find.byType(Scrollable)).first;
    await _t.scrollUntilVisible(find.text('Rate each set'), 200, scrollable: training);
    await Scrollable.ensureVisible(_t.element(find.text('Rate each set')), alignment: 0.3);
    await _settle();
    expect(find.text('Rate each set'), findsOneWidget);
    await _shot('${mode}_13_training_rate_each_set');
    await _back();
    await _waitGone(find.byType(TrainingSettingsScreen));
    await _back();
    await _waitGone(find.byType(SettingsScreen));
  });

  // ---------------------------------------------------------------- ux2-b

  late String pushId;
  await _step('$mode: a workout from Routines: the header\'s "+" and the list end\'s Add', () async {
    await _tab('Routines');
    await _toTop();
    await _tap(find.descendant(of: _routineCard(_push), matching: find.text('Start workout')));
    await _waitFor(find.byType(ActiveSessionScreen));
    await _settle(const Duration(seconds: 1));
    pushId = _c.session.id;
    expect(find.byKey(ActiveSessionScreen.addHeaderKey), findsOneWidget);
    expect(find.byKey(ActiveSessionScreen.addTopKey, skipOffstage: false), findsNothing);
    expect(_c.hasEntries, isFalse);
    await _shot('${mode}_14_workout_header_add');
    // Add at both ends (owner): the same "Add exercise" under the last card.
    final scroll = find.descendant(of: find.byType(ActiveSessionScreen), matching: find.byType(Scrollable)).first;
    final end = find.byKey(ActiveSessionScreen.addEndKey);
    await _t.scrollUntilVisible(end, 500, scrollable: scroll);
    await _settle();
    expect(end.hitTestable(), findsOneWidget, reason: 'under the last card');
    _t.state<ScrollableState>(scroll).position.jumpTo(0);
    await _settle();
  });

  await _step('$mode: the chevron with nothing logged keeps it: the bar on Routines', () async {
    final firstEver = !_settings.nudges.workoutBarHintShown;
    await _minimise();
    expect(find.byType(RoutinesScreen), findsOneWidget);
    expect(_live.kept?.session.id, pushId, reason: 'kept, not discarded');
    expect(find.descendant(of: _bar, matching: find.text(_push)), findsOneWidget);
    expect(_barText(), contains('No sets yet'));
    expect(find.descendant(of: _bar, matching: find.text('Resume')), findsOneWidget);
    if (firstEver) {
      expect(find.text(WorkoutInProgressBar.hint), findsOneWidget, reason: 'the first minimise ever');
    }
    expect(_t.getSize(_bar).height, greaterThanOrEqualTo(56));
    expect(_t.getSize(find.byKey(WorkoutInProgressBar.discardKey)).height, greaterThanOrEqualTo(48));
    // Above the tab bar.
    expect(_t.getRect(_bar).bottom, lessThanOrEqualTo(_t.getRect(find.byType(GlassNavBar)).top + 1));
    await _shot('${mode}_15_bar_routines_empty_kept');
  });

  await _step('$mode: the bar on every tab (Exercises, Home, History, Trends)', () async {
    await _tap(find.widgetWithText(Tab, 'Exercises'));
    expect(_bar, findsOneWidget, reason: 'Routines › Exercises');
    // Chunk ux2-a: the page's one "+" (New exercise); the ⋯ that showed
    // here too is gone.
    expect(find.byTooltip('Routines menu'), findsNothing);
    expect(find.byTooltip('New exercise'), findsOneWidget);
    await _shot('${mode}_16_bar_exercises');
    await _tap(find.widgetWithText(Tab, 'Routines'));
    await _tab('Home');
    expect(_bar, findsOneWidget, reason: 'Home');
    await _shot('${mode}_17_bar_home');
    await _tab('History');
    expect(_bar, findsOneWidget, reason: 'History');
    // No banner, no badge: the bar says it.
    expect(find.descendant(of: find.byType(HistoryScreen), matching: find.text('Resume')), findsNothing);
    expect(find.byType(Badge), findsNothing);
    await _shot('${mode}_18_bar_history');
    await _tab('Trends');
    expect(find.byType(TrendsScreen), findsOneWidget);
    expect(_bar, findsOneWidget, reason: 'Trends');
    await _shot('${mode}_19_bar_trends');
  });

  await _step('$mode: not over Settings; back from it, there again', () async {
    await _openSettings();
    expect(_bar, findsNothing);
    await _shot('${mode}_20_settings_no_bar');
    await _back();
    await _waitGone(find.byType(SettingsScreen));
    await _waitFor(_bar);
  });

  await _step('$mode: tapping the bar resumes the same workout', () async {
    final kept = _live.kept;
    await _tapInPlace(_bar);
    await _waitFor(find.byType(ActiveSessionScreen));
    await _settle(const Duration(seconds: 1));
    expect(_c.session.id, pushId);
    expect(identical(_c, kept), isTrue, reason: 'the same controller');
    expect(_bar, findsNothing, reason: 'never over the workout screen');
    await _shot('${mode}_21_resumed');
  });

  await _step('$mode: rest counting down on the bar', () async {
    while (!_rest.isRunning) {
      if (_entries(_c) > 6) fail('No rest started');
      await _log();
    }
    final sets = _entries(_c);
    await _minimise();
    final first = _barRest();
    expect(first, isNotNull, reason: 'the bar shows the rest: ${_barText()}');
    expect(_barText(), contains('${sets == 1 ? '1 set' : '$sets sets'} saved'));
    await _shot('${mode}_22_bar_rest');
    await _pumpFor(const Duration(seconds: 3));
    final later = _barRest();
    expect(later, isNotNull);
    expect(later!, lessThanOrEqualTo(first! - 2), reason: 'counting down: $first then $later');
  });

  await _step('$mode: Discard from the bar: a sheet with its X, then Undo', () async {
    await _tapInPlace(find.byKey(WorkoutInProgressBar.discardKey));
    final sheet = find.byType(DiscardWorkoutSheet);
    await _waitFor(sheet);
    expect(find.text('Discard $_push?'), findsOneWidget);
    expect(find.textContaining(RegExp(r'^Its \d+ logged sets? will be deleted\.$')), findsOneWidget);
    expect(_close, findsOneWidget);
    await _shot('${mode}_23_discard_sheet');
    // The X: nothing happens.
    await _tapInPlace(_close);
    await _waitGone(sheet);
    expect(_bar, findsOneWidget);
    expect(_live.kept?.session.id, pushId);
    // Discard workout: gone from the bar at once, with Undo.
    await _tapInPlace(find.byKey(WorkoutInProgressBar.discardKey));
    await _waitFor(sheet);
    await _tapInPlace(find.descendant(of: sheet, matching: find.text('Discard workout')));
    await _waitFor(find.text('Discarded $_push.'));
    await _waitGone(_bar);
    expect(_live.keptRest?.isPaused, isTrue, reason: 'no alert for a workout on its way out');
    await _shot('${mode}_24_discarded_undo', quick: true);
    await _tapInPlace(find.text('Undo'));
    await _waitFor(_bar);
    expect(_live.kept?.session.id, pushId);
    expect(_live.keptRest?.isPaused, isFalse, reason: 'the rest goes on');
    await _settle();
    await _shot('${mode}_25_undo_back');
  });

  await _step('$mode: Finish takes the bar away', () async {
    await _tapInPlace(_bar);
    await _waitFor(find.byType(ActiveSessionScreen));
    await _settle(const Duration(seconds: 1));
    _rest.skip();
    await _settle();
    await _tapInPlace(find.text('Finish'));
    await _waitFor(find.text('Finish workout?'));
    await _tapInPlace(find.text('Finish').last);
    await _waitFor(find.byType(WorkoutSummaryScreen));
    await _settle(const Duration(seconds: 1));
    await _tap(find.text('Done'));
    await _waitGone(find.byType(WorkoutSummaryScreen));
    await _settle();
    expect(_bar, findsNothing);
    expect(_live.kept, isNull);
    for (final tab in ['Home', 'Routines', 'History', 'Trends']) {
      await _tab(tab);
      expect(_bar, findsNothing, reason: tab);
    }
    await _shot('${mode}_26_finished_no_bar');
    // Put back: the workout deleted for good.
    await _history.deleteSession(pushId);
    await _history.deleteForever(pushId);
    await _settle();
  });

  await _step('$mode: a freeform workout: the + and the list end\'s Add, minimised, discarded from the bar for good', () async {
    await _tab('Home');
    final home = find.descendant(of: find.byType(HomeScreen), matching: find.byType(Scrollable)).first;
    await _t.scrollUntilVisible(find.byKey(HomeScreen.startKey), 200, scrollable: home);
    await _tap(find.byKey(HomeScreen.startKey));
    await _tap(find.widgetWithText(StartOption, 'Freeform workout'));
    await _waitFor(find.byType(ActiveSessionScreen));
    await _settle(const Duration(seconds: 1));
    await _tapInPlace(find.byKey(ActiveSessionScreen.addHeaderKey));
    await _pick('Barbell Bench Press');
    await _waitFor(find.byType(SetDock));
    await _settle(const Duration(seconds: 1));
    final id = _c.session.id;
    expect(_c.isFreeform, isTrue);
    // No line above its first card; the header's "+" and the list end's.
    expect(find.byKey(ActiveSessionScreen.addTopKey, skipOffstage: false), findsNothing);
    expect(find.byKey(ActiveSessionScreen.addEndKey, skipOffstage: false), findsOneWidget);
    expect(find.byKey(ActiveSessionScreen.addHeaderKey), findsOneWidget);
    await _shot('${mode}_27_freeform_one_add');
    await _minimise();
    expect(_live.kept?.session.id, id);
    expect(_barText(), contains('No sets yet'));
    await _shot('${mode}_28_bar_freeform');
    await _tapInPlace(find.byKey(WorkoutInProgressBar.discardKey));
    final sheet = find.byType(DiscardWorkoutSheet);
    await _waitFor(sheet);
    expect(find.text('Nothing is logged in it yet.'), findsOneWidget);
    await _shot('${mode}_29_discard_sheet_empty');
    await _tapInPlace(find.descendant(of: sheet, matching: find.text('Discard workout')));
    await _waitFor(find.textContaining('Discarded '));
    await _waitGone(_bar);
    // The Undo left to run out: discarded for good.
    await _waitGone(find.text('Undo'), timeout: const Duration(seconds: 15));
    await _settle(const Duration(seconds: 1));
    expect(_live.kept, isNull);
    expect(_history.inProgress.where((s) => s.id == id), isEmpty);
    expect(_bar, findsNothing);
    await _shot('${mode}_30_discarded_for_good');
  });
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('UX round 2: one home per action, and the workout-in-progress bar', (tester) async {
    _t = tester;
    final semantics = tester.ensureSemantics();
    final prefs = await SharedPreferences.getInstance();
    await InstallMarker.resetIfNewInstall(prefs, await InstallMarker.directory());
    final keys = [
      RestStore.permissionAskedKey,
      RestStore.exactAskedKey,
      SettingsController.themeModeKey,
    ];
    final before = {for (final k in keys) k: prefs.get(k)};
    // No permission card in the workouts this starts.
    await prefs.setBool(RestStore.permissionAskedKey, true);
    await prefs.setBool(RestStore.exactAskedKey, true);
    _acks = Directory('${(await getApplicationDocumentsDirectory()).path}/ux2_shots')
      ..createSync(recursive: true);
    await app.main();
    // Says which step a framework error came in, then reports it as usual.
    final report = FlutterError.onError;
    FlutterError.onError = (details) {
      debugPrint('UX2 ERROR in "$_current": ${details.exceptionAsString()}');
      report?.call(details);
    };
    await _waitFor(find.byType(MainShell));
    _settings = _shell.read<SettingsController>();
    _routines = _shell.read<RoutineStore>();
    _live = _shell.read<LiveWorkout>();
    _history = _shell.read<HistoryStore>();
    await _settle();
    expect(DemoSeeder.enabled, isTrue, reason: 'run with --dart-define=DEMO_DATA=true');
    try {
      for (final mode in ['dark', 'light']) {
        await _pass(mode);
      }
    } finally {
      for (final MapEntry(:key, :value) in before.entries) {
        switch (value) {
          case null:
            await prefs.remove(key);
          case final bool b:
            await prefs.setBool(key, b);
          case final String s:
            await prefs.setString(key, s);
          case final int i:
            await prefs.setInt(key, i);
        }
      }
      debugPrint('UX2 MODE done');
      FlutterError.onError = report;
      semantics.dispose();
    }
  });
}
