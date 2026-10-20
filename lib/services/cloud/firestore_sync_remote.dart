import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';

import 'backup_phone.dart';
import 'cloud_consent.dart';
import 'sync_models.dart';
import 'sync_remote.dart';

/// [SyncRemote] on Cloud Firestore: the account's documents at
/// `users/{uid}/{collection}/{id}`, the head at `users/{uid}`.
///
/// Every read goes to the server: the offline cache is off (money.md §3.5),
/// and a cached answer would look like "nothing changed". Every call fails
/// only with [SyncRemoteException]. The engine adds its own timeouts, since
/// a commit made offline would otherwise wait for the network.
class FirestoreSyncRemote implements SyncRemote {
  FirestoreSyncRemote({FirebaseFirestore? firestore}) : _override = firestore;

  final FirebaseFirestore? _override;
  FirebaseFirestore get _db => _override ?? FirebaseFirestore.instance;

  static const _server = GetOptions(source: Source.server);

  DocumentReference<Map<String, dynamic>> _head(String uid) => _db.collection('users').doc(uid);

  @override
  Future<RemoteHead?> head(String uid) => _guard(() async {
    final data = (await _head(uid).get(_server)).data();
    return data == null ? null : FirestoreSyncFormat.headFrom(data);
  });

  @override
  Stream<RemoteHead?> watchHead(String uid) => _head(uid)
      .snapshots()
      // This phone's own head write before the server has stamped it (its
      // `lastWriteAt` isn't known yet); the server's copy follows.
      .where((snap) => !snap.metadata.hasPendingWrites)
      .map((snap) {
        final data = snap.data();
        return data == null ? null : FirestoreSyncFormat.headFrom(data);
      })
      .transform(
        StreamTransformer.fromHandlers(
          handleError: (error, stack, sink) => sink.addError(
            error is FirebaseException
                ? SyncRemoteException(FirestoreSyncFormat.kindFor(error.code), 'firestore/${error.code}')
                : error,
            stack,
          ),
        ),
      );

  @override
  Future<RemotePage> changedSince(
    String uid,
    String collection, {
    required int sinceMicros,
    PageToken? after,
    required int limit,
  }) => _guard(() async {
    // One range field plus the document id: served by Firestore's automatic
    // single-field index, so firestore.indexes.json stays empty.
    var q = _head(uid)
        .collection(collection)
        .where('serverUpdatedAt', isGreaterThan: FirestoreSyncFormat.timestamp(sinceMicros))
        .orderBy('serverUpdatedAt')
        .orderBy(FieldPath.documentId)
        .limit(limit);
    if (after != null) {
      q = q.startAfter([FirestoreSyncFormat.timestamp(after.serverMicros), after.docId]);
    }
    final snap = await q.get(_server);
    final docs = [
      for (final d in snap.docs) ?FirestoreSyncFormat.docFrom(collection, d.id, d.data()),
    ];
    PageToken? next;
    if (snap.docs.length == limit) {
      final last = snap.docs.last;
      final micros = FirestoreSyncFormat.micros(last.data()['serverUpdatedAt']);
      if (micros != null) next = PageToken(micros, last.id);
    }
    return RemotePage(docs, next: next);
  });

  @override
  Future<RemoteDoc?> fetch(String uid, String collection, String id) => _guard(() async {
    final snap = await _head(uid).collection(collection).doc(id).get(_server);
    final data = snap.data();
    return data == null ? null : FirestoreSyncFormat.docFrom(collection, id, data);
  });

  @override
  Future<void> commit(String uid, List<RemoteWrite> writes, HeadUpdate head) => _guard(() async {
    final batch = _db.batch();
    final serverTime = FieldValue.serverTimestamp();
    for (final w in writes) {
      final ref = _head(uid).collection(w.collection).doc(w.id);
      final data = FirestoreSyncFormat.documentData(w, serverTime);
      final fields = FirestoreSyncFormat.mergeFields(w);
      if (fields == null) {
        batch.set(ref, data);
      } else {
        batch.set(ref, data, SetOptions(mergeFields: fields));
      }
    }
    batch.set(
      _head(uid),
      FirestoreSyncFormat.headData(head, serverTime),
      SetOptions(mergeFields: FirestoreSyncFormat.headMergeFields(head)),
    );
    await batch.commit();
  });

  @override
  Future<void> setConsent(String uid, Map<String, Object?> consent) =>
      _guard(() => _head(uid).set({'consent': consent}, SetOptions(mergeFields: ['consent'])));

  @override
  Future<void> setBackupPhone(String uid, BackupPhone phone) => _guard(
    () => _head(
      uid,
    ).set(FirestoreSyncFormat.backupData(phone), SetOptions(mergeFields: FirestoreSyncFormat.backupFields)),
  );

  @override
  Future<void> putDevice(String uid, String deviceId, SyncDevice device, {String? appVersion}) => _guard(
    () => _head(uid)
        .collection(FirestoreSyncFormat.devicesCollection)
        .doc(deviceId)
        .set(FirestoreSyncFormat.deviceData(device, FieldValue.serverTimestamp(), appVersion: appVersion)),
  );

  @override
  Future<List<AccountPhone>> devices(String uid) => _guard(() async {
    final snap = await _head(uid).collection(FirestoreSyncFormat.devicesCollection).get(_server);
    return [for (final d in snap.docs) FirestoreSyncFormat.phoneFrom(d.id, d.data())];
  });

  @override
  Future<void> hardDelete(String uid, List<(String, String)> docs) => _guard(() async {
    if (docs.isEmpty) return;
    final batch = _db.batch();
    for (final (collection, id) in docs) {
      batch.delete(_head(uid).collection(collection).doc(id));
    }
    await batch.commit();
  });

