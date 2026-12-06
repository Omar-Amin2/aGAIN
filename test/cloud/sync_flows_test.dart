// The sync flows on screen (money.md §3.7-3.8), in the app as `main` builds
// it (the harness: the v7 database, the engine on SqliteSyncStore and the
// SyncController, over an in-memory Firestore that enforces the rules).
// Another phone on the same account is a SyncPhone. Nothing here reaches
// Firebase.
import 'dart:async';

import 'package:clock/clock.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:workout_tracker/screens/settings_screen.dart';
import 'package:workout_tracker/db/repositories/checkin_repository.dart';
import 'package:workout_tracker/db/repositories/session_repository.dart';
import 'package:workout_tracker/models/checkin.dart';
import 'package:workout_tracker/models/body_measurement.dart';
import 'package:workout_tracker/models/routine.dart';
import 'package:workout_tracker/models/routine_exercise.dart';
import 'package:workout_tracker/models/set_entry.dart';
import 'package:workout_tracker/models/workout_session.dart';
import 'package:workout_tracker/screens/account_screen.dart';
import 'package:workout_tracker/screens/active_session_screen.dart';
import 'package:workout_tracker/screens/main_shell.dart';
import 'package:workout_tracker/services/billing/entitlements.dart';
import 'package:workout_tracker/services/cloud/cloud_consent.dart';
import 'package:workout_tracker/state/sync_controller.dart';
import 'package:workout_tracker/widgets/buttons.dart';
import 'package:workout_tracker/widgets/glass_nav_bar.dart';
import 'package:workout_tracker/widgets/routine_actions.dart';
import 'package:workout_tracker/widgets/sync_widgets.dart';

import '../support/harness.dart';
import '../support/navigation.dart';
import '../support/sync_phone.dart';

final _start = DateTime.now().subtract(const Duration(days: 1));

/// A finished workout with one set ([writer] is the phone that logged it).
Future<void> _seedFinished(Database db) async {
  final repo = SessionRepository(db);
  await repo.insertSession(WorkoutSession(id: 'done', date: _start, durationSeconds: 0, name: 'Push'));
  await repo.insertSet(_set('done-1', 'done'));
  await repo.finishSession('done', 3600, _start.add(const Duration(hours: 1)));
}

/// A finished workout with two sets, so deleting one leaves the workout.
Future<void> _seedTwoSets(Database db) async {
  await _seedFinished(db);
  await SessionRepository(db).insertSet(_set('done-2', 'done', number: 2));
}

SetEntry _set(String id, String session, {int number = 1}) => SetEntry(
      id: id,
      sessionId: session,
      exerciseId: 'seed-bench-press',
      actualReps: 5,
      actualWeight: 60,
      setNumber: number,
      loggedAt: DateTime.now(),
    );

