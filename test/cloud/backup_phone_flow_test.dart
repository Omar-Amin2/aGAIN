// One backed-up phone for a free account, on screen (decisions.md, "Free vs
// Pro, revised before launch"; backup_phone.dart): this app is a phone that
// signs in where another phone (a SyncPhone on the same in-memory Firestore)
// already backs up. Once Pro is on sale it asks once, in Back up & sync,
// whether to back this phone up instead; before that nothing changes. The
// old phone's side is the snackbar at its next sync. Sync follows Pro as
// `main` links it (`linkSyncToPro`).
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:workout_tracker/db/repositories/session_repository.dart';
import 'package:workout_tracker/l10n/l10n.dart';
import 'package:workout_tracker/models/set_entry.dart';
import 'package:workout_tracker/models/workout_session.dart';
import 'package:workout_tracker/screens/account_screen.dart';
import 'package:workout_tracker/screens/pro_screen.dart';
import 'package:workout_tracker/screens/settings_screen.dart';
import 'package:workout_tracker/state/account_links.dart';
import 'package:workout_tracker/state/settings_controller.dart';
import 'package:workout_tracker/state/sync_controller.dart';
import 'package:workout_tracker/widgets/buttons.dart';

import '../support/arabic_audit.dart';
import '../support/harness.dart';
import '../support/navigation.dart';
import '../support/sync_phone.dart';

/// A finished workout on this phone, with one set.
Future<void> _seedFinished(Database db) async {
  final repo = SessionRepository(db);
  final start = DateTime.now().subtract(const Duration(days: 1));
  await repo.insertSession(WorkoutSession(id: 'done', date: start, durationSeconds: 0, name: 'Push here'));
  await repo.insertSet(SetEntry(
    id: 'done-1',
    sessionId: 'done',
    exerciseId: 'seed-bench-press',
    actualReps: 5,
    actualWeight: 60,
    setNumber: 1,
    loggedAt: start,
  ));
  await repo.finishSession('done', 3600, start.add(const Duration(hours: 1)));
}

