import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:workout_tracker/models/checkin.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/screens/welcome_screen.dart' show kHaveAccountLabel;
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:workout_tracker/models/body_measurement.dart';
import 'package:workout_tracker/models/routine.dart';
import 'package:workout_tracker/models/routine_exercise.dart';
import 'package:workout_tracker/screens/backup_screen.dart';
import 'package:workout_tracker/screens/exercise_library_screen.dart';
import 'package:workout_tracker/screens/main_shell.dart';
import 'package:workout_tracker/screens/routine_builder_screen.dart';
import 'package:workout_tracker/screens/routines_screen.dart';
import 'package:workout_tracker/screens/settings_screen.dart';
import 'package:workout_tracker/services/backup/backup_format.dart';
import 'package:workout_tracker/services/backup/backup_service.dart';
import 'package:workout_tracker/services/document_picker.dart';
import 'package:workout_tracker/services/file_sharer.dart';
import 'package:workout_tracker/services/nudge_queue.dart';
import 'package:workout_tracker/services/routine_share.dart';
import 'package:workout_tracker/services/upsell_policy.dart';
import 'package:workout_tracker/state/settings_controller.dart';
import 'package:workout_tracker/theme/app_palette.dart';
import 'package:workout_tracker/widgets/buttons.dart';
import 'package:workout_tracker/widgets/common.dart';
import 'package:workout_tracker/widgets/glass.dart';

import '../support/contrast.dart';
import '../support/fonts.dart';
import '../support/harness.dart';
import '../support/navigation.dart';

final _start = DateTime(2026, 1, 5, 18);

/// A finished "Push" workout: two bench sets and, with [custom], a set of
/// the custom exercise "Meadows Row".
Future<void> _seedWorkout(Database db, {bool custom = false}) async {
  final ms = _start.millisecondsSinceEpoch;
  await db.insert('routines', {'id': 'push', 'name': 'Push', 'created_at': ms});
  await db.insert('routine_exercises', {
    'id': 'push-1', 'routine_id': 'push', 'exercise_id': 'seed-bench-press', 'target_sets': 3,
    'target_reps': 5, 'target_weight': 100, 'order_in_routine': 0,
  });
  await db.insert('workout_sessions', {
    'id': 's', 'date': ms, 'duration_seconds': 3600, 'finished_at': ms + 3600000, 'name': 'Push',
    'routine_id': 'push',
  });
  for (var n = 1; n <= 2; n++) {
    await db.insert('set_entries', {
      'id': 'e$n', 'session_id': 's', 'exercise_id': 'seed-bench-press', 'actual_reps': 5,
      'actual_weight': 100, 'set_number': n, 'logged_at': ms + n * 60000,
    });
  }
  if (custom) {
    await db.insert('exercises', {
      'id': 'meadows', 'name': 'Meadows Row', 'muscle_group': 'Back',
      'equipment_type': 'Barbell', 'is_custom': 1,
    });
    await db.insert('set_entries', {
      'id': 'm1', 'session_id': 's', 'exercise_id': 'meadows', 'actual_reps': 10,
      'actual_weight': 40, 'set_number': 1, 'logged_at': ms + 600000,
    });
  }
}

/// A backup of a phone with the "Push" workout ([_seedWorkout]), after which
/// this phone is emptied again: a new phone's restore.
Future<Uint8List> _backupOfOneThenEmpty(WidgetTester tester, AppHarness app) async {
  await _seedWorkout(app.db.db);
  final backup = (await tester.runAsync(app.backup.createBackup))!;
  final bytes = (await tester.runAsync(backup.file.readAsBytes))!;
  for (final t in ['set_entries', 'workout_sessions', 'routine_exercises', 'routines']) {
    await app.db.db.delete(t);
  }
  return bytes;
}

/// Avatar, then the drawer's Settings (`support/navigation.dart`).
Future<void> _openSettings(WidgetTester tester) => openSettingsGroup(tester, SettingsGroup.data);

Future<void> _tapRow(WidgetTester tester, String text) async {
  await revealInSettings(tester, find.text(text));
  await tester.pumpAndSettle();
  await tester.tap(find.text(text));
  await tester.pumpAndSettle();
}

/// Lets real file I/O finish (fake time never does), pumping frames until
/// [done].
Future<void> _pumpUntil(WidgetTester tester, bool Function() done) async {
  for (var i = 0; i < 300 && !done(); i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 5)));
    await tester.pump(const Duration(milliseconds: 16));
  }
  expect(done(), isTrue, reason: 'timed out');
}

Future<void> _openBackup(WidgetTester tester) async {
  await _openSettings(tester);
  await _tapRow(tester, 'Offline backup files (.wtbackup)');
  expect(find.byType(BackupScreen), findsOneWidget);
  // The safety copy list loads from disk.
  await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
  await tester.pumpAndSettle();
}

