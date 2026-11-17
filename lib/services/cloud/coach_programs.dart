import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart';

import '../../cloud/cloud_bootstrap.dart';
import '../../models/coach_program.dart';

/// The live view of the programs coaches send (`users/{client}/coachPrograms`).
/// The coach sends and the client accepts through [CoachApi]; this only reads.
abstract interface class CoachPrograms {
  /// The sends of [clientUid] still waiting to be started, as they change.
  Stream<List<PendingProgram>> pendingFor(String clientUid);

  /// The newest send of link [linkId] to [clientUid], whatever became of it;
  /// null when there is none.
  Stream<PendingProgram?> latestSent(String clientUid, String linkId);
}

/// The coach's saved programs (`coaches/{coach}/templates`).
abstract interface class CoachTemplates {
  Stream<List<CoachTemplate>> of(String coachUid);
}

/// [data] with its top-level Timestamps as DateTimes, which is what the models
/// read (Ruling P20: left as Timestamps, `sentAt` would silently be "now").
Map<String, Object?> _plain(Map<String, Object?> data) => {
  for (final e in data.entries) e.key: e.value is Timestamp ? (e.value as Timestamp).toDate() : e.value,
};

/// The real one. Firebase is touched only once [CloudBootstrap] is ready;
/// until then (or without it) a watch is empty.
class FirestoreCoachPrograms implements CoachPrograms {
  FirestoreCoachPrograms(this._cloud);

  final CloudBootstrap _cloud;

  Stream<QuerySnapshot<Map<String, dynamic>>?> _snapshots(
    String clientUid,
    Query<Map<String, dynamic>> Function(CollectionReference<Map<String, dynamic>> c) query,
  ) async* {
    if (!await _cloud.ready) {
      yield null;
      return;
    }
    yield* query(FirebaseFirestore.instance.collection('users/$clientUid/coachPrograms')).snapshots();
  }

  static List<PendingProgram> _parse(QuerySnapshot<Map<String, dynamic>>? s) =>
      s == null ? const [] : parsePrograms(s.docs.map((d) => (d.id, d.data())));

  @override
  Stream<List<PendingProgram>> pendingFor(String clientUid) => _snapshots(
    clientUid,
    (c) => c.where('status', isEqualTo: 'pending'),
  ).map((s) => _parse(s)..sort((a, b) => b.sentAt.compareTo(a.sentAt)));

  // Filtered by link: the rules let a coach read a send only by its link
  // (Ruling P19). Its index is firestore.indexes.json's (linkId, sentAt desc).
  @override
  Stream<PendingProgram?> latestSent(String clientUid, String linkId) => _snapshots(
    clientUid,
    (c) => c.where('linkId', isEqualTo: linkId).orderBy('sentAt', descending: true).limit(1),
  ).map((s) => _parse(s).firstOrNull);

  /// The documents that are sends, skipping (and logging) any that aren't:
  /// one odd document shouldn't take the list down.
  @visibleForTesting
  static List<PendingProgram> parsePrograms(Iterable<(String, Map<String, Object?>)> docs) {
    final out = <PendingProgram>[];
    for (final (id, data) in docs) {
      try {
        out.add(PendingProgram.fromJson(id, _plain(data)));
      } catch (e) {
        // Anything a malformed document throws, so it never errors the stream.
        debugPrint('Skipping a coach program: $e');
      }
    }
    return out;
  }
}

class FirestoreCoachTemplates implements CoachTemplates {
  FirestoreCoachTemplates(this._cloud);

  final CloudBootstrap _cloud;

  @override
  Stream<List<CoachTemplate>> of(String coachUid) async* {
    if (!await _cloud.ready) {
      yield const [];
      return;
    }
    yield* FirebaseFirestore.instance
        .collection('coaches/$coachUid/templates')
        .snapshots()
        .map((s) => parseTemplates(s.docs.map((d) => (d.id, d.data()))));
  }

