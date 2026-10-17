import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:workout_tracker/services/cloud/backup_phone.dart';
import 'package:workout_tracker/services/cloud/fake_sync_remote.dart';
import 'package:workout_tracker/services/cloud/memory_sync_store.dart';
import 'package:workout_tracker/services/cloud/sync_engine.dart';
import 'package:workout_tracker/services/cloud/sync_models.dart';
import 'package:workout_tracker/services/cloud/sync_remote.dart';
import 'package:workout_tracker/services/cloud/sync_store.dart';
import 'package:workout_tracker/services/install_marker.dart';
import 'package:workout_tracker/state/sync_controller.dart';

import '../../support/sync_phone.dart';
import 'sync_harness.dart' as h;

/// One backed-up phone for a free account (decisions.md, "Free vs Pro,
/// revised before launch"; `backup_phone.dart`), phones end to end as `main`
/// wires them over one `FakeSyncRemote`: a second free phone is asked once
/// and Yes restores the account there, the old phone stops at its next
/// sync and keeps everything, No leaves the new phone unsynced, Pro syncs
/// every phone live, and Pro ending falls back to the phone used last.
/// Live sync stands for `ProController.earlyAccessUsable` here
/// (`linkSyncToPro`; the Pro screens are in `backup_phone_flow_test.dart`).
void main() {
  late FakeSyncRemote remote;
  late SharedPreferences prefs;
  late ValueNotifier<bool> live;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
    live = ValueNotifier(false);
  });

  tearDown(() => live.dispose());

  Future<void> settle(WidgetTester tester) => SyncPhone.settle(tester);

  /// A phone that follows [live] (free when it's false: Pro on sale, not
  /// bought).
  Future<SyncPhone> phone(String name, {SharedPreferences? prefs}) async {
    final p = await SyncPhone.open(name, remote: remote, prefs: prefs);
    p.sync.setLiveSync(() => live.value);
    live.addListener(p.sync.liveSyncChanged);
    return p;
  }

  Future<void> close(SyncPhone p) async {
    live.removeListener(p.sync.liveSyncChanged);
    await p.close();
  }

  /// "Back up now", waited for while fake time moves.
  Future<void> syncNow(WidgetTester tester, SyncPhone p) async {
    await drive(tester, p.sync.syncNow());
    await settle(tester);
  }

  String uid(SyncPhone p) => p.account.user!.uid;

  /// The workouts in [p]'s database (its own included, which no store
  /// reloads for here).
  Future<List<String>> ids(SyncPhone p) async => [for (final w in await p.sessions.getSessions()) w.id];

  /// A finished workout with one set on [p], backed up if it can be.
  Future<String> workout(WidgetTester tester, SyncPhone p, String name) async {
    final s = await p.startWorkout(name: name);
    await p.logSet(s);
    await p.finishWorkout(s);
    await settle(tester);
    return s;
  }

  /// Phone A signed in with one backed-up workout, then phone B with a
  /// guest routine of its own signs in to the same account. Closed when
  /// [body] ends.
  Future<void> withTwoPhones(
    WidgetTester tester,
    Future<void> Function(SyncPhone a, SyncPhone b, String aWorkout) body,
  ) async {
    remote = testRemote();
    final a = await phone('A', prefs: prefs);
    final b = await phone('B');
    try {
      await a.signIn(tester);
      await settle(tester);
      final s = await workout(tester, a, 'Legs on A');
      await b.saveRoutine('Mine on B');
      await b.signIn(tester);
      await settle(tester);
      await body(a, b, s);
    } finally {
      await close(a);
      await close(b);
    }
  }

  Map<String, Object?> head(SyncPhone p) => remote.headData(uid(p))!;

  group('a second free phone', () {
    testWidgets('stops at the head with nothing moved, keeps its data, and is asked once', (tester) async {
      await withTwoPhones(tester, (a, b, s) async {
        expect(a.sync.status, BackupStatus.upToDate);
        expect(head(a)['backupDevice'], a.installId, reason: 'the first phone to back up named itself');
        expect(head(a)['backupDeviceName'], 'Phone A');

        expect(b.sync.status, BackupStatus.otherPhone);
        expect(b.sync.backupPhone?.deviceId, a.installId);
        expect(b.sync.backupPhone?.name, 'Phone A');
        expect(b.sync.backupMovedAway, isFalse);
        expect(await ids(b), isEmpty, reason: 'nothing downloaded');
        expect(remote.docs(uid(a), 'routines').values.map((r) => r['name']), isNot(contains('Mine on B')),
            reason: 'nothing uploaded');
        expect(b.routines.routines.map((r) => r.name), ['Mine on B'], reason: 'its own data stays');
        expect(b.sync.pending, greaterThan(0), reason: 'queued for when it backs up');
        expect(b.sync.backupChoiceDue, isTrue);

        await drive(tester, b.sync.markBackupChoiceAsked());
        expect(b.sync.backupChoiceDue, isFalse, reason: 'asked once');
        await tester.pump(const Duration(minutes: 11)); // a periodic sync
        await settle(tester);
        expect(b.sync.status, BackupStatus.otherPhone);
        expect(b.sync.backupChoiceDue, isFalse);

        // A goes on backing up.
        await workout(tester, a, 'Push on A');
        expect(a.sync.status, BackupStatus.upToDate);
        expect(remote.docs(uid(a), 'sessions'), hasLength(2));
        // Both phones are in the account's list.
        await drive(tester, a.sync.refreshPhones());
        expect({for (final p in a.sync.phones) p.deviceId: p.name}, {a.installId: 'Phone A', b.installId: 'Phone B'});
      });
    });

    testWidgets('Yes restores the account there and it backs up; the old phone stops at its next sync, keeping '
        'everything, and can take the backup back', (tester) async {
      await withTwoPhones(tester, (a, b, s) async {
        final aNotices = <SyncNotice>[];
        final bNotices = <SyncNotice>[];
        a.sync.notices.listen(aNotices.add);
        b.sync.notices.listen(bNotices.add);

        expect(await drive(tester, b.sync.backUpThisPhone()), isTrue);
        await settle(tester);
        expect(b.sync.status, BackupStatus.upToDate);
        expect(b.sync.backsUpHere, isTrue);
        expect(await ids(b), [s], reason: "the account's workouts restored here");
        expect(remote.docs(uid(b), 'routines').values.map((r) => r['name']), contains('Mine on B'),
            reason: 'what waited on B went up');
        expect(head(b)['backupDevice'], b.installId);
        expect(head(b)['backupDeviceName'], 'Phone B');
        final bWorkout = await workout(tester, b, 'Push on B');
        expect(remote.docs(uid(b), 'sessions').keys, contains(bWorkout), reason: 'B backs up from now on');

        // A, at its next sync: stopped, told once, everything kept.
        await syncNow(tester, a);
        expect(a.sync.status, BackupStatus.otherPhone);
        expect(a.sync.backupMovedAway, isTrue);
        expect(a.sync.backupChoiceDue, isFalse, reason: 'told, not asked');
        final moved = aNotices.whereType<BackupMovedNotice>().single;
        expect(moved.to.deviceId, b.installId);
        expect(moved.to.name, 'Phone B');
        expect(await ids(a), [s], reason: "A's data stays; B's isn't downloaded");
        final aLater = await workout(tester, a, 'Arms on A');
        expect(remote.docs(uid(a), 'sessions').keys, isNot(contains(aLater)), reason: 'A no longer backs up');
        expect(a.sync.pending, greaterThan(0));
        await syncNow(tester, a);
        expect(aNotices.whereType<BackupMovedNotice>(), hasLength(1), reason: 'once per move');

        // A takes it back the same way: B's changes come down, A's go up.
        expect(await drive(tester, a.sync.backUpThisPhone()), isTrue);
        await settle(tester);
        expect(a.sync.status, BackupStatus.upToDate);
        expect(a.sync.pending, 0);
        expect(remote.docs(uid(a), 'sessions').keys, containsAll([s, bWorkout, aLater]));
        expect(await ids(a), containsAll([s, bWorkout, aLater]));
        expect(a.routines.routines.map((r) => r.name), contains('Mine on B'));
        await syncNow(tester, b);
        expect(b.sync.status, BackupStatus.otherPhone);
        expect(bNotices.whereType<BackupMovedNotice>().single.to.deviceId, a.installId);
        expect(await ids(b), containsAll([s, bWorkout]), reason: 'nothing deleted on B');
      });
    });

    testWidgets("the old phone asks Pro before saying the backup moved: bought on the new one, it syncs live",
        (tester) async {
      await withTwoPhones(tester, (a, b, s) async {
        // Bought on B; A's cached answer says free until it asks the store.
        var aKnows = false;
        a.sync.setLiveSync(() => aKnows, refresh: () async => aKnows = true);
        b.sync.setLiveSync(() => true);
        await syncNow(tester, b);
        expect(b.sync.status, BackupStatus.upToDate);
        expect(head(b)['backupDevice'], b.installId, reason: "B's upload named it");

        final aNotices = <SyncNotice>[];
        a.sync.notices.listen(aNotices.add);
        await syncNow(tester, a);
        await settle(tester);
        expect(aNotices.whereType<BackupMovedNotice>(), isEmpty, reason: 'a subscriber: nothing moved');
        expect(a.sync.liveSync, isTrue);
        expect(a.sync.status, BackupStatus.upToDate, reason: 'it synced live at once');
        expect(prefs.getString(SyncController.kBackupMovedSeen), isNull);
      });
    });

    testWidgets('No keeps it unsynced, its data its own, and Back up this phone still works later', (tester) async {
      await withTwoPhones(tester, (a, b, s) async {
        await drive(tester, b.sync.markBackupChoiceAsked()); // "Not now"
        final mine = await workout(tester, b, 'Only on B');
        await syncNow(tester, b);
        expect(b.sync.status, BackupStatus.otherPhone);
        expect(remote.docs(uid(b), 'sessions').keys, isNot(contains(mine)));
        expect(await ids(b), [mine]);
        expect(head(a)['backupDevice'], a.installId, reason: 'A still backs up');

        expect(await drive(tester, b.sync.backUpThisPhone()), isTrue);
        await settle(tester);
        expect(remote.docs(uid(b), 'sessions').keys, containsAll([s, mine]));
        expect(await ids(b), containsAll([s, mine]));
      });
    });

    testWidgets('a routine there twice after Back up this phone is offered for removal, even past a relaunch',
        (tester) async {
      remote = testRemote();
      final a = await phone('A');
      var b = await phone('B', prefs: prefs);
      try {
        await a.signIn(tester);
        await a.saveRoutine('Push', id: 'push-a');
        await syncNow(tester, a);
        await b.saveRoutine('Push', id: 'push-b'); // the same routine, made on B
        await b.signIn(tester);
        await settle(tester);
        expect(b.sync.status, BackupStatus.otherPhone, reason: 'merged, but nothing downloaded yet');

        // The app is killed and opened again before the lifter takes the backup.
        live.removeListener(b.sync.liveSyncChanged);
        b = await b.relaunch(prefs: prefs);
        b.sync.setLiveSync(() => live.value);
        live.addListener(b.sync.liveSyncChanged);
        final notices = <SyncNotice>[];
        b.sync.notices.listen(notices.add);
        await settle(tester);
        expect(b.sync.status, BackupStatus.otherPhone);

        expect(await drive(tester, b.sync.backUpThisPhone()), isTrue);
        await settle(tester);
        expect(b.routines.routines.map((r) => r.id), containsAll(['push-a', 'push-b']), reason: 'merged now');
        expect(notices.whereType<DuplicateRoutinesNotice>().single.count, 1);
        expect(b.sync.offersDuplicates, isTrue);
        expect(prefs.getString(SyncController.kCheckDuplicatesFor), isNull, reason: 'checked once');
      } finally {
        await close(a);
        await close(b);
      }
    });

    testWidgets("a phone restored from the backed-up one is asked to back up, never told it moved", (tester) async {
      remote = testRemote();
      var a = await phone('A', prefs: prefs);
      try {
        await a.signIn(tester);
        await workout(tester, a, 'Legs on A');
        expect(head(a)['backupDevice'], 'install-A');
        expect(prefs.getString(SyncController.kBackedUpFor), uid(a));
        // The AI connector adds a routine, which A downloads.
        remote.seed(uid(a), 'routines', 'from-ai', {'name': 'Legs', 'createdAt': 1, 'items': const [],
            'updatedAt': DateTime.now().millisecondsSinceEpoch, 'deviceId': 'mcp', 'deleted': false});
        remote.seedHead(uid(a), {...head(a), 'lastWriteAt': remote.nowMicros, 'lastWriteDevice': 'mcp'});
        await syncNow(tester, a);
        expect(a.routines.find('from-ai'), isNotNull);

        // Device transfer: the database and the preferences arrive on a new
        // phone; its install id and marker don't.
        await a.engine.installIds.write('install-A2');
        final marker = Directory.systemTemp.createTempSync('wt_marker');
        addTearDown(() => marker.deleteSync(recursive: true));
        expect(await tester.runAsync(() => InstallMarker.resetIfNewInstall(prefs, marker)), isTrue);
        live.removeListener(a.sync.liveSyncChanged);
        a = await a.relaunch(prefs: prefs);
        a.sync.setLiveSync(() => live.value);
        live.addListener(a.sync.liveSyncChanged);
        final notices = <SyncNotice>[];
        a.sync.notices.listen(notices.add);
        await settle(tester);

        expect(a.installId, 'install-A2');
        expect(a.sync.status, BackupStatus.otherPhone, reason: 'the account still backs up the old phone');
        expect(a.sync.backupMovedAway, isFalse, reason: 'nothing moved');
        expect(notices.whereType<BackupMovedNotice>(), isEmpty);
        expect(a.sync.backupChoiceDue, isTrue, reason: 'asked, as a phone that never backed up');

        expect(await drive(tester, a.sync.backUpThisPhone()), isTrue);
        await settle(tester);
        expect(a.sync.status, BackupStatus.upToDate);
        expect(head(a)['backupDevice'], 'install-A2');
        final later = await workout(tester, a, 'Push on the new phone');
        expect(remote.docs(uid(a), 'sessions').keys, contains(later));
      } finally {
        await close(a);
      }
    });

    testWidgets('offline: nothing is asked until the account answers, and taking the backup changes nothing',
        (tester) async {
      remote = testRemote();
      final a = await phone('A', prefs: prefs);
      final b = await phone('B');
      try {
        await a.signIn(tester);
        await workout(tester, a, 'Legs on A');
        remote.offline = true;
        await b.signIn(tester);
        await settle(tester);
        expect(b.sync.status, BackupStatus.waiting);
        expect(b.sync.backupChoiceDue, isFalse);

        remote.offline = false;
        b.network.online = false;
        b.network.online = true;
        await settle(tester);
        expect(b.sync.status, BackupStatus.otherPhone);
        expect(b.sync.backupChoiceDue, isTrue);

        remote.offline = true;
        expect(await drive(tester, b.sync.backUpThisPhone()), isFalse);
        await settle(tester);
        remote.offline = false;
        expect(head(a)['backupDevice'], a.installId, reason: 'nothing changed');
        await syncNow(tester, b);
        expect(b.sync.status, BackupStatus.otherPhone);
        expect(await ids(b), isEmpty);
      } finally {
        await close(a);
        await close(b);
      }
    });
  });

  group('a guest signing in', () {
    testWidgets('to an account no phone backs up: no question, it backs up at once', (tester) async {
      remote = testRemote();
      final a = await phone('A', prefs: prefs);
      try {
        final s = await workout(tester, a, 'As a guest');
        await a.signIn(tester);
        await settle(tester);
        expect(a.sync.status, BackupStatus.upToDate);
        expect(a.sync.backupChoiceDue, isFalse);
        expect(a.sync.backsUpHere, isTrue);
        expect(remote.docs(uid(a), 'sessions').keys, [s]);
        expect(head(a)['backupDevice'], a.installId);
      } finally {
        await close(a);
      }
    });
  });

  group('Pro', () {
    testWidgets('every phone syncs live, and the head follows the phone used last', (tester) async {
      live.value = true;
      await withTwoPhones(tester, (a, b, s) async {
        expect(b.sync.status, BackupStatus.upToDate, reason: 'no question with live sync');
        expect(b.sync.backupChoiceDue, isFalse);
        expect(await ids(b), [s]);
        expect(remote.docs(uid(b), 'routines').values.map((r) => r['name']), contains('Mine on B'));
        expect(head(b)['backupDevice'], b.installId, reason: 'B uploaded last');

        final onA = await workout(tester, a, 'Push on A');
        await syncNow(tester, b);
        expect(await ids(b), containsAll([s, onA]));
        expect(head(a)['backupDevice'], a.installId);
        await drive(tester, b.sync.refreshPhones());
        expect(b.sync.liveSyncPhones, 2);
      });
    });

    testWidgets('when it ends, the phone used last keeps backing up and the other stops; nothing is deleted',
        (tester) async {
      live.value = true;
      await withTwoPhones(tester, (a, b, s) async {
        final aNotices = <SyncNotice>[];
        a.sync.notices.listen(aNotices.add);
        await syncNow(tester, a);
        final onB = await workout(tester, b, 'Push on B'); // B used last
        await syncNow(tester, a);
        expect(await ids(a), containsAll([s, onB]));

        live.value = false; // Pro ended: both phones sync at once
        await settle(tester);
        expect(b.sync.status, BackupStatus.upToDate);
        expect(b.sync.backsUpHere, isTrue);
        expect(a.sync.status, BackupStatus.otherPhone);
        expect(a.sync.backupMovedAway, isTrue);
        expect(aNotices.whereType<BackupMovedNotice>().single.to.deviceId, b.installId);
        expect(await ids(a), containsAll([s, onB]), reason: 'kept on A');
        expect(await ids(b), containsAll([s, onB]), reason: 'kept on B');

        // Bought again: A syncs live once more, with what waited on it.
        final onA = await workout(tester, a, 'Arms on A');
        expect(remote.docs(uid(a), 'sessions').keys, isNot(contains(onA)));
        live.value = true;
        await settle(tester);
        expect(a.sync.status, BackupStatus.upToDate);
        expect(remote.docs(uid(a), 'sessions').keys, contains(onA));
      });
    });
  });

  testWidgets('without a policy (before Pro is on sale) every phone syncs, as before', (tester) async {
    remote = testRemote();
    final a = await SyncPhone.open('A', remote: remote, prefs: prefs);
    final b = await SyncPhone.open('B', remote: remote);
    try {
      expect(a.sync.liveSync, isTrue);
      await a.signIn(tester);
      final s = await workout(tester, a, 'Legs');
      await b.signIn(tester);
      await settle(tester);
      expect(b.sync.status, BackupStatus.upToDate);
      expect(await ids(b), [s]);
    } finally {
      await a.close();
      await b.close();
    }
  });

  group('the engine', () {
    testWidgets("an account from before the list names the phone that uploaded last, never the AI connector's "
        'writes', (tester) async {
      remote = testRemote();
      final a = await phone('A', prefs: prefs);
      final b = await phone('B');
      try {
        await a.signIn(tester);
        await workout(tester, a, 'Legs');
        final id = uid(a);
        // As before the one-phone rule: no backed-up phone named.
        final old = {...remote.headData(id)!}..removeWhere((k, _) => BackupPhone.headFields.contains(k));
        remote.seedHead(id, old);
        await b.signIn(tester);
        await settle(tester);
        expect(b.sync.status, BackupStatus.otherPhone, reason: 'A uploaded last');
        expect(b.sync.backupPhone?.deviceId, a.installId);

        // The connector writing last doesn't make it the backed-up phone.
        remote.seedHead(id, {...old, 'lastWriteDevice': 'mcp'});
        await syncNow(tester, b);
        expect(b.sync.status, BackupStatus.upToDate, reason: 'no phone named: B names itself');
        expect(remote.headData(id)!['backupDevice'], b.installId);
        expect(remote.backupWrites, greaterThan(0), reason: 'on its own, with nothing to upload');
      } finally {
        await close(a);
        await close(b);
      }
    });

    testWidgets('a phone writes its entry in the list at most daily, and never into a missing account',
        (tester) async {
      remote = testRemote();
      final a = await phone('A', prefs: prefs);
      try {
        await a.signIn(tester);
        await settle(tester);
        expect(remote.headData(uid(a)), isNull, reason: 'nothing to upload yet: no account document');
        expect(remote.deviceWrites, 0, reason: 'an idle phone never brings an erased account back');
        await workout(tester, a, 'Legs'); // its upload writes the account document
        await syncNow(tester, a);
        expect(remote.deviceWrites, 1);
        await syncNow(tester, a);
        await syncNow(tester, a);
        expect(remote.deviceWrites, 1, reason: 'once a day');
        final entry = remote.docs(uid(a), FakeSyncRemote.devicesCollection)[a.installId]!;
        expect((entry['name'], entry['platform']), ('Phone A', SyncDevice.android));
      } finally {
        await close(a);
      }
    });

    test('a refused entry (the rules not deployed yet) never stops a sync', () async {
      final clock = h.TestClock();
      final fake = h.fakeRemote(clock);
      final engine = SyncEngine(
        store: MemorySyncStore(clock: clock.now),
        remote: fake,
        installIds: MemoryInstallIdStore('install-W'),
        clock: clock.now,
        yieldToUi: () async {},
        describeDevice: () async => const SyncDevice(name: 'Desk', platform: 'windows'),
      );
      await engine.attach(h.uid);
      fake.seedHead(h.uid, {'displayName': 'Alice'});
      final account = SyncAccount(uid: h.uid, consent: h.consent, liveSync: false);
      final report = await engine.syncOnce(account: account);
      expect(report.outcome, SyncOutcome.synced);
      expect(fake.deviceWrites, 0);
      expect(fake.headData(h.uid)!['backupDevice'], 'install-W', reason: 'no phone was named: this one is');
    });

    test("a phone that takes over names itself, never with the other phone's name", () async {
      final clock = h.TestClock();
      final fake = h.fakeRemote(clock);
      // The harness's phone has no description (as when it couldn't be read).
      final x = h.Device('X', remote: fake, clock: clock);
      await x.install();
      await x.signIn();
      fake.seedHead(h.uid, const BackupPhone(deviceId: 'install-B', name: 'Phone B', movedAtMs: 1).toHead());
      await x.saveRoutine('Push', ['seed-bench']);
      final live = await x.sync(); // live sync: its upload names it
      expect(live.outcome, SyncOutcome.synced);
      expect(fake.headData(h.uid)!['backupDevice'], 'install-X');
      expect(fake.headData(h.uid)!['backupDeviceName'], '');

      fake.seedHead(h.uid, const BackupPhone(deviceId: 'install-B', name: 'Phone B', movedAtMs: 2).toHead());
      x.account = SyncAccount(uid: h.uid, consent: h.consent, liveSync: false);
      expect((await x.sync()).outcome, SyncOutcome.otherPhoneBacksUp);
      await x.engine.claimBackup(h.uid);
      final report = await x.sync();
      expect(report.outcome, SyncOutcome.synced);
      expect(report.backupPhone?.deviceId, 'install-X');
      expect(fake.headData(h.uid)!['backupDeviceName'], '');
    });

    test('the fake refuses what firestore.rules refuses of the backed-up phone and the list', () async {
      final fake = FakeSyncRemote();
      Future<SyncErrorKind?> refusal(Future<void> Function() write) async {
        try {
          await write();
          return null;
        } on SyncRemoteException catch (e) {
          return e.kind;
        }
      }

      const phone = SyncDevice(name: 'Pixel 7', platform: SyncDevice.android);
      expect(await refusal(() => fake.setBackupPhone('u', BackupPhone(deviceId: 'd' * 65, movedAtMs: 1))),
          SyncErrorKind.permissionDenied);
      expect(await refusal(() => fake.setBackupPhone('u', BackupPhone(deviceId: 'd', name: 'n' * 65, movedAtMs: 1))),
          SyncErrorKind.permissionDenied);
      expect(await refusal(() => fake.putDevice('u', 'x' * 65, phone)), SyncErrorKind.permissionDenied);
      expect(await refusal(() => fake.putDevice('u', 'd', phone, appVersion: 'v' * 33)),
          SyncErrorKind.permissionDenied);
      expect(await refusal(() => fake.setBackupPhone('u', const BackupPhone(deviceId: 'd', movedAtMs: 1))), isNull);
      expect(await refusal(() => fake.putDevice('u', 'd', phone, appVersion: '1.0.0')), isNull);
      expect((await fake.head('u'))!.backupPhone, const BackupPhone(deviceId: 'd', movedAtMs: 1));
      expect((await fake.devices('u')).single.name, 'Pixel 7');
    });

    test("the model names the phone, the maker once; never more than the rules' 64 characters", () {
      expect(SyncDevice.modelName('Google', 'Pixel 7'), 'Google Pixel 7');
      expect(SyncDevice.modelName('samsung', 'SM-S918B'), 'Samsung SM-S918B');
      expect(SyncDevice.modelName('OnePlus', 'OnePlus 12'), 'OnePlus 12');
      expect(SyncDevice.modelName('Xiaomi', ''), 'Xiaomi');
      expect(SyncDevice.modelName(null, null), '');
      expect(SyncDevice.modelName('A', 'b' * 80).length, SyncDevice.maxName);
    });
  });
}
