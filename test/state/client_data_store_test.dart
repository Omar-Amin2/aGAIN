// The coach's live, in-memory view of one client (coach-2 T6): what a feed
// reads, when it reads again, and what it says when the link, body sharing
// or the network goes.
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/models/coach_link.dart';
import 'package:workout_tracker/models/routine.dart';
import 'package:workout_tracker/services/cloud/client_data.dart';
import 'package:workout_tracker/services/cloud/coach_access.dart';
import 'package:workout_tracker/services/cloud/coach_links.dart';
import 'package:workout_tracker/services/cloud/fake_sync_remote.dart';
import 'package:workout_tracker/services/cloud/sync_models.dart';
import 'package:workout_tracker/services/cloud/sync_remote.dart';
import 'package:workout_tracker/services/cloud/sync_schema.dart';
import 'package:workout_tracker/state/backoff.dart';
import 'package:workout_tracker/state/client_data_store.dart';
import 'package:workout_tracker/state/coach_gate.dart';

import '../cloud/client_data_test.dart' show pushed, sessionDoc, setDoc;
import '../support/harness.dart';
import '../support/sync_phone.dart' show drive;

const client = 'client-1';

class _Rig {
  _Rig(this.app, this.source, this.gate, this.links, this.remote, this.store);
  final AppHarness app;
  final FakeCoachAccessSource source;
  final CoachGate gate;
  final FakeCoachLinks links;
  final FakeSyncRemote remote;
  final ClientDataStore store;
  String get me => app.account.user!.uid;

  CoachLink link({bool active = true, bool body = false, DateTime? at}) => CoachLink(
    id: '${me}_$client',
    coachUid: me,
    clientUid: client,
    active: active,
    shareBody: body,
    createdAt: at ?? DateTime(2026, 11, 1),
  );
}

Future<_Rig> _rig(WidgetTester tester, {bool body = false}) async {
  final app = await pumpApp(tester);
  final source = FakeCoachAccessSource();
  final gate = CoachGate(account: app.account, source: source);
  addTearDown(gate.dispose);
  app.auth.addAccount(email: 'karim@example.com', password: 'secret123');
  app.auth.signInAs('karim@example.com');
  await tester.pumpAndSettle();
  final me = app.account.user!.uid;
  source
    ..fleet = true
    ..allowed.add(me);
  await gate.refresh();
  await tester.pumpAndSettle();
  final links = FakeCoachLinks();
  final remote = FakeSyncRemote();
  final store = ClientDataStore(
    source: FakeClientData(remote, links: links, coachUid: () => app.account.user?.uid),
    account: app.account,
    gate: gate,
    links: links,
  );
  addTearDown(store.dispose);
  final rig = _Rig(app, source, gate, links, remote, store);
  links.put(rig.link(body: body));
  remote.seed(client, 'sessions', 's1', sessionDoc('s1'));
  remote.seed(client, 'sets', 'a', setDoc('a', 's1', 1, 80));
  remote.seed(client, 'measurements', 'm1', {
    'measuredAt': DateTime(2026, 11, 2).millisecondsSinceEpoch,
    'kind': 'weight',
    'value': 81.5,
    'updatedAt': 1,
    'deviceId': 'phone-1',
    'deleted': false,
  });
  return rig;
}

/// [inner] with a `sessions` listener the test drives: [fail] emits a
/// network error and leaves it open, as a stream may.
class _FlakySessions implements ClientDataSource {
  _FlakySessions(this.inner);
  final ClientDataSource inner;
  final _controllers = <StreamController<int?>>[];
  int listens = 0;
  int get open => _controllers.length;

  void fail() {
    for (final c in [..._controllers]) {
      c.addError(const SyncRemoteException(SyncErrorKind.network, 'flaky'));
    }
  }

  /// The newest change, as a listener would hear of it.
  void changed() {
    for (final c in [..._controllers]) {
      c.add(DateTime.now().microsecondsSinceEpoch * 2);
    }
  }

  @override
  Future<RemotePage> changedSince(String clientUid, String collection,
          {required int sinceMicros, PageToken? after, required int limit}) =>
      inner.changedSince(clientUid, collection, sinceMicros: sinceMicros, after: after, limit: limit);

  @override
  Future<List<RemoteDoc>> newestBy(String clientUid, String collection, String field,
          {int? atLeast, RemoteDoc? after, required int limit}) =>
      inner.newestBy(clientUid, collection, field, atLeast: atLeast, after: after, limit: limit);

  @override
  Future<List<RemoteDoc>> whereEquals(String clientUid, String collection, String field, Object value,
          {required int limit}) =>
      inner.whereEquals(clientUid, collection, field, value, limit: limit);

