import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart';

import '../../cloud/cloud_bootstrap.dart';
import '../../models/body_measurement.dart';
import '../../models/checkin.dart';
import '../../models/exercise.dart';
import '../../models/goal.dart';
import '../../models/program.dart';
import '../../models/routine.dart';
import '../../models/routine_exercise.dart';
import '../../models/set_entry.dart';
import '../../models/workout_session.dart';
import 'coach_links.dart';
import 'fake_sync_remote.dart';
import 'firestore_sync_remote.dart';
import 'sync_models.dart';
import 'sync_remote.dart';
import 'sync_schema.dart';

/// What a coach may read of a client's synced data (spec §11): never `meta`,
/// `photos`, `devices` or the head; `measurements` only with `scopes.body`.
/// `checkins` are read only of the coach's own link, by [ClientDataSource.whereEqualsNewest].
enum ClientCollection {
  sessions('sessions'),
  sets('sets'),
  routines('routines'),
  programs('programs'),
  exercises('exercises'),
  goals('goals'),
  measurements('measurements'),
  checkins('checkins');

  const ClientCollection(this.collection);

  /// The Firestore collection under `users/{client}`.
  final String collection;

  SyncEntitySpec get spec => SyncSchema.entities.firstWhere((s) => s.collection == collection);

  static ClientCollection? of(String collection) {
    for (final c in values) {
      if (c.collection == collection) return c;
    }
    return null;
  }
}

/// The coach's phone reading one client's synced documents, in the format
/// the phones push (`SyncRemote`). Every call fails with
/// [SyncRemoteException]; the rules refuse it (`permissionDenied`) unless the
/// coach's link to the client is active, and `measurements` unless it shares
/// body data.
abstract interface class ClientDataSource {
  /// As [SyncRemote.changedSince], under `users/{clientUid}`.
  Future<RemotePage> changedSince(
    String clientUid,
    String collection, {
    required int sinceMicros,
    PageToken? after,
    required int limit,
  });

  /// The newest document's `serverUpdatedAt` in [collection] (µs, null when
  /// it is empty), now and on every change. Fails with
  /// [SyncRemoteException] and ends.
  Stream<int?> newestChange(String clientUid, String collection);

  /// A bounded read (Ruling P26): up to [limit] documents of [collection]
  /// that have the integer [field], largest first (then by id, largest
  /// first); with [atLeast], only those whose [field] is at least it; with
  /// [after], those after that document of an earlier page. Tombstones,
  /// which keep only bookkeeping, have no [field] and never come back. One
  /// field's range and order: Firestore's automatic single-field index.
  Future<List<RemoteDoc>> newestBy(
    String clientUid,
    String collection,
    String field, {
    int? atLeast,
    RemoteDoc? after,
    required int limit,
  });

  /// Up to [limit] documents of [collection] whose [field] is [value] (one
  /// equality: the automatic index).
  Future<List<RemoteDoc>> whereEquals(
    String clientUid,
    String collection,
    String field,
    Object value, {
    required int limit,
  });

  /// Up to [limit] documents of [collection] whose [field] is [value], the
  /// newest [orderBy] (an integer field) first: one equality and one order,
  /// the composite index firestore.indexes.json declares. The only read of
  /// `checkins` the rules allow, with [field] `linkId` and [atLeast] the
  /// link's `createdAt` in ms as a floor on [orderBy] `submittedAt`: the rules
  /// deny the list without it (Ruling R5). [atLeast] keeps documents whose
  /// [orderBy] is at least it.
  Future<List<RemoteDoc>> whereEqualsNewest(
    String clientUid,
    String collection,
    String field,
    Object value, {
    required String orderBy,
    int? atLeast,
    required int limit,
  });
}

/// The real one: the same server reads as sync ([FirestoreSyncRemote]) and a
/// one-document listener for liveness. Firebase is touched only once
/// [CloudBootstrap] is ready; until then (or without it) every call fails as
/// offline. Nothing is kept beyond Firestore's own cache (Ruling P12).
class FirestoreClientData implements ClientDataSource {
  FirestoreClientData(this._cloud, {FirebaseFirestore? firestore})
    : _override = firestore,
      _remote = FirestoreSyncRemote(firestore: firestore);

