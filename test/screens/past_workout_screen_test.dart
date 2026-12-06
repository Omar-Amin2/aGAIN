// Shared past-date workout infrastructure. History no longer starts this
// flow; these tests exercise the underlying editor directly.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/screens/active_session_screen.dart';
import 'package:workout_tracker/screens/main_shell.dart';
import 'package:workout_tracker/screens/workout_launcher.dart';

import '../support/fonts.dart';
import '../support/harness.dart';
import '../support/workouts.dart';

void main() {
  setUpAll(loadAppFonts);

  DateTime today() => DateUtils.dateOnly(DateTime.now());

  testWidgets('the finish question fits at 200% on a 360 dp phone, and its X keeps the past workout open',
      (tester) async {
    final semantics = tester.ensureSemantics();
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final app = await pumpApp(tester, size: const Size(360, 640));
    final day = today().subtract(const Duration(days: 2));
    unawaited(startWorkout(tester.element(find.byType(MainShell)), loggedFor: day));
    await tester.pumpAndSettle();
    final c = tester.widget<ActiveSessionScreen>(find.byType(ActiveSessionScreen)).controller;
    final squat = c.addExercise(app.library.find('seed-back-squat')!);
    expect(await c.logNext(squat)!.saved, isNull);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Finish').first);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    for (final g in [androidTapTargetGuideline, labeledTapTargetGuideline, textContrastGuideline]) {
      await expectLater(tester, meetsGuideline(g));
    }
    await tester.tap(find.byTooltip('Close'));
    await tester.pumpAndSettle();
    expect(find.byType(ActiveSessionScreen), findsOneWidget);
    expect((await app.sessions.getSession(c.session.id))!.isFinished, isFalse);
    semantics.dispose();
  });

  testWidgets("its finish asks when it started too: yesterday's 6 pm workout logged this morning (F59)",
      (tester) async {
    final app = await pumpApp(tester);
    final day = today().subtract(const Duration(days: 1));
    unawaited(startWorkout(tester.element(find.byType(MainShell)), loggedFor: day));
    await tester.pumpAndSettle();
    final c = tester.widget<ActiveSessionScreen>(find.byType(ActiveSessionScreen)).controller;
    final squat = c.addExercise(app.library.find('seed-back-squat')!);
    expect(await c.logNext(squat)!.saved, isNull);
    await tester.pumpAndSettle();
    // The Duration sheet leaves it to the finish: its rules are today's.
    await tester.tap(find.bySemanticsLabel(RegExp(r'\. Duration')));
    await tester.pumpAndSettle();
    expect(find.text('Duration'), findsOneWidget);
    expect(find.text('Started at'), findsNothing);
    await tester.tap(find.byTooltip('Close'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Finish').first);
    await tester.pumpAndSettle();

    // Offered at the time logging began, to change.
    final began = MaterialLocalizations.of(tester.element(find.text('Started at')))
        .formatTimeOfDay(TimeOfDay.fromDateTime(c.startedAt));
    expect(find.bySemanticsLabel('Started at $began. Change'), findsOneWidget);
    await tester.tap(find.text('Started at'));
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.keyboard_outlined));
    await tester.pumpAndSettle();
    final fields = find.descendant(of: find.byType(TimePickerDialog), matching: find.byType(TextField));
    await tester.enterText(fields.at(0), '6');
    await tester.enterText(fields.at(1), '00');
    await tester.tap(find.text('PM'));
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextField, 'Length'), '60');
    await tester.tap(find.text('Finish').last);
    await tester.pumpAndSettle();

    final saved = app.history.sessions.firstWhere((s) => s.id == c.session.id);
    expect(saved.date, DateTime(day.year, day.month, day.day, 18));
    expect(saved.durationSeconds, 3600);
  });

  // As its summary, History and Trends measure it (F266): one dated before
  // the squat's first workout is that exercise's baseline.
  for (final (daysAgo, record) in [(2, true), (10, false)]) {
    testWidgets(
        'logged for $daysAgo days ago, its sets are measured against the workouts before it only: '
        '${record ? 'a record' : 'no record'} over 5 days ago\'s 100 × 5', (tester) async {
      final app = await pumpApp(tester);
      await logFinished(app, null, ago: const Duration(days: 5)); // 100 × 5
      unawaited(startWorkout(tester.element(find.byType(MainShell)),
          loggedFor: today().subtract(Duration(days: daysAgo)),
          ),
        );
      await tester.pumpAndSettle();
      final c = tester.widget<ActiveSessionScreen>(find.byType(ActiveSessionScreen)).controller;
      final squat = c.addExercise(app.library.find('seed-back-squat')!);
      await tester.pumpAndSettle();
      c.updateDraft(squat, reps: 5, weight: 105);
      final outcome = c.logNext(squat)!;
      expect(await outcome.saved, isNull);
      await tester.pumpAndSettle();
      expect((outcome.records.isNotEmpty, squat.prEntryIds.isNotEmpty), (record, record));
    });
  }

  testWidgets('a paper log typed in without a ✓: Mark done saves the sets, then it asks how long it took (F196)',
      (tester) async {
    final app = await pumpApp(tester);
    final day = today().subtract(const Duration(days: 2));
    unawaited(startWorkout(tester.element(find.byType(MainShell)), loggedFor: day));
    await tester.pumpAndSettle();
    final c = tester.widget<ActiveSessionScreen>(find.byType(ActiveSessionScreen)).controller;
    final squat = c.addExercise(app.library.find('seed-back-squat')!);
    c.updateDraft(squat, weight: 60, row: (setNumber: 1, side: null));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Finish').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Mark done'));
    await tester.pumpAndSettle();
    expect(find.text('How long did it take?'), findsOneWidget);
    expect((await app.sessions.getAllSets()).single.actualWeight, 60);
  });

}
