// The lifter's side of a coach link (coach-1 T11): preview, accept, the body
// switch and ending, with the body-data consent they depend on.
import 'dart:async';
import 'dart:io';

import 'package:clock/clock.dart';
import 'package:path/path.dart' as p;
import 'package:workout_tracker/models/body_measurement.dart';
import 'package:workout_tracker/models/checkin.dart';

import 'package:fake_async/fake_async.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/models/coach_link.dart';
import 'package:workout_tracker/models/coach_program.dart';
import 'package:workout_tracker/models/public_profile.dart';
import 'package:workout_tracker/services/cloud/checkin_requests.dart';
import 'package:workout_tracker/services/cloud/coach_api.dart';
import 'package:workout_tracker/services/cloud/cloud_consent.dart';
import 'package:workout_tracker/services/cloud/coach_links.dart';
import 'package:workout_tracker/services/cloud/coach_programs.dart';
import 'package:workout_tracker/services/cloud/fake_sync_remote.dart';
import 'package:workout_tracker/services/cloud/photo_sharing.dart';
import 'package:workout_tracker/services/cloud/public_profiles.dart';
import 'package:workout_tracker/services/cloud/sync_remote.dart';
import 'package:workout_tracker/services/routine_share.dart';
import 'package:workout_tracker/state/client_coach_controller.dart';

import 'package:workout_tracker/state/account_controller.dart';
import 'package:workout_tracker/state/checkin_draft_store.dart';

import '../support/harness.dart';

/// An account whose body-data consent can be turned on but not back off.
class _StuckAccount implements AccountController {
  CloudConsent? _consent = CloudConsent(version: CloudConsent.currentVersion, cloudAt: DateTime(2026, 11));

  @override
  CloudConsent? get consent => _consent;

  @override
  Future<void> setBodyDataConsent(bool on) async {
    if (!on) throw StateError('disk full');
    final now = DateTime(2026, 11, 4);
    _consent = CloudConsent(
        version: CloudConsent.currentVersion, cloudAt: now, bodyDataAt: now, changedAt: now);
  }

  @override
  Future<void> restoreConsent(CloudConsent previous, {required CloudConsent replacing}) async =>
      throw StateError('disk full');

  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

/// Re-review of concern 2: this phone's own body-data "off" is stale; the
/// account turned it on on another phone a second later, and this phone
/// hasn't synced since. A check-in of the account holds a weight.
Future<CloudConsent> _staleOffHere(WidgetTester tester, AppHarness app) async {
  final local = app.account.consent!;
  expect(local.includesBodyData, isFalse);
  final uid = app.account.user!.uid;
  final onAt = local.changedAt.add(const Duration(seconds: 1));
  final on = CloudConsent(version: local.version, cloudAt: local.cloudAt, bodyDataAt: onAt, changedAt: onAt);
  app.remote.seedHead(uid, {...?app.remote.headData(uid), 'consent': on.toFirestore()});
  await app.checkins.add(Checkin(
    id: 'ck-old',
    linkId: 'coach-1_$uid',
    submittedAt: local.changedAt,
    weightKg: 80.4,
    inbody: const {MeasurementKind.bodyFat: 18.5},
  ));
  return local;
}

/// A minute after [_staleOffHere]'s "on" elsewhere: an "off" dated then
/// would be the account's newest decision.
Clock _aMinuteLater(CloudConsent before) => Clock.fixed(before.changedAt.add(const Duration(minutes: 1)));

/// The phone holds [before] again, its date and all, or the account's "on"
/// (adopted by a sync during the call): never an "off" newer than [before].
void _noNewOff(AppHarness app, CloudConsent before) {
  final now = app.account.consent!;
  expect(now == before || now.includesBodyData, isTrue, reason: '$now after $before');
}

/// After a sync: body data still on, here and in the account, and the
/// check-in's weight and InBody untouched.
Future<void> _bodyDataSurvives(WidgetTester tester, AppHarness app) async {
  await app.sync.syncNow();
  await tester.pumpAndSettle();
  final uid = app.account.user!.uid;
  expect(app.account.consent!.includesBodyData, isTrue, reason: "the account's decision, adopted");
  expect((app.remote.headData(uid)!['consent'] as Map)['bodyDataAt'], isNotNull);
  await app.checkins.load();
  final old = app.checkins.all.firstWhere((c) => c.id == 'ck-old');
  expect((old.weightKg, old.inbody[MeasurementKind.bodyFat]), (80.4, 18.5));
}

class _Rig {
  _Rig(this.app, this.links, this.profiles, this.api, this.controller, this.setCaller);
  final AppHarness app;
  final FakeCoachLinks links;
  final FakePublicProfiles profiles;
  final FakeCoachApi api;
  final ClientCoachController controller;
  final void Function(String?) setCaller;
  String get me => app.account.user!.uid;

