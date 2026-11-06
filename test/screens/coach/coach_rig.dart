// A signed-in lifter with Coach on, a fake server and the coach's profile, for
// the client-side coach screens (coach-1 T11).
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image_picker/image_picker.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart' show Database;
import 'package:workout_tracker/db/repositories/exercise_repository.dart';
import 'package:workout_tracker/models/coach_link.dart';
import 'package:workout_tracker/models/coach_program.dart';
import 'package:workout_tracker/models/public_profile.dart';
import 'package:workout_tracker/services/app_links.dart';
import 'package:workout_tracker/services/cloud/checkin_requests.dart';
import 'package:workout_tracker/services/cloud/coach_access.dart';
import 'package:workout_tracker/services/cloud/coach_links.dart';
import 'package:workout_tracker/services/cloud/coach_programs.dart';
import 'package:workout_tracker/services/cloud/fake_sync_remote.dart';
import 'package:workout_tracker/services/cloud/public_profiles.dart';
import 'package:workout_tracker/services/cloud/shared_photos.dart';
import 'package:workout_tracker/services/push/push_messaging.dart';
import 'package:workout_tracker/state/coach_gate.dart';
import 'package:workout_tracker/state/sync_controller.dart';

import '../../support/harness.dart';
import '../../support/sync_phone.dart' show drive;

class CoachRig {
  CoachRig._(this.app, this.links, this.profiles, this.api, this.gate, this.source, this._caller, this.programs,
      this.templates, this.requests, this.shared);

  final AppHarness app;
  final FakeCoachLinks links;
  final FakePublicProfiles profiles;
  final FakeCoachApi api;

  /// The sends and templates the fake server keeps (coach-2 T11).
  final FakeCoachPrograms programs;
  final FakeCoachTemplates templates;

  /// The check-in requests and shared photos the fake server and app read (coach-4 T8).
  final FakeCheckinRequests requests;
  final FakeSharedPhotos shared;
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
    FakeSharedPhotos Function(FakeCoachLinks links, String? Function() coachUid)? sharedBuilder,
    bool signedInWithBackup = true,
    FakeSyncRemote? syncRemote,
    PushMessaging? push,
    AppLinkSource? appLinks,
    FakeCoachLinks? coachLinks,
    ImagePicker? imagePicker,
    ExerciseRepository Function(Database db)? exerciseRepository,
    FakeCoachApi Function({
      required FakeCoachLinks links,
      required FakePublicProfiles profiles,
      required String? Function() uid,
      int maxClients,
    })? apiBuilder,
  }) async {
    final links = coachLinks ?? FakeCoachLinks();
    final profiles = FakePublicProfiles();
    final source = FakeCoachAccessSource()..fleet = true;
    // Who the fake server thinks is calling; slot 0.
    final caller = <String?>[null];
    final programs = FakeCoachPrograms();
    final templates = FakeCoachTemplates();
    final requests = FakeCheckinRequests();
    final shared = sharedBuilder != null
        ? sharedBuilder(links, () => caller[0])
        : FakeSharedPhotos(links: links, coachUid: () => caller[0]);
    final api = apiBuilder != null
        ? apiBuilder(links: links, profiles: profiles, uid: () => caller[0], maxClients: maxClients)
        : FakeCoachApi(
            links: links,
            profiles: profiles,
            uid: () => caller[0],
            maxClients: maxClients,
            programs: programs,
            templates: templates,
            checkins: requests,
            remote: syncRemote,
          );
    late CoachGate gate;
    final app = await pumpApp(
      tester,
      size: size,
      prefs: prefs,
      profiles: profiles,
      coachApi: api,
      coachLinks: links,
      coachPrograms: programs,
      coachTemplates: templates,
      checkinRequests: requests,
      sharedPhotos: shared,
      syncRemote: syncRemote,
      push: push,
      appLinks: appLinks,
      imagePicker: imagePicker,
      exerciseRepository: exerciseRepository,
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
    return CoachRig._(app, links, profiles, api, gate, source, caller, programs, templates, requests, shared);
  }

  /// Without live sync (free, Pro on sale), another phone of Mona's account
  /// is the backed-up one: this phone's sync stops at the head and its
  /// status says so ([BackupStatus.otherPhone]).
  Future<void> anotherPhoneBacksUp(WidgetTester tester) async {
    app.sync.setLiveSync(() => false);
    app.remote.seedHead(me, {
      'lastWriteAt': DateTime(2026, 11, 1).microsecondsSinceEpoch,
      'lastWriteDevice': 'install-other',
    });
    await drive(tester, app.sync.syncNow());
    await tester.pumpAndSettle();
    expect(app.sync.status, BackupStatus.otherPhone);
    // Sync's own word on it, a snack over the bottom of the screen, gone.
    for (final m in tester.stateList<ScaffoldMessengerState>(find.byType(ScaffoldMessenger))) {
      m.clearSnackBars();
    }
    await tester.pumpAndSettle();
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

  /// [p] sent by coach-1 to the signed-in lifter, through the fake server as
  /// the coach (their link must be active); the send's id.
  Future<String> send(CoachProgramPayload p) async {
    final lifter = _caller[0];
    _caller[0] = 'coach-1';
    try {
      return await api.sendProgram(lifter!, p);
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