  final CloudBootstrap _cloud;
  final FirebaseFirestore? _override;
  final FirestoreSyncRemote _remote;
  FirebaseFirestore get _db => _override ?? FirebaseFirestore.instance;

  static const _unavailable = SyncRemoteException(SyncErrorKind.network, 'cloud unavailable');

  static SyncRemoteException _mapped(FirebaseException e) =>
      SyncRemoteException(FirestoreSyncFormat.kindFor(e.code), 'firestore/${e.code}');

  @override
  Future<RemotePage> changedSince(
    String clientUid,
    String collection, {
    required int sinceMicros,
    PageToken? after,
    required int limit,
  }) async {
    if (!await _cloud.ready) throw _unavailable;
    return _remote.changedSince(clientUid, collection, sinceMicros: sinceMicros, after: after, limit: limit);
  }

  CollectionReference<Map<String, dynamic>> _col(String clientUid, String collection) =>
      _db.collection('users').doc(clientUid).collection(collection);

  static const _server = GetOptions(source: Source.server);

  Future<List<RemoteDoc>> _docs(String collection, Query<Map<String, dynamic>> q) async {
    if (!await _cloud.ready) throw _unavailable;
    try {
      final snap = await q.get(_server);
      return [for (final d in snap.docs) ?FirestoreSyncFormat.docFrom(collection, d.id, d.data())];
    } on FirebaseException catch (e) {
      throw _mapped(e);
    }
  }

  @override
  Future<List<RemoteDoc>> newestBy(
    String clientUid,
    String collection,
    String field, {
    int? atLeast,
    RemoteDoc? after,
    required int limit,
  }) async {
    if (!await _cloud.ready) throw _unavailable;
    Query<Map<String, dynamic>> q = _col(clientUid, collection);
    if (atLeast != null) q = q.where(field, isGreaterThanOrEqualTo: atLeast);
    q = q.orderBy(field, descending: true).orderBy(FieldPath.documentId, descending: true).limit(limit);
    if (after != null) q = q.startAfter([after.data[field], after.id]);
    return _docs(collection, q);
  }

  @override
  Future<List<RemoteDoc>> whereEquals(
    String clientUid,
    String collection,
    String field,
    Object value, {
    required int limit,
  }) async {
    if (!await _cloud.ready) throw _unavailable;
    return _docs(collection, _col(clientUid, collection).where(field, isEqualTo: value).limit(limit));
  }

  @override
  Future<List<RemoteDoc>> whereEqualsNewest(
    String clientUid,
    String collection,
    String field,
    Object value, {
    required String orderBy,
    int? atLeast,
    required int limit,
  }) async {
    if (!await _cloud.ready) throw _unavailable;
    var q = _col(clientUid, collection).where(field, isEqualTo: value);
    if (atLeast != null) q = q.where(orderBy, isGreaterThanOrEqualTo: atLeast);
    return _docs(collection, q.orderBy(orderBy, descending: true).limit(limit));
  }

  @override
  Stream<int?> newestChange(String clientUid, String collection) async* {
    if (!await _cloud.ready) throw _unavailable;
    final Stream<QuerySnapshot<Map<String, dynamic>>> snapshots;
    try {
      snapshots = _db
          .collection('users')
          .doc(clientUid)
          .collection(collection)
          .orderBy('serverUpdatedAt', descending: true)
          .limit(1)
          .snapshots();
    } on FirebaseException catch (e) {
      throw _mapped(e);
    }
    yield* snapshots
        .map((s) => s.docs.isEmpty ? null : FirestoreSyncFormat.micros(s.docs.first.data()['serverUpdatedAt']))
        .transform(
          StreamTransformer.fromHandlers(
            handleError: (error, stack, sink) => sink.addError(error is FirebaseException ? _mapped(error) : error, stack),
          ),
        );
  }
}

