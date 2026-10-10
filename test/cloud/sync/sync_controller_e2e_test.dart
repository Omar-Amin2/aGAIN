import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:workout_tracker/services/cloud/fake_sync_remote.dart';
import 'package:workout_tracker/state/account_controller.dart';
import 'package:workout_tracker/state/sync_controller.dart';

import '../../support/sync_phone.dart';

/// Two phones end to end, each wired as `main` wires it: the app's v7
/// database (real triggers) with its repositories and stores, the sync
/// engine on `SqliteSyncStore`, the account on `FakeAuthService` and a
/// `SyncController` following both, over one `FakeSyncRemote` (an in-memory
/// Firestore that enforces firestore.rules). Then the account's sign-out,
/// deletion and withdrawal against a sync in flight: their order decides
/// whether anything is left behind.
void main() {
  late FakeSyncRemote remote;
  late SharedPreferences prefs;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
  });

  /// Phones A and B on a fresh remote, both signed in to one account and
  /// settled; closed when [body] ends, so no timer outlives the test.
  Future<void> withPhones(
    WidgetTester tester,
    Future<void> Function(SyncPhone a, SyncPhone b) body, {
    bool signIn = true,
  }) async {
    remote = testRemote();
    final a = await SyncPhone.open('A', remote: remote, prefs: prefs);
    final b = await SyncPhone.open('B', remote: remote);
    try {
      if (signIn) {
        await a.signIn(tester);
        await b.signIn(tester);
        await SyncPhone.settle(tester);
      }
      await body(a, b);
    } finally {
      await a.close();
      await b.close();
    }
  }

  String uid(SyncPhone p) => p.account.user!.uid;
  Future<void> settle(WidgetTester tester) => SyncPhone.settle(tester);

  /// "Back up now" on [p], waited for while fake time moves.
  Future<void> syncNow(WidgetTester tester, SyncPhone p) async {
    await drive(tester, p.sync.syncNow());
    await settle(tester);
  }

  Future<List<(int, String)>> numbers(SyncPhone p, String sessionId) async => [
    for (final s in await p.sessions.getSetsForSession(sessionId)) (s.setNumber, s.id),
  ]..sort((x, y) => x.$1 != y.$1 ? x.$1.compareTo(y.$1) : x.$2.compareTo(y.$2));

  group('two phones', () {
    testWidgets('a workout logged on one phone is on the other; edits and deletes follow', (tester) async {
      await withPhones(tester, (a, b) async {
        expect(uid(a), uid(b), reason: 'one account');
        final push = await a.saveRoutine('Push');
        final s = await a.startWorkout(routineId: push.id, name: 'Push');
        await a.logSet(s);
        await tester.pump(const Duration(seconds: 1));
        await a.logSet(s, setNumber: 2, reps: 6);
        await a.finishWorkout(s);
        await settle(tester);
        expect(a.sync.pending, 0, reason: 'Finish synced at once');

        await syncNow(tester, b);
        expect(b.history.sessions.map((w) => w.id), [s], reason: "B's store reloaded");
        expect(b.history.setsFor(s).map((e) => e.actualReps), unorderedEquals([5, 6]));
        expect(b.routines.routines.map((r) => r.name), ['Push']);

        // An edit on B comes back to A.
        await wallClockTick(tester);
        await b.saveRoutine('Push day', id: push.id);
        await syncNow(tester, b);
        await syncNow(tester, a);
        expect(a.routines.find(push.id)!.name, 'Push day');

        // A delete on A reaches B, sets and all.
        await a.sessions.deleteSession(s);
        await a.history.load();
        await syncNow(tester, a);
        await syncNow(tester, b);
        expect(b.history.sessions, isEmpty);
        expect(await b.sessions.getSetsForSession(s), isEmpty);
        expect(remote.docs(uid(a), 'sessions')[s]!['deleted'], isTrue);
      });
    });

    testWidgets("another phone's workout is read-only here until Continue here; the first phone is told",
        (tester) async {
      await withPhones(tester, (a, b) async {
        final notices = <SyncNotice>[];
        a.sync.notices.listen(notices.add);
        final s = await a.startWorkout(name: 'Legs');
        final first = await a.logSet(s);
        await tester.pump(const Duration(seconds: 3)); // the 2 s push
        await settle(tester);

        await syncNow(tester, b);
        final onB = b.history.inProgress.single;
        expect(onB.id, s);
        expect(onB.deviceId, a.installId);
        expect(b.sync.workoutHooks.isWrittenHere(onB), isFalse, reason: '"In progress on another phone"');
        expect(a.sync.workoutHooks.isWrittenHere((await a.sessions.getSession(s))!), isTrue);

        // B takes it over. A, not synced yet, logs one more set meanwhile:
        // set 2, as B's next set will be.
        await b.sync.workoutHooks.continueHere(s);
        await settle(tester);
        expect(remote.docs(uid(a), 'sessions')[s]!['writerDeviceId'], b.installId);
        await tester.pump(const Duration(seconds: 1));
        final aSecond = await a.logSet(s, setNumber: 2);

        await syncNow(tester, a);
        expect(notices.whereType<WorkoutMovedNotice>().single.sessionId, s);
        expect(notices.whereType<WorkoutMovedNotice>().single.deleted, isFalse);
        expect(a.history.inProgress.map((w) => w.id), [s], reason: "A's store reloaded");
        expect(a.sync.workoutHooks.isWrittenHere(a.history.inProgress.single), isFalse,
            reason: 'A now shows it as on another phone');

        // B logs its set 2 after A's arrived, and finishes: one number each.
        await syncNow(tester, b);
        await tester.pump(const Duration(seconds: 1));
        final bSecond = await b.logSet(s, setNumber: 2);
        await b.finishWorkout(s);
        await settle(tester);
        await syncNow(tester, a);
        final expected = [(1, first), (2, aSecond), (3, bSecond)];
        expect(await numbers(b, s), expected, reason: 'numbered by logging order on Finish');
        expect(await numbers(a, s), expected, reason: 'the same on the other phone');
        expect(a.history.sessions.single.id, s, reason: 'finished on both');
      });
    });

    testWidgets("a routine edited on both: the newer edit wins, and the phone whose edit lost is told",
        (tester) async {
      await withPhones(tester, (a, b) async {
        final notices = <SyncNotice>[];
        a.sync.notices.listen(notices.add);
        final r = await a.saveRoutine('Pull');
        await syncNow(tester, a);
        await syncNow(tester, b);

        // A edits; its change waits for A's next sync (only a set or a
        // Finish pushes at once). B edits later and syncs first.
        await a.saveRoutine('Pull A', id: r.id);
        await wallClockTick(tester);
        await b.saveRoutine('Pull B', id: r.id);
        await syncNow(tester, b);

        await syncNow(tester, a);
        expect(a.routines.find(r.id)!.name, 'Pull B');
        expect(notices.whereType<RoutinesUpdatedNotice>().single.names, ['Pull B']);
        expect(remote.docs(uid(a), 'routines')[r.id]!['name'], 'Pull B');
      });
    });

    testWidgets("the next launch's prune removes this phone's empty workout, never the other's",
        (tester) async {
      await withPhones(tester, (a, b) async {
        final s = await a.startWorkout();
        final set = await a.logSet(s);
        await tester.pump(const Duration(seconds: 3));
        await settle(tester);
        await syncNow(tester, b);
        // The only set is deleted on A: an empty workout in progress, on both.
        await a.sessions.deleteSets([set], const []);
        await syncNow(tester, a);
        await syncNow(tester, b);
        expect(await b.sessions.getSetsForSession(s), isEmpty);

        await tester.pump(const Duration(hours: 2));
        expect(await b.sessions.pruneEmptySessions(deviceId: b.installId), 0, reason: "A's to prune");
        expect(await a.sessions.pruneEmptySessions(deviceId: a.installId), 1);
        await a.history.load();
        await syncNow(tester, a);
        await syncNow(tester, b);
        expect(await b.sessions.getSession(s), isNull, reason: "A's prune reached B");
      });
    });

    testWidgets('a guest phone joining the account merges both ways, nothing duplicated', (tester) async {
      await withPhones(tester, signIn: false, (a, b) async {
        await a.signIn(tester);
        await settle(tester);
        final sa = await a.startWorkout();
        await a.logSet(sa);
        await a.finishWorkout(sa);
        await settle(tester);

        // B logged as a guest before signing in.
        final sb = await b.startWorkout();
        await b.logSet(sb);
        await b.finishWorkout(sb);
        await b.history.load();
        await b.signIn(tester);
        await settle(tester);
        await syncNow(tester, a);

        for (final p in [a, b]) {
          expect(p.history.sessions.map((w) => w.id).toSet(), {sa, sb}, reason: p.name);
          expect(p.history.allSets, hasLength(2), reason: p.name);
        }
        expect(remote.docs(uid(a), 'sessions').keys.toSet(), {sa, sb});
      });
    });
  });

  group('leaving the account', () {
    /// Holds the next upload at the server's door until [release] completes.
    Completer<void> holdUploads({required Completer<void> inFlight}) {
      final release = Completer<void>();
      remote.beforeCommit = (_) async {
        if (!inFlight.isCompleted) inFlight.complete();
        await release.future;
      };
      return release;
    }

    int documentsLeft(String id) => [
      for (final c in FakeSyncRemote.syncedCollections) ...remote.docs(id, c).keys,
    ].length;

    testWidgets('sign-out stops the sync in flight first; nothing goes up afterwards', (tester) async {
      await withPhones(tester, (a, b) async {
        final id = uid(a);
        final s = await a.startWorkout();
        await a.logSet(s);
        final inFlight = Completer<void>();
        final release = holdUploads(inFlight: inFlight);
        await tester.pump(const Duration(seconds: 3)); // the 2 s push starts
        expect(inFlight.isCompleted, isTrue);

        final signingOut = a.account.signOut();
        await tester.pump(const Duration(milliseconds: 10));
        await a.logSet(s, setNumber: 2); // its 2 s push comes during the sign-out
        await tester.pump(const Duration(seconds: 3));
        release.complete();
        expect(await drive(tester, signingOut), isTrue);
        remote.beforeCommit = null;
        await settle(tester);

        expect(a.account.status, AccountStatus.signedOut);
        expect(await a.engine.boundAccount(), isNull, reason: 'let go of only after the engine stopped');
        expect(await a.engine.pendingCount(), 0);
        final commits = remote.commits;
        await a.logSet(s, setNumber: 3);
        await tester.pump(const Duration(minutes: 11));
        await settle(tester);
        expect(remote.commits, commits, reason: 'a guest uploads nothing');
        expect(remote.docs(id, 'sets'), hasLength(1), reason: 'only the batch that was already at the server');
        expect(await a.sessions.getSetsForSession(s), hasLength(3), reason: 'the workouts stay (U18)');
      });
    });

    testWidgets('sign-out removing the workouts: only once all is up, and the account keeps them',
        (tester) async {
      await withPhones(tester, (a, b) async {
        final id = uid(a);
        final s = await a.startWorkout();
        await a.logSet(s);
        await a.finishWorkout(s);
        await settle(tester);
        expect((await a.sync.checkRemoval()).allowed, isTrue);

        expect(await drive(tester, a.account.signOut(eraseLocalData: true)), isTrue);
        await settle(tester);
        expect(a.account.error, isNull);
        expect(await a.sessions.getSessions(), isEmpty, reason: 'removed from this phone');
        expect(a.history.sessions, isEmpty, reason: 'the stores read again');
        expect(remote.docs(id, 'sessions').keys, [s], reason: 'the account keeps it');
        expect(remote.docs(id, 'sessions')[s]!['deleted'], isFalse, reason: 'no delete went up');
        expect(await a.engine.boundAccount(), isNull);

        // Signing in again downloads it.
        await a.signIn(tester);
        await settle(tester);
        expect(a.history.sessions.map((w) => w.id), [s]);
        expect(a.history.setsFor(s), hasLength(1));
      });
    });

    testWidgets('deletion: the sync in flight and the push during it leave nothing in the cloud', (tester) async {
      await withPhones(tester, (a, b) async {
        final id = uid(a);
        final s = await a.startWorkout();
        await a.logSet(s);
        await a.finishWorkout(s);
        await settle(tester);
        await a.logSet(s, setNumber: 2);
        final inFlight = Completer<void>();
        final release = holdUploads(inFlight: inFlight);
        await tester.pump(const Duration(seconds: 3));
        expect(inFlight.isCompleted, isTrue, reason: 'the upload is on its way');

        final deleting = a.account.deleteAccount(eraseLocalData: true);
        await tester.pump(const Duration(milliseconds: 10));
        await a.logSet(s, setNumber: 3); // a set during the deletion: its 2 s push
        await tester.pump(const Duration(seconds: 3));
        release.complete();
        expect(await drive(tester, deleting), DeleteResult.deleted);
        remote.beforeCommit = null;
        await tester.pump(const Duration(minutes: 11));
        await settle(tester);

        expect(documentsLeft(id), 0, reason: 'erased after the last batch landed');
        expect(remote.headData(id), isNull);
        expect(await a.engine.boundAccount(), isNull);
        expect(await a.sessions.getSessions(), isEmpty, reason: '"Also erase workouts from this phone"');
        expect(a.history.sessions, isEmpty);
        expect(a.sync.status, BackupStatus.off);
      });
    });

    testWidgets('turning backup off stops sync first and erases the cloud copy; agreeing again uploads it all',
        (tester) async {
      await withPhones(tester, (a, b) async {
        final id = uid(a);
        final s = await a.startWorkout();
        await a.logSet(s);
        await a.finishWorkout(s);
        await settle(tester);
        await a.logSet(s, setNumber: 2);
        final inFlight = Completer<void>();
        final release = holdUploads(inFlight: inFlight);
        await tester.pump(const Duration(seconds: 3));

        final withdrawing = a.account.withdrawConsent();
        await tester.pump(const Duration(milliseconds: 10));
        release.complete();
        expect(await drive(tester, withdrawing), isTrue);
        remote.beforeCommit = null;
        await tester.pump(const Duration(minutes: 11));
        await settle(tester);
        expect(documentsLeft(id), 0);
        expect(a.sync.status, BackupStatus.off);
        expect(await a.sessions.getSetsForSession(s), hasLength(2), reason: 'the phone keeps its workouts');

        await a.account.recordConsent(bodyData: false);
        await settle(tester);
        expect(remote.docs(id, 'sets'), hasLength(2), reason: 'everything here went up again');
        expect(a.sync.status, BackupStatus.upToDate);
      });
    });
  });
}
