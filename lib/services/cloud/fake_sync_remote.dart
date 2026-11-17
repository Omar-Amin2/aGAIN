import 'dart:async';
import 'dart:convert';

import 'package:firebase_core/firebase_core.dart' show FirebaseException;

import 'backup_phone.dart';
import 'cloud_consent.dart';
import 'cloud_data_eraser.dart';
import 'sync_models.dart';
import 'sync_remote.dart';

/// An in-memory Firestore for sync tests that enforces firestore.rules where
/// sync depends on them, so the engine is tested against the real refusals:
/// - only `users/{uid}` and the synced collections under it;
/// - stamped documents: `updatedAt` an int no more than a day ahead of the
///   server clock, `deviceId` 1-64 characters, `deleted` a bool, a tombstone
///   with nothing else, ids of at most 128 characters and at most 64 fields;
/// - an older write never replaces a newer one, and tombstones are final;
/// - the head document's types, the consent shape, a once-only Pro preview
///   start, and `lastWriteAt` always the server time;
/// - the backed-up phone's fields in the head, and the registry's entries
///   (`devices`, [putDevice]).
///
/// A batch is atomic: one refused write refuses all of it. Every document in
/// a batch gets the same `serverUpdatedAt`, as in Firestore. Knobs simulate
/// the network ([offline], [failNextCommit], [beforeCommit]) and lost access
/// ([revokeAccess]); counters show what a sync cost.
///
/// It also serves account deletion's [AccountDocuments], so a test can erase
/// the very documents the sync engine wrote (failing like Firestore does,
/// with a `FirebaseException`).
class FakeSyncRemote implements SyncRemote, AccountDocuments {
  FakeSyncRemote({int Function()? clockMicros})
    : _clock = clockMicros ?? (() => DateTime.now().microsecondsSinceEpoch);

  /// Must match `syncedCollection()` in firestore.rules (a test checks it).
  static const syncedCollections = [
    'routines',
    'sessions',
    'sets',
    'exercises',
    'goals',
    'programs',
    'measurements',
    'meta',
    'photos',
    'checkins',
  ];

  static const _dayMs = 86400000;

  /// What `validConsent()` in firestore.rules lets `users/{uid}.consent` hold.
  static const _consentKeys = {'cloudAt', 'bodyDataAt', 'photosAt', 'version', 'changedAt', 'withdrawnAt'};
  static const _bookkeeping = {'updatedAt', 'serverUpdatedAt', 'deviceId', 'deleted'};

  final int Function() _clock;
  int _lastServerMicros = 0;
  final _users = <String, _User>{};
  final _denied = <String>{};
  final _failures = <(SyncErrorKind, bool)>[];

  /// Every call fails as if there were no network.
  bool offline = false;

  /// Runs before a commit is checked and applied (to interleave app writes
  /// with an upload in flight).
  Future<void> Function(List<RemoteWrite> writes)? beforeCommit;

  /// Runs before each cursor query.
  Future<void> Function(String collection)? beforeQuery;

  /// Firestore's batch limit.
  int maxBatchWrites = 500;

  /// Billed document reads (a query costs at least one).
  int reads = 0;

  /// Billed document writes, head included.
  int writes = 0;
  int commits = 0;
  int queries = 0;

  /// [queries] per collection.
  final queriesBy = <String, int>{};

  /// Server time now, in microseconds; strictly increasing.
  int get nowMicros => _serverMicros();

  int _serverMicros() {
    final t = _clock();
    _lastServerMicros = t > _lastServerMicros ? t : _lastServerMicros + 1;
    return _lastServerMicros;
  }

  // ---- knobs ----------------------------------------------------------------------

  /// The next commit fails with [kind]. With [afterApplying], the server
  /// applies it first: the acknowledgement is what gets lost.
  void failNextCommit(SyncErrorKind kind, {bool afterApplying = false}) => _failures.add((kind, afterApplying));

  /// Every request for [uid] is refused (signed out on the server, token
  /// revoked).
  void revokeAccess(String uid) => _denied.add(uid);
  void restoreAccess(String uid) => _denied.remove(uid);

  /// Writes a document directly, bypassing the rules (existing server state).
  void seed(String uid, String collection, String id, Map<String, Object?> data, {int? serverMicros}) {
    _user(uid).docs(collection)[id] = _Doc(Map.of(data), serverMicros ?? _serverMicros());
    _collectionChanged(uid, collection);
  }

