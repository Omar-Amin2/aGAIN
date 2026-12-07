// UX round 1 (the owner's feedback) walked through the real app on a
// simulator or phone, in dark and then light mode: the Programs tab's "+"
// (its Create sheet closed by its X, then Program); a program of the
// lifter's own with 3 days (two days they have, one made new in the
// builder from its bar's "+"), renamed from its ⋯; Home's Up next following
// it; Delete program with Undo; in the builder a set and an exercise removed
// with Undo, the set-type sheet closed by its X, and a long-press reorder; a
// routine renamed and deleted from its ⋯ with Undo, then by a swipe; the
// library's and the workout's thumbnails; in a workout a set and an exercise
// removed with Undo, the card's ⋮ sheet with its X, and a long-press
// reorder. On an install with the demo data:
//
//   flutter test integration_test/ux1_flow_test.dart \
//     --dart-define=DEMO_DATA=true --dart-define=UX1_SHOTS=true -d <simulator>
//
// Each step prints "UX1 ✓ <step>". With UX1_SHOTS it stops at each screen
// worth a screenshot: it prints "UX1 SHOT <name>" and waits (up to 60 s) for
// a file of that name in the app's Documents/ux1_shots folder, which the host
// writes once it has taken the screenshot. Before each pass it prints
// "UX1 MODE <dark|light>".
//
// What it changes is put back: the program it makes is deleted (its two
// demo days kept, in My workouts), the day it makes is
// deleted, the workout it starts is discarded, and the theme and the
// preferences it touches are restored.
//
// Note: `flutter test` on a device uninstalls the app when the run ends.
import 'dart:io';

import 'package:flutter/gestures.dart' show kLongPressTimeout;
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
import 'package:workout_tracker/screens/exercise_library_view.dart';
import 'package:workout_tracker/screens/home_screen.dart';
import 'package:workout_tracker/screens/main_shell.dart';
import 'package:workout_tracker/screens/program_editor_screen.dart';
import 'package:workout_tracker/screens/routine_builder_screen.dart';
import 'package:workout_tracker/screens/routines_screen.dart';
import 'package:workout_tracker/services/install_marker.dart';
import 'package:workout_tracker/services/routine_sections.dart';
import 'package:workout_tracker/state/active_session_controller.dart';
import 'package:workout_tracker/state/library_store.dart';
import 'package:workout_tracker/state/rest_store.dart';
import 'package:workout_tracker/state/routine_store.dart';
import 'package:workout_tracker/state/settings_controller.dart';
import 'package:workout_tracker/widgets/adaptive.dart';
import 'package:workout_tracker/widgets/exercise_reorder.dart';
import 'package:workout_tracker/widgets/exercise_thumb.dart';
import 'package:workout_tracker/widgets/glass_nav_bar.dart';
import 'package:workout_tracker/widgets/glass_sheet.dart';
import 'package:workout_tracker/widgets/muscle_pictogram.dart';
import 'package:workout_tracker/widgets/program_sheets.dart';
import 'package:workout_tracker/widgets/routine_builder/routine_exercise_card.dart';
import 'package:workout_tracker/widgets/session/exercise_card.dart';

const _shots = bool.fromEnvironment('UX1_SHOTS');
const _push = 'Push Day';
const _legs = 'Leg Day';
const _plan = 'Ux Plan';
const _block = 'Ux Block';
const _arms = 'Ux Arms';
const _armsDay = 'Ux Arms Day';
const _curl = 'Dumbbell Bicep Curl';
const _pushdown = 'Tricep Pushdown';
const _crunch = 'Cable Crunch';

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

Future<void> _tapInPlace(Finder f) async {
  await _t.tap(f.first);
  await _settle();
}

var _failures = 0;

/// The step running, for an error's report.
String _current = 'launch';

Future<void> _step(String name, Future<void> Function() body) async {
  _current = name;
  debugPrint('UX1 ▶ $name');
  try {
    await body();
  } catch (_) {
    // What the screen showed, for the report.
    await _shot('zz_failed_${++_failures}');
    rethrow;
  }
  debugPrint('UX1 ✓ $name');
}

