// p8b outside the workout: History shows and corrects a hold or a run as it
// was logged (logging.md §14.5–14.6), a custom exercise is created "Logged
// as" a hold, and a re-import's own Undo (decisions.md, p8b).
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/db/repositories/import_repository.dart';
import 'package:workout_tracker/models/exercise_tracking.dart';
import 'package:workout_tracker/models/import_batch.dart';
import 'package:workout_tracker/models/set_entry.dart';
import 'package:workout_tracker/models/workout_session.dart';
import 'package:workout_tracker/screens/exercise_library_screen.dart';
import 'package:workout_tracker/screens/main_shell.dart';
import 'package:workout_tracker/widgets/custom_exercise_actions.dart';
import 'package:workout_tracker/widgets/session_tile.dart';

import '../support/harness.dart';

void main() {
  testWidgets("History shows a hold and a run as they were logged, and a hold's time is corrected",
      (tester) async {
    final date = DateTime(2026, 9, 1, 18);
    final app = await pumpApp(tester, size: const Size(390, 1000), seed: (db) async {
      for (final (id, name, tracking) in const [('my-plank', 'Plank', 'duration'), ('my-run', 'Run', 'cardio')]) {
        await db.insert('exercises', {
          'id': id, 'name': name, 'muscle_group': 'Core', 'equipment_type': 'Bodyweight',
          'is_custom': 1, 'tracking': tracking,
        });
      }
    });
    await app.library.load();
    await app.sessions.insertSession(WorkoutSession(
        id: 'w', date: date, durationSeconds: 3600, finishedAt: date.add(const Duration(hours: 1))));
    await app.sessions.insertSet(const SetEntry(
        id: 'hold', sessionId: 'w', exerciseId: 'my-plank', actualReps: 0, actualWeight: 0, setNumber: 1,
        durationSeconds: 45));
    await app.sessions.insertSet(const SetEntry(
        id: 'run', sessionId: 'w', exerciseId: 'my-run', actualReps: 0, actualWeight: 0, setNumber: 1,
        durationSeconds: 1500, distanceM: 5000));
    await app.history.load();
    showSessionDetail(tester.element(find.byType(MainShell)), app.history.sessions.single).ignore();
    await tester.pumpAndSettle();
    expect(find.text('0:45'), findsOneWidget, reason: 'not "0 × 0 kg"');
    expect(find.text('5 km · 25:00'), findsOneWidget);

    await tester.tap(find.text('0:45'));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(TextFormField, 'Time'), findsOneWidget);
    expect(find.widgetWithText(TextFormField, 'Reps'), findsNothing);
    await tester.enterText(find.widgetWithText(TextFormField, 'Time'), '1:15');
    await tester.tap(find.text('Save set'));
    await tester.pumpAndSettle();
    final hold = (await app.sessions.getAllSets()).singleWhere((s) => s.id == 'hold');
    expect((hold.actualReps, hold.durationSeconds), (0, 75));
    expect(find.text('1:15'), findsOneWidget);

    await tester.tap(find.text('5 km · 25:00'));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(TextFormField, 'Distance (km)'), findsOneWidget);
    await tester.enterText(find.widgetWithText(TextFormField, 'Distance (km)'), '5.5');
    await tester.tap(find.text('Save set'));
    await tester.pumpAndSettle();
    final run = (await app.sessions.getAllSets()).singleWhere((s) => s.id == 'run');
    expect((run.durationSeconds, run.distanceM), (1500, 5500.0));
  });

  testWidgets('a custom exercise is created "Logged as" a hold; Bodyweight equipment suggests bodyweight reps',
      (tester) async {
    final app = await pumpApp(tester);
    unawaited(Navigator.of(tester.element(find.byType(MainShell)))
        .push(MaterialPageRoute(builder: (_) => const ExerciseLibraryScreen(pickMode: true))));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(ExerciseLibraryScreen.createKey));
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextFormField, 'Name'), 'Hollow Hold');
    expect(find.text('Weight and reps'), findsOneWidget, reason: 'the default when the name names no equipment');

    final field = find.byType(TrackingField);
    await tester.ensureVisible(field);
    await tester.pumpAndSettle();
    await tester.tap(field);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Time').last);
    await tester.pumpAndSettle();
    final create = find.text('Create exercise');
    await tester.ensureVisible(create);
    await tester.pumpAndSettle();
    await tester.tap(create);
    await tester.pumpAndSettle();
    expect(app.library.all.singleWhere((e) => e.name == 'Hollow Hold').tracking, ExerciseTracking.duration);
  });

  test("a re-import's undo record rides in the batch's list, beside its aliases", () {
    final batch = ImportBatch(
      id: 'b',
      source: 'strong',
      importedAt: DateTime(2026, 10, 12),
      learnedAliases: const [LearnedAlias(source: 'strong', externalName: 'Bench', exerciseId: 'seed-bench-press')],
      updateLog: const ImportUpdateLog(
        addedSetIds: ['s1', 's2'],
        filled: [(setId: 's0', duration: true, distance: false)],
        notesBefore: {'w': 'Sets without reps, kept as a note:\nPlank: 1:00', 'v': null},
      ),
    );
    final back = ImportBatch.fromMap(batch.toMap());
    expect(back.learnedAliases.single.exerciseId, 'seed-bench-press', reason: 'an alias reader skips the log');
    expect(back.updateLog!.addedSetIds, ['s1', 's2']);
    expect(back.updateLog!.filled.single, (setId: 's0', duration: true, distance: false));
    expect(back.updateLog!.notesBefore, {'w': 'Sets without reps, kept as a note:\nPlank: 1:00', 'v': null});
    expect(ImportBatch.fromMap(ImportBatch(id: 'c', source: 'hevy', importedAt: DateTime(2026)).toMap()).updateLog,
        isNull);
    expect(const ImportUndoResult(setsRemoved: 2, workoutsReverted: 1).workouts, 0);
  });
}