  /// Writes the head document directly.
  void seedHead(String uid, Map<String, Object?> data) => _user(uid).head = Map.of(data);

  // ---- inspection -----------------------------------------------------------------

  /// A document's stored fields (bookkeeping included, `serverUpdatedAt` in
  /// microseconds), or null.
  Map<String, Object?>? doc(String uid, String collection, String id) {
    final d = _users[uid]?.cols[collection]?[id];
    return d == null ? null : {...d.data, 'serverUpdatedAt': d.serverMicros};
  }

  Map<String, Map<String, Object?>> docs(String uid, String collection) => {
    for (final MapEntry(key: id, value: d) in (_users[uid]?.cols[collection] ?? const <String, _Doc>{}).entries)
      id: {...d.data, 'serverUpdatedAt': d.serverMicros},
  };

  /// The head document as stored (`lastWriteAt` in microseconds), or null.
  Map<String, Object?>? headData(String uid) {
    final h = _users[uid]?.head;
    return h == null ? null : Map.of(h);
  }

  // ---- SyncRemote -------------------------------------------------------------------

  @override
  Future<RemoteHead?> head(String uid) async {
    _gate(uid);
    reads++;
    return _headOf(uid);
  }

  /// Listeners of [watchHead], per account.
  final _headWatchers = <String, Set<StreamController<RemoteHead?>>>{};

  /// How many listeners [uid]'s head has now.
  int headListeners(String uid) => _headWatchers[uid]?.length ?? 0;

  @override
  Stream<RemoteHead?> watchHead(String uid) {
    late final StreamController<RemoteHead?> c;
    c = StreamController<RemoteHead?>(
      onListen: () {
        try {
          _gate(uid);
        } on SyncRemoteException catch (e) {
          c.addError(e);
          c.close();
          return;
        }
        _headWatchers.putIfAbsent(uid, () => {}).add(c);
        reads++;
        c.add(_headOf(uid));
      },
      onCancel: () => _headWatchers[uid]?.remove(c),
    );
    return c.stream;
  }

  void _headChanged(String uid) {
    final watchers = _headWatchers[uid];
    if (watchers == null || watchers.isEmpty) return;
    final head = _headOf(uid);
    for (final c in watchers) {
      reads++;
      c.add(head);
    }
  }

  RemoteHead? _headOf(String uid) {
    final h = _users[uid]?.head;
    if (h == null) return null;
    return RemoteHead(
      lastWriteMicros: h['lastWriteAt'] as int?,
      lastWriteDevice: h['lastWriteDevice'] as String?,
      consent: AccountConsent.fromFirestore(h['consent']),
      backupPhone: BackupPhone.fromHead(h),
    );
  }

  @override
  Future<RemotePage> changedSince(
    String uid,
    String collection, {
    required int sinceMicros,
    PageToken? after,
    required int limit,
  }) async {
    await beforeQuery?.call(collection);
    _gate(uid);
    if (!syncedCollections.contains(collection)) throw _refused();
    queries++;
    queriesBy.update(collection, (n) => n + 1, ifAbsent: () => 1);
    final all = [
      for (final MapEntry(key: id, value: d) in (_users[uid]?.cols[collection] ?? const <String, _Doc>{}).entries)
        if (d.serverMicros > sinceMicros) (id, d),
    ]..sort((a, b) {
      final byTime = a.$2.serverMicros.compareTo(b.$2.serverMicros);
      return byTime != 0 ? byTime : a.$1.compareTo(b.$1);
    });
    final start = after == null
        ? 0
        : all.indexWhere(
            (e) =>
                e.$2.serverMicros > after.serverMicros ||
                (e.$2.serverMicros == after.serverMicros && e.$1.compareTo(after.docId) > 0),
          );
    final page = start < 0 ? const <(String, _Doc)>[] : all.skip(start).take(limit).toList();
    reads += page.isEmpty ? 1 : page.length;
    final docs = [for (final (id, d) in page) _toRemote(collection, id, d)];
    return RemotePage(
      docs,
      next: page.length == limit ? PageToken(page.last.$2.serverMicros, page.last.$1) : null,
    );
  }