  @override
  Future<List<RemoteDoc>> whereEqualsNewest(String clientUid, String collection, String field, Object value,
          {required String orderBy, int? atLeast, required int limit}) =>
      inner.whereEqualsNewest(clientUid, collection, field, value, orderBy: orderBy, atLeast: atLeast, limit: limit);

  @override
  Stream<int?> newestChange(String clientUid, String collection) {
    if (collection != 'sessions') return inner.newestChange(clientUid, collection);
    late final StreamController<int?> c;
    c = StreamController<int?>(
      onListen: () {
        listens++;
        _controllers.add(c);
        c.add(null);
      },
      onCancel: () => _controllers.remove(c),
    );
    return c.stream;
  }
}

const _workouts = {ClientCollection.sessions, ClientCollection.sets};

void main() {
  testWidgets('watch loads only what it needs', (tester) async {
    final r = await _rig(tester);
    final feed = r.store.watch(client, _workouts);
    addTearDown(feed.release);
    expect(feed.state, ClientFeedState.loading);
    await tester.pumpAndSettle();
    expect(feed.state, ClientFeedState.ready);
    expect(feed.data.sessions, hasLength(1));
    expect(feed.data.setsBySession['s1'], hasLength(1));
    expect(r.remote.queriesBy, {'sessions': 1, 'sets': 1});
  });

  testWidgets('a new finished session shows without a refresh', (tester) async {
    final r = await _rig(tester);
    final feed = r.store.watch(client, _workouts);
    addTearDown(feed.release);
    await tester.pumpAndSettle();
    expect(feed.data.sessions, hasLength(1));
    var notified = 0;
    feed.addListener(() => notified++);
    r.remote.seed(client, 'sets', 'b', setDoc('b', 's2', 1, 90));
    r.remote.seed(client, 'sessions', 's2', sessionDoc('s2'));
    await tester.pumpAndSettle();
    expect(feed.data.sessions, hasLength(2));
    expect(feed.data.setsBySession['s2']!.single.actualWeight, 90);
    expect(notified, greaterThan(0));
  });

  testWidgets('a routine edit shows without a refresh (Ruling P13)', (tester) async {
    final r = await _rig(tester);
    final feed = r.store.watch(client, {ClientCollection.routines});
    addTearDown(feed.release);
    await tester.pumpAndSettle();
    expect(feed.data.routines, isEmpty);
    r.remote.seed(
      client,
      'routines',
      'r1',
      pushed(SyncEntity.routine, Routine(id: 'r1', name: 'Push', createdAt: DateTime(2026, 11, 3)).toMap(), items: const []),
    );
    await tester.pumpAndSettle();
    expect(feed.data.routines.single.name, 'Push');
  });

  testWidgets('two watches share one feed and one listener', (tester) async {
    final r = await _rig(tester);
    final a = r.store.watch(client, _workouts);
    final b = r.store.watch(client, _workouts);
    await tester.pumpAndSettle();
    expect(identical(a, b), isTrue);
    expect(r.remote.newestListeners(client, 'sessions'), 1);
    expect(r.remote.newestListeners(client, 'programs'), 1);
    expect(r.remote.newestListeners(client, 'routines'), 1);
    expect(r.remote.queriesBy['sessions'], 1);
    a.release();
    await tester.pumpAndSettle();
    expect(r.remote.newestListeners(client, 'sessions'), 1, reason: 'b still holds it');
    b.release();
    await tester.pumpAndSettle();
    expect(r.remote.newestListeners(client, 'sessions'), 0);
    expect(r.links.listeners, 0);
    final c = r.store.watch(client, _workouts);
    addTearDown(c.release);
    expect(identical(c, a), isFalse);
  });

  testWidgets('body on → measurements load and stay live', (tester) async {
    final r = await _rig(tester, body: true);
    final feed = r.store.watch(client, {ClientCollection.measurements});
    addTearDown(feed.release);
    await tester.pumpAndSettle();
    expect(feed.data.measurements.single.value, 81.5);
    expect(feed.data.bodyHidden, isFalse);
    expect(r.remote.newestListeners(client, 'measurements'), 1);
    r.remote.seed(client, 'measurements', 'm2', {
      'measuredAt': DateTime(2026, 11, 3).millisecondsSinceEpoch,
      'kind': 'weight',
      'value': 81.0,
      'updatedAt': 1,
      'deviceId': 'phone-1',
      'deleted': false,
    });
    await tester.pumpAndSettle();
    expect(feed.data.measurements, hasLength(2));
  });

  testWidgets("the Body tab's release stops the measurements listener; the page's feed stays", (tester) async {
    final r = await _rig(tester, body: true);
    final page = r.store.watch(client, _workouts);
    addTearDown(page.release);
    const body = {ClientCollection.measurements};
    final tab = r.store.watch(client, body);
    await tester.pumpAndSettle();
    expect(r.remote.newestListeners(client, 'measurements'), 1);
    tab.release(needs: body);
    await tester.pumpAndSettle();
    expect(r.remote.newestListeners(client, 'measurements'), 0);
    expect(page.state, ClientFeedState.ready);
    expect(r.remote.newestListeners(client, 'sessions'), 1);
    // Opened again: reads only what changed, and listens again.
    final reads = r.remote.queriesBy['measurements'];
    final again = r.store.watch(client, body);
    addTearDown(() => again.release(needs: body));
    await tester.pumpAndSettle();
    expect(r.remote.newestListeners(client, 'measurements'), 1);
    expect(r.remote.queriesBy['measurements'], reads! + 1);
    expect(again.data.measurements, hasLength(1));
  });

  testWidgets('body off → bodyHidden, sessions still load', (tester) async {
    final r = await _rig(tester);
    final feed = r.store.watch(client, {..._workouts, ClientCollection.measurements});
    addTearDown(feed.release);
    await tester.pumpAndSettle();
    expect(feed.state, ClientFeedState.ready);
    expect(feed.data.bodyHidden, isTrue);
    expect(feed.data.measurements, isEmpty);
    expect(feed.data.sessions, hasLength(1));
    expect(r.remote.queriesBy['measurements'], isNull);
    expect(r.remote.newestListeners(client, 'measurements'), 0);
  });

  testWidgets('body sharing turning off while open hides body data, no error', (tester) async {
    final r = await _rig(tester, body: true);
    final feed = r.store.watch(client, {..._workouts, ClientCollection.measurements});
    addTearDown(feed.release);
    await tester.pumpAndSettle();
    expect(feed.data.measurements, hasLength(1));
    r.links.put(r.link());
    await tester.pumpAndSettle();
    expect(feed.data.bodyHidden, isTrue);
    expect(feed.data.measurements, isEmpty);
    expect(feed.state, ClientFeedState.ready);
    expect(feed.data.sessions, hasLength(1));
  });

  testWidgets('the link ends → ended', (tester) async {
    final r = await _rig(tester);
    final feed = r.store.watch(client, _workouts);
    addTearDown(feed.release);
    await tester.pumpAndSettle();
    expect(feed.state, ClientFeedState.ready);
    r.links.put(r.link(active: false));
    await tester.pumpAndSettle();
    expect(feed.state, ClientFeedState.ended);
    expect(feed.data.sessions, isEmpty, reason: 'nothing kept once they are no longer a client');
    expect(r.remote.newestListeners(client, 'sessions'), 0);
  });

  testWidgets('the link ends, seen only as a refused listener → ended', (tester) async {
    final r = await _rig(tester);
    // Its own links never change: the rules refusing the live listener is
    // all it sees.
    final store = ClientDataStore(
      source: FakeClientData(r.remote, links: r.links, coachUid: () => r.app.account.user?.uid),
      account: r.app.account,
      gate: r.gate,
      links: FakeCoachLinks(),
    );
    addTearDown(store.dispose);
    final feed = store.watch(client, _workouts);
    addTearDown(feed.release);
    await tester.pumpAndSettle();
    expect(feed.state, ClientFeedState.ready);
    r.links.put(r.link(active: false));
    await tester.pumpAndSettle();
    expect(feed.state, ClientFeedState.ended);
    expect(r.remote.newestListeners(client, 'sessions'), 0);
  });

  testWidgets('a listener that errors without closing is replaced after the backoff', (tester) async {
    final r = await _rig(tester);
    final source = _FlakySessions(FakeClientData(r.remote, links: r.links, coachUid: () => r.app.account.user?.uid));
    final store = ClientDataStore(source: source, account: r.app.account, gate: r.gate, links: r.links);
    addTearDown(store.dispose);
    final feed = store.watch(client, _workouts);
    addTearDown(feed.release);
    await tester.pumpAndSettle();
    expect(source.listens, 1);
    source.fail();
    await tester.pump();
    expect(feed.state, ClientFeedState.offline);
    expect(feed.data.sessions, hasLength(1));
    expect(source.open, 0, reason: 'the failed listener is cancelled');
    await tester.pump(Backoff.first);
    expect(source.listens, 2);
    expect(source.open, 1);
    r.remote.seed(client, 'sessions', 's2', sessionDoc('s2'));
    source.changed();
    await tester.pumpAndSettle();
    expect(feed.state, ClientFeedState.ready);
    expect(feed.data.sessions, hasLength(2));
  });

  testWidgets('no link at open → ended', (tester) async {
    final r = await _rig(tester);
    final feed = r.store.watch('someone-else', _workouts);
    addTearDown(feed.release);
    await tester.pumpAndSettle();
    expect(feed.state, ClientFeedState.ended);
  });

  testWidgets('offline → offline with the last data kept, ready again after', (tester) async {
    final r = await _rig(tester);
    final feed = r.store.watch(client, _workouts);
    addTearDown(feed.release);
    await tester.pumpAndSettle();
    r.remote.offline = true;
    await drive(tester, feed.refresh());
    expect(feed.state, ClientFeedState.offline);
    expect(feed.data.sessions, hasLength(1));
    r.remote.offline = false;
    r.remote.seed(client, 'sessions', 's2', sessionDoc('s2'));
    await tester.pumpAndSettle();
    expect(feed.state, ClientFeedState.ready);
    expect(feed.data.sessions, hasLength(2));
  });

  testWidgets('offline at open → offline, then ready on refresh', (tester) async {
    final r = await _rig(tester);
    r.remote.offline = true;
    final feed = r.store.watch(client, _workouts);
    addTearDown(feed.release);
    await tester.pumpAndSettle();
    expect(feed.state, ClientFeedState.offline);
    r.remote.offline = false;
    await drive(tester, feed.refresh());
    expect(feed.state, ClientFeedState.ready);
    expect(feed.data.sessions, hasLength(1));
  });

  testWidgets('offline at open → ready once a listener gets through, with no write and no refresh', (tester) async {
    final r = await _rig(tester);
    r.remote.offline = true;
    final feed = r.store.watch(client, _workouts);
    addTearDown(feed.release);
    await tester.pumpAndSettle();
    expect(feed.state, ClientFeedState.offline);
    r.remote.offline = false;
    // The listeners' backoff, then their first value.
    await tester.pump(Backoff.first);
    await tester.pumpAndSettle();
    expect(feed.state, ClientFeedState.ready);
    expect(feed.data.sessions, hasLength(1));
  });

  testWidgets('a listener whose first value comes while offline reads again', (tester) async {
    final r = await _rig(tester);
    final flaky = _FlakySessions(FakeClientData(r.remote, links: r.links, coachUid: () => r.me));
    final store = ClientDataStore(source: flaky, account: r.app.account, gate: r.gate, links: r.links);
    addTearDown(store.dispose);
    final feed = store.watch(client, _workouts);
    addTearDown(feed.release);
    await tester.pumpAndSettle();
    expect(feed.state, ClientFeedState.ready);
    // Offline: a read fails, and the sessions listener fails and comes back
    // after its backoff (Firestore's cache answers it, unchanged).
    r.remote.offline = true;
    await drive(tester, feed.refresh());
    expect(feed.state, ClientFeedState.offline);
    r.remote.offline = false;
    flaky.fail();
    await tester.pump(Backoff.first);
    await tester.pumpAndSettle();
    expect(feed.state, ClientFeedState.ready);
  });

  testWidgets('a links watch that fails is watched again: the link ending still shows', (tester) async {
    final r = await _rig(tester);
    final feed = r.store.watch(client, _workouts);
    addTearDown(feed.release);
    await tester.pumpAndSettle();
    expect(feed.state, ClientFeedState.ready);
    r.links.failWatchers(const SyncRemoteException(SyncErrorKind.network, 'flaky'), terminal: true);
    await tester.pump(Backoff.first);
    await tester.pumpAndSettle();
    r.links.put(r.link(active: false));
    await tester.pumpAndSettle();
    expect(feed.state, ClientFeedState.ended);
  });

  testWidgets('sign-out drops every feed', (tester) async {
    final r = await _rig(tester);
    final feed = r.store.watch(client, _workouts);
    addTearDown(feed.release);
    await tester.pumpAndSettle();
    expect(feed.data.sessions, hasLength(1));
    await drive(tester, r.app.account.signOut());
    await tester.pumpAndSettle();
    expect(feed.state, ClientFeedState.ended);
    expect(feed.data.sessions, isEmpty);
    expect(r.remote.newestListeners(client, 'sessions'), 0);
    expect(r.links.listeners, 0);
    final again = r.store.watch(client, _workouts);
    addTearDown(again.release);
    expect(identical(again, feed), isFalse);
    expect(again.state, ClientFeedState.ended);
  });

  testWidgets('the gate going off drops every feed', (tester) async {
    final r = await _rig(tester);
    final feed = r.store.watch(client, _workouts);
    addTearDown(feed.release);
    await tester.pumpAndSettle();
    r.source.fleet = false;
    await r.gate.refresh();
    await tester.pumpAndSettle();
    expect(feed.state, ClientFeedState.ended);
    expect(feed.data.sessions, isEmpty);
    expect(r.remote.newestListeners(client, 'sessions'), 0);
  });
}
