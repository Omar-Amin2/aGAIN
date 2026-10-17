// P7 (rest, part 3) walked through the real app on a simulator or phone, in
// dark and then light mode: in Push Day's workout a superset made from a
// card's ⋮ (its sheet, the pills A1 / A2 and the rails), a round logged
// (no rest after the first member, the focus and the list moving on to the
// second, its own rest at the round's end and the focus back on the first),
// Remove from superset with Undo; the same exercise added again ("Added" in
// the picker) and a set logged on each card; a workout note; a past
// workout logged from History's calendar (its sheet, "Workout on …", no
// rest, the finish's length question, the summary, the day filled in); and
// in the builder a superset made from a card's ⋮ (the pick moved next to
// it), Remove from superset with Undo, saved, and Pull Day's workout
// starting with it. On an install with the demo data:
//
//   flutter test integration_test/p7ab_flow_test.dart \
//     --dart-define=DEMO_DATA=true --dart-define=P7AB_SHOTS=true -d <simulator>
//
// Each step prints "P7AB ✓ <step>". With P7AB_SHOTS it stops at each screen
// worth a screenshot: it prints "P7AB SHOT <name>" and waits (up to 60 s)
// for a file of that name in the app's Documents/p7ab_shots folder, which
// the host writes once it has taken the screenshot. Before each pass it
// prints "P7AB MODE <dark|light>".
//
// What it changes is put back, but for the past workouts it logs (one a
// pass, two and four days ago): the workouts it starts are discarded, Pull
// Day's items are saved back as they were, and the theme and the
// preferences it touches are restored.
//
// Note: `flutter test` on a device uninstalls the app when the run ends.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:intl/intl.dart';
import 'package:path_provider/path_provider.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:workout_tracker/db/demo_seeder.dart';
import 'package:workout_tracker/main.dart' as app;
import 'package:workout_tracker/screens/active_session_screen.dart';
import 'package:workout_tracker/screens/exercise_library_screen.dart';
import 'package:workout_tracker/screens/main_shell.dart';
import 'package:workout_tracker/screens/routine_builder_screen.dart';
import 'package:workout_tracker/screens/workout_summary_screen.dart';
import 'package:workout_tracker/services/install_marker.dart';
import 'package:workout_tracker/state/active_session_controller.dart';
import 'package:workout_tracker/state/history_store.dart';
import 'package:workout_tracker/state/library_store.dart';
import 'package:workout_tracker/state/rest_store.dart';
import 'package:workout_tracker/state/rest_timer_controller.dart';
import 'package:workout_tracker/state/routine_store.dart';
import 'package:workout_tracker/state/settings_controller.dart';
import 'package:workout_tracker/widgets/glass_nav_bar.dart';
import 'package:workout_tracker/widgets/history_calendar.dart';
import 'package:workout_tracker/widgets/rest_timer_bar.dart';
import 'package:workout_tracker/widgets/routine_builder/routine_exercise_card.dart';
import 'package:workout_tracker/widgets/session/exercise_card.dart';
import 'package:workout_tracker/widgets/session/set_dock.dart';
import 'package:workout_tracker/widgets/superset_tag.dart';
import 'package:workout_tracker/widgets/workout_notes.dart';

const _shots = bool.fromEnvironment('P7AB_SHOTS');
const _push = 'Push Day';
const _pull = 'Pull Day';
const _bench = 'Barbell Bench Press';
const _ohp = 'Overhead Press';
const _pushdown = 'Tricep Pushdown';
const _squat = 'Back Squat';
const _lat = 'Lat Pulldown';
const _row = 'Seated Cable Row';
const _curl = 'Dumbbell Bicep Curl';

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
  debugPrint('P7AB ▶ $name');
  try {
    await body();
  } catch (_) {
    // What the screen showed, for the report.
    await _shot('zz_failed_${++_failures}');
    rethrow;
  }
  debugPrint('P7AB ✓ $name');
}

