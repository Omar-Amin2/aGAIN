// The coach and client streams (coach-1 T10): they follow the signed-in uid
// while CoachGate is on, and say "nothing" before a listener loses its account.
import 'dart:async';

import 'package:clock/clock.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/models/checkin.dart';
import 'package:workout_tracker/models/coach_link.dart';
import 'package:workout_tracker/models/public_profile.dart';
import 'package:workout_tracker/services/cloud/checkin_requests.dart';
import 'package:workout_tracker/services/cloud/coach_access.dart';
import 'package:workout_tracker/services/cloud/coach_api.dart';
import 'package:workout_tracker/services/cloud/coach_links.dart';
import 'package:workout_tracker/services/cloud/public_profiles.dart';
import 'package:workout_tracker/state/coach_gate.dart';
import 'package:workout_tracker/state/coach_streams.dart';

import '../support/harness.dart';
import '../support/sync_phone.dart' show drive;

class _Rig {
  _Rig(this.app, this.source, this.gate, this.links, this.profiles);
  final AppHarness app;
  final FakeCoachAccessSource source;
  final CoachGate gate;
  final FakeCoachLinks links;
  final FakePublicProfiles profiles;
  String get me => app.account.user!.uid;
}

Future<_Rig> _rig(WidgetTester tester, {bool on = true}) async {
  final app = await pumpApp(tester);
  final source = FakeCoachAccessSource();
  final gate = CoachGate(account: app.account, source: source);
  addTearDown(gate.dispose);
  app.auth.addAccount(email: 'mona@example.com', password: 'secret123');
  app.auth.signInAs('mona@example.com');
  await tester.pumpAndSettle();
  final rig = _Rig(app, source, gate, FakeCoachLinks(), FakePublicProfiles());
  if (on) {
    source
      ..fleet = true
      ..allowed.add(rig.me);
    await gate.refresh();
    await tester.pumpAndSettle();
  }
  return rig;
}

CoachLink _link(String coach, String client, {DateTime? at, bool active = true}) => CoachLink(
  id: '${coach}_$client',
  coachUid: coach,
  clientUid: client,
  active: active,
  shareBody: false,
  createdAt: at ?? DateTime(2026, 11, 1),
);

String _name(MyCoach c) => switch (c) {
  MyCoachLoading() => 'loading',
  NoCoach() => 'none',
  HasCoach(:final coach) => 'has:${coach?.name}',
  MyCoachError() => 'error',
};

