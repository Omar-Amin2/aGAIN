import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/services/cloud/cloud_consent.dart';
import 'package:workout_tracker/services/cloud/fake_sync_remote.dart';
import 'package:workout_tracker/services/cloud/sync_engine.dart';
import 'package:workout_tracker/services/cloud/sync_models.dart';
import 'package:workout_tracker/services/cloud/sync_remote.dart';
import 'package:workout_tracker/services/cloud/sync_schema.dart';

import 'sync_harness.dart';

void main() {
  late TestClock clock;
  late FakeSyncRemote remote;
  late Device a;

  Future<Device> device(String name, {SyncLimits limits = const SyncLimits(), Duration skew = Duration.zero}) async {
    final d = Device(name, remote: remote, clock: clock, limits: limits, skew: skew);
    await d.install();
    await d.signIn();
    return d;
  }

  setUp(() async {
    clock = TestClock();
    remote = fakeRemote(clock);
    a = await device('A');
  });

  group('who may sync', () {
    test('a guest database syncs nothing', () async {
      final guest = Device('G', remote: remote, clock: clock);
      await guest.install();
      final s = await guest.startSession();
      await guest.logSet(s);
      final report = await guest.sync();
      expect(report.outcome, SyncOutcome.notAttached);
      expect(remote.commits + remote.reads, 0);
    });

    test('a database bound to another account waits for the merge-or-erase choice', () async {
      a.account = SyncAccount(uid: 'bob', consent: consent);
      expect((await a.sync()).outcome, SyncOutcome.ownerMismatch);
      expect(remote.commits + remote.reads, 0);
    });

    test('nothing is read or uploaded without a current consent', () async {
      await a.logSet(await a.startSession());
      a.account = const SyncAccount(uid: uid, consent: null);
      expect((await a.sync()).outcome, SyncOutcome.noConsent);
      a.account = SyncAccount(uid: uid, consent: CloudConsent(version: 0, cloudAt: DateTime(2026)));
      expect((await a.sync()).outcome, SyncOutcome.noConsent);
      expect(remote.commits + remote.reads, 0);
      expect(a.store.outbox, hasLength(2));
    });
  });

  group('upload', () {
    test('sends the current row of every queued record and empties the outbox', () async {
      final s = await a.startSession();
      final e = await a.logSet(s, reps: 8, weightKg: 62.5);
      final report = await a.push();
      expect(report.outcome, SyncOutcome.synced);
      expect(report.pushed, 2);
      expect(report.pending, 0);
      expect(a.store.outbox, isEmpty);
      final doc = remote.doc(uid, 'sets', e)!;
      expect(doc, containsPair('reps', 8));
      expect(doc, containsPair('weightKg', 62.5));
      expect(doc, containsPair('sessionId', s));
      expect(doc, containsPair('exerciseName', 'Bench Press'), reason: 'names are copied in for placeholders');
      expect(doc, containsPair('deviceId', 'install-A'));
      expect(doc, containsPair('deleted', false));
      expect(doc['updatedAt'], a.store.record(SyncEntity.set, e)!.updatedAt);
      final h = remote.headData(uid)!;
      expect(h['lastWriteDevice'], 'install-A');
      expect(h['consent'], consent.toFirestore(), reason: 'the consent is mirrored before the first upload');
    });

    test('uploads in batches that fit under the Firestore limit, with progress', () async {
      remote.maxBatchWrites = 202;
      final s = await a.startSession();
      for (var i = 0; i < 449; i++) {
        await a.logSet(s, setNumber: i + 1);
      }
      final progress = <SyncProgress>[];
      final report = await a.sync(direction: SyncDirection.pushOnly, onProgress: progress.add);
      expect(report.pushed, 450);
      expect(remote.commits, 3, reason: '200 + 200 + 50, one head write each');
      expect(remote.docs(uid, 'sets'), hasLength(449));
      expect(progress.map((p) => p.done), [200, 400, 450]);
      expect(progress.last.fraction, 1.0);
    });

    test('offline: changes stay queued, a failed commit counts the attempt, then they go up', () async {
      final s = await a.startSession();
      await a.logSet(s);
      remote.offline = true;
      final failed = await a.push();
      expect(failed.outcome, SyncOutcome.offline);
      expect(failed.retryAfter, const Duration(seconds: 2));
      expect(failed.pending, 2);
      expect((await a.push()).retryAfter, const Duration(seconds: 4), reason: 'backs off');
      // The head is read first, so offline stops a push before the commit;
      // a connection lost during the commit counts against each change.
      remote.offline = false;
      remote.failNextCommit(SyncErrorKind.network);
      expect((await a.push()).outcome, SyncOutcome.offline);
      expect(a.store.outbox.every((e) => e.attempts == 1 && e.lastError == 'network'), isTrue);
      final ok = await a.push();
      expect(ok.outcome, SyncOutcome.synced);
      expect(ok.pending, 0);
      expect(remote.docs(uid, 'sets'), hasLength(1));
    });

    test('a lost acknowledgement is replayed harmlessly', () async {
      final s = await a.startSession();
      final e = await a.logSet(s);
      remote.failNextCommit(SyncErrorKind.network, afterApplying: true);
      expect((await a.push()).outcome, SyncOutcome.offline);
      expect(remote.doc(uid, 'sets', e), isNotNull, reason: 'the server applied it');
      final before = remote.doc(uid, 'sets', e);
      final replay = await a.push();
      expect(replay.outcome, SyncOutcome.synced);
      expect(replay.pending, 0);
      expect(remote.docs(uid, 'sets'), hasLength(1));
      expect({...remote.doc(uid, 'sets', e)!}..remove('serverUpdatedAt'), {...before!}..remove('serverUpdatedAt'));
    });

    test('a change made while its upload is in flight is not acked away', () async {
      final s = await a.startSession();
      final e = await a.logSet(s, reps: 5);
      final uploaded = <Object?>[];
      var once = true;
      remote.beforeCommit = (writes) async {
        uploaded.addAll([for (final w in writes) if (w.id == e) w.fields!['reps']]);
        if (!once) return;
        once = false;
        await a.editSet(e, reps: 6); // the user fixes the reps mid-upload
      };
      final report = await a.push();
      // The ack of the first batch left the newer entry alone, so the edit
      // went up in a second batch of the same run.
      expect(uploaded, [5, 6]);
      expect(remote.doc(uid, 'sets', e)!['reps'], 6);
      expect(report.pending, 0);
    });

    test("a session with no sets waits, then goes up with its first set", () async {
      final s = await a.startSession();
      final empty = await a.push();
      expect(remote.doc(uid, 'sessions', s), isNull);
      expect(empty.pending, 1);
      await a.logSet(s);
      await a.push();
      expect(remote.doc(uid, 'sessions', s), isNotNull);
      expect(a.store.outbox, isEmpty);
    });

    test('a timeout counts as offline (a commit made offline would otherwise wait forever)', () async {
      final slow = await device('S', limits: const SyncLimits(requestTimeout: Duration(milliseconds: 30)));
      await slow.logSet(await slow.startSession());
      remote.beforeCommit = (_) => Completer<void>().future;
      final report = await slow.push();
      expect(report.outcome, SyncOutcome.offline);
      expect(report.pending, 2);
    });

    test('lost access pauses sync and keeps the queue ("sign in again")', () async {
      await a.logSet(await a.startSession());
      remote.revokeAccess(uid);
      final report = await a.sync();
      expect(report.outcome, SyncOutcome.accessDenied);
      expect(report.pending, 2);
      expect(a.store.outbox.every((e) => e.attempts == 0), isTrue);
    });
  });

  group('refused writes', () {
    test('a stale write adopts the newer copy and reports the overwritten routine', () async {
      final b = await device('B');
      final r = await a.saveRoutine('Push', ['seed-bench']);
      await a.sync();
      await b.sync();
      await a.saveRoutine('Push A', ['seed-bench'], id: r);
      clock.advance(const Duration(seconds: 1));
      await b.saveRoutine('Push B', ['seed-bench', 'seed-row'], id: r);
      await b.sync();

      final report = await a.push(); // no pull first: the server refuses the older write
      expect(report.outcome, SyncOutcome.synced);
      expect(report.rejected, 0);
      expect(report.routinesOverwritten, {r});
      expect(a.store.record(SyncEntity.routine, r)!.fields['name'], 'Push B');
      expect(a.store.outbox, isEmpty);
      expect(remote.doc(uid, 'routines', r)!['name'], 'Push B');
    });

    test('an edit of something deleted elsewhere gives way to the tombstone', () async {
      final b = await device('B');
      final s = await a.startSession();
      final e = await a.logSet(s);
      await a.logSet(s, setNumber: 2);
      await a.sync();
      await b.sync();
      await b.store.remove(SyncEntity.set, e);
      await b.sync();
      await a.editSet(e, reps: 12);
      final report = await a.push();
      expect(report.rejected, 0);
      expect(a.store.record(SyncEntity.set, e), isNull);
      expect(a.store.tombstones, contains(SyncKey(SyncEntity.set, e)));
      expect(remote.doc(uid, 'sets', e)!['deleted'], isTrue);
    });

    test('a clock far ahead is refused, shown, and fixed by a re-stamp once the clock is right', () async {
      final fast = await device('F', skew: const Duration(days: 2));
      final s = await fast.startSession();
      await fast.logSet(s);
      final refused = await fast.push();
      expect(refused.rejected, 2, reason: 'never dropped silently');
      expect(fast.store.outbox.every((e) => e.retryAt != null && e.lastError!.startsWith('refused')), isTrue);
      expect(remote.docs(uid, 'sets'), isEmpty);

      fast.skew = Duration.zero; // the user fixes the date
      final fixed = await fast.push();
      expect(fixed.rejected, 0);
      expect(fixed.pending, 0);
      final doc = remote.doc(uid, 'sets', fast.sets.keys.single)!;
      expect(doc['updatedAt'], lessThanOrEqualTo(clock.ms + HybridClock.ceiling.inMilliseconds));
    });

    test('a refused entry waits out its backoff unless asked to retry now', () async {
      final fast = await device('F', skew: const Duration(days: 2));
      await fast.logSet(await fast.startSession());
      await fast.push();
      final commits = remote.commits;
      final waiting = await fast.sync(direction: SyncDirection.pushOnly, ignoreBackoff: false);
      expect(waiting.pending, 2);
      expect(remote.commits, commits, reason: 'nothing was due');
    });
  });

  group('body data (money.md §3.9)', () {
    test('the profile goes up only with the body-data consent', () async {
      await a.store.put(SyncEntity.profile, 'profile', {'heightCm': 180.0, 'weightKg': 80.0});
      await a.push();
      expect(remote.doc(uid, 'meta', 'profile'), isNull);
      expect(a.store.outbox, isEmpty, reason: 'held back, not left queued');

      a.account = SyncAccount(uid: uid, consent: bodyConsent);
      expect(await a.engine.enqueueBodyData(), 1);
      await a.push();
      expect(remote.doc(uid, 'meta', 'profile')!['heightCm'], 180.0);
    });

    test('withdrawing it erases the cloud copy and keeps the phone copy', () async {
      a.account = SyncAccount(uid: uid, consent: bodyConsent);
      await a.store.put(SyncEntity.profile, 'profile', {'heightCm': 180.0});
      await a.push();
      a.account = SyncAccount(uid: uid, consent: bodyOffConsent);
      await a.engine.purgeBodyData(uid);
      expect(remote.doc(uid, 'meta', 'profile'), isNull);
      expect(a.store.record(SyncEntity.profile, 'profile'), isNotNull);
    });
  });

  group('check-ins and the body-data consent', () {
    test("purgeBodyData clears a check-in's weightKg and inbody and queues it; its note and photoIds stay",
        () async {
      a.account = SyncAccount(uid: uid, consent: bodyConsent);
      await a.store.put(SyncEntity.checkin, 'c1', {
        'linkId': 'coach_alice',
        'submittedAt': clock.ms,
        'weightKg': 80.5,
        'inbody': {'bodyFat': 18.5},
        'note': 'good week',
        'photoIds': ['p1'],
        'measurementIds': ['m1'],
      });
      await a.store.put(SyncEntity.checkin, 'c2', {
        'linkId': 'coach_alice',
        'submittedAt': clock.ms,
        'note': 'photos only',
        'photoIds': ['p2'],
      });
      await a.push();
      expect(remote.doc(uid, 'checkins', 'c1')!['weightKg'], 80.5, reason: 'not body data: uploaded either way');
      expect(a.store.outbox, isEmpty);
      final before = a.store.record(SyncEntity.checkin, 'c1')!.updatedAt;

      clock.advance(const Duration(hours: 1));
      a.account = SyncAccount(uid: uid, consent: bodyOffConsent);
      await a.engine.purgeBodyData(uid);

      final c1 = a.store.record(SyncEntity.checkin, 'c1')!;
      expect((c1.fields['weightKg'], c1.fields['inbody']), (null, null));
      expect(c1.fields['note'], 'good week');
      expect(c1.fields['photoIds'], ['p1']);
      expect(c1.fields['measurementIds'], ['m1']);
      expect(c1.updatedAt, greaterThan(before));
      expect([for (final e in a.store.outbox) e.id], ['c1'], reason: 'c2 had no body values: not touched');

      await a.push();
      final doc = remote.doc(uid, 'checkins', 'c1')!;
      expect((doc['weightKg'], doc['inbody']), (null, null));
      expect(doc['note'], 'good week');
      expect(doc['photoIds'], ['p1']);
      expect(a.store.outbox, isEmpty);
      expect(remote.doc(uid, 'checkins', 'c2'), isNotNull);
    });
  });

  group('check-ins only the account has', () {
    test('purgeBodyData clears a check-in another phone wrote and this one never pulled', () async {
      remote.seed(uid, 'checkins', 'far', {
        'linkId': 'coach_alice',
        'submittedAt': clock.ms,
        'weightKg': 79.0,
        'inbody': {'bodyFat': 17.0},
        'note': 'from the other phone',
        'photoIds': ['p9'],
        'updatedAt': clock.ms,
        'deviceId': 'other',
        'deleted': false,
      });
      expect(a.store.record(SyncEntity.checkin, 'far'), isNull);
      a.account = SyncAccount(uid: uid, consent: bodyOffConsent);
      await a.engine.purgeBodyData(uid);
      await a.push();
      final doc = remote.doc(uid, 'checkins', 'far')!;
      expect((doc['weightKg'], doc['inbody']), (null, null));
      expect(doc['note'], 'from the other phone');
      expect(doc['photoIds'], ['p9']);
      expect(doc['linkId'], 'coach_alice');
      expect(a.store.outbox, isEmpty);
    });
  });

  group('limits', () {
    test('a daily write budget spreads a bulk upload over days (critic E10)', () async {
      final bulk = await device('K', limits: const SyncLimits(dailyWriteBudget: 50, pushBatchSize: 20));
      final s = await bulk.startSession();
      for (var i = 0; i < 100; i++) {
        await bulk.logSet(s, setNumber: i + 1);
      }
      final day1 = await bulk.push();
      expect(day1.outcome, SyncOutcome.budgetExhausted);
      expect(day1.retryAfter, isNotNull);
      expect(clock.now().toLocal().add(day1.retryAfter!).hour, 0, reason: 'retry when the budget refills');
      expect(day1.pushed, 46);
      expect(day1.pending, 55);
      expect(remote.writes, lessThanOrEqualTo(50));

      var days = 1;
      while (days < 5) {
        clock.advance(const Duration(days: 1));
        days++;
        final writesBefore = remote.writes;
        final report = await bulk.push();
        expect(remote.writes - writesBefore, lessThanOrEqualTo(50));
        if (report.outcome == SyncOutcome.synced) break;
      }
      expect(days, 3, reason: '101 records and their head writes need three days of 50');
      expect(bulk.store.outbox, isEmpty);
      expect(remote.docs(uid, 'sets'), hasLength(100));
    });

    test('the device health document is written at most hourly (money.md §3.11)', () async {
      final s = await a.startSession();
      await a.logSet(s);
      clock.advance(const Duration(minutes: 3));
      await a.logSet(s, setNumber: 2);
      await a.push();
      final health = remote.doc(uid, 'meta', 'device_install-A')!;
      expect(health['pendingCount'], 3);
      expect(health['oldestPendingAgeSec'], 180);
      expect(health['appVersion'], '1.0.0');
      final written = health['serverUpdatedAt'];

      await a.logSet(s, setNumber: 3);
      await a.push();
      expect(remote.doc(uid, 'meta', 'device_install-A')!['serverUpdatedAt'], written);
      clock.advance(const Duration(hours: 1));
      await a.logSet(s, setNumber: 4);
      await a.push();
      expect(remote.doc(uid, 'meta', 'device_install-A')!['serverUpdatedAt'], isNot(written));
    });
  });

  group('sign-out during an upload (money.md §3.10)', () {
    test('stops after the batch in flight, then clears the account', () async {
      final d = await device('D', limits: const SyncLimits(pushBatchSize: 10));
      final s = await d.startSession();
      for (var i = 0; i < 30; i++) {
        await d.logSet(s, setNumber: i + 1);
      }
      Future<void>? signOut;
      remote.beforeCommit = (_) async {
        signOut ??= d.engine.detach(); // not awaited: it waits for the sync to stop
      };
      final report = await d.push();
      await signOut;
      expect(report.outcome, SyncOutcome.cancelled);
      expect(remote.commits, 1);
      expect(d.store.state.ownerUid, isNull);
      expect(d.store.outbox, isEmpty);
      expect(d.sets, hasLength(30), reason: 'sign-out keeps the workouts by default');
      expect((await d.sync()).outcome, SyncOutcome.notAttached);
    });

    test("the pending count is what 'changes not backed up yet' shows", () async {
      await a.logSet(await a.startSession());
      expect(await a.engine.pendingCount(), 2);
      await a.push();
      expect(await a.engine.pendingCount(), 0);
    });
  });

  test('attach is idempotent and reports the initial upload size', () async {
    final g = Device('G', remote: remote, clock: clock);
    await g.install();
    final s = await g.startSession();
    await g.logSet(s);
    await g.logSet(s, setNumber: 2);
    await g.store.put(SyncEntity.exercise, 'seed-bench', {'notes': 'elbows in'});
    final first = await g.signIn();
    expect(first.alreadyAttached, isFalse);
    expect(first.enqueued, 4, reason: 'session, two sets and the library note; untouched library rows stay');
    final again = await g.engine.attach(uid);
    expect(again.alreadyAttached, isTrue);
    expect(g.store.outbox, hasLength(4));
    expect(AttachMode.values, hasLength(2));
  });
}
