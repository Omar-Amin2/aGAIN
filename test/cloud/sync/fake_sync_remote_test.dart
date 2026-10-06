import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/services/cloud/fake_sync_remote.dart';
import 'package:workout_tracker/services/cloud/firestore_sync_remote.dart';
import 'package:workout_tracker/services/cloud/sync_models.dart';
import 'package:workout_tracker/services/cloud/sync_remote.dart';

import 'sync_harness.dart';

void main() {
  late TestClock clock;
  late FakeSyncRemote remote;
  final head = HeadUpdate(deviceId: 'dev-a', consent: consent.toFirestore());

  setUp(() {
    clock = TestClock();
    remote = fakeRemote(clock);
  });

  RemoteWrite put(String id, Map<String, Object?> fields, {int? at, String collection = 'sets'}) =>
      RemoteWrite.put(collection: collection, id: id, fields: fields, updatedAt: at ?? clock.ms, deviceId: 'dev-a');
  RemoteWrite tomb(String id, {int? at}) =>
      RemoteWrite.tombstone(collection: 'sets', id: id, updatedAt: at ?? clock.ms, deviceId: 'dev-a');

  Matcher refused() => throwsA(isA<SyncRemoteException>().having((e) => e.kind, 'kind', SyncErrorKind.permissionDenied));

  group('mirrors firestore.rules', () {
    test('an older write never replaces a newer one; an equal one is a harmless retry', () async {
      await remote.commit(uid, [put('a', {'reps': 5}, at: 2000)], head);
      await expectLater(remote.commit(uid, [put('a', {'reps': 6}, at: 1999)], head), refused());
      await remote.commit(uid, [put('a', {'reps': 5}, at: 2000)], head);
      expect(remote.doc(uid, 'sets', 'a')!['reps'], 5);
    });

    test('tombstones are final and carry no data', () async {
      await remote.commit(uid, [put('a', {'reps': 5}, at: 1000)], head);
      await remote.commit(uid, [tomb('a', at: 2000)], head);
      expect(remote.doc(uid, 'sets', 'a')!.keys, unorderedEquals(['updatedAt', 'deviceId', 'deleted', 'serverUpdatedAt']));
      await expectLater(remote.commit(uid, [put('a', {'reps': 5}, at: 3000)], head), refused());
      await remote.commit(uid, [tomb('a', at: 3000)], head);
    });

    test('a clock more than a day ahead of the server is refused', () async {
      await expectLater(
        remote.commit(uid, [put('a', {}, at: clock.ms + const Duration(days: 2).inMilliseconds)], head),
        refused(),
      );
      await remote.commit(uid, [put('a', {}, at: clock.ms + const Duration(hours: 12).inMilliseconds)], head);
    });

    test('only the synced collections, ids up to 128 characters and 64 fields', () async {
      await expectLater(remote.commit(uid, [put('a', {}, collection: 'secrets')], head), refused());
      await expectLater(remote.commit(uid, [put('x' * 129, {})], head), refused());
      await remote.commit(uid, [put('x' * 128, {})], head);
      final wide = {for (var i = 0; i < 61; i++) 'f$i': i}; // + 4 bookkeeping = 65
      await expectLater(remote.commit(uid, [put('w', wide)], head), refused());
    });

    test('a batch is atomic, and its documents share one server time', () async {
      await remote.commit(uid, [put('old', {}, at: 5000)], head);
      await expectLater(
        remote.commit(uid, [put('new', {}), put('old', {}, at: 4000)], head),
        refused(),
      );
      expect(remote.doc(uid, 'sets', 'new'), isNull);
      await remote.commit(uid, [put('b', {}), put('c', {})], head);
      expect(remote.doc(uid, 'sets', 'b')!['serverUpdatedAt'], remote.doc(uid, 'sets', 'c')!['serverUpdatedAt']);
    });

    test('a live write replaces its fields and keeps ones it does not know', () async {
      remote.seed(uid, 'sets', 'a', {'reps': 5, 'futureField': 'kept', 'updatedAt': 1, 'deviceId': 'x', 'deleted': false});
      await remote.commit(uid, [put('a', {'reps': 6, 'rpe': null})], head);
      expect(remote.doc(uid, 'sets', 'a'), containsPair('futureField', 'kept'));
      expect(remote.doc(uid, 'sets', 'a'), containsPair('reps', 6));
      expect(remote.doc(uid, 'sets', 'a'), containsPair('rpe', null));
    });

    test('the head gets the server time, the device and the consent; the preview start stays', () async {
      remote.seedHead(uid, {'proPreviewStartedAt': 1234, 'displayName': 'Alice'});
      await remote.commit(uid, [put('a', {})], head);
      final h = remote.headData(uid)!;
      expect(h['lastWriteDevice'], 'dev-a');
      expect(h['lastWriteAt'], isA<int>());
      expect(h['consent'], consent.toFirestore());
      expect(h['proPreviewStartedAt'], 1234);
      expect(h['displayName'], 'Alice');
    });

    test('a malformed consent is refused with the batch', () async {
      const bad = HeadUpdate(deviceId: 'dev-a', consent: {'cloudAt': 'yes'});
      await expectLater(remote.commit(uid, [put('a', {})], bad), refused());
      expect(remote.doc(uid, 'sets', 'a'), isNull);
    });

    test('values Firestore would not store as the contract says are refused', () async {
      await expectLater(remote.commit(uid, [put('a', {'when': DateTime(2026)})], head), refused());
      await expectLater(remote.commit(uid, [put('a', {'grid': [[1], [2]]})], head), refused());
    });
  });

  group('queries', () {
    test('page by (serverUpdatedAt, id), even through a batch that shares one time', () async {
      await remote.commit(uid, [for (var i = 0; i < 7; i++) put('d$i', {'i': i})], head);
      await remote.commit(uid, [put('late', {})], head);
      final seen = <String>[];
      PageToken? after;
      do {
        final page = await remote.changedSince(uid, 'sets', sinceMicros: 0, after: after, limit: 3);
        seen.addAll(page.docs.map((d) => d.id));
        after = page.next;
      } while (after != null);
      expect(seen, ['d0', 'd1', 'd2', 'd3', 'd4', 'd5', 'd6', 'late']);
    });

    test('a query costs at least one read', () async {
      await remote.changedSince(uid, 'sets', sinceMicros: 0, limit: 10);
      expect(remote.reads, 1);
    });
  });

  group('knobs', () {
    test('offline and revoked access fail every call', () async {
      remote.offline = true;
      await expectLater(remote.head(uid), throwsA(isA<SyncRemoteException>().having((e) => e.kind, 'kind', SyncErrorKind.network)));
      remote.offline = false;
      remote.revokeAccess(uid);
      await expectLater(remote.head(uid), refused());
    });

    test('a lost acknowledgement applies the batch and still fails', () async {
      remote.failNextCommit(SyncErrorKind.network, afterApplying: true);
      await expectLater(remote.commit(uid, [put('a', {})], head), throwsA(isA<SyncRemoteException>()));
      expect(remote.doc(uid, 'sets', 'a'), isNotNull);
    });
  });

  group('FirestoreSyncFormat', () {
    test('a live write lists its fields for mergeFields; a tombstone replaces the document', () {
      final live = put('a', {'reps': 5, 'rpe': null}, at: 10);
      expect(FirestoreSyncFormat.documentData(live, 'T'), {
        'reps': 5,
        'rpe': null,
        'updatedAt': 10,
        'serverUpdatedAt': 'T',
        'deviceId': 'dev-a',
        'deleted': false,
      });
      expect(FirestoreSyncFormat.mergeFields(live), unorderedEquals(['reps', 'rpe', 'updatedAt', 'serverUpdatedAt', 'deviceId', 'deleted']));
      final t = tomb('a', at: 11);
      expect(FirestoreSyncFormat.documentData(t, 'T'), {
        'updatedAt': 11,
        'serverUpdatedAt': 'T',
        'deviceId': 'dev-a',
        'deleted': true,
      });
      expect(FirestoreSyncFormat.mergeFields(t), isNull);
    });

    test('the head update carries the server time, device and consent', () {
      expect(FirestoreSyncFormat.headData(head, 'T'), {
        'lastWriteAt': 'T',
        'lastWriteDevice': 'dev-a',
        'consent': consent.toFirestore(),
      });
    });

    test('stored documents split into bookkeeping and data, timestamps to microseconds', () {
      final ts = Timestamp.fromMicrosecondsSinceEpoch(1790000000123456);
      final doc = FirestoreSyncFormat.docFrom('sets', 'a', {
        'reps': 5,
        'updatedAt': 9,
        'deviceId': 'd',
        'deleted': false,
        'serverUpdatedAt': ts,
      })!;
      expect(doc.data, {'reps': 5});
      expect(doc.serverMicros, 1790000000123456);
      expect(FirestoreSyncFormat.timestamp(doc.serverMicros), ts);
      expect(FirestoreSyncFormat.docFrom('sets', 'b', {'updatedAt': 'x', 'deviceId': 'd', 'serverUpdatedAt': ts}), isNull);
      expect(FirestoreSyncFormat.headFrom({'lastWriteAt': ts, 'lastWriteDevice': 'd'}).lastWriteMicros, 1790000000123456);
    });

    test('Firestore error codes map to sync error kinds', () {
      const cases = {
        'unavailable': SyncErrorKind.network,
        'deadline-exceeded': SyncErrorKind.network,
        'resource-exhausted': SyncErrorKind.quota,
        'permission-denied': SyncErrorKind.permissionDenied,
        'unauthenticated': SyncErrorKind.unauthenticated,
        'invalid-argument': SyncErrorKind.invalid,
        'internal': SyncErrorKind.other,
        'aborted': SyncErrorKind.other,
      };
      cases.forEach((code, kind) => expect(FirestoreSyncFormat.kindFor(code), kind, reason: code));
    });
  });
}
