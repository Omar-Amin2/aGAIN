// P3's workout inside main's shell and data features (the P3 merge): the
// picker is P2's `/library` as the workout's, a minimised workout holds its
// exercises against Merge and Delete and ends with "Erase all data" and a
// replacing restore (not a merging one), an exercise added before its first
// set is held against an import's Undo, minimised or after a relaunch,
// the workout bar counts warm-ups, and History's detail keeps P2's Change
// date and main's Recently deleted beside Repeat workout and Save as
// routine. Since the P4a merge the erase and a replacing restore also take
// down the rest's countdown and snapshot, and a rest left by an earlier run
// (its alarm kept for a workout still open, no timer holding it).
import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:clock/clock.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:workout_tracker/app_routes.dart';
import 'package:workout_tracker/models/import_batch.dart';
import 'package:workout_tracker/models/routine_exercise.dart';
import 'package:workout_tracker/models/set_entry.dart';
import 'package:workout_tracker/models/set_type.dart';
import 'package:workout_tracker/models/workout_session.dart';
import 'package:workout_tracker/screens/active_session_screen.dart';
import 'package:workout_tracker/screens/backup_screen.dart';
import 'package:workout_tracker/screens/exercise_library_screen.dart';
import 'package:workout_tracker/screens/import/workout_import_screen.dart';
import 'package:workout_tracker/screens/main_shell.dart';
import 'package:workout_tracker/screens/settings_screen.dart';
import 'package:workout_tracker/screens/welcome_screen.dart';
import 'package:workout_tracker/services/document_picker.dart';
import 'package:workout_tracker/state/live_workout.dart';
import 'package:workout_tracker/state/rest_store.dart';
import 'package:workout_tracker/state/rest_timer_controller.dart';
import 'package:workout_tracker/widgets/buttons.dart';
import 'package:workout_tracker/widgets/custom_exercise_actions.dart';
import 'package:workout_tracker/widgets/glass_nav_bar.dart';
import 'package:workout_tracker/widgets/session_tile.dart';

import '../support/fonts.dart';
import '../support/harness.dart';
import '../support/navigation.dart';