  /// As `ClientDataSource.newestBy`: the documents with the integer
  /// [field] (at least [atLeast]), largest first then by id, after [after].
  /// Counted in [queries], [queriesBy] and [reads].
  Future<List<RemoteDoc>> newestBy(
    String uid,
    String collection,
    String field, {
    int? atLeast,
    RemoteDoc? after,
    required int limit,
  }) async {
    int order((String, _Doc) a, (String, _Doc) b) {
      final byField = (b.$2.data[field] as int).compareTo(a.$2.data[field] as int);
      return byField != 0 ? byField : b.$1.compareTo(a.$1);
    }

    final all = _query(uid, collection, (d) {
      final v = d.data[field];
      return v is int && (atLeast == null || v >= atLeast);
    })..sort(order);
    var start = 0;
    if (after != null) {
      final cursor = (after.id, _Doc({field: after.data[field]}, 0));
      start = all.indexWhere((e) => order(e, cursor) > 0);
      if (start < 0) start = all.length;
    }
    return _billed(collection, all.skip(start).take(limit).toList());
  }

  /// As `ClientDataSource.whereEquals`. Counted like [newestBy].
  Future<List<RemoteDoc>> whereEquals(
    String uid,
    String collection,
    String field,
    Object value, {
    required int limit,
  }) async =>
      _billed(collection, _query(uid, collection, (d) => d.data[field] == value).take(limit).toList());

  /// As `ClientDataSource.whereEqualsNewest`: [field] equals [value], the
  /// largest integer [orderBy] first (then by id, largest first). A document
  /// without [orderBy] never comes back; with [atLeast], only those whose
  /// [orderBy] is at least it. Counted like [newestBy].
  Future<List<RemoteDoc>> whereEqualsNewest(
    String uid,
    String collection,
    String field,
    Object value, {
    required String orderBy,
    int? atLeast,
    required int limit,
  }) async {
    final all = _query(uid, collection, (d) {
      final v = d.data[orderBy];
      return d.data[field] == value && v is int && (atLeast == null || v >= atLeast);
    })
      ..sort((a, b) {
        final byField = (b.$2.data[orderBy] as int).compareTo(a.$2.data[orderBy] as int);
        return byField != 0 ? byField : b.$1.compareTo(a.$1);
      });
    return _billed(collection, all.take(limit).toList());
  }

  List<(String, _Doc)> _query(String uid, String collection, bool Function(_Doc d) where) {
    _gate(uid);
    if (!syncedCollections.contains(collection)) throw _refused();
    queries++;
    queriesBy.update(collection, (n) => n + 1, ifAbsent: () => 1);
    return [
      for (final MapEntry(key: id, value: d) in (_users[uid]?.cols[collection] ?? const <String, _Doc>{}).entries)
        if (where(d)) (id, d),
    ];
  }

  List<RemoteDoc> _billed(String collection, List<(String, _Doc)> page) {
    reads += page.isEmpty ? 1 : page.length;
    return [for (final (id, d) in page) _toRemote(collection, id, d)];
  }

  @override
  Future<RemoteDoc?> fetch(String uid, String collection, String id) async {
    _gate(uid);
    if (!syncedCollections.contains(collection)) throw _refused();
    reads++;
    final d = _users[uid]?.cols[collection]?[id];
    return d == null ? null : _toRemote(collection, id, d);
  }

  @override
  Future<void> commit(String uid, List<RemoteWrite> writes, HeadUpdate head) async {
    await beforeCommit?.call(writes);
    _gate(uid);
    if (writes.length + 1 > maxBatchWrites) {
      throw SyncRemoteException(SyncErrorKind.invalid, 'batch of ${writes.length + 1} writes');
    }
    final failure = _failures.isEmpty ? null : _failures.removeAt(0);
    if (failure != null && !failure.$2) throw SyncRemoteException(failure.$1, 'injected');

    final now = _serverMicros();
    final nowMs = now ~/ 1000;
    final user = _user(uid);
    final next = <(String, String), Map<String, Object?>>{};
    for (final w in writes) {
      final existing = user.cols[w.collection]?[w.id]?.data;
      final data = w.isTombstone
          ? {'updatedAt': w.updatedAt, 'deviceId': w.deviceId, 'deleted': true}
          : {...?existing, ...w.fields!, 'updatedAt': w.updatedAt, 'deviceId': w.deviceId, 'deleted': false};
      final why = _refusal(w, existing, data, nowMs);
      if (why != null) throw SyncRemoteException(SyncErrorKind.permissionDenied, why);
      next[(w.collection, w.id)] = data;
    }
    // mergeFields: each of the three replaced whole, the rest kept.
    final newHead = {
      ...?user.head,
      'lastWriteAt': now,
      'lastWriteDevice': head.deviceId,
      'consent': head.consent,
      ...?head.backup?.toHead(),
    };
    final headWhy = _headRefusal(user.head, newHead);
    if (headWhy != null) throw SyncRemoteException(SyncErrorKind.permissionDenied, headWhy);

    for (final MapEntry(key: (collection, id), value: data) in next.entries) {
      user.docs(collection)[id] = _Doc(data, now);
    }
    user.head = newHead;
    commits++;
    this.writes += writes.length + 1;
    for (final collection in {for (final (c, _) in next.keys) c}) {
      _collectionChanged(uid, collection);
    }
    if (failure != null) throw SyncRemoteException(failure.$1, 'injected after applying');
  }

