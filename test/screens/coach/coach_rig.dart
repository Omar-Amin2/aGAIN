// A signed-in lifter with Coach on, a fake server and the coach's profile, for
// the client-side coach screens (coach-1 T11).
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/models/coach_link.dart';
import 'package:workout_tracker/models/public_profile.dart';
import 'package:workout_tracker/services/cloud/coach_access.dart';
import 'package:workout_tracker/services/cloud/coach_links.dart';
import 'package:workout_tracker/services/cloud/public_profiles.dart';
import 'package:workout_tracker/state/coach_gate.dart';

import '../../support/harness.dart';

class CoachRig {
  CoachRig._(this.app, this.links, this.profiles, this.api, this.gate, this.source, this._caller);

  final AppHarness app;
  final FakeCoachLinks links;
  final FakePublicProfiles profiles;
  final FakeCoachApi api;
  final CoachGate gate;
  final FakeCoachAccessSource source;
  final List<String?> _caller;

  String get me => app.account.user!.uid;
  String get linkId => 'coach-1_$me';

  static Future<CoachRig> open(
    WidgetTester tester, {
    Size size = phoneSize,
    Map<String, Object> prefs = const {},
    int maxClients = 50,
    bool signedInWithBackup = true,
    FakeCoachApi Function({
      required FakeCoachLinks links,
      required FakePublicProfiles profiles,
      required String? Function() uid,
      int maxClients,
    })? apiBuilder,
  }) async {
    final links = FakeCoachLinks();
    final profiles = FakePublicProfiles();
    final source = FakeCoachAccessSource()..fleet = true;
    // Who the fake server thinks is calling; slot 0.
    final caller = <String?>[null];
    final api = (apiBuilder ?? FakeCoachApi.new)(
        links: links, profiles: profiles, uid: () => caller[0], maxClients: maxClients);
    late CoachGate gate;
    final app = await pumpApp(
      tester,
      size: size,
      prefs: prefs,
      profiles: profiles,
      coachApi: api,
      coachLinks: links,
      coachGate: (a) => gate = CoachGate(account: a, source: source),
    );
    addTearDown(gate.dispose);
    if (signedInWithBackup) {
      app.auth.addAccount(email: 'mona@example.com', password: 'secret123');
      app.auth.signInAs('mona@example.com');
      await tester.pumpAndSettle();
      await app.account.recordConsent(bodyData: false);
      source.allowed.add(app.account.user!.uid);
      await gate.refresh();
      await tester.pumpAndSettle();
      caller[0] = app.account.user!.uid;
    }
    return CoachRig._(app, links, profiles, api, gate, source, caller);
  }

  /// An invite from coach-1 (named Karim), as the coach would hand it over.
  /// The fake server's caller is the coach for the call, then the lifter again.
  Future<String> invite({String name = 'Karim', String? gym, String? bio}) async {
    await profiles.save(PublicProfile(uid: 'coach-1', name: name, gym: gym, bio: bio));
    final lifter = _caller[0];
    _caller[0] = 'coach-1';
    try {
      return (await api.createInvite()).code;
    } finally {
      _caller[0] = lifter;
    }
  }

  /// The lifter as the coach, for an invite of their own (the "own invite" case).
  Future<String> ownInvite() async => (await api.createInvite()).code;

  CoachLink link({bool shareBody = false}) => CoachLink(
        id: linkId,
        coachUid: 'coach-1',
        clientUid: me,
        active: true,
        shareBody: shareBody,
        createdAt: DateTime(2026, 11, 1),
      );

  /// A client of the signed-in lifter, as the coach (coach-1 T12): their link
  /// (since 3 Nov 2026) and, with [name], their profile.
  Future<CoachLink> client(String uid, {String? name, String? phone, DateTime? since}) async {
    if (name != null) await profiles.save(PublicProfile(uid: uid, name: name, phone: phone));
    final l = CoachLink(
      id: '${me}_$uid',
      coachUid: me,
      clientUid: uid,
      active: true,
      shareBody: false,
      createdAt: since ?? DateTime(2026, 11, 3),
    );
    links.put(l);
    return l;
  }
}
