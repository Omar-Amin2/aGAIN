import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:workout_tracker/services/cloud/cloud_data_eraser.dart';
import 'package:workout_tracker/services/cloud/fake_auth_service.dart';
import 'package:workout_tracker/services/cloud/fake_sync_remote.dart';
import 'package:workout_tracker/services/cloud/sync_models.dart' show SyncOutcome;
import 'package:workout_tracker/state/account_controller.dart';

import 'sync/sync_harness.dart';

/// Account deletion against the real sync engine and an in-memory Firestore:
/// the order of the steps decides whether personal data outlives the account.
void main() {
  late TestClock clock;
  late FakeSyncRemote remote;
  late FakeAuthService auth;
  late Device phone;
  late String accountId;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    clock = TestClock();
    remote = fakeRemote(clock);
    auth = FakeAuthService(clock: clock.now);
    accountId = auth.addAccount(email: 'sam@example.com', password: 'secret123').uid;
    auth.signInAs('sam@example.com');
    phone = Device('A', remote: remote, clock: clock);
    await phone.install();
    await phone.signIn(as: accountId);
    final s = await phone.startSession();
    await phone.logSet(s);
    await phone.sync();
    await phone.logSet(s, setNumber: 2); // still waiting to go up
  });

  tearDown(() => auth.dispose());

  Future<AccountController> account({required bool stopsSyncFirst}) async {
    final c = AccountController(
      auth: auth,
      cloudReady: () async => true,
      eraser: FirestoreDataEraser(documents: remote),
      prefs: await SharedPreferences.getInstance(),
      clock: clock.now,
      stopSync: stopsSyncFirst ? phone.engine.detach : null,
    );
    addTearDown(c.dispose);
    await c.start();
    await pumpEventQueue();
    await c.recordConsent(bodyData: false);
    return c;
  }

  int documentsLeft() => [
    for (final c in FakeSyncRemote.syncedCollections) ...remote.docs(accountId, c).keys,
  ].length;

  test('a sync in flight, and one started during the deletion, leave nothing behind', () async {
    final c = await account(stopsSyncFirst: true);
    final inFlight = Completer<void>();
    final release = Completer<void>();
    remote.beforeCommit = (_) async {
      if (!inFlight.isCompleted) inFlight.complete();
      await release.future;
    };
    final running = phone.sync();
    await inFlight.future; // the upload is on its way to the server

    final deleting = c.deleteAccount();
    await pumpEventQueue();
    final startedDuring = phone.sync(); // e.g. the 2 s debounce after a set
    release.complete(); // the server takes the batch that was in flight

    expect(await deleting, DeleteResult.deleted);
    expect((await running).outcome, SyncOutcome.cancelled);
    expect((await startedDuring).outcome, SyncOutcome.notAttached, reason: 'the phone let go of the account first');
    expect(documentsLeft(), 0);
    expect(remote.headData(accountId), isNull);
    expect(phone.sets, hasLength(2), reason: 'the workouts stay on the phone');
    expect(phone.store.state.ownerUid, isNull);
  });

  test('why sync stops first: erasing under a running sync leaves documents nobody can delete', () async {
    final c = await account(stopsSyncFirst: false);
    final inFlight = Completer<void>();
    final release = Completer<void>();
    remote.beforeCommit = (_) async {
      if (!inFlight.isCompleted) inFlight.complete();
      await release.future;
    };
    final running = phone.sync();
    await inFlight.future;
    remote.beforeErase = (call) async {
      // The batch lands once the eraser has passed the sets.
      if (call == 'deleteHead' && !release.isCompleted) {
        release.complete();
        await running;
      }
    };
    expect(await c.deleteAccount(), DeleteResult.deleted);
    expect(documentsLeft(), greaterThan(0), reason: 'the late batch survived the erase');
    expect(remote.docs(accountId, 'sets').keys.where(phone.sets.containsKey), isNotEmpty);
  });
}
