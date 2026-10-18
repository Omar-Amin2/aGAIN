import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/models/set_entry.dart';
import 'package:workout_tracker/models/workout_session.dart';
import 'package:workout_tracker/screens/active_session_screen.dart';
import 'package:workout_tracker/screens/main_shell.dart';
import 'package:workout_tracker/screens/workout_summary_screen.dart';
import 'package:workout_tracker/widgets/session/set_dock.dart';

import '../support/fonts.dart';
import '../support/harness.dart';

/// The P3 core loop end to end, on the real app: start a routine → log 3
/// sets pre-filled from last time → rate the last → finish → the summary →
/// apply a change to the routine.
void main() {
  setUpAll(loadAppFonts);

  testWidgets('start → 3 prefilled sets → rate → finish → summary → apply a change', (tester) async {
    final time = FakeClock();
    await time.run(() async {
      // Last week's Legs went up to 102.5 kg; the routine still says 100.
      final s = await pumpSession(tester, beforeStart: (app) async {
        final date = FakeClock.defaultStart.subtract(const Duration(days: 7));
        await app.sessions.insertSession(WorkoutSession(
          id: 'last-week',
          date: date,
          durationSeconds: 2400,
          routineId: testRoutine.id,
          finishedAt: date.add(const Duration(minutes: 40)),
        ));
        for (var i = 1; i <= 3; i++) {
          await app.sessions.insertSet(SetEntry(
            id: 'last-$i',
            sessionId: 'last-week',
            exerciseId: 'seed-back-squat',
            actualReps: 5,
            actualWeight: 102.5,
            setNumber: i,
            loggedAt: date.add(Duration(minutes: 3 * i)),
          ));
        }
        await app.history.load();
      });
      final c = s.controller;

      // Three sets, each pre-filled from last time: one tap apiece.
      final log = tester.getTopLeft(find.byType(LogSetButton));
      for (var i = 1; i <= 3; i++) {
        expect(find.text('Log set $i'), findsOneWidget);
        await tester.tap(find.byType(LogSetButton));
        await tester.pump(const Duration(seconds: 1));
        await tester.pump(const Duration(minutes: 2));
      }
      expect(tester.getTopLeft(find.byType(LogSetButton)), log, reason: 'Log never moved');
      expect(find.text('3/3'), findsOneWidget);

      // Rate the last set.
      await tester.tap(find.bySemanticsLabel('RPE for set 3: 8'));
      await tester.pump();
      await c.idle;

      time.advance(const Duration(minutes: 10));
      await tester.tap(find.text('Finish').first);
      await tester.pumpAndSettle();
      expect(find.textContaining('not logged'), findsNothing, reason: 'every planned set was logged');
      await tester.tap(find.text('Finish').last);
      await tester.pumpAndSettle();

      final sessionId = c.session.id;
      final stored = await s.app.sessions.getSetsForSession(sessionId);
      expect(stored.map((e) => (e.setNumber, e.actualReps, e.actualWeight)),
          [(1, 5, 102.5), (2, 5, 102.5), (3, 5, 102.5)]);
      expect(stored.map((e) => e.rpe), [null, null, 8.0]);

      // The summary, from the stores: the workout is gone.
      expect(find.byType(ActiveSessionScreen), findsNothing);
      expect(find.byType(WorkoutSummaryScreen), findsOneWidget);
      expect(find.text('100%'), findsOneWidget);
      expect(find.text('Full session'), findsOneWidget);
      expect(find.text('+0% vs last time'), findsNothing);
      expect(find.text('Same as last time'), findsOneWidget);
      expect(find.text('Workout #2'), findsOneWidget);
      expect(s.app.history.sessions.first.id, sessionId, reason: 'History has it, read back alone');

      // The routine's change set: today's weight is offered, unticked.
      await tester.scrollUntilVisible(find.text('Update Legs?'), 200,
          scrollable: find.byType(Scrollable).last);
      expect(find.text('1 change · 0 selected · Details'), findsOneWidget);
      final update = find.widgetWithText(FilledButton, 'Update routine');
      expect(tester.widget<FilledButton>(update).onPressed, isNull, reason: 'nothing ticked yet');
      await tester.tap(find.text('Update Legs?'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Back Squat: 5 × 102.5 kg (was 5 × 100 kg)'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(update);
      await tester.tap(update);
      await tester.pumpAndSettle();

      expect(find.text('Legs updated · 1 change saved'), findsOneWidget);
      final items = s.app.routines.itemsFor(testRoutine.id);
      expect(items.single.id, 'item-squat', reason: 'the item keeps its id');
      expect((items.single.targetSets, items.single.targetReps, items.single.targetWeight), (3, 5, 102.5));
      expect(find.text('100%'), findsOneWidget, reason: 'the score it was offered under stays');

      await tester.tap(find.text('Done'));
      await tester.pumpAndSettle();
      expect(find.byType(MainShell), findsOneWidget);
      expect(s.app.history.sessions.first.durationSeconds, greaterThanOrEqualTo(16 * 60));
    });
  });
}
