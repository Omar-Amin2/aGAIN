// The fake push server against the real one: its English copy is the table in
// functions/src/coach/push.ts, and it decides who is told as triggers.ts does.
import 'dart:io';

import 'package:clock/clock.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/models/checkin.dart';
import 'package:workout_tracker/models/coach_link.dart';
import 'package:workout_tracker/models/public_profile.dart';
import 'package:workout_tracker/services/cloud/checkin_requests.dart';
import 'package:workout_tracker/services/cloud/coach_events.dart';
import 'package:workout_tracker/services/cloud/coach_links.dart';
import 'package:workout_tracker/services/cloud/coach_programs.dart';
import 'package:workout_tracker/services/cloud/fake_sync_remote.dart';
import 'package:workout_tracker/services/cloud/public_profiles.dart';
import 'package:workout_tracker/services/cloud/sync_schema.dart';
import 'package:workout_tracker/services/push/push_messaging.dart';
import 'package:workout_tracker/services/push/push_tokens.dart';

import '../cloud/client_data_test.dart' show pushed;
import 'fake_push_server.dart';

void main() {
  test('the copy of all eleven kinds is the English table of push.ts', () {
    const expected = {
      'inviteAccepted': ('Mona accepted your invite', 'See their training in Clients.'),
      'programSent': ('Coach Karim sent you Push Pull Legs', 'Open it to see the days and start it.'),
      'programUpdated': ('Coach Karim sent a new version of Push Pull Legs', 'Nothing changes until you use it.'),
      'workoutFinished': ('Mona finished a workout', 'Tap to see the sets.'),
      'newRecord': ('Mona set a personal record', 'Tap to see the workout.'),
      'linkEndedByCoach': ('Coach Karim ended coaching', 'Your routines and workouts stay yours.'),
      'linkEndedByClient': ('Mona ended coaching', "They're no longer in your Clients."),
      'checkinRequested': ('Coach Karim wants your check-in: photos and weight', 'Open it to send it.'),
      'checkinReminder': ('Coach Karim is waiting for your check-in', 'It takes a minute: photos and weight.'),
      'checkinSubmitted': ('Mona sent their check-in', 'Tap to see it beside the last one.'),
      'photosShared': ('Mona shared a photo', 'Tap to see them.'),
    };
    expect(FakePushServer.kinds.toSet(), expected.keys.toSet());
    for (final kind in FakePushServer.kinds) {
      final c = FakePushServer.copy(
        kind,
        client: 'Mona',
        coach: 'Karim',
        program: 'Push Pull Legs',
        parts: {CheckinPart.weight, CheckinPart.photos},
        count: 1,
      );
      expect((c.title, c.body), expected[kind], reason: kind);
    }
    // The names fall back as the server's do.
    expect(FakePushServer.copy('inviteAccepted').title, 'Your client accepted your invite');
    expect(FakePushServer.copy('programSent', coach: '', program: 'P').title, 'Your coach sent you P');
    expect(FakePushServer.copy('linkEndedByClient').title, 'A client ended coaching');
    expect(FakePushServer.copy('photosShared', client: 'Mona', count: 3).title, 'Mona shared 3 photos');
    // The parts as partList joins them, in the server's order.
    expect(FakePushServer.partList({CheckinPart.note}), 'a note');
    expect(FakePushServer.partList(CheckinPart.values.toSet()), 'InBody, photos, weight and a note');

    // And the table still says it: every body and every title template is in push.ts.
    final source = File('functions/src/coach/push.ts').readAsStringSync();
    for (final (_, body) in expected.values) {
      // The reminder's body is a template, checked below.
      if (body.startsWith('It takes a minute')) continue;
      expect(source, contains(body), reason: body);
    }
    for (final template in [
      r'${n.client} accepted your invite',
      r'${n.coach} sent you ${n.program}',
      r'${n.coach} sent a new version of ${n.program}',
      r'${n.client} finished a workout',
      r'${n.client} set a personal record',
      r'${n.coach} ended coaching',
      r'ended coaching',
      r'${n.coach} wants your check-in: ${n.parts}',
      r'${n.coach} is waiting for your check-in',
      r'It takes a minute: ${n.parts}.',
      r'${n.client} sent their check-in',
      r"${n.client} shared ${n.count === 1 ? 'a photo' : `${n.count} photos`}",
      r"inbody: 'InBody', photos: 'photos', weight: 'weight', note: 'a note'",
    ]) {
      expect(source, contains(template), reason: template);
    }
  });

  group('who is told', () {
    late FakeCoachLinks links;
    late FakeCoachPrograms programs;
    late FakeCoachEvents events;
    late FakePublicProfiles profiles;
    late FakePushTokens tokens;
    late FakeCheckinRequests requests;
    late FakeSyncRemote remote;
    late FakePushMessaging coach, client;
    late FakePushServer server;
    final tapped = <PushPayload>[], received = <PushPayload>[];

    setUp(() async {
      tapped.clear();
      received.clear();
      links = FakeCoachLinks();
      programs = FakeCoachPrograms();
      events = FakeCoachEvents();
      profiles = FakePublicProfiles();
      tokens = FakePushTokens();
      requests = FakeCheckinRequests();
      remote = FakeSyncRemote();
      coach = FakePushMessaging();
      client = FakePushMessaging();
      for (final p in [coach, client]) {
        p.opened.listen(tapped.add);
        p.foreground.listen(received.add);
      }
      await profiles.save(const PublicProfile(uid: 'c', name: 'Karim'));
      await profiles.save(const PublicProfile(uid: 'm', name: 'Mona'));
      for (final u in ['c', 'm']) {
        await tokens.put(u, 'i', const PushTokenEntry(token: 't', lang: 'en', platform: 'android'));
      }
      server = FakePushServer(
        links: links,
        programs: programs,
        events: events,
        profiles: profiles,
        tokens: tokens,
        phones: {'c': coach, 'm': client},
        requests: requests,
        remote: remote,
      );
    });

    CoachLink link({bool active = true, bool prs = false, bool workouts = false}) => CoachLink(
          id: 'c_m',
          coachUid: 'c',
          clientUid: 'm',
          active: active,
          shareBody: false,
          createdAt: DateTime(2026, 11, 4),
          notifyPRs: prs,
          notifyWorkouts: workouts,
        );

    test('an accepted link tells the coach once; an ended one tells the other side', () async {
      links.put(link());
      await server.deliver();
      await server.deliver();
      expect([for (final p in received) p.type], ['inviteAccepted']);
      expect(received.single.title, 'Mona accepted your invite');
      expect(received.single.targetId, '');

      links.endedBy['c_m'] = 'm';
      links.put(link(active: false));
      await server.deliver();
      expect(received.last.type, 'linkEndedByClient');

      links.put(link());
      links.endedBy.remove('c_m');
      await server.deliver();
      links.endedBy['c_m'] = 'c';
      links.put(link(active: false));
      server.background.add('m');
      await server.deliver();
      expect(tapped.single.type, 'linkEndedByCoach');
      expect(tapped.single.title, 'Coach Karim ended coaching');
    });

    test('an account without a token hears nothing', () async {
      tokens.byUid.remove('c');
      links.put(link());
      await server.deliver();
      expect(server.sent, isEmpty);
    });

    test('workout events follow the switches, the window and the cap', () async {
      final now = clock.now();
      Future<void> finish(String id, int prs, {Duration ago = Duration.zero}) =>
          events.workoutFinished('m', id, finishedAtMs: now.subtract(ago).millisecondsSinceEpoch, prs: prs);

      links.put(link());
      await server.deliver();
      received.clear();

      await finish('a', 1);
      await server.deliver();
      expect(received, isEmpty, reason: 'both switches are off');

      links.put(link(prs: true));
      await finish('b', 0);
      await server.deliver();
      expect(received, isEmpty, reason: 'PRs only, and no PR');

      await finish('c', 2);
      await finish('old', 2, ago: const Duration(hours: 13));
      await server.deliver();
      expect([for (final p in received) '${p.type} ${p.targetId}'], ['newRecord c']);

      links.put(link(prs: true, workouts: true));
      await finish('d', 0);
      await server.deliver();
      expect(received.last.type, 'workoutFinished');

      for (var i = 0; i < 12; i++) {
        await finish('e$i', 0);
      }
      await server.deliver();
      expect(received.where((p) => p.type == 'workoutFinished'), hasLength(FakePushServer.maxWorkoutPushesPerDay - 1));
    });

    PendingCheckin request(String id, {DateTime? at, Set<CheckinPart> parts = const {CheckinPart.weight}}) =>
        PendingCheckin(
          id: id,
          linkId: 'c_m',
          coachName: 'Karim',
          parts: parts,
          createdAt: at ?? clock.now(),
          dueAt: at ?? clock.now(),
        );

    /// Mona's phone syncing check-in [id], answering [requestId].
    void checkin(String id, String? requestId, {DateTime? at}) => remote.seed(
          'm',
          'checkins',
          id,
          pushed(
            SyncEntity.checkin,
            Checkin(id: id, linkId: 'c_m', requestId: requestId, submittedAt: at ?? clock.now(), weightKg: 80).toRow(),
          ),
        );

    test('a request tells the client once, within 12 h of its due time, on a live link', () async {
      links.put(link());
      await server.deliver();
      received.clear();

      requests.put('m', request('r1', parts: {CheckinPart.photos, CheckinPart.weight}));
      requests.put('m', request('old', at: clock.now().subtract(const Duration(hours: 13))));
      await server.deliver();
      await server.deliver();
      expect([for (final p in received) '${p.type} ${p.targetId}'], ['checkinRequested r1']);
      expect(received.single.title, 'Coach Karim wants your check-in: photos and weight');

      links.put(link(active: false));
      links.endedBy['c_m'] = 'c';
      await server.deliver();
      received.clear();
      requests.put('m', request('r2'));
      await server.deliver();
      expect(received.where((p) => p.type == 'checkinRequested'), isEmpty, reason: 'the link ended');
    });

    test('only the check-in that answers an open request tells the coach, once', () async {
      links.put(link());
      requests.put('m', request('r1'));
      await server.deliver();
      received.clear();

      checkin('k0', null);
      checkin('k1', 'r1');
      await server.deliver();
      expect([for (final p in received) '${p.type} ${p.targetId}'], ['checkinSubmitted k1']);
      expect(received.single.title, 'Mona sent their check-in');
      expect(requests['r1']!.status, 'answered');
      expect(requests['r1']!.checkinId, 'k1');

      checkin('k2', 'r1');
      await server.deliver();
      expect(received, hasLength(1), reason: 'r1 is answered: a second check-in naming it is not pushed');
    });

    test('a request still open 2 days past its due time is reminded once', () async {
      await withClock(Clock.fixed(DateTime(2026, 11, 4, 9)), () async {
        links.put(link());
        requests.put('m', request('r1', parts: {CheckinPart.photos}));
        await server.deliver();
        received.clear();
      });
      await withClock(Clock.fixed(DateTime(2026, 11, 6, 8)), () async {
        await server.deliver();
        expect(received, isEmpty, reason: 'not two days yet');
      });
      await withClock(Clock.fixed(DateTime(2026, 11, 6, 9)), () async {
        await server.deliver();
        await server.deliver();
        expect([for (final p in received) '${p.type} ${p.targetId}'], ['checkinReminder r1']);
        expect(received.single.title, 'Coach Karim is waiting for your check-in');
        expect(received.single.body, 'It takes a minute: photos.');
      });
    });

    test('photos events count the shared records, under a cap of their own', () async {
      void photo(String id, {String? link = 'c_m'}) =>
          remote.seed('m', 'photos', id, {'takenAt': 1, 'sharedWithLink': link, 'deleted': false});
      links.put(link(workouts: true));
      await server.deliver();
      received.clear();

      photo('p1');
      photo('p2');
      photo('gone', link: null);
      await events.photosShared('m', 'e0', ['gone']);
      await events.photosShared('m', 'e1', ['p1', 'p2', 'gone']);
      await server.deliver();
      expect([for (final p in received) p.title], ['Mona shared 2 photos'], reason: 'e0 had none shared');
      expect(received.single.targetId, '');

      // The workout cap is spent; photos still push, ten a day.
      for (var i = 0; i < FakePushServer.maxWorkoutPushesPerDay; i++) {
        await events.workoutFinished('m', 'w$i', finishedAtMs: clock.now().millisecondsSinceEpoch, prs: 0);
      }
      for (var i = 0; i < 12; i++) {
        await events.photosShared('m', 'more$i', ['p1']);
      }
      await server.deliver();
      expect(received.where((p) => p.type == 'workoutFinished'), hasLength(FakePushServer.maxWorkoutPushesPerDay));
      expect(received.where((p) => p.type == 'photosShared'), hasLength(FakePushServer.maxPhotoPushesPerDay));
    });
  });
}