  /// Consent-only writes ([setConsent]), for assertions.
  int consentWrites = 0;

  @override
  Future<void> setConsent(String uid, Map<String, Object?> consent) async {
    _gate(uid);
    final failure = _failures.isEmpty ? null : _failures.removeAt(0);
    if (failure != null && !failure.$2) throw SyncRemoteException(failure.$1, 'injected');
    final user = _user(uid);
    final newHead = {...?user.head, 'consent': consent};
    final why = _headRefusal(user.head, newHead);
    if (why != null) throw SyncRemoteException(SyncErrorKind.permissionDenied, why);
    user.head = newHead;
    writes++;
    consentWrites++;
    if (failure != null) throw SyncRemoteException(failure.$1, 'injected after applying');
  }

  /// Head-only writes of the backed-up phone ([setBackupPhone]), and
  /// registry writes ([putDevice]), for assertions.
  int backupWrites = 0;
  int deviceWrites = 0;

  @override
  Future<void> setBackupPhone(String uid, BackupPhone phone) async {
    _gate(uid);
    final failure = _failures.isEmpty ? null : _failures.removeAt(0);
    if (failure != null && !failure.$2) throw SyncRemoteException(failure.$1, 'injected');
    final user = _user(uid);
    final newHead = {...?user.head, ...phone.toHead()};
    final why = _headRefusal(user.head, newHead);
    if (why != null) throw SyncRemoteException(SyncErrorKind.permissionDenied, why);
    user.head = newHead;
    writes++;
    backupWrites++;
    if (failure != null) throw SyncRemoteException(failure.$1, 'injected after applying');
  }

  @override
  Future<void> putDevice(String uid, String deviceId, SyncDevice device, {String? appVersion}) async {
    _gate(uid);
    // The registry's match in firestore.rules.
    if (deviceId.isEmpty || deviceId.length > 64) throw _refused();
    if (device.name.length > SyncDevice.maxName || !SyncDevice.platforms.contains(device.platform)) {
      throw const SyncRemoteException(SyncErrorKind.permissionDenied, 'device: name or platform');
    }
    if (appVersion != null && appVersion.length > 32) {
      throw const SyncRemoteException(SyncErrorKind.permissionDenied, 'device: appVersion');
    }
    final now = _serverMicros();
    _user(uid).docs(devicesCollection)[deviceId] = _Doc({
      'name': device.name,
      'platform': device.platform,
      'appVersion': ?appVersion,
      'lastSeenAt': now,
    }, now);
    writes++;
    deviceWrites++;
  }

  @override
  Future<List<AccountPhone>> devices(String uid) async {
    _gate(uid);
    final all = _users[uid]?.cols[devicesCollection] ?? const <String, _Doc>{};
    reads += all.isEmpty ? 1 : all.length;
    return [
      for (final MapEntry(key: id, value: d) in all.entries)
        AccountPhone(
          deviceId: id,
          name: d.data['name'] as String,
          platform: d.data['platform'] as String,
          lastSeen: DateTime.fromMicrosecondsSinceEpoch(d.data['lastSeenAt'] as int),
        ),
    ];
  }

  /// The registry's collection (`FirestoreSyncFormat.devicesCollection`).
  static const devicesCollection = 'devices';

  @override
  Future<void> hardDelete(String uid, List<(String, String)> docs) async {
    _gate(uid);
    for (final (collection, id) in docs) {
      if (_users[uid]?.cols[collection]?.remove(id) != null) writes++;
    }
    for (final collection in {for (final (c, _) in docs) c}) {
      _collectionChanged(uid, collection);
    }
  }

