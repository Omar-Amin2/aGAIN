import 'dart:async';
import 'dart:math' as math;

import 'package:clock/clock.dart';
import 'package:flutter/foundation.dart';

import '../models/coach_link.dart';
import '../services/cloud/client_data.dart';
import '../services/cloud/coach_links.dart';
import '../services/cloud/sync_models.dart';
import '../services/cloud/sync_remote.dart';
import 'account_controller.dart';
import 'backoff.dart';
import 'coach_gate.dart';
import 'coach_streams.dart';

enum ClientFeedState {
  /// The first read hasn't finished.
  loading,
  ready,

  /// The last read failed for the network: [ClientFeed.data] is what loaded
  /// before.
  offline,

  /// This coach no longer coaches the client (or signed out, or Coach went
  /// off). Nothing is kept.
  ended,
}

/// The coach's phone's live view of one client's synced data, in memory
/// only (spec §5, Ruling P12). Shared: get one with [ClientDataStore.watch]
/// and give it back with [release], once per watch.
///
/// Each collection it needs is read from its own cursor in pages of
/// [ClientDataStore.pageSize]. Listeners on the newest change of `sessions`,
/// `programs` and `routines` (and `measurements` while it is needed and
/// shared, Ruling P13) read every loaded collection again since its cursor.
class ClientFeed extends ChangeNotifier {
  ClientFeed._(this._store, this._coachUid, this.clientUid)
    : _records = ClientRecords(linkId: '${_coachUid}_$clientUid') {
    _followLinks();
  }

  /// A feed for no account: ended from the start.
  ClientFeed._ended(this._store, this.clientUid) : _coachUid = '', _records = ClientRecords(linkId: '') {
    _state = ClientFeedState.ended;
    _closed = true;
  }

  final ClientDataStore _store;
  final String _coachUid;
  final String clientUid;
  final ClientRecords _records;

  ClientFeedState _state = ClientFeedState.loading;
  ClientFeedState get state => _state;

  ClientSnapshot? _data;
  ClientSnapshot get data => _data ??= _records.snapshot(bodyHidden: _bodyHidden);

  bool _bodyHidden = false;
  bool _closed = false;
  int _refs = 0;

  final _needs = <ClientCollection>{};

  /// Each loaded collection's cursor (`serverUpdatedAt`, µs); a collection
  /// is loaded once it has one.
  final _cursors = <ClientCollection, int>{};

  final _subs = <ClientCollection, StreamSubscription<int?>>{};

  /// The last value each listener gave (absent until its first).
  final _seen = <ClientCollection, int?>{};
  final _retries = <ClientCollection, Timer>{};
  final _backoffs = <ClientCollection, Backoff>{};

  StreamSubscription<List<CoachLink>>? _linkSub;
  bool _linkSeen = false;
  Timer? _linkRetry;
  final _linkBackoff = Backoff();

  bool _busy = false;
  bool _again = false;
  Completer<void>? _idle;

  ClientDataSource get _source => _store.source;

  /// Reads every needed collection since its cursor. A call while a read is
  /// running reads once more after it.
  Future<void> refresh() async {
    if (_closed) return;
    if (_busy) {
      _again = true;
      return _idle!.future;
    }
    _busy = true;
    final idle = _idle = Completer<void>();
    try {
      do {
        _again = false;
        await _readAll();
      } while (_again && !_closed);
    } finally {
      _busy = false;
      idle.complete();
    }
  }

  /// Gives back one [ClientDataStore.watch], with the [needs] it asked for
  /// beyond the page's own: the last watch needing `measurements` gone (the
  /// Body tab closed), its listener stops (Ruling P13: while Body is loaded);
  /// what loaded stays, and the next watch reads only what changed since.
  /// The last release stops the feed.
  void release({Set<ClientCollection> needs = const {}}) {
    if (needs.contains(ClientCollection.measurements) && _bodyRefs > 0 && --_bodyRefs == 0 && !_closed) {
      _needs.remove(ClientCollection.measurements);
      _unlisten(ClientCollection.measurements);
    }
    if (_refs > 0) _refs--;
    if (_refs > 0 || _closed) return;
    _close();
    _records.clear();
    _data = null;
    _store._forget(this);
  }

  /// Watches that need `measurements`.
  int _bodyRefs = 0;