void main() {
  Future<void> openBackup(WidgetTester tester) =>
      openSettingsGroup(tester, SettingsGroup.data);

  Future<void> openSignIn(WidgetTester tester) async {
    await openBackup(tester);
    await tester.tap(find.text('Sign in to back up'));
    await tester.pumpAndSettle();
    expect(find.byType(AccountScreen), findsOneWidget);
  }

  Future<void> openAccount(WidgetTester tester) =>
      openSettingsGroup(tester, SettingsGroup.account);

  Future<void> tapVisible(WidgetTester tester, Finder finder) async {
    await tester.ensureVisible(finder);
    await tester.pumpAndSettle();
    await tester.tap(finder);
    await tester.pumpAndSettle();
  }

  /// Agrees and signs in to [syncEmail], as the account screen would. With
  /// [settle] false it only pumps a few frames (a sync held at the server
  /// keeps its progress bar moving, so the screen never settles).
  Future<void> signIn(WidgetTester tester, AppHarness app, {bool settle = true}) async {
    await app.account.recordConsent(bodyData: false);
    app.auth.addAccount(email: syncEmail, password: syncPassword);
    app.auth.signInAs(syncEmail);
    if (settle) {
      await tester.pumpAndSettle();
    } else {
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
    }
  }

  /// "Back up now" on this phone, waited for while fake time moves.
  Future<void> syncHere(WidgetTester tester, AppHarness app) async {
    await drive(tester, app.sync.syncNow());
    await tester.pumpAndSettle();
  }

  Finder inDialog(String text) => find.descendant(of: find.byType(AlertDialog), matching: find.text(text));

  testWidgets('Settings says where backup stands; joining an account with workouts shows the download',
      (tester) async {
    final app = await pumpApp(tester);
    // Another phone already backed a workout up to the account.
    final other = await SyncPhone.open('B', remote: app.remote);
    try {
      await other.signIn(tester);
      final s = await other.startWorkout(name: 'Legs');
      await other.logSet(s);
      await other.finishWorkout(s);
      await SyncPhone.settle(tester);
    } finally {
      await other.close();
    }

    await openBackup(tester);
    // The download waits at the first query until released, so the sheet
    // has a moment to show.
    final release = Completer<void>();
    app.remote.beforeQuery = (_) => release.future;
    await signIn(tester, app, settle: false);
    expect(find.text('Setting up your backup'), findsOneWidget);
    expect(find.textContaining('Getting your backup ready'), findsOneWidget);

    release.complete();
    app.remote.beforeQuery = null;
    await tester.pumpAndSettle();
    expect(find.text('Setting up your backup'), findsNothing, reason: 'it closes itself when done');
    expect(app.history.sessions.map((w) => w.name), ['Legs'], reason: 'downloaded, and History reloaded');
    expect(find.text('Backed up · just now'), findsOneWidget, reason: 'the status panel');

    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.text('Backup & data'), findsOneWidget, reason: 'hub returns with single-line rows');
  });

  // Coach-4 final review I1: the form's tick on a new phone, body data at its
  // default off, is no decision about body data. The account's "on" stands,
  // and the check-in weights the coach reads are not wiped.
  testWidgets("signing in on a second phone with the tick keeps the account's body data and check-in weights",
      (tester) async {
    final app = await pumpApp(tester);
    final other = await SyncPhone.open('A', remote: app.remote);
    try {
      await other.signIn(tester, bodyData: true);
      await CheckinRepository(other.db).insert(Checkin(
        id: 'ck',
        linkId: 'coach_uid-1',
        submittedAt: clock.now(),
        weightKg: 80.4,
        inbody: const {MeasurementKind.bodyFat: 18.5},
      ));
      await drive(tester, other.sync.syncNow());
      await SyncPhone.settle(tester);
      expect(app.remote.doc('uid-1', 'checkins', 'ck')?['weightKg'], 80.4);
      await wallClockTick(tester);

      // This phone: the form, ticked, body data left off, then Sign in.
      app.auth.addAccount(email: syncEmail, password: syncPassword);
      await openSignIn(tester);
      await tapVisible(tester, find.text('I agree to back up my workout data'));
      await tapVisible(tester, find.text('Sign in').first);
      await tester.enterText(find.widgetWithText(TextFormField, 'Email'), syncEmail);
      await tester.enterText(find.widgetWithText(TextFormField, 'Password'), syncPassword);
      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pumpAndSettle();
      await tapVisible(tester, find.byType(PrimaryButton));
      await tester.pumpAndSettle();
      expect(app.account.isSignedIn, isTrue);
      await syncHere(tester, app);
      expect(app.account.consent?.includesBodyData, isTrue, reason: "the account's decision, adopted");

      await drive(tester, other.sync.syncNow());
      await SyncPhone.settle(tester);
      expect(other.account.consent?.includesBodyData, isTrue, reason: 'nothing withdrew it');
      final row = (await other.db.query('checkins', where: 'id = ?', whereArgs: ['ck'])).single;
      expect(row['weight_kg'], 80.4, reason: 'the weigh-in stays on the phone that sent it');
      expect(row['inbody'], isNotNull);
      final doc = app.remote.doc('uid-1', 'checkins', 'ck')!;
      expect(doc['weightKg'], 80.4, reason: 'and in the account the coach reads');
      expect(doc['inbody'], {'bodyFat': 18.5});
    } finally {
      await other.close();
    }
  });

  testWidgets("the signed-in view's tick while the account's agreement couldn't be read decides no body data",
      (tester) async {
    final app = await pumpApp(tester);
    app.remote.offline = true;
    app.auth.addAccount(email: syncEmail, password: syncPassword);
    app.auth.signInAs(syncEmail);
    await tester.pumpAndSettle();
    await openBackup(tester);
    expect(app.sync.consentCheck, ConsentCheck.failed);
    await tapVisible(tester, find.text('I agree to back up my workout data'));
    expect(app.account.hasConsent, isTrue);
    expect(app.account.consent!.changedAt, CloudConsent.undecided,
        reason: "the account's own body-data decision, once read, wins");
  });

  testWidgets('sign-out offers to remove the workouts only once they are backed up', (tester) async {
    final app = await pumpApp(tester, seed: _seedFinished);
    app.remote.offline = true;
    await signIn(tester, app);
    await openAccount(tester);

    await tapVisible(tester, find.widgetWithText(GlassButton, 'Sign out'));
    expect(find.text('Sign out?'), findsOneWidget);
    expect(find.textContaining("haven't backed up yet"), findsOneWidget);
    expect(find.text('Sign out and remove workouts from this phone'), findsNothing);

    app.remote.offline = false;
    await tester.tap(find.descendant(of: find.byType(BottomSheet), matching: find.text('Back up now')));
    await tester.pumpAndSettle();
    expect(find.textContaining("haven't backed up yet"), findsNothing);
    await tester.tap(find.text('Sign out and remove workouts from this phone'));
    await tester.pumpAndSettle();

    expect(find.text('Signed out. The workouts on this phone were removed; they are in your account.'),
        findsOneWidget);
    expect(app.history.sessions, isEmpty);
    expect(await app.sessions.getSessions(), isEmpty);
    expect(app.remote.docs('uid-1', 'sessions').keys, ['done'], reason: 'the account keeps them');
    expect(app.remote.docs('uid-1', 'sessions')['done']!['deleted'], isFalse);
  });

  testWidgets('a plain sign-out keeps the workouts here', (tester) async {
    final app = await pumpApp(tester, seed: _seedFinished);
    await signIn(tester, app);
    await openAccount(tester);
    await tapVisible(tester, find.widgetWithText(GlassButton, 'Sign out'));
    expect(find.text('Sign out and remove workouts from this phone'), findsOneWidget);
    await tester.tap(find.widgetWithText(PrimaryButton, 'Sign out'));
    await tester.pumpAndSettle();
    expect(find.text('Signed out. Your workouts are still on this phone.'), findsOneWidget);
    expect(app.history.sessions.map((w) => w.id), ['done']);
    expect(await app.syncEngine.boundAccount(), isNull);
  });

  testWidgets('signing out says a subscription stays with the account', (tester) async {
    final app = await pumpApp(tester);
    await signIn(tester, app);
    app.billing.grantSubscription(endsAt: clock.now().add(const Duration(days: 30)));
    await app.pro.refresh();
    await tester.pumpAndSettle();
    expect(app.pro.source, ProSource.subscription);
    await openAccount(tester);
    await tapVisible(tester, find.widgetWithText(GlassButton, 'Sign out'));
    expect(find.textContaining('Your Pro subscription stays with your account'), findsOneWidget);
    await tester.tap(find.widgetWithText(PrimaryButton, 'Sign out'));
    await tester.pumpAndSettle();
    expect(find.text('Signed out. Your workouts are still on this phone. Sign in again to get Pro back.'),
        findsOneWidget);
    expect(app.pro.isPro, isFalse, reason: 'it went with the account (money.md §2.5)');
  });

  testWidgets('a lifetime purchase stays on the phone, so signing out says nothing of Pro', (tester) async {
    final app = await pumpApp(tester);
    await signIn(tester, app);
    app.billing.grantLifetime();
    await app.pro.refresh();
    await tester.pumpAndSettle();
    await openAccount(tester);
    await tapVisible(tester, find.widgetWithText(GlassButton, 'Sign out'));
    expect(find.textContaining('Your Pro subscription'), findsNothing);
    await tester.tap(find.widgetWithText(PrimaryButton, 'Sign out'));
    await tester.pumpAndSettle();
    expect(find.text('Signed out. Your workouts are still on this phone.'), findsOneWidget);
  });

  /// This phone made "Push", the account already has the same one: joining
  /// leaves it twice.
  Future<AppHarness> joinWithATwin(WidgetTester tester) async {
    final app = await pumpApp(tester);
    final other = await SyncPhone.open('B', remote: app.remote);
    try {
      await other.signIn(tester);
      await other.saveRoutine('Push', id: 'push-b');
      await drive(tester, other.sync.syncNow());
      await SyncPhone.settle(tester);
    } finally {
      await other.close();
    }
    await tester.pump(const Duration(minutes: 1));
    await app.routines.save(Routine(id: 'push-a', name: 'Push', createdAt: clock.now()), const [
      RoutineExercise(
        id: 'push-a-item-0',
        routineId: 'push-a',
        exerciseId: 'seed-bench-press',
        targetSets: 3,
        targetReps: 8,
        targetWeight: 60,
        orderInRoutine: 0,
      ),
    ]);
    await signIn(tester, app);
    expect(find.text('A routine is here twice after joining your account. Remove the copy?'), findsOneWidget);
    // The next snackbar anywhere replaces that one: the offer stays on Routines.
    ScaffoldMessenger.of(tester.element(find.byType(GlassNavBar))).hideCurrentSnackBar();
    await tester.tap(find.descendant(of: find.byType(GlassNavBar), matching: find.text('Programs')));
    await tester.pumpAndSettle();
    expect(find.text('A routine is here twice after joining your account.'), findsOneWidget);
    return app;
  }

  testWidgets('a routine twice after joining: Routines offers to remove the copy, with Undo', (tester) async {
    final app = await joinWithATwin(tester);
    await tapVisible(tester, find.text('Remove copies'));
    expect(find.text('Removed 1 duplicate routine. Their workouts are kept.'), findsOneWidget);
    expect(find.text('A routine is here twice after joining your account.'), findsNothing);
    expect(app.routines.routines.where((r) => r.name == 'Push'), hasLength(1));
    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();
    expect(app.routines.routines.where((r) => r.name == 'Push'), hasLength(2));
  });

  // A routine deleted and its Undo tapped stays, as a workout does: a sync
  // before the Undo (its delete already in the account) or after it never
  // takes it away again, here or on another phone.
  group("a deleted routine's Undo wins", () {
    Future<AppHarness> synced(WidgetTester tester) async {
      final app = await pumpApp(tester);
      await signIn(tester, app);
      await app.routines.save(Routine(id: 'push', name: 'Push', createdAt: clock.now()), const [
        RoutineExercise(
          id: 'push-item-0',
          routineId: 'push',
          exerciseId: 'seed-bench-press',
          targetSets: 3,
          targetReps: 8,
          targetWeight: 60,
          orderInRoutine: 0,
        ),
      ]);
      await syncHere(tester, app);
      expect(app.remote.doc('uid-1', 'routines', 'push')?['deleted'], isFalse);
      return app;
    }

    Future<void> deleteAndUndo(WidgetTester tester, AppHarness app, {required bool syncFirst}) async {
      unawaited(deleteRoutineWithUndo(tester.element(find.byType(MainShell)), app.routines.find('push')!));
      await tester.pumpAndSettle();
      expect(app.routines.find('push'), isNull);
      if (syncFirst) {
        await syncHere(tester, app);
        expect(app.remote.doc('uid-1', 'routines', 'push')?['deleted'], isTrue, reason: 'the delete went up');
      }
      await tester.tap(find.text('Undo'));
      await tester.pumpAndSettle();
      expect(app.routines.routines.map((r) => r.name), ['Push']);
      await syncHere(tester, app);
      await syncHere(tester, app);
    }

    Future<void> expectOnAnotherPhone(WidgetTester tester, AppHarness app) async {
      final other = await SyncPhone.open('B', remote: app.remote);
      try {
        await other.signIn(tester);
        await drive(tester, other.sync.syncNow());
        await SyncPhone.settle(tester);
        expect(other.routines.routines.map((r) => r.name), ['Push']);
        expect(other.routines.itemsFor(other.routines.routines.single.id).map((i) => i.exerciseId),
            ['seed-bench-press']);
      } finally {
        await other.close();
      }
    }

    testWidgets('undone before any sync: back as it was', (tester) async {
      final app = await synced(tester);
      await deleteAndUndo(tester, app, syncFirst: false);
      expect(app.routines.routines.map((r) => r.name), ['Push'], reason: 'the next sync kept it');
      expect(app.routines.find('push'), isNotNull, reason: 'the delete never left the phone');
      expect(app.remote.doc('uid-1', 'routines', 'push')?['deleted'], isFalse);
      await expectOnAnotherPhone(tester, app);
    });

    testWidgets('undone after its delete reached the account: back under a new id', (tester) async {
      final app = await synced(tester);
      await deleteAndUndo(tester, app, syncFirst: true);
      expect(app.routines.routines.map((r) => r.name), ['Push'], reason: 'the next sync kept it');
      final copy = app.routines.routines.single.id;
      expect(copy, isNot('push'), reason: 'a delete in the account is final');
      expect(app.remote.doc('uid-1', 'routines', copy)?['deleted'], isFalse);
      await expectOnAnotherPhone(tester, app);
    });

    testWidgets('undone as a guest: signing in later keeps it', (tester) async {
      final app = await pumpApp(tester);
      await app.routines.save(Routine(id: 'push', name: 'Push', createdAt: clock.now()), const [
        RoutineExercise(
          id: 'push-item-0',
          routineId: 'push',
          exerciseId: 'seed-bench-press',
          targetSets: 3,
          targetReps: 8,
          targetWeight: 60,
          orderInRoutine: 0,
        ),
      ]);
      unawaited(deleteRoutineWithUndo(tester.element(find.byType(MainShell)), app.routines.find('push')!));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Undo'));
      await tester.pumpAndSettle();
      await signIn(tester, app);
      await syncHere(tester, app);
      expect(app.routines.find('push'), isNotNull);
      expect(app.remote.doc('uid-1', 'routines', 'push')?['deleted'], isFalse);
    });

    // A program's Undo after its delete went up: the program comes back as
    // a new one, its day with it (kept, or deleted with it), here and on
    // another phone.
    Future<void> programUndoneAfterSync(WidgetTester tester, {required bool withRoutines}) async {
      final app = await synced(tester);
      final program = await app.routines.createProgram('My plan', ['push']);
      await syncHere(tester, app);
      final removed = await app.routines.deleteProgram(program.id, withRoutines: withRoutines);
      await syncHere(tester, app);
      expect(app.remote.doc('uid-1', 'programs', program.id)?['deleted'], isTrue, reason: 'the delete went up');
      await app.routines.restore(removed);
      await tester.pumpAndSettle();
      final copy = app.routines.programs.single;
      expect(copy.id, isNot(program.id), reason: 'a delete in the account is final');
      expect(copy.name, 'My plan');
      expect(copy.isActive, isTrue);
      expect(app.routines.routinesIn(copy.id).map((r) => r.name), ['Push']);
      await syncHere(tester, app);
      await syncHere(tester, app);
      expect(app.routines.programs.map((p) => p.id), [copy.id], reason: 'the next syncs kept it');
      expect(app.routines.routinesIn(copy.id).map((r) => r.name), ['Push']);
      expect(app.remote.doc('uid-1', 'programs', copy.id)?['deleted'], isFalse);
      final other = await SyncPhone.open('B', remote: app.remote);
      try {
        await other.signIn(tester);
        await drive(tester, other.sync.syncNow());
        await SyncPhone.settle(tester);
        expect(other.routines.programs.map((p) => p.name), ['My plan']);
        expect(other.routines.routinesIn(copy.id).map((r) => r.name), ['Push']);
      } finally {
        await other.close();
      }
    }

    testWidgets("a program's Undo after its delete reached the account: back as a new program with its days",
        (tester) async {
      await programUndoneAfterSync(tester, withRoutines: false);
    });

    testWidgets("a program deleted with its routines, undone after a sync: both back under new ids", (tester) async {
      await programUndoneAfterSync(tester, withRoutines: true);
    });

    testWidgets("a program's last day undone after its delete reached the account: back in it, running again",
        (tester) async {
      final app = await synced(tester);
      final program = await app.routines.createProgram('My plan', ['push']);
      await syncHere(tester, app);
      final removed = await app.routines.delete('push');
      expect(app.routines.findProgram(program.id)?.isActive, isFalse, reason: 'left with no day, it ended');
      await syncHere(tester, app);
      await app.routines.restore(removed);
      await tester.pumpAndSettle();
      final day = app.routines.routines.single;
      expect(day.id, isNot('push'));
      expect(day.programId, program.id);
      expect(app.routines.findProgram(program.id)?.isActive, isTrue);
      await syncHere(tester, app);
      expect(app.remote.doc('uid-1', 'programs', program.id)?['archivedAt'], isNull);
      expect(app.remote.doc('uid-1', 'routines', day.id)?['programId'], program.id);
    });
  });

  // A set deleted (History's, the workout's) or a measurement, and its Undo
  // tapped, stays as a routine does: the next push doesn't send the delete
  // after all, and one sent already leaves it back under a new id.
  group("a deleted set's or measurement's Undo wins", () {
    Future<AppHarness> synced(WidgetTester tester, {bool bodyData = false}) async {
      final app = await pumpApp(tester, seed: _seedTwoSets);
      await app.account.recordConsent(bodyData: bodyData);
      app.auth.addAccount(email: syncEmail, password: syncPassword);
      app.auth.signInAs(syncEmail);
      await tester.pumpAndSettle();
      await syncHere(tester, app);
      expect(app.remote.doc('uid-1', 'sets', 'done-2')?['deleted'], isFalse);
      return app;
    }

    Future<List<String>> stored(AppHarness app) async =>
        [for (final s in await app.sessions.getSetsForSession('done')) s.id];

    testWidgets('a set undone before any sync: back as it was, here and in the account', (tester) async {
      final app = await synced(tester);
      final removed = await app.history.deleteSet(app.history.setsFor('done').last);
      await app.history.restoreSet(removed);
      await syncHere(tester, app);
      await syncHere(tester, app);
      expect(await stored(app), ['done-1', 'done-2'], reason: 'the next sync kept it');
      expect(app.remote.doc('uid-1', 'sets', 'done-2')?['deleted'], isFalse);
    });

    testWidgets('a set undone after its delete reached the account: back under a new id', (tester) async {
      final app = await synced(tester);
      final removed = await app.history.deleteSet(app.history.setsFor('done').last);
      await syncHere(tester, app);
      expect(app.remote.doc('uid-1', 'sets', 'done-2')?['deleted'], isTrue, reason: 'the delete went up');
      await app.history.restoreSet(removed);
      await syncHere(tester, app);
      await syncHere(tester, app);
      final ids = await stored(app);
      expect(ids, hasLength(2), reason: 'the next sync kept it');
      expect(ids, isNot(contains('done-2')), reason: 'a delete in the account is final');
      expect(app.history.setsFor('done').map((s) => s.id), ids);
      expect(app.remote.doc('uid-1', 'sets', ids.last)?['deleted'], isFalse);
      expect(app.remote.doc('uid-1', 'sets', ids.last)?['setNumber'], 2);
    });

    testWidgets("a measurement undone before any sync stays, body data shared or not", (tester) async {
      final app = await synced(tester);
      final m = await app.body.add(kind: MeasurementKind.weight, value: 80, measuredAt: DateTime.now());
      await syncHere(tester, app);
      await app.body.delete(m.id);
      await app.body.restore(m);
      await syncHere(tester, app);
      await app.body.load();
      expect(app.body.measurements.map((e) => e.id), [m.id]);
    });

    testWidgets('a measurement undone after its delete reached the account: back under a new id', (tester) async {
      final app = await synced(tester, bodyData: true);
      final m = await app.body.add(kind: MeasurementKind.weight, value: 80, measuredAt: DateTime.now());
      await syncHere(tester, app);
      expect(app.remote.doc('uid-1', 'measurements', m.id)?['deleted'], isFalse);
      await app.body.delete(m.id);
      await syncHere(tester, app);
      expect(app.remote.doc('uid-1', 'measurements', m.id)?['deleted'], isTrue);
      final back = await app.body.restore(m);
      await syncHere(tester, app);
      await app.body.load();
      expect(back.id, isNot(m.id));
      expect(app.body.measurements.map((e) => (e.id, e.value)), [(back.id, 80.0)]);
      expect(app.remote.doc('uid-1', 'measurements', back.id)?['deleted'], isFalse);
    });
  });

  testWidgets('a routine twice after joining: "Keep them" closes the offer for good', (tester) async {
    final app = await joinWithATwin(tester);
    await tapVisible(tester, find.text('Keep them'));
    expect(find.text('A routine is here twice after joining your account.'), findsNothing);
    expect(app.routines.routines.where((r) => r.name == 'Push'), hasLength(2));
    expect(app.prefs.getBool(SyncController.kDuplicatesOffered), isNull);
  });

  group("a phone holding another account's workouts", () {
    testWidgets('asks first, and merges them into this account', (tester) async {
      final app = await pumpApp(tester, seed: _seedFinished);
      await app.syncEngine.attach('someone-else');
      await signIn(tester, app);
      expect(app.sync.status, BackupStatus.needsChoice);
      expect(app.remote.commits, 0, reason: 'nothing goes into the wrong account');

      await openBackup(tester);
      expect(find.text("This phone has another account's workouts"), findsOneWidget,
          reason: 'the choice opens by itself');
      await tester.tap(find.text('Merge them into $syncEmail'));
      await tester.pumpAndSettle();
      expect(find.text("This phone's workouts are joining your account."), findsOneWidget);
      expect(app.sync.status, BackupStatus.upToDate);
      expect(app.remote.docs('uid-1', 'sessions').keys, ['done']);
    });

    testWidgets('or erases them and downloads this account', (tester) async {
      final app = await pumpApp(tester, seed: _seedFinished);
      await app.syncEngine.attach('someone-else');
      await signIn(tester, app);
      await openBackup(tester);
      await tester.tap(find.text('Erase them from this phone'));
      await tester.pumpAndSettle();
      expect(find.text("Erase this phone's workouts?"), findsOneWidget);
      await tester.tap(inDialog('Erase'));
      await tester.pumpAndSettle();
      expect(find.text("This phone's workouts were erased. Your account is downloading."), findsOneWidget);
      expect(app.history.sessions, isEmpty, reason: 'the stores read again');
      expect(app.remote.docs('uid-1', 'sessions'), isEmpty, reason: 'none of it was uploaded');
    });
  });

  testWidgets("another phone's workout in progress is read-only until Continue here", (tester) async {
    final app = await pumpApp(tester, seed: (db) async {
      final repo = SessionRepository(db);
      await repo.insertSession(WorkoutSession(
        id: 'elsewhere',
        date: DateTime.now().subtract(const Duration(minutes: 20)),
        durationSeconds: 0,
        name: 'Legs',
        deviceId: 'install-other',
      ));
      await repo.insertSet(_set('elsewhere-1', 'elsewhere'));
    });
    expect(find.text('In progress on another phone'), findsOneWidget);
    expect(find.textContaining('1 set so far'), findsOneWidget);
    expect(find.text('Resume'), findsNothing, reason: 'nothing here changes it');
    expect(find.text('Discard'), findsNothing);

    await tester.tap(find.widgetWithText(GlassButton, 'Continue here'));
    await tester.pumpAndSettle();
    expect(find.text('Continue here?'), findsOneWidget);
    await tester.tap(inDialog('Continue here'));
    await tester.pumpAndSettle();
    expect(find.byType(ActiveSessionScreen), findsOneWidget, reason: 'opened here');
    expect((await app.sessions.getSession('elsewhere'))!.deviceId, testInstallId);
  });

  testWidgets('a workout continued on another phone closes here, with a snackbar', (tester) async {
    final app = await pumpApp(tester, seed: (db) async {
      final repo = SessionRepository(db);
      await repo.insertSession(WorkoutSession(
        id: 'live',
        date: DateTime.now().subtract(const Duration(minutes: 20)),
        durationSeconds: 0,
        name: 'Legs',
        deviceId: testInstallId,
      ));
      await repo.insertSet(_set('live-1', 'live'));
    });
    await signIn(tester, app);
    expect(app.remote.docs('uid-1', 'sessions').keys, ['live']);
    await tester.tap(find.text('Resume'));
    await tester.pumpAndSettle();
    expect(find.byType(ActiveSessionScreen), findsOneWidget);

    final other = await SyncPhone.open('B', remote: app.remote);
    try {
      await other.signIn(tester);
      await SyncPhone.settle(tester);
      await other.sync.workoutHooks.continueHere('live');
      await SyncPhone.settle(tester);
    } finally {
      await other.close();
    }
    await syncHere(tester, app);
    expect(find.byType(ActiveSessionScreen), findsNothing);
    expect(find.text('This workout continued on another phone. Its sets are saved.'), findsOneWidget);
    expect(find.text('In progress on another phone'), findsOneWidget, reason: 'Home shows it as elsewhere');
  });

  testWidgets("a routine edited on both phones: the snackbar names the one that was replaced", (tester) async {
    final app = await pumpApp(tester);
    await signIn(tester, app);
    final other = await SyncPhone.open('B', remote: app.remote);
    try {
      await other.signIn(tester);
      final r = await other.saveRoutine('Push');
      await drive(tester, other.sync.syncNow());
      await syncHere(tester, app);
      expect(app.routines.find(r.id)!.name, 'Push');

      // This phone's edit waits for its next sync; the other phone's later
      // edit gets there first.
      await app.routines.save(app.routines.find(r.id)!.copyWith(name: 'Push (mine)'), app.routines.itemsFor(r.id));
      await wallClockTick(tester);
      await other.saveRoutine('Push day', id: r.id);
      await drive(tester, other.sync.syncNow());
    } finally {
      await other.close();
    }
    await syncHere(tester, app);
    expect(find.text("'Push day' was updated from your other phone."), findsOneWidget);
  });

  testWidgets("Home's cloud-off icon shows only after a day of failed backups", (tester) async {
    final app = await pumpApp(tester, seed: _seedFinished);
    app.remote.offline = true;
    await signIn(tester, app);
    expect(find.byType(SyncTroubleButton), findsOneWidget);
    expect(find.byIcon(Icons.cloud_off_rounded), findsNothing);
    await tester.pump(const Duration(hours: 23));
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.cloud_off_rounded), findsNothing, reason: 'a bad day is not yet a problem');
    await tester.pump(const Duration(hours: 1, minutes: 15));
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.cloud_off_rounded), findsOneWidget);
    expect(find.byTooltip("Backup hasn't worked for a day"), findsOneWidget);

    await tester.tap(find.byIcon(Icons.cloud_off_rounded));
    await tester.pumpAndSettle();
    expect(find.byType(AccountScreen), findsOneWidget);
    expect(find.textContaining('changes waiting, will back up when online'), findsOneWidget);
  });

  testWidgets("a lost sign-in: Settings' hub says so at once, Home's icon after a day", (tester) async {
    final app = await pumpApp(tester, seed: _seedFinished);
    await signIn(tester, app);
    app.auth.expireSession();
    await tester.pumpAndSettle();
    expect(app.sync.status, BackupStatus.needsSignIn);
    expect(find.byIcon(Icons.cloud_off_rounded), findsNothing, reason: 'not on Home at once');

    // The hub's Account row warns with an icon without adding subtext.
    await openSettings(tester);
    expect(
      find.descendant(
        of: find.byKey(SettingsScreen.accountKey),
        matching: find.byIcon(Icons.error_outline_rounded),
      ),
      findsOneWidget,
    );
    await tester.tap(find.byKey(SettingsScreen.accountKey));
    await tester.pumpAndSettle();
    expect(find.text('Sign in again to resume backup'), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    await leaveSettings(tester);

    await tester.pump(const Duration(hours: 23));
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.cloud_off_rounded), findsNothing);
    await tester.pump(const Duration(hours: 1, minutes: 15));
    await tester.pumpAndSettle();
    expect(find.byTooltip('Backup paused: sign in again'), findsOneWidget);
    await tester.tap(find.byIcon(Icons.cloud_off_rounded));
    await tester.pumpAndSettle();
    expect(find.byType(AccountScreen), findsOneWidget);
    expect(find.text('Sign in again to resume backup'), findsOneWidget);
  });

  testWidgets('"Not now" on the merge-or-erase choice: the hub says backup is paused, Home after a day',
      (tester) async {
    final app = await pumpApp(tester, seed: _seedFinished);
    await app.syncEngine.attach('someone-else');
    await signIn(tester, app);
    await openBackup(tester);
    await tester.tap(find.text('Not now'));
    await tester.pumpAndSettle();
    await tester.pageBack();
    await tester.pumpAndSettle();
    await leaveSettings(tester);
    expect(find.byIcon(Icons.cloud_off_rounded), findsNothing, reason: 'the lifter chose to wait');

    const paused = "Backup paused: choose what happens to this phone's workouts";
    await openSettings(tester);
    expect(
      find.descendant(
        of: find.byKey(SettingsScreen.accountKey),
        matching: find.byIcon(Icons.error_outline_rounded),
      ),
      findsOneWidget,
    );
    await leaveSettings(tester);
    await tester.pump(const Duration(hours: 24, minutes: 15));
    await tester.pumpAndSettle();
    expect(find.byTooltip(paused), findsOneWidget);

    // Merging ends it everywhere.
    await tester.tap(find.byIcon(Icons.cloud_off_rounded));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Merge them into $syncEmail'));
    await tester.pumpAndSettle();
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.cloud_off_rounded), findsNothing);
    await openSettings(tester);
    expect(find.byIcon(Icons.error_outline_rounded), findsNothing);
  });
}
