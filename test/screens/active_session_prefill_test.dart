import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/models/set_entry.dart';
import 'package:workout_tracker/models/set_type.dart';
import 'package:workout_tracker/models/workout_session.dart';
import 'package:workout_tracker/screens/active_session_screen.dart';
import 'package:workout_tracker/screens/main_shell.dart';
import 'package:workout_tracker/screens/workout_launcher.dart';
import 'package:workout_tracker/services/prefill_policy.dart';

import '../support/fonts.dart';
import '../support/harness.dart';

void main() {
  setUpAll(loadAppFonts);

  /// The draft weight on the stepper, as a screen reader reads it.
  String shownWeight(WidgetTester tester) =>
      tester.getSemantics(find.bySemanticsLabel('Weight')).getSemanticsData().value;

  testWidgets('a routine with warm-ups logs ramped warm-ups first, outside the badge and totals', (
    tester,
  ) async {
    final s = await pumpSession(
      tester,
      items: [testRoutineItems.single.copyWith(warmupSets: 2)],
    ); // 3 × 5 at 100 kg
    expect(find.text('3 × 5 · 100 kg'), findsOneWidget);
    expect(find.text('W'), findsNWidgets(2), reason: 'both warm-ups are in the table');
    // Copy names warm-ups without a number: the SET column shows W W.
    expect(find.text('Log warm-up'), findsOneWidget);
    expect(find.text('Log warm-up 1'), findsNothing);
    expect(shownWeight(tester), '40 kilograms', reason: '40% of 100 kg');

    await tester.tap(find.text('Log warm-up'));
    await tester.pump();
    expect(s.alerts.calls.last, 'schedule 60s Back Squat', reason: 'warm-up rest, not 1:30');
    expect(find.text('Log warm-up'), findsOneWidget, reason: 'the second warm-up');
    expect(find.bySemanticsLabel('Log warm-up, Back Squat'), findsOneWidget);
    expect(shownWeight(tester), '80 kilograms');
    expect(
      find.bySemanticsLabel('Warm-up 1. Change set type'),
      findsOneWidget,
      reason: 'the W reads as a word; a screen reader keeps its place in the ramp',
    );
    expect(find.bySemanticsLabel('Warm-up 1 done'), findsOneWidget);
    expect(find.bySemanticsLabel('Mark warm-up 2 done'), findsOneWidget);
    expect(find.text('How hard was warm-up? RPE'), findsOneWidget);
    expect(find.bySemanticsLabel('RPE for warm-up 1: 8'), findsOneWidget);

    await tester.tap(find.text('Log warm-up'));
    await tester.pump();
    expect(find.text('0/3'), findsOneWidget, reason: 'warm-ups are not working sets');
    expect(find.textContaining('0 sets, 0 kg'), findsOneWidget);
    expect(find.text('Log set 1'), findsOneWidget, reason: 'working sets are numbered from 1');
    expect(shownWeight(tester), '100 kilograms');

    await tester.tap(find.text('Log set 1'));
    await tester.pump();
    expect(find.text('1/3'), findsOneWidget);
    expect(find.textContaining('1 set, 500 kg'), findsOneWidget);
    expect(
      [for (final e in await s.app.sessions.getAllSets()) e.setType],
      [SetType.warmup, SetType.warmup, SetType.normal],
    );
  });

  testWidgets('starting a workout pre-fills from the last one in the database', (tester) async {
    final app = await pumpApp(tester);
    await app.routines.save(testRoutine, testRoutineItems);
    final date = DateTime(2026, 1, 1, 18);
    await app.sessions.insertSession(
      WorkoutSession(
        id: 'last',
        date: date,
        durationSeconds: 3600,
        routineId: testRoutine.id,
        finishedAt: date.add(const Duration(hours: 1)),
      ),
    );
    for (final (n, kg) in [(1, 102.5), (2, 102.5)]) {
      await app.sessions.insertSet(
        SetEntry(
          id: 'last-$n',
          sessionId: 'last',
          exerciseId: 'seed-back-squat',
          actualReps: 4,
          actualWeight: kg,
          setNumber: n,
        ),
      );
    }
    // Not in HistoryStore: the read goes to the database.
    expect(app.history.sessions, isEmpty);

    unawaited(startWorkout(tester.element(find.byType(MainShell)), routine: testRoutine));
    await tester.pumpAndSettle();
    final c = tester.widget<ActiveSessionScreen>(find.byType(ActiveSessionScreen)).controller;
    final squat = c.exercises.single;
    expect(
      (squat.draftReps, squat.draftWeight, squat.draftSource),
      (4, 102.5, PrefillSource.previous),
    );
    expect(shownWeight(tester), '102.5 kilograms');

    await tester.tap(find.text('Log set 1'));
    await tester.pump();
    await tester.tap(find.text('Log set 2'));
    await tester.pump();
    expect(
      (squat.draftReps, squat.draftWeight, squat.draftSource),
      (4, 102.5, PrefillSource.today),
      reason: 'set 3 was not done last time: today\'s set 2 again',
    );
  });
}