  // ---- newest change (the coach's live view, ClientDataSource) ------------------------

  final _newestWatchers = <(String, String), Set<StreamController<int?>>>{};

  /// How many [newestChange] listeners [uid]'s [collection] has now.
  int newestListeners(String uid, String collection) => _newestWatchers[(uid, collection)]?.length ?? 0;

  /// The newest `serverUpdatedAt` in [uid]'s [collection] (null when it is
  /// empty), now and after every [commit], [seed] and [hardDelete] there,
  /// as `orderBy('serverUpdatedAt', descending: true).limit(1).snapshots()`
  /// would see it. One read each. Fails with [SyncRemoteException] and ends.
  Stream<int?> newestChange(String uid, String collection) {
    late final StreamController<int?> c;
    c = StreamController<int?>(
      onListen: () {
        try {
          _gate(uid);
          if (!syncedCollections.contains(collection)) throw _refused();
        } on SyncRemoteException catch (e) {
          c.addError(e);
          c.close();
          return;
        }
        _newestWatchers.putIfAbsent((uid, collection), () => {}).add(c);
        reads++;
        c.add(_newest(uid, collection));
      },
      onCancel: () => _newestWatchers[(uid, collection)]?.remove(c),
    );
    return c.stream;
  }

  int? _newest(String uid, String collection) {
    int? newest;
    for (final d in _users[uid]?.cols[collection]?.values ?? const <_Doc>[]) {
      if (newest == null || d.serverMicros > newest) newest = d.serverMicros;
    }
    return newest;
  }

  void _collectionChanged(String uid, String collection) {
    final watchers = _newestWatchers[(uid, collection)];
    if (watchers == null || watchers.isEmpty) return;
    final newest = _newest(uid, collection);
    for (final c in [...watchers]) {
      reads++;
      c.add(newest);
    }
  }

  // ---- AccountDocuments (the account eraser) -------------------------------------------

  /// Runs before each eraser call (to interleave a sync with an erase).
  Future<void> Function(String call)? beforeErase;

  @override
  Future<List<String>> pageOfIds(String uid, String collection, int limit) async {
    await _eraseGate('pageOfIds', uid);
    final ids = (_users[uid]?.cols[collection]?.keys.toList() ?? <String>[])..sort();
    reads += ids.isEmpty ? 1 : ids.length.clamp(1, limit);
    return ids.take(limit).toList();
  }

  @override
  Future<void> deleteAll(String uid, String collection, List<String> ids) async {
    await _eraseGate('deleteAll', uid);
    for (final id in ids) {
      if (_users[uid]?.cols[collection]?.remove(id) != null) writes++;
    }
  }

  @override
  Future<void> deleteHead(String uid) async {
    await _eraseGate('deleteHead', uid);
    final user = _users[uid];
    if (user?.head != null) writes++;
    user?.head = null;
  }

  @override
  Future<void> setHeadConsent(String uid, Map<String, Object?> consent) async {
    await _eraseGate('setHeadConsent', uid);
    final user = _user(uid);
    final newHead = {...?user.head, 'consent': consent};
    final why = _headRefusal(user.head, newHead);
    if (why != null) throw FirebaseException(plugin: 'cloud_firestore', code: 'permission-denied', message: why);
    user.head = newHead;
    writes++;
  }

  Future<void> _eraseGate(String call, String uid) async {
    await beforeErase?.call(call);
    if (offline) throw FirebaseException(plugin: 'cloud_firestore', code: 'unavailable');
    if (_denied.contains(uid)) throw FirebaseException(plugin: 'cloud_firestore', code: 'permission-denied');
  }

  // ---- the rules ----------------------------------------------------------------------

  /// Why firestore.rules would refuse [w], or null.
  String? _refusal(RemoteWrite w, Map<String, Object?>? existing, Map<String, Object?> data, int nowMs) {
    if (!syncedCollections.contains(w.collection)) return 'collection ${w.collection} is not synced';
    if (w.id.length > 128) return 'id too long';
    // serverUpdatedAt is part of the stored document too.
    if (data.length + 1 > 64) return 'too many fields';
    if (w.updatedAt < 0 || w.updatedAt > nowMs + _dayMs) return 'updatedAt ${w.updatedAt} is from the future';
    if (w.deviceId.isEmpty || w.deviceId.length > 64) return 'bad deviceId';
    if (w.isTombstone && !data.keys.every(_bookkeeping.contains)) return 'tombstone with data';
    final badValue = _unsupported(data);
    if (badValue != null) return badValue;
    if (jsonEncode(data).length > 1000000) return 'document too large';
    if (existing != null) {
      if (w.updatedAt < ((existing['updatedAt'] as int?) ?? 0)) return 'stale: ${w.updatedAt} < ${existing['updatedAt']}';
      if (existing['deleted'] == true && !w.isTombstone) return 'tombstone is final';
    }
    return null;
  }

