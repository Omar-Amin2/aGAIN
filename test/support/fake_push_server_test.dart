// The fake push server against the real one: its English copy is the table in
// functions/src/coach/push.ts, and it decides who is told as triggers.ts does.
import 'dart:io';

import 'package:clock/clock.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/models/coach_link.dart';
import 'package:workout_tracker/models/public_profile.dart';
import 'package:workout_tracker/services/cloud/coach_events.dart';
import 'package:workout_tracker/services/cloud/coach_links.dart';
import 'package:workout_tracker/services/cloud/coach_programs.dart';
import 'package:workout_tracker/services/cloud/public_profiles.dart';
import 'package:workout_tracker/services/push/push_messaging.dart';
import 'package:workout_tracker/services/push/push_tokens.dart';

import 'fake_push_server.dart';

void main() {
  test('the copy of all seven kinds is the English table of push.ts', () {
    const expected = {
      'inviteAccepted': ('Mona accepted your invite', 'See their training in Clients.'),
      'programSent': ('Coach Karim sent you Push Pull Legs', 'Open it to see the days and start it.'),
      'programUpdated': ('Coach Karim sent a new version of Push Pull Legs', 'Nothing changes until you use it.'),
      'workoutFinished': ('Mona finished a workout', 'Tap to see the sets.'),
      'newRecord': ('Mona set a personal record', 'Tap to see the workout.'),
      'linkEndedByCoach': ('Coach Karim ended coaching', 'Your routines and workouts stay yours.'),
      'linkEndedByClient': ('Mona ended coaching', "They're no longer in your Clients."),
    };
    expect(FakePushServer.kinds.toSet(), expected.keys.toSet());
    for (final kind in FakePushServer.kinds) {
      final c = FakePushServer.copy(kind, client: 'Mona', coach: 'Karim', program: 'Push Pull Legs');
      expect((c.title, c.body), expected[kind], reason: kind);
    }
    // The names fall back as the server's do.
    expect(FakePushServer.copy('inviteAccepted').title, 'Your client accepted your invite');
    expect(FakePushServer.copy('programSent', coach: '', program: 'P').title, 'Your coach sent you P');
    expect(FakePushServer.copy('linkEndedByClient').title, 'A client ended coaching');

    // And the table still says it: every body and every title template is in push.ts.
    final source = File('functions/src/coach/push.ts').readAsStringSync();
    for (final (_, body) in expected.values) {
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
  });
}