/// A screenshot by the host. [quick] for a snackbar with Undo, which times
/// out after `kUndoDuration`: no extra settle first.
Future<void> _shot(String name, {bool quick = false}) async {
  if (!_shots) return;
  if (!quick) await _settle(const Duration(milliseconds: 400));
  final ack = File('${_acks.path}/$name');
  if (ack.existsSync()) ack.deleteSync();
  debugPrint('P7AB SHOT $name');
  final end = DateTime.now().add(const Duration(seconds: 60));
  while (!ack.existsSync()) {
    if (DateTime.now().isAfter(end)) fail('No screenshot taken for $name');
    await _t.pump(const Duration(milliseconds: 50));
  }
}

BuildContext get _shell => _t.element(find.byType(MainShell, skipOffstage: false));
late SettingsController _settings;
late RoutineStore _routines;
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

Finder get _routinesList => find
    .ancestor(of: find.byType(SliverMainAxisGroup).first, matching: find.byType(Scrollable))
    .first;

Future<void> _toTop() async {
  for (var i = 0; i < 3; i++) {
    await _t.drag(_routinesList, const Offset(0, 1500));
    await _settle(const Duration(milliseconds: 300));
  }
}

/// [routine]'s card on the Routines tab, scrolled into view.
Future<Finder> _showRoutine(String routine) async {
  await _tab('Routines');
  await _toTop();
  final card = _routineCard(routine);
  await _t.scrollUntilVisible(card, 300, scrollable: _routinesList);
  await _settle();
  return card;
}

/// The workout's controller, provided inside its screen.
ActiveSessionController get _session =>
    _t.widget<ActiveSessionScreen>(find.byType(ActiveSessionScreen)).controller;

/// The workout's rest timer.
RestTimerController get _rest => _t
    .element(
      find.descendant(of: find.byType(ActiveSessionScreen), matching: find.byType(Scaffold)).first,
    )
    .read<RestTimerController>();

Finder get _sessionList =>
    find.descendant(of: find.byType(ActiveSessionScreen), matching: find.byType(Scrollable)).first;

/// The workout's cards of [exercise], in order.
Finder _sessionCards(String exercise) => find.ancestor(
  of: find.text(exercise, skipOffstage: false),
  matching: find.byType(SessionExerciseCard, skipOffstage: false),
);

Finder _inCard(Finder card, Pattern label) =>
    find.descendant(of: card, matching: find.bySemanticsLabel(label, skipOffstage: false));

/// [exercise]'s builder card, built (on screen or in the list's cache).
Finder _builderCard(String exercise) => find.ancestor(
  of: find.text(exercise, skipOffstage: false),
  matching: find.byType(RoutineExerciseCard, skipOffstage: false),
);

/// The open superset sheet's row for [exercise].
Finder _sheetRow(String exercise) =>
    find.ancestor(of: find.text(exercise).last, matching: find.byType(InkWell)).first;

/// A card's ⋮ ("Options for …"), then [item].
Future<void> _cardMenu(String exercise, String item, {Finder? within}) async {
  final button = within == null
      ? find.byTooltip('Options for $exercise')
      : find.descendant(of: within, matching: find.byTooltip('Options for $exercise'));
  await _tap(button);
  await _waitFor(find.text(item));
  await _tapInPlace(find.text(item).last);
}

/// Picks [name] in the open exercise picker and adds it; [added] checks
/// its row says "Added" first (the same exercise twice).
Future<void> _pick(String name, {bool added = false, String? shot}) async {
  await _waitFor(find.byType(ExerciseLibraryScreen));
  // Lower case, so the search field's own text isn't the row's name.
  await _t.enterText(find.byType(TextField).first, name.toLowerCase());
  await _settle(const Duration(milliseconds: 800));
  FocusManager.instance.primaryFocus?.unfocus();
  await _settle();
  final text = find.byWidgetPredicate((w) => w is Text && w.data == name).hitTestable().first;
  if (added) {
    final row = find.ancestor(of: text, matching: find.byType(Card)).first;
    expect(
      find.descendant(of: row, matching: find.text('Added')),
      findsOneWidget,
      reason: 'the picker says the workout has it, and still offers it',
    );
    expect(find.descendant(of: row, matching: find.byType(Checkbox)), findsOneWidget);
  }
  await _tapInPlace(text);
  if (shot != null) await _shot(shot);
  await _tapInPlace(find.text('Add 1 exercise'));
}

