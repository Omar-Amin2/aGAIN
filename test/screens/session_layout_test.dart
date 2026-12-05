import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/models/exercise.dart';
import 'package:workout_tracker/models/experience_level.dart';
import 'package:workout_tracker/models/routine_exercise.dart';
import 'package:workout_tracker/models/set_entry.dart';
import 'package:workout_tracker/models/workout_session.dart';
import 'package:workout_tracker/screens/active_session_screen.dart';
import 'package:workout_tracker/screens/main_shell.dart';
import 'package:workout_tracker/services/session_planner.dart';
import 'package:workout_tracker/state/active_session_controller.dart';
import 'package:workout_tracker/widgets/rest_timer_bar.dart';
import 'package:workout_tracker/widgets/session/exercise_card.dart';
import 'package:workout_tracker/widgets/session/set_dock.dart';

import '../support/fonts.dart';
import '../support/harness.dart';

/// The session's vertical budget (§7.6) on a small phone: what must be on
/// screen without scrolling, and nothing overflowing at large text.
void main() {
  setUpAll(loadAppFonts);

  const small = Size(360, 640);

  /// §7.6's phone: a 24 dp status bar and a 16 dp home indicator, as
  /// physical pixels at the harness's 3× density.
  void phoneInsets(WidgetTester tester) {
    tester.view.padding = const FakeViewPadding(top: 24 * 3, bottom: 16 * 3);
    addTearDown(tester.view.resetPadding);
  }

  /// The set table's rows wholly on screen above the bottom glass, logged
  /// or not (each row's SET cell; a Beginner's isn't a button, and a
  /// record's medal opens its records, F261).
  int rowsInView(WidgetTester tester) {
    final dockTop = tester.getTopLeft(find.byType(DockSurface)).dy;
    var n = 0;
    for (final cell in find
        .bySemanticsLabel(RegExp(r'^Set \d+, (normal|personal record)(\. Change set type|\. Show records)?$'))
        .evaluate()) {
      final box = cell.renderObject! as RenderBox;
      final rect = box.localToGlobal(Offset.zero) & box.size;
      if (rect.top >= 0 && rect.bottom <= dockTop) n++;
    }
    return n;
  }

  /// Back Squat 3 × 5, then Leg Press 3 × 10.
  final twoExercises = [
    ...testRoutineItems,
    const RoutineExercise(
      id: 'item-leg-press',
      routineId: 'routine-legs',
      exerciseId: 'seed-leg-press',
      targetSets: 3,
      targetReps: 10,
      targetWeight: 160,
      orderInRoutine: 1,
      restSeconds: 90,
    ),
  ];

  /// Set rows in view while resting with the effort row up (workout-ui):
  /// its question above the slider and the grabber's room cost the fourth
  /// on a 360×640 phone; idle keeps 5.
  const restingRows = 3;

  /// Whether [f] is wholly on screen, above the bottom glass.
  void expectOnScreen(WidgetTester tester, Finder f, String what) {
    final rect = tester.getRect(f);
    final dockTop = tester.getTopLeft(find.byType(DockSurface)).dy;
    expect(rect.top, greaterThanOrEqualTo(0), reason: '$what starts at ${rect.top}');
    expect(rect.bottom, lessThanOrEqualTo(dockTop), reason: '$what ends at ${rect.bottom}, the dock at $dockTop');
  }

  testWidgets('360×640: header, current row, Log, the rest slot and the next exercise are visible',
      (tester) async {
    phoneInsets(tester);
    await pumpSession(tester, size: small, items: twoExercises);
    expectOnScreen(tester, find.text('Finish'), 'Finish');
    expectOnScreen(tester, find.byTooltip('Minimise workout'), 'the minimise button');
    expect(tester.getTopLeft(find.byTooltip('Minimise workout')).dy, greaterThanOrEqualTo(24),
        reason: 'below the status bar');
    expectOnScreen(tester, find.bySemanticsLabel('Mark set 1 done').first, 'the current row');
    expectOnScreen(tester, find.text('Leg Press'), "the next exercise's name");
    final log = tester.getRect(find.byType(LogSetButton));
    expect(log.bottom, lessThanOrEqualTo(small.height - 16), reason: 'above the home indicator');

    // Resting: the panel takes its slot above the dock; Log stays, and the
    // next row is still in view.
    await tester.tap(find.text('Log set 1'));
    await tester.pump();
    final resting = tester.getRect(find.byKey(RestTimerBar.runningKey));
    expect(resting.bottom, lessThanOrEqualTo(log.top));
    expect(tester.getRect(find.byType(LogSetButton)), log);
    expectOnScreen(tester, find.bySemanticsLabel('Mark set 2 done').first, 'the current row, resting');
    expectOnScreen(tester, find.text('Finish'), 'Finish, resting');
  });

  testWidgets('360×640 with real insets: 5 rows in view idle and 3 while resting (§7.6)', (tester) async {
    phoneInsets(tester);
    await pumpSession(tester, size: small, items: [
      testRoutineItems.single.copyWith(targetSets: 8),
      twoExercises.last,
    ]);
    expect(rowsInView(tester), greaterThanOrEqualTo(5), reason: 'idle, every one of them to do');
    final log = tester.getRect(find.byType(LogSetButton));

    await tester.tap(find.text('Log set 1'));
    await tester.pump();
    expect(find.byKey(RestTimerBar.runningKey), findsOneWidget);
    expect(rowsInView(tester), greaterThanOrEqualTo(restingRows), reason: 'resting, the panel over the dock');
    expect(tester.getRect(find.byType(LogSetButton)), log, reason: 'Log stays put');
    final dock = tester.getRect(find.byType(DockSurface));
    expect(dock.height, lessThanOrEqualTo(200 + 64 + DockGrabber.height), reason: 'dock, rest panel and grabber');
  });

  testWidgets(
      '360×640 with real insets, resting: the current row and 3 set rows stay in view, '
      'whatever the panel shows', (tester) async {
    phoneInsets(tester);
    final time = FakeClock();
    await time.run(() async {
      final s = await pumpSession(tester, size: small, items: [
        testRoutineItems.single.copyWith(targetSets: 8),
        twoExercises.last,
      ]);
      final log = tester.getRect(find.byType(LogSetButton));
      final panel = find.byType(RestTimerBar);
      double? panelHeight;

      /// The budget in one panel state, with set [current] the dock's.
      void expectBudget(String state, int current) {
        expect(rowsInView(tester), greaterThanOrEqualTo(restingRows), reason: state);
        expectOnScreen(tester, find.bySemanticsLabel('Mark set $current done').first, 'the current row, $state');
        expect(tester.getRect(find.byType(LogSetButton)), log, reason: 'Log stays put, $state');
        // One height in every state: nothing in the list moves when the
        // panel changes what it says.
        final height = tester.getSize(panel).height;
        expect(height, RestTimerBar.minHeight, reason: state);
        panelHeight ??= height;
        expect(height, panelHeight, reason: state);
        for (final button in tester.widgetList<RestBarButton>(find.byType(RestBarButton))) {
          final size = tester.getSize(find.byWidget(button));
          expect(size.width >= 48 && size.height >= 48, isTrue, reason: '${button.label} is $size, $state');
        }
        // The dock (grabber, effort row, steppers, Log) and the panel: 45%
        // of the phone at most, and it folds to its Log row.
        expect(tester.getSize(find.byType(DockSurface)).height, lessThanOrEqualTo(small.height * 0.45),
            reason: state);
      }

      await tester.tap(find.text('Log set 1'));
      await tester.pump();
      expect(find.byKey(RestTimerBar.runningKey), findsOneWidget);
      expectBudget('running', 2);

      await tester.tap(find.bySemanticsLabel('15 seconds less rest'));
      await tester.pump();
      expect(find.text('Keep 1:15'), findsOneWidget);
      expectBudget('Keep', 2);

      await tester.pump(const Duration(seconds: 80));
      expect(find.byKey(RestTimerBar.overtimeKey), findsOneWidget);
      expectBudget('overtime', 2);

      // Timers off: no panel at all, only the header's ⏱ (H7).
      await s.app.settings.setRestTimersEnabled(false);
      await tester.tap(find.text('Log set 2'));
      await tester.pump();
      expect(find.byType(RestTimerBar), findsNothing);
      expect(rowsInView(tester), greaterThanOrEqualTo(restingRows + 1), reason: 'timers off: the effort row, no panel');
      expect(tester.getRect(find.byType(LogSetButton)), log, reason: 'Log stays put, timers off');

      // "Compact rest bar": Hevy's one line, shorter than the panel.
      await s.app.settings.setRestTimersEnabled(true);
      await s.app.settings.setCompactRestBar(true);
      await tester.tap(find.text('Log set 3'));
      await tester.pump();
      // The list follows the current row up from under the dock.
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      expect(find.byKey(RestTimerBar.compactKey), findsOneWidget);
      expect(tester.getSize(panel).height, lessThan(RestTimerBar.minHeight));
      expect(rowsInView(tester), greaterThanOrEqualTo(restingRows), reason: 'compact');
      expectOnScreen(tester, find.bySemanticsLabel('Mark set 4 done').first, 'the current row, compact');
      expect(tester.getRect(find.byType(LogSetButton)), log, reason: 'Log stays put, compact');
      s.rest.skip();
    });
  });

  /// Back Squat [kg] × 5 for each of [sets] sets, three days ago.
  Future<void> squatHistory(AppHarness app, {int sets = 8, double kg = 100}) async {
    final start = DateTime.now().subtract(const Duration(days: 3));
    await app.sessions.insertSession(WorkoutSession(id: 'past', date: start, durationSeconds: 0));
    for (var i = 0; i < sets; i++) {
      await app.sessions.insertSet(SetEntry(
        id: 'past-$i',
        sessionId: 'past',
        exerciseId: 'seed-back-squat',
        actualReps: 5,
        actualWeight: kg,
        setNumber: i + 1,
        loggedAt: start.add(Duration(minutes: 3 * i)),
      ));
    }
    await app.sessions.finishSession('past', 3600, start.add(const Duration(hours: 1)));
  }

  /// Back Squat 8 × 5, linear (an Intermediate's program names its rule).
  final eightSquats = testRoutineItems.single.copyWith(targetSets: 8, progression: () => ProgressionRule.linear);

  // Progression (roadmap §4.7 "UI"): the chip takes the target's place in
  // the header's second line, so it costs no set row.
  testWidgets("360×640 with real insets: an Intermediate's suggestion chip costs no row: 5 idle, 3 resting",
      (tester) async {
    phoneInsets(tester);
    final s = await pumpSession(tester,
        size: small, items: [eightSquats, twoExercises.last], beforeStart: squatHistory);
    // The merge of main into p5b: one line, never "Try 105 kg / × 5 (+5)"
    // split over two; on a 360 dp phone beside "Rest 1:30" that is the short
    // form (the reps are the rows'), its number whole.
    expect(find.text('Try 105 kg'), findsOneWidget, reason: "the chip's one line on a 360 dp phone");
    expect(find.textContaining('\n'), findsNothing, reason: 'no two-line chip');
    expectOnScreen(tester, find.text('Use'), 'Use');
    final use = tester.getSize(find.ancestor(of: find.text('Use'), matching: find.byType(InkWell)).first);
    expect(use.width >= 48 && use.height >= 48, isTrue, reason: 'Use is $use');
    expect(rowsInView(tester), greaterThanOrEqualTo(5), reason: 'idle');

    await tester.tap(find.text('Use'));
    await tester.pump();
    expect(find.text('↑ 5 kg\nWhy?'), findsOneWidget, reason: 'beside Undo, on two lines');
    expect(rowsInView(tester), greaterThanOrEqualTo(5), reason: 'the chip as applied');
    await tester.tap(find.text('Log set 1'));
    await tester.pump();
    expect(rowsInView(tester), greaterThanOrEqualTo(restingRows), reason: 'resting');
    expectOnScreen(tester, find.bySemanticsLabel('Mark set 2 done').first, 'the current row, resting');
    s.rest.skip();
  });

  // A Beginner's form cue is a short line with nothing to tap ("More tips"
  // is in the ⋮ sheet), tucked under the header's 48 dp line: the card is
  // a few dp taller, not a set row (§7.6, the same budget as above).
  testWidgets("360×640 with real insets: a Beginner's cue and chip cost no row: 5 idle, 3 resting",
      (tester) async {
    phoneInsets(tester);
    final s = await pumpSession(tester,
        size: small,
        prefs: {'training.level': 'beginner'},
        items: [eightSquats, twoExercises.last],
        beforeStart: squatHistory);
    // Beside "Not today", wider than "Undo" was (F233), it takes its two
    // lines: the whole chip, "Why?" too.
    expect(find.text('↑ 5 kg\nWhy?'), findsOneWidget, reason: 'the whole chip, "Why?" too');
    expectOnScreen(tester, find.text('Brace, sit down between your heels, then drive up.'), 'the cue');
    expect(rowsInView(tester), greaterThanOrEqualTo(5), reason: 'idle');
    expectOnScreen(tester, find.text('Not today'), 'Not today');
    await tester.tap(find.text('Log set 1'));
    await tester.pump();
    expect(rowsInView(tester), greaterThanOrEqualTo(restingRows), reason: 'resting');
    expectOnScreen(tester, find.bySemanticsLabel('Mark set 2 done').first, 'the current row, resting');
    s.rest.skip();
  });

  testWidgets(
      "360×640 with real insets: a Beginner's first workout, cue and \"First time?\": "
      'all 3 sets of Leg Press idle, the current row resting', (tester) async {
    phoneInsets(tester);
    final s = await pumpSession(tester,
        size: small,
        prefs: {'training.level': 'beginner'},
        librarySeed: bundledLibrary,
        items: [
          twoExercises.last.copyWith(
              orderInRoutine: 0, targetRepsMax: () => 12, progression: () => ProgressionRule.doubleProgression),
        ]);
    await tester.pumpAndSettle();
    expect(find.text("First time? See how it's done"), findsOneWidget);
    // Calibration's whole instruction on a machine, on two lines.
    expect(find.text('Pick a weight or pin\nfor 10–12 reps'), findsOneWidget);
    expect(rowsInView(tester), 3, reason: 'idle');
    await tester.tap(find.text('Log set 1'));
    await tester.pump();
    expectOnScreen(tester, find.bySemanticsLabel('Mark set 2 done').first, 'the current row, resting');
    expect(tester.getRect(find.byType(LogSetButton)).bottom, lessThanOrEqualTo(small.height - 16));
    s.rest.skip();
  });

  testWidgets('when an exercise is done, the next one scrolls into view with the focus',
      (tester) async {
    final s = await pumpSession(tester, size: small, items: [
      testRoutineItems.single.copyWith(targetSets: 6),
      twoExercises.last,
    ]);
    for (var n = 1; n <= 6; n++) {
      s.controller.logRow(s.controller.exercises.first, (setNumber: n, side: null));
      await tester.pump();
    }
    await tester.pumpAndSettle();
    expect(find.text('Log set 1'), findsOneWidget);
    expect(find.text('Leg Press'), findsNWidgets(2), reason: 'the card and the dock');
    expectOnScreen(tester, find.bySemanticsLabel('Mark set 1 done').last, "Leg Press's first row");
  });

  /// Back Squat single side, right first, with [sets] sets (two lines each),
  /// then Leg Press.
  Future<SessionHarness> singleSideSquat(WidgetTester tester, {int sets = 5}) async {
    phoneInsets(tester);
    final s = await pumpSession(tester, size: small, items: [
      testRoutineItems.single.copyWith(targetSets: sets),
      twoExercises.last,
    ]);
    await s.app.library.setDetails('seed-back-squat', isUnilateral: true, weakerSide: Side.right);
    await tester.pump();
    return s;
  }

  ScrollPosition listPosition(WidgetTester tester) => tester
      .state<ScrollableState>(find.descendant(of: find.byType(ListView), matching: find.byType(Scrollable)))
      .position;

  /// The dock's Log, and the list's scroll to the next row run out (a rest
  /// may be counting down, so nothing settles).
  Future<void> logByDock(WidgetTester tester) async {
    await tester.tap(find.byType(LogSetButton));
    await tester.pump();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
  }

  testWidgets('360×640 with real insets: logging line after line of a single-side exercise, the list follows, '
      'the current row above the dock, resting or not', (tester) async {
    await singleSideSquat(tester);
    var moved = false;
    for (var set = 1; set <= 5; set++) {
      for (final side in ['right', 'left']) {
        expectOnScreen(tester, find.bySemanticsLabel('Mark set $set, $side side done').first, 'set $set, $side');
        final before = listPosition(tester).pixels;
        await logByDock(tester);
        moved |= listPosition(tester).pixels != before;
      }
    }
    expect(moved, isTrue, reason: 'ten lines and the note do not fit above the dock');
    expect(tester.takeException(), isNull);
  });

  testWidgets('the list follows only a row gone under the dock: one above the view, or the list being dragged, '
      'stays where it is', (tester) async {
    final s = await singleSideSquat(tester);
    final position = listPosition(tester);
    // A finger on the list: set 2 goes under the dock as the rest starts.
    await logByDock(tester);
    final drag = await tester.startGesture(tester.getCenter(find.byType(ListView)));
    for (var i = 0; i < 4; i++) {
      await drag.moveBy(const Offset(0, -15));
      await tester.pump();
    }
    final dragged = position.pixels;
    expect(dragged, greaterThan(0));
    await logByDock(tester);
    expect(position.pixels, dragged, reason: 'the lifter is scrolling: left to them');
    await drag.up();
    await tester.pump(const Duration(seconds: 1));
    s.rest.skip();

    // The lifter looks at the leg press: the squat's rows are above the view.
    for (var i = 0; i < 4; i++) {
      position.jumpTo(position.maxScrollExtent);
      await tester.pump();
    }
    final scrolled = position.pixels;
    await logByDock(tester);
    await logByDock(tester);
    expect(position.pixels, scrolled, reason: 'set 2 is above the view: left alone');
    s.rest.skip();
  });

  testWidgets('with reduced motion it jumps, and a quick second tap on the ✓ that moved under the finger logs '
      'nothing', (tester) async {
    tester.platformDispatcher.accessibilityFeaturesTestValue = const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    final s = await singleSideSquat(tester);
    final squat = s.controller.exercises.first;
    final position = listPosition(tester);
    // Log by the dock until a line goes under it and the list jumps.
    var logged = 0;
    while (logged < 9) {
      final before = position.pixels;
      await tester.tap(find.byType(LogSetButton));
      await tester.pump();
      await tester.pump();
      logged++;
      if (position.pixels != before) break;
    }
    expect(logged, lessThan(9), reason: 'the list jumped');
    expect(squat.sets, hasLength(logged));
    final row = s.controller.currentRowOf(squat);
    final tick = find.bySemanticsLabel(RegExp('^Mark set ${row.setNumber}, (left|right) side done\$')).first;
    expectOnScreen(tester, tick, 'the current row, at once');
    await tester.tap(tick, warnIfMissed: false);
    await tester.pump();
    expect(squat.sets, hasLength(logged), reason: 'the tap held a moment after the jump');
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(tick);
    await tester.pump();
    expect(squat.sets, hasLength(logged + 1), reason: 'then a tap logs again');
    s.rest.skip();
  });

  testWidgets('a tablet turned mid-workout keeps the exercise at the top of the view there, both ways; the keyboard '
      'moves nothing', (tester) async {
    const ids = [
      'seed-back-squat',
      'seed-leg-press',
      'seed-bench-press',
      'seed-lat-pulldown',
      'seed-overhead-press',
      'seed-bicep-curl',
      'seed-seated-cable-row',
      'seed-tricep-pushdown',
    ];
    final s = await pumpSession(tester, size: const Size(800, 1280), items: [
      for (final (i, id) in ids.indexed)
        testRoutineItems.single.copyWith(id: 'item-$i', exerciseId: id, targetSets: 3 + i % 3, orderInRoutine: i),
    ]);
    final press = find.byKey(GlobalObjectKey(s.controller.exercises[4]));
    final position = listPosition(tester);
    unawaited(Scrollable.ensureVisible(tester.element(press)));
    await tester.pumpAndSettle();
    void expectAtTop(String when) {
      final top = tester.getTopLeft(press).dy - tester.getTopLeft(find.byType(ListView)).dy;
      expect(top.abs(), lessThan(2), reason: 'Overhead Press at $top, $when');
    }

    expectAtTop('in portrait');
    tester.view.physicalSize = const Size(1280, 800) * 3;
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(find.byKey(GlobalObjectKey(s.controller.exercises[5]))).dy,
        tester.getTopLeft(press).dy, reason: 'two columns now');
    expectAtTop('turned to landscape');
    tester.view.physicalSize = const Size(800, 1280) * 3;
    await tester.pumpAndSettle();
    expectAtTop('and back');

    final before = position.pixels;
    tester.view.viewInsets = const FakeViewPadding(bottom: 300 * 3);
    addTearDown(tester.view.resetViewInsets);
    await tester.pumpAndSettle();
    expect(position.pixels, before, reason: 'the width is the same: nothing anchored');
  });

  /// The session screen at [scale] text, over the app's own clamp.
  Future<ActiveSessionController> pushAtScale(WidgetTester tester, AppHarness app, double scale) async {
    final c = await ActiveSessionController.start(
      repo: app.sessions,
      routine: testRoutine,
      items: twoExercises,
      library: app.library.byId,
    );
    Navigator.of(tester.element(find.byType(MainShell)))
        .push(MaterialPageRoute<void>(
          builder: (context) => MediaQuery(
            data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)),
            child: ActiveSessionScreen(controller: c),
          ),
        ))
        .ignore();
    await tester.pumpAndSettle();
    return c;
  }

  group("at 130% and 200% a card's name has two lines on a 360 dp phone (F223)", () {
    const lifts = ['fedb-Romanian_Deadlift', 'fedb-Incline_Dumbbell_Press', 'fedb-Incline_Dumbbell_Flyes'];
    const names = ['Romanian Deadlift', 'Incline Dumbbell Press', 'Incline Dumbbell Flyes'];
    final items = [
      for (final (i, id) in lifts.indexed)
        RoutineExercise(
          id: 'item-$i',
          routineId: testRoutine.id,
          exerciseId: id,
          targetSets: 3,
          targetReps: 10,
          targetWeight: 20,
          orderInRoutine: i,
          restSeconds: 90,
        ),
    ];
    final platforms = TargetPlatformVariant({TargetPlatform.android, TargetPlatform.iOS});

    for (final scale in [1.3, 2.0]) {
      testWidgets('at $scale', (tester) async {
        final app = await pumpApp(tester, size: small, librarySeed: bundledLibrary);
        await app.routines.save(testRoutine, items);
        final c = await ActiveSessionController.start(
          repo: app.sessions,
          routine: testRoutine,
          items: items,
          library: app.library.byId,
        );
        Navigator.of(tester.element(find.byType(MainShell)))
            .push(MaterialPageRoute<void>(
              builder: (context) => MediaQuery(
                data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)),
                child: ActiveSessionScreen(controller: c),
              ),
            ))
            .ignore();
        await tester.pumpAndSettle();
        final list = find.descendant(of: find.byType(ListView), matching: find.byType(Scrollable)).first;
        for (final name in names) {
          // Scoped to the card: the dock names the focused exercise too.
          final text = find.descendant(of: find.byType(SessionExerciseCard), matching: find.text(name));
          await tester.scrollUntilVisible(text, 200, scrollable: list);
          if (scale < 2 || name == 'Romanian Deadlift') {
            expect(tester.renderObject<RenderParagraph>(text).didExceedMaxLines, isFalse, reason: name);
          } else {
            // "Incline / Dumbbell Pr…": cut on its second line, where the
            // two lifts no longer read the same.
            expect(tester.getSize(text).height, greaterThan(2 * 32), reason: '$name on two lines');
          }
        }
        if (scale < 2) return;
        // The n/N pill sits under ⋮ at large text, not beside the name.
        final menu = tester.getRect(find.byTooltip('Options for Incline Dumbbell Flyes'));
        final pill = tester.getRect(find
            .descendant(
                of: find.ancestor(of: find.text('Incline Dumbbell Flyes'), matching: find.byType(SessionExerciseCard)),
                matching: find.text('0/3'))
            .first);
        expect(pill.top, greaterThanOrEqualTo(menu.bottom - 1));
        expect(tester.takeException(), isNull);
      }, variant: platforms);
    }
  });

  testWidgets('nothing overflows at TextScaler 2.0 on a 360×640 phone', (tester) async {
    final app = await pumpApp(tester, size: small);
    await app.routines.save(testRoutine, twoExercises);
    // Single side: two lines per set.
    await app.library.setDetails('seed-back-squat', isUnilateral: true, weakerSide: Side.right);
    await pushAtScale(tester, app, 2.0);
    expect(tester.getRect(find.byType(LogSetButton)).bottom, lessThanOrEqualTo(small.height));
    expect(tester.renderObject<RenderParagraph>(find.text('Log set 1, right side')).didExceedMaxLines,
        isFalse, reason: 'the label wraps rather than lose its side');

    // A sheet at the same scale, from the first row, scrolled out from
    // under the dock (the single-side note pushes it down).
    final setCell = find.bySemanticsLabel('Set 1, normal. Change set type').first;
    final hidden = tester.getRect(setCell).bottom - tester.getTopLeft(find.byType(DockSurface)).dy;
    // Scrolled by hand: the middle of the list is under the dock.
    final list = tester.state<ScrollableState>(
        find.descendant(of: find.byType(ListView), matching: find.byType(Scrollable)));
    if (hidden > 0) {
      list.position.jumpTo(list.position.pixels + hidden + 24);
      await tester.pumpAndSettle();
    }
    await tester.tap(setCell);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Failure'));
    await tester.pumpAndSettle();
    expect(find.text('F'), findsOneWidget);

    await tester.tap(find.text('Log failure set, right side'));
    await tester.pump();
    expect(find.byKey(RestTimerBar.runningKey), findsNothing, reason: 'the other side comes straight after');
    await tester.tap(find.text('Log failure set, left side'));
    await tester.pump();
    // The guide, from the ⓘ before anything is picked.
    await tester.tap(find.byTooltip('What is RPE?'));
    await tester.pumpAndSettle();
    expect(find.text('Got it'), findsOneWidget);
    await tester.tap(find.text('Got it'));
    await tester.pumpAndSettle();
    await tester.tap(find.bySemanticsLabel('RPE for failure set, both sides: 8'));
    await tester.pump();
    // Confirmed, the effort row goes.
    await tester.tap(find.text('Confirm'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byKey(RestTimerBar.runningKey), findsOneWidget);
    expect(tester.getRect(find.byType(LogSetButton)).bottom, lessThanOrEqualTo(small.height));

    // The rest of the list, and the guide.
    list.position.jumpTo(list.position.maxScrollExtent);
    await tester.pumpAndSettle();
    expect(find.text('Discard workout'), findsOneWidget, reason: 'the end of the list, stacked');
    expect(find.text('Workout settings'), findsOneWidget);
    // A RenderFlex overflow anywhere would have failed the test by now.
  });

  // The suggestion chip and a Beginner's cue at large text: the chip drops
  // to a line of its own rather than clip, and the cue stays one line.
  for (final level in ExperienceLevel.values) {
    testWidgets('nothing overflows at TextScaler 2.0 with the chip (and the cue), ${level.name}', (tester) async {
      final app = await pumpApp(tester,
          size: small, prefs: {'training.level': level.name, 'training.flag.formCues': true});
      final items = [eightSquats.copyWith(targetSets: 3), twoExercises.last];
      await app.routines.save(testRoutine, items);
      await squatHistory(app, sets: 3);
      final settings = app.training.progressionSettings(app.settings.unit);
      final c = await ActiveSessionController.start(
        repo: app.sessions,
        routine: testRoutine,
        items: items,
        library: app.library.byId,
        plans: await SessionPlanner.load(app.sessions, items: items, library: app.library.byId, settings: settings),
        progression: settings,
      );
      expect(c.exercises.first.progression, isNotNull);
      Navigator.of(tester.element(find.byType(MainShell)))
          .push(MaterialPageRoute<void>(
            builder: (context) => MediaQuery(
              data: MediaQuery.of(context).copyWith(textScaler: const TextScaler.linear(2.0)),
              child: ActiveSessionScreen(controller: c),
            ),
          ))
          .ignore();
      await tester.pumpAndSettle();
      expect(find.text(level == ExperienceLevel.beginner ? 'Not today' : 'Use'), findsOneWidget);
      expect(find.bySemanticsLabel(RegExp(r'^Form tip: ')), findsWidgets);
      final list = tester.state<ScrollableState>(
          find.descendant(of: find.byType(ListView), matching: find.byType(Scrollable)));
      list.position.jumpTo(list.position.maxScrollExtent);
      await tester.pumpAndSettle();
      expect(find.text('Discard workout'), findsOneWidget);
      // A RenderFlex overflow anywhere would have failed the test by now.
    });
  }

  // The merge of main into p5b (the device check at 440 dp): a suggestion
  // to try ("Try 95 kg × 7 · Use") never splits its weight and reps over
  // two lines beside the rest row. Its chip is one line (the sentence, or
  // the plan alone, or the short form), at every width and text scale,
  // with Use a 48 dp target and nothing clipped.
  group("the suggestion chip's numbers stay on one line", () {
    /// Barbell Bench Press 4 × 6–8 at 95 kg after 2 warm-ups (the demo's
    /// Push Day): the next set is a warm-up, so the rest row reads "Rest
    /// 1:00 · next set".
    const bench = RoutineExercise(
      id: 'item-bench',
      routineId: 'routine-legs',
      exerciseId: 'seed-bench-press',
      targetSets: 4,
      targetReps: 6,
      targetRepsMax: 8,
      targetWeight: 95,
      orderInRoutine: 0,
      restSeconds: 180,
      warmupSets: 2,
      progression: ProgressionRule.doubleProgression,
    );

    Future<void> benchHistory(AppHarness app, {int daysAgo = 3}) async {
      final start = DateTime.now().subtract(Duration(days: daysAgo));
      await app.sessions.insertSession(WorkoutSession(id: 'past', date: start, durationSeconds: 0));
      for (var i = 0; i < 4; i++) {
        await app.sessions.insertSet(SetEntry(
          id: 'past-$i',
          sessionId: 'past',
          exerciseId: 'seed-bench-press',
          actualReps: 6,
          actualWeight: 95,
          setNumber: i + 1,
          loggedAt: start.add(Duration(minutes: 3 * i)),
        ));
      }
      await app.sessions.finishSession('past', 3600, start.add(const Duration(hours: 1)));
    }

    for (final size in const [Size(440, 956), Size(402, 874), Size(360, 640)]) {
      for (final scale in const [1.0, 1.3, 2.0]) {
        testWidgets('${size.width.round()} dp at text scale $scale', (tester) async {
          final app = await pumpApp(tester, size: size, prefs: {'training.level': 'intermediate'});
          final items = [bench, twoExercises.last.copyWith(orderInRoutine: 1)];
          await app.routines.save(testRoutine, items);
          await benchHistory(app);
          final settings = app.training.progressionSettings(app.settings.unit);
          final c = await ActiveSessionController.start(
            repo: app.sessions,
            routine: testRoutine,
            items: items,
            library: app.library.byId,
            plans: await SessionPlanner.load(app.sessions, items: items, library: app.library.byId, settings: settings),
            progression: settings,
          );
          Navigator.of(tester.element(find.byType(MainShell)))
              .push(MaterialPageRoute<void>(
                builder: (context) => MediaQuery(
                  data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)),
                  child: ActiveSessionScreen(controller: c),
                ),
              ))
              .ignore();
          await tester.pumpAndSettle();

          final chip = find.byWidgetPredicate((w) => w is Text && (w.data?.startsWith('Try ') ?? false));
          expect(chip, findsOneWidget);
          final text = tester.widget<Text>(chip);
          expect(text.data, isNot(contains('\n')), reason: 'never on two lines');
          expect(text.maxLines, 1);
          expect(tester.renderObject<RenderParagraph>(chip).didExceedMaxLines, isFalse,
              reason: '"${text.data}" is whole');
          expect(text.data, anyOf('Try 95 kg × 7 (+1 rep a set)', 'Try 95 kg × 7', 'Try +1 rep'));
          final use = tester.getSize(find.ancestor(of: find.text('Use'), matching: find.byType(InkWell)).first);
          expect(use.width >= 48 && use.height >= 48, isTrue, reason: 'Use is $use');
          final words = tester.getSize(find.ancestor(of: chip, matching: find.byType(InkWell)).first);
          expect(words.height, greaterThanOrEqualTo(48), reason: 'the words open Why?');
          // Beside the rest row (no set row spent), its plan whole, at 100%
          // and, from 400 dp, at 1.3×; at larger text on a narrower phone it
          // may take a line of its own rather than clip (P5b's rule).
          final rest = find
              .descendant(
                  of: find.byType(SessionExerciseCard).first, matching: find.byIcon(Icons.hourglass_bottom_rounded))
              .first;
          final beside = (tester.getCenter(chip).dy - tester.getCenter(rest).dy).abs() < 4;
          if (scale == 1.0 || (scale <= 1.3 && size.width >= 400)) {
            expect(beside, isTrue, reason: 'on the rest row\'s line');
            expect(text.data, contains('95 kg × 7'), reason: 'the plan itself, the rest row giving up its note');
          }
          // A RenderFlex overflow anywhere would have failed the test by now.
        });
      }
    }

    // A return from a break (F236): "Ease in 85 kg × 6", as one line as
    // "Try …", its cause kept in every form.
    for (final scale in const [1.0, 2.0]) {
      testWidgets('a break, 360 dp at text scale $scale', (tester) async {
        final app = await pumpApp(tester, size: const Size(360, 640), prefs: {'training.level': 'intermediate'});
        final items = [bench, twoExercises.last.copyWith(orderInRoutine: 1)];
        await app.routines.save(testRoutine, items);
        await benchHistory(app, daysAgo: 28);
        final settings = app.training.progressionSettings(app.settings.unit);
        final c = await ActiveSessionController.start(
          repo: app.sessions,
          routine: testRoutine,
          items: items,
          library: app.library.byId,
          plans: await SessionPlanner.load(app.sessions, items: items, library: app.library.byId, settings: settings),
          progression: settings,
        );
        Navigator.of(tester.element(find.byType(MainShell)))
            .push(MaterialPageRoute<void>(
              builder: (context) => MediaQuery(
                data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)),
                child: ActiveSessionScreen(controller: c),
              ),
            ))
            .ignore();
        await tester.pumpAndSettle();

        final chip = find.byWidgetPredicate((w) => w is Text && (w.data?.startsWith('Eas') ?? false));
        expect(chip, findsOneWidget);
        final text = tester.widget<Text>(chip);
        expect(text.data, isNot(contains('\n')));
        expect(tester.renderObject<RenderParagraph>(chip).didExceedMaxLines, isFalse,
            reason: '"${text.data}" is whole');
        expect(text.data, anyOf('Ease in 85 kg × 6 (4 weeks off)', 'Ease in 85 kg × 6', 'Easing in'));
        final use = tester.getSize(find.ancestor(of: find.text('Use'), matching: find.byType(InkWell)).first);
        expect(use.width >= 48 && use.height >= 48, isTrue, reason: 'Use is $use');
        final rest = find
            .descendant(
                of: find.byType(SessionExerciseCard).first, matching: find.byIcon(Icons.hourglass_bottom_rounded))
            .first;
        final beside = (tester.getCenter(chip).dy - tester.getCenter(rest).dy).abs() < 4;
        if (scale == 1.0) expect(beside, isTrue, reason: "on the rest row's line: no set row spent");
      });
    }
  });
}
