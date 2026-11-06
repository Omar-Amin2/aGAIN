import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart';

import '../../cloud/cloud_bootstrap.dart';
import '../../models/checkin.dart';

/// The live view of the check-ins coaches ask for
/// (`users/{client}/checkinRequests`). The server writes them (the coach's
/// route, the weekly scheduler); the client answers by writing a check-in, and
/// the server marks the request `answered`. This only reads.
abstract interface class CheckinRequests {
  /// The requests of [clientUid] still open, as they change (the client's own
  /// read).
  Stream<List<PendingCheckin>> openFor(String clientUid);

  /// The newest [limit] requests of link [linkId] to [clientUid], whatever
  /// became of them (the coach's read: rules allow it only by the link).
  Stream<List<PendingCheckin>> ofLink(
    String clientUid,
    String linkId, {
    int limit = 30,
  });

  /// Whether request [id] of [clientUid] is still open, read from the server
  /// (never the phone's cache): a check-in is saved only for one that is.
  Future<bool> isOpen(String clientUid, String id);
}

/// [data] with its top-level Timestamps as DateTimes, which is what the models
/// read (Ruling P20: left as Timestamps, `createdAt` would silently be "now").
Map<String, Object?> _plain(Map<String, Object?> data) => {
  for (final e in data.entries)
    e.key: e.value is Timestamp ? (e.value as Timestamp).toDate() : e.value,
};

/// The real one. Firebase is touched only once [CloudBootstrap] is ready;
/// until then (or without it) a watch is empty.
class FirestoreCheckinRequests implements CheckinRequests {
  FirestoreCheckinRequests(this._cloud);

  final CloudBootstrap _cloud;

  Stream<List<PendingCheckin>> _snapshots(
    String clientUid,
    Query<Map<String, dynamic>> Function(
      CollectionReference<Map<String, dynamic>> c,
    )
    query,
  ) async* {
    if (!await _cloud.ready) {
      yield const [];
      return;
    }
    yield* query(
      FirebaseFirestore.instance.collection('users/$clientUid/checkinRequests'),
    ).snapshots().map(
      (s) => parseRequests(s.docs.map((d) => (d.id, d.data()))),
    );
  }

  @override
  Stream<List<PendingCheckin>> openFor(String clientUid) =>
      _snapshots(clientUid, (c) => c.where('status', isEqualTo: 'open'));

  // Filtered by link, as the rules require of a coach's query; its index is
  // firestore.indexes.json's (linkId, createdAt desc).
  @override
  Stream<List<PendingCheckin>> ofLink(
    String clientUid,
    String linkId, {
    int limit = 30,
  }) => _snapshots(
    clientUid,
    (c) => c
        .where('linkId', isEqualTo: linkId)
        .orderBy('createdAt', descending: true)
        .limit(limit),
  );

  @override
  Future<bool> isOpen(String clientUid, String id) async {
    if (!await _cloud.ready) throw StateError('Firebase is not ready');
    final doc = await FirebaseFirestore.instance
        .doc('users/$clientUid/checkinRequests/$id')
        .get(const GetOptions(source: Source.server));
    return doc.exists && doc.data()?['status'] == 'open';
  }

  /// The documents that are requests, newest first; odd ones are skipped and
  /// logged, so one can't take the list down.
  @visibleForTesting
  static List<PendingCheckin> parseRequests(
    Iterable<(String, Map<String, Object?>)> docs,
  ) {
    final out = <PendingCheckin>[];
    for (final (id, data) in docs) {
      try {
        out.add(PendingCheckin.fromJson(id, _plain(data)));
      } catch (e) {
        debugPrint('Skipping a check-in request: $e');
      }
    }
    return out..sort((a, b) => b.createdAt.compareTo(a.createdAt));
  }
}

/// In memory. Live like [FakeCoachPrograms]: a watch emits now and on each
/// change, and reads what firestore.rules allows.
class FakeCheckinRequests implements CheckinRequests {
  final _requests = <String, (String, PendingCheckin)>{};
  final _changes = StreamController<void>.broadcast(sync: true);
  final _errors = StreamController<(Object, bool)>.broadcast(sync: true);

  /// Open watches, so a test can tell whether a stream was still listening.
  int listeners = 0;

  /// Every open watch errors once. It keeps listening, unless [terminal]:
  /// then it closes after the error, as FlutterFire's `snapshots()` does.
  void failWatchers(Object error, {bool terminal = false}) =>
      _errors.add((error, terminal));

  PendingCheckin? operator [](String id) => _requests[id]?.$2;

  /// Adds or replaces a request in [clientUid]'s account, as the server would.
  void put(String clientUid, PendingCheckin r) {
    _requests[r.id] = (clientUid, r);
    _changes.add(null);
  }

  /// The server marking request [id] answered by check-in [checkinId].
  void answer(String id, String checkinId) {
    final r = _requests[id];
    if (r == null) return;
    put(r.$1, r.$2.copyWith(status: 'answered', checkinId: checkinId));
  }

  /// Every request in [clientUid]'s account.
  List<PendingCheckin> of(String clientUid) => [
    for (final (c, r) in _requests.values)
      if (c == clientUid) r,
  ];

  Stream<List<PendingCheckin>> _watch(List<PendingCheckin> Function() read) {
    late StreamController<List<PendingCheckin>> c;
    var ended = false;
    StreamSubscription<void>? changes;
    StreamSubscription<(Object, bool)>? errors;
    c = StreamController<List<PendingCheckin>>(
      onListen: () {
        listeners++;
        c.add(read());
        changes = _changes.stream.listen((_) => c.add(read()));
        errors = _errors.stream.listen((e) {
          c.addError(e.$1);
          if (e.$2) {
            c.close();
            changes?.cancel();
            errors?.cancel();
            listeners--;
            ended = true;
          }
        });
      },
      onCancel: () {
        if (!ended) listeners--;
        changes?.cancel();
        errors?.cancel();
      },
    );
    return c.stream;
  }

  @override
  Stream<List<PendingCheckin>> openFor(String clientUid) => _watch(
    () => [
      for (final r in of(clientUid))
        if (r.isOpen) r,
    ]..sort((a, b) => b.createdAt.compareTo(a.createdAt)),
  );

  /// The next [isOpen] read fails with this.
  Object? failIsOpen;

  @override
  Future<bool> isOpen(String clientUid, String id) async {
    final error = failIsOpen;
    if (error != null) {
      failIsOpen = null;
      throw error;
    }
    final r = _requests[id];
    return r != null && r.$1 == clientUid && r.$2.isOpen;
  }

  // Filtered by link, as the rules require of a coach's query.
  @override
  Stream<List<PendingCheckin>> ofLink(
    String clientUid,
    String linkId, {
    int limit = 30,
  }) => _watch(
    () => ([
      for (final r in of(clientUid))
        if (r.linkId == linkId) r,
    ]..sort((a, b) => b.createdAt.compareTo(a.createdAt))).take(limit).toList(),
  );
}
