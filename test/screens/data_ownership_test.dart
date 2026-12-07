import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/services/cloud/auth_service.dart' show AuthErrorCode;
import 'package:workout_tracker/screens/account_screen.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:workout_tracker/config/app_info.dart';
import 'package:workout_tracker/l10n/l10n.dart';
import 'package:workout_tracker/screens/backup_screen.dart';
import 'package:workout_tracker/screens/exercise_library_screen.dart';
import 'package:workout_tracker/screens/main_shell.dart';
import 'package:workout_tracker/screens/recently_deleted_screen.dart';
import 'package:workout_tracker/screens/routine_builder_screen.dart';
import 'package:workout_tracker/screens/settings_screen.dart';
import 'package:workout_tracker/screens/welcome_screen.dart';
import 'package:workout_tracker/services/export/workout_csv.dart';
import 'package:workout_tracker/services/file_sharer.dart';
import 'package:workout_tracker/services/health_exporter.dart';
import 'package:workout_tracker/services/photo_service.dart';
import 'package:workout_tracker/state/account_controller.dart';
import 'package:workout_tracker/state/settings_controller.dart';
import 'package:workout_tracker/theme/layout.dart';
import 'package:workout_tracker/utils/csv.dart';
import 'package:workout_tracker/utils/validators.dart';
import 'package:workout_tracker/widgets/buttons.dart';
import 'package:workout_tracker/widgets/settings_primitives.dart';
import 'package:workout_tracker/widgets/undo_snack.dart';
import 'package:workout_tracker/widgets/history_calendar.dart';
import 'package:workout_tracker/widgets/session_tile.dart'
    show showSessionDetail;

import '../support/fonts.dart';
import '../support/harness.dart';
import '../support/navigation.dart';

final _start = DateTime(2026, 1, 5, 18);

/// A finished workout of the "Push" routine with [sets] bench sets (100 kg
/// × 5), and, with [custom], a custom exercise "Meadows Row" with one set of
/// its own.
Future<void> _seedWorkout(Database db, {int sets = 2, bool custom = false}) async {
  final ms = _start.millisecondsSinceEpoch;
  await db.insert('routines', {'id': 'push', 'name': 'Push', 'created_at': ms});
  await db.insert('workout_sessions', {
    'id': 's', 'date': ms, 'duration_seconds': 3600, 'finished_at': ms + 3600000, 'name': 'Push',
    'routine_id': 'push',
  });
  for (var n = 1; n <= sets; n++) {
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

/// Settings › Backup & data (`support/navigation.dart`).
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
  for (var i = 0; i < 200 && !done(); i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 5)));
    await tester.pump(const Duration(milliseconds: 16));
  }
  expect(done(), isTrue, reason: 'timed out');
}

