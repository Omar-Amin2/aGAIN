import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/models/exercise.dart';
import 'package:workout_tracker/models/routine_exercise.dart';
import 'package:workout_tracker/screens/active_session_screen.dart';
import 'package:workout_tracker/screens/main_shell.dart';
import 'package:workout_tracker/state/active_session_controller.dart';
import 'package:workout_tracker/widgets/rest_timer_bar.dart';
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
  /// or not (each row's SET cell).
  int rowsInView(WidgetTester tester) {
    final dockTop = tester.getTopLeft(find.byType(DockSurface)).dy;
    var n = 0;
    for (final cell in find.bySemanticsLabel(RegExp(r'^Set \d+, normal\. Change set type$')).evaluate()) {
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

  testWidgets('360×640 with real insets: 5 rows in view idle and 4 while resting (§7.6)', (tester) async {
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
    expect(rowsInView(tester), greaterThanOrEqualTo(4), reason: 'resting, the panel over the dock');
    expect(tester.getRect(find.byType(LogSetButton)), log, reason: 'Log stays put');
    final dock = tester.getRect(find.byType(DockSurface));
    expect(dock.height, lessThanOrEqualTo(200 + 64), reason: 'dock and rest panel');
  });

  testWidgets(
      '360×640 with real insets, resting: the current row and 4 set rows stay in view, '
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
        expect(rowsInView(tester), greaterThanOrEqualTo(4), reason: state);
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
        // The dock (effort row, steppers, Log) and the panel: 40% of the
        // phone at most.
        expect(tester.getSize(find.byType(DockSurface)).height, lessThanOrEqualTo(small.height * 0.4),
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
      expect(rowsInView(tester), greaterThanOrEqualTo(5), reason: 'timers off: the idle budget');
      expect(tester.getRect(find.byType(LogSetButton)), log, reason: 'Log stays put, timers off');

      // "Compact rest bar": Hevy's one line, shorter than the panel.
      await s.app.settings.setRestTimersEnabled(true);
      await s.app.settings.setCompactRestBar(true);
      await tester.tap(find.text('Log set 3'));
      await tester.pump();
      expect(find.byKey(RestTimerBar.compactKey), findsOneWidget);
      expect(tester.getSize(panel).height, lessThan(RestTimerBar.minHeight));
      expect(rowsInView(tester), greaterThanOrEqualTo(4), reason: 'compact');
      expectOnScreen(tester, find.bySemanticsLabel('Mark set 4 done').first, 'the current row, compact');
      expect(tester.getRect(find.byType(LogSetButton)), log, reason: 'Log stays put, compact');
      s.rest.skip();
    });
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
    await tester.tap(find.bySemanticsLabel('RPE for failure set, left side: 8'));
    await tester.pump();
    expect(find.byKey(RestTimerBar.runningKey), findsOneWidget);
    expect(tester.getRect(find.byType(LogSetButton)).bottom, lessThanOrEqualTo(small.height));

    // The rest of the list, and the guide.
    list.position.jumpTo(list.position.maxScrollExtent);
    await tester.pumpAndSettle();
    expect(find.text('Discard workout'), findsOneWidget, reason: 'the end of the list, stacked');
    expect(find.text('Workout settings'), findsOneWidget);
    await tester.tap(find.byTooltip('What is RPE?'));
    await tester.pumpAndSettle();
    expect(find.text('Got it'), findsOneWidget);
    // A RenderFlex overflow anywhere would have failed the test by now.
  });
}