  /// A fresh invite from coach-1; the rig is back to the lifter after.
  Future<String> invite() async {
    await profiles.save(const PublicProfile(uid: 'coach-1', name: 'Karim'));
    setCaller('coach-1');
    final code = (await api.createInvite()).code;
    setCaller(me);
    return code;
  }
}

Future<_Rig> _rig(WidgetTester tester) async {
  final app = await pumpApp(tester);
  app.auth.addAccount(email: 'mona@example.com', password: 'secret123');
  app.auth.signInAs('mona@example.com');
  await tester.pumpAndSettle();
  await app.account.recordConsent(bodyData: false);
  final links = FakeCoachLinks();
  final profiles = FakePublicProfiles();
  String? caller = app.account.user!.uid;
  final api = FakeCoachApi(links: links, profiles: profiles, uid: () => caller);
  final controller = ClientCoachController(
    api: api,
    links: links,
    account: app.account,
    linkId: () => links.all.where((l) => l.active && l.clientUid == app.account.user!.uid).firstOrNull?.id,
  );
  addTearDown(controller.dispose);
  return _Rig(app, links, profiles, api, controller, (c) => caller = c);
}

void main() {
  testWidgets('accept with body turns on body consent first', (tester) async {
    final r = await _rig(tester);
    final code = await r.invite();
    expect(r.app.account.consent!.includesBodyData, isFalse);

    expect(await r.controller.accept(code, body: true), isTrue);

    expect(r.app.account.consent!.includesBodyData, isTrue);
    final link = r.links['coach-1_${r.me}']!;
    expect(link.active, isTrue);
    expect(link.shareBody, isTrue);
    expect(r.controller.error, isNull);
    expect(r.controller.busy, isFalse);
  });

  testWidgets('accept without body leaves body consent alone', (tester) async {
    final r = await _rig(tester);
    final code = await r.invite();
    expect(await r.controller.accept(code, body: false), isTrue);
    expect(r.app.account.consent!.includesBodyData, isFalse);
    expect(r.links['coach-1_${r.me}']!.shareBody, isFalse);
  });

  testWidgets('offline accept leaves no link and sets offline', (tester) async {
    final r = await _rig(tester);
    final code = await r.invite();
    r.api.offline = true;

    expect(await r.controller.accept(code, body: true), isFalse);

    expect(r.controller.error, CoachApiError.offline);
    expect(r.links.all, isEmpty);
    expect(r.controller.busy, isFalse);
  });

  testWidgets('preview returns the coach, or null with the error', (tester) async {
    final r = await _rig(tester);
    final code = await r.invite();
    expect((await r.controller.preview(code))?.name, 'Karim');
    expect(r.controller.error, isNull);

    expect(await r.controller.preview('ZZZZ-ZZZZ'), isNull);
    expect(r.controller.error, CoachApiError.invalidCode);

    // A good preview clears the last error.
    expect(await r.controller.preview(code), isNotNull);
    expect(r.controller.error, isNull);
  });

  testWidgets('setShareBody(true) turns on body consent first; false does not touch it', (tester) async {
    final r = await _rig(tester);
    expect(await r.controller.accept(await r.invite(), body: false), isTrue);

    expect(await r.controller.setShareBody(true), isTrue);
    expect(r.app.account.consent!.includesBodyData, isTrue);
    expect(r.links['coach-1_${r.me}']!.shareBody, isTrue);

    expect(await r.controller.setShareBody(false), isTrue);
    expect(r.links['coach-1_${r.me}']!.shareBody, isFalse);
    expect(r.app.account.consent!.includesBodyData, isTrue);
  });

  testWidgets('a failed write returns false and sets an error', (tester) async {
    final r = await _rig(tester);
    expect(await r.controller.accept(await r.invite(), body: false), isTrue);
    r.links.failWrites = true;

    expect(await r.controller.setShareBody(true), isFalse);
    expect(r.controller.error, isNotNull);
    expect(r.links['coach-1_${r.me}']!.shareBody, isFalse);
  });

  testWidgets('offline, the switch and End are queued, not waited for', (tester) async {
    final r = await _rig(tester);
    expect(await r.controller.accept(await r.invite(), body: false), isTrue);
    r.links.offline = true;

    final share = r.controller.setShareBody(true);
    await tester.pump(const Duration(seconds: 2));
    expect(await share, isTrue);
    expect(r.controller.busy, isFalse);
    expect(r.links['coach-1_${r.me}']!.shareBody, isTrue);

    final end = r.controller.end();
    await tester.pump(const Duration(seconds: 2));
    expect(await end, isTrue);
    expect(r.links['coach-1_${r.me}']!.active, isFalse);
    expect(r.controller.error, isNull);

    r.links.reconnect();
    await tester.pump();
    expect(r.controller.error, isNull);
  });

  testWidgets('a refusal that arrives after reconnecting is shown as an error', (tester) async {
    final r = await _rig(tester);
    expect(await r.controller.accept(await r.invite(), body: false), isTrue);
    r.links.offline = true;
    final share = r.controller.setShareBody(true);
    await tester.pump(const Duration(seconds: 2));
    expect(await share, isTrue);

    r.links.reconnect(rejectWith: StateError('permission-denied'));
    await tester.pump();
    expect(r.controller.error, CoachApiError.server);
  });

  testWidgets('a failed accept puts back the body consent it turned on', (tester) async {
    final r = await _rig(tester);
    final code = await r.invite();
    r.api.offline = true;
    expect(await r.controller.accept(code, body: true), isFalse);
    expect(r.app.account.consent!.includesBodyData, isFalse);

    // Consent the lifter already had is theirs: left alone.
    await r.app.account.setBodyDataConsent(true);
    expect(await r.controller.accept(code, body: true), isFalse);
    expect(r.app.account.consent!.includesBodyData, isTrue);
  });

  testWidgets("a failed accept on a phone whose body-data off is stale puts back that record, not a new off",
      (tester) async {
    final r = await _rig(tester);
    final code = await r.invite();
    final before = await _staleOffHere(tester, r.app);
    r.api.offline = true;

    expect(await withClock(_aMinuteLater(before), () => r.controller.accept(code, body: true)), isFalse);

    _noNewOff(r.app, before);
    await _bodyDataSurvives(tester, r.app);
  });

  testWidgets('a consent revert that fails does not replace the accept\'s own error', (tester) async {
    final r = await _rig(tester);
    final code = await r.invite();
    r.api.offline = true;
    final c = ClientCoachController(
        api: r.api, links: r.links, account: _StuckAccount(), linkId: () => null);
    addTearDown(c.dispose);

    expect(await c.accept(code, body: true), isFalse);
    expect(c.error, CoachApiError.offline);
  });

  testWidgets('a late refusal is dropped once a newer call has started', (tester) async {
    final r = await _rig(tester);
    final code = await r.invite();
    expect(await r.controller.accept(code, body: false), isTrue);
    r.links.offline = true;
    final share = r.controller.setShareBody(true);
    await tester.pump(const Duration(seconds: 2));
    expect(await share, isTrue);

    // A newer call: a preview that works. Its clean state must stay.
    expect(await r.controller.preview(await r.invite()), isNotNull);
    r.links.reconnect(rejectWith: StateError('permission-denied'));
    await tester.pump();
    expect(r.controller.error, isNull);
  });

  testWidgets('end ends the link through the client\'s own write', (tester) async {
    final r = await _rig(tester);
    expect(await r.controller.accept(await r.invite(), body: false), isTrue);

    expect(await r.controller.end(), isTrue);
    expect(r.links['coach-1_${r.me}']!.active, isFalse);

    // Nothing left to end.
    expect(await r.controller.end(), isFalse);
  });

  testWidgets('messageFor says each error in its own words', (tester) async {
    expect(messageFor(CoachApiError.invalidCode), "That isn't an AGAIN coach code. Check it with your coach.");
    expect(messageFor(CoachApiError.expired), 'This invite has expired. Ask your coach for a new one.');
    expect(messageFor(CoachApiError.used), 'This invite was already used. Ask your coach for a new one.');
    expect(messageFor(CoachApiError.ownCode), "That's your own invite.");
    expect(messageFor(CoachApiError.alreadyCoached),
        'You already have a coach. End that first in Settings › Account › Coach.');
    expect(messageFor(CoachApiError.coachFull), "Your coach's plan is full. Ask them to make room, then ask for a new code.");
    expect(messageFor(CoachApiError.offline), "You're offline. Connect and try again.");
    for (final e in [
      CoachApiError.notAllowed,
      CoachApiError.notYourLink,
      CoachApiError.server,
      CoachApiError.signedOut,
    ]) {
      expect(messageFor(e), 'Something went wrong. Try again.', reason: e.name);
    }
    expect(messageFor(CoachApiError.tooManyInvites), 'You have 20 unused invites. Use or wait for one to expire.');
    expect(messageFor(CoachApiError.notLinked), 'You no longer coach this client.');
    expect(messageFor(CoachApiError.backupOff),
        'Their Back up & sync is off, so nothing can reach their phone. Ask them to turn it on.');
    expect(messageFor(CoachApiError.backupOffSelf), 'Turn on Back up & sync to start this program.');
    expect(messageFor(CoachApiError.invalidProgram),
        "This program can't be sent. Every day needs an exercise, and a program has at most 28 days.");
    expect(messageFor(CoachApiError.programReplaced), 'Your coach sent a newer version. Open that one instead.');
    expect(messageFor(CoachApiError.programGone), "This program isn't available any more.");
    expect(messageFor(CoachApiError.tooManyTemplates), 'You have 100 templates. Delete one to save another.');
    expect(messageFor(CoachApiError.checkinAnswered), "You've already sent this check-in.");
    expect(
      messageFor(CoachApiError.otherPhoneBacksUp),
      "This phone doesn't back up, so your coach can't get it from here. "
      'Send it from the phone your account backs up, or turn on live sync on all your phones.',
    );
  });

  group('acceptProgram', () {
    const me = 'mona';
    late FakeCoachLinks links;
    late FakeCoachPrograms programs;
    late FakeSyncRemote remote;
    late FakeCoachApi api;

    PendingProgram send({String coachName = 'Karim'}) {
      final p = PendingProgram(
        id: 'send-1',
        linkId: 'coach-1_$me',
        coachUid: 'coach-1',
        coachName: coachName,
        program: const CoachProgramPayload(name: 'Push Pull Legs', daysPerWeek: 1, days: [
          SharedRoutine(
            name: 'Push',
            exercises: [SharedExercise(name: 'Bench Press', muscleGroup: 'Chest', equipment: 'Barbell', sets: 3, reps: 5)],
            program: SharedProgramDay(name: 'Push Pull Legs', day: 0),
          ),
        ]),
        status: PendingStatus.pending,
        update: false,
        sentAt: DateTime(2026, 11, 3),
      );
      programs.put(me, p);
      return p;
    }

    ClientCoachController controller({bool Function()? workout, Future<void> Function()? sync}) {
      final c = ClientCoachController(
        api: api,
        links: links,
        account: _StuckAccount(),
        linkId: () => 'coach-1_$me',
        workoutInProgress: workout,
        syncNow: sync,
      );
      addTearDown(c.dispose);
      return c;
    }

    String? folderWritten() => remote.docs(me, 'routines').values.firstOrNull?['folder'] as String?;

    setUp(() {
      links = FakeCoachLinks()
        ..put(CoachLink(
          id: 'coach-1_$me',
          coachUid: 'coach-1',
          clientUid: me,
          active: true,
          shareBody: false,
          createdAt: DateTime(2026, 11, 1),
        ));
      programs = FakeCoachPrograms();
      remote = FakeSyncRemote()
        ..seedHead(me, {
          'consent': {'cloudAt': 1, 'version': 1},
        });
      api = FakeCoachApi(links: links, profiles: FakePublicProfiles(), uid: () => me, programs: programs, remote: remote);
    });

    test('files the days in "From Coach {name}", then syncs', () async {
      var syncs = 0;
      final c = controller(sync: () async {
        syncs++;
      });
      final result = await c.acceptProgram(send());

      expect(result, isNotNull);
      expect(result!.synced, isTrue);
      expect(api.accepted, ['send-1']);
      expect(folderWritten(), 'From Coach Karim');
      expect(syncs, 1);
      expect(c.error, isNull);
    });

    test('the folder is cut to 40 characters', () async {
      await controller().acceptProgram(send(coachName: 'Karim Abdelrahman Mohamed El-Sayed Mostafa'));

      expect(folderWritten(), 'From Coach Karim Abdelrahman Mohamed El-');
      expect(folderWritten()!.length, 40);
    });

    test('refuses while a workout is running: nothing is called or written', () async {
      var syncs = 0;
      final c = controller(workout: () => true, sync: () async => syncs++);

      expect(await c.acceptProgram(send()), isNull);
      expect(api.accepted, isEmpty);
      expect(remote.docs(me, 'routines'), isEmpty);
      expect(syncs, 0);
    });

    test('waits at most 15 s for the sync, then says it did not finish', () {
      final print = debugPrint;
      debugPrint = (String? m, {int? wrapWidth}) {};
      addTearDown(() => debugPrint = print);
      fakeAsync((async) {
        final never = Completer<void>();
        final c = controller(sync: () => never.future);
        ({AcceptedProgram accepted, bool synced})? result;
        var done = false;
        c.acceptProgram(send()).then((r) {
          result = r;
          done = true;
        });
        async.elapse(const Duration(seconds: 14));
        expect(done, isFalse);
        async.elapse(const Duration(seconds: 1, milliseconds: 1));
        expect(done, isTrue);
        expect(result, isNotNull, reason: 'the program was accepted; only the sync is late');
        expect(result!.synced, isFalse);
        expect(c.busy, isFalse);
      });
    });

    test('a refusal is the error, with no sync', () async {
      var syncs = 0;
      final c = controller(sync: () async => syncs++);
      api.offline = true;

      expect(await c.acceptProgram(send()), isNull);
      expect(c.error, CoachApiError.offline);
      expect(syncs, 0);
    });
  });

  group('submitCheckin', () {
    final at = DateTime(2026, 11, 6, 9, 30);

    PendingCheckin request(String me, {Set<CheckinPart> parts = const {CheckinPart.photos, CheckinPart.weight}}) =>
        PendingCheckin(
          id: 'req-1',
          linkId: 'coach-1_$me',
          coachName: 'Karim',
          parts: parts,
          createdAt: DateTime(2026, 11, 5),
          dueAt: DateTime(2026, 11, 5),
        );

    /// Mona signed in with Back up & sync and no body-data consent; a front
    /// photo in her gallery and a draft that names it, with 80 kg.
    Future<
        ({
          AppHarness app,
          ClientCoachController c,
          CheckinDraftStore drafts,
          CheckinDraft draft,
          String me,
          FakeCheckinRequests requests,
        })> rig(WidgetTester tester, {PhotoSharing Function(PhotoSharing real)? sharing, bool otherPhone = false}) async {
      final app = await pumpApp(tester);
      app.auth.addAccount(email: 'mona@example.com', password: 'secret123');
      app.auth.signInAs('mona@example.com');
      await tester.pumpAndSettle();
      await app.account.recordConsent(bodyData: false);
      final me = app.account.user!.uid;
      final source = File(p.join(app.documents.path, 'shot.jpg'))..writeAsBytesSync([0xFF, 0xD8, 0xFF, 1]);
      final draft = CheckinDraft.start('req-1');
      final photo = (await app.progressPhotos.add([source.path],
              takenAt: DateTime(2026, 11, 6, 8), checkinId: draft.checkinId, pose: PhotoPose.front))
          .single;
      final drafts = CheckinDraftStore(app.prefs);
      final filled = draft.copyWith(photoIds: {PhotoPose.front: photo.id}, weightKg: () => 80);
      await drafts.save(me, filled);
      final requests = FakeCheckinRequests()..put(me, request(me));
      final c = ClientCoachController(
        api: FakeCoachApi(links: FakeCoachLinks(), profiles: FakePublicProfiles(), uid: () => me),
        links: FakeCoachLinks(),
        account: app.account,
        linkId: () => 'coach-1_$me',
        checkins: app.checkins,
        drafts: drafts,
        body: app.body,
        photoSharing: sharing?.call(app.photoSharing) ?? app.photoSharing,
        isOnline: app.network.isOnline,
        requestOpen: (id) => requests.isOpen(me, id),
        otherPhoneBacksUp: () => otherPhone,
      );
      addTearDown(c.dispose);
      return (app: app, c: c, drafts: drafts, draft: filled, me: me, requests: requests);
    }

    List<BodyMeasurement> weights(AppHarness app) => app.body.history(MeasurementKind.weight);

    testWidgets(
        'submit writes one check-in with id = the draft\'s checkinId, linkId and requestId, '
        'shares the photos without an event, and clears the draft', (tester) async {
      final r = await rig(tester);
      final ok = await withClock(Clock.fixed(at), () => r.c.submitCheckin(request(r.me), r.draft));

      expect(ok, isTrue);
      expect(r.c.error, isNull);
      expect(r.app.checkins.all, hasLength(1));
      final sent = r.app.checkins.all.single;
      expect(sent.id, r.draft.checkinId);
      expect(sent.linkId, 'coach-1_${r.me}');
      expect(sent.requestId, 'req-1');
      expect(sent.submittedAt, at);
      expect(sent.weightKg, 80);
      expect(sent.photoIds, [r.draft.photoIds[PhotoPose.front]]);
      expect(weights(r.app).single.value, 80);
      expect(sent.measurementIds, [weights(r.app).single.id]);
      expect(r.app.progressPhotos.find(r.draft.photoIds[PhotoPose.front]!)!.sharedWith, 'coach-1_${r.me}');
      expect(r.app.photoFiles.uploads, 1);
      expect(r.app.events.photoEvents, isEmpty);
      expect(r.drafts.of(r.me), isNull);
    });

    // Coach-4 final review I2: without live sync, a phone that isn't the
    // backed-up one never uploads its check-in, so it isn't sent from there.
    testWidgets("another phone backs up: refused, nothing shared or written, draft kept", (tester) async {
      final r = await rig(tester, otherPhone: true);

      expect(await r.c.submitCheckin(request(r.me), r.draft), isFalse);

      expect(r.c.error, CoachApiError.otherPhoneBacksUp);
      expect(r.app.checkins.all, isEmpty);
      expect(weights(r.app), isEmpty);
      expect(r.app.photoFiles.uploads, 0);
      expect(r.app.progressPhotos.shared, isEmpty);
      expect(r.app.account.consent!.includesBodyData, isFalse);
      expect(r.drafts.of(r.me)!.weightKg, 80);
    });

    testWidgets('offline (NetworkWatch false): no check-in, no measurement, no upload, draft kept', (tester) async {
      final r = await rig(tester);
      r.app.network.online = false;

      expect(await r.c.submitCheckin(request(r.me), r.draft), isFalse);

      expect(r.c.error, CoachApiError.offline);
      expect(r.app.checkins.all, isEmpty);
      expect(weights(r.app), isEmpty);
      expect(r.app.photoFiles.uploads, 0);
      expect(r.app.progressPhotos.shared, isEmpty);
      expect(r.app.account.consent!.includesBodyData, isFalse);
      expect(r.drafts.of(r.me)!.checkinId, r.draft.checkinId);
      expect(r.drafts.of(r.me)!.weightKg, 80);
    });

    testWidgets('a failed share writes no measurement and no check-in, and puts back a consent it turned on',
        (tester) async {
      final r = await rig(tester);
      r.app.photoFiles.offline = true;

      expect(await r.c.submitCheckin(request(r.me), r.draft), isFalse);

      expect(r.c.error, CoachApiError.offline);
      expect(r.app.checkins.all, isEmpty);
      expect(weights(r.app), isEmpty);
      expect(r.app.progressPhotos.shared, isEmpty);
      expect(r.app.account.consent!.includesBodyData, isFalse);
      expect(r.drafts.of(r.me), isNotNull);
    });

    testWidgets("a failed send on a phone whose body-data off is stale puts back that record, not a new off",
        (tester) async {
      final r = await rig(tester);
      final before = await _staleOffHere(tester, r.app);
      r.app.photoFiles.offline = true;

      expect(await withClock(_aMinuteLater(before), () => r.c.submitCheckin(request(r.me), r.draft)), isFalse);

      _noNewOff(r.app, before);
      await _bodyDataSurvives(tester, r.app);
    });

    testWidgets('a failed send on an account whose body data is off: it stays off, here and in the account',
        (tester) async {
      final r = await rig(tester);
      await r.app.sync.syncNow();
      await tester.pumpAndSettle();
      final before = r.app.account.consent!;
      r.app.photoFiles.offline = true;

      expect(await r.c.submitCheckin(request(r.me), r.draft), isFalse);

      expect(r.app.account.consent, before);
      await r.app.sync.syncNow();
      await tester.pumpAndSettle();
      expect(r.app.account.consent!.includesBodyData, isFalse);
      final head = r.app.remote.headData(r.me)?['consent'] as Map?;
      expect(head?['bodyDataAt'], isNull, reason: 'nothing turned it on in the account');
    });

    testWidgets('weight with body consent off turns it on first', (tester) async {
      final r = await rig(tester);
      expect(r.app.account.consent!.includesBodyData, isFalse);

      expect(await r.c.submitCheckin(request(r.me, parts: {CheckinPart.weight}), r.draft), isTrue);

      expect(r.app.account.consent!.includesBodyData, isTrue);
      // Only what was asked goes: no photos for a weight-only request.
      expect(r.app.checkins.all.single.photoIds, isEmpty);
      expect(r.app.photoFiles.uploads, 0);
    });

    testWidgets('a photos-only check-in leaves body consent alone', (tester) async {
      final r = await rig(tester);
      expect(await r.c.submitCheckin(request(r.me, parts: {CheckinPart.photos}), r.draft), isTrue);
      expect(r.app.account.consent!.includesBodyData, isFalse);
      expect(r.app.checkins.all.single.weightKg, isNull);
      expect(weights(r.app), isEmpty);
    });

    testWidgets('a second submit for the same request → checkinAnswered', (tester) async {
      final r = await rig(tester);
      expect(await r.c.submitCheckin(request(r.me), r.draft), isTrue);
      final again = CheckinDraft.start('req-1').copyWith(weightKg: () => 81);

      expect(await r.c.submitCheckin(request(r.me), again), isFalse);

      expect(r.c.error, CoachApiError.checkinAnswered);
      expect(r.app.checkins.all, hasLength(1));
      expect(weights(r.app), hasLength(1));
    });

    testWidgets('a share that hangs fails as offline within its wait: nothing written, draft kept, consent back',
        (tester) async {
      final r = await rig(tester, sharing: _HangingSharing.new);
      final wait = ClientCoachController.shareWaitFor(1);
      expect(wait, lessThanOrEqualTo(ClientCoachController.shareWaitFor(3)));
      expect(ClientCoachController.shareWaitFor(3), lessThanOrEqualTo(const Duration(seconds: 30)));

      var done = false;
      final result = r.c.submitCheckin(request(r.me), r.draft)..then((_) => done = true);
      await tester.pump();
      expect(r.app.account.consent!.includesBodyData, isTrue, reason: 'turned on before the share');
      await tester.pump(wait - const Duration(seconds: 1));
      expect(done, isFalse, reason: 'still waiting for the photos');
      await tester.pump(const Duration(seconds: 2));

      expect(await result, isFalse);
      expect(r.c.error, CoachApiError.offline);
      expect(r.app.checkins.all, isEmpty);
      expect(weights(r.app), isEmpty);
      expect(r.app.account.consent!.includesBodyData, isFalse);
      expect(r.drafts.of(r.me)!.checkinId, r.draft.checkinId);
    });

    testWidgets('a request that closed while the photos went: no check-in, draft kept, consent back',
        (tester) async {
      final r = await rig(tester);
      // Answered from another phone; this one hasn't heard.
      r.requests.answer('req-1', 'ck-other');

      expect(await r.c.submitCheckin(request(r.me), r.draft), isFalse);

      expect(r.c.error, CoachApiError.checkinClosed);
      expect(messageFor(CoachApiError.checkinClosed), "This check-in isn't open any more.");
      expect(r.app.checkins.all, isEmpty);
      expect(weights(r.app), isEmpty);
      expect(r.app.account.consent!.includesBodyData, isFalse);
      expect(r.drafts.of(r.me), isNotNull);
    });

    testWidgets("a read of the request that fails is offline, and writes nothing", (tester) async {
      final r = await rig(tester);
      r.requests.failIsOpen = const SyncRemoteException(SyncErrorKind.network);
      expect(await r.c.submitCheckin(request(r.me), r.draft), isFalse);
      expect(r.c.error, CoachApiError.offline);
      expect(r.app.checkins.all, isEmpty);
      expect(weights(r.app), isEmpty);
    });

    testWidgets("a request of another link isn't answered", (tester) async {
      final r = await rig(tester);
      final other = PendingCheckin(
        id: 'req-1',
        linkId: 'coach-9_${r.me}',
        coachName: 'Sam',
        parts: const {CheckinPart.weight},
        createdAt: DateTime(2026, 11, 5),
        dueAt: DateTime(2026, 11, 5),
      );
      expect(await r.c.submitCheckin(other, r.draft), isFalse);
      expect(r.c.error, CoachApiError.notYourLink);
      expect(r.app.checkins.all, isEmpty);
    });
  });
}

/// Photo sharing whose upload never answers (a connection that hangs).
class _HangingSharing extends PhotoSharing {
  _HangingSharing(PhotoSharing real)
      : super(
          store: real.store,
          remote: real.remote,
          files: real.files,
          backup: real.backup,
          shrinker: real.shrinker,
          events: real.events,
          installId: real.installId,
          temp: real.temp,
        );

  @override
  Future<int> share(String uid, String linkId, List<String> ids, {bool announce = true}) => Completer<int>().future;
}