/// [FakeSyncRemote] seen from the coach's phone, with the coach rules of
/// firestore.rules: [coachUid]'s link to the client must be active, and must
/// share body data for `measurements`. A live listener re-checks whenever
/// [links] change, and fails as Firestore's would when access goes.
class FakeClientData implements ClientDataSource {
  FakeClientData(this.remote, {required this.links, required String? Function() coachUid}) : _coachUid = coachUid;

  final FakeSyncRemote remote;
  final FakeCoachLinks links;
  final String? Function() _coachUid;

  /// [byLink]: the read is a query on `linkId == '{coach}_{client}'`, the one
  /// way the rules let a coach read `checkins`.
  void _check(String clientUid, String collection, {bool byLink = false}) {
    final c = ClientCollection.of(collection);
    final coach = _coachUid();
    final link = coach == null ? null : links['${coach}_$clientUid'];
    if (c == null ||
        link == null ||
        !link.active ||
        (c == ClientCollection.measurements && !link.shareBody) ||
        (c == ClientCollection.checkins && !byLink)) {
      throw SyncRemoteException(SyncErrorKind.permissionDenied, 'coach read of $collection');
    }
  }

  @override
  Future<RemotePage> changedSince(
    String clientUid,
    String collection, {
    required int sinceMicros,
    PageToken? after,
    required int limit,
  }) async {
    _check(clientUid, collection);
    return remote.changedSince(clientUid, collection, sinceMicros: sinceMicros, after: after, limit: limit);
  }

  @override
  Future<List<RemoteDoc>> newestBy(
    String clientUid,
    String collection,
    String field, {
    int? atLeast,
    RemoteDoc? after,
    required int limit,
  }) async {
    _check(clientUid, collection);
    return remote.newestBy(clientUid, collection, field, atLeast: atLeast, after: after, limit: limit);
  }

  @override
  Future<List<RemoteDoc>> whereEquals(
    String clientUid,
    String collection,
    String field,
    Object value, {
    required int limit,
  }) async {
    _check(clientUid, collection);
    return remote.whereEquals(clientUid, collection, field, value, limit: limit);
  }

  @override
  Future<List<RemoteDoc>> whereEqualsNewest(
    String clientUid,
    String collection,
    String field,
    Object value, {
    required String orderBy,
    int? atLeast,
    required int limit,
  }) async {
    final coach = _coachUid();
    // The rules allow a coach's list of check-ins only for his own link, from
    // the link's createdAt on (ofLinkGeneration).
    final byLink = field == 'linkId' && value == '${coach}_$clientUid' && orderBy == 'submittedAt' && atLeast != null;
    _check(clientUid, collection, byLink: byLink);
    return remote.whereEqualsNewest(clientUid, collection, field, value,
        orderBy: orderBy, atLeast: atLeast, limit: limit);
  }

  @override
  Stream<int?> newestChange(String clientUid, String collection) {
    late final StreamController<int?> out;
    StreamSubscription<int?>? changes;
    StreamSubscription<Object?>? linkChanges;
    void stop() {
      changes?.cancel();
      linkChanges?.cancel();
      changes = null;
      linkChanges = null;
    }

    bool allowed() {
      try {
        _check(clientUid, collection);
        return true;
      } on SyncRemoteException catch (e) {
        stop();
        out.addError(e);
        out.close();
        return false;
      }
    }

    out = StreamController<int?>(
      onListen: () {
        if (!allowed()) return;
        changes = remote.newestChange(clientUid, collection).listen(
          (v) {
            if (allowed()) out.add(v);
          },
          onError: (Object e) {
            stop();
            out.addError(e);
            out.close();
          },
        );
        linkChanges = links.coachOf(clientUid).listen((_) => allowed(), onError: (_) {});
      },
      onCancel: stop,
    );
    return out.stream;
  }
}

