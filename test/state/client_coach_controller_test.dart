// The lifter's side of a coach link (coach-1 T11): preview, accept, the body
// switch and ending, with the body-data consent they depend on.
import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/models/coach_link.dart';
import 'package:workout_tracker/models/coach_program.dart';
import 'package:workout_tracker/models/public_profile.dart';
import 'package:workout_tracker/services/cloud/coach_api.dart';
import 'package:workout_tracker/services/cloud/cloud_consent.dart';
import 'package:workout_tracker/services/cloud/coach_links.dart';
import 'package:workout_tracker/services/cloud/coach_programs.dart';
import 'package:workout_tracker/services/cloud/fake_sync_remote.dart';
import 'package:workout_tracker/services/cloud/public_profiles.dart';
import 'package:workout_tracker/services/routine_share.dart';
import 'package:workout_tracker/state/client_coach_controller.dart';

import 'package:workout_tracker/state/account_controller.dart';

import '../support/harness.dart';

/// An account whose body-data consent can be turned on but not back off.
class _StuckAccount implements AccountController {
  CloudConsent? _consent;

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
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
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
    expect(messageFor(CoachApiError.used), 'This invite was already used.');
    expect(messageFor(CoachApiError.ownCode), "That's your own invite.");
    expect(messageFor(CoachApiError.alreadyCoached),
        'You already have a coach. End that first in Settings › Account › Coach.');
    expect(messageFor(CoachApiError.coachFull), "Your coach's plan is full.");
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
}
