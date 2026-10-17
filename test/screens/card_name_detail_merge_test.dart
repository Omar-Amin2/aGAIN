// The merge of main (P5b) into p8ui: the workout card's name opens the
// exercise's page (P8, hevy-reference H18) beside P5b's card: the
// suggestion chip and its Use / Undo, "Why?", the form cue line, the ⋮
// sheet's "More tips" and Replace exercise, and a card Replace closed or
// switched in place. A tap on the name opens the page on Summary and
// changes nothing on the card; the chip, Why?, the cue and Replace never
// open the page; after a switch the name opens the exercise the card now
// shows.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/models/experience_level.dart';
import 'package:workout_tracker/models/routine_exercise.dart';
import 'package:workout_tracker/models/set_entry.dart';
import 'package:workout_tracker/models/workout_session.dart';
import 'package:workout_tracker/screens/exercise_detail_screen.dart';
import 'package:workout_tracker/services/prefill_policy.dart';
import 'package:workout_tracker/state/active_session_controller.dart';
import 'package:workout_tracker/widgets/custom_exercise_actions.dart' show ExerciseHolder;
import 'package:workout_tracker/widgets/session/exercise_card.dart';

import '../support/fonts.dart';
import '../support/harness.dart';

const _wide = Size(600, 1000);

/// Back Squat 3 × 5 at 100 kg, linear: an Intermediate gets "Try … Use".
final _squatLinear = testRoutineItems.single.copyWith(progression: () => ProgressionRule.linear);

/// Leg Press 3 × 10 at 160 kg, then the squat.
const _legPress = RoutineExercise(
  id: 'item-leg-press',
  routineId: 'routine-legs',
  exerciseId: 'seed-leg-press',
  targetSets: 3,
  targetReps: 10,
  targetWeight: 160,
  orderInRoutine: 0,
  restSeconds: 150,
  progression: ProgressionRule.doubleProgression,
);

/// Back Squat 100 kg × 5, 5, 5 three days ago.
Future<void> _squatHistory(AppHarness app) async {
  final start = DateTime.now().subtract(const Duration(days: 3));
  await app.sessions.insertSession(
      WorkoutSession(id: 'past', date: start, durationSeconds: 0, routineId: 'routine-legs'));
  for (var i = 0; i < 3; i++) {
    await app.sessions.insertSet(SetEntry(
      id: 'past-$i',
      sessionId: 'past',
      exerciseId: 'seed-back-squat',
      actualReps: 5,
      actualWeight: 100,
      setNumber: i + 1,
      loggedAt: start.add(Duration(minutes: i * 3)),
    ));
  }
  await app.sessions.finishSession('past', 3600, start.add(const Duration(hours: 1)));
  await app.history.load();
}

List<double> _weights(ActiveSessionController c, SessionExercise e) => [
      for (final r in e.rowKeys(unilateral: false))
        e.entryFor(r)?.actualWeight ?? c.rowValues(e, r).weightKg,
    ];

Finder _name(String exercise) =>
    find.descendant(of: find.byType(SessionExerciseCard), matching: find.text(exercise));

/// Taps the card's name: its page opens on Summary, held by the workout.
Future<void> _openFromName(WidgetTester tester, String exercise) async {
  await tester.tap(_name(exercise).first);
  await tester.pumpAndSettle();
  final screen = find.byType(ExerciseDetailScreen);
  expect(screen, findsOneWidget, reason: "the name opens $exercise's page");
  final route = ModalRoute.of(tester.element(screen))!;
  final args = route.settings.arguments! as Map;
  expect(args['holder'], ExerciseHolder.workout);
  expect(tester.widget<ExerciseDetailScreen>(screen).initialTab, ExerciseDetailTab.summary);
  expect(find.descendant(of: find.byType(AppBar), matching: find.text(exercise)), findsWidgets);
}

Future<void> _back(WidgetTester tester) async {
  Navigator.of(tester.element(find.byType(ExerciseDetailScreen))).pop();
  await tester.pumpAndSettle();
  expect(find.byType(ExerciseDetailScreen), findsNothing);
}

