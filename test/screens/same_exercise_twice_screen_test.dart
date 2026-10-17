// The same exercise twice on screen (P7, hevy-reference §2.11): the
// workout's and the builder's pickers mark what the workout or routine has
// already as "Added" and still let it be picked; it comes in as a card of
// its own, whose sets are its own (occurrence 1), and History's workout
// shows the two cards apart. "Replace exercise" stays strict: one already
// in the workout is not offered.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/models/routine.dart';
import 'package:workout_tracker/models/routine_exercise.dart';
import 'package:workout_tracker/models/set_entry.dart';
import 'package:workout_tracker/models/workout_session.dart';
import 'package:workout_tracker/screens/active_session_screen.dart';
import 'package:workout_tracker/screens/main_shell.dart';
import 'package:workout_tracker/screens/routine_builder_screen.dart';
import 'package:workout_tracker/state/active_session_controller.dart';
import 'package:workout_tracker/widgets/session/exercise_card.dart';
import 'package:workout_tracker/widgets/session_tile.dart';

import '../support/fonts.dart';
import '../support/harness.dart';

void main() {
  setUpAll(loadAppFonts);

  /// The picker's row for [name].
  Finder row(String name) => find.ancestor(of: find.text(name).last, matching: find.byType(Card)).first;

  Future<void> search(WidgetTester tester, String name) async {
    await tester.enterText(find.byType(TextField).first, name);
    await tester.pumpAndSettle();
  }

  testWidgets('the workout\'s picker marks Back Squat "Added" and adds it again as a second card',
      (tester) async {
    final s = await pumpSession(tester);
    // The header's "+", the workout's one Add (UX round 2).
    await tester.tap(find.byKey(ActiveSessionScreen.addHeaderKey));
    await tester.pumpAndSettle();
    await search(tester, 'Back Squat');
    expect(find.descendant(of: row('Back Squat'), matching: find.text('Added')), findsOneWidget);
    expect(find.descendant(of: row('Back Squat'), matching: find.byType(Checkbox)), findsOneWidget,
        reason: 'still pickable');
    await tester.tap(find.text('Back Squat').last);
    await tester.pump();
    await tester.tap(find.text('Add 1 exercise'));
    await tester.pumpAndSettle();

    final c = s.controller;
    expect([for (final e in c.exercises) (e.exercise.id, e.occurrence, e.target != null)],
        [('seed-back-squat', 0, true), ('seed-back-squat', 1, false)]);
    expect(find.byType(SessionExerciseCard, skipOffstage: false), findsNWidgets(2));

    // Logged on the second card: its own set 1.
    final second = c.exercises.last;
    c.updateDraft(second, reps: 8, weight: 80);
    expect(await c.logNext(second)!.saved, isNull);
    await tester.pumpAndSettle();
    final stored = await s.app.sessions.getAllSets();
    expect([for (final x in stored) (x.occurrence, x.setNumber, x.actualReps)], [(1, 1, 8)]);
  });

  testWidgets('History\'s workout shows two cards of one exercise apart, each numbered from 1', (tester) async {
    final app = await pumpApp(tester);
    // Bench done once before, so this workout can break its records (a
    // first workout is the baseline, F266).
    final week = DateTime.now().subtract(const Duration(days: 7));
    await app.sessions.insertSession(WorkoutSession(
        id: 'week', date: week, durationSeconds: 1800, finishedAt: week.add(const Duration(minutes: 30))));
    await app.sessions.insertSet(SetEntry(
        id: 'week-1', sessionId: 'week', exerciseId: 'seed-bench-press', actualReps: 5, actualWeight: 60,
        setNumber: 1, loggedAt: week));
    // A workout logged through the controller, as the screen logs it.
    final c = await ActiveSessionController.start(repo: app.sessions, library: app.library.byId);
    final first = c.addExercise(app.library.find('seed-bench-press')!);
    final second = c.addExercise(app.library.find('seed-bench-press')!);
    for (final (e, reps) in [(first, 5), (first, 5), (second, 12)]) {
      c.updateDraft(e, reps: reps, weight: 60);
      expect(await c.logNext(e)!.saved, isNull);
    }
    expect(await c.finish(), isTrue);
    await app.history.load();
    showSessionDetail(tester.element(find.byType(MainShell)), app.history.sessionById(c.session.id)!).ignore();
    await tester.pumpAndSettle();
    // In the sheet, not History's tile under it, which names it once.
    final headings = find.text('Barbell Bench Press').evaluate();
    expect(headings.where((e) => e.findAncestorWidgetOfExactType<SessionTile>() == null), hasLength(2),
        reason: 'one heading per card');
    // The second card's set (12 reps) broke a record: the medal in its
    // number's place (F53).
    expect(find.text('Set 1'), findsOneWidget);
    expect(find.bySemanticsLabel(RegExp(r'^Set 1, personal record')), findsOneWidget);
    expect(find.text('Set 2'), findsOneWidget);
    expect(find.text('60 kg × 12'), findsOneWidget);
  });

  testWidgets('the builder\'s picker marks an exercise "Added" and the routine saves it twice', (tester) async {
    final app = await pumpApp(tester);
    final routine = Routine(id: 'r-push', name: 'Push', createdAt: DateTime(2026));
    await app.routines.save(routine, const [
      RoutineExercise(
          id: 'i-1', routineId: 'r-push', exerciseId: 'seed-bench-press', targetSets: 3, targetReps: 5,
          targetWeight: 100, orderInRoutine: 0),
    ]);
    unawaited(openRoutineBuilder(tester.element(find.byType(MainShell)), routine: routine));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Add exercises'));
    await tester.pumpAndSettle();
    await search(tester, 'Barbell Bench Press');
    expect(find.descendant(of: row('Barbell Bench Press'), matching: find.text('Added')), findsOneWidget);
    await tester.tap(find.text('Barbell Bench Press').last);
    await tester.pump();
    await tester.tap(find.text('Add 1 exercise'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save changes'));
    await tester.pumpAndSettle();
    expect(find.byType(RoutineBuilderScreen), findsNothing);
    final items = app.routines.itemsFor(routine.id);
    expect([for (final i in items) i.exerciseId], ['seed-bench-press', 'seed-bench-press']);
    expect(RoutineExercise.occurrences(items).values.toList()..sort(), [0, 1]);
  });

  testWidgets('"Replace exercise" stays strict: the picker\'s "Added" there can\'t be picked', (tester) async {
    await pumpSession(tester, items: [
      ...testRoutineItems,
      const RoutineExercise(
          id: 'item-leg-press', routineId: 'routine-legs', exerciseId: 'seed-leg-press', targetSets: 3,
          targetReps: 10, targetWeight: 160, orderInRoutine: 1),
    ]);
    await tester.tap(find.byTooltip('Options for Leg Press'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Replace exercise'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Search all exercises'));
    await tester.pumpAndSettle();
    await search(tester, 'Back Squat');
    expect(find.descendant(of: row('Back Squat'), matching: find.text('Added')), findsOneWidget);
    expect(find.descendant(of: row('Back Squat'), matching: find.byType(Checkbox)), findsNothing);
  });
}
