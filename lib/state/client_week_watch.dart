import 'dart:async';

import 'package:clock/clock.dart';
import 'package:flutter/foundation.dart';

import '../services/cloud/client_data.dart';
import '../services/cloud/sync_models.dart';
import '../services/cloud/sync_remote.dart';
import 'backoff.dart';
import 'client_data_store.dart';

/// What a Clients row needs of one client, and no more (Ruling P26): the
/// sessions of the last seven days (any week start's current week), the
/// single newest finished session for "Last workout", the newest running
/// program and, when its template doesn't say how many days a week, its
/// days. One listener, on the newest change to `sessions`, reads it again.
/// The whole history is the client page's [ClientFeed], not this.
///
/// In memory only (Ruling P12). [dispose] stops it.
class ClientWeekWatch extends ChangeNotifier {
  ClientWeekWatch(this._source, this.clientUid) {
    unawaited(_read());
    _listen();
  }

  final ClientDataSource _source;
  final String clientUid;

  /// [ClientFeedState.offline] keeps the last [data].
  ClientFeedState get state => _state;
  ClientFeedState _state = ClientFeedState.loading;

  /// Decoded as the client page's feed would, so [ClientStats.week] reads it
  /// the same way.
  ClientSnapshot get data => _data;
  ClientSnapshot _data = ClientSnapshot.empty;

  /// Pages while looking for the newest finished session or running program:
  /// the newest is almost always on the first.
  static const lookPage = 5;

  /// Pages of a week's sessions or a program's days.
  static const page = 50;

  bool _closed = false;
  bool _busy = false;
  bool _again = false;

  StreamSubscription<int?>? _sub;
  bool _heard = false;
  int? _newest;
  Timer? _retry;
  final _backoff = Backoff();

  Future<void> _read() async {
    if (_closed) return;
    if (_busy) {
      _again = true;
      return;
    }
    _busy = true;
    try {
      do {
        _again = false;
        await _readOnce();
      } while (_again && !_closed);
    } finally {
      _busy = false;
    }
  }

  Future<void> _readOnce() async {
    try {
      final records = ClientRecords(linkId: '');
      final now = clock.now();
      final since = DateTime(now.year, now.month, now.day - 6).millisecondsSinceEpoch;
      final recent = await _all(ClientCollection.sessions, 'date', atLeast: since);
      records.apply(ClientCollection.sessions, recent);
      // The newest finished one is this week's when there is one.
      if (!recent.any(_finished)) {
        final last = await _first(ClientCollection.sessions, 'date', _finished);
        if (last != null) records.apply(ClientCollection.sessions, [last]);
      }
      final running = await _first(ClientCollection.programs, 'startedAt', (d) => d.data['archivedAt'] == null);
      if (running != null) {
        records.apply(ClientCollection.programs, [running]);
        final program = records.snapshot().programs.firstOrNull;
        if (program != null && program.daysPerWeek == null) {
          final days = await _timed(
            _source.whereEquals(clientUid, ClientCollection.routines.collection, 'programId', program.id, limit: page),
          );
          records.apply(ClientCollection.routines, days.where((d) => !d.deleted));
        }
      }
      if (_closed) return;
      _data = records.snapshot();
      _state = ClientFeedState.ready;
      _backoff.reset();
    } on SyncRemoteException catch (e) {
      if (_closed) return;
      if (_refused(e)) return _end();
      _state = ClientFeedState.offline;
    }
    notifyListeners();
  }

  static bool _finished(RemoteDoc d) =>
      !d.deleted && d.data['finishedAt'] != null && d.data['deletedAt'] == null;

  static bool _refused(SyncRemoteException e) =>
      e.kind == SyncErrorKind.permissionDenied || e.kind == SyncErrorKind.unauthenticated;

  Future<T> _timed<T>(Future<T> call) => call.timeout(
    ClientDataStore.timeout,
    onTimeout: () => throw const SyncRemoteException(SyncErrorKind.network, 'timeout'),
  );

  /// Every document of [c] whose [field] is at least [atLeast].
  Future<List<RemoteDoc>> _all(ClientCollection c, String field, {required int atLeast}) async {
    final out = <RemoteDoc>[];
    RemoteDoc? after;
    while (!_closed) {
      final docs = await _timed(
        _source.newestBy(clientUid, c.collection, field, atLeast: atLeast, after: after, limit: page),
      );
      out.addAll(docs.where((d) => !d.deleted));
      if (docs.length < page) break;
      after = docs.last;
    }
    return out;
  }

  /// The document of [c] with the largest [field] that is [wanted], or null.
  Future<RemoteDoc?> _first(ClientCollection c, String field, bool Function(RemoteDoc d) wanted) async {
    RemoteDoc? after;
    while (!_closed) {
      final docs = await _timed(
        _source.newestBy(clientUid, c.collection, field, after: after, limit: lookPage),
      );
      for (final d in docs) {
        if (!d.deleted && wanted(d)) return d;
      }
      if (docs.length < lookPage) break;
      after = docs.last;
    }
    return null;
  }

  void _listen() {
    if (_closed) return;
    final began = clock.now();
    _heard = false;
    late final StreamSubscription<int?> sub;
    sub = _source
        .newestChange(clientUid, ClientCollection.sessions.collection)
        .listen(
          (v) {
            final first = !_heard;
            _heard = true;
            final before = _newest;
            _newest = v;
            // The first value is what the opening read saw, unless that read
            // failed: Firestore doesn't hear a reconnect when nothing
            // changed, so a listener that got through reads again.
            if (first ? _state == ClientFeedState.offline : v != before) unawaited(_read());
          },
          onError: (Object e) {
            if (_closed || !identical(_sub, sub)) return;
            if (e is SyncRemoteException && _refused(e)) return _end();
            if (_state != ClientFeedState.offline) {
              _state = ClientFeedState.offline;
              notifyListeners();
            }
            _relisten(began);
          },
          onDone: () {
            if (_closed || !identical(_sub, sub)) return;
            _relisten(began);
          },
        );
    _sub = sub;
  }

  void _relisten(DateTime began) {
    unawaited(_sub?.cancel());
    _sub = null;
    _retry?.cancel();
    _retry = Timer(_backoff.next(began), _listen);
  }

  void _end() {
    if (_closed) return;
    _stop();
    _data = ClientSnapshot.empty;
    _state = ClientFeedState.ended;
    notifyListeners();
  }

  void _stop() {
    _closed = true;
    unawaited(_sub?.cancel());
    _sub = null;
    _retry?.cancel();
    _retry = null;
  }

  @override
  void dispose() {
    _stop();
    super.dispose();
  }
}
