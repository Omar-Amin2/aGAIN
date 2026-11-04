import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';
import 'package:workout_tracker/services/cloud/fake_sync_remote.dart';
import 'package:workout_tracker/services/cloud/sync_models.dart';

import '../../support/sync_phone.dart';

/// A routine deleted on another device (an AI app through the MCP server's
/// delete_routine, another phone) lands in this phone's Recently deleted as
/// the sync applies the delete, and Restore brings it back as a copy.
void main() {
  late FakeSyncRemote remote;
  late SharedPreferences prefs;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
  });

  Future<void> settle(WidgetTester tester) => SyncPhone.settle(tester);

  Future<void> withPhone(WidgetTester tester, Future<void> Function(SyncPhone a) body) async {
    remote = testRemote();
    final a = await SyncPhone.open('A', remote: remote, prefs: prefs);
    try {
      await a.signIn(tester);
      await settle(tester);
      await body(a);
    } finally {
      await a.close();
    }
  }

  const bookkeeping = {'updatedAt', 'serverUpdatedAt', 'deviceId', 'deleted'};

  Map<String, Object?> consentOf(String uid) =>
      (remote.headData(uid)!['consent']! as Map).cast<String, Object?>();

  /// What the MCP server's delete_routine writes: a tombstone, as device
  /// "mcp", and the head moved.
  Future<void> aiDeletes(String uid, String id, {String device = 'mcp'}) async {
    final doc = remote.doc(uid, 'routines', id)!;
    await remote.commit(
      uid,
      [RemoteWrite.tombstone(collection: 'routines', id: id, updatedAt: (doc['updatedAt']! as int) + 1000, deviceId: device)],
      HeadUpdate(deviceId: device, consent: consentOf(uid)),
    );
  }

  /// What the server's restore_routine writes for a routine deleted as
  /// [was] (its fields kept in mcp_deleted): a new routine under a new id,
  /// its items under new ids. Returns the new id.
  Future<String> aiRestores(String uid, Map<String, Object?> was) async {
    final id = const Uuid().v4();
    await remote.commit(
      uid,
      [
        RemoteWrite.put(
          collection: 'routines',
          id: id,
          fields: {
            for (final e in was.entries)
              if (!bookkeeping.contains(e.key)) e.key: e.value,
            'position': 99,
            'items': [
              for (final i in (was['items']! as List).cast<Map<String, Object?>>()) {...i, 'id': const Uuid().v4()},
            ],
          },
          updatedAt: (was['updatedAt']! as int) + 2000,
          deviceId: 'mcp',
        ),
      ],
      HeadUpdate(deviceId: 'mcp', consent: consentOf(uid)),
    );
    return id;
  }

  Future<void> pull(WidgetTester tester, SyncPhone a) async {
    await drive(tester, a.sync.syncNow());
    await settle(tester);
  }

  testWidgets('a routine an AI app deleted is in Recently deleted, and Restore brings it back', (tester) async {
    await withPhone(tester, (a) async {
      final uid = a.account.user!.uid;
      final push = await a.saveRoutine('Push', exercises: ['seed-bench-press', 'seed-overhead-press']);
      final workout = await a.startWorkout(routineId: push.id);
      await a.finishWorkout(workout);
      await pull(tester, a);
      expect(a.routines.recentlyDeleted, isEmpty);

      await aiDeletes(uid, push.id);
      await pull(tester, a);
      expect(a.routines.find(push.id), isNull, reason: 'the delete applied');
      final deleted = a.routines.recentlyDeleted.single;
      expect((deleted.id, deleted.name, deleted.exerciseCount), (push.id, 'Push', 2));
      expect(deleted.deletedBy, 'mcp');
      expect(deleted.deletedByAiApp, isTrue);
      expect(deleted.deletedByCoach, isFalse);
      expect(deleted.deletedNote, 'Deleted by an AI app');
      // The sync pushed after it pulled: the workout, its routine cleared
      // (the delete's own rule), but nothing for the routine.
      expect(remote.doc(uid, 'routines', push.id)!['deviceId'], 'mcp', reason: 'a pulled delete sends nothing back');

      // Kept between launches.
      await a.routines.load();
      expect(a.routines.recentlyDeleted.single.deletedByAiApp, isTrue);

      final (back, workouts) = await a.routines.restoreDeleted(a.routines.recentlyDeleted.single);
      expect(back, isNotNull);
      expect(back!.id, isNot(push.id), reason: 'the tombstone is final: a copy, under a new id');
      expect(back.name, 'Push');
      expect([for (final i in a.routines.itemsFor(back.id)) i.exerciseId], ['seed-bench-press', 'seed-overhead-press']);
      expect(workouts, [workout]);
      expect((await a.sessions.getSession(workout))!.routineId, back.id, reason: 'its workout names it again');
      expect(a.routines.recentlyDeleted, isEmpty);

      await pull(tester, a);
      expect(remote.doc(uid, 'routines', back.id)?['name'], 'Push', reason: 'the copy is uploaded');
      expect(remote.doc(uid, 'routines', push.id)!['deleted'], isTrue, reason: 'the old id stays deleted');
    });
  });

  testWidgets('a routine replaced by a coach reads "Replaced by your coach", not the AI app label', (tester) async {
    await withPhone(tester, (a) async {
      final uid = a.account.user!.uid;
      final push = await a.saveRoutine('Push', exercises: ['seed-bench-press']);
      final workout = await a.startWorkout(routineId: push.id);
      await a.finishWorkout(workout);
      await pull(tester, a);

      await aiDeletes(uid, push.id, device: 'coach');
      await pull(tester, a);
      final deleted = a.routines.recentlyDeleted.single;
      expect(deleted.deletedBy, 'coach');
      expect(deleted.deletedByCoach, isTrue);
      expect(deleted.deletedByAiApp, isFalse);
      expect(deleted.deletedNote, 'Replaced by your coach');
    });
  });

  testWidgets("restored by the AI app instead, it leaves Recently deleted, so it can't come back twice", (tester) async {
    await withPhone(tester, (a) async {
      final uid = a.account.user!.uid;
      final push = await a.saveRoutine('Push');
      await pull(tester, a);
      final was = Map<String, Object?>.of(remote.doc(uid, 'routines', push.id)!);

      await aiDeletes(uid, push.id);
      await pull(tester, a);
      expect(a.routines.recentlyDeleted.single.id, push.id);

      final copy = await aiRestores(uid, was);
      await pull(tester, a);
      expect(a.routines.find(copy)?.name, 'Push');
      expect(a.routines.recentlyDeleted, isEmpty, reason: 'back already, through restore_routine');
      expect(a.routines.routines.where((r) => r.name == 'Push'), hasLength(1));
    });
  });

  testWidgets('a routine another phone deleted says so', (tester) async {
    await withPhone(tester, (a) async {
      final legs = await a.saveRoutine('Legs');
      await pull(tester, a);
      final b = await SyncPhone.open('B', remote: remote);
      try {
        await b.signIn(tester);
        await settle(tester);
        await pull(tester, b);
        await b.routines.delete(legs.id);
        await pull(tester, b);
      } finally {
        await b.close();
      }

      await pull(tester, a);
      final deleted = a.routines.recentlyDeleted.single;
      expect(deleted.id, legs.id);
      expect(deleted.deletedBy, 'install-B');
      expect(deleted.deletedByAiApp, isFalse);
    });
  });
}
