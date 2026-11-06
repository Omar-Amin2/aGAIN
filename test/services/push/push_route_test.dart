// Where a tapped push goes (coach-3 T7): one test per row of the table.
import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/app_routes.dart';
import 'package:workout_tracker/models/coach_link.dart';
import 'package:workout_tracker/services/push/push_messaging.dart';
import 'package:workout_tracker/services/push/push_route.dart';
import 'package:workout_tracker/state/coach_streams.dart';

PushPayload p(String type, String linkId, [String targetId = '']) =>
    PushPayload(type: type, linkId: linkId, targetId: targetId);

MyCoach hasCoach(String linkId) => HasCoach(
  CoachLink(
    id: linkId,
    coachUid: linkId.split('_').first,
    clientUid: linkId.split('_').last,
    active: true,
    shareBody: false,
    createdAt: DateTime(2026, 11, 1),
  ),
  null,
);

const mine = [
  [AppRoutes.myCoach, <String, Object?>{}],
];

/// The pages as lists: records holding maps compare by identity.
List<List<Object?>> pages(PushRoute r) => [
  for (final (name, args) in r.pages) [name, args],
];

void main() {
  test('signed out: Coach with the sign-in notice, before anything else', () {
    final r = pushRoute(p('newRecord', 'c1_u1', 's9'), uid: null, me: const NoCoach())!;
    expect(pages(r), mine);
    expect(r.notice, PushNotice.signedOut);
  });

  test('neither side of the link: Coach with the other-account notice', () {
    final r = pushRoute(p('programSent', 'c1_u1', 'x'), uid: 'zed', me: const NoCoach())!;
    expect(pages(r), mine);
    expect(r.notice, PushNotice.otherAccount);
  });

  test('coach, inviteAccepted: the client page', () {
    final r = pushRoute(p('inviteAccepted', 'c1_u1'), uid: 'c1', me: const NoCoach())!;
    expect(pages(r), [
      [
        AppRoutes.coachClient,
        {'linkId': 'c1_u1'},
      ],
    ]);
    expect(r.notice, isNull);
  });

  for (final type in ['workoutFinished', 'newRecord']) {
    test('coach, $type: the client page, then the workout over it', () {
      final r = pushRoute(p(type, 'c1_u1', 's9'), uid: 'c1', me: const NoCoach())!;
      expect(pages(r), [
        [
          AppRoutes.coachClient,
          {'linkId': 'c1_u1'},
        ],
        [
          AppRoutes.coachWorkout,
          {'linkId': 'c1_u1', 'sessionId': 's9'},
        ],
      ]);
      expect(r.notice, isNull);
    });
  }

  test('coach, linkEndedByClient: Clients', () {
    final r = pushRoute(p('linkEndedByClient', 'c1_u1'), uid: 'c1', me: const NoCoach())!;
    expect(pages(r), [
      [AppRoutes.clients, <String, Object?>{}],
    ]);
    expect(r.notice, isNull);
  });

  test('client, linkEndedByCoach: Coach, no notice', () {
    final r = pushRoute(p('linkEndedByCoach', 'c1_u1'), uid: 'u1', me: const NoCoach())!;
    expect(pages(r), mine);
    expect(r.notice, isNull);
  });

  for (final me in <(String, MyCoach)>[
    ('no coach', const NoCoach()),
    ('still loading', const MyCoachLoading()),
    ('another link', hasCoach('c2_u1')),
  ]) {
    test('client, programSent with ${me.$1}: Coach with "ended"', () {
      final r = pushRoute(p('programSent', 'c1_u1', 'x'), uid: 'u1', me: me.$2)!;
      expect(pages(r), mine);
      expect(r.notice, PushNotice.ended);
    });
  }

  for (final type in ['programSent', 'programUpdated']) {
    test('client, $type on this link: the program preview', () {
      final r = pushRoute(p(type, 'c1_u1', 'send7'), uid: 'u1', me: hasCoach('c1_u1'))!;
      expect(pages(r), [
        [
          AppRoutes.coachProgram,
          {'id': 'send7'},
        ],
      ]);
      expect(r.notice, isNull);
    });
  }

  test('coach, checkinSubmitted: the Check-ins tab, then the check-in over it', () {
    final r = pushRoute(p('checkinSubmitted', 'c1_u1', 'ci4'), uid: 'c1', me: const NoCoach())!;
    expect(pages(r), [
      [
        AppRoutes.coachClient,
        {'linkId': 'c1_u1', 'tab': 'checkins'},
      ],
      [
        AppRoutes.coachCheckin,
        {'linkId': 'c1_u1', 'checkinId': 'ci4'},
      ],
    ]);
    expect(r.notice, isNull);
  });

  test('coach, photosShared: the Check-ins tab', () {
    final r = pushRoute(p('photosShared', 'c1_u1'), uid: 'c1', me: const NoCoach())!;
    expect(pages(r), [
      [
        AppRoutes.coachClient,
        {'linkId': 'c1_u1', 'tab': 'checkins'},
      ],
    ]);
    expect(r.notice, isNull);
  });

  for (final type in ['checkinRequested', 'checkinReminder']) {
    for (final me in <(String, MyCoach)>[
      ('no coach', const NoCoach()),
      ('still loading', const MyCoachLoading()),
      ('another link', hasCoach('c2_u1')),
    ]) {
      test('client, $type with ${me.$1}: Coach with "ended"', () {
        final r = pushRoute(p(type, 'c1_u1', 'rq3'), uid: 'u1', me: me.$2)!;
        expect(pages(r), mine);
        expect(r.notice, PushNotice.ended);
      });
    }

    test('client, $type on this link: the check-in screen', () {
      final r = pushRoute(p(type, 'c1_u1', 'rq3'), uid: 'u1', me: hasCoach('c1_u1'))!;
      expect(pages(r), [
        [
          AppRoutes.checkin,
          {'requestId': 'rq3'},
        ],
      ]);
      expect(r.notice, isNull);
    });
  }

  test('checkinSubmitted without targetId is null', () {
    expect(pushRoute(p('checkinSubmitted', 'c1_u1'), uid: 'c1', me: const NoCoach()), isNull);
    for (final type in ['checkinRequested', 'checkinReminder']) {
      expect(pushRoute(p(type, 'c1_u1'), uid: 'u1', me: hasCoach('c1_u1')), isNull, reason: type);
    }
  });

  test("the check-in kinds for the other side's account are null", () {
    expect(pushRoute(p('checkinSubmitted', 'c1_u1', 'ci4'), uid: 'u1', me: hasCoach('c1_u1')), isNull);
    expect(pushRoute(p('photosShared', 'c1_u1'), uid: 'u1', me: hasCoach('c1_u1')), isNull);
    expect(pushRoute(p('checkinRequested', 'c1_u1', 'rq3'), uid: 'c1', me: const NoCoach()), isNull);
    expect(pushRoute(p('checkinReminder', 'c1_u1', 'rq3'), uid: 'c1', me: const NoCoach()), isNull);
  });

  test('an unknown type is null, signed in or not', () {
    expect(pushRoute(p('nope', 'c1_u1'), uid: 'c1', me: const NoCoach()), isNull);
    expect(pushRoute(p('nope', 'c1_u1'), uid: null, me: const NoCoach()), isNull);
  });

  test("a push for the other side's type is null", () {
    expect(pushRoute(p('newRecord', 'c1_u1', 's'), uid: 'u1', me: hasCoach('c1_u1')), isNull);
    expect(pushRoute(p('programSent', 'c1_u1', 'x'), uid: 'c1', me: const NoCoach()), isNull);
  });

  test('a link id without both halves, or a missing target, is null', () {
    for (final id in ['c1_', '_u1', 'c1u1', '']) {
      expect(
        pushRoute(p('inviteAccepted', id), uid: 'c1', me: const NoCoach()),
        isNull,
        reason: id,
      );
      expect(pushRoute(p('inviteAccepted', id), uid: null, me: const NoCoach()), isNull, reason: id);
    }
    for (final type in ['programSent', 'programUpdated']) {
      expect(
        pushRoute(p(type, 'c1_u1'), uid: 'u1', me: hasCoach('c1_u1')),
        isNull,
        reason: type,
      );
    }
    for (final type in ['workoutFinished', 'newRecord']) {
      expect(
        pushRoute(p(type, 'c1_u1'), uid: 'c1', me: const NoCoach()),
        isNull,
        reason: type,
      );
    }
  });
}