  /// The documents that are templates, newest first; odd ones are skipped and logged.
  @visibleForTesting
  static List<CoachTemplate> parseTemplates(Iterable<(String, Map<String, Object?>)> docs) {
    final out = <CoachTemplate>[];
    for (final (id, data) in docs) {
      try {
        final json = _plain(data);
        final updated = json['updatedAt'];
        out.add(CoachTemplate(
          id: id,
          program: CoachProgramPayload.fromJson(json),
          // A server timestamp not yet resolved in a local snapshot is now.
          updatedAt: updated is DateTime ? updated : DateTime.now(),
        ));
      } catch (e) {
        debugPrint('Skipping a coach template: $e');
      }
    }
    return out..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
  }
}

/// In memory. Live like [FakeCoachLinks]: a watch emits now and on each change.
class FakeCoachPrograms implements CoachPrograms {
  final _sends = <String, (String, PendingProgram)>{};
  final _changes = StreamController<void>.broadcast(sync: true);
  final _errors = StreamController<(Object, bool)>.broadcast(sync: true);

  /// Open `pendingFor` and `latestSent` listeners, so a test can tell whether
  /// a stream was still listening when something happened.
  int listeners = 0;

  /// Every open watch errors once. It keeps listening, unless [terminal]:
  /// then it closes after the error, as FlutterFire's `snapshots()` does.
  void failWatchers(Object error, {bool terminal = false}) => _errors.add((error, terminal));

  PendingProgram? operator [](String id) => _sends[id]?.$2;

  /// Adds or replaces a send in [clientUid]'s account, as the server would.
  void put(String clientUid, PendingProgram p) {
    _sends[p.id] = (clientUid, p);
    _changes.add(null);
  }

  /// The client whose account holds send [id].
  String? clientOf(String id) => _sends[id]?.$1;

  /// Every send in [clientUid]'s account.
  List<PendingProgram> of(String clientUid) => [
    for (final (c, p) in _sends.values)
      if (c == clientUid) p,
  ];

  Stream<T> _watch<T>(T Function() read) {
    late StreamController<T> c;
    var ended = false;
    StreamSubscription<void>? changes;
    StreamSubscription<(Object, bool)>? errors;
    c = StreamController<T>(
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
  Stream<List<PendingProgram>> pendingFor(String clientUid) =>
      _watch(() => [for (final p in of(clientUid)) if (p.status == PendingStatus.pending) p]);

  // Filtered by link, as the rules require of a coach's query (Ruling P19).
  @override
  Stream<PendingProgram?> latestSent(String clientUid, String linkId) => _watch(() {
    PendingProgram? latest;
    for (final p in of(clientUid)) {
      if (p.linkId == linkId && (latest == null || p.sentAt.isAfter(latest.sentAt))) latest = p;
    }
    return latest;
  });
}

class FakeCoachTemplates implements CoachTemplates {
  final _templates = <String, (String, CoachTemplate)>{};
  final _changes = StreamController<void>.broadcast(sync: true);

  CoachTemplate? operator [](String id) => _templates[id]?.$2;

  /// Adds or replaces a template of [coachUid], as the server would.
  void put(String coachUid, CoachTemplate t) {
    _templates[t.id] = (coachUid, t);
    _changes.add(null);
  }

  /// Removes [id]; with [coachUid], only when it is that coach's.
  void remove(String id, {String? coachUid}) {
    if (coachUid != null && _templates[id]?.$1 != coachUid) return;
    if (_templates.remove(id) != null) _changes.add(null);
  }

  int count(String coachUid) => _templates.values.where((e) => e.$1 == coachUid).length;

  /// Watches opened from now on fail with this and close, as Firestore's do.
  Object? failWatches;

  @override
  Stream<List<CoachTemplate>> of(String coachUid) {
    List<CoachTemplate> read() => [
      for (final (c, t) in _templates.values)
        if (c == coachUid) t,
    ]..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    late StreamController<List<CoachTemplate>> c;
    StreamSubscription<void>? changes;
    c = StreamController<List<CoachTemplate>>(
      onListen: () {
        if (failWatches case final e?) {
          c.addError(e);
          c.close();
          return;
        }
        c.add(read());
        changes = _changes.stream.listen((_) => c.add(read()));
      },
      onCancel: () => changes?.cancel(),
    );
    return c.stream;
  }
}