void main() {
  testWidgets('client sees HasCoach with the coach\'s profile', (tester) async {
    final r = await _rig(tester);
    await r.profiles.save(const PublicProfile(uid: 'coach-1', name: 'Karim'));
    r.links.put(_link('coach-1', r.me));
    final seen = <MyCoach>[];
    final sub = myCoachStream(account: r.app.account, gate: r.gate, links: r.links, profiles: r.profiles).listen(seen.add);
    addTearDown(sub.cancel);
    await tester.pumpAndSettle();
    expect(_name(seen.last), 'has:Karim');
    expect((seen.last as HasCoach).link.coachUid, 'coach-1');
  });

  testWidgets('profile change updates without a new link event', (tester) async {
    final r = await _rig(tester);
    await r.profiles.save(const PublicProfile(uid: 'coach-1', name: 'Karim'));
    r.links.put(_link('coach-1', r.me));
    final seen = <MyCoach>[];
    final sub = myCoachStream(account: r.app.account, gate: r.gate, links: r.links, profiles: r.profiles).listen(seen.add);
    addTearDown(sub.cancel);
    await tester.pumpAndSettle();
    await r.profiles.save(const PublicProfile(uid: 'coach-1', name: 'Coach Karim'));
    await tester.pumpAndSettle();
    expect(_name(seen.last), 'has:Coach Karim');
  });

  testWidgets('link ended -> NoCoach', (tester) async {
    final r = await _rig(tester);
    r.links.put(_link('coach-1', r.me));
    final seen = <MyCoach>[];
    final sub = myCoachStream(account: r.app.account, gate: r.gate, links: r.links, profiles: r.profiles).listen(seen.add);
    addTearDown(sub.cancel);
    await tester.pumpAndSettle();
    expect(seen.last, isA<HasCoach>());
    await r.links.endAsClient('coach-1_${r.me}');
    await tester.pumpAndSettle();
    expect(seen.last, isA<NoCoach>());
  });

  testWidgets('sign-out -> NoCoach before the fake listener is cancelled', (tester) async {
    final r = await _rig(tester);
    r.links.put(_link('coach-1', r.me));
    int? listenersAtNoCoach;
    final seen = <MyCoach>[];
    final sub = myCoachStream(account: r.app.account, gate: r.gate, links: r.links, profiles: r.profiles).listen((c) {
      seen.add(c);
      if (c is NoCoach) listenersAtNoCoach = r.links.listeners;
    });
    addTearDown(sub.cancel);
    await tester.pumpAndSettle();
    expect(seen.last, isA<HasCoach>());
    expect(r.links.listeners, 1);
    await drive(tester, r.app.account.signOut());
    expect(seen.last, isA<NoCoach>());
    expect(listenersAtNoCoach, 1, reason: 'the empty state came first');
    await tester.pumpAndSettle();
    expect(r.links.listeners, 0);
  });

  testWidgets('coach sees clients sorted by createdAt, newest first', (tester) async {
    final r = await _rig(tester);
    await r.profiles.save(const PublicProfile(uid: 'c-old', name: 'Old'));
    await r.profiles.save(const PublicProfile(uid: 'c-new', name: 'New'));
    r.links
      ..put(_link(r.me, 'c-old', at: DateTime(2026, 10, 1)))
      ..put(_link(r.me, 'c-new', at: DateTime(2026, 11, 1)))
      ..put(_link(r.me, 'c-gone', at: DateTime(2026, 11, 2), active: false));
    final seen = <List<ClientSummary>?>[];
    final sub = myClientsStream(account: r.app.account, gate: r.gate, links: r.links, profiles: r.profiles).listen(seen.add);
    addTearDown(sub.cancel);
    await tester.pumpAndSettle();
    expect(seen.last!.map((c) => c.link.clientUid), ['c-new', 'c-old']);
    expect(seen.last!.map((c) => c.profile?.name), ['New', 'Old']);
  });

  testWidgets('clients: null while the first snapshot is awaited, then the list', (tester) async {
    final r = await _rig(tester);
    final seen = <List<ClientSummary>?>[];
    final sub = myClientsStream(account: r.app.account, gate: r.gate, links: r.links, profiles: r.profiles).listen(seen.add);
    addTearDown(sub.cancel);
    await tester.pumpAndSettle();
    expect(seen.first, isNull);
    expect(seen.last, isEmpty);
  });

  testWidgets('gate off -> [] and NoCoach', (tester) async {
    final r = await _rig(tester);
    r.links
      ..put(_link('coach-1', r.me))
      ..put(_link(r.me, 'c-1'));
    final mine = <MyCoach>[];
    final clients = <List<ClientSummary>?>[];
    final a = myCoachStream(account: r.app.account, gate: r.gate, links: r.links, profiles: r.profiles).listen(mine.add);
    final b = myClientsStream(account: r.app.account, gate: r.gate, links: r.links, profiles: r.profiles).listen(clients.add);
    addTearDown(a.cancel);
    addTearDown(b.cancel);
    await tester.pumpAndSettle();
    expect(mine.last, isA<HasCoach>());
    expect(clients.last, hasLength(1));
    r.source.fleet = false;
    await r.gate.refresh();
    await tester.pumpAndSettle();
    expect(mine.last, isA<NoCoach>());
    expect(clients.last, isEmpty);
    expect(r.links.listeners, 0);
  });

  testWidgets('gate never on -> NoCoach and [] without listening', (tester) async {
    final r = await _rig(tester, on: false);
    r.links.put(_link('coach-1', r.me));
    final mine = <MyCoach>[];
    final clients = <List<ClientSummary>?>[];
    final a = myCoachStream(account: r.app.account, gate: r.gate, links: r.links, profiles: r.profiles).listen(mine.add);
    final b = myClientsStream(account: r.app.account, gate: r.gate, links: r.links, profiles: r.profiles).listen(clients.add);
    addTearDown(a.cancel);
    addTearDown(b.cancel);
    await tester.pumpAndSettle();
    expect(mine.last, isA<NoCoach>());
    expect(clients.last, isEmpty);
    expect(r.links.listeners, 0);
  });

  testWidgets('a stream error -> MyCoachError, then recovers on the next event', (tester) async {
    final r = await _rig(tester);
    r.links.put(_link('coach-1', r.me));
    final seen = <MyCoach>[];
    final sub = myCoachStream(account: r.app.account, gate: r.gate, links: r.links, profiles: r.profiles).listen(seen.add);
    addTearDown(sub.cancel);
    await tester.pumpAndSettle();
    r.links.failWatchers(StateError('permission-denied'));
    await tester.pumpAndSettle();
    expect(seen.last, isA<MyCoachError>());
    r.links.put(_link('coach-1', r.me).copyWith(shareBody: true));
    await tester.pumpAndSettle();
    expect(seen.last, isA<HasCoach>());
    expect((seen.last as HasCoach).link.shareBody, isTrue);
    // The retry timer the error started is still pending until the stream ends.
    unawaited(sub.cancel());
  });

  testWidgets('a terminal error -> MyCoachError, then a new subscription recovers after the backoff', (tester) async {
    final r = await _rig(tester);
    r.links.put(_link('coach-1', r.me));
    final seen = <MyCoach>[];
    final sub = myCoachStream(account: r.app.account, gate: r.gate, links: r.links, profiles: r.profiles).listen(seen.add);
    addTearDown(sub.cancel);
    await tester.pump(const Duration(milliseconds: 10));
    expect(seen.last, isA<HasCoach>());
    r.links.failWatchers(StateError('permission-denied'), terminal: true);
    await tester.pump(const Duration(seconds: 1));
    expect(seen.last, isA<MyCoachError>());
    expect(r.links.listeners, 0);
    await tester.pump(const Duration(seconds: 2));
    expect(r.links.listeners, 1);
    expect(seen.last, isA<HasCoach>());
  });

  testWidgets('a failing profile watch backs off 2 s, 4 s, 8 s and a long healthy run starts over', (tester) async {
    final r = await _rig(tester);
    await r.profiles.save(const PublicProfile(uid: 'coach-1', name: 'Karim'));
    r.links.put(_link('coach-1', r.me));
    final flaky = _FlakyProfiles(r.profiles);
    var watches = 0;
    flaky.onWatch = () => watches++;
    final seen = <MyCoach>[];
    final sub = myCoachStream(account: r.app.account, gate: r.gate, links: r.links, profiles: flaky).listen(seen.add);
    addTearDown(sub.cancel);
    await tester.pump(const Duration(milliseconds: 10));
    expect(watches, 1);
    // Each time it ends right away: the waits grow although links keep coming.
    for (final wait in [2, 4, 8]) {
      flaky.endAll();
      await tester.pump(Duration(milliseconds: wait * 1000 - 100));
      expect(watches, isNot(greaterThan(wait == 2 ? 1 : wait == 4 ? 2 : 3)));
      await tester.pump(const Duration(milliseconds: 200));
    }
    expect(watches, 4);
    // The name stayed through every retry.
    expect(seen.whereType<HasCoach>().every((h) => h.coach?.name == 'Karim' || h == seen.whereType<HasCoach>().first), isTrue);
    // Healthy for over a minute, then a failure waits 2 s again.
    await tester.pump(const Duration(minutes: 2));
    flaky.endAll();
    await tester.pump(const Duration(milliseconds: 2100));
    expect(watches, 5);
  });

  testWidgets('a direct switch of account empties the client list first', (tester) async {
    final app = await pumpApp(tester);
    app.auth
      ..addAccount(email: 'a@example.com', password: 'secret123')
      ..addAccount(email: 'b@example.com', password: 'secret123')
      ..signInAs('a@example.com');
    await tester.pumpAndSettle();
    final a = app.account.user!.uid;
    final links = FakeCoachLinks()..put(_link(a, 'c-1'));
    final gate = _OnGate(app.account);
    addTearDown(gate.dispose);
    final seen = <List<ClientSummary>?>[];
    final sub = myClientsStream(account: app.account, gate: gate, links: links, profiles: FakePublicProfiles()).listen(seen.add);
    addTearDown(sub.cancel);
    await tester.pump(const Duration(milliseconds: 10));
    expect(seen.last, hasLength(1));
    app.auth.signInAs('b@example.com');
    await tester.pump(const Duration(milliseconds: 10));
    expect(app.account.user!.uid, isNot(a));
    expect(seen.last, isEmpty);
  });

  testWidgets('the clients list recovers after a terminal error', (tester) async {
    final r = await _rig(tester);
    r.links.put(_link(r.me, 'c-1'));
    final seen = <List<ClientSummary>?>[];
    final sub = myClientsStream(account: r.app.account, gate: r.gate, links: r.links, profiles: r.profiles).listen(seen.add);
    addTearDown(sub.cancel);
    await tester.pump(const Duration(milliseconds: 10));
    expect(seen.last, hasLength(1));
    r.links.failWatchers(StateError('x'), terminal: true);
    await tester.pump(const Duration(milliseconds: 100));
    expect(r.links.listeners, 0);
    r.links.put(_link(r.me, 'c-2', at: DateTime(2026, 11, 2)));
    await tester.pump(const Duration(seconds: 2));
    expect(r.links.listeners, 1);
    expect(seen.last!.map((c) => c.link.clientUid), ['c-2', 'c-1']);
  });

  testWidgets('cancelling during a pending backoff leaves no timer or subscription', (tester) async {
    final r = await _rig(tester);
    r.links.put(_link('coach-1', r.me));
    final sub = myCoachStream(account: r.app.account, gate: r.gate, links: r.links, profiles: r.profiles).listen((_) {});
    await tester.pump(const Duration(milliseconds: 10));
    r.links.failWatchers(StateError('x'), terminal: true);
    await tester.pump(const Duration(milliseconds: 100));
    unawaited(sub.cancel());
    await tester.pump(const Duration(seconds: 10));
    expect(r.links.listeners, 0);
    // The test ends with no pending timer (the binding checks).
  });

  testWidgets('a client profile watch that ends is listened to again', (tester) async {
    final r = await _rig(tester);
    final flaky = _FlakyProfiles(r.profiles);
    await r.profiles.save(const PublicProfile(uid: 'c-1', name: 'One'));
    r.links.put(_link(r.me, 'c-1'));
    final seen = <List<ClientSummary>?>[];
    final sub = myClientsStream(account: r.app.account, gate: r.gate, links: r.links, profiles: flaky).listen(seen.add);
    addTearDown(sub.cancel);
    await tester.pump(const Duration(milliseconds: 10));
    flaky.endAll();
    await tester.pump(const Duration(milliseconds: 100));
    await r.profiles.save(const PublicProfile(uid: 'c-1', name: 'Uno'));
    await tester.pump(const Duration(seconds: 2));
    expect(seen.last!.single.profile?.name, 'Uno');
  });

  test('CoachLink.fromJson tolerates a pending createdAt and refuses a stranger document', () {
    final l = CoachLink.fromJson('a_b', {
      'coachUid': 'a',
      'clientUid': 'b',
      'status': 'active',
      'scopes': {'body': true},
      'createdAt': null,
    });
    expect(l.active && l.shareBody, isTrue);
    expect(l.endedAt, isNull);
    expect(() => CoachLink.fromJson('x', {'status': 'active'}), throwsFormatException);
    expect(
      FirestoreCoachLinks.parseLinks([('x', const {}), ('a_b', const {'coachUid': 'a', 'clientUid': 'b'})]),
      hasLength(1),
    );
  });

  group('FakeCoachApi mirrors the server', () {
    late FakeCoachLinks links;
    late FakePublicProfiles profiles;
    late String? caller;
    late FakeCoachApi api;
    setUp(() {
      links = FakeCoachLinks();
      profiles = FakePublicProfiles();
      caller = 'coach-1';
      api = FakeCoachApi(links: links, profiles: profiles, uid: () => caller, maxClients: 2);
    });

    Future<void> code(Future<Object?> f, CoachApiError e) async {
      await expectLater(f, throwsA(isA<CoachApiException>().having((x) => x.error, 'error', e)));
    }

    test('invite, preview, accept, same-coach re-accept, end, re-accept', () async {
      await profiles.save(const PublicProfile(uid: 'coach-1', name: 'Karim', bio: 'Hi'));
      final invite = await api.createInvite();
      expect(CoachApi.codeFrom(invite.code), isNotNull);
      caller = 'cl-1';
      expect((await api.preview(invite.code)).name, 'Karim');
      final id = await api.accept(invite.code, body: true);
      expect(id, 'coach-1_cl-1');
      expect(links[id]!.shareBody, isTrue);
      // Used now.
      await code(api.accept(invite.code, body: true), CoachApiError.used);
      // A second invite from the same coach: active re-accept keeps the link.
      caller = 'coach-1';
      final second = await api.createInvite();
      caller = 'cl-1';
      final created = links[id]!.createdAt;
      expect(await api.accept(second.code, body: false), id);
      expect(links[id]!.shareBody, isFalse);
      expect(links[id]!.createdAt, created);
      await api.end(id);
      expect(links[id]!.active, isFalse);
      await api.end(id); // ended -> ok
      caller = 'coach-1';
      final third = await api.createInvite();
      caller = 'cl-1';
      expect(await api.accept(third.code, body: true), id);
      expect(links[id]!.active, isTrue);
    });

    test('accept checks, in order', () async {
      await code(api.accept('ZZZZ-ZZZZ', body: true).then((_) => null), CoachApiError.invalidCode);
      final inv = await api.createInvite();
      await code(api.accept(inv.code, body: true), CoachApiError.ownCode);
      caller = 'cl-1';
      links.put(_link('other', 'cl-1'));
      await code(api.accept(inv.code, body: true), CoachApiError.alreadyCoached);
      links.put(_link('other', 'cl-1', active: false));
      links
        ..put(_link('coach-1', 'x'))
        ..put(_link('coach-1', 'y'));
      await code(api.accept(inv.code, body: true), CoachApiError.coachFull);
    });

    test('expired, notAllowed, notYourLink, signedOut, offline', () async {
      var t = DateTime(2026, 11, 1);
      final inv = await withClock(Clock(() => t), api.createInvite);
      t = t.add(const Duration(days: 8));
      caller = 'cl-1';
      await withClock(Clock(() => t), () => code(api.preview(inv.code), CoachApiError.expired));
      api.isCoach = false;
      await code(api.createInvite(), CoachApiError.notAllowed);
      links.put(_link('a', 'b'));
      await code(api.end('a_b'), CoachApiError.notYourLink);
      await code(api.end('nope'), CoachApiError.notYourLink);
      caller = null;
      await code(api.end('a_b'), CoachApiError.signedOut);
      caller = 'cl-1';
      api.offline = true;
      await code(api.preview('K7Q2-MPX4'), CoachApiError.offline);
    });
  });

  group('openCheckinsStream', () {
    PendingCheckin req(String id, String linkId, DateTime at) => PendingCheckin(
      id: id,
      linkId: linkId,
      coachName: 'Karim',
      parts: {CheckinPart.weight},
      createdAt: at,
      dueAt: at,
    );
    List<String> ids(List<PendingCheckin>? l) => [for (final r in l!) r.id];

    testWidgets("a request of an ended link isn't shown", (tester) async {
      final r = await _rig(tester);
      final requests = FakeCheckinRequests()
        ..put(r.me, req('old', 'coach-1_${r.me}', DateTime(2026, 11, 2)))
        ..put(r.me, req('new', 'coach-1_${r.me}', DateTime(2026, 11, 4)))
        ..put(r.me, req('elsewhere', 'coach-9_${r.me}', DateTime(2026, 11, 4)));
      r.links.put(_link('coach-1', r.me, at: DateTime(2026, 11, 3)));
      final seen = <List<PendingCheckin>?>[];
      final sub = openCheckinsStream(account: r.app.account, gate: r.gate, requests: requests, links: r.links)
          .listen(seen.add);
      addTearDown(sub.cancel);
      await tester.pumpAndSettle();
      expect(ids(seen.last), ['new'], reason: 'not before the link began, not another coach');
      r.links.put(_link('coach-1', r.me, at: DateTime(2026, 11, 3), active: false));
      await tester.pumpAndSettle();
      expect(seen.last, isEmpty);
    });

    testWidgets('an answered one leaves the list, newest first', (tester) async {
      final r = await _rig(tester);
      final requests = FakeCheckinRequests()
        ..put(r.me, req('a', 'coach-1_${r.me}', DateTime(2026, 11, 2)))
        ..put(r.me, req('b', 'coach-1_${r.me}', DateTime(2026, 11, 4)));
      r.links.put(_link('coach-1', r.me));
      final seen = <List<PendingCheckin>?>[];
      final sub = openCheckinsStream(account: r.app.account, gate: r.gate, requests: requests, links: r.links)
          .listen(seen.add);
      addTearDown(sub.cancel);
      await tester.pumpAndSettle();
      expect(ids(seen.last), ['b', 'a']);
      requests.answer('b', 'ck-1');
      await tester.pumpAndSettle();
      expect(ids(seen.last), ['a']);
    });

    testWidgets('gate off, or signed out: nothing, and no listener', (tester) async {
      final r = await _rig(tester, on: false);
      final requests = FakeCheckinRequests()..put(r.me, req('a', 'coach-1_${r.me}', DateTime(2026, 11, 2)));
      r.links.put(_link('coach-1', r.me));
      final seen = <List<PendingCheckin>?>[];
      final sub = openCheckinsStream(account: r.app.account, gate: r.gate, requests: requests, links: r.links)
          .listen(seen.add);
      addTearDown(sub.cancel);
      await tester.pumpAndSettle();
      expect(seen.last, isEmpty);
      expect(requests.listeners, 0);
    });

    testWidgets('a terminal error resubscribes after the backoff, keeping the list', (tester) async {
      final r = await _rig(tester);
      final requests = FakeCheckinRequests()..put(r.me, req('a', 'coach-1_${r.me}', DateTime(2026, 11, 2)));
      r.links.put(_link('coach-1', r.me));
      final seen = <List<PendingCheckin>?>[];
      final sub = openCheckinsStream(account: r.app.account, gate: r.gate, requests: requests, links: r.links)
          .listen(seen.add);
      addTearDown(sub.cancel);
      await tester.pumpAndSettle();
      requests.failWatchers(StateError('x'), terminal: true);
      await tester.pump();
      expect(requests.listeners, 0);
      expect(ids(seen.last), ['a']);
      await tester.pump(const Duration(seconds: 3));
      expect(requests.listeners, 1);
      expect(ids(seen.last), ['a']);
    });
  });
}

/// Profile watches that can be ended from outside, as a Firestore listener
/// that lost permission is.
class _FlakyProfiles extends FakePublicProfiles {
  _FlakyProfiles(this._inner);
  void Function()? onWatch;
  final FakePublicProfiles _inner;
  final _ends = StreamController<void>.broadcast(sync: true);

  void endAll() => _ends.add(null);

  @override
  Stream<PublicProfile?> watch(String uid) {
    onWatch?.call();
    return _watch(uid);
  }

  Stream<PublicProfile?> _watch(String uid) => _inner.watch(uid).takeWhile((_) => true).transform(
    StreamTransformer.fromBind((src) {
      final c = StreamController<PublicProfile?>();
      final a = src.listen(c.add, onError: c.addError);
      late StreamSubscription<void> b;
      b = _ends.stream.listen((_) {
        a.cancel();
        b.cancel();
        c.close();
      });
      c.onCancel = () {
        a.cancel();
        b.cancel();
      };
      return c.stream;
    }),
  );
}

/// A gate that stays on across accounts, so a direct switch is observable.
class _OnGate extends CoachGate {
  _OnGate(super.account) : super.off();
  @override
  bool get enabled => true;
  @override
  bool get canCoach => true;
}