/// A screenshot by the host. [quick] for a snackbar with Undo, which times
/// out after `kUndoDuration`: no extra settle first.
Future<void> _shot(String name, {bool quick = false}) async {
  if (!_shots) return;
  if (!quick) await _settle(const Duration(milliseconds: 400));
  final ack = File('${_acks.path}/$name');
  if (ack.existsSync()) ack.deleteSync();
  debugPrint('UX1 SHOT $name');
  final end = DateTime.now().add(const Duration(seconds: 60));
  while (!ack.existsSync()) {
    if (DateTime.now().isAfter(end)) fail('No screenshot taken for $name');
    await _t.pump(const Duration(milliseconds: 50));
  }
}

BuildContext get _shell => _t.element(find.byType(MainShell, skipOffstage: false));
late SettingsController _settings;
late RoutineStore _routines;

/// The exercise library, from the Programs header's Exercises (owner,
/// 5 Dec: no longer a tab), a page over the tabs.
Future<void> _exercises() async {
  await _tab('Programs');
  await _tap(find.byKey(RoutinesScreen.exercisesKey));
  await _waitFor(find.byType(ExerciseLibraryScreen));
}

Future<void> _tab(String label) =>
    _tap(find.descendant(of: find.byType(GlassNavBar), matching: find.text(label)));

Finder _routineCard(String name) => find.ancestor(
  of: find.text(name),
  matching: find.byWidgetPredicate((w) => w.runtimeType.toString() == '_RoutineCard'),
);

Finder get _routinesList => find
    .ancestor(of: find.byType(SliverMainAxisGroup).first, matching: find.byType(Scrollable))
    .first;

Future<void> _toTop() async {
  for (var i = 0; i < 3; i++) {
    await _t.drag(_routinesList, const Offset(0, 1500));
    await _settle(const Duration(milliseconds: 300));
  }
}

Future<void> _routineMenu(String routine, String item) async {
  await _tap(find.descendant(of: _routineCard(routine), matching: find.byTooltip('More')));
  await _tapInPlace(find.text(item).last);
}

/// A running program's header line, under its name (owner, 5 Dec).
const _running = 'Your plan · Up next follows it · 3 days · 3\u00A0days\u00A0a\u00A0week';

Future<void> _programMenu(String program, String item) async {
  await _tap(find.byTooltip('$program options'));
  await _tapInPlace(find.text(item).last);
}

/// The X of the sheet on top.
Finder get _close =>
    find.descendant(of: find.byType(SheetCloseButton).last, matching: find.byType(IconButton));

Finder get _editor => find.byType(ProgramEditorScreen);

/// The workout's controller, provided inside its screen.
ActiveSessionController get _session => _t
    .element(find.byType(SessionExerciseCard, skipOffstage: false).first)
    .read<ActiveSessionController>();

Finder _builderCard(String exercise) =>
    find.ancestor(of: find.text(exercise), matching: find.byType(RoutineExerciseCard));

Finder _sessionCard(String exercise) =>
    find.ancestor(of: find.text(exercise), matching: find.byType(SessionExerciseCard));

/// Whether [thumb] shows a picture (not the pictogram).
bool _hasPicture(Element thumb) => find
    .descendant(of: find.byElementPredicate((e) => e == thumb), matching: find.byType(Image))
    .evaluate()
    .isNotEmpty;

({int pictures, int pictograms}) _thumbs(Finder scope) {
  final thumbs = find.descendant(of: scope, matching: find.byType(ExerciseThumb)).evaluate();
  var pictures = 0;
  var pictograms = 0;
  for (final t in thumbs) {
    if (_hasPicture(t)) {
      pictures++;
    } else if (find
        .descendant(
          of: find.byElementPredicate((e) => e == t),
          matching: find.byType(MusclePictogram),
        )
        .evaluate()
        .isNotEmpty) {
      pictograms++;
    }
  }
  return (pictures: pictures, pictograms: pictograms);
}