/// What the coach's phone holds of one client, decoded into the app's models.
@immutable
class ClientSnapshot {
  const ClientSnapshot({
    this.sessions = const [],
    this.setsBySession = const {},
    this.routines = const [],
    this.itemsByRoutine = const {},
    this.programs = const [],
    this.exercises = const {},
    this.exerciseNames = const {},
    this.goals = const [],
    this.measurements = const [],
    this.fromCoach = const {},
    this.bodyHidden = false,
  });

  static const empty = ClientSnapshot();

  /// Newest first, unfinished and deleted ones included.
  final List<WorkoutSession> sessions;

  /// By `set_number`, as the phone lists them.
  final Map<String, List<SetEntry>> setsBySession;

  /// By position, then creation.
  final List<Routine> routines;
  final Map<String, List<RoutineExercise>> itemsByRoutine;

  /// Newest first.
  final List<Program> programs;

  /// The client's exercise documents (their own and changed library ones).
  final Map<String, Exercise> exercises;

  /// Exercise id → the name copied into sets and routine items.
  final Map<String, String> exerciseNames;
  final List<Goal> goals;

  /// Oldest first.
  final List<BodyMeasurement> measurements;

  /// Routine and program ids this coach sent, in the link's current
  /// generation (Ruling P7).
  final Set<String> fromCoach;

  /// The client doesn't share body data with this coach.
  final bool bodyHidden;
}

/// The decoder: pulled documents in, a [ClientSnapshot] out. Each document
/// goes through the sync registry ([SyncCodec.fromRemote] →
/// [SyncCodec.fieldsToRow]) to the model's `fromMap`, as the phone's own
/// store would read it. A missing optional column takes the model's default;
/// a document that still doesn't decode is skipped (and logged); a tombstone
/// removes the record.
class ClientRecords {
  ClientRecords({required this.linkId, this.linkSince});

  /// `{coach}_{client}`: the link whose programs count as [ClientSnapshot.fromCoach].
  final String linkId;

  /// The link's `createdAt`: what this coach's accepted programs from an
  /// earlier link are older than. Null while it isn't known: then nothing
  /// counts as from the coach yet.
  DateTime? linkSince;

  /// Columns a document may lack that the model reads as non-null.
  static const _defaults = <ClientCollection, Map<String, Object>>{
    ClientCollection.sessions: {'duration_seconds': 0},
  };

  final _records = <ClientCollection, Map<String, _Record>>{};

  void apply(ClientCollection c, Iterable<RemoteDoc> docs) {
    final into = _records.putIfAbsent(c, () => {});
    for (final doc in docs) {
      if (doc.deleted) {
        into.remove(doc.id);
        continue;
      }
      final r = _decode(c, doc);
      if (r == null) {
        // Skipped: an older version that did decode is no longer the record.
        into.remove(doc.id);
        debugPrint('Client data: skipped ${doc.collection}/${doc.id}, it does not decode');
        continue;
      }
      into[doc.id] = r;
    }
  }

  /// Forgets everything of [c].
  void drop(ClientCollection c) => _records.remove(c);

  void clear() => _records.clear();

  static _Record? _decode(ClientCollection c, RemoteDoc doc) {
    final spec = c.spec;
    try {
      final fields = SyncCodec.fromRemote(spec, doc.data);
      final row = {...SyncCodec.fieldsToRow(spec, fields), 'id': doc.id};
      for (final MapEntry(:key, :value) in (_defaults[c] ?? const <String, Object>{}).entries) {
        row[key] ??= value;
      }
      final names = <String, String>{
        if (fields['exerciseId'] case final String id)
          if (fields['exerciseName'] case final String name) id: name,
      };
      final coach = doc.data['coachLinkId'] is String ? doc.data['coachLinkId'] as String : null;
      switch (c) {
        case ClientCollection.sessions:
          return _Record(WorkoutSession.fromMap(row));
        case ClientCollection.sets:
          return _Record(SetEntry.fromMap(row), names: names);
        case ClientCollection.routines:
          final items = [
            for (final item in SyncCodec.fieldsToChildRows(spec, doc.id, fields) ?? const <Map<String, Object?>>[])
              RoutineExercise.fromMap(item),
          ];
          for (final item in (fields['items'] as List?) ?? const []) {
            if (item case {'exerciseId': final String id, 'exerciseName': final String name}) names[id] = name;
          }
          return _Record(Routine.fromMap(row), items: items, names: names, coachLink: coach);
        case ClientCollection.programs:
          return _Record(Program.fromMap(row), coachLink: coach);
        case ClientCollection.exercises:
          return _Record(Exercise.fromMap(row));
        case ClientCollection.goals:
          return _Record(Goal.fromMap(row));
        case ClientCollection.measurements:
          final m = BodyMeasurement.fromMap(row);
          return m == null ? null : _Record(m);
        case ClientCollection.checkins:
          final checkin = Checkin.fromFields(doc.id, doc.data);
          return checkin == null ? null : _Record(checkin);
      }
    } catch (_) {
      return null;
    }
  }

