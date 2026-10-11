// A workout's own notes on screen (hevy-reference H12, H13): "Add workout
// note" at the bottom of the workout's list, the note kept through a
// minimise and a resume, shown and edited on the summary, and edited in
// History's workout, where a cleared note comes back with Undo.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/screens/active_session_screen.dart';
import 'package:workout_tracker/screens/main_shell.dart';
import 'package:workout_tracker/screens/workout_launcher.dart';
import 'package:workout_tracker/screens/workout_summary_screen.dart';
import 'package:workout_tracker/widgets/session/set_dock.dart';
import 'package:workout_tracker/widgets/session_tile.dart';
import 'package:workout_tracker/widgets/workout_notes.dart';

import '../support/fonts.dart';
import '../support/harness.dart';
import '../support/workouts.dart';

void main() {
  setUpAll(loadAppFonts);

  Finder sheetField() => find.descendant(of: find.byType(BottomSheet), matching: find.byType(TextField));

  Future<void> scrollToNotes(WidgetTester tester) async {
    await tester.scrollUntilVisible(find.byKey(ActiveSessionScreen.notesKey), 300,
        scrollable: find.byType(Scrollable).first);
    await tester.pumpAndSettle();
  }

  Future<void> finishWorkout(WidgetTester tester) async {
    await tester.tap(find.text('Finish').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Finish').last);
    await tester.pumpAndSettle();
  }

  testWidgets('"Add workout note" at the bottom of the list: kept through a minimise and a resume, '
      'then on the summary, where it can be changed', (tester) async {
    final semantics = tester.ensureSemantics();
    final s = await pumpSession(tester);
    await tester.tap(find.byType(LogSetButton));
    await tester.pump();

    await scrollToNotes(tester);
    expect(find.text(kAddWorkoutNote), findsOneWidget);
    await tester.tap(find.text(kAddWorkoutNote));
    await tester.pumpAndSettle();
    expect(find.text('Workout note'), findsOneWidget);
    expect(find.textContaining('Only for this workout'), findsOneWidget);
    await tester.enterText(sheetField(), 'Gym was packed, short rests');
    await tester.tap(find.text('Done'));
    await tester.pumpAndSettle();

    expect(s.controller.notes, 'Gym was packed, short rests');
    expect(find.text('Gym was packed, short rests'), findsOneWidget, reason: 'the note shows where it was added');
    expect(find.bySemanticsLabel('Edit workout note'), findsOneWidget);
    expect((await s.app.sessions.getSession(s.controller.session.id))!.notes, 'Gym was packed, short rests');

    // Minimised, then reopened from Home: the note is there.
    await tester.tap(find.byTooltip('Minimise workout'));
    await tester.pumpAndSettle();
    expect(find.byType(ActiveSessionScreen), findsNothing);
    unawaited(resumeWorkout(tester.element(find.byType(MainShell)), s.app.history.inProgress.single));
    await tester.pumpAndSettle();
    final c = tester.widget<ActiveSessionScreen>(find.byType(ActiveSessionScreen)).controller;
    expect(c.notes, 'Gym was packed, short rests');

    await finishWorkout(tester);
    expect(find.byType(WorkoutSummaryScreen), findsOneWidget);
    expect(find.text('Gym was packed, short rests'), findsOneWidget, reason: 'the summary shows it (H13)');

    // Changed on the summary and closed with the sheet's X: what was typed
    // is saved.
    await tester.tap(find.bySemanticsLabel('Edit workout note'));
    await tester.pumpAndSettle();
    await tester.enterText(sheetField(), 'Gym was packed, short rests. Felt fine.');
    await tester.tap(find.byTooltip('Close'));
    await tester.pumpAndSettle();
    expect(find.text('Gym was packed, short rests. Felt fine.'), findsOneWidget);
    expect(s.app.history.find(c.session.id)!.notes, 'Gym was packed, short rests. Felt fine.');
    semantics.dispose();
  });

  testWidgets('History\'s workout: Add, Edit, and a cleared note back with Undo', (tester) async {
    final app = await pumpApp(tester);
    final past = await logFinished(app, null, ago: const Duration(days: 1));
    showSessionDetail(tester.element(find.byType(MainShell)), past).ignore();
    await tester.pumpAndSettle();

    expect(find.text(kAddWorkoutNote), findsOneWidget, reason: 'a finished workout takes a note');
    await tester.tap(find.text(kAddWorkoutNote));
    await tester.pumpAndSettle();
    await tester.enterText(sheetField(), 'Deload week');
    await tester.tap(find.text('Done'));
    await tester.pumpAndSettle();
    expect(app.history.find(past.id)!.notes, 'Deload week');
    expect(find.text('Deload week'), findsOneWidget);

    await tester.tap(find.text('Edit'));
    await tester.pumpAndSettle();
    await tester.enterText(sheetField(), '');
    await tester.tap(find.text('Done'));
    await tester.pumpAndSettle();
    expect(app.history.find(past.id)!.notes, isNull);
    expect(find.text('Workout note cleared'), findsOneWidget, reason: 'the Undo shows in the workout\'s sheet');
    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();
    expect(app.history.find(past.id)!.notes, 'Deload week');
    expect(find.text('Deload week'), findsOneWidget);
  });

  testWidgets('a note that can\'t be saved stays in the sheet with the reason', (tester) async {
    late FlakySessionRepository repo;
    await pumpSession(tester, sessionRepository: (db) => repo = FlakySessionRepository(db));
    await tester.tap(find.byType(LogSetButton));
    await tester.pump();
    await scrollToNotes(tester);
    await tester.tap(find.text(kAddWorkoutNote));
    await tester.pumpAndSettle();
    repo.failNotes = true;
    await tester.enterText(sheetField(), 'Lost?');
    await tester.tap(find.text('Done'));
    await tester.pumpAndSettle();
    expect(find.text('Couldn\'t save the note. Please try again.'), findsOneWidget);
    expect(find.text('Workout note'), findsOneWidget, reason: 'the sheet stays, text and all');
    repo.failNotes = false;
    await tester.tap(find.text('Done'));
    await tester.pumpAndSettle();
    expect(find.text('Workout note'), findsNothing);
    expect(find.text('Lost?'), findsOneWidget);
  });

  testWidgets('the note row and its sheet at 200% text on a 360 dp phone', (tester) async {
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final semantics = tester.ensureSemantics();
    await pumpSession(tester, size: const Size(360, 640));
    await scrollToNotes(tester);
    expect(tester.takeException(), isNull);
    await tester.tap(find.text(kAddWorkoutNote));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    for (final g in [androidTapTargetGuideline, labeledTapTargetGuideline, textContrastGuideline]) {
      await expectLater(tester, meetsGuideline(g));
    }
    semantics.dispose();
  });
}