void main() {
  setUpAll(loadAppFonts);

  group('Back up and restore', () {
    testWidgets('Back up sends one .wtbackup to the share sheet, and Settings shows when',
        (tester) async {
      final app = await pumpApp(tester, seed: (db) => _seedWorkout(db, custom: true));
      await _openSettings(tester);
      expect(find.byIcon(Icons.inventory_2_outlined), findsOneWidget);
      expect(find.text('Everything in one file, for safekeeping or a new phone'), findsNothing);
      await _tapRow(tester, 'Offline backup files (.wtbackup)');
      expect(find.text('No backup from this phone yet'), findsOneWidget);
      expect(find.text('1 workout · 1 routine'), findsOneWidget);

      await tester.tap(find.text('Back up to a file'));
      await _pumpUntil(tester, () => app.sharer.shared.isNotEmpty);
      await tester.pumpAndSettle();
      final (path, bytes, mime) = app.sharer.shared.single;
      expect(p.basename(path), matches(RegExp(r'^workout_tracker_\d{4}-\d\d-\d\d\.wtbackup$')));
      expect(mime, BackupFormat.mimeType);
      expect(find.text('Backed up 1 workout and 1 routine.'), findsOneWidget);
      expect(find.textContaining('Last backup: '), findsOneWidget);

      // The file reads back with everything in it.
      final preview = (await tester.runAsync(() => app.backup.inspect(Uint8List.fromList(bytes))))!;
      expect(preview.backupCount('workouts'), 1);
      expect(preview.backupCount('custom_exercises'), 1);
      expect(preview.backupCount('sets'), 3);

      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.textContaining('Last file backup: '), findsOneWidget, reason: 'the Settings row');
    });

    testWidgets('a backup is checked, summed up, and restored over this phone\'s data',
        (tester) async {
      // P2's Mode is a setting (`settings.`), so it travels in the file.
      final app = await pumpApp(tester,
          seed: _seedWorkout, prefs: {SettingsController.themeModeKey: 'light'});
      await app.body.add(kind: MeasurementKind.weight, value: 82.4, measuredAt: _start);
      await tester.runAsync(() => app.checkins.add(Checkin(id: 'ck', linkId: 'c_u', requestId: 'rq', submittedAt: _start)));
      final backup = (await tester.runAsync(app.backup.createBackup))!;
      final bytes = (await tester.runAsync(backup.file.readAsBytes))!;
      await app.settings.setThemeMode(ThemeMode.system);
      // Afterwards the workout is deleted for good and a routine added.
      await app.db.db.delete('workout_sessions');
      await app.routines.save(Routine(id: 'legs', name: 'Legs', createdAt: _start), const [
        RoutineExercise(id: 'l1', routineId: 'legs', exerciseId: 'seed-back-squat', targetSets: 3,
            targetReps: 5, targetWeight: 100, orderInRoutine: 0),
      ]);
      await app.history.load();
      expect(app.history.sessions, isEmpty);
      await app.db.db.delete('body_measurements');
      await app.body.load();
      await app.db.db.delete('checkins');
      await app.checkins.load();
      expect(app.checkins.forRequest('rq'), isNull);

      app.picker.next = PickedDocument(name: 'my backup.wtbackup', bytes: bytes);
      await _openBackup(tester);
      await tester.tap(find.text('Choose a backup file'));
      await _pumpUntil(tester, () => find.text('Restore this backup?').evaluate().isNotEmpty);
      await tester.pumpAndSettle();
      expect(find.textContaining('my backup.wtbackup'), findsOneWidget);
      Finder row(String label) => find.ancestor(of: find.text(label), matching: find.byType(Row)).first;
      expect(find.descendant(of: row('Workouts'), matching: find.text('1')), findsOneWidget);
      expect(find.descendant(of: row('Workouts'), matching: find.text('0')), findsOneWidget);
      expect(find.descendant(of: row('Routines'), matching: find.text('2')), findsOneWidget);
      // Measurements travel, so they have a row; counts that mean nothing to
      // a lifter (preference keys, Routines tab state, image files) don't.
      expect(find.descendant(of: row('Body measurements'), matching: find.text('1')), findsOneWidget);
      expect(find.descendant(of: row('Body measurements'), matching: find.text('0')), findsOneWidget);
      for (final hidden in ['Settings', 'Collapsed or opened sections', 'Progress photo images']) {
        expect(find.descendant(of: find.byType(GlassPanel), matching: find.text(hidden)), findsNothing,
            reason: hidden);
      }

      await tester.tap(find.widgetWithText(GlassButton, 'Replace'));
      await tester.pumpAndSettle();
      expect(find.text('Replace this phone\'s data?'), findsOneWidget);
      // The dialog's button; the Replace | Merge control is built of TextButtons too.
      await tester.tap(find.descendant(
          of: find.byType(AlertDialog), matching: find.widgetWithText(TextButton, 'Replace')));
      await _pumpUntil(tester, () => find.byType(BackupScreen).evaluate().isEmpty);
      await tester.pumpAndSettle();

      expect(find.byType(SettingsGroupScreen, skipOffstage: false), findsOneWidget);
      expect(find.textContaining('Restored the backup from'), findsOneWidget);
      expect(app.settings.themeMode, ThemeMode.light, reason: "the backup's Mode");
      expect(app.history.sessions.map((s) => s.id), ['s']);
      expect(app.routines.routines.map((r) => r.name), ['Push']);
      expect(app.body.latest(MeasurementKind.weight)?.value, 82.4,
          reason: 'Measures reads the restored rows');
      expect(app.checkins.forRequest('rq')?.id, 'ck', reason: 'the restored check-in answers its request');
      final copies = (await tester.runAsync(app.backup.safetyCopies))!;
      expect(copies, hasLength(1), reason: 'what was here before is kept');

      // The safety copy is offered next time, and brings Legs back.
      await _tapRow(tester, 'Offline backup files (.wtbackup)');
      await _pumpUntil(tester, () => find.textContaining('Before the restore of').evaluate().isNotEmpty);
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.textContaining('Before the restore of'));
      await tester.pumpAndSettle();
      await tester.tap(find.textContaining('Before the restore of'));
      await _pumpUntil(tester, () => find.text('Restore this backup?').evaluate().isNotEmpty);
      await tester.pumpAndSettle();
      expect(find.descendant(of: row('Routines'), matching: find.text('2')), findsOneWidget);
    });

    testWidgets('the Back up card names progress photos and favourites, and counts the photos',
        (tester) async {
      final app = await pumpApp(tester, seed: _seedWorkout);
      final picked = File(p.join(app.documents.path, 'picked.jpg'))..writeAsStringSync('jpeg');
      await app.progressPhotos.add([picked.path], takenAt: _start);
      await _openBackup(tester);
      expect(find.textContaining('favourites, machine photos and progress photos'), findsOneWidget);
      // Body photos go in the file: the lifter sees so before sharing it.
      expect(find.text('1 workout · 1 routine · 1 progress photo'), findsOneWidget);
    });

    for (final palette in [...AppPalettes.all, ...AppPalettes.chalk]) {
      testWidgets('${palette.name} (${palette.brightness.name}): the screen\'s text reads at '
          '4.5:1', (tester) async {
        final app = await pumpApp(tester, seed: _seedWorkout, prefs: {
          'settings.theme': palette.id,
          SettingsController.themeModeKey: palette.brightness.name,
        });
        await _openBackup(tester);
        final shown = tester.element(find.byType(BackupScreen)).palette;
        expect((shown.id, shown.brightness), (palette.id, palette.brightness));
        for (final text in [
          find.text('Back up'),
          find.textContaining('One file with everything'),
          find.text('1 workout · 1 routine'),
          find.text('No backup from this phone yet'),
          find.text('Restore'),
          find.textContaining('Replaces what'),
        ]) {
          expectReadableText(tester, text, palette);
        }
        // A file that isn't a backup: the error under Restore.
        app.picker.next = PickedDocument(name: 'x.csv', bytes: Uint8List.fromList([1, 2, 3]));
        await tester.tap(find.text('Choose a backup file'));
        await _pumpUntil(tester, () => find.byType(InlineError).evaluate().isNotEmpty);
        await tester.pumpAndSettle();
        expectReadableText(
            tester, find.descendant(of: find.byType(InlineError), matching: find.byType(Text)), palette);
      });
    }

    testWidgets('a share sheet closed without saving is no backup', (tester) async {
      final app = await pumpApp(tester, seed: _seedWorkout);
      app.sharer.outcome = ShareOutcome.dismissed;
      await _openBackup(tester);
      await tester.tap(find.text('Back up to a file'));
      await _pumpUntil(tester, () => app.sharer.shared.isNotEmpty);
      await tester.pumpAndSettle();
      expect(find.textContaining('Backed up'), findsNothing);
      expect(find.text('No backup from this phone yet'), findsOneWidget);
      expect(app.backup.lastBackupAt.value, isNull);
      expect(app.prefs.containsKey(BackupService.lastBackupKey), isFalse);

      // When the platform can't tell, it counts, said less firmly.
      app.sharer.outcome = ShareOutcome.unknown;
      await tester.tap(find.text('Back up to a file'));
      await _pumpUntil(tester, () => app.sharer.shared.length == 2);
      await tester.pumpAndSettle();
      expect(find.textContaining('handed over. Check that it was saved.'), findsOneWidget);
      expect(app.backup.lastBackupAt.value, isNotNull);
    });

    testWidgets('the summary warns that an unfinished workout will be replaced; Merge keeps it',
        (tester) async {
      final app = await pumpApp(tester, seed: _seedWorkout);
      final backup = (await tester.runAsync(app.backup.createBackup))!;
      app.picker.next = PickedDocument(
          name: 'b.wtbackup', bytes: (await tester.runAsync(backup.file.readAsBytes))!);
      await app.db.db.insert('workout_sessions', {'id': 'open', 'date': 1});
      await _openBackup(tester);
      await tester.tap(find.text('Choose a backup file'));
      await _pumpUntil(tester, () => find.text('Restore this backup?').evaluate().isNotEmpty);
      await tester.pumpAndSettle();
      const warning = 'The workout you haven\'t finished on this phone will be replaced too.';
      expect(find.text(warning, skipOffstage: false), findsOneWidget);
      await tester.tap(find.text('Merge').first);
      await tester.pumpAndSettle();
      expect(find.text(warning, skipOffstage: false), findsNothing,
          reason: 'a merge keeps it');
      expect(find.textContaining('Merge: the backup\'s workouts', skipOffstage: false),
          findsOneWidget);
    });

    testWidgets('Merge adds the backup\'s workouts and keeps this phone\'s', (tester) async {
      final app = await pumpApp(tester, seed: _seedWorkout);
      final backup = (await tester.runAsync(app.backup.createBackup))!;
      final bytes = (await tester.runAsync(backup.file.readAsBytes))!;
      // Since the backup: the workout went for good, and a new one and a
      // routine were added here.
      await app.db.db.delete('workout_sessions');
      await app.db.db.insert('workout_sessions',
          {'id': 'later', 'date': _start.millisecondsSinceEpoch + 86400000,
            'finished_at': _start.millisecondsSinceEpoch + 86400000 + 3600000});
      await app.db.db.insert('set_entries', {
        'id': 'later-1', 'session_id': 'later', 'exercise_id': 'seed-back-squat',
        'actual_reps': 5, 'actual_weight': 120, 'set_number': 1,
      });
      await app.routines.save(Routine(id: 'legs', name: 'Legs', createdAt: _start), const [
        RoutineExercise(id: 'l1', routineId: 'legs', exerciseId: 'seed-back-squat', targetSets: 3,
            targetReps: 5, targetWeight: 100, orderInRoutine: 0),
      ]);
      await app.history.load();

      app.picker.next = PickedDocument(name: 'b.wtbackup', bytes: bytes);
      await _openBackup(tester);
      await tester.tap(find.text('Choose a backup file'));
      await _pumpUntil(tester, () => find.text('Restore this backup?').evaluate().isNotEmpty);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Merge').first);
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(GlassButton, 'Merge'));
      await tester.pumpAndSettle();
      expect(find.text('Add the backup to this phone?'), findsOneWidget);
      // The dialog's button; the Replace | Merge control is built of TextButtons too.
      await tester.tap(find.descendant(
          of: find.byType(AlertDialog), matching: find.widgetWithText(TextButton, 'Merge')));
      await _pumpUntil(tester, () => find.byType(BackupScreen).evaluate().isEmpty);
      await tester.pumpAndSettle();

      expect(find.textContaining('Added 1 workout and 0 routines from the backup'), findsOneWidget);
      expect(app.history.sessions.map((s) => s.id).toSet(), {'s', 'later'});
      expect(app.routines.routines.map((r) => r.name).toSet(), {'Push', 'Legs'});
      expect((await tester.runAsync(app.backup.safetyCopies))!, hasLength(1));
    });

    /// A backup of the seeded phone; afterwards a workout is logged here
    /// that the backup lacks.
    Future<Uint8List> backupThenLogOne(WidgetTester tester, AppHarness app) async {
      final backup = (await tester.runAsync(app.backup.createBackup))!;
      final bytes = (await tester.runAsync(backup.file.readAsBytes))!;
      final ms = _start.millisecondsSinceEpoch + 86400000;
      await app.db.db.insert('workout_sessions', {'id': 'later', 'date': ms, 'finished_at': ms + 3600000});
      await app.history.load();
      return bytes;
    }

    Future<void> pickBackup(WidgetTester tester, AppHarness app, Uint8List bytes) async {
      app.picker.next = PickedDocument(name: 'b.wtbackup', bytes: bytes);
      await _openBackup(tester);
      await tester.tap(find.text('Choose a backup file'));
      await _pumpUntil(tester, () => find.text('Restore this backup?').evaluate().isNotEmpty);
      await tester.pumpAndSettle();
    }

    const lostOne = '1 workout on this phone isn\'t in this backup. Replace removes it; Merge keeps it.';

    testWidgets('Replace says which workouts only this phone has, and asks again; Merge doesn\'t',
        (tester) async {
      final app = await pumpApp(tester, seed: _seedWorkout);
      await pickBackup(tester, app, await backupThenLogOne(tester, app));
      expect(find.text(lostOne, skipOffstage: false), findsOneWidget);
      await tester.tap(find.widgetWithText(GlassButton, 'Replace'));
      await tester.pumpAndSettle();
      expect(find.descendant(of: find.byType(AlertDialog), matching: find.textContaining(lostOne)),
          findsOneWidget, reason: 'the confirm says it too');
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Merge').first);
      await tester.pumpAndSettle();
      expect(find.text(lostOne, skipOffstage: false), findsNothing, reason: 'a merge keeps it');
    });

    testWidgets('with Back up & sync on, the warning says the account brings them back',
        (tester) async {
      final app = await pumpApp(tester, seed: _seedWorkout);
      await app.account.recordConsent(bodyData: false);
      app.auth.addAccount(email: 'mona@example.com', password: 'secret123', displayName: 'Mona');
      app.auth.signInAs('mona@example.com');
      await tester.pumpAndSettle();
      expect(app.account.backupEnabled, isTrue);
      await pickBackup(tester, app, await backupThenLogOne(tester, app));
      expect(find.text('$lostOne Those already in your account come back at the next sync.',
          skipOffstage: false), findsOneWidget);
    });

    testWidgets('after a Replace, the snackbar\'s Go back opens the safety copy', (tester) async {
      final app = await pumpApp(tester, seed: _seedWorkout);
      await pickBackup(tester, app, await backupThenLogOne(tester, app));
      await tester.tap(find.widgetWithText(GlassButton, 'Replace'));
      await tester.pumpAndSettle();
      await tester.tap(find.descendant(
          of: find.byType(AlertDialog), matching: find.widgetWithText(TextButton, 'Replace')));
      await _pumpUntil(tester, () => find.byType(BackupScreen).evaluate().isEmpty);
      await tester.pumpAndSettle();
      expect(app.history.sessions.map((s) => s.id), ['s']);
      expect(find.textContaining('Restored the backup from'), findsOneWidget);

      await tester.tap(find.widgetWithText(SnackBarAction, 'Go back'));
      await _pumpUntil(tester, () => find.text('Restore this backup?').evaluate().isNotEmpty);
      await tester.pumpAndSettle();
      Finder row(String label) => find.ancestor(of: find.text(label), matching: find.byType(Row)).first;
      expect(find.descendant(of: row('Workouts'), matching: find.text('2')), findsOneWidget,
          reason: 'the copy holds the workout logged since');
    });

    testWidgets('an empty phone: Restore first, nothing to back up, and no Replace | Merge or confirm',
        (tester) async {
      final app = await pumpApp(tester);
      final old = await _backupOfOneThenEmpty(tester, app);
      app.picker.next = PickedDocument(name: 'b.wtbackup', bytes: old);
      await _openBackup(tester);
      // Once the phone's counts are read.
      await _pumpUntil(tester, () => find.text(kRestorePrompt).evaluate().isNotEmpty);
      await tester.pumpAndSettle();
      expect(find.text(kRestorePrompt), findsOneWidget, reason: 'the title');
      expect(find.widgetWithText(PrimaryButton, 'Choose a backup file'), findsOneWidget);
      expect(find.text('Nothing to back up yet'), findsOneWidget);
      expect(tester.widget<GlassButton>(find.widgetWithText(GlassButton, 'Back up to a file')).onPressed,
          isNull);
      await tester.tap(find.text('Choose a backup file'));
      await _pumpUntil(tester, () => find.text('Restore this backup?').evaluate().isNotEmpty);
      await tester.pumpAndSettle();
      expect(find.text('This phone has nothing yet, so it becomes the backup.'), findsOneWidget);
      expect(find.text('Merge'), findsNothing);
      await tester.tap(find.widgetWithText(GlassButton, 'Restore'));
      await _pumpUntil(tester, () => find.byType(BackupScreen).evaluate().isEmpty);
      await tester.pumpAndSettle();
      expect(app.history.sessions.map((s) => s.id), ['s'], reason: 'restored, with no dialog');
      expect((await tester.runAsync(app.backup.safetyCopies))!, hasLength(1), reason: 'still saved first');
    });

    testWidgets('from Welcome at 200% on 360 × 640, Choose a backup file is the main button, in view',
        (tester) async {
      tester.platformDispatcher.textScaleFactorTestValue = 2.0;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await pumpApp(tester, onboarded: false, size: const Size(360, 640));
      await tester.ensureVisible(find.text(kHaveAccountLabel));
      await tester.pumpAndSettle();
      await tester.tap(find.text(kHaveAccountLabel));
      await tester.pumpAndSettle();
      await tester.tap(find.text('From a backup file'));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pumpAndSettle();
      expect(find.widgetWithText(PrimaryButton, 'Choose a backup file').hitTestable(), findsOneWidget);
    });

    testWidgets('a phone with only a weigh-in can back up, and its restore asks first', (tester) async {
      final app = await pumpApp(tester);
      final old = await _backupOfOneThenEmpty(tester, app);
      await app.body.add(kind: MeasurementKind.weight, value: 82.4, measuredAt: _start);
      app.picker.next = PickedDocument(name: 'b.wtbackup', bytes: old);
      await _openBackup(tester);
      expect(find.text('Back up and restore'), findsOneWidget);
      expect(find.widgetWithText(PrimaryButton, 'Back up to a file'), findsOneWidget);
      await tester.tap(find.text('Choose a backup file'));
      await _pumpUntil(tester, () => find.text('Restore this backup?').evaluate().isNotEmpty);
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(GlassButton, 'Replace'));
      await tester.pumpAndSettle();
      expect(find.text('Replace this phone\'s data?'), findsOneWidget);
    });

    testWidgets('weekly copies are listed and open like a backup', (tester) async {
      final app = await pumpApp(tester, seed: _seedWorkout);
      expect(await tester.runAsync(app.backup.writeWeeklyCopyIfDue), isNotNull);
      await _openBackup(tester);
      await _pumpUntil(tester,
          () => find.text('Weekly copies on this phone', skipOffstage: false).evaluate().isNotEmpty);
      await tester.scrollUntilVisible(find.text('Weekly copies on this phone'), 200,
          scrollable: find.byType(Scrollable).first);
      final copy = find.textContaining('Copy of ');
      expect(copy, findsOneWidget);
      await tester.tap(copy);
      await _pumpUntil(tester, () => find.text('Restore this backup?').evaluate().isNotEmpty);
    });

    testWidgets('a file that isn\'t a backup is explained and changes nothing', (tester) async {
      final app = await pumpApp(tester, seed: _seedWorkout);
      app.picker.next =
          PickedDocument(name: 'strong.csv', bytes: Uint8List.fromList(utf8.encode('Date,Workout Name\n')));
      await _openBackup(tester);
      await tester.tap(find.text('Choose a backup file'));
      await _pumpUntil(tester, () => find.byType(InlineError).evaluate().isNotEmpty);
      await tester.pumpAndSettle();
      expect(find.textContaining('This file isn\'t an AGAIN backup.'), findsOneWidget);
      expect(find.text('Back up and restore'), findsOneWidget, reason: 'still the start page');
      expect(app.history.sessions, hasLength(1));
      expect((await tester.runAsync(app.backup.safetyCopies))!, isEmpty);
    });

    testWidgets('a Strong export chosen here says so, and opens the import on it', (tester) async {
      final app = await pumpApp(tester, seed: _seedWorkout);
      app.picker.next = PickedDocument(
          name: 'strong.csv',
          bytes: Uint8List.fromList(utf8.encode('Date,Workout Name,Exercise Name,Set Order,Weight,Reps\n'
              '2024-01-15 07:05:12,Legs,Squat (Barbell),1,100,5\n')));
      await _openBackup(tester);
      await tester.tap(find.text('Choose a backup file'));
      await _pumpUntil(tester, () => find.byType(InlineError).evaluate().isNotEmpty);
      await tester.pumpAndSettle();
      expect(find.text('This is a workout export, not a backup.'), findsOneWidget);
      await _tapRow(tester, 'Import it');
      expect(find.byType(BackupScreen), findsNothing, reason: 'the import in its place');
      expect(find.text('Strong export'), findsOneWidget, reason: 'read at once, no second pick');
      expect(app.picker.picks, 1);
    });

    testWidgets('the screen and the summary fit a 360 dp phone at text scale 1.3', (tester) async {
      tester.platformDispatcher.textScaleFactorTestValue = 1.3;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final app = await pumpApp(tester, size: const Size(360, 640), seed: _seedWorkout);
      final backup = (await tester.runAsync(app.backup.createBackup))!;
      app.picker.next = PickedDocument(
          name: 'workout_tracker_2026-01-05.wtbackup',
          bytes: (await tester.runAsync(backup.file.readAsBytes))!);
      await app.db.db.insert('workout_sessions', {'id': 'open', 'date': 1});
      await _openBackup(tester);
      await tester.ensureVisible(find.text('Choose a backup file'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Choose a backup file'));
      await _pumpUntil(tester, () => find.text('Restore this backup?').evaluate().isNotEmpty);
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
          find.textContaining('haven\'t finished on this phone will be replaced'), 100,
          scrollable: find.byType(Scrollable).first);
      // Back returns to the start page, not to Settings.
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.text('Back up to a file'), findsOneWidget);
      // A RenderFlex overflow would have failed the test by now.
    });

    final platforms = TargetPlatformVariant({TargetPlatform.android, TargetPlatform.iOS});
    // Straight from the tabs: at 200% Settings' rows are far down its list.
    Future<void> openFromShell(WidgetTester tester) async {
      unawaited(openBackupScreen(tester.element(find.byType(MainShell))));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pumpAndSettle();
    }

    Future<AppHarness> openPreview(WidgetTester tester, {Size size = phoneSize}) async {
      final app = await pumpApp(tester, size: size, seed: _seedWorkout);
      final backup = (await tester.runAsync(app.backup.createBackup))!;
      app.picker.next =
          PickedDocument(name: 'b.wtbackup', bytes: (await tester.runAsync(backup.file.readAsBytes))!);
      await openFromShell(tester);
      // Built only once scrolled near: at 200% it is far down a lazy list.
      await tester.scrollUntilVisible(find.text('Choose a backup file'), 200,
          scrollable: find.byType(Scrollable).first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Choose a backup file'));
      await _pumpUntil(tester, () => find.text('Restore this backup?').evaluate().isNotEmpty);
      await tester.pumpAndSettle();
      return app;
    }

    for (final width in [360.0, 320.0]) {
      testWidgets('at 200% on a ${width.toInt()} dp phone the bar\'s buttons stack, labels whole',
          (tester) async {
        tester.platformDispatcher.textScaleFactorTestValue = 2.0;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        await openPreview(tester, size: Size(width, 640));
        // Ellipsis is no RenderFlex overflow: the labels themselves are read.
        for (final label in ['Another file', 'Replace']) {
          final text = find.descendant(of: find.byType(GlassButton), matching: find.text(label));
          expect(tester.renderObject<RenderParagraph>(text).didExceedMaxLines, isFalse, reason: label);
        }
      }, variant: platforms);
    }

    testWidgets('a restore that fails says so above its button, in view', (tester) async {
      final app = await openPreview(tester);
      app.backup.addStep('fail', () async => throw StateError('no'), beforeRestore: true);
      await tester.tap(find.widgetWithText(GlassButton, 'Replace'));
      await tester.pumpAndSettle();
      // The dialog's button (a CupertinoAlertDialog's on iOS), over the control.
      await tester.tap(find.text('Replace').last);
      await _pumpUntil(tester, () => find.byType(InlineError).evaluate().isNotEmpty);
      await tester.pumpAndSettle();
      expect(find.text('Restore this backup?'), findsOneWidget, reason: 'still the preview');
      expect(find.byType(InlineError).hitTestable(), findsOneWidget);
      expect(find.text('Couldn\'t restore the backup. Nothing on this phone was changed.'), findsOneWidget);
    }, variant: platforms);

    testWidgets('at 200%, a refused file\'s error is scrolled into view', (tester) async {
      tester.platformDispatcher.textScaleFactorTestValue = 2.0;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final app = await pumpApp(tester, size: const Size(360, 640), seed: _seedWorkout);
      app.picker.next = PickedDocument(name: 'x.csv', bytes: Uint8List.fromList([1, 2, 3]));
      await openFromShell(tester);
      // Built only once scrolled near: at 200% it is far down a lazy list.
      await tester.scrollUntilVisible(find.text('Choose a backup file'), 200,
          scrollable: find.byType(Scrollable).first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Choose a backup file'));
      await _pumpUntil(tester, () => find.byType(InlineError).evaluate().isNotEmpty);
      await tester.pumpAndSettle();
      expect(find.byType(InlineError).hitTestable(), findsOneWidget);
    });
  });

  group('Home backup nudge', () {
    Future<void> seedWorkouts(Database db, int n) async {
      for (var i = 0; i < n; i++) {
        final ms = _start.millisecondsSinceEpoch - i * 86400000;
        await db.insert('workout_sessions',
            {'id': 'w$i', 'date': ms, 'finished_at': ms + 3600000, 'duration_seconds': 3600});
        await db.insert('set_entries', {
          'id': 'w$i-1', 'session_id': 'w$i', 'exercise_id': 'seed-back-squat',
          'actual_reps': 5, 'actual_weight': 100, 'set_number': 1,
        });
      }
    }

    testWidgets('with 10 workouts and no backup, Home suggests one; Not now hides it',
        (tester) async {
      final app = await pumpApp(tester, seed: (db) => seedWorkouts(db, 10));
      expect(find.text('Back up your workouts'), findsOneWidget);
      expect(find.textContaining('10 workouts live only on this phone'), findsOneWidget);
      await tester.tap(find.byTooltip('Not now'));
      await tester.pumpAndSettle();
      expect(find.text('Back up your workouts'), findsNothing);
      expect(app.prefs.getInt(BackupService.nudgeDismissedKey), isNotNull);
    });

    testWidgets('Back up opens the backup screen, and a backup ends the nudge', (tester) async {
      final app = await pumpApp(tester, seed: (db) => seedWorkouts(db, 12));
      await tester.tap(find.widgetWithText(GlassButton, 'Back up'));
      await tester.pumpAndSettle();
      expect(find.byType(BackupScreen), findsOneWidget);
      await tester.tap(find.text('Back up to a file'));
      await _pumpUntil(tester, () => app.sharer.shared.isNotEmpty);
      await tester.pumpAndSettle();
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.text('Back up your workouts'), findsNothing);
    });

    testWidgets("it goes through P3's NudgeQueue: once shown it is the day's one nudge",
        (tester) async {
      final app = await pumpApp(tester, seed: (db) => seedWorkouts(db, 10));
      expect(find.text('Back up your workouts'), findsOneWidget);
      await tester.pump();
      expect(app.prefs.getString(NudgeQueue.kLastShown), 'backup@home');
      expect(NudgeQueue.shownToday(app.prefs, DateTime.now()), isTrue,
          reason: "so Pro's unasked-for tile waits for tomorrow");
    });

    testWidgets('with another nudge shown today, the backup card waits for another day',
        (tester) async {
      await pumpApp(tester, seed: (db) => seedWorkouts(db, 10), prefs: {
        NudgeQueue.kLastShownDay: NudgeQueue.dayKey(DateTime.now()),
        NudgeQueue.kLastShown: 'rating@workoutSummary',
      });
      expect(find.text('Back up your workouts'), findsNothing);
    });

    testWidgets("after Pro's unasked-for tile today, the backup card waits too", (tester) async {
      await pumpApp(tester,
          seed: (db) => seedWorkouts(db, 10),
          prefs: {UpsellPolicy.kLastShownDay: NudgeQueue.dayKey(DateTime.now())});
      expect(find.text('Back up your workouts'), findsNothing);
    });

    /// On an empty phone, a copy of 12 workouts made by [copy] (the workouts
    /// then gone from this phone again), restored from Back up and restore
    /// by [open]; then back on Home.
    Future<void> restoreTwelve(WidgetTester tester, AppHarness app,
        {required Future<File> Function() copy, required Future<void> Function() open}) async {
      await seedWorkouts(app.db.db, 12);
      await tester.runAsync(copy);
      await app.db.db.delete('set_entries');
      await app.db.db.delete('workout_sessions');
      await _openBackup(tester);
      await open();
      await _pumpUntil(tester, () => find.text('Restore this backup?').evaluate().isNotEmpty);
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(GlassButton, 'Restore'));
      await _pumpUntil(tester, () => find.byType(BackupScreen).evaluate().isEmpty);
      await leaveSettings(tester);
      expect(app.history.sessions, hasLength(12));
    }

    testWidgets('restoring a picked file leaves Home without the card: its workouts are in it',
        (tester) async {
      final app = await pumpApp(tester);
      await restoreTwelve(tester, app, copy: () async {
        final backup = await app.backup.createBackup();
        app.picker.next = PickedDocument(name: 'b.wtbackup', bytes: await backup.file.readAsBytes());
        return backup.file;
      }, open: () => tester.tap(find.text('Choose a backup file')));
      expect(find.text('Back up your workouts'), findsNothing);
      expect(app.prefs.getString(NudgeQueue.kLastShown), isNull, reason: "the day's slot is still free");
      expect(app.backup.lastBackupAt.value, isNull, reason: 'this phone made no file');
    });

    testWidgets("restoring a weekly copy still shows it: that copy stays on this phone", (tester) async {
      final app = await pumpApp(tester);
      await restoreTwelve(tester, app, copy: () async => (await app.backup.writeWeeklyCopyIfDue())!,
          open: () async {
        await _pumpUntil(tester,
            () => find.text('Weekly copies on this phone', skipOffstage: false).evaluate().isNotEmpty);
        await tester.scrollUntilVisible(find.textContaining('Copy of '), 200,
            scrollable: find.byType(Scrollable).first);
        await tester.tap(find.textContaining('Copy of '));
      });
      expect(find.text('Back up your workouts'), findsOneWidget);
    });

    testWidgets("with Back up & sync working, Home doesn't say they live only on this phone",
        (tester) async {
      final app = await pumpApp(tester, seed: (db) => seedWorkouts(db, 10));
      expect(find.text('Back up your workouts'), findsOneWidget);
      await app.account.recordConsent(bodyData: false);
      app.auth.addAccount(email: 'mona@example.com', password: 'secret123', displayName: 'Mona');
      app.auth.signInAs('mona@example.com');
      await tester.pumpAndSettle();
      expect(app.sync.lastSyncedAt, isNotNull);
      expect(find.text('Back up your workouts'), findsNothing);
    });

    testWidgets('fewer than 10 workouts: no nudge', (tester) async {
      await pumpApp(tester, seed: (db) => seedWorkouts(db, 9));
      expect(find.text('Back up your workouts'), findsNothing);
    });
  });

  group('Routine sharing', () {
    Future<void> openRoutines(WidgetTester tester) async {
      Navigator.of(tester.element(find.byType(MainShell)))
          .push(MaterialPageRoute<void>(builder: (_) => const Scaffold(body: RoutinesScreen())));
      await tester.pumpAndSettle();
    }

    testWidgets('a routine goes out as a message, with weights only when asked', (tester) async {
      final app = await pumpApp(tester, seed: _seedWorkout);
      await openRoutines(tester);
      await tester.tap(find.byTooltip('More'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Share'));
      await tester.pumpAndSettle();
      expect(find.text('Share Push'), findsOneWidget);
      expect(find.text('1. Barbell Bench Press: 3 × 5, rest 1:30'), findsOneWidget);

      await tester.tap(find.text('Share as a message'));
      await tester.pumpAndSettle();
      final text = app.sharer.sharedText.single;
      expect(text, startsWith('Push\n1. Barbell Bench Press: 3 × 5, rest 1:30\n'));
      expect(SharedRoutine.decode(text).exercises.single.weightKg, isNull);

      await tester.tap(find.text('Include my weights'));
      await tester.pumpAndSettle();
      expect(find.text('1. Barbell Bench Press: 3 × 5 at 100 kg, rest 1:30'), findsOneWidget);
      await tester.tap(find.text('Share as a message'));
      await tester.pumpAndSettle();
      expect(SharedRoutine.decode(app.sharer.sharedText.last).exercises.single.weightKg, 100);

      await tester.tap(find.text('As a file'));
      await _pumpUntil(tester, () => app.sharer.shared.isNotEmpty);
      final (path, bytes, mime) = app.sharer.shared.single;
      expect(p.basename(path), 'Push.wtroutine');
      expect(mime, SharedRoutine.mimeType);
      expect(SharedRoutine.decode(utf8.decode(bytes)).name, 'Push');
    });

    testWidgets('a pasted routine is previewed and added, its new exercise created',
        (tester) async {
      final app = await pumpApp(tester);
      final message = const SharedRoutine(name: 'Back Day', exercises: [
        SharedExercise(exerciseId: 'seed-lat-pulldown', name: 'Lat Pulldown', muscleGroup: 'Back',
            equipment: 'Cable', sets: 3, reps: 10),
        SharedExercise(exerciseId: 'someone-elses-id', name: 'Meadows Row', muscleGroup: 'Back',
            equipment: 'Barbell', sets: 3, reps: 8, repsMax: 12),
      ]).encodeText(app.settings.unit);

      await _openSettings(tester);
      await _tapRow(tester, 'Add a shared routine');
      expect(tester.widget<PrimaryButton>(find.widgetWithText(PrimaryButton, 'Add routine')).onPressed,
          isNull);
      await tester.enterText(find.widgetWithText(TextField, 'Shared routine'), message);
      await tester.pumpAndSettle();
      expect(find.text('Back Day'), findsOneWidget);
      expect(find.text('2 exercises · 1 new exercise to add'), findsOneWidget);
      expect(find.textContaining('On this phone · 3 × 10'), findsOneWidget);
      expect(find.textContaining('New exercise · 3 × 8–12'), findsOneWidget);
      await tester.ensureVisible(find.text('Add routine'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Add routine'));
      await tester.pumpAndSettle();

      expect(find.text('Added Back Day to your routines.'), findsOneWidget);
      final routine = app.routines.routines.single;
      final items = app.routines.itemsFor(routine.id);
      expect(items.first.exerciseId, 'seed-lat-pulldown');
      final meadows = app.library.find(items.last.exerciseId)!;
      expect([meadows.name, meadows.isCustom], ['Meadows Row', true]);
      expect(items.last.targetRepsLabel, '8–12');
    });

    // F70: an AI's days share their unknown names; one pick covers them all,
    // and Add then makes no custom exercise for it.
    testWidgets('two routines that use one close name: picked once, no custom exercise is made',
        (tester) async {
      final app = await pumpApp(tester);
      const curl = SharedExercise(name: 'Curl', muscleGroup: 'Biceps', equipment: 'Dumbbell', sets: 3, reps: 10);
      final message = SharedRoutine.encodeFolderText('Arms', const [
        SharedRoutine(name: 'Arms A', folder: 'Arms', exercises: [curl]),
        SharedRoutine(name: 'Arms B', folder: 'Arms', exercises: [curl]),
      ], app.settings.unit);
      final customs = app.library.all.where((e) => e.isCustom).length;

      await _openSettings(tester);
      await _tapRow(tester, 'Add a shared routine');
      await tester.enterText(find.widgetWithText(TextField, 'Shared routine'), message);
      await tester.pumpAndSettle();
      expect(find.text('New exercises'), findsOneWidget);
      expect(find.text('Closest: Dumbbell Bicep Curl'), findsOneWidget, reason: 'one row for both routines');
      await _tapRow(tester, 'Curl');
      expect(find.text('Use instead of Curl'), findsOneWidget);
      expect(find.text('Keep as a new exercise'), findsOneWidget);
      await tester.tap(find.text('Dumbbell Bicep Curl').last);
      await tester.pumpAndSettle();
      expect(find.text('Instead of Curl'), findsOneWidget);
      await _tapRow(tester, 'Add 2 routines');

      expect(app.library.all.where((e) => e.isCustom), hasLength(customs));
      expect([for (final r in app.routines.routines) ...app.routines.itemsFor(r.id).map((i) => i.exerciseId)],
          ['seed-bicep-curl', 'seed-bicep-curl']);
    });

    // F70: a pick is remembered, as a reviewed workout import's is: the next
    // paste of that name is matched with no review, and can still be made new.
    testWidgets('a name picked once is matched by itself the next time', (tester) async {
      final app = await pumpApp(tester);
      const curl = SharedExercise(name: 'Curl', muscleGroup: 'Biceps', equipment: 'Dumbbell', sets: 3, reps: 10);
      String message(String name) =>
          SharedRoutine(name: name, exercises: const [curl]).encodeText(app.settings.unit);
      final customs = app.library.all.where((e) => e.isCustom).length;
      List<String> exercisesOf(String routine) => [
            for (final i in app.routines.itemsFor(app.routines.routines.singleWhere((r) => r.name == routine).id))
              i.exerciseId,
          ];
      Future<void> paste(String name) async {
        await _tapRow(tester, 'Add a shared routine');
        await tester.enterText(find.widgetWithText(TextField, 'Shared routine'), message(name));
        await tester.pumpAndSettle();
      }

      await _openSettings(tester);
      await paste('Arms A');
      await _tapRow(tester, 'Curl');
      await tester.tap(find.text('Dumbbell Bicep Curl').last);
      await tester.pumpAndSettle();
      await _tapRow(tester, 'Add routine');
      expect(await app.db.db.query('exercise_aliases'), [
        {'source': 'routine_share', 'external_name': 'Curl', 'exercise_id': 'seed-bicep-curl'},
      ]);

      await paste('Arms B');
      expect(find.textContaining('Instead of Curl'), findsOneWidget, reason: 'the pick again, unasked');
      expect(find.text('Dumbbell Bicep Curl'), findsOneWidget);
      await _tapRow(tester, 'Add routine');
      expect(exercisesOf('Arms B'), ['seed-bicep-curl']);
      expect(app.library.all.where((e) => e.isCustom), hasLength(customs));

      // Made new again: the name now means the new one.
      await paste('Arms C');
      await _tapRow(tester, 'Dumbbell Bicep Curl');
      await tester.tap(find.text('Keep as a new exercise'));
      await tester.pumpAndSettle();
      await _tapRow(tester, 'Add routine');
      final made = app.library.all.singleWhere((e) => e.isCustom && e.name == 'Curl');
      expect(exercisesOf('Arms C'), [made.id]);
      expect((await app.db.db.query('exercise_aliases')).single['exercise_id'], made.id);
    });

    testWidgets('a .wtroutine file is added through Choose a file', (tester) async {
      final app = await pumpApp(tester);
      const shared = SharedRoutine(name: 'Back Day', exercises: [
        SharedExercise(exerciseId: 'seed-lat-pulldown', name: 'Lat Pulldown', muscleGroup: 'Back',
            equipment: 'Cable', sets: 3, reps: 10),
      ]);
      app.picker.next = PickedDocument(
          name: 'Back Day.wtroutine', bytes: Uint8List.fromList(shared.encodeFile()));
      await _openSettings(tester);
      await _tapRow(tester, 'Add a shared routine');
      await _tapRow(tester, 'Choose a file');
      expect(app.picker.picks, 1);
      expect(find.text('Back Day'), findsOneWidget);
      await tester.ensureVisible(find.text('Add routine'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Add routine'));
      await tester.pumpAndSettle();
      expect(find.text('Added Back Day to your routines.'), findsOneWidget);
      expect(app.routines.itemsFor(app.routines.routines.single.id).single.exerciseId,
          'seed-lat-pulldown');

      // A file that isn't text, or isn't a routine, says so.
      app.picker.next = PickedDocument(name: 'photo.jpg', bytes: Uint8List.fromList([0xff, 0xd8, 0xff]));
      await _tapRow(tester, 'Add a shared routine');
      await _tapRow(tester, 'Choose a file');
      expect(find.text('This file isn\'t a shared routine.'), findsOneWidget);
    });

    testWidgets('a routine shared nowhere (sheet closed) doesn\'t say Shared', (tester) async {
      final app = await pumpApp(tester, seed: _seedWorkout);
      app.sharer.outcome = ShareOutcome.dismissed;
      await openRoutines(tester);
      await tester.tap(find.byTooltip('More'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Share'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Share as a message'));
      await tester.pumpAndSettle();
      expect(app.sharer.sharedText, hasLength(1));
      expect(find.text('Shared.'), findsNothing);
    });

    testWidgets('pasting something else says why', (tester) async {
      await pumpApp(tester);
      await _openSettings(tester);
      await _tapRow(tester, 'Add a shared routine');
      await tester.enterText(find.widgetWithText(TextField, 'Shared routine'), 'see you at the gym');
      await tester.pumpAndSettle();
      expect(find.textContaining('No shared routine here.'), findsOneWidget);
    });
  });

  group('Exercise merge', () {
    Future<void> openExercise(WidgetTester tester, String name) async {
      Navigator.of(tester.element(find.byType(MainShell)))
          .push(MaterialPageRoute<void>(builder: (_) => const ExerciseLibraryScreen()));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).first, name);
      await tester.pump();
      await tester.tap(find.text(name).last);
      await tester.pumpAndSettle();
    }

    testWidgets('a custom exercise merges into the one picked, history and all', (tester) async {
      final app = await pumpApp(tester, seed: (db) => _seedWorkout(db, custom: true));
      await openExercise(tester, 'Meadows Row');
      await tester.tap(find.byTooltip('More for Meadows Row'));
      await tester.pumpAndSettle();
      await _tapRow(tester, 'Merge into…');
      expect(find.text('Merge Meadows Row into…'), findsOneWidget);
      await tester.enterText(find.widgetWithText(TextField, 'Search the library'), 'seated row');
      await tester.pumpAndSettle();
      await tester.tap(find.text('Seated Cable Row').last);
      await tester.pumpAndSettle();
      expect(find.text('Merge into Seated Cable Row?'), findsOneWidget);
      expect(find.textContaining('Everything that uses Meadows Row (1 workout) moves to Seated Cable Row'),
          findsOneWidget);
      await tester.tap(find.widgetWithText(TextButton, 'Merge'));
      await tester.pumpAndSettle();

      expect(find.text('Merged Meadows Row into Seated Cable Row.'), findsOneWidget);
      expect(find.byTooltip('More for Meadows Row'), findsNothing,
          reason: 'the details sheet closed');
      expect(app.library.find('meadows'), isNull);
      expect(app.history.setsFor('s').map((e) => e.exerciseId),
          containsAll(['seed-bench-press', 'seed-seated-cable-row']));
    });

    testWidgets('the merge search sits above the closest names, which give way to its results', (tester) async {
      await pumpApp(tester, seed: (db) => _seedWorkout(db, custom: true));
      await openExercise(tester, 'Meadows Row');
      await tester.tap(find.byTooltip('More for Meadows Row'));
      await tester.pumpAndSettle();
      await _tapRow(tester, 'Merge into…');
      final field = find.widgetWithText(TextField, 'Search the library');
      expect(tester.widget<TextField>(field).autofocus, isFalse, reason: 'the keyboard would cover the names');
      expect(tester.getTopLeft(field).dy, lessThan(tester.getTopLeft(find.text('Closest names')).dy));

      await tester.enterText(field, 'bench');
      await tester.pumpAndSettle();
      expect(find.text('Closest names'), findsNothing);
      final result = find.text('Barbell Bench Press');
      expect(result, findsOneWidget);
      expect(tester.getTopLeft(result).dy, greaterThan(tester.getTopLeft(field).dy));

      await tester.tap(find.byTooltip('Clear'));
      await tester.pumpAndSettle();
      expect(find.text('Closest names'), findsOneWidget);
    });

    testWidgets('in a workout, a custom exercise can\'t be merged or deleted', (tester) async {
      final s = await pumpSession(
        tester,
        seed: (db) => db.insert('exercises', {
          'id': 'meadows', 'name': 'Meadows Row', 'muscle_group': 'Back',
          'equipment_type': 'Barbell', 'is_custom': 1,
        }),
        items: const [
          RoutineExercise(id: 'i', routineId: 'routine-legs', exerciseId: 'meadows', targetSets: 3,
              targetReps: 8, targetWeight: 40, orderInRoutine: 0),
        ],
      );
      expect(s.controller.exercises.single.exercise.id, 'meadows');
      await tester.tap(find.byType(ExerciseThumb).first);
      await tester.pumpAndSettle();
      expect(find.textContaining('Merge or delete it after your workout.'), findsOneWidget);
      await tester.tap(find.byTooltip('More for Meadows Row'));
      await tester.pumpAndSettle();
      expect(find.text('Edit…'), findsOneWidget);
      expect(find.text('Hide from library'), findsOneWidget);
      expect(find.text('Merge into…'), findsNothing);
      expect(find.text('Delete'), findsNothing);
    });

    testWidgets('in the routine builder, a custom exercise can\'t be merged or deleted',
        (tester) async {
      // Its cards hold the exercise's id until saved: a merge or delete from
      // there would leave an invisible card that can't be saved.
      final app = await pumpApp(tester, seed: (db) => db.insert('exercises', {
            'id': 'meadows', 'name': 'Meadows Row', 'muscle_group': 'Back',
            'equipment_type': 'Barbell', 'is_custom': 1,
          }));
      final routine = Routine(id: 'r', name: 'Back', createdAt: DateTime(2026));
      await app.routines.save(routine, const [
        RoutineExercise(id: 'i', routineId: 'r', exerciseId: 'meadows', targetSets: 3,
            targetReps: 8, targetWeight: 40, orderInRoutine: 0),
      ]);
      unawaited(openRoutineBuilder(tester.element(find.byType(MainShell)), routine: routine));
      await tester.pumpAndSettle();
      await tester.tap(find.byType(ExerciseThumb).first);
      await tester.pumpAndSettle();
      expect(find.textContaining('outside the routine editor'), findsOneWidget);
      await tester.tap(find.byTooltip('More for Meadows Row'));
      await tester.pumpAndSettle();
      expect(find.text('Edit…'), findsOneWidget);
      expect(find.text('Merge into…'), findsNothing);
      expect(find.text('Delete'), findsNothing);
    });
  });
}