/// The workout's one Add exercise (UX round 2): the header's "+" where it
/// has room, else the one above a freeform workout's first card, or at the
/// end of a routine's list.
Future<void> _addExercise() async {
  final header = find.byKey(ActiveSessionScreen.addHeaderKey);
  if (header.evaluate().isNotEmpty) {
    await _tapInPlace(header);
    return;
  }
  final freeform = find.byKey(ActiveSessionScreen.addTopKey, skipOffstage: false).evaluate().isNotEmpty;
  final add = find.byKey(freeform ? ActiveSessionScreen.addTopKey : ActiveSessionScreen.addEndKey);
  await _t.scrollUntilVisible(add, freeform ? -300 : 300, scrollable: _sessionList);
  await _tap(add);
}

/// Ends a running rest, as Skip does.
Future<void> _skipRest() async {
  if (_rest.isActive) _rest.skip();
  await _settle();
}

Future<void> _discardWorkout() async {
  await _skipRest();
  await _t.scrollUntilVisible(find.text('Discard workout'), 300, scrollable: _sessionList);
  await _tap(find.text('Discard workout'));
  // With sets: the bar's question, then its Undo (F191).
  if (find.text('Discard workout').evaluate().length > 1) {
    await _tap(find.text('Discard workout').last);
    await _waitGone(find.byType(ActiveSessionScreen));
    await _waitGone(find.textContaining('Discarded '));
  }
  await _waitGone(find.byType(ActiveSessionScreen));
  await _settle();
}

/// Moves the workout's list so [row] sits just above the dock: the cards
/// below it are out of view.
Future<void> _rowAboveDock(Finder row) async {
  await _t.ensureVisible(row);
  await _settle(const Duration(milliseconds: 300));
  final dockTop = _t.getTopLeft(find.byType(DockSurface)).dy;
  final at = _t.getRect(row);
  final by = dockTop - 24 - at.bottom;
  if (by.abs() > 8) {
    await _t.dragFrom(
      Offset(_t.getCenter(_sessionList).dx, _t.getRect(_sessionList).top + 120),
      Offset(0, by),
    );
    await _settle(const Duration(milliseconds: 800));
  }
}

/// The calendar's cell for [day] while it has no workout.
Finder _pastDay(DateTime day) =>
    find.bySemanticsLabel('${DateFormat.MMMMEEEEd().format(day)}, no workout', skipOffstage: false);

/// The newest day before today with no workout in History (the demo's
/// days depend on the day it was seeded).
DateTime _emptyPastDay() {
  final now = DateTime.now();
  for (var i = 1; i < 60; i++) {
    final day = DateTime(now.year, now.month, now.day - i);
    if (!_history.sessions.any((s) => DateUtils.isSameDay(s.date, day))) return day;
  }
  fail('No empty day in the last 60');
}