  static Future<T> _guard<T>(Future<T> Function() body) async {
    try {
      return await body();
    } on FirebaseException catch (e) {
      throw SyncRemoteException(FirestoreSyncFormat.kindFor(e.code), 'firestore/${e.code}');
    } on TimeoutException {
      throw const SyncRemoteException(SyncErrorKind.network, 'timeout');
    }
  }
}

/// The document format, kept apart from the Firestore calls so it is tested
/// without a Firestore instance. [serverTime] is
/// `FieldValue.serverTimestamp()` in the app and any marker in tests.
class FirestoreSyncFormat {
  FirestoreSyncFormat._();

  static const bookkeeping = {'updatedAt', 'serverUpdatedAt', 'deviceId', 'deleted'};

  static Timestamp timestamp(int micros) => Timestamp.fromMicrosecondsSinceEpoch(micros);

  static int? micros(Object? value) => value is Timestamp ? value.microsecondsSinceEpoch : null;

  /// What a write stores. A tombstone carries only the bookkeeping fields
  /// (the rules refuse anything else).
  static Map<String, Object?> documentData(RemoteWrite w, Object serverTime) => {
    if (!w.isTombstone) ...w.fields!,
    'updatedAt': w.updatedAt,
    'serverUpdatedAt': serverTime,
    'deviceId': w.deviceId,
    'deleted': w.isTombstone,
  };

  /// The fields a live write replaces; everything else in the stored document
  /// stays (fields a newer app version wrote). Listing the fields, rather
  /// than `merge: true`, replaces each one whole, so a list or map that got
  /// shorter doesn't keep old entries. Null for a tombstone, which replaces
  /// the whole document.
  static List<String>? mergeFields(RemoteWrite w) =>
      w.isTombstone ? null : documentData(w, const Object()).keys.toList();

  /// Merged into `users/{uid}` with each push (E7 compares `lastWriteAt`).
  static Map<String, Object?> headData(HeadUpdate head, Object serverTime) => {
    'lastWriteAt': serverTime,
    'lastWriteDevice': head.deviceId,
    'consent': head.consent,
    if (head.backup case final backup?) ...backupData(backup),
  };

  /// The head fields a push replaces, each one whole: `merge: true` would
  /// merge the `consent` map key by key, and an agreement given again after
  /// a withdrawal would keep the withdrawal's `withdrawnAt`. Every other
  /// field of the head (the Pro preview start, the name) stays.
  static const headFields = ['lastWriteAt', 'lastWriteDevice', 'consent'];

  /// The head fields that name the backed-up phone ([BackupPhone]), written
  /// together: with a push that names this phone, or on their own.
  static const backupFields = BackupPhone.headFields;

  /// [headFields], and [backupFields] when [head] names this phone.
  static List<String> headMergeFields(HeadUpdate head) => [...headFields, if (head.backup != null) ...backupFields];

  static Map<String, Object?> backupData(BackupPhone phone) => phone.toHead();

  static RemoteHead headFrom(Map<String, Object?> data) {
    final device = data['lastWriteDevice'];
    return RemoteHead(
      lastWriteMicros: micros(data['lastWriteAt']),
      lastWriteDevice: device is String ? device : null,
      consent: AccountConsent.fromFirestore(data['consent']),
      backupPhone: BackupPhone.fromHead(data),
    );
  }

  /// The account's registry of phones (`users/{uid}/devices`), never synced.
  static const devicesCollection = 'devices';

  /// A registry entry as stored: `lastSeenAt` is [serverTime].
  static Map<String, Object?> deviceData(SyncDevice device, Object serverTime, {String? appVersion}) => {
    'name': device.name,
    'platform': device.platform,
    'appVersion': ?appVersion,
    'lastSeenAt': serverTime,
  };

  static AccountPhone phoneFrom(String id, Map<String, Object?> data) {
    final name = data['name'];
    final platform = data['platform'];
    final seen = data['lastSeenAt'];
    return AccountPhone(
      deviceId: id,
      name: name is String ? name : '',
      platform: platform is String ? platform : SyncDevice.other,
      lastSeen: seen is Timestamp ? seen.toDate() : null,
    );
  }

  /// A stored document, or null if its bookkeeping is broken (it is then
  /// skipped; the rules make that impossible for anything the app wrote).
  static RemoteDoc? docFrom(String collection, String id, Map<String, Object?> data) {
    final updatedAt = data['updatedAt'];
    final deviceId = data['deviceId'];
    final server = micros(data['serverUpdatedAt']);
    if (updatedAt is! int || deviceId is! String || server == null) return null;
    return RemoteDoc(
      collection: collection,
      id: id,
      data: {
        for (final e in data.entries)
          if (!bookkeeping.contains(e.key)) e.key: e.value,
      },
      updatedAt: updatedAt,
      deviceId: deviceId,
      deleted: data['deleted'] == true,
      serverMicros: server,
    );
  }

  static SyncErrorKind kindFor(String code) => switch (code) {
    'unavailable' || 'deadline-exceeded' || 'cancelled' => SyncErrorKind.network,
    'resource-exhausted' => SyncErrorKind.quota,
    'permission-denied' => SyncErrorKind.permissionDenied,
    'unauthenticated' => SyncErrorKind.unauthenticated,
    'invalid-argument' || 'failed-precondition' || 'out-of-range' || 'already-exists' || 'not-found' =>
      SyncErrorKind.invalid,
    _ => SyncErrorKind.other,
  };
}
