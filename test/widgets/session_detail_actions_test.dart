import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/models/exercise.dart';
import 'package:workout_tracker/models/set_entry.dart';
import 'package:workout_tracker/models/set_type.dart';
import 'package:workout_tracker/models/workout_session.dart';
import 'package:workout_tracker/screens/active_session_screen.dart';
import 'package:workout_tracker/screens/main_shell.dart';
import 'package:workout_tracker/widgets/session/exercise_card.dart';
import 'package:workout_tracker/widgets/session_tile.dart';

import '../support/fonts.dart';
import '../support/harness.dart';

/// History's session detail (roadmap P3 item 13): Repeat workout and Save
/// as routine.
void main() {
  setUpAll(loadAppFonts);

  final date = DateTime(2026, 9, 28, 18);

  /// Legs as done on 28 Sep: 2 warm-ups and 2 sets of squat, then 2 curls.
  Future<WorkoutSession> pastWorkout(AppHarness app, {String? routineId}) async {
    final session = WorkoutSession(
      id: 'past',
      date: date,
      durationSeconds: 3000,
      routineId: routineId,
      name: routineId == null ? null : 'Legs',
      finishedAt: date.add(const Duration(minutes: 50)),
    );
    await app.sessions.insertSession(session);
    final sets = [
      ('seed-back-squat', 1, 40.0, 10, SetType.warmup),
      ('seed-back-squat', 2, 80.0, 3, SetType.warmup),
      ('seed-back-squat', 3, 110.0, 5, SetType.normal),
      ('seed-back-squat', 4, 110.0, 5, SetType.normal),
      ('seed-bicep-curl', 1, 15.0, 12, SetType.normal),
      ('seed-bicep-curl', 2, 15.0, 10, SetType.normal),
    ];
    for (final (i, (exercise, n, kg, reps, type)) in sets.indexed) {
      await app.sessions.insertSet(SetEntry(
        id: 'past-$i',
        sessionId: 'past',
        exerciseId: exercise,
        actualReps: reps,
        actualWeight: kg,
        setNumber: n,
        setType: type,
        loggedAt: date.add(Duration(minutes: i * 3)),
      ));
    }
    await app.history.load();
    return session;
  }

  Future<void> openDetail(WidgetTester tester, WorkoutSession session) async {
    showSessionDetail(tester.element(find.byType(MainShell)), session).ignore();
    await tester.pumpAndSettle();
  }

  testWidgets("Repeat workout starts it again: its exercises, its rows, its sets as last time", (tester) async {
    final app = await pumpApp(tester);
    await app.routines.save(testRoutine, testRoutineItems);
    final past = await pastWorkout(app, routineId: testRoutine.id);
    await openDetail(tester, past);

    await tester.ensureVisible(find.text('Repeat workout'));
    await tester.tap(find.text('Repeat workout'));
    await tester.pumpAndSettle();

    final screen = find.byType(ActiveSessionScreen);
    expect(screen, findsOneWidget);
    final c = tester.widget<ActiveSessionScreen>(screen).controller;
    expect(c.title, 'Legs');
    expect(c.isFreeform, isTrue, reason: "a repeat isn't scored against the routine");
    expect(c.session.name, 'Legs');
    expect(c.exercises.map((e) => e.exercise.id), ['seed-back-squat', 'seed-bicep-curl']);
    final squat = c.exercises.first;
    expect(squat.plan, [SetType.warmup, SetType.warmup, SetType.normal, SetType.normal]);
    expect(squat.previous!.sessionId, 'past', reason: "PREVIOUS shows the workout repeated");
    final first = c.draftOf(squat);
    expect((first.reps, first.weightKg), (10, 40.0), reason: 'its first warm-up, as done then');
    expect(find.text('Log warm-up'), findsOneWidget);
    expect(find.text('Repeat workout'), findsNothing, reason: 'the sheet closed first');
  });

  testWidgets('Save as routine from History plans a routine and links a freeform workout', (tester) async {
    final app = await pumpApp(tester);
    final past = await pastWorkout(app);
    await openDetail(tester, past);

    await tester.ensureVisible(find.text('Save as routine'));
    await tester.tap(find.text('Save as routine'));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(TextField, 'Workout Sep 28'), findsOneWidget);
    await tester.tap(find.text('Save routine'));
    await tester.pumpAndSettle();

    final routine = app.routines.routines.single;
    expect(routine.name, 'Workout Sep 28');
    expect(
      app.routines.itemsFor(routine.id).map((i) => (i.exerciseId, i.targetSets, i.warmupSets, i.targetReps, i.targetWeight)),
      [('seed-back-squat', 2, 2, 5, 110.0), ('seed-bicep-curl', 2, 0, 12, 15.0)],
    );
    expect(app.history.sessions.single.routineId, routine.id);
    expect(find.text('Saved as routine “Workout Sep 28”'), findsOneWidget);
    expect(find.byType(TextField), findsNothing, reason: 'the sheet closed');
    // Said in the workout's sheet, in view (a snackbar would be under it),
    // and not offered again from it.
    expect(
        find.descendant(of: find.byType(BottomSheet), matching: find.text('Saved as routine “Workout Sep 28”'))
            .hitTestable(),
        findsOneWidget);
    expect(find.text('Save as routine'), findsNothing);
    expect(find.text('Repeat workout'), findsOneWidget);
  });

  testWidgets('Repeat and Save as routine come first, above the sets; Delete workout last', (tester) async {
    final app = await pumpApp(tester);
    await openDetail(tester, await pastWorkout(app));
    final sets = find.textContaining(RegExp(r'^Set \d'));
    expect(tester.getTopLeft(find.text('Repeat workout')).dy, lessThan(tester.getTopLeft(sets.first).dy));
    expect(find.text('Repeat workout').hitTestable(), findsOneWidget, reason: 'in view as the sheet opens');
    expect(tester.getTopLeft(find.text('Delete workout')).dy, greaterThan(tester.getTopLeft(sets.last).dy));
  });

  testWidgets('an exercise on two cards (an import\'s, or the same exercise twice) repeats as two cards',
      (tester) async {
    // Hevy and Strong number each card from 1 (`SetEntry.occurrence`).
    final app = await pumpApp(tester);
    final session = WorkoutSession(
        id: 'hevy', date: date, durationSeconds: 3000, name: 'Push',
        finishedAt: date.add(const Duration(minutes: 50)));
    await app.sessions.insertSession(session);
    for (final card in [0, 1]) {
      for (var n = 1; n <= 3; n++) {
        await app.sessions.insertSet(SetEntry(
          id: 'hevy-$card-$n', sessionId: 'hevy', exerciseId: 'seed-bench-press',
          actualReps: card == 0 ? 5 : 10, actualWeight: card == 0 ? 100 : 60, setNumber: n,
          occurrence: card, loggedAt: date.add(Duration(minutes: card * 20 + n))));
      }
    }
    await app.history.load();
    await openDetail(tester, app.history.sessions.single);
    await tester.ensureVisible(find.text('Repeat workout'));
    await tester.tap(find.text('Repeat workout'));
    await tester.pumpAndSettle();

    final c = tester.widget<ActiveSessionScreen>(find.byType(ActiveSessionScreen)).controller;
    expect([for (final e in c.exercises) (e.exercise.id, e.occurrence, e.plan.length)],
        [('seed-bench-press', 0, 3), ('seed-bench-press', 1, 3)], reason: 'each card its own, P7');
    for (final (i, (kg, reps)) in [(100.0, 5), (60.0, 10)].indexed) {
      expect([for (final s in c.exercises[i].previous!.sets) (s.setNumber, s.actualWeight, s.actualReps)],
          [for (var n = 1; n <= 3; n++) (n, kg, reps)]);
    }
    expect(find.byType(SessionExerciseCard), findsNWidgets(2), reason: 'two cards on screen');
  });

  testWidgets('only finished workouts offer them', (tester) async {
    final app = await pumpApp(tester);
    final open = WorkoutSession(id: 'open', date: date, durationSeconds: 0);
    await app.sessions.insertSession(open);
    await app.sessions.insertSet(const SetEntry(
        id: 'o', sessionId: 'open', exerciseId: 'seed-back-squat', actualReps: 5, actualWeight: 100,
        setNumber: 1));
    await app.history.load();
    await openDetail(tester, app.history.inProgress.single);
    expect(find.text('Repeat workout'), findsNothing);
    expect(find.text('Save as routine'), findsNothing);
  });

  // The workout's table numbers normal sets among themselves (W W 1 2) and
  // shows a single-side set's number once, weaker side first.
  testWidgets('sets read as the workout\'s table: W, then Set 1; a pair\'s number once, weaker side first',
      (tester) async {
    final app = await pumpApp(tester);
    await app.library.setDetails('seed-back-squat', isUnilateral: true, weakerSide: Side.right);
    // A week before, each side's best: 60 × 8 left, 60 × 9 right.
    final week = date.subtract(const Duration(days: 7));
    await app.sessions.insertSession(WorkoutSession(
        id: 'week', date: week, durationSeconds: 1800, finishedAt: week.add(const Duration(minutes: 30))));
    for (final (i, (side, reps)) in [(Side.left, 8), (Side.right, 9)].indexed) {
      await app.sessions.insertSet(SetEntry(
          id: 'week-$i', sessionId: 'week', exerciseId: 'seed-back-squat', actualReps: reps, actualWeight: 60,
          setNumber: 1, side: side, loggedAt: week.add(Duration(minutes: i))));
    }
    await app.sessions.insertSession(WorkoutSession(
        id: 'uni', date: date, durationSeconds: 1800, finishedAt: date.add(const Duration(minutes: 30))));
    // The left side logged first in each pair, though the right is weaker.
    for (final (i, (n, side, type)) in [
      (1, Side.left, SetType.warmup), (1, Side.right, SetType.warmup),
      (2, Side.left, SetType.normal), (2, Side.right, SetType.normal),
      (3, Side.left, SetType.normal), (3, Side.right, SetType.normal),
    ].indexed) {
      await app.sessions.insertSet(SetEntry(
        id: 'uni-$i', sessionId: 'uni', exerciseId: 'seed-back-squat', actualReps: 5 + i, actualWeight: 60,
        setNumber: n, setType: type, side: side, loggedAt: date.add(Duration(minutes: i))));
    }
    await app.history.load();
    await openDetail(tester, app.history.sessionById('uni')!);
    expect(find.text('W'), findsOneWidget);
    expect(find.text('Set 1'), findsOneWidget, reason: 'the first working set, as the table numbers it');
    // Set 2's sides broke last week's records (more reps): the medal in its
    // number's place (F53), as in the workout's table.
    Finder medal(String label) => find.byElementPredicate((e) =>
        e.widget is Semantics &&
        (e.widget as Semantics).properties.label == label &&
        e.findAncestorWidgetOfExactType<SessionTile>() == null);
    expect(medal('Set 2, personal record'), findsOneWidget);
    expect(medal('Personal record'), findsOneWidget, reason: 'its second side, no number');
    expect(find.text('Set 3'), findsNothing);
    final rights = find.text('Right'), lefts = find.text('Left');
    expect(tester.getTopLeft(rights.at(1)).dy, lessThan(tester.getTopLeft(lefts.at(1)).dy),
        reason: 'the weaker side first');

    await tester.tap(find.text('Set 1'));
    await tester.pumpAndSettle();
    expect(find.text('Set 1, right side'), findsOneWidget);
  });
}