  static String? _headRefusal(Map<String, Object?>? before, Map<String, Object?> after) {
    if (after.length > 32) return 'head: too many fields';
    final name = after['displayName'];
    if (name != null && (name is! String || name.length > 100)) return 'head: displayName';
    if (after.containsKey('createdAt') && after['createdAt'] is! int) return 'head: createdAt';
    final device = after['lastWriteDevice'];
    if (device != null && (device is! String || device.length > 64)) return 'head: lastWriteDevice';
    final consent = after['consent'];
    if (consent != null) {
      if (consent is! Map) return 'head: consent';
      if (!consent.keys.every(_consentKeys.contains)) return 'head: consent keys';
      for (final key in const ['cloudAt', 'version', 'changedAt', 'withdrawnAt']) {
        if (consent.containsKey(key) && consent[key] is! int) return 'head: consent.$key';
      }
      if (consent['bodyDataAt'] != null && consent['bodyDataAt'] is! int) return 'head: consent.bodyDataAt';
      if (consent['photosAt'] != null && consent['photosAt'] is! int) return 'head: consent.photosAt';
    }
    if (after.containsKey('proPreviewStartedAt') && after['proPreviewStartedAt'] is! int) return 'head: preview';
    for (final key in const ['backupDevice', 'backupDeviceName']) {
      final v = after[key];
      if (after.containsKey(key) && (v is! String || v.length > 64)) return 'head: $key';
    }
    if (after.containsKey('backupMovedAt') && after['backupMovedAt'] is! int) return 'head: backupMovedAt';
    if (before != null &&
        before.containsKey('proPreviewStartedAt') &&
        after['proPreviewStartedAt'] != before['proPreviewStartedAt']) {
      return 'head: preview is set once';
    }
    return null;
  }

  /// Values Firestore stores natively and the sync contract allows.
  static String? _unsupported(Object? v) {
    if (v == null || v is bool || v is int || v is String) return null;
    if (v is double) return v.isFinite ? null : 'non-finite number';
    if (v is List) {
      for (final e in v) {
        if (e is List) return 'nested array';
        final why = _unsupported(e);
        if (why != null) return why;
      }
      return null;
    }
    if (v is Map) {
      for (final MapEntry(key: k, value: e) in v.entries) {
        if (k is! String) return 'non-string key';
        final why = _unsupported(e);
        if (why != null) return why;
      }
      return null;
    }
    return 'unsupported value ${v.runtimeType}';
  }

  // ---- plumbing -------------------------------------------------------------------------

  void _gate(String uid) {
    if (offline) throw const SyncRemoteException(SyncErrorKind.network, 'offline');
    if (_denied.contains(uid)) throw _refused();
  }

  static SyncRemoteException _refused() => const SyncRemoteException(SyncErrorKind.permissionDenied, 'denied');

  _User _user(String uid) => _users.putIfAbsent(uid, () => _User(() => _headChanged(uid)));

  static RemoteDoc _toRemote(String collection, String id, _Doc d) => RemoteDoc(
    collection: collection,
    id: id,
    data: {
      for (final e in d.data.entries)
        if (!_bookkeeping.contains(e.key)) e.key: e.value,
    },
    updatedAt: d.data['updatedAt'] as int,
    deviceId: d.data['deviceId'] as String,
    deleted: d.data['deleted'] == true,
    serverMicros: d.serverMicros,
  );
}

class _User {
  _User(this._onHead);

  final void Function() _onHead;
  Map<String, Object?>? _head;

  Map<String, Object?>? get head => _head;
  set head(Map<String, Object?>? value) {
    _head = value;
    _onHead();
  }
  final cols = <String, Map<String, _Doc>>{};

  Map<String, _Doc> docs(String collection) => cols.putIfAbsent(collection, () => {});
}

class _Doc {
  _Doc(this.data, this.serverMicros);
  final Map<String, Object?> data;
  final int serverMicros;
}
