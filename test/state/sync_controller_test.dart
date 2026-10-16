import 'package:clock/clock.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:workout_tracker/db/repositories/body_measurement_repository.dart';
import 'package:workout_tracker/l10n/l10n.dart';
import 'package:workout_tracker/models/body_measurement.dart';
import 'package:workout_tracker/services/cloud/auth_service.dart';
import 'package:workout_tracker/services/cloud/fake_sync_remote.dart';
import 'package:workout_tracker/services/cloud/sync_models.dart';
import 'package:workout_tracker/services/cloud/sync_remote.dart';
import 'package:workout_tracker/state/account_controller.dart';
import 'package:workout_tracker/state/sync_controller.dart';
import 'package:workout_tracker/widgets/cloud_settings_card.dart';
import 'package:workout_tracker/widgets/sync_widgets.dart';

import '../support/sync_phone.dart';

/// The sync controller on one phone (money.md §3.7, §3.8): when it syncs,
/// what it says, and what it stops for. Two phones are in
/// `test/cloud/sync/sync_controller_e2e_test.dart`.
void main() {
  late FakeSyncRemote remote;
  late SharedPreferences prefs;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
  });

  /// One phone on a fresh remote; closed when [body] ends, so no timer
  /// outlives the test.
  Future<void> withPhone(WidgetTester tester, Future<void> Function(SyncPhone phone) body) async {
    remote = testRemote();
    final phone = await SyncPhone.open('A', remote: remote, prefs: prefs);
    try {
      await body(phone);
    } finally {
      await phone.close();
    }
  }

  String uid(SyncPhone phone) => phone.account.user!.uid;
  int commits() => remote.commits;
  Future<void> settle(WidgetTester tester) => SyncPhone.settle(tester);

  testWidgets('a guest never syncs; signing in binds the phone and backs up what it has', (tester) async {
    await withPhone(tester, (phone) async {
      final s = await phone.startWorkout();
      await phone.logSet(s);
      await phone.finishWorkout(s);
      await tester.pump(const Duration(minutes: 11));
      await settle(tester);
      expect(phone.sync.status, BackupStatus.off);
      expect(commits(), 0, reason: 'a guest uploads nothing');
      expect(await phone.engine.boundAccount(), isNull);

      await phone.signIn(tester);
      await settle(tester);
      expect(await phone.engine.boundAccount(), uid(phone));
      expect(remote.docs(uid(phone), 'sessions').keys, [s]);
      expect(remote.docs(uid(phone), 'sessions')[s]!['writerDeviceId'], phone.installId);
      expect(remote.docs(uid(phone), 'sets'), hasLength(1));
      expect(phone.sync.status, BackupStatus.upToDate);
      expect(phone.sync.pending, 0);
      expect(phone.sync.lastSyncedAt, isNotNull);
      expect(syncStatusLine(phone.sync), 'Backed up · just now');
      expect(CloudSettingsCard.backupSummary(phone.account, phone.sync), '$syncEmail. Backed up · just now');
      expect(prefs.getInt(SyncController.kLastSyncedAt), isNotNull);
    });
  });

  testWidgets('a set goes up 2 s after it is stored, one push for a burst', (tester) async {
    await withPhone(tester, (phone) async {
      await phone.signIn(tester);
      await settle(tester);
      final s = await phone.startWorkout();
      final before = commits();
      await phone.logSet(s);
      await tester.pump(const Duration(seconds: 1));
      await phone.logSet(s, setNumber: 2);
      await tester.pump(const Duration(milliseconds: 1500));
      expect(commits(), before, reason: 'the second set restarted the wait');
      await tester.pump(const Duration(milliseconds: 600));
      await settle(tester);
      expect(commits(), before + 1);
      expect(remote.docs(uid(phone), 'sets'), hasLength(2));
      expect(remote.docs(uid(phone), 'sessions').keys, [s]);
    });
  });

  testWidgets('Finish syncs at once; every 10 minutes in front; back from the background', (tester) async {
    await withPhone(tester, (phone) async {
      await phone.signIn(tester);
      await settle(tester);
      final s = await phone.startWorkout();
      await phone.logSet(s);
      await phone.finishWorkout(s);
      await settle(tester);
      expect(remote.docs(uid(phone), 'sessions')[s]!['finishedAt'], isNotNull, reason: 'no 2 s wait on Finish');

      // Another phone's write: the 10-minute sync pulls it.
      remote.seed(uid(phone), 'goals', 'g-remote', {
        'type': 'targetOneRepMax',
        'targetValue': 140,
        'targetExerciseId': 'seed-bench-press',
        'updatedAt': clock.now().millisecondsSinceEpoch,
        'deviceId': 'install-B',
        'deleted': false,
      });
      remote.seedHead(uid(phone), {...?remote.headData(uid(phone)), 'lastWriteAt': remote.nowMicros});
      await tester.pump(const Duration(minutes: 9));
      await settle(tester);
      expect(phone.goals.goals, isEmpty);
      await tester.pump(const Duration(minutes: 1));
      await settle(tester);
      expect(phone.goals.goals.map((g) => g.id), ['g-remote'], reason: 'pulled, and the store reloaded');

      // In the background: a push on the way out, no 10-minute sync, a full
      // sync on the way back.
      final s2 = await phone.startWorkout();
      await phone.logSet(s2);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await settle(tester);
      expect(remote.docs(uid(phone), 'sets'), hasLength(2), reason: 'pushed on pause, no 2 s wait');
      final away = commits();
      await tester.pump(const Duration(minutes: 30));
      await settle(tester);
      expect(commits(), away, reason: 'nothing runs in the background');
      remote.seed(uid(phone), 'goals', 'g-two', {
        'type': 'targetOneRepMax',
        'targetValue': 100,
        'targetExerciseId': 'seed-bench-press',
        'updatedAt': clock.now().millisecondsSinceEpoch,
        'deviceId': 'install-B',
        'deleted': false,
      });
      remote.seedHead(uid(phone), {...?remote.headData(uid(phone)), 'lastWriteAt': remote.nowMicros});
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await settle(tester);
      expect(phone.goals.goals.map((g) => g.id), containsAll(['g-remote', 'g-two']));
    });
  });

  testWidgets('offline: changes wait, the line says so, and the network coming back sends them', (tester) async {
    await withPhone(tester, (phone) async {
      await phone.signIn(tester);
      await settle(tester);
      remote.offline = true;
      phone.network.online = false;
      final s = await phone.startWorkout();
      await phone.logSet(s);
      await tester.pump(const Duration(seconds: 3));
      await settle(tester);
      expect(phone.sync.status, BackupStatus.waiting);
      expect(phone.sync.lastOutcome, SyncOutcome.offline);
      expect(phone.sync.pending, 2, reason: 'the workout and its set');
      expect(syncStatusLine(phone.sync), '2 changes waiting, will back up when online');
      // The line an Arabic lifter checks their data is safe by: no English in it.
      L10n.apply(AppLanguage.arabic);
      try {
        expect(syncStatusLine(phone.sync), 'تغييران بانتظار الرفع، ستُنسخ عند الاتصال بالإنترنت');
      } finally {
        L10n.reset();
      }
      expect(phone.sync.failingSince, isNotNull);
      expect(prefs.getInt(SyncController.kFailingSince), isNotNull);

      // The backoff retry fails too while offline; the network event sends it.
      await tester.pump(const Duration(seconds: 5));
      await settle(tester);
      expect(remote.docs(uid(phone), 'sets'), isEmpty);
      remote.offline = false;
      phone.network.online = true;
      await settle(tester);
      expect(remote.docs(uid(phone), 'sets'), hasLength(1));
      expect(phone.sync.status, BackupStatus.upToDate);
      expect(phone.sync.failingSince, isNull);
      expect(prefs.getInt(SyncController.kFailingSince), isNull);
    });
  });

  testWidgets('after a failure it tries again after the backoff, while in front', (tester) async {
    await withPhone(tester, (phone) async {
      await phone.signIn(tester);
      await settle(tester);
      remote.failNextCommit(SyncErrorKind.network);
      final s = await phone.startWorkout();
      await phone.logSet(s);
      await tester.pump(const Duration(seconds: 2));
      await settle(tester);
      expect(phone.sync.lastOutcome, SyncOutcome.offline);
      expect(remote.docs(uid(phone), 'sets'), isEmpty);
      // The engine's backoff after one failure is 2 s.
      await tester.pump(const Duration(seconds: 2));
      await settle(tester);
      expect(remote.docs(uid(phone), 'sets'), hasLength(1));
      expect(phone.sync.lastOutcome, SyncOutcome.synced);
    });
  });

  test('how long ago it backed up, in Arabic with no English word', () async {
    await L10n.init();
    final now = DateTime(2026, 10, 6, 18);
    L10n.apply(AppLanguage.arabic);
    addTearDown(L10n.reset);
    expect(backedUpAgo(now.subtract(const Duration(seconds: 20)), now), isNot(matches(RegExp('[A-Za-z]'))));
    expect(backedUpAgo(now.subtract(const Duration(minutes: 2)), now), 'منذ دقيقتان');
    expect(backedUpAgo(now.subtract(const Duration(minutes: 5)), now), 'منذ 5 دقائق');
    expect(backedUpAgo(now.subtract(const Duration(hours: 3)), now), 'منذ 3 ساعات');
    expect(backedUpAgo(DateTime(2026, 10, 5, 9), now), 'أمس');
    expect(backedUpAgo(DateTime(2026, 10, 2, 9), now), isNot(matches(RegExp('[A-Za-z]'))));
    L10n.reset();
    expect(backedUpAgo(now.subtract(const Duration(minutes: 5)), now), '5 minutes ago');
    expect(backedUpAgo(now.subtract(const Duration(hours: 1)), now), '1 hour ago');
    expect(backedUpAgo(DateTime(2026, 10, 5, 9), now), 'yesterday');
    expect(backedUpAgo(DateTime(2026, 10, 2, 9), now), 'Oct 2');
  });

  testWidgets("Home's cloud-off icon: only after a day of failures with changes waiting", (tester) async {
    await withPhone(tester, (phone) async {
      await phone.signIn(tester);
      await settle(tester);
      remote.offline = true;
      final s = await phone.startWorkout();
      await phone.logSet(s);
      await tester.pump(const Duration(seconds: 3));
      await settle(tester);
      expect(phone.sync.showsTrouble, isFalse, reason: 'a few seconds offline is nothing');
      await tester.pump(const Duration(hours: 23));
      await settle(tester);
      expect(phone.sync.showsTrouble, isFalse);
      await tester.pump(const Duration(hours: 1, minutes: 10));
      await settle(tester);
      expect(phone.sync.showsTrouble, isTrue);
      remote.offline = false;
      await drive(tester, phone.sync.syncNow());
      await settle(tester);
      expect(phone.sync.showsTrouble, isFalse);
    });
  });

  testWidgets('a refused sign-in asks to sign in again when Firebase agrees it is gone', (tester) async {
    await withPhone(tester, (phone) async {
      await phone.signIn(tester);
      await settle(tester);
      remote.revokeAccess(uid(phone));
      phone.auth.failNext(AuthErrorCode.sessionExpired);
      await drive(tester, phone.sync.syncNow());
      await settle(tester);
      expect(phone.account.status, AccountStatus.needsReauth);
      expect(phone.sync.status, BackupStatus.needsSignIn);
      expect(syncStatusLine(phone.sync), 'Backup paused: sign in again');
      expect(syncAttentionLine(phone.sync), 'Sign in again to resume backup');
      expect(await phone.engine.boundAccount(), isNotNull, reason: 'nothing is let go of meanwhile');
    });
  });

  testWidgets('a lost sign-in waits for the lifter: on Home after a day, across a relaunch', (tester) async {
    remote = testRemote();
    final phone = await SyncPhone.open('A', remote: remote, prefs: prefs);
    try {
      await phone.signIn(tester);
      await settle(tester);
      expect(phone.sync.needsAttention, isFalse);
      phone.auth.expireSession();
      await settle(tester);
      expect(phone.sync.needsAttention, isTrue);
      expect(phone.sync.showsTrouble, isFalse, reason: 'backup is off, so it never counts as failing');
      expect(phone.sync.showsPaused, isFalse, reason: 'not at once');
      expect(prefs.getInt(SyncController.kPausedSince), isNotNull);
    } finally {
      await phone.close();
    }
    await tester.pump(const Duration(hours: 23));
    // The app opens again: the account is starting, then still signed out.
    final again = await SyncPhone.open('A', remote: remote, prefs: prefs);
    try {
      await settle(tester);
      expect(again.account.status, AccountStatus.needsReauth);
      expect(again.sync.showsPaused, isFalse);
      await tester.pump(const Duration(hours: 1, minutes: 10));
      await settle(tester);
      expect(again.sync.showsPaused, isTrue, reason: 'the day counts from the first launch that saw it');

      await again.signIn(tester);
      await settle(tester);
      expect(again.sync.needsAttention, isFalse);
      expect(again.sync.showsPaused, isFalse);
      expect(prefs.getInt(SyncController.kPausedSince), isNull);
    } finally {
      await again.close();
    }
  });

  testWidgets('a newer consent text waits for the lifter, once the account has been asked', (tester) async {
    SharedPreferences.setMockInitialValues({
      'consent.version': 1,
      'consent.cloudAt': clock.now().millisecondsSinceEpoch,
    });
    prefs = await SharedPreferences.getInstance();
    await withPhone(tester, (phone) async {
      await settle(tester); // the account's first event: signed out
      expect(await drive(tester, phone.account.signInWithEmail(email: syncEmail, password: syncPassword)), isTrue);
      await settle(tester);
      expect(phone.account.consentOutdated, isTrue);
      expect(phone.sync.status, BackupStatus.off);
      expect(phone.sync.needsAttention, isTrue);
      expect(syncAttentionLine(phone.sync), 'Backup paused: review what it covers');
      expect(phone.sync.showsPaused, isFalse);
      await tester.pump(const Duration(hours: 24, minutes: 5));
      await settle(tester);
      expect(phone.sync.showsPaused, isTrue);

      await phone.account.recordConsent(bodyData: false);
      await settle(tester);
      expect(phone.sync.needsAttention, isFalse);
      expect(phone.sync.pausedSince, isNull);
      expect(phone.sync.showsPaused, isFalse);
    });
  });

  testWidgets('nothing runs while Erase all data or a restore does, and one sync runs after', (tester) async {
    await withPhone(tester, (phone) async {
      await phone.signIn(tester);
      await settle(tester);
      final s = await phone.startWorkout();
      await phone.logSet(s);
      final before = commits();
      var ran = false;
      await phone.sync.pausedWhile(() async {
        expect(phone.sync.status, BackupStatus.held);
        await tester.pump(const Duration(minutes: 11));
        await drive(tester, phone.sync.syncNow());
        await settle(tester);
        expect(commits(), before, reason: 'paused: no timer, no request, no network event');
        ran = true;
      });
      expect(ran, isTrue);
      await settle(tester);
      expect(commits(), greaterThan(before), reason: 'the sync after the pause');
      expect(remote.docs(uid(phone), 'sets'), hasLength(1));
    });
  });

  testWidgets('a sync in flight is stopped before a paused operation starts', (tester) async {
    await withPhone(tester, (phone) async {
      await phone.signIn(tester);
      await settle(tester);
      final s = await phone.startWorkout();
      await phone.logSet(s);
      var release = false;
      remote.beforeCommit = (_) async {
        while (!release) {
          await Future<void>.delayed(const Duration(milliseconds: 5));
        }
      };
      final syncing = phone.sync.syncNow();
      await tester.pump(const Duration(milliseconds: 20));
      expect(phone.sync.isSyncing, isTrue);
      var bodyRan = false;
      bool? syncingThen;
      final paused = phone.sync.pausedWhile(() async {
        syncingThen = phone.sync.isSyncing;
        bodyRan = true;
      });
      await tester.pump(const Duration(milliseconds: 20));
      expect(bodyRan, isFalse);
      release = true;
      await tester.pump(const Duration(milliseconds: 20));
      await syncing;
      await paused;
      expect(bodyRan, isTrue);
      expect(syncingThen, isFalse, reason: 'the run ended before the body started');
    });
  });

  testWidgets('turning the body-data switch off erases it from the cloud, retried until done', (tester) async {
    await withPhone(tester, (phone) async {
      await phone.signIn(tester, bodyData: true);
      await BodyMeasurementRepository(phone.db).insert(
        BodyMeasurement(id: 'waist', kind: MeasurementKind.waist, value: 84, measuredAt: clock.now()),
      );
      await drive(tester, phone.sync.syncNow());
      await settle(tester);
      expect(remote.docs(uid(phone), 'measurements').keys, ['waist']);

      remote.offline = true;
      await phone.account.setBodyDataConsent(false);
      await settle(tester);
      expect(prefs.getString(SyncController.kBodyPurgePending), uid(phone));
      expect(remote.docs(uid(phone), 'measurements').keys, ['waist'], reason: 'offline: still to do');

      remote.offline = false;
      await drive(tester, phone.sync.syncNow());
      await settle(tester);
      expect(remote.docs(uid(phone), 'measurements'), isEmpty);
      expect(prefs.getString(SyncController.kBodyPurgePending), isNull);

      await phone.account.setBodyDataConsent(true);
      await settle(tester);
      expect(remote.docs(uid(phone), 'measurements').keys, ['waist'], reason: 'queued again when given');
    });
  });

  testWidgets("a phone bound to another account waits for the lifter's choice", (tester) async {
    await withPhone(tester, (phone) async {
      // The phone backed up to another account, then that sign-in was lost
      // and this one signed in.
      await phone.engine.attach('someone-else');
      final s = await phone.startWorkout();
      await phone.logSet(s);
      await phone.finishWorkout(s);
      await phone.signIn(tester);
      await settle(tester);
      expect(phone.sync.status, BackupStatus.needsChoice);
      expect(CloudSettingsCard.backupSummary(phone.account, phone.sync),
          "$syncEmail. Backup paused: choose what happens to this phone's workouts");
      expect(commits(), 0, reason: 'nothing goes into the wrong account');
      await tester.pump(const Duration(minutes: 11));
      await settle(tester);
      expect(commits(), 0);

      await phone.sync.resolveOwnerMismatch(eraseThisPhone: false);
      await settle(tester);
      expect(phone.sync.status, BackupStatus.upToDate);
      expect(remote.docs(uid(phone), 'sessions').keys, [s], reason: 'merged into this account');
    });
  });

  testWidgets("erasing this phone's data instead downloads the account", (tester) async {
    await withPhone(tester, (phone) async {
      remote.seed('uid-1', 'goals', 'g-cloud', {
        'type': 'targetOneRepMax',
        'targetValue': 140,
        'targetExerciseId': 'seed-bench-press',
        'updatedAt': clock.now().millisecondsSinceEpoch,
        'deviceId': 'install-B',
        'deleted': false,
      });
      remote.seedHead('uid-1', {'lastWriteAt': remote.nowMicros});
      await phone.engine.attach('someone-else');
      final s = await phone.startWorkout();
      await phone.logSet(s);
      await phone.history.load();
      await phone.signIn(tester);
      await settle(tester);
      expect(phone.sync.status, BackupStatus.needsChoice);

      await phone.sync.resolveOwnerMismatch(eraseThisPhone: true);
      await settle(tester);
      expect(await phone.sessions.getSessions(), isEmpty, reason: "the other account's workouts went");
      expect(phone.history.inProgress, isEmpty, reason: 'the stores read again');
      expect(phone.goals.goals.map((g) => g.id), ['g-cloud']);
      expect(remote.docs(uid(phone), 'sessions'), isEmpty, reason: 'nothing of it was uploaded');
    });
  });

  testWidgets('after a merge, routines there twice are offered for removal, history kept', (tester) async {
    await withPhone(tester, (phone) async {
      // The account has "Push" from another phone; this phone made its own.
      final other = await SyncPhone.open('B', remote: remote);
      try {
        await other.signIn(tester);
        await settle(tester);
        await other.saveRoutine('Push', id: 'push-b');
        await drive(tester, other.sync.syncNow());
        await settle(tester);
      } finally {
        await other.close();
      }
      await tester.pump(const Duration(minutes: 1));
      await phone.saveRoutine('Push', id: 'push-a');
      await phone.saveRoutine('Pull', id: 'pull-a');
      final s = await phone.startWorkout(routineId: 'push-a', name: 'Push');
      await phone.logSet(s);
      await phone.finishWorkout(s);
      final notices = <SyncNotice>[];
      // Not cancelled here: the stream closes with the phone. (Awaiting a
      // cancel resumes this body from a real microtask, outside fake time,
      // and the database calls after it would wait for a pump.)
      phone.sync.notices.listen(notices.add);
      await phone.signIn(tester);
      await settle(tester);

      expect(phone.routines.routines.map((r) => r.id), containsAll(['push-a', 'push-b', 'pull-a']));
      expect(notices.whereType<DuplicateRoutinesNotice>().single.count, 1);
      expect(phone.sync.duplicateRoutines().single.map((r) => r.id), ['push-b', 'push-a'], reason: 'oldest first');

      expect(await phone.sync.removeDuplicateRoutines(), 1);
      await settle(tester);
      expect(phone.routines.routines.map((r) => r.id).toSet(), {'push-b', 'pull-a'});
      expect((await phone.sessions.getSession(s))!.routineId, 'push-b', reason: 'its workout moved, not lost');
      expect(remote.docs(uid(phone), 'routines')['push-a']!['deleted'], isTrue);
      expect(remote.docs(uid(phone), 'sessions')[s]!['routineId'], 'push-b');
    });
  });

  testWidgets('sign-out may remove the workouts only once everything here is in the account', (tester) async {
    await withPhone(tester, (phone) async {
      expect((await phone.sync.checkRemoval()).allowed, isFalse, reason: 'a guest has nothing backed up');
      final s = await phone.startWorkout();
      await phone.logSet(s);
      await phone.finishWorkout(s);
      remote.offline = true;
      await phone.signIn(tester);
      await settle(tester);
      var check = await phone.sync.checkRemoval();
      expect(check.attached, isTrue);
      expect(check.pending, greaterThan(0));
      expect(check.allowed, isFalse, reason: 'changes still waiting');

      remote.offline = false;
      await drive(tester, phone.sync.syncNow());
      await settle(tester);
      check = await phone.sync.checkRemoval();
      expect(check.allowed, isTrue);

      await BodyMeasurementRepository(phone.db).insert(
        BodyMeasurement(id: 'waist', kind: MeasurementKind.waist, value: 84, measuredAt: clock.now()),
      );
      await drive(tester, phone.sync.syncNow());
      await settle(tester);
      check = await phone.sync.checkRemoval();
      expect(check.pending, 0, reason: 'body data without its consent is never queued for long');
      expect(check.bodyDataNotBackedUp, isTrue);
      expect(check.allowed, isFalse, reason: 'removing would lose the measurements');
    });
  });
}