void main() {
  setUpAll(loadAppFonts);

  testWidgets("an Intermediate's chip: the name opens the page and leaves Use waiting; Use and Why? open no page",
      (tester) async {
    final s = await pumpSession(tester, size: _wide, items: [_squatLinear], beforeStart: _squatHistory);
    final c = s.controller;
    final squat = c.exercises.single;
    expect(find.text('Try 105 kg × 5 (+5)'), findsOneWidget);

    await _openFromName(tester, 'Back Squat');
    expect(find.text('Next time', skipOffstage: false), findsNothing,
        reason: "over the workout the page leaves the card's suggestion to the card");
    await _back(tester);
    expect(find.text('Try 105 kg × 5 (+5)'), findsOneWidget, reason: 'the suggestion still waits');
    expect(find.text('Use'), findsOneWidget);
    expect(_weights(c, squat), [100, 100, 100]);
    expect(c.draftOf(squat).source, PrefillSource.previous);

    await tester.tap(find.text('Use'));
    await tester.pumpAndSettle();
    expect(find.byType(ExerciseDetailScreen), findsNothing, reason: 'Use is not the name');
    expect(_weights(c, squat), [105, 105, 105]);

    await _openFromName(tester, 'Back Squat');
    await _back(tester);
    expect(_weights(c, squat), [105, 105, 105], reason: 'the plan in use stays');
    expect(find.text('↑ 5 kg · Why?'), findsOneWidget);
    expect(find.text('Not today'), findsOneWidget);

    await tester.tap(find.text('↑ 5 kg · Why?'));
    await tester.pumpAndSettle();
    expect(find.text('Why 105 kg × 5?'), findsOneWidget);
    expect(find.byType(ExerciseDetailScreen), findsNothing, reason: 'Why? is its own sheet');
  });

  testWidgets("a Beginner's cue and ⋮ sheet: the name opens the page; the cue, More tips and Replace don't",
      (tester) async {
    final s = await pumpSession(tester,
        size: _wide, prefs: {'training.level': 'beginner'}, librarySeed: bundledLibrary, beforeStart: _squatHistory);
    final c = s.controller;
    final squat = c.exercises.single;
    expect(find.text('↑ 5 kg · Why?'), findsOneWidget, reason: 'applied by itself');
    const cue = 'Brace, sit down between your heels, then drive up.';
    expect(find.text(cue), findsOneWidget);

    await _openFromName(tester, 'Back Squat');
    await _back(tester);
    expect(find.text('↑ 5 kg · Why?'), findsOneWidget, reason: 'still applied');
    expect(_weights(c, squat), [105, 105, 105]);

    await tester.tap(find.text(cue), warnIfMissed: false);
    await tester.pumpAndSettle();
    expect(find.byType(ExerciseDetailScreen), findsNothing, reason: 'the cue has nothing to tap');

    await tester.tap(find.byTooltip('Options for Back Squat'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('More tips'));
    await tester.pumpAndSettle();
    expect(find.byType(ExerciseDetailScreen), findsNothing, reason: 'More tips opens in the sheet');
    await tester.tap(find.text('Replace exercise'));
    await tester.pumpAndSettle();
    expect(find.text('Replace Back Squat'), findsOneWidget);
    expect(find.byType(ExerciseDetailScreen), findsNothing, reason: 'the swap sheet, not the page');
  });

  testWidgets('Replace exercise in place, then after a set: each name opens the exercise the card shows',
      (tester) async {
    final s = await pumpSession(tester,
        size: _wide,
        items: const [_legPress],
        librarySeed: bundledLibrary,
        prefs: {'training.equipment': 'dumbbells'});
    final c = s.controller;

    // In place, from the swap sheet: the card is the goblet squat's now.
    await tester.tap(find.byTooltip('Options for Leg Press'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Replace exercise'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Goblet Squat'));
    await tester.pumpAndSettle();
    expect(find.byType(ExerciseDetailScreen), findsNothing, reason: 'a pick in the sheet only replaces');
    expect(c.exercises.single.exercise.name, 'Goblet Squat');
    await _openFromName(tester, 'Goblet Squat');
    expect(tester.widget<ExerciseDetailScreen>(find.byType(ExerciseDetailScreen)).exerciseId, 'fedb-Goblet_Squat');
    await _back(tester);

    // After a set: the closed card keeps its exercise, the new one below
    // has its own.
    final goblet = c.exercises.single;
    expect(await c.logRow(goblet, (setNumber: 1, side: null))!.saved, isNull);
    expect(c.switchExercise(goblet, s.app.library.find('seed-back-squat')!), isNull);
    await tester.pumpAndSettle();
    expect([for (final e in c.exercises) e.exercise.name], ['Goblet Squat', 'Back Squat']);
    expect(find.text('Switched to Back Squat'), findsOneWidget);
    await _openFromName(tester, 'Goblet Squat');
    expect(tester.widget<ExerciseDetailScreen>(find.byType(ExerciseDetailScreen)).exerciseId, 'fedb-Goblet_Squat');
    await _back(tester);
    await _openFromName(tester, 'Back Squat');
    expect(tester.widget<ExerciseDetailScreen>(find.byType(ExerciseDetailScreen)).exerciseId, 'seed-back-squat');
    await _back(tester);
    expect(c.exercises.first.sets.length, 1, reason: 'nothing on the cards moved');
    expect(c.exercises.last.sets, isEmpty);
  });
}