  void _need(Set<ClientCollection> needs) {
    if (needs.contains(ClientCollection.measurements)) _bodyRefs++;
    var more = !needs.every(_needs.contains) || _cursors.isEmpty && !_busy;
    // Asked for again (the Body tab reopened): try again. Watches come from
    // widgets being built, so the read's end tells the listeners, not this.
    if (needs.contains(ClientCollection.measurements) && _bodyHidden) {
      _bodyHidden = false;
      _data = null;
      more = true;
    }
    _needs.addAll(needs);
    if (more) unawaited(refresh());
  }

  Future<void> _readAll() async {
    var offline = false;
    for (final c in ClientCollection.values) {
      if (_closed) return;
      if (!_needs.contains(c) || (c == ClientCollection.measurements && _bodyHidden)) continue;
      try {
        await _read(c);
      } on SyncRemoteException catch (e) {
        if (_closed) return;
        if (!_refused(e)) {
          offline = true;
          break;
        }
        if (c != ClientCollection.measurements) return _end();
        _hideBody();
      }
    }
    if (_closed) return;
    _state = offline ? ClientFeedState.offline : ClientFeedState.ready;
    _changed();
    // A good read: listen again now rather than after a listener's backoff.
    if (!offline) {
      for (final t in _retries.values) {
        t.cancel();
      }
      _retries.clear();
    }
    _follow();
  }

  Future<void> _read(ClientCollection c) async {
    final since = _cursors[c] ?? 0;
    var cursor = since;
    PageToken? after;
    do {
      final page = await _source
          .changedSince(clientUid, c.collection, sinceMicros: since, after: after, limit: ClientDataStore.pageSize)
          .timeout(
            ClientDataStore.timeout,
            onTimeout: () => throw const SyncRemoteException(SyncErrorKind.network, 'timeout'),
          );
      if (_closed) return;
      _records.apply(c, page.docs);
      _data = null;
      for (final d in page.docs) {
        cursor = math.max(cursor, d.serverMicros);
      }
      after = page.next;
      if (after != null) cursor = math.max(cursor, after.serverMicros);
    } while (after != null);
    _cursors[c] = cursor;
  }

  static bool _refused(SyncRemoteException e) =>
      e.kind == SyncErrorKind.permissionDenied || e.kind == SyncErrorKind.unauthenticated;

  /// The listeners: always `sessions`, `programs` and `routines`;
  /// `measurements` while needed and shared.
  void _follow() {
    if (_closed) return;
    final want = {
      ClientCollection.sessions,
      ClientCollection.programs,
      ClientCollection.routines,
      if (_needs.contains(ClientCollection.measurements) && !_bodyHidden) ClientCollection.measurements,
    };
    for (final c in [..._subs.keys]) {
      if (!want.contains(c)) _unlisten(c);
    }
    for (final c in want) {
      if (!_subs.containsKey(c) && !_retries.containsKey(c)) _listen(c);
    }
  }

  void _listen(ClientCollection c) {
    final began = clock.now();
    _seen.remove(c);
    late final StreamSubscription<int?> sub;
    sub = _source
        .newestChange(clientUid, c.collection)
        .listen(
          (v) {
            final first = !_seen.containsKey(c);
            final before = _seen[c];
            _seen[c] = v;
            if (first) {
              // What changed between the read and this listener starting; or
              // a listener that got through after a failed read (Firestore
              // doesn't hear a reconnect when nothing changed): read again.
              final cursor = _cursors[c];
              final missed = cursor == null && _needs.contains(c);
              if (missed || _state == ClientFeedState.offline || (cursor != null && v != null && v > cursor)) {
                unawaited(refresh());
              }
            } else if (v != before) {
              unawaited(refresh());
            }
          },
          onError: (Object e) {
            if (_closed || !identical(_subs[c], sub)) return;
            if (e is SyncRemoteException && _refused(e)) {
              if (c == ClientCollection.measurements) return _hideBody();
              return _end();
            }
            _state = ClientFeedState.offline;
            _changed();
            // Firestore closes a failed listener, a stream need not: this one
            // is done either way, and another listens after the backoff.
            _relisten(c, began);
          },
          // A listener that ends without an error is listened to again too.
          onDone: () {
            if (_closed || !identical(_subs[c], sub)) return;
            _relisten(c, began);
          },
        );
    _subs[c] = sub;
  }

  void _relisten(ClientCollection c, DateTime began) {
    _unlisten(c);
    final wait = _backoffs.putIfAbsent(c, Backoff.new).next(began);
    _retries[c] = Timer(wait, () {
      _retries.remove(c);
      _follow();
    });
  }