  Iterable<T> _all<T>(ClientCollection c) => (_records[c]?.values ?? const <_Record>[]).map((r) => r.value as T);

  bool _ofThisLink(_Record r, DateTime acceptedAt) {
    final since = linkSince;
    return since != null && r.coachLink == linkId && !acceptedAt.isBefore(since);
  }

  ClientSnapshot snapshot({bool bodyHidden = false}) {
    final sets = <String, List<SetEntry>>{};
    for (final s in _all<SetEntry>(ClientCollection.sets)) {
      sets.putIfAbsent(s.sessionId, () => []).add(s);
    }
    for (final list in sets.values) {
      list.sort((a, b) => a.setNumber.compareTo(b.setNumber));
    }
    final routineRecords = (_records[ClientCollection.routines]?.values ?? const <_Record>[]).toList();
    final programRecords = (_records[ClientCollection.programs]?.values ?? const <_Record>[]).toList();
    final fromCoach = <String>{
      // A program from the coach is written when it is accepted, so its
      // routines' createdAt and the program's startedAt are the accept time:
      // after the link's createdAt exactly when the send was of this
      // generation (the server accepts only those, Ruling P7).
      for (final r in routineRecords)
        if (_ofThisLink(r, (r.value as Routine).createdAt)) (r.value as Routine).id,
      for (final r in programRecords)
        if (_ofThisLink(r, (r.value as Program).startedAt)) (r.value as Program).id,
    };
    return ClientSnapshot(
      sessions: _all<WorkoutSession>(ClientCollection.sessions).toList()..sort((a, b) => b.date.compareTo(a.date)),
      setsBySession: sets,
      routines: [for (final r in routineRecords) r.value as Routine]..sort(
        (a, b) => a.position != b.position
            ? a.position.compareTo(b.position)
            : a.createdAt != b.createdAt
            ? a.createdAt.compareTo(b.createdAt)
            : a.id.compareTo(b.id),
      ),
      itemsByRoutine: {for (final r in routineRecords) (r.value as Routine).id: r.items},
      programs: [for (final r in programRecords) r.value as Program]..sort((a, b) => b.startedAt.compareTo(a.startedAt)),
      exercises: {for (final e in _all<Exercise>(ClientCollection.exercises)) e.id: e},
      exerciseNames: {
        for (final c in const [ClientCollection.sets, ClientCollection.routines])
          for (final r in _records[c]?.values ?? const <_Record>[]) ...r.names,
      },
      goals: _all<Goal>(ClientCollection.goals).toList(),
      measurements: bodyHidden
          ? const []
          : (_all<BodyMeasurement>(ClientCollection.measurements).toList()
              ..sort((a, b) => a.measuredAt.compareTo(b.measuredAt))),
      fromCoach: fromCoach,
      bodyHidden: bodyHidden,
    );
  }
}

class _Record {
  _Record(this.value, {this.items = const [], this.names = const {}, this.coachLink});

  final Object value;
  final List<RoutineExercise> items;
  final Map<String, String> names;

  /// The raw document's `coachLinkId`.
  final String? coachLink;
}