void main() {
  setUpAll(loadAppFonts);

  group('Export', () {
    testWidgets('Settings › Data exports the Strong format to the share sheet', (tester) async {
      final app = await pumpApp(tester, seed: _seedWorkout);
      await _openSettings(tester);
      await _tapRow(tester, 'Export workouts (CSV)');
      expect(find.text('1 finished workout will be exported.'), findsOneWidget);

      await tester.tap(find.text('Strong-compatible'));
      await tester.pump();
      expect(find.textContaining('Strong, Hevy and most other apps import'), findsOneWidget);
      await tester.tap(find.text('Export CSV'));
      await _pumpUntil(tester, () => app.sharer.shared.isNotEmpty);
      await tester.pumpAndSettle();

      final (path, bytes, mime) = app.sharer.shared.single;
      expect(p.basename(path), startsWith('workout_tracker_strong_'));
      expect(mime, 'text/csv');
      expect(bytes.take(3), [0xEF, 0xBB, 0xBF]);
      final rows = Csv.decode(utf8.decode(bytes.sublist(3)));
      expect(rows.first, WorkoutCsv.strongHeader);
      expect(rows.skip(1).map((r) => '${r[1]} ${r[3]} ${r[4]} ${r[5]}x${r[6]}'),
          ['Push Barbell Bench Press 1 100x5', 'Push Barbell Bench Press 2 100x5']);
      expect(find.text('Export workouts'), findsNothing, reason: 'the sheet closed');
      expect(find.text('Exported 1 workout, 2 rows.'), findsOneWidget);
    });

    testWidgets('a share sheet closed without sharing keeps the export sheet open',
        (tester) async {
      final app = await pumpApp(tester, seed: _seedWorkout);
      app.sharer.outcome = ShareOutcome.dismissed;
      await _openSettings(tester);
      await _tapRow(tester, 'Export workouts (CSV)');
      await tester.tap(find.text('Export CSV'));
      await _pumpUntil(tester, () => app.sharer.shared.isNotEmpty);
      await tester.pumpAndSettle();
      expect(find.text('Export workouts'), findsOneWidget, reason: 'still open, to try again');
      expect(find.textContaining('Exported'), findsNothing);
      final button = tester.widget<PrimaryButton>(find.widgetWithText(PrimaryButton, 'Export CSV'));
      expect((button.onPressed != null, button.loading), (true, false));
    });

    testWidgets('with nothing finished there is nothing to export', (tester) async {
      await pumpApp(tester);
      await _openSettings(tester);
      await _tapRow(tester, 'Export workouts (CSV)');
      expect(find.text('Nothing to export yet: finish a workout first.'), findsOneWidget);
      final button = tester.widget<PrimaryButton>(find.widgetWithText(PrimaryButton, 'Export CSV'));
      expect(button.onPressed, isNull);
    });

    testWidgets('a failed share says so in the sheet', (tester) async {
      final app = await pumpApp(tester, seed: _seedWorkout);
      app.sharer.error = const FileSystemException('no space');
      await _openSettings(tester);
      await _tapRow(tester, 'Export workouts (CSV)');
      await tester.tap(find.text('Export CSV'));
      await _pumpUntil(tester,
          () => find.text('Couldn\'t export your workouts. Try again.').evaluate().isNotEmpty);
      expect(find.text('Export workouts'), findsOneWidget, reason: 'the sheet stays open');
    });

    testWidgets('on a tablet the sheet is form width, centred', (tester) async {
      await pumpApp(tester, seed: _seedWorkout, size: const Size(1024, 1366));
      await _openSettings(tester);
      await _tapRow(tester, 'Export workouts (CSV)');
      final button = find.widgetWithText(PrimaryButton, 'Export CSV');
      expect(tester.getSize(button).width, lessThanOrEqualTo(kFormMaxWidth));
      expect(tester.getCenter(button).dx, closeTo(512, 1));
    });
  });

  group('Forms on a tablet (1024 × 768) are 480 dp at most', () {
    testWidgets('the routine builder', (tester) async {
      await pumpApp(tester, size: const Size(1024, 768));
      unawaited(openRoutineBuilder(tester.element(find.byType(MainShell))));
      await tester.pumpAndSettle();
      final name = find.widgetWithText(TextFormField, 'Day name');
      expect(name, findsOneWidget);
      expect(tester.getSize(name).width, lessThanOrEqualTo(kFormMaxWidth));
      expect(tester.getCenter(name).dx, closeTo(512, 1), reason: 'centred');
      expect(tester.getSize(find.widgetWithText(PrimaryButton, 'Save day')).width,
          lessThanOrEqualTo(kFormMaxWidth));
      expect(tester.takeException(), isNull);
    });

    testWidgets('Settings\' name and body profile fields', (tester) async {
      await pumpApp(tester, size: const Size(1024, 768));
      await openSettingsGroup(tester, SettingsGroup.account);
      await tester.tap(find.byTooltip('Edit'));
      await tester.pumpAndSettle();
      expect(tester.getSize(find.widgetWithText(TextField, 'Your name')).width, lessThanOrEqualTo(kFormMaxWidth));
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      await leaveSettings(tester);

      await openSettingsGroup(tester, SettingsGroup.units);
      final preset = find.text('Metric');
      await tester.ensureVisible(preset);
      await tester.pumpAndSettle();
      expect(tester.getSize(preset).width, lessThanOrEqualTo(kFormMaxWidth), reason: 'Metric');
    });
  });

  group('Recently deleted', () {
    Future<void> openWorkout(WidgetTester tester, AppHarness app) async {
      await openProgress(tester, ProgressSegment.history);
      unawaited(
        showSessionDetail(
          tester.element(find.byType(HistoryCalendar)),
          app.history.sessions.single,
        ),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('a deleted workout can be restored from History › Recently deleted',
        (tester) async {
      final app = await pumpApp(tester, seed: _seedWorkout);
      expect(find.byTooltip('Recently deleted'), findsNothing, reason: 'nothing deleted yet');
      await openWorkout(tester, app);
      await _tapRow(tester, 'Delete workout');
      // No question first (owner, UX round 1): Undo and Recently deleted
      // are the ways back.
      expect(find.byType(AlertDialog), findsNothing);

      expect(app.history.sessions, isEmpty);
      expect(find.text('No workouts yet'), findsOneWidget);
      expect(find.text('Workout moved to Recently deleted.'), findsOneWidget);
      await tester.tap(find.byTooltip('Recently deleted'));
      await tester.pumpAndSettle();
      expect(find.byType(RecentlyDeletedScreen), findsOneWidget);
      expect(find.descendant(of: find.byType(RecentlyDeletedScreen), matching: find.text('Push')),
          findsOneWidget);
      expect(find.textContaining('2 sets'), findsOneWidget);
      expect(find.textContaining('Removed in'), findsOneWidget);

      await tester.tap(find.text('Restore'));
      await tester.pumpAndSettle();
      expect(find.text('Nothing here'), findsOneWidget);
      expect(app.history.sessions.map((s) => s.id), ['s']);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.byType(HistoryCalendar),
          findsOneWidget);
      expect(find.byTooltip('Recently deleted'), findsNothing);
    });

    testWidgets('Undo on the snackbar restores it at once', (tester) async {
      final app = await pumpApp(tester, seed: _seedWorkout);
      await openWorkout(tester, app);
      await _tapRow(tester, 'Delete workout');
      await tester.tap(find.text('Undo'));
      await tester.pumpAndSettle();
      expect(app.history.sessions, hasLength(1));
      expect(app.history.recentlyDeleted, isEmpty);
    });

    testWidgets("deleting a workout's only set moves the workout there, with Undo", (tester) async {
      final app = await pumpApp(tester, seed: (db) => _seedWorkout(db, sets: 1));
      await openWorkout(tester, app);
      await tester.tap(find.text('100 kg × 5'));
      await tester.pumpAndSettle();
      await _tapRow(tester, 'Delete set');
      // No question first (owner feedback, UX round 1): Undo, and Recently
      // deleted, are the ways back.
      expect(find.byType(AlertDialog), findsNothing);
      expect(find.text('Delete set'), findsNothing);
      expect(find.text('Delete workout'), findsNothing, reason: "the workout's sheet closed too");
      expect(app.history.recentlyDeleted.single.id, 's');
      expect(app.history.setsFor('s'), hasLength(1), reason: 'the set is kept for Restore');
      expect(find.text('Workout moved to Recently deleted.'), findsOneWidget);
      await tester.tap(find.text('Undo'));
      await tester.pumpAndSettle();
      expect(app.history.recentlyDeleted, isEmpty);
      expect(app.history.sessions.single.id, 's');
    });

    testWidgets('deleting a set offers Undo in the workout\'s sheet, which puts it back as it was',
        (tester) async {
      final semantics = tester.ensureSemantics();
      final app = await pumpApp(tester, seed: (db) => _seedWorkout(db, sets: 3));
      final before = [for (final s in await app.sessions.getAllSets()) s.toMap()];
      await openWorkout(tester, app);
      await tester.tap(find.text('Set 2'));
      await tester.pumpAndSettle();
      await _tapRow(tester, 'Delete set');
      expect(find.byType(AlertDialog), findsNothing);
      expect(find.text('Delete workout'), findsOneWidget, reason: "the workout's sheet stays");
      expect(app.history.setsFor('s').map((e) => (e.id, e.setNumber)), [('e1', 1), ('e3', 2)],
          reason: 'later sets renumbered');
      // Over the sheet, where a snackbar would be hidden under it.
      final banner = find.byType(UndoBanner);
      expect(banner, findsOneWidget);
      expect(find.text('Set 2 of Barbell Bench Press deleted'), findsOneWidget);
      expect(tester.getSemantics(banner), isSemantics(isLiveRegion: true));
      await tester.tap(find.descendant(of: banner, matching: find.text('Undo')));
      await tester.pumpAndSettle();
      expect(banner, findsNothing);
      expect([for (final s in await app.sessions.getAllSets()) s.toMap()], unorderedEquals(before),
          reason: 'every set back, ids, numbers and times');
      expect(app.history.setsFor('s').map((e) => (e.id, e.setNumber)), [('e1', 1), ('e2', 2), ('e3', 3)]);

      // Left alone, it goes after its time; the set stays deleted.
      await tester.tap(find.text('Set 3'));
      await tester.pumpAndSettle();
      await _tapRow(tester, 'Delete set');
      expect(banner, findsOneWidget);
      await tester.pump(const Duration(seconds: 6));
      await tester.pumpAndSettle();
      expect(banner, findsNothing);
      expect(app.history.setsFor('s'), hasLength(2));
      semantics.dispose();
    });

    testWidgets("a set deleted far down a long workout: its Undo is in view at the sheet's bottom, "
        'and nothing moves (UX round 1 review)', (tester) async {
        final app = await pumpApp(tester, size: const Size(390, 844), seed: (db) => _seedWorkout(db, sets: 20));
      await openWorkout(tester, app);
      await tester.ensureVisible(find.text('Set 18'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Set 18'));
      await tester.pumpAndSettle();
      await _tapRow(tester, 'Delete set');
      final banner = find.byType(UndoBanner);
      expect(banner.hitTestable(), findsOneWidget, reason: 'in view, not scrolled away');
      final sheet = tester.getRect(find.byType(BottomSheet));
      final at = tester.getRect(banner);
      expect(at.bottom, lessThanOrEqualTo(sheet.bottom));
      expect(at.top, greaterThan(sheet.center.dy), reason: "at the sheet's bottom edge");
      // Over the content: nothing moves when it goes (nor when it came).
      final above = find.text('Set 17');
      final shown = tester.getTopLeft(above);
      await tester.pump(const Duration(seconds: 6));
      await tester.pumpAndSettle();
      expect(banner, findsNothing);
      expect(tester.getTopLeft(above), shown, reason: 'nothing moved under the finger');

      await tester.tap(find.text('Set 17'));
      await tester.pumpAndSettle();
      await _tapRow(tester, 'Delete set');
      await tester.tap(find.descendant(of: banner, matching: find.text('Undo')).hitTestable());
      await tester.pumpAndSettle();
      expect(banner, findsNothing);
      expect(find.text('Set 19'), findsOneWidget, reason: 'the set back, 19 of them now');
    });

    testWidgets('Delete for good empties it, after a confirmation', (tester) async {
      final app = await pumpApp(tester, seed: (db) async {
        await _seedWorkout(db);
        await db.update('workout_sessions',
            {'deleted_at': DateTime.now().subtract(const Duration(days: 29)).millisecondsSinceEpoch});
      });
      expect(app.history.recentlyDeleted, hasLength(1), reason: '29 days: not purged yet');
      await _openSettings(tester);
      await revealInSettings(tester, find.text('Recently deleted'));
      expect(find.text('Kept for 30 days'), findsOneWidget);
      expect(find.text('1'), findsOneWidget);
      await _tapRow(tester, 'Recently deleted');
      expect(find.text('Removed within a day'), findsOneWidget);
      await tester.tap(find.byTooltip('Delete Push for good'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(TextButton, 'Delete'));
      await tester.pumpAndSettle();
      expect(find.text('Nothing here'), findsOneWidget);
      expect(await app.sessions.getDeletedSessions(), isEmpty);
    });

    testWidgets('the startup purge drops what was deleted over 30 days ago', (tester) async {
      final app = await pumpApp(tester, seed: (db) async {
        await _seedWorkout(db);
        await db.update('workout_sessions',
            {'deleted_at': DateTime.now().subtract(const Duration(days: 31)).millisecondsSinceEpoch});
      });
      expect(app.history.recentlyDeleted, isEmpty);
      expect(await app.sessions.getAllSets(), isEmpty);
    });
  });

  group('Erase all data', () {
    testWidgets('a typed confirmation erases everything and starts over on Welcome',
        (tester) async {
      final app = await pumpApp(tester,
          seed: (db) async {
            await _seedWorkout(db, custom: true);
            await db.insert('routines', {'id': 'r', 'name': 'Legs', 'created_at': 1});
            await db.insert('goals', {'id': 'g', 'type': 'weeklySessionCount', 'target_value': 3});
            await db.insert('body_measurements',
                {'id': 'b', 'measured_at': 1, 'kind': 'weight', 'value': 80});
            await db.insert('checkins', {'id': 'ck', 'link_id': 'c_u', 'submitted_at': 5});
          },
          prefs: {
            'settings.unit': 'lb',
            'training.level': 'advanced',
            SettingsController.themeModeKey: 'light',
          });
      expect(app.settings.themeMode, ThemeMode.light);
      final photos = Directory(p.join(app.photoDir.path, PhotoService.folder))..createSync();
      File(p.join(photos.path, 'meadows.jpg')).writeAsStringSync('jpeg');
      expect(app.history.sessions, hasLength(1));
      expect(app.body.measurements, hasLength(1));
      await app.checkins.load();
      expect(app.checkins.all, hasLength(1));

      await _openSettings(tester);
      await _tapRow(tester, 'Erase all data on this phone');
      expect(find.text('Erase all data?'), findsOneWidget);
      TextButton erase() => tester.widget(find.widgetWithText(TextButton, 'Erase everything'));
      expect(erase().onPressed, isNull, reason: 'not before it is typed');
      await tester.enterText(find.byType(TextField).last, 'eras');
      await tester.pump();
      expect(erase().onPressed, isNull);
      await tester.enterText(find.byType(TextField).last, ' erase ');
      await tester.pump();
      expect(erase().onPressed, isNotNull, reason: 'any case, spaces trimmed');
      await tester.tap(find.text('Erase everything'));
      await _pumpUntil(tester, () => find.byType(SettingsGroupScreen, skipOffstage: false).evaluate().isEmpty);
      await tester.pumpAndSettle();

      expect(find.byType(WelcomeScreen), findsOneWidget);
      expect(app.history.sessions, isEmpty);
      expect(app.history.recentlyDeleted, isEmpty);
      expect(app.routines.routines, isEmpty);
      expect(app.goals.goals, isEmpty);
      expect(app.body.isEmpty, isTrue, reason: 'Measures reads the emptied table again');
      expect(app.checkins.all, isEmpty, reason: 'no erased check-in answers a request');
      expect(app.library.find('meadows'), isNull);
      expect(app.library.all, hasLength(10), reason: 'the core seeds, as on a fresh install');
      for (final table in ['workout_sessions', 'set_entries', 'routines', 'goals', 'body_measurements',
          'sync_tombstones', 'sync_outbox']) {
        expect(await app.db.db.query(table), isEmpty, reason: table);
      }
      // Only what the account and Pro own is kept (AppStorage.keptPreferences).
      expect(app.prefs.getKeys().where((k) => !app.eraser.keepsPreference(k)), isEmpty);
      expect((app.settings.displayName, app.settings.unit.name), ('', 'kg'));
      expect(app.settings.themeMode, ThemeMode.dark, reason: "P2's Mode goes back to dark too");
      expect(app.training.isOnboarded, isFalse);
      expect(app.training.level, isNull);
      expect(photos.existsSync(), isFalse);

      // The app works again from scratch.
      await skipOnboardingFromWelcome(tester);
      expect(find.text('Hello'), findsOneWidget);
    });

    // Owner, 21 Oct: erasing while signed in was a loop (the backup came
    // straight back down). Erase this phone signs out; the account keeps
    // its backup for a later sign-in.
    testWidgets('signed in: Erase this phone signs out, nothing comes back down, the account keeps its backup',
        (tester) async {
      final app = await pumpApp(tester, seed: _seedWorkout, prefs: {'settings.unit': 'lb'});
      await app.account.recordConsent(bodyData: false);
      app.auth.addAccount(email: 'mona@example.com', password: 'secret123', displayName: 'Mona');
      app.auth.signInAs('mona@example.com');
      await tester.pumpAndSettle();
      final uid = app.account.user!.uid;
      final backedUp = app.remote.docs(uid, 'sessions').keys.toSet();
      expect(backedUp, hasLength(1), reason: 'the workout went up at sign-in');

      await _openSettings(tester);
      await _tapRow(tester, 'Erase all data on this phone');
      expect(
          find.text("You'll be signed out, so nothing downloads back. Your account keeps its backup; "
              'sign in again to restore it.'),
          findsOneWidget);
      expect(find.text("Erase my account's backup too"), findsOneWidget);
      await tester.enterText(find.byType(TextField).last, 'ERASE');
      await tester.pump();
      await tester.tap(find.text('Erase this phone'));
      await _pumpUntil(tester, () => find.byType(SettingsGroupScreen, skipOffstage: false).evaluate().isEmpty);
      await tester.pumpAndSettle();

      expect(find.byType(WelcomeScreen), findsOneWidget);
      expect(app.account.status, AccountStatus.signedOut);
      expect(app.auth.calls, contains('signOut'));
      expect(app.history.sessions, isEmpty, reason: 'nothing came back down');
      expect(app.remote.docs(uid, 'sessions').keys.toSet(), backedUp, reason: 'the backup is untouched');
      expect(app.remote.docs(uid, 'sessions').values.where((d) => d['deleted'] == true), isEmpty);
    });

    testWidgets('signed in: a sign-out that fails erases nothing and says so', (tester) async {
      final app = await pumpApp(tester, seed: _seedWorkout);
      await app.account.recordConsent(bodyData: false);
      app.auth.addAccount(email: 'mona@example.com', password: 'secret123', displayName: 'Mona');
      app.auth.signInAs('mona@example.com');
      await tester.pumpAndSettle();
      await _openSettings(tester);
      await _tapRow(tester, 'Erase all data on this phone');
      await tester.enterText(find.byType(TextField).last, 'ERASE');
      await tester.pump();
      app.auth.failNext(AuthErrorCode.network);
      await tester.tap(find.text('Erase this phone'));
      await tester.pumpAndSettle();
      expect(app.history.sessions, hasLength(1), reason: 'nothing erased');
      expect(find.text("Couldn't sign out, so nothing was erased. Try again."), findsOneWidget);
    });

    testWidgets('an expired sign-in: the erase still signs out', (tester) async {
      final app = await pumpApp(tester, seed: _seedWorkout);
      await app.account.recordConsent(bodyData: false);
      app.auth.addAccount(email: 'mona@example.com', password: 'secret123', displayName: 'Mona');
      app.auth.signInAs('mona@example.com');
      await tester.pumpAndSettle();
      app.auth.expireSession();
      await tester.pumpAndSettle();
      await _openSettings(tester);
      await _tapRow(tester, 'Erase all data on this phone');
      await tester.enterText(find.byType(TextField).last, 'ERASE');
      await tester.pump();
      await tester.tap(find.text('Erase this phone'));
      await _pumpUntil(tester, () => find.byType(SettingsGroupScreen, skipOffstage: false).evaluate().isEmpty);
      await tester.pumpAndSettle();
      expect(app.account.accountUid, isNull);
      expect(app.auth.calls, contains('signOut'));
    });

    testWidgets("signed in: Erase my account's backup too opens the account, where Delete account is",
        (tester) async {
      final app = await pumpApp(tester, seed: _seedWorkout);
      await app.account.recordConsent(bodyData: false);
      app.auth.addAccount(email: 'mona@example.com', password: 'secret123', displayName: 'Mona');
      app.auth.signInAs('mona@example.com');
      await tester.pumpAndSettle();
      await _openSettings(tester);
      await _tapRow(tester, 'Erase all data on this phone');
      await tester.tap(find.text("Erase my account's backup too"));
      await tester.pumpAndSettle();
      expect(find.byType(AccountScreen), findsOneWidget);
      expect(app.history.sessions, hasLength(1), reason: 'nothing erased yet');
    });

    testWidgets('a guest sees no account line', (tester) async {
      await pumpApp(tester, seed: _seedWorkout);
      await _openSettings(tester);
      await _tapRow(tester, 'Erase all data on this phone');
      expect(find.textContaining('Your account'), findsNothing);
      expect(find.textContaining('stay there'), findsNothing, reason: 'no Health on this phone');
    });

    // The app only writes to Health, so its copies outlive the erase (F277).
    testWidgets('workouts saved to Apple Health: the erase says they stay, and how to remove them', (tester) async {
      await pumpApp(tester, seed: _seedWorkout, health: FakeHealthExporter(), prefs: {
        HealthExport.sentKey: ['w1'],
      });
      await _openSettings(tester);
      await _tapRow(tester, 'Erase all data on this phone');
      expect(
          find.text('Workouts saved to Apple Health stay there. To remove them too, in the Health app: '
              'Sharing › Apps › ${AppInfo.name} › Delete All Data.'),
          findsOneWidget,
          reason: 'switched off since, but some went');
    });

    testWidgets('Back up first opens the backup screen, says whether there is one, and erases nothing',
        (tester) async {
      final app = await pumpApp(tester, seed: _seedWorkout);
      await _openSettings(tester);
      await _tapRow(tester, 'Erase all data on this phone');
      expect(find.text('No backup yet'), findsOneWidget, reason: 'whether one is needed');
      final backUp = find.widgetWithText(TextButton, 'Back up first');
      expect(tester.getSize(backUp).height, greaterThanOrEqualTo(48));
      await tester.tap(backUp);
      await tester.pumpAndSettle();
      expect(find.text('Erase all data?'), findsNothing);
      expect(find.byType(BackupScreen), findsOneWidget);
      expect(app.history.sessions, hasLength(1));
    });

    // An Arabic keyboard needs no switch: مسح confirms, and ERASE still does.
    testWidgets('in Arabic the word is مسح, and either word confirms', (tester) async {
      await L10n.init();
      addTearDown(L10n.reset);
      await pumpApp(tester, seed: _seedWorkout, prefs: {SettingsController.languageKey: 'arabic'});
      await openSettingsGroup(tester, SettingsGroup.data);
      final row = find.text(tr('Erase all data on this phone'));
      await revealInSettings(tester, row);
      await tester.tap(row);
      await tester.pumpAndSettle();
      expect(find.text('اكتب مسح للتأكيد'), findsOneWidget);
      TextButton erase() => tester.widget(find.widgetWithText(TextButton, tr('Erase everything')));
      for (final (typed, ok) in [('مسح', true), ('مَسْح', true), ('ERASE', true), ('حذف', false)]) {
        await tester.enterText(find.byType(TextField).last, typed);
        await tester.pump();
        expect(erase().onPressed != null, ok, reason: typed);
      }
      expect(Validators.typedConfirmMatches(' delete ', 'DELETE'), isTrue);
      expect(Validators.typedConfirmMatches('حذف', 'DELETE'), isTrue, reason: "account deletion's word too");
      await tester.tap(find.text(tr('Cancel')));
      await tester.pumpAndSettle();
    });

    testWidgets('Cancel erases nothing', (tester) async {
      final app = await pumpApp(tester, seed: _seedWorkout);
      await _openSettings(tester);
      await _tapRow(tester, 'Erase all data on this phone');
      await tester.enterText(find.byType(TextField).last, 'ERASE');
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(find.byType(SettingsGroupScreen, skipOffstage: false), findsOneWidget);
      expect(app.history.sessions, hasLength(1));
      expect(app.prefs.getKeys(), isNotEmpty);
    });
  });

  group('Custom exercises', () {
    Future<void> openLibrary(WidgetTester tester) async {
      Navigator.of(tester.element(find.byType(MainShell)))
          .push(MaterialPageRoute<void>(builder: (_) => const ExerciseLibraryScreen()));
      await tester.pumpAndSettle();
    }

    Future<void> openExercise(WidgetTester tester, String name) async {
      await tester.enterText(find.byType(TextField).first, name);
      await tester.pump();
      await tester.tap(find.text(name).last);
      await tester.pumpAndSettle();
    }

    Finder inList(String name) => find.descendant(
        of: find.byType(ExerciseLibraryScreen), matching: find.text(name));

    /// Picks [item] from the details sheet header's ⋮ menu.
    Future<void> menu(WidgetTester tester, String item) async {
      await tester.tap(find.byIcon(Icons.more_vert_rounded));
      await tester.pumpAndSettle();
      await tester.tap(find.text(item));
      await tester.pumpAndSettle();
    }

    testWidgets('a hidden exercise leaves the library, waits under Hidden, and comes back',
        (tester) async {
      final app = await pumpApp(tester, seed: (db) => _seedWorkout(db, custom: true));
      await openLibrary(tester);
      expect(find.textContaining('Hidden ('), findsNothing);
      await openExercise(tester, 'Meadows Row');
      await menu(tester, 'Hide from library');
      expect(find.textContaining('Hidden: it isn\'t in the library'), findsOneWidget);
      expect(app.library.find('meadows')!.isArchived, isTrue);
      // Close the sheet (it is taller than the barrier left above it).
      Navigator.of(tester.element(find.textContaining('Hidden: it isn\'t'))).pop();
      await tester.pumpAndSettle();
      // Searched for, it isn't found; the library's other rows are.
      await tester.enterText(find.byType(TextField).first, 'row');
      await tester.pump();

      expect(inList('Meadows Row'), findsNothing);
      expect(inList('Seated Cable Row'), findsOneWidget);
      // At the end of the filter chips.
      await tester.scrollUntilVisible(find.text('Hidden (1)'), 200,
          scrollable: find
              .descendant(
                  of: find.byWidgetPredicate(
                      (w) => w is ListView && w.scrollDirection == Axis.horizontal),
                  matching: find.byType(Scrollable))
              .first);
      await tester.tap(find.text('Hidden (1)'));
      await tester.pump();
      expect(inList('Meadows Row'), findsOneWidget);
      await tester.tap(find.text('Meadows Row').last);
      await tester.pumpAndSettle();
      await menu(tester, 'Show in library');
      expect(app.library.find('meadows')!.isArchived, isFalse);
    });

    testWidgets('deleting one that a workout uses is blocked, and offers Hide', (tester) async {
      final app = await pumpApp(tester, seed: (db) => _seedWorkout(db, custom: true));
      await openLibrary(tester);
      await openExercise(tester, 'Meadows Row');
      await menu(tester, 'Delete');
      expect(find.text('Can\'t delete Meadows Row'), findsOneWidget);
      expect(find.textContaining('It\'s used in 1 workout.'), findsOneWidget);
      await tester.tap(find.text('Hide it'));
      await tester.pumpAndSettle();
      expect(app.library.find('meadows')!.isArchived, isTrue);
      expect(await app.db.db.query('exercises', where: "id = 'meadows'"), hasLength(1));
    });

    testWidgets('an unused one is renamed, then deleted with Undo', (tester) async {
      final app = await pumpApp(tester, seed: (db) => db.insert('exercises', {
            'id': 'band', 'name': 'Band Pull Apart', 'muscle_group': 'Shoulders',
            'equipment_type': 'Band', 'is_custom': 1,
          }));
      await openLibrary(tester);
      await openExercise(tester, 'Band Pull Apart');
      expect(find.byTooltip('More for Band Pull Apart'), findsOneWidget);
      await menu(tester, 'Edit…');
      await tester.enterText(find.widgetWithText(TextFormField, 'Name'), ' Band Pull-Apart ');
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      expect(app.library.find('band')!.name, 'Band Pull-Apart');
      expect(find.text('Edit exercise'), findsNothing, reason: 'the form closed');

      await tester.tap(find.byIcon(Icons.more_vert_rounded));
      await tester.pumpAndSettle();
      final delete = tester.widget<Text>(find.text('Delete'));
      expect(delete.style?.color, isNotNull, reason: 'in the danger colour');
      await tester.tap(find.text('Delete'));
      await tester.pumpAndSettle();
      // No question first (owner feedback, UX round 1): hidden at once, with
      // Undo, and deleted once the snackbar goes.
      expect(find.byType(AlertDialog), findsNothing);
      expect(find.byIcon(Icons.more_vert_rounded), findsNothing, reason: 'the sheet closed');
      expect(find.text('Deleted Band Pull-Apart'), findsOneWidget);
      expect(app.library.find('band')!.isArchived, isTrue, reason: 'hidden while Undo shows');
      expect(inList('Band Pull-Apart'), findsNothing);
      await tester.tap(find.text('Undo'));
      await tester.pumpAndSettle();
      expect(app.library.find('band')!.isArchived, isFalse, reason: 'back as it was');

      await openExercise(tester, 'Band Pull-Apart');
      await menu(tester, 'Delete');
      await tester.pump(const Duration(seconds: 6));
      await tester.pumpAndSettle();
      expect(find.text('Deleted Band Pull-Apart'), findsNothing);
      expect(app.library.find('band'), isNull);
      expect(await app.db.db.query('exercises', where: "id = 'band'"), isEmpty);
    });

    testWidgets('Edit… changes the group and equipment, blocks a duplicate, warns on a '
        'library name', (tester) async {
      final app = await pumpApp(tester, seed: (db) async {
        for (final (id, name) in [('band', 'Band Pull Apart'), ('row', 'Meadows Row')]) {
          await db.insert('exercises', {
            'id': id, 'name': name, 'muscle_group': 'Chest', 'equipment_type': 'Other',
            'is_custom': 1,
          });
        }
      });
      await openLibrary(tester);
      await openExercise(tester, 'Band Pull Apart');
      await menu(tester, 'Edit…');
      final name = find.widgetWithText(TextFormField, 'Name');

      // Another of the lifter's exercises has the name: refused.
      await tester.enterText(name, 'meadows row');
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      expect(find.text('You already have an exercise called Meadows Row.'), findsOneWidget);
      expect(app.library.find('band')!.name, 'Band Pull Apart');

      // The library's name: a warning, then saved.
      await tester.enterText(name, 'Back Squat');
      Finder dropdown(String label) =>
          find.widgetWithText(DropdownButtonFormField<String>, label);
      await tester.tap(dropdown('Muscle group'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Shoulders').last);
      await tester.pumpAndSettle();
      await tester.ensureVisible(dropdown('Equipment'));
      await tester.pumpAndSettle();
      await tester.tap(dropdown('Equipment'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Band').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      expect(find.text('The library has a Back Squat'), findsOneWidget);
      await tester.tap(find.text('Use it'));
      await tester.pumpAndSettle();
      final saved = app.library.find('band')!;
      expect((saved.name, saved.muscleGroup, saved.equipmentType), ('Back Squat', 'Shoulders', 'Band'));
    });

    testWidgets('a new name shows in History, on the workout\'s card', (tester) async {
      final app = await pumpApp(tester, seed: (db) => _seedWorkout(db, custom: true));
      await openLibrary(tester);
      await openExercise(tester, 'Meadows Row');
      await menu(tester, 'Edit…');
      await tester.enterText(find.widgetWithText(TextFormField, 'Name'), 'Pendlay Row');
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      expect(app.library.find('meadows')!.name, 'Pendlay Row');
      // Back to the tabs, then History's workout.
      Navigator.of(tester.element(find.byIcon(Icons.more_vert_rounded))).pop();
      await tester.pumpAndSettle();
      await tester.pageBack();
      await tester.pumpAndSettle();
      await openProgress(tester, ProgressSegment.history);
      unawaited(
        showSessionDetail(
          tester.element(find.byType(HistoryCalendar)),
          app.history.sessions.single,
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Pendlay Row'), findsOneWidget);
      expect(find.text('Meadows Row'), findsNothing);
    });

    testWidgets('library exercises have no ⋮ menu', (tester) async {
      await pumpApp(tester);
      await openLibrary(tester);
      await openExercise(tester, 'Back Squat');
      expect(find.byIcon(Icons.more_vert_rounded), findsNothing);
      expect(find.text('Delete'), findsNothing);
    });
  });

  testWidgets('Week starts on saves the day', (tester) async {
    final app = await pumpApp(tester);
    await openSettingsGroup(tester, SettingsGroup.workout);
    await _tapRow(tester, 'Saturday');
    expect(app.settings.weekStart, DateTime.saturday);
    expect(app.prefs.getInt('settings.weekStart'), DateTime.saturday);
    await tester.tap(find.text('Sunday'));
    await tester.pump();
    expect(app.settings.weekStart, DateTime.sunday);
  });

  testWidgets('the new Settings rows, sheet and screen fit a 360 dp phone at text scale 1.3',
      (tester) async {
    tester.platformDispatcher.textScaleFactorTestValue = 1.3;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await pumpApp(tester, size: const Size(360, 640), seed: (db) async {
      await _seedWorkout(db);
      await db.update('workout_sessions', {'deleted_at': DateTime.now().millisecondsSinceEpoch});
    });
    await openSettingsGroup(tester, SettingsGroup.workout);
    await revealInSettings(tester, find.text('Start of week'));
    await leaveSettings(tester);
    await _openSettings(tester);
    for (final row in ['Export workouts (CSV)', 'Recently deleted', 'Erase all data on this phone']) {
      await tester.ensureVisible(find.text(row));
      await tester.pumpAndSettle();
    }
    await _tapRow(tester, 'Recently deleted');
    expect(find.text('Restore'), findsOneWidget);
    expect(tester.getSize(find.byTooltip('Delete Push for good')).height,
        greaterThanOrEqualTo(48));
    await tester.pageBack();
    await tester.pumpAndSettle();
    await _tapRow(tester, 'Export workouts (CSV)');
    await tester.tap(find.text('Strong-compatible'));
    await tester.pumpAndSettle();
    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();
    await _tapRow(tester, 'Erase all data on this phone');
    expect(find.text('Erase all data?'), findsOneWidget);
    // A RenderFlex overflow would have failed the test by now.
  });

  group('Backup & data layout (1 -> 5)', () {
    testWidgets('signed out: shows Cloud backup sign-in card, 5 sections in order, and Danger zone',
        (tester) async {
      await pumpApp(tester);
      await _openSettings(tester);

      const sections = ['Cloud backup', 'Offline backup', 'Import & export', 'Recovery', 'Danger zone'];
      final scrollable = find.descendant(
        of: find.byType(SettingsGroupScreen),
        matching: find.byType(Scrollable),
      ).first;
      var lastY = double.negativeInfinity;
      for (final label in sections) {
        await tester.scrollUntilVisible(find.text(label), 200, scrollable: scrollable);
        await tester.pumpAndSettle();
        final y = tester.getTopLeft(find.text(label)).dy + tester.state<ScrollableState>(scrollable).position.pixels;
        expect(y, greaterThan(lastY), reason: '$label appears after previous section');
        lastY = y;
      }

      // Danger zone isolates Erase and hides cloud withdraw while signed out.
      expect(find.byType(SettingsDangerPanel), findsOneWidget);
      expect(find.text('Turn off backup and erase the cloud copy'), findsNothing);

      // Scroll back up to Cloud backup sign-in card and tap it -> AccountScreen.
      await tester.scrollUntilVisible(find.text('Sign in to back up'), -200, scrollable: scrollable);
      await tester.pumpAndSettle();
      expect(find.byIcon(Icons.inventory_2_outlined), findsOneWidget);
      await tester.tap(find.text('Sign in to back up'));
      await tester.pumpAndSettle();
      expect(find.byType(AccountScreen), findsOneWidget);
    });

    testWidgets('signed in with consent: inline status, toggles above fold, collapsed consent & Danger zone',
        (tester) async {
      final app = await pumpApp(tester, seed: _seedWorkout);
      await app.account.recordConsent(bodyData: false);
      app.auth.addAccount(email: 'mona@example.com', password: 'secret123', displayName: 'Mona');
      app.auth.signInAs('mona@example.com');
      await tester.pumpAndSettle();

      await _openSettings(tester);
      expect(find.text('Back up now'), findsOneWidget);
      expect(find.text('Include body measurements'), findsOneWidget);

      // Legal summary is collapsed by default inside SettingsDisclosurePanel.
      expect(find.byType(SettingsDisclosurePanel), findsOneWidget);
      expect(find.text("What's backed up & privacy"), findsOneWidget);
      expect(find.text('Read the privacy policy'), findsNothing);
      await _tapRow(tester, "What's backed up & privacy");
      expect(find.text('Read the privacy policy'), findsOneWidget);

      // Danger zone includes conditional S-94 withdraw row and S-85 erase row.
      await _tapRow(tester, 'Turn off backup and erase the cloud copy');
      expect(find.text('Turn off backup?'), findsOneWidget);
      await tester.tap(find.text('Turn off and erase'));
      await tester.pumpAndSettle();
      expect(app.account.hasConsent, isFalse);
      expect(find.text('Backup is off'), findsOneWidget);
    });
  });
}