void main() {
  /// The app with sync following Pro, [onSale] or not (a release build
  /// before Pro is sold).
  Future<AppHarness> app(
    WidgetTester tester, {
    bool onSale = true,
    Future<void> Function(Database db)? seed,
    Map<String, Object> prefs = const {},
  }) async {
    final app = await pumpApp(tester, proOnSale: onSale, seed: seed, prefs: prefs);
    addTearDown(linkSyncToPro(app.pro, app.sync));
    return app;
  }

  /// Phone B backs a workout up to the account first.
  Future<void> otherPhoneBacksUp(WidgetTester tester, AppHarness app) async {
    final other = await SyncPhone.open('B', remote: app.remote);
    try {
      await other.signIn(tester);
      final s = await other.startWorkout(name: 'Legs on B');
      await other.logSet(s);
      await other.finishWorkout(s);
      await SyncPhone.settle(tester);
    } finally {
      await other.close();
    }
  }

  Future<void> openAccount(WidgetTester tester) async {
    await openSettingsGroup(tester, SettingsGroup.data);
    await tester.tap(find.text('Back up & sync'));
    await tester.pumpAndSettle();
  }

  /// Agrees and signs in to [syncEmail], as the account screen would.
  Future<void> signIn(WidgetTester tester, AppHarness app) async {
    await app.account.recordConsent(bodyData: false);
    app.auth.addAccount(email: syncEmail, password: syncPassword);
    app.auth.signInAs(syncEmail);
    await tester.pumpAndSettle();
  }

  Finder inSheet(Finder f) => find.descendant(of: find.byType(BottomSheet), matching: f);

  const question = 'Back up this phone?';
  const proLine = 'Live sync on all your phones is Pro.';

  testWidgets('once Pro is on sale, a free second phone is asked once; Yes restores the account here',
      (tester) async {
    final a = await app(tester);
    await otherPhoneBacksUp(tester, a);
    await openAccount(tester);
    await signIn(tester, a);

    expect(find.text(question), findsOneWidget, reason: 'asked by itself, once');
    expect(find.text("Your free account backs up one phone. Right now that's Phone B."), findsOneWidget);
    expect(inSheet(find.text(proLine)), findsOneWidget, reason: 'Back up & sync from Settings may say so');
    expect(a.history.sessions, isEmpty, reason: 'nothing downloaded before the answer');

    await tester.tap(inSheet(find.widgetWithText(PrimaryButton, 'Back up this phone')));
    await tester.pumpAndSettle();
    expect(find.text(question), findsNothing);
    expect(a.history.sessions.map((w) => w.name), ['Legs on B'], reason: 'restored here');
    expect(a.sync.status, BackupStatus.upToDate);
    expect(find.text('This is the phone your account backs up.'), findsOneWidget);
    expect(a.remote.headData('uid-1')!['backupDevice'], testInstallId);
  });

  testWidgets('Not now keeps it unsynced; Back up & sync and Settings say which phone backs up, and offer it',
      (tester) async {
    final a = await app(tester);
    await otherPhoneBacksUp(tester, a);
    await openAccount(tester);
    await signIn(tester, a);
    await tester.tap(inSheet(find.text('Not now')));
    await tester.pumpAndSettle();

    expect(find.text('Not backed up: your account backs up Phone B'), findsOneWidget);
    expect(find.text("Your free account backs up one phone. This phone keeps its workouts but doesn't back up."),
        findsOneWidget);
    expect(find.text(proLine), findsOneWidget);
    expect(a.history.sessions, isEmpty);

    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.text('$syncEmail. Not backed up: your account backs up Phone B'), findsOneWidget, reason: "Settings' row");
    await tester.tap(find.text('Back up & sync'));
    await tester.pumpAndSettle();
    expect(find.text(question), findsNothing, reason: 'asked once');

    // The link goes to Pro, and back.
    await tester.ensureVisible(find.text('See what Pro adds'));
    // The row above it made the page long enough that its scroll extent settles a frame late.
    await tester.pumpAndSettle();
    await tester.tap(find.text('See what Pro adds'));
    await tester.pumpAndSettle();
    expect(find.byType(ProScreen), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();

    // Still there to choose.
    await tester.ensureVisible(find.widgetWithText(TextButton, 'Back up this phone'));
    await tester.tap(find.widgetWithText(TextButton, 'Back up this phone'));
    await tester.pumpAndSettle();
    await tester.tap(inSheet(find.widgetWithText(PrimaryButton, 'Back up this phone')));
    await tester.pumpAndSettle();
    expect(a.history.sessions.map((w) => w.name), ['Legs on B']);
    expect(find.text('This is the phone your account backs up.'), findsOneWidget);
  });

  testWidgets("from Welcome's restore (a first-run flow) the question has no Pro line", (tester) async {
    final a = await app(tester);
    await otherPhoneBacksUp(tester, a);
    final nav = tester.state<NavigatorState>(find.byType(Navigator).first);
    nav.push(AccountScreen.route(controller: a.account, signIn: true));
    await tester.pumpAndSettle();
    await signIn(tester, a);
    expect(find.text(question), findsOneWidget);
    expect(find.text(proLine), findsNothing);
    await tester.tap(inSheet(find.text('Not now')));
    await tester.pumpAndSettle();
    expect(find.text('Not backed up: your account backs up Phone B'), findsOneWidget);
    expect(find.text(proLine), findsNothing, reason: 'nor on the screen behind it');
  });

  testWidgets('before Pro is on sale nothing changes: a second phone syncs live, with no question',
      (tester) async {
    final a = await app(tester, onSale: false);
    await otherPhoneBacksUp(tester, a);
    await openAccount(tester);
    await signIn(tester, a);
    expect(find.text(question), findsNothing);
    expect(a.history.sessions.map((w) => w.name), ['Legs on B']);
    expect(find.text('Backed up · just now'), findsOneWidget);
    expect(find.text(proLine), findsNothing);
  });

  testWidgets('the old phone hears once, at its next sync, that the backup moved; its workouts stay',
      (tester) async {
    final a = await app(tester, seed: _seedFinished);
    await signIn(tester, a);
    expect(a.sync.backsUpHere, isTrue);
    expect(a.remote.docs('uid-1', 'sessions').keys, ['done']);

    final other = await SyncPhone.open('B', remote: a.remote);
    try {
      await other.signIn(tester);
      await SyncPhone.settle(tester);
      expect(await drive(tester, other.sync.backUpThisPhone()), isTrue);
      await SyncPhone.settle(tester);
    } finally {
      await other.close();
    }

    await drive(tester, a.sync.syncNow());
    await tester.pumpAndSettle();
    expect(find.text('Backup moved to Phone B. Everything stays on this phone.'), findsOneWidget);
    expect(a.history.sessions.map((w) => w.id), ['done']);
    await tester.tap(find.text('Details'));
    await tester.pumpAndSettle();
    expect(find.byType(AccountScreen), findsOneWidget);
    expect(find.textContaining('The backup moved to Phone B.'), findsOneWidget);
    expect(find.text('Back up this phone again?'), findsNothing, reason: 'told, not asked');
  });

  testWidgets('in Arabic: the question and Back up & sync have no English left', (tester) async {
    await L10n.init();
    addTearDown(L10n.reset);
    final a = await app(tester, prefs: {SettingsController.languageKey: 'arabic'});
    await otherPhoneBacksUp(tester, a);
    await signIn(tester, a);
    tester.state<NavigatorState>(find.byType(Navigator).first).push(AccountScreen.route(controller: a.account));
    await tester.pumpAndSettle();
    expect(find.text(tr(question)), findsOneWidget, reason: 'not asked yet: Back up & sync asks');
    // The account's email, and the stores and processor the consent names.
    const kept = {'sam', 'example', 'com', 'App', 'Store', 'RevenueCat'};
    expect(englishOnScreen(tester, alsoKept: kept), isEmpty);
    await tester.tap(inSheet(find.text(tr('Not now'))));
    await tester.pumpAndSettle();
    expect(find.text(tr('Not backed up: your account backs up {0}', ['Phone B'])), findsOneWidget);
    expect(englishOnScreen(tester, alsoKept: kept), isEmpty);
  });
}