  void _unlisten(ClientCollection c) {
    unawaited(_subs.remove(c)?.cancel());
    _seen.remove(c);
    _retries.remove(c)?.cancel();
  }

  /// The coach's active links. A failed or closed watch is watched again
  /// after a backoff, or the link ending and body sharing going off would
  /// go unseen (refused reads still end the feed meanwhile).
  void _followLinks() {
    if (_closed) return;
    final began = clock.now();
    late final StreamSubscription<List<CoachLink>> sub;
    void again() {
      if (_closed || !identical(_linkSub, sub)) return;
      unawaited(sub.cancel());
      _linkSub = null;
      _linkRetry = Timer(_linkBackoff.next(began), () {
        _linkRetry = null;
        _followLinks();
      });
    }

    sub = _store.links.clientsOf(_coachUid).listen(_onLinks, onError: (Object e) => again(), onDone: again);
    _linkSub = sub;
  }

  void _onLinks(List<CoachLink> links) {
    if (_closed) return;
    CoachLink? link;
    for (final l in links) {
      if (l.clientUid == clientUid) link = l;
    }
    if (link == null) {
      // Gone from the active links: no longer a client. (Missing from the
      // first list is left to the reads, which the rules refuse.)
      if (_linkSeen) _end();
      return;
    }
    _linkSeen = true;
    if (_records.linkSince != link.createdAt) {
      _records.linkSince = link.createdAt;
      _changed();
    }
    if (!_needs.contains(ClientCollection.measurements)) return;
    if (!link.shareBody && !_bodyHidden) {
      _hideBody();
    } else if (link.shareBody && _bodyHidden) {
      _bodyHidden = false;
      _changed();
      unawaited(refresh());
    }
  }

  void _hideBody() {
    if (_bodyHidden) return;
    _bodyHidden = true;
    _records.drop(ClientCollection.measurements);
    _cursors.remove(ClientCollection.measurements);
    _unlisten(ClientCollection.measurements);
    _changed();
  }

  void _end() {
    if (_closed) return;
    _close();
    _records.clear();
    _state = ClientFeedState.ended;
    _changed();
    _store._forget(this);
  }

  void _close() {
    _closed = true;
    for (final c in [..._subs.keys]) {
      _unlisten(c);
    }
    for (final t in _retries.values) {
      t.cancel();
    }
    _retries.clear();
    unawaited(_linkSub?.cancel());
    _linkSub = null;
    _linkRetry?.cancel();
    _linkRetry = null;
  }

  void _changed() {
    _data = null;
    notifyListeners();
  }
}

/// The coach's feeds, one per client, for the signed-in account while Coach
/// is on. Everything is dropped when the followed account changes or the
/// gate goes off.
///
/// A feed also follows the coach's active [links]: the link's
/// `createdAt` decides which programs count as [ClientSnapshot.fromCoach]
/// (Ruling P7), and the link ending or body sharing going off shows at once.
class ClientDataStore {
  ClientDataStore({
    required this.source,
    required AccountController account,
    required CoachGate gate,
    required this.links,
  }) {
    // The coach's view of their clients ([CoachGate.canCoach]), not a client's.
    _unfollow = followCoachAccount(account, gate, _onUid, asCoach: true);
  }

  static const pageSize = 500;

  /// A read that takes longer counts as offline (Global Constraints).
  static const timeout = Duration(seconds: 15);

  final ClientDataSource source;
  final CoachLinks links;

  late final VoidCallback _unfollow;
  String? _uid;
  final _feeds = <String, ClientFeed>{};

  /// [clientUid]'s feed, reading at least [needs]. Each call needs a
  /// [ClientFeed.release].
  ClientFeed watch(String clientUid, Set<ClientCollection> needs) {
    final uid = _uid;
    if (uid == null) return ClientFeed._ended(this, clientUid);
    final feed = _feeds.putIfAbsent(clientUid, () => ClientFeed._(this, uid, clientUid));
    feed._refs++;
    feed._need(needs);
    return feed;
  }

  void _forget(ClientFeed feed) {
    if (identical(_feeds[feed.clientUid], feed)) _feeds.remove(feed.clientUid);
  }

  void _onUid(String? uid) {
    _uid = uid;
    _dropAll();
  }

  void _dropAll() {
    for (final f in [..._feeds.values]) {
      f._end();
    }
    _feeds.clear();
  }

  void dispose() {
    _unfollow();
    _dropAll();
  }
}
