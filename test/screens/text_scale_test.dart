import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/app.dart';
import 'package:workout_tracker/db/demo_seeder.dart';
import 'package:workout_tracker/screens/exercise_library_screen.dart';
import 'package:workout_tracker/screens/main_shell.dart';
import 'package:workout_tracker/screens/routine_builder_screen.dart';
import 'package:workout_tracker/widgets/common.dart';
import 'package:workout_tracker/widgets/session_tile.dart';

import '../support/fonts.dart';
import '../support/harness.dart';

/// Large text (roadmap P3 item 12): the app follows the system up to 200%,
/// and the main screens hold up there on a 360 × 640 phone.
void main() {
  setUpAll(loadAppFonts);

  const small = Size(360, 640);

  testWidgets('the system text size is followed up to 200%, no further', (tester) async {
    tester.platformDispatcher.textScaleFactorTestValue = 3;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await pumpApp(tester, size: small);
    final scaler = MediaQuery.textScalerOf(tester.element(find.byType(MainShell)));
    expect(scaler.scale(10), 10 * WorkoutTrackerApp.maxTextScale);
    expect(WorkoutTrackerApp.maxTextScale, 2.0);
  });

  testWidgets('every tab, with a history, lays out at 200% on a 360 × 640 phone', (tester) async {
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final app = await pumpApp(tester,
        size: small, seed: (db) => DemoSeeder(db).seedIfEmpty(now: FakeClock.defaultStart));
    expect(app.history.sessions, isNotEmpty, reason: 'a real history to lay out');
    // The tabs share an IndexedStack, which lays out all four; each is
    // brought up and scrolled to its end so every row is built.
    for (final tab in ['Home', 'Routines', 'History', 'Trends']) {
      await tester.tap(find.text(tab).last);
      await tester.pumpAndSettle();
      if (tab == 'History') expect(find.byType(SessionTile), findsWidgets);
      final lists = find.descendant(of: find.byType(MainShell), matching: find.byType(Scrollable));
      for (final list in lists.evaluate().toList()) {
        final state = tester.state<ScrollableState>(find.byWidget(list.widget));
        if (!state.mounted || state.position.axis != Axis.vertical) continue;
        state.position.jumpTo(state.position.maxScrollExtent);
        await tester.pumpAndSettle();
      }
    }
    // Settings, from Home's avatar at the top.
    await tester.tap(find.text('Home').last);
    await tester.pumpAndSettle();
    await tester.dragUntilVisible(find.byType(UserAvatar), find.byType(Scrollable).first, const Offset(0, 300));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(UserAvatar));
    await tester.pumpAndSettle();
    final settings = tester.state<ScrollableState>(find.byType(Scrollable).last);
    settings.position.jumpTo(settings.position.maxScrollExtent);
    await tester.pumpAndSettle();
    // A RenderFlex overflow anywhere would have failed the test by now.
  });

  testWidgets('the routine builder and the exercise picker lay out at 200% on a 360 × 640 phone',
      (tester) async {
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final app = await pumpApp(tester,
        size: small, seed: (db) => DemoSeeder(db).seedIfEmpty(now: FakeClock.defaultStart));
    final shell = tester.element(find.byType(MainShell));
    Future<void> toEnd() async {
      for (final list in tester.stateList<ScrollableState>(find.byType(Scrollable)).toList()) {
        if (!list.mounted || list.position.axis != Axis.vertical) continue;
        list.position.jumpTo(list.position.maxScrollExtent);
        await tester.pumpAndSettle();
      }
    }

    // Each card's muscle and equipment line wraps instead of overflowing.
    final legs = app.routines.routines.firstWhere((r) => r.name == 'Leg Day');
    unawaited(openRoutineBuilder(shell, routine: legs));
    await tester.pumpAndSettle();
    expect(find.byType(RoutineBuilderScreen), findsOneWidget);
    await toEnd();
    Navigator.of(tester.element(find.byType(RoutineBuilderScreen))).pop();
    await tester.pumpAndSettle();

    unawaited(Navigator.of(shell)
        .push(MaterialPageRoute<void>(builder: (_) => const ExerciseLibraryScreen(pickMode: true))));
    await tester.pumpAndSettle();
    expect(find.byType(ExerciseLibraryScreen), findsOneWidget);
    await toEnd();
    // A RenderFlex overflow anywhere would have failed the test by now.
  });

  testWidgets('Welcome lays out at 200% on a 360 × 640 phone', (tester) async {
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await pumpApp(tester, size: small, onboarded: false);
    expect(find.byType(MainShell), findsNothing);
    final welcome = tester.state<ScrollableState>(find.byType(Scrollable).first);
    welcome.position.jumpTo(welcome.position.maxScrollExtent);
    await tester.pumpAndSettle();
  });
}