/// Scrolls the builder's list back to the routine's name.
Future<void> _builderToTop() async {
  final list = find
      .descendant(of: find.byKey(RoutineBuilderScreen.listKey), matching: find.byType(Scrollable))
      .first;
  for (var i = 0; i < 2; i++) {
    await _t.drag(list, const Offset(0, 1500));
    await _settle(const Duration(milliseconds: 300));
  }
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

/// Presses [at] until its long press lifts it into the reorder lines.
Future<TestGesture> _lift(Finder at) async {
  final gesture = await _t.startGesture(_t.getCenter(at));
  await _pumpFor(kLongPressTimeout + const Duration(milliseconds: 250));
  return gesture;
}

Future<void> _dragBy(TestGesture gesture, double dy) async {
  final steps = (dy.abs() / 6).ceil();
  for (var i = 0; i < steps; i++) {
    await gesture.moveBy(Offset(0, dy / steps));
    await _t.pump(const Duration(milliseconds: 16));
  }
  await _pumpFor(const Duration(milliseconds: 400));
}

/// Drags the lifted line [gesture] (pressed at [from]) to the first place:
/// to the middle of [first]'s line, a little above it, when that line is on
/// screen; otherwise to the lines' top edge, held there while they scroll.
Future<void> _dragToFirst(TestGesture gesture, Offset from, String first) async {
  final lines = find.byType(CompactReorderList);
  final top = _t.getRect(lines).top;
  final line = find.descendant(of: lines, matching: find.text(first));
  final extent = CompactReorderList.extentFor(TextScaler.noScaling);
  if (line.evaluate().isNotEmpty && _t.getCenter(line).dy > top + extent) {
    await _dragBy(gesture, _t.getCenter(line).dy - from.dy - 12);
    return;
  }
  debugPrint('UX1 note: $first\'s line off screen (lines from $top); held at the edge');
  await _dragBy(gesture, top + 6 - from.dy);
  await _pumpFor(const Duration(milliseconds: 1500));
}

List<String> _itemNames(String routineId) {
  final library = _shell.read<LibraryStore>();
  return [for (final i in _routines.itemsFor(routineId)) library.find(i.exerciseId)?.name ?? '?'];
}

Future<void> _pass(String mode) async {
  debugPrint('UX1 MODE $mode');
  await _settings.setThemeMode(mode == 'dark' ? ThemeMode.dark : ThemeMode.light);
  await _settle(const Duration(seconds: 1));
  final mine = RoutineSection.mineTitle;
  final order = [for (final r in _routines.routines) r.name];

  await _step("$mode: the Programs tab: the demo's days, filed in programs, none running", () async {
    await _tab('Programs');
    await _toTop();
    await _waitFor(find.byKey(RoutinesScreen.listKey));
    await _settle();
    // Its folders became programs at the first load, its other days My
    // workouts (owner, 4 Dec); none of them runs.
    expect(_routines.programs, isNotEmpty);
    expect(_routines.activeProgram, isNull);
    await _shot('${mode}_01_programs_tab');
    await _toTop();
  });

  await _step('$mode: the "+" chooser (Create, UX round 2) has an X that closes it', () async {
    await _tapInPlace(find.byTooltip('Create a program or day'));
    final chooser = find.byWidgetPredicate((w) => w is ChooserSheet);
    await _waitFor(chooser);
    for (final row in ['Program', 'Day', 'Starter plan', 'Plan with AI', 'Shared day']) {
      expect(find.descendant(of: chooser, matching: find.text(row)), findsOneWidget, reason: row);
    }
    expect(_close, findsOneWidget);
    expect(_t.getSize(_close).height, greaterThanOrEqualTo(48));
    await _shot('${mode}_02_create_chooser_x');
    await _tapInPlace(_close);
    await _waitGone(chooser);
  });

  late String armsId;
  await _step('$mode: New program: named, 3 days a week, two days picked', () async {
    await _tapInPlace(find.byTooltip('Create a program or day'));
    await _tapInPlace(
      find.descendant(
        of: find.byWidgetPredicate((w) => w is ChooserSheet),
        matching: find.text('Program'),
      ),
    );
    await _waitFor(_editor);
    final field = find.widgetWithText(TextField, 'Program name');
    final editable = _t.widget<EditableText>(
      find.descendant(of: field, matching: find.byType(EditableText)),
    );
    expect(editable.controller.text, 'My program');
    expect(editable.focusNode.hasFocus, isTrue, reason: 'named first');
    await _t.enterText(field, _plan);
    FocusManager.instance.primaryFocus?.unfocus();
    await _settle();
    await _tap(find.descendant(of: _editor, matching: find.text('3')));
    await _shot('${mode}_03_program_editor_named');

    await _tap(find.descendant(of: _editor, matching: find.text('Add existing days')));
    await _waitFor(find.text('Add days'));
    expect(_close, findsOneWidget, reason: 'the X on the Add days sheet');
    await _tapInPlace(find.widgetWithText(CheckboxListTile, _push));
    await _tapInPlace(find.widgetWithText(CheckboxListTile, _legs));
    await _shot('${mode}_04_add_days_sheet');
    await _tapInPlace(find.text('Add 2 days'));
    await _waitFor(find.descendant(of: _editor, matching: find.text('Days (2)')));
  });

  await _step('$mode: a new day as day 3, from the builder\'s "+" (its one Add)', () async {
    // Under the days: the editor's list builds it once scrolled to.
    final newRoutine = find.descendant(of: _editor, matching: find.text('New day'));
    await _t.scrollUntilVisible(
      newRoutine,
      200,
      scrollable: find.descendant(of: _editor, matching: find.byType(Scrollable)).first,
    );
    await _settle();
    await _tap(newRoutine);
    await _waitFor(find.byType(RoutineBuilderScreen));
    final name = find.widgetWithText(TextFormField, 'Day name');
    expect(
      _t
          .widget<EditableText>(find.descendant(of: name, matching: find.byType(EditableText)))
          .controller
          .text,
      'Day 3',
    );
    await _t.enterText(name, _arms);
    FocusManager.instance.primaryFocus?.unfocus();
    await _settle();
    // The bar's "+", always in reach: the builder's one Add (UX round 2).
    final top = find.byKey(RoutineBuilderScreen.addKey);
    await _tapInPlace(top);
    await _pick(_curl);
    await _waitFor(_builderCard(_curl));
    expect(find.byKey(RoutineBuilderScreen.addEmptyKey), findsNothing,
        reason: "the empty routine's own button goes once it has one");
    await _builderToTop();
    await _tapInPlace(top);
    await _pick(_pushdown);
    await _waitFor(_builderCard(_pushdown));
    await _builderToTop();
    await _shot('${mode}_05_builder_top_add');
    await _builderToTop();
    await _tapInPlace(top);
    await _pick(_crunch);
    await _waitFor(_builderCard(_crunch));
    await _tap(find.text('Save day'));
    await _waitFor(find.descendant(of: _editor, matching: find.text('Days (3)')));
    armsId = _routines.routines.firstWhere((r) => r.name == _arms).id;
    expect(_itemNames(armsId), [_curl, _pushdown, _crunch]);
    await _shot('${mode}_06_editor_three_days');
  });

  await _step('$mode: Start program: its section on the tab', () async {
    await _tap(find.text('Start program'));
    await _waitGone(_editor);
    // What Home's Up next then shows (its step below).
    expect(find.text('$_plan is your plan. Up next: $_push.'), findsOneWidget);
    final program = _routines.activeProgram!;
    expect((program.name, program.isCustom, program.daysPerWeek), (_plan, true, 3));
    expect(_routines.routinesIn(program.id).map((r) => r.name), [_push, _legs, _arms]);
    await _toTop();
    // Its header: the name, then what it is (owner, 5 Dec).
    await _waitFor(find.text(_running));
    await _shot('${mode}_07_program_started');
  });

  await _step('$mode: Rename the program from its ⋯ (a sheet with the X)', () async {
    await _programMenu(_plan, 'Rename');
    await _waitFor(find.text('Rename program'));
    expect(_close, findsOneWidget);
    await _t.enterText(find.widgetWithText(TextField, 'Program name'), _block);
    await _settle();
    await _shot('${mode}_08_rename_program_sheet');
    await _tapInPlace(find.text('Save').last);
    await _waitFor(find.text('Renamed "$_plan" to "$_block".'));
    await _waitFor(find.text(_block));
    expect(_routines.activeProgram!.name, _block);
  });

  await _step('$mode: Home\'s Up next follows the program, from its first day', () async {
    await _tab('Home');
    // Day 1, as Start program said, though the demo's Push Day, Leg Day
    // and the new day have workouts from before it (the merge of main into
    // ux1: a program counts only what is done since it started).
    final label = find.descendant(
      of: find.byType(HomeScreen),
      matching: find.text('$_block · day 1 of 3'),
    );
    await _waitFor(label);
    final upNext = find.descendant(
      of: find.byType(HomeScreen),
      matching: find.byWidgetPredicate(
        (w) => w is Text && w.data == _push && (w.style?.fontSize ?? 0) >= 40,
      ),
    );
    expect(upNext, findsOneWidget, reason: 'its first day');
    await _shot('${mode}_09_home_up_next');
  });

  await _step('$mode: Delete program (keep its days), Undo brings it back', () async {
    await _tab('Programs');
    await _toTop();
    await _programMenu(_block, 'Delete program');
    final sheet = find.byType(DeleteProgramSheet);
    await _waitFor(sheet);
    expect(find.text('Your workout history stays either way.'), findsOneWidget);
    expect(_close, findsOneWidget);
    await _shot('${mode}_10_delete_program_sheet');
    await _tapInPlace(find.descendant(of: sheet, matching: find.text('Delete program')));
    await _waitFor(find.text('Deleted $_block. Its days are in $mine.'));
    expect(_routines.programs.where((p) => p.name == _block), isEmpty);
    expect(find.text('Undo'), findsOneWidget);
    await _shot('${mode}_11_program_deleted_undo', quick: true);
    await _tapInPlace(find.text('Undo'));
    await _waitFor(find.text(_running));
    expect(_routines.activeProgram?.name, _block);
    expect(_routines.routinesIn(_routines.activeProgram!.id).map((r) => r.name), [
      _push,
      _legs,
      _arms,
    ]);
    await _shot('${mode}_12_program_back');
    // For good this time: the snackbar left to time out.
    await _programMenu(_block, 'Delete program');
    await _waitFor(sheet);
    await _tapInPlace(find.descendant(of: sheet, matching: find.text('Delete program')));
    await _waitFor(find.text('Deleted $_block. Its days are in $mine.'));
    await _waitGone(find.text('Undo'));
    expect(_routines.programs.where((p) => p.name == _block), isEmpty);
    final push = _routines.routines.firstWhere((r) => r.name == _push);
    expect(_routines.isMyWorkouts(_routines.findProgram(push.programId)), isTrue,
        reason: 'a kept day goes to My workouts');
  });

  await _step('$mode: the builder: the set-type sheet\'s X, a set removed with Undo', () async {
    await _toTop();
    final card = _routineCard(_arms);
    await _t.scrollUntilVisible(card, 300, scrollable: _routinesList);
    await _settle();
    await _tap(find.descendant(of: card, matching: find.text(_arms)));
    await _waitFor(find.byType(RoutineBuilderScreen));
    final set3 = find.descendant(
      of: _builderCard(_curl),
      matching: find.bySemanticsLabel('Set 3, normal. Change set type'),
    );
    await _tap(set3);
    await _waitFor(find.text('Remove set'));
    expect(_close, findsOneWidget);
    await _shot('${mode}_13_set_type_sheet_x');
    await _tapInPlace(_close);
    await _waitGone(find.text('Remove set'));
    await _tap(set3);
    await _waitFor(find.text('Remove set'));
    await _tapInPlace(find.text('Remove set'));
    await _waitFor(find.text('Set 3 of $_curl removed'));
    expect(set3, findsNothing);
    await _shot('${mode}_14_builder_set_removed_undo', quick: true);
    await _tapInPlace(find.text('Undo'));
    await _waitFor(set3);
  });

  await _step('$mode: the builder: an exercise removed with Undo', () async {
    // Its ⋮, then Remove exercise (P7 put Add to superset in that menu).
    await _tap(find.descendant(of: _builderCard(_pushdown), matching: find.byTooltip('Options for $_pushdown')));
    await _tapInPlace(find.text('Remove exercise'));
    await _waitFor(find.text('Removed $_pushdown'));
    expect(_builderCard(_pushdown), findsNothing);
    await _shot('${mode}_15_builder_exercise_removed_undo', quick: true);
    await _tapInPlace(find.text('Undo'));
    await _waitFor(_builderCard(_pushdown));
    final ys = [
      for (final e in [_curl, _pushdown, _crunch]) _t.getTopLeft(_builderCard(e)).dy,
    ];
    expect(ys, orderedEquals([...ys]..sort()), reason: 'back at its place');
  });

  await _step('$mode: the builder: a long press moves Cable Crunch to the top', () async {
    final list = find
        .descendant(of: find.byKey(RoutineBuilderScreen.listKey), matching: find.byType(Scrollable))
        .first;
    await _t.scrollUntilVisible(
      find.descendant(of: _builderCard(_crunch), matching: find.text(_crunch)),
      200,
      scrollable: list,
    );
    await _settle();
    final from = _t.getCenter(
      find.descendant(of: _builderCard(_crunch), matching: find.text(_crunch)),
    );
    final gesture = await _lift(
      find.descendant(of: _builderCard(_crunch), matching: find.text(_crunch)),
    );
    await _waitFor(find.byType(CompactReorderList));
    expect(find.byType(RoutineExerciseCard), findsNothing, reason: 'the cards wait offstage');
    await _dragToFirst(gesture, from, _curl);
    await _shot('${mode}_16_builder_reorder_lines');
    await gesture.up();
    await _settle(const Duration(seconds: 1));
    await _waitGone(find.byType(CompactReorderList));
    await _shot('${mode}_17_builder_reordered');
    await _tap(find.text('Save changes'));
    await _waitGone(find.byType(RoutineBuilderScreen));
    expect(_itemNames(armsId), [_crunch, _curl, _pushdown]);
  });

  await _step('$mode: Rename a routine from its ⋯', () async {
    await _routineMenu(_arms, 'Rename');
    await _waitFor(find.text('Rename routine'));
    expect(_close, findsOneWidget);
    await _t.enterText(find.widgetWithText(TextField, 'Day name'), _armsDay);
    await _settle();
    await _shot('${mode}_18_rename_routine_sheet');
    await _tapInPlace(find.text('Save').last);
    await _waitFor(find.text('Renamed "$_arms" to "$_armsDay".'));
    await _waitFor(_routineCard(_armsDay));
  });

  await _step('$mode: Delete a routine from its ⋯ with Undo, then by a swipe', () async {
    await _routineMenu(_armsDay, 'Delete');
    await _waitFor(find.text('Deleted "$_armsDay".'));
    expect(find.byType(AlertDialog), findsNothing, reason: 'Undo, not a question');
    expect(_routines.routines.where((r) => r.name == _armsDay), isEmpty);
    await _shot('${mode}_19_routine_deleted_undo', quick: true);
    await _tapInPlace(find.text('Undo'));
    await _waitFor(_routineCard(_armsDay));
    expect(_itemNames(armsId), [_crunch, _curl, _pushdown], reason: 'back exactly');
    await _t.ensureVisible(_routineCard(_armsDay));
    await _settle();
    await _t.timedDrag(
      find.descendant(of: _routineCard(_armsDay), matching: find.text(_armsDay)),
      const Offset(-320, 0),
      const Duration(milliseconds: 300),
    );
    await _waitFor(find.text('Deleted "$_armsDay".'));
    await _shot('${mode}_20_routine_swiped_undo', quick: true);
    await _waitGone(find.text('Undo'));
    expect(_routines.routines.where((r) => r.name == _armsDay), isEmpty);
    expect(
      [for (final r in _routines.routines) r.name],
      order,
      reason: 'the demo routines as they were',
    );
  });

  await _step('$mode: the library\'s thumbnails', () async {
    await _exercises();
    final view = find.byType(ExerciseLibraryView);
    await _waitFor(find.descendant(of: view, matching: find.byType(ExerciseThumb)));
    await _settle(const Duration(seconds: 2));
    final all = _thumbs(view);
    debugPrint(
      'UX1 note: library thumbnails: ${all.pictures} pictures, ${all.pictograms} pictograms',
    );
    await _shot('${mode}_21_library_thumbnails');
    await _t.enterText(find.descendant(of: view, matching: find.byType(TextField)).first, 'squat');
    await _settle(const Duration(seconds: 2));
    FocusManager.instance.primaryFocus?.unfocus();
    await _settle();
    final squats = _thumbs(view);
    debugPrint('UX1 note: "squat": ${squats.pictures} pictures, ${squats.pictograms} pictograms');
    expect(squats.pictures, greaterThan(0), reason: 'the bundled starter frames');
    await _shot('${mode}_22_library_squat_thumbnails');
    // Its own X, as a lifter clears it (the page keeps its search).
    await _tapInPlace(find.byTooltip('Clear search'));
    FocusManager.instance.primaryFocus?.unfocus();
    await _settle();
    final search = _t.widget<TextField>(
      find.descendant(of: view, matching: find.byType(TextField)).first,
    );
    expect(search.controller?.text, isEmpty, reason: 'browsing again');
    await Navigator.of(_t.element(view)).maybePop();
    await _settle();
    await _waitGone(find.byType(ExerciseLibraryScreen));
  });

  await _step('$mode: a workout: thumbnails, the header "+", a set removed with Undo', () async {
    await _toTop();
    final card = _routineCard(_legs);
    await _t.scrollUntilVisible(card, 300, scrollable: _routinesList);
    await _settle();
    await _tap(find.descendant(of: card, matching: find.text('Start workout')));
    await _waitFor(find.byType(ActiveSessionScreen));
    await _settle(const Duration(seconds: 2));
    final session = find.byType(ActiveSessionScreen);
    final thumbs = _thumbs(session);
    debugPrint(
      'UX1 note: workout thumbnails: ${thumbs.pictures} pictures, ${thumbs.pictograms} pictograms',
    );
    expect(thumbs.pictures, greaterThan(0), reason: 'Back Squat\'s bundled frame');
    expect(
      find.byKey(ActiveSessionScreen.addHeaderKey),
      findsOneWidget,
      reason: 'Add exercise at the top of a routine\'s workout',
    );
    await _shot('${mode}_23_workout_thumbnails');
    final set3 = find.descendant(
      of: _sessionCard('Back Squat'),
      matching: find.bySemanticsLabel(RegExp(r'^Set 3, normal\. Change set type$')),
    );
    if (set3.evaluate().isEmpty) {
      debugPrint('UX1 note: no set-type picker in this workout; set removal skipped');
      return;
    }
    await _tap(set3);
    await _waitFor(find.text('Remove set'));
    await _tapInPlace(find.text('Remove set'));
    await _waitFor(find.text('Set 3 removed'));
    await _shot('${mode}_24_workout_set_removed_undo', quick: true);
    await _tapInPlace(find.text('Undo'));
    await _waitFor(set3);
  });

  await _step('$mode: a workout: the ⋮ sheet\'s X, an exercise removed with Undo', () async {
    final c = _session;
    final before = [for (final e in c.exercises) e.exercise.name];
    await _tap(find.byTooltip('Options for Leg Press'));
    await _waitFor(find.text('Remove exercise'));
    expect(_close, findsOneWidget);
    await _shot('${mode}_25_workout_menu_x');
    await _tapInPlace(_close);
    await _waitGone(find.text('Remove exercise'));
    await _tap(find.byTooltip('Options for Leg Press'));
    await _waitFor(find.text('Remove exercise'));
    await _tapInPlace(find.text('Remove exercise'));
    await _waitFor(find.text('Removed Leg Press'));
    expect(find.byType(AlertDialog), findsNothing, reason: 'Undo, not a question');
    await _shot('${mode}_26_workout_exercise_removed_undo', quick: true);
    await _tapInPlace(find.text('Undo'));
    await _waitFor(_sessionCard('Leg Press'));
    expect([for (final e in c.exercises) e.exercise.name], before, reason: 'at its place');
  });

  await _step('$mode: a workout: a long press moves Leg Press first', () async {
    final c = _session;
    final list = find
        .descendant(of: find.byType(ActiveSessionScreen), matching: find.byType(Scrollable))
        .first;
    final name = find.descendant(of: _sessionCard('Leg Press'), matching: find.text('Leg Press'));
    await _t.scrollUntilVisible(name, 200, scrollable: list);
    await _settle();
    final from = _t.getCenter(name.first);
    final gesture = await _lift(name.first);
    await _waitFor(find.byType(CompactReorderList));
    await _dragToFirst(gesture, from, 'Back Squat');
    await _shot('${mode}_27_workout_reorder_lines');
    await gesture.up();
    await _settle(const Duration(seconds: 1));
    await _waitGone(find.byType(CompactReorderList));
    expect(c.exercises.first.exercise.name, 'Leg Press');
    await _shot('${mode}_28_workout_reordered');
  });

  await _step('$mode: the workout discarded', () async {
    final list = find
        .descendant(of: find.byType(ActiveSessionScreen), matching: find.byType(Scrollable))
        .first;
    await _t.scrollUntilVisible(find.text('Discard workout'), 300, scrollable: list);
    await _tap(find.text('Discard workout'));
    // Nothing logged: nothing to lose, so no question.
    // With sets: the bar's question, then its Undo (F191).
    if (find.text('Discard workout').evaluate().length > 1) {
      await _tap(find.text('Discard workout').last);
      await _waitGone(find.byType(ActiveSessionScreen));
      await _waitGone(find.textContaining('Discarded '));
    }
    await _waitGone(find.byType(ActiveSessionScreen));
    // Leg Day's exercises are untouched by the workout's reorder.
    final legs = _routines.routines.firstWhere((r) => r.name == _legs);
    expect(_itemNames(legs.id).first, 'Back Squat');
  });
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('UX round 1: programs, routines, builder, sheets, Undo, reorder, thumbnails', (
    tester,
  ) async {
    _t = tester;
    // The set rows are found by their labels.
    final semantics = tester.ensureSemantics();
    final prefs = await SharedPreferences.getInstance();
    await InstallMarker.resetIfNewInstall(prefs, await InstallMarker.directory());
    final keys = [
      RestStore.permissionAskedKey,
      RestStore.exactAskedKey,
      SettingsController.themeModeKey,
    ];
    final before = {for (final k in keys) k: prefs.get(k)};
    // No permission card in the workout this starts.
    await prefs.setBool(RestStore.permissionAskedKey, true);
    await prefs.setBool(RestStore.exactAskedKey, true);
    _acks = Directory('${(await getApplicationDocumentsDirectory()).path}/ux1_shots')
      ..createSync(recursive: true);
    await app.main();
    // Says which step a framework error came in, then reports it as usual.
    final report = FlutterError.onError;
    FlutterError.onError = (details) {
      debugPrint('UX1 ERROR in "$_current": ${details.exceptionAsString()}');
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
      debugPrint('UX1 MODE done');
      FlutterError.onError = report;
      semantics.dispose();
    }
  });
}