Future<void> _pass(String mode) async {
  debugPrint('P7AB MODE $mode');
  await _settings.setThemeMode(mode == 'dark' ? ThemeMode.dark : ThemeMode.light);
  await _settle(const Duration(seconds: 1));

  // ---- Push Day: a superset in the workout, a round, Remove with Undo ----

  await _step('$mode: Push Day\'s workout; Overhead Press ⋮ › Add to superset', () async {
    final card = await _showRoutine(_push);
    await _tap(find.descendant(of: card, matching: find.text('Start workout')));
    await _waitFor(find.byType(ActiveSessionScreen));
    await _settle(const Duration(seconds: 2));
    final c = _session;
    expect([for (final e in c.exercises) e.exercise.name], [_bench, _ohp, _pushdown]);
    await _cardMenu(_ohp, 'Add to superset');
    await _waitFor(find.text('Superset $_ohp with…'));
    expect(find.text('Done in turn, a set of each, then rest.'), findsOneWidget);
    await _shot('${mode}_01_workout_superset_sheet');
    await _tapInPlace(_sheetRow(_pushdown));
    await _waitGone(find.text('Superset $_ohp with…'));
    final ohp = c.exercises.firstWhere((e) => e.exercise.name == _ohp);
    final pushdown = c.exercises.firstWhere((e) => e.exercise.name == _pushdown);
    expect(c.supersetOf(ohp)?.cardLabel, 'Superset A1');
    expect(c.supersetOf(pushdown)?.cardLabel, 'Superset A2');
    expect(c.supersetOf(c.exercises.first), isNull, reason: 'the bench stays out of it');
    // The pill and the 3 dp rail on each member's card (§7.5: the letter
    // with the colour).
    for (final name in [_ohp, _pushdown]) {
      final cardOf = _sessionCards(name).first;
      expect(find.descendant(of: cardOf, matching: find.byType(SupersetPill)), findsOneWidget);
      expect(
        find.descendant(of: cardOf, matching: find.byKey(SupersetRail.railKey)),
        findsOneWidget,
      );
    }
    await _t.ensureVisible(_sessionCards(_ohp).first);
    await _settle();
    await _shot('${mode}_02_workout_superset_pills');
  });

  await _step(
    '$mode: a round: no rest after A1, focus on A2; A2\'s own rest, focus back on A1',
    () async {
      final c = _session;
      final ohp = c.exercises.firstWhere((e) => e.exercise.name == _ohp);
      final pushdown = c.exercises.firstWhere((e) => e.exercise.name == _pushdown);
      final ohpSet1 = _inCard(_sessionCards(_ohp).first, 'Mark set 1 done').first;
      await _rowAboveDock(ohpSet1);
      final pushRow = _inCard(_sessionCards(_pushdown).first, 'Mark set 1 done').first;
      final listRect = _t.getRect(_sessionList);
      final dockTop = _t.getTopLeft(find.byType(DockSurface)).dy;
      final beforeTop = _t.getRect(pushRow).top;
      debugPrint(
        'P7AB note: A2\'s set 1 at ${beforeTop.round()} before (dock at ${dockTop.round()})',
      );
      await _tapInPlace(ohpSet1);
      await _settle(const Duration(seconds: 1));
      expect(ohp.sets, hasLength(1));
      expect(ohp.sets.single.supersetGroup, isNotNull, reason: 'logged with its group');
      expect(_rest.isRunning, isFalse, reason: 'no rest between the members');
      expect(find.byKey(RestTimerBar.runningKey), findsNothing);
      expect(identical(c.focusedExercise, pushdown), isTrue, reason: 'the focus moves to A2');
      // Smart Superset Scrolling (§2.8): A2's current row in view, above the
      // dock.
      final after = _t.getRect(pushRow);
      debugPrint('P7AB note: A2\'s set 1 at ${after.top.round()} after');
      expect(after.top, greaterThanOrEqualTo(listRect.top - 1));
      expect(after.bottom, lessThanOrEqualTo(_t.getTopLeft(find.byType(DockSurface)).dy + 1));
      await _shot('${mode}_03_round_a1_logged_focus_a2');

      // The dock's Log: A2's set 1 ends the round, and A2 rests its own.
      await _tapInPlace(find.byType(LogSetButton));
      await _settle(const Duration(seconds: 1));
      expect(pushdown.sets, hasLength(1));
      expect(pushdown.sets.single.supersetGroup, ohp.sets.single.supersetGroup);
      expect(_rest.isRunning, isTrue, reason: 'the round\'s end rests');
      debugPrint('P7AB note: the round\'s rest ${_rest.totalSeconds} s');
      expect(_rest.totalSeconds, 90, reason: 'Tricep Pushdown\'s own 1:30');
      expect(identical(c.focusedExercise, ohp), isTrue, reason: 'back to A1 for the next round');
      await _shot('${mode}_04_round_end_rest_focus_a1');
      await _skipRest();
    },
  );

  await _step('$mode: Remove from superset, with Undo', () async {
    final c = _session;
    await _cardMenu(_pushdown, 'Remove from superset');
    await _waitFor(find.text('$_pushdown left Superset A.'));
    await _shot('${mode}_05_left_superset_undo', quick: true);
    expect(
      c.exercises.every((e) => c.supersetOf(e) == null),
      isTrue,
      reason: 'a group of one is none',
    );
    await _tapInPlace(find.text('Undo'));
    await _settle();
    final ohp = c.exercises.firstWhere((e) => e.exercise.name == _ohp);
    final pushdown = c.exercises.firstWhere((e) => e.exercise.name == _pushdown);
    expect(c.supersetOf(ohp)?.label, 'Superset A');
    expect(c.supersetOf(pushdown)?.label, 'Superset A');
    expect([for (final e in c.exercises) e.exercise.name], [_bench, _ohp, _pushdown]);
    await _waitGone(find.text('$_pushdown left Superset A.'), timeout: const Duration(seconds: 10));
    await _t.ensureVisible(_sessionCards(_ohp).first);
    await _settle();
    await _shot('${mode}_06_superset_back');
  });

  // ---- The same exercise twice ----

  await _step('$mode: the bench added again: "Added" in the picker, a second card', () async {
    final c = _session;
    await _addExercise();
    await _pick(_bench, added: true, shot: '${mode}_07_picker_added');
    await _waitFor(_sessionCards(_bench).at(1));
    final benches = [
      for (final e in c.exercises)
        if (e.exercise.name == _bench) e,
    ];
    expect([for (final e in benches) e.occurrence], [0, 1]);
    // A set on each card: each its own set 1.
    for (final (i, e) in benches.indexed) {
      final card = _sessionCards(_bench).at(i);
      final set1 = _inCard(card, 'Mark set 1 done');
      final row = set1.evaluate().isNotEmpty
          ? set1.first
          : _inCard(card, RegExp(r'^Mark .* done$')).first;
      await _t.ensureVisible(row);
      await _settle(const Duration(milliseconds: 300));
      await _tapInPlace(row);
      await _settle(const Duration(seconds: 1));
      await _skipRest();
      expect(e.sets, isNotEmpty, reason: 'card ${i + 1} logged');
    }
    expect({for (final x in benches[0].sets) x.occurrence}, {0});
    expect(
      [for (final x in benches[1].sets) (x.occurrence, x.setNumber)],
      [(1, 1)],
      reason: 'the second card numbers its own sets',
    );
    await _t.ensureVisible(_sessionCards(_bench).at(1));
    await _settle();
    await _shot('${mode}_08_second_bench_logged');
  });

  // ---- A workout note ----

  await _step('$mode: a workout note at the end of the list', () async {
    final c = _session;
    await _t.scrollUntilVisible(
      find.byKey(ActiveSessionScreen.notesKey),
      300,
      scrollable: _sessionList,
    );
    await _settle();
    await _tap(find.text(kAddWorkoutNote));
    await _waitFor(find.text('Workout note'));
    expect(find.textContaining('Only for this workout'), findsOneWidget);
    final note = 'Packed gym ($mode), short rests';
    await _t.enterText(
      find.descendant(of: find.byType(BottomSheet), matching: find.byType(TextField)),
      note,
    );
    await _settle();
    await _shot('${mode}_09_workout_note_sheet');
    await _tapInPlace(find.text('Done'));
    await _waitGone(find.text('Workout note'));
    FocusManager.instance.primaryFocus?.unfocus();
    await _settle();
    expect(c.notes, note);
    await _t.scrollUntilVisible(find.text(note), 300, scrollable: _sessionList);
    await _settle();
    expect(find.bySemanticsLabel('Edit workout note'), findsOneWidget);
    await _shot('${mode}_10_workout_note_shown');
  });

  await _step('$mode: Push Day\'s workout discarded', () async {
    await _discardWorkout();
    expect(_history.inProgress, isEmpty);
  });

  // ---- A past workout from History's calendar ----

  late DateTime day;
  await _step('$mode: History › Calendar: an empty past day offers Log a past workout', () async {
    await _tab('History');
    // The view stays as it was left (the light pass finds the calendar).
    if (find.byType(HistoryCalendar, skipOffstage: false).evaluate().isEmpty) {
      await _tapInPlace(find.text('Calendar'));
    }
    await _waitFor(find.byType(HistoryCalendar, skipOffstage: false));
    day = _emptyPastDay();
    debugPrint('P7AB note: logging a past workout on $day');
    final cell = _pastDay(day);
    await _waitFor(cell);
    await _t.ensureVisible(cell);
    await _settle();
    await _shot('${mode}_11_calendar');
    await _tapInPlace(cell);
    await _waitFor(find.text(DateFormat.MMMMEEEEd().format(day)));
    await _shot('${mode}_12_past_day_sheet');
    await _tapInPlace(find.text('Log a past workout').last);
    // Which workout it was (F58): the demo has routines; this one is freeform.
    await _waitFor(find.text('Which workout was it?'));
    await _tapInPlace(find.text('Freeform workout').last);
    await _waitFor(find.byType(ActiveSessionScreen));
    await _settle(const Duration(seconds: 1));
    final c = _session;
    expect(c.loggedFor, day);
    expect(find.text('Workout on ${DateFormat.MMMd().format(day)}'), findsOneWidget);
    expect(find.text('Past workout'), findsOneWidget);
    await _shot('${mode}_13_past_workout_empty');
  });

  await _step(
    '$mode: the past workout: a set, no rest, the length asked, saved on its day',
    () async {
      final c = _session;
      await _addExercise();
      await _pick(_squat);
      await _waitFor(_sessionCards(_squat));
      await _settle();
      await _tapInPlace(find.byType(LogSetButton));
      await _settle(const Duration(seconds: 1));
      expect(c.exercises.single.sets, hasLength(1));
      expect(_rest.isRunning, isFalse, reason: 'no rest after a set typed in after the fact');
      await _shot('${mode}_14_past_workout_set');
      await _t.tap(find.text('Finish').first);
      await _settle(const Duration(seconds: 1));
      await _waitFor(find.text('How long did it take?'));
      await _shot('${mode}_15_past_workout_length');
      await _tapInPlace(find.text('Finish').last);
      await _waitFor(find.byType(WorkoutSummaryScreen));
      await _settle(const Duration(seconds: 2));
      final saved = _history.find(c.session.id);
      expect(saved, isNotNull);
      expect(DateUtils.isSameDay(saved!.date, day), isTrue, reason: 'saved on the day it was for');
      expect(
        find.textContaining(DateFormat('EEEE, MMM d').format(day)),
        findsWidgets,
        reason: 'the summary says the day',
      );
      await _shot('${mode}_16_past_workout_summary');
      final keep = find.text('Keep original');
      if (keep.evaluate().isNotEmpty) await _tap(keep);
      await _tapInPlace(find.text('Done'));
      await _waitFor(find.byType(MainShell));
      await _settle();
    },
  );

  await _step('$mode: the calendar has the day filled in', () async {
    await _tab('History');
    if (find.byType(HistoryCalendar, skipOffstage: false).evaluate().isEmpty) {
      await _tapInPlace(find.text('Calendar'));
    }
    await _waitFor(find.byType(HistoryCalendar, skipOffstage: false));
    await _settle();
    expect(_pastDay(day), findsNothing, reason: 'the day has its workout now');
    await _shot('${mode}_17_calendar_day_filled');
  });

  // ---- The builder: a superset, Remove with Undo, saved ----

  final pull = _routines.routines.firstWhere((r) => r.name == _pull);
  final pullItems = [..._routines.itemsFor(pull.id)];
  List<(String, int?)> pullLayout() {
    final library = _shell.read<LibraryStore>();
    return [
      for (final i in _routines.itemsFor(pull.id))
        (library.find(i.exerciseId)?.name ?? '?', i.supersetGroup),
    ];
  }

  await _step(
    '$mode: the builder: Lat Pulldown ⋮ › Add to superset, the curl moved next to it',
    () async {
      final card = await _showRoutine(_pull);
      await _tap(find.descendant(of: card, matching: find.byTooltip('More')));
      await _tapInPlace(find.text('Edit').last);
      await _waitFor(find.byType(RoutineBuilderScreen));
      await _settle();
      await _cardMenu(_lat, 'Add to superset', within: _builderCard(_lat));
      await _waitFor(find.text('Superset $_lat with…'));
      await _shot('${mode}_18_builder_superset_sheet');
      await _tapInPlace(_sheetRow(_curl));
      await _waitGone(find.text('Superset $_lat with…'));
      double topOf(String name) => _t.getTopLeft(_builderCard(name)).dy;
      expect(topOf(_lat), lessThan(topOf(_curl)));
      // The row's card may be past the list's cache; the save below checks
      // the order too.
      if (_builderCard(_row).evaluate().isNotEmpty) {
        expect(topOf(_curl), lessThan(topOf(_row)), reason: 'the curl next to the pulldown');
      }
      for (final name in [_lat, _curl]) {
        expect(
          find.descendant(of: _builderCard(name), matching: find.byType(SupersetPill)),
          findsOneWidget,
        );
      }
      expect(
        find.descendant(of: _builderCard(_row), matching: find.byType(SupersetPill)),
        findsNothing,
      );
      await _t.ensureVisible(_builderCard(_lat));
      await _settle();
      await _shot('${mode}_19_builder_superset_pills');
    },
  );

  await _step('$mode: the builder: Remove from superset with Undo, then saved', () async {
    await _cardMenu(_curl, 'Remove from superset', within: _builderCard(_curl));
    await _waitFor(find.text('$_curl left Superset A.'));
    expect(find.byType(SupersetPill, skipOffstage: false), findsNothing);
    await _shot('${mode}_20_builder_left_superset_undo', quick: true);
    await _tapInPlace(find.text('Undo'));
    await _settle();
    // Back to the top, where both members' cards are.
    final list = find
        .descendant(of: find.byKey(RoutineBuilderScreen.listKey), matching: find.byType(Scrollable))
        .first;
    for (var i = 0; i < 2; i++) {
      await _t.drag(list, const Offset(0, 1500));
      await _settle(const Duration(milliseconds: 300));
    }
    expect(find.byType(SupersetPill, skipOffstage: false), findsNWidgets(2));
    await _shot('${mode}_20b_builder_superset_undone');
    await _tap(find.text('Save changes'));
    await _waitGone(find.byType(RoutineBuilderScreen));
    final layout = pullLayout();
    expect(layout.take(3).toList(), [(_lat, 0), (_curl, 0), (_row, null)]);
    expect(layout.skip(3).every((x) => x.$2 == null), isTrue);
  });

  await _step('$mode: Pull Day\'s workout starts with its superset', () async {
    final card = await _showRoutine(_pull);
    await _tap(find.descendant(of: card, matching: find.text('Start workout')));
    await _waitFor(find.byType(ActiveSessionScreen));
    await _settle(const Duration(seconds: 2));
    final c = _session;
    expect(
      [for (final e in c.exercises.take(3)) (e.exercise.name, c.supersetOf(e)?.cardLabel)],
      [(_lat, 'Superset A1'), (_curl, 'Superset A2'), (_row, null)],
    );
    await _shot('${mode}_21_pull_day_superset');
    await _discardWorkout();
    // Pull Day as it was.
    await _routines.save(pull, pullItems);
    await _settle();
    expect(pullLayout().take(3).toList(), [(_lat, null), (_row, null), (_curl, null)]);
  });
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('P7 part 3: the same exercise twice, a workout note, a past workout, supersets', (
    tester,
  ) async {
    _t = tester;
    // The set rows and the calendar's days are found by their labels.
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
    _acks = Directory('${(await getApplicationDocumentsDirectory()).path}/p7ab_shots')
      ..createSync(recursive: true);
    await app.main();
    // Says which step a framework error came in, then reports it as usual.
    final report = FlutterError.onError;
    FlutterError.onError = (details) {
      debugPrint('P7AB ERROR in "$_current": ${details.exceptionAsString()}');
      report?.call(details);
    };
    await _waitFor(find.byType(MainShell));
    _settings = _shell.read<SettingsController>();
    _routines = _shell.read<RoutineStore>();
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
      debugPrint('P7AB MODE done');
      FlutterError.onError = report;
      semantics.dispose();
    }
  });
}
