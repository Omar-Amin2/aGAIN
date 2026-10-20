import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:workout_tracker/services/cloud/fake_sync_remote.dart';
import 'package:workout_tracker/services/cloud/sync_models.dart';

import '../../support/sync_phone.dart';

/// Changes made elsewhere reach a phone with the app open: it listens to the
/// account's head while in front, and pulls a few seconds after another
/// device (an AI app through the MCP server, another phone) writes.
void main() {
  late FakeSyncRemote remote;
  late SharedPreferences prefs;

  /// Pulls of the routines collection (one query each).
  var routinePulls = 0;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
    routinePulls = 0;
  });

  Future<void> settle(WidgetTester tester) => SyncPhone.settle(tester);

  Future<void> withPhone(WidgetTester tester, Future<void> Function(SyncPhone a) body) async {
    remote = testRemote();
    remote.beforeQuery = (collection) async {
      if (collection == 'routines') routinePulls++;
    };
    final a = await SyncPhone.open('A', remote: remote, prefs: prefs);
    try {
      await a.signIn(tester);
      await settle(tester);
      await body(a);
    } finally {
      await a.close();
    }
  }

  /// What the MCP server's update_routine writes: the routine renamed, and
  /// the head moved as device "mcp".
  Future<void> aiRenames(String uid, String id, String name) async {
    final doc = remote.doc(uid, 'routines', id)!;
    const bookkeeping = {'updatedAt', 'serverUpdatedAt', 'deviceId', 'deleted'};
    final consent = remote.headData(uid)!['consent']! as Map;
    await remote.commit(
      uid,
      [
        RemoteWrite.put(
          collection: 'routines',
          id: id,
          fields: {
            for (final e in doc.entries)
              if (!bookkeeping.contains(e.key)) e.key: e.value,
            'name': name,
          },
          updatedAt: (doc['updatedAt']! as int) + 1000,
          deviceId: 'mcp',
        ),
      ],
      HeadUpdate(deviceId: 'mcp', consent: consent.cast<String, Object?>()),
    );
  }

  testWidgets("an AI app's writes are pulled once, a few seconds after the last", (tester) async {
    await withPhone(tester, (a) async {
      final uid = a.account.user!.uid;
      final push = await a.saveRoutine('Push');
      await drive(tester, a.sync.syncNow());
      await settle(tester);
      expect(remote.headListeners(uid), 1, reason: 'listening while in front');
      routinePulls = 0;

      await aiRenames(uid, push.id, 'Push A');
      await tester.pump(const Duration(seconds: 1));
      await aiRenames(uid, push.id, 'Push B');
      await tester.pump(const Duration(seconds: 2));
      await settle(tester);
      expect(routinePulls, 0, reason: 'waits for the writes to settle');

      await tester.pump(const Duration(seconds: 1));
      await settle(tester);
      expect(routinePulls, 1, reason: 'one pull for the burst');
      expect(a.routines.find(push.id)!.name, 'Push B', reason: 'the store reloaded');

      // Nothing new since: no more pulls.
      await tester.pump(const Duration(seconds: 30));
      await settle(tester);
      expect(routinePulls, 1);
    });
  });

  testWidgets("this phone's own push doesn't pull", (tester) async {
    await withPhone(tester, (a) async {
      final uid = a.account.user!.uid;
      await a.saveRoutine('Legs');
      await drive(tester, a.sync.syncNow());
      await settle(tester);
      expect(remote.headData(uid)!['lastWriteDevice'], a.installId, reason: 'the push moved the head');
      routinePulls = 0;

      await tester.pump(const Duration(seconds: 10));
      await settle(tester);
      expect(routinePulls, 0);
    });
  });

  testWidgets('another phone\'s routine shows up without leaving the app', (tester) async {
    await withPhone(tester, (a) async {
      final b = await SyncPhone.open('B', remote: remote);
      try {
        await b.signIn(tester);
        await settle(tester);
        final pull = await b.saveRoutine('Pull');
        await drive(tester, b.sync.syncNow());
        await tester.pump(const Duration(seconds: 3));
        await settle(tester);
        expect(a.routines.find(pull.id)?.name, 'Pull');
      } finally {
        await b.close();
      }
    });
  });

  testWidgets('in the background it stops listening; back in front it listens and catches up', (tester) async {
    await withPhone(tester, (a) async {
      final uid = a.account.user!.uid;
      final push = await a.saveRoutine('Push');
      await drive(tester, a.sync.syncNow());
      await settle(tester);

      a.sync.didChangeAppLifecycleState(AppLifecycleState.paused);
      await settle(tester);
      expect(remote.headListeners(uid), 0);
      routinePulls = 0;

      await aiRenames(uid, push.id, 'Push AI');
      await tester.pump(const Duration(seconds: 10));
      await settle(tester);
      expect(routinePulls, 0, reason: 'nothing runs in the background');

      a.sync.didChangeAppLifecycleState(AppLifecycleState.resumed);
      await settle(tester);
      expect(remote.headListeners(uid), 1);
      expect(a.routines.find(push.id)!.name, 'Push AI', reason: 'coming back pulls');
      routinePulls = 0;
      await tester.pump(const Duration(seconds: 5));
      await settle(tester);
      expect(routinePulls, 0, reason: "the listener's first look finds nothing new");
    });
  });

  testWidgets('signing out stops listening', (tester) async {
    await withPhone(tester, (a) async {
      final uid = a.account.user!.uid;
      expect(remote.headListeners(uid), 1);
      await drive(tester, a.account.signOut());
      await settle(tester);
      expect(remote.headListeners(uid), 0);
    });
  });
}