void main() {
  setUpAll(loadAppFonts);

  /// A custom exercise, so its details sheet has Merge and Delete to hold.
  Future<void> band(Database db) => db.insert('exercises', {
        'id': 'band', 'name': 'Band Pull Apart', 'muscle_group': 'Shoulders',
        'equipment_type': 'Band', 'is_custom': 1,
      });

  const bandItem = RoutineExercise(
    id: 'item-band',
    routineId: 'routine-legs',
    exerciseId: 'band',
    targetSets: 3,
    targetReps: 15,
    targetWeight: 0,
    orderInRoutine: 0,
    restSeconds: 90,
  );

  LiveWorkout live(WidgetTester tester) =>
      tester.element(find.byType(MainShell)).read<LiveWorkout>();

  Future<void> minimise(WidgetTester tester) async {
    await tester.tap(find.byTooltip('Minimise workout'));
    await tester.pumpAndSettle();
    expect(find.byType(ActiveSessionScreen), findsNothing);
    expect(find.byType(MainShell), findsOneWidget);
  }

  /// Opens Band Pull Apart's details from Routines › Exercises, then its ⋮.
  Future<void> openBandMenu(WidgetTester tester) async {
    await tester.tap(find.descendant(of: find.byType(GlassNavBar), matching: find.text('Routines')));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(Tab, 'Exercises'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).first, 'band pull');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Band Pull Apart').last);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('More for Band Pull Apart'));
    await tester.pumpAndSettle();
  }

  testWidgets("the workout's Add exercise is P2's /library picker, as the workout's", (tester) async {
    await pumpSession(tester, freeform: true);
    await tester.tap(find.widgetWithText(GestureDetector, 'Add exercise').first);
    await tester.pumpAndSettle();
    final route = ModalRoute.of(tester.element(find.byType(ExerciseLibraryScreen)))!;
    expect(route.settings.name, AppRoutes.library);
    final args = route.settings.arguments! as Map;
    expect((args['pickMode'], args['holder']), (true, ExerciseHolder.workout));
  });

  testWidgets('a minimised workout holds its exercises: no Merge or Delete until it ends',
      (tester) async {
    final s = await pumpSession(tester, seed: band, items: [bandItem]);
    await tester.tap(find.text('Log set 1'));
    await tester.pumpAndSettle();
    await minimise(tester);
    expect(live(tester).holds('band'), isTrue);
    expect(live(tester).minimised(s.controller.session.id), isNotNull);

    await openBandMenu(tester);
    expect(find.text('Edit…'), findsOneWidget);
    expect(find.text('Merge into…'), findsNothing);
    expect(find.text('Delete'), findsNothing);
    expect(find.textContaining('after your workout'), findsWidgets);

    // Once it ends, the library offers them again. (The exercise detail
    // covers the tabs.) Dropped from memory only, it is still an open
    // workout whose tables list Band Pull Apart (a routine's workout keeps
    // them from its start since P7 part 3, so each item keeps its card):
    // held until it is finished.
    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();
    Navigator.of(tester.element(find.byType(MainShell, skipOffstage: false))).popUntil((r) => r.isFirst);
    await tester.pumpAndSettle();
    live(tester).end();
    expect(live(tester).holds('band'), isTrue, reason: 'the app was closed on it, as far as it knows');
    await s.app.sessions.finishSession(s.controller.session.id, 600, DateTime.now());
    await s.app.history.load();
    expect(live(tester).holds('band'), isFalse);
    await tester.tap(find.text('Band Pull Apart').last);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('More for Band Pull Apart'));
    await tester.pumpAndSettle();
    expect(find.text('Merge into…'), findsOneWidget);
  });

  testWidgets('"Erase all data" ends a minimised workout first: its rest alert goes with it',
      (tester) async {
    final s = await pumpSession(tester);
    await tester.tap(find.text('Log set 1'));
    await tester.pump();
    expect(s.alerts.calls.last, startsWith('schedule'), reason: 'resting');
    await minimise(tester);
    final id = s.controller.session.id;
    final keeper = live(tester);
    expect(keeper.minimised(id), isNotNull, reason: 'kept, rest and all');
    expect(s.app.settings.rest.loadSnapshot()?.sessionId, id, reason: 'P4: the rest is kept');
    // What the erase finds before it touches the database.
    bool? keptDuringErase;
    s.app.eraser.addStep('probe', () async => keptDuringErase = keeper.minimised(id) != null,
        beforeDatabase: true);

    await openSettingsGroup(tester, SettingsGroup.data);
    final erase = find.text('Erase all data on this phone');
    await tester.ensureVisible(erase);
    await tester.pumpAndSettle();
    await tester.tap(erase);
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, 'ERASE');
    await tester.pump();
    await tester.tap(find.text('Erase everything'));
    for (var i = 0; i < 200 && find.byType(SettingsGroupScreen).evaluate().isNotEmpty; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 5)));
      await tester.pump(const Duration(milliseconds: 16));
    }
    await tester.pumpAndSettle();

    expect(find.byType(WelcomeScreen), findsOneWidget);
    expect(s.alerts.calls.last, 'cancel', reason: 'no alert for a workout that is gone');
    expect(s.alerts.end, isNull);
    expect(s.alerts.ongoing, isNull, reason: 'no lock-screen countdown either');
    expect(s.app.prefs.containsKey(RestStore.activeKey), isFalse, reason: 'nor its snapshot');
    expect(keptDuringErase, isFalse, reason: 'ended before the erase began');
    expect(s.app.history.inProgress, isEmpty);
    expect(keeper.minimised(id), isNull);
  });

  group('an exercise added before its first set', () {
    // A custom exercise an import made (batch b1), so Undo would delete it
    // when nothing else uses it.
    Future<void> imported(Database db) async {
      await db.insert('exercises', {
        'id': 'meadows', 'name': 'Meadows Row', 'muscle_group': 'Back',
        'equipment_type': 'Barbell', 'is_custom': 1,
      });
      await db.insert('import_batches', ImportBatch(
          id: 'b1', source: 'hevy', importedAt: DateTime(2026, 9, 1),
          createdExerciseIds: const ['meadows']).toMap());
      final ms = DateTime(2026, 9, 1, 8).millisecondsSinceEpoch;
      await db.insert('workout_sessions', {
        'id': 'imported', 'date': ms, 'finished_at': ms + 3600000, 'import_batch': 'b1',
        'import_source': 'hevy',
      });
      await db.insert('set_entries', {
        'id': 'imported-1', 'session_id': 'imported', 'exercise_id': 'seed-bench-press',
        'actual_reps': 5, 'actual_weight': 80, 'set_number': 1,
      });
    }

    Future<void> undoImport(WidgetTester tester) async {
      final shell = tester.element(find.byType(MainShell));
      unawaited(openWorkoutImport(shell));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(GlassButton, 'Undo'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Undo import'));
      await tester.pumpAndSettle();
      expect(find.text('Import undone: 1 workout removed.'), findsOneWidget);
      Navigator.of(shell).popUntil((r) => r.isFirst);
      await tester.pumpAndSettle();
    }

    testWidgets("is kept by an import's Undo while the workout is minimised, and logs after",
        (tester) async {
      final s = await pumpSession(tester, seed: imported);
      await tester.tap(find.text('Log set 1')); // a set, so History has the workout too
      await tester.pump();
      s.controller.addExercise(s.app.library.find('meadows')!);
      await tester.pumpAndSettle();
      await minimise(tester);
      expect(live(tester).holds('meadows'), isTrue);

      await undoImport(tester);
      expect(s.app.library.find('meadows'), isNotNull, reason: 'the minimised workout has it');
      expect(s.app.history.sessions.where((w) => w.id == 'imported'), isEmpty);

      await tester.tap(find.text('Resume'));
      await tester.pumpAndSettle();
      final c = tester.widget<ActiveSessionScreen>(find.byType(ActiveSessionScreen)).controller;
      expect(c, same(s.controller));
      final card = c.exercises.singleWhere((e) => e.exercise.id == 'meadows');
      expect(await c.logNext(card)!.saved, isNull, reason: 'its set is stored');
    });

    testWidgets('after a relaunch too: its saved table holds it against Merge, Delete and Undo',
        (tester) async {
      final s = await pumpSession(tester, seed: imported);
      await tester.tap(find.text('Log set 1'));
      await tester.pump();
      s.controller.addExercise(s.app.library.find('meadows')!);
      await tester.pumpAndSettle();
      await minimise(tester);
      // As after the app was closed on it: nothing kept, the tables in prefs.
      live(tester).end();
      expect(live(tester).minimised(s.controller.session.id), isNull);
      expect(live(tester).holds('meadows'), isTrue, reason: 'session.order lists it');

      await tester.tap(find.descendant(of: find.byType(GlassNavBar), matching: find.text('Routines')));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(Tab, 'Exercises'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).first, 'meadows');
      await tester.pumpAndSettle();
      await tester.tap(find.text('Meadows Row').last);
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('More for Meadows Row'));
      await tester.pumpAndSettle();
      expect(find.text('Merge into…'), findsNothing);
      expect(find.text('Delete'), findsNothing);
      Navigator.of(tester.element(find.byType(MainShell, skipOffstage: false)))
          .popUntil((r) => r.isFirst);
      await tester.pumpAndSettle();

      await undoImport(tester);
      expect(s.app.library.find('meadows'), isNotNull);

      // Resumed from the database and its tables: the card is still there.
      await tester.tap(find.descendant(of: find.byType(GlassNavBar), matching: find.text('Home')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Resume'));
      await tester.pumpAndSettle();
      final c = tester.widget<ActiveSessionScreen>(find.byType(ActiveSessionScreen)).controller;
      expect(c, isNot(same(s.controller)), reason: 'rebuilt, as after a relaunch');
      expect(c.exercises.map((e) => e.exercise.id), contains('meadows'));
    });
  });

  for (final merge in [false, true]) {
    testWidgets(
        merge
            ? 'a merging restore leaves a minimised workout minimised, its rest running'
            : 'a replacing restore ends a minimised workout first: its rest alert goes with it',
        (tester) async {
      late List<int> bytes;
      final s = await pumpSession(tester, beforeStart: (app) async {
        final backup = (await tester.runAsync(app.backup.createBackup))!;
        bytes = (await tester.runAsync(backup.file.readAsBytes))!;
      });
      s.app.picker.next = PickedDocument(name: 'b.wtbackup', bytes: Uint8List.fromList(bytes));
      await tester.tap(find.text('Log set 1'));
      await tester.pump();
      expect(s.alerts.calls.last, startsWith('schedule'), reason: 'resting');
      await minimise(tester);
      final id = s.controller.session.id;
      final keeper = live(tester);

      Future<void> pumpUntil(bool Function() done) async {
        for (var i = 0; i < 300 && !done(); i++) {
          await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 5)));
          await tester.pump(const Duration(milliseconds: 16));
        }
        await tester.pumpAndSettle();
      }

      await openSettingsGroup(tester, SettingsGroup.data);
      final row = find.text('Back up and restore');
      await tester.ensureVisible(row);
      await tester.pumpAndSettle();
      await tester.tap(row);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Choose a backup file'));
      await pumpUntil(() => find.text('Restore this backup?').evaluate().isNotEmpty);
      if (merge) {
        await tester.tap(find.text('Merge').first);
        await tester.pumpAndSettle();
        await tester.tap(find.widgetWithText(GlassButton, 'Merge'));
      } else {
        await tester.tap(find.widgetWithText(GlassButton, 'Replace'));
      }
      await tester.pumpAndSettle();
      await tester.tap(find.descendant(
          of: find.byType(AlertDialog),
          matching: find.widgetWithText(TextButton, merge ? 'Merge' : 'Replace')));
      await pumpUntil(() => find.byType(BackupScreen).evaluate().isEmpty);

      if (merge) {
        expect(keeper.minimised(id), isNotNull, reason: 'still minimised');
        expect(s.alerts.calls.last, startsWith('schedule'), reason: 'its rest goes on');
        expect(s.app.settings.rest.loadSnapshot()?.sessionId, id, reason: 'and is kept');
        expect(s.app.history.inProgress.map((w) => w.id), [id]);
      } else {
        expect(keeper.minimised(id), isNull, reason: 'ended before the restore');
        expect(s.alerts.calls.last, 'cancel', reason: 'no alert for a workout that is gone');
        expect(s.alerts.ongoing, isNull);
        expect(s.app.prefs.containsKey(RestStore.activeKey), isFalse, reason: 'nor its snapshot');
        expect(s.app.history.inProgress, isEmpty, reason: 'the backup had none');
      }
    });
  }

  group('a rest left by an earlier run', () {
    // The app was killed mid-rest: cold start kept the alarm, since its
    // workout is still open, and no timer holds the rest until the workout
    // is opened again (`restColdStart`).
    late DateTime end;

    Future<AppHarness> killedMidRest(WidgetTester tester, {Future<void> Function(AppHarness)? before}) async {
      final app = await pumpApp(tester);
      await before?.call(app);
      final now = clock.now();
      end = now.add(const Duration(minutes: 2));
      final snapshot = RestSnapshot(
          sessionId: 'earlier', phase: RestPhase.running, totalSeconds: 180, endsAt: end, title: 'Back Squat');
      final date = now.subtract(const Duration(minutes: 20));
      await app.sessions.insertSession(WorkoutSession(id: 'earlier', date: date, durationSeconds: 0));
      await app.sessions.insertSet(SetEntry(
          id: 'earlier-1', sessionId: 'earlier', exerciseId: 'seed-back-squat', actualReps: 5,
          actualWeight: 100, setNumber: 1, loggedAt: date.add(const Duration(minutes: 1))));
      await app.history.load();
      await app.prefs.setString(RestStore.activeKey, jsonEncode(snapshot.toJson()));
      await app.prefs.setBool(RestStore.permissionAskedKey, true);
      // What the OS still holds from the killed run.
      app.alerts.setEnd(RestEndAlert(endsAt: end, exercise: 'Back Squat', inApp: false));
      await tester.pumpAndSettle();
      expect(app.history.inProgress.map((w) => w.id), ['earlier']);
      expect(live(tester).keeping, isFalse, reason: 'nothing minimised in this run');
      return app;
    }

    Future<void> pumpUntil(WidgetTester tester, bool Function() done) async {
      for (var i = 0; i < 300 && !done(); i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 5)));
        await tester.pump(const Duration(milliseconds: 16));
      }
      await tester.pumpAndSettle();
    }

    testWidgets('"Erase all data" takes its alarm and snapshot down', (tester) async {
      final app = await killedMidRest(tester);
      await openSettingsGroup(tester, SettingsGroup.data);
      final erase = find.text('Erase all data on this phone');
      await tester.ensureVisible(erase);
      await tester.pumpAndSettle();
      await tester.tap(erase);
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).last, 'ERASE');
      await tester.pump();
      await tester.tap(find.text('Erase everything'));
      await pumpUntil(tester, () => find.byType(SettingsGroupScreen).evaluate().isEmpty);

      expect(find.byType(WelcomeScreen), findsOneWidget);
      expect(app.eraser.stepNames, contains(RestStore.eraseStep));
      expect(app.alerts.calls.last, 'cancel', reason: 'no alarm for a workout that is gone');
      expect(app.alerts.end, isNull);
      expect(app.prefs.containsKey(RestStore.activeKey), isFalse);
      expect(app.history.inProgress, isEmpty);
    });

    for (final merge in [false, true]) {
      testWidgets(
          merge
              ? 'a merging restore leaves it: its workout is still open'
              : 'a replacing restore takes its alarm and snapshot down, and keeps the '
                  "phone's own flags", (tester) async {
        late List<int> bytes;
        final app = await killedMidRest(tester, before: (app) async {
          // The backup is from before the workout began.
          final backup = (await tester.runAsync(app.backup.createBackup))!;
          bytes = (await tester.runAsync(backup.file.readAsBytes))!;
        });
        app.picker.next = PickedDocument(name: 'b.wtbackup', bytes: Uint8List.fromList(bytes));

        await openSettingsGroup(tester, SettingsGroup.data);
        final row = find.text('Back up and restore');
        await tester.ensureVisible(row);
        await tester.pumpAndSettle();
        await tester.tap(row);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Choose a backup file'));
        await pumpUntil(tester, () => find.text('Restore this backup?').evaluate().isNotEmpty);
        if (merge) {
          await tester.tap(find.text('Merge').first);
          await tester.pumpAndSettle();
          await tester.tap(find.widgetWithText(GlassButton, 'Merge'));
        } else {
          await tester.tap(find.widgetWithText(GlassButton, 'Replace'));
        }
        await tester.pumpAndSettle();
        await tester.tap(find.descendant(
            of: find.byType(AlertDialog),
            matching: find.widgetWithText(TextButton, merge ? 'Merge' : 'Replace')));
        await pumpUntil(tester, () => find.byType(BackupScreen).evaluate().isEmpty);

        if (merge) {
          expect(app.alerts.end?.endsAt, end, reason: 'its alarm still fires');
          expect(app.settings.rest.loadSnapshot()?.sessionId, 'earlier');
          expect(app.history.inProgress.map((w) => w.id), ['earlier']);
        } else {
          expect(app.alerts.calls.last, 'cancel', reason: 'no alarm for a workout that is gone');
          expect(app.alerts.end, isNull);
          expect(app.prefs.containsKey(RestStore.activeKey), isFalse);
          expect(app.history.inProgress, isEmpty, reason: 'the backup had none');
        }
        expect(app.settings.restPermissionAsked, isTrue, reason: "the phone's, either way");
      });
    }
  });

  testWidgets("the workout bar counts the warm-ups saved: Resume brings them back", (tester) async {
    final s = await pumpSession(tester,
        items: [testRoutineItems.single.copyWith(warmupSets: 1)]);
    final c = s.controller;
    expect(await c.logNext(c.exercises.single)!.saved, isNull);
    expect(c.exercises.single.sets.single.setType, SetType.warmup);
    await tester.pump();
    s.rest.skip();
    await minimise(tester);
    expect(find.textContaining('1 set saved'), findsOneWidget, reason: 'not "0 sets"');
  });

  testWidgets("History's detail: Change date, Repeat workout, Save as routine and Delete, "
      'which moves it to Recently deleted', (tester) async {
    final app = await pumpApp(tester);
    final date = DateTime(2026, 9, 28, 18);
    await app.sessions.insertSession(WorkoutSession(
        id: 'past', date: date, durationSeconds: 1800, finishedAt: date.add(const Duration(minutes: 30))));
    await app.sessions.insertSet(SetEntry(
        id: 'past-1', sessionId: 'past', exerciseId: 'seed-back-squat', actualReps: 5,
        actualWeight: 100, setNumber: 1, loggedAt: date.add(const Duration(minutes: 2))));
    await app.history.load();

    showSessionDetail(tester.element(find.byType(MainShell)), app.history.sessions.single).ignore();
    await tester.pumpAndSettle();
    for (final action in ['Change date', 'Repeat workout', 'Save as routine', 'Delete workout']) {
      expect(find.text(action), findsOneWidget, reason: action);
    }
    await tester.ensureVisible(find.text('Delete workout'));
    await tester.tap(find.text('Delete workout'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete').last);
    await tester.pumpAndSettle();
    expect(app.history.sessions, isEmpty);
    expect(app.history.recentlyDeleted.single.id, 'past');
    expect(find.text('Workout moved to Recently deleted.'), findsOneWidget);
    expect(find.byType(SessionTile), findsNothing);
  });
}
