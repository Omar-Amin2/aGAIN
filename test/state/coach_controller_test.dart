// The coach's side of a link (coach-1 T12): making invites and removing clients.
import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/models/checkin.dart';
import 'package:workout_tracker/models/coach_link.dart';
import 'package:workout_tracker/models/coach_program.dart';
import 'package:workout_tracker/services/routine_share.dart';
import 'package:workout_tracker/services/cloud/checkin_requests.dart';
import 'package:workout_tracker/services/cloud/coach_api.dart';
import 'package:workout_tracker/services/cloud/coach_links.dart';
import 'package:workout_tracker/services/cloud/public_profiles.dart';
import 'package:workout_tracker/state/coach_controller.dart';

void main() {
  late FakeCoachLinks links;
  late FakeCoachApi api;
  late CoachController controller;

  setUp(() {
    links = FakeCoachLinks();
    api = FakeCoachApi(links: links, profiles: FakePublicProfiles(), uid: () => 'coach-1');
    controller = CoachController(api: api);
  });
  tearDown(() => controller.dispose());

  test('invite returns the code', () async {
    final invite = await controller.invite();

    expect(invite, isNotNull);
    expect(invite!.code, matches(RegExp(r'^[A-Z0-9]{4}-[A-Z0-9]{4}$')));
    expect(controller.error, isNull);
    expect(controller.busy, isFalse);
  });

  test('offline invite sets offline', () async {
    api.offline = true;

    expect(await controller.invite(), isNull);
    expect(controller.error, CoachApiError.offline);
    expect(controller.busy, isFalse);
  });

  test('a coach with 20 unused invites hears tooManyInvites', () async {
    for (var i = 0; i < FakeCoachApi.maxUnusedInvites; i++) {
      await api.createInvite();
    }
    expect(await controller.invite(), isNull);
    expect(controller.error, CoachApiError.tooManyInvites);
  });

  test('a success clears the last error', () async {
    api.offline = true;
    await controller.invite();
    api.offline = false;

    expect(await controller.invite(), isNotNull);
    expect(controller.error, isNull);
  });

  test('setNotify stores the switch on the link; offline answers its own error', () async {
    final l = CoachLink(
      id: 'coach-1_u1',
      coachUid: 'coach-1',
      clientUid: 'u1',
      active: true,
      shareBody: false,
      createdAt: DateTime(2026, 11, 1),
    );
    links.put(l);

    final on = await controller.setNotify(l.id, prs: true);
    expect(on.stored, (workouts: false, prs: true));
    expect(on.error, isNull);
    expect(links[l.id]!.notifyPRs, isTrue);
    expect(links[l.id]!.notifyWorkouts, isFalse);
    expect(controller.error, isNull);

    api.offline = true;
    final off = await controller.setNotify(l.id, prs: false);
    expect(off.stored, isNull);
    expect(off.error, CoachApiError.offline);
    expect(links[l.id]!.notifyPRs, isTrue);
  });

  test('remove ends the link through the server', () async {
    final l = CoachLink(
      id: 'coach-1_mona',
      coachUid: 'coach-1',
      clientUid: 'mona',
      active: true,
      shareBody: false,
      createdAt: DateTime(2026, 11, 3),
    );
    links.put(l);

    expect(await controller.remove(l.id), isTrue);
    expect(links[l.id]!.active, isFalse);
  });

  test('remove of a link that is not theirs fails with notYourLink', () async {
    expect(await controller.remove('someone_else'), isFalse);
    expect(controller.error, CoachApiError.notYourLink);
  });

  test('a call after dispose does not notify', () async {
    final c = CoachController(api: api);
    final pending = c.invite();
    c.dispose();
    expect(await pending, isNotNull);
  });

  group('programs', () {
    // One day of one exercise, as the editor builds it.
    const program = CoachProgramPayload(name: 'PPL', daysPerWeek: 3, days: [
      SharedRoutine(name: 'Push', exercises: [
        SharedExercise(
          exerciseId: 'seed-bench-press',
          name: 'Bench Press',
          muscleGroup: 'Chest',
          equipment: 'Barbell',
          sets: 3,
          reps: 8,
        ),
      ]),
    ]);

    setUp(() => links.put(CoachLink(
          id: 'coach-1_mona',
          coachUid: 'coach-1',
          clientUid: 'mona',
          active: true,
          shareBody: false,
          createdAt: DateTime(2026, 11, 3),
        )));

    test('sendProgram returns the id; offline sets offline', () async {
      final id = await controller.sendProgram('mona', program);
      expect(id, isNotNull);
      expect(controller.error, isNull);
      expect(api.sent.single.clientUid, 'mona');
      expect(api.sent.single.program.name, 'PPL');

      api.offline = true;
      expect(await controller.sendProgram('mona', program), isNull);
      expect(controller.error, CoachApiError.offline);
      expect(controller.busy, isFalse);
      expect(api.sent, hasLength(1), reason: 'nothing more was sent');
    });

    test('saveTemplate returns the id; deleteTemplate says whether it worked', () async {
      final id = await controller.saveTemplate(program);
      expect(id, isNotNull);
      expect(api.savedTemplates.single.name, 'PPL');
      expect(await controller.deleteTemplate(id!), isTrue);

      api.offline = true;
      expect(await controller.saveTemplate(program), isNull);
      expect(controller.error, CoachApiError.offline);
      expect(await controller.deleteTemplate(id), isFalse);
    });
  });

  group('requestCheckin', () {
    late FakeCheckinRequests requests;
    setUp(() {
      requests = FakeCheckinRequests();
      api = FakeCoachApi(
        links: links,
        profiles: FakePublicProfiles(),
        uid: () => 'coach-1',
        checkins: requests,
      );
      controller.dispose();
      controller = CoachController(api: api);
      links.put(CoachLink(
        id: 'coach-1_u1',
        coachUid: 'coach-1',
        clientUid: 'u1',
        active: true,
        shareBody: false,
        createdAt: DateTime(2026, 11, 1),
      ));
    });

    test('now writes an open request; a repeat is kept on the link and can be stopped', () async {
      final now = await controller.requestCheckin('u1', parts: {CheckinPart.weight}, now: true);
      expect(now?.id, isNotNull);
      expect(requests[now!.id!]?.isOpen, isTrue);

      final set = await controller.requestCheckin(
        'u1',
        parts: {CheckinPart.photos},
        repeat: (weekday: 5, minute: 1080, tz: 'Africa/Cairo'),
      );
      expect(set?.repeat?.weekday, 5);
      expect(links['coach-1_u1']?.checkinRepeat, set?.repeat);

      final stop = await controller.requestCheckin('u1', stopRepeat: true);
      expect(stop, isNotNull);
      expect(links['coach-1_u1']?.checkinRepeat, isNull);
      expect(controller.error, isNull);
    });

    test('the sixth request of a day is tooManyCheckins; a client of another coach is notLinked', () async {
      for (var i = 0; i < 5; i++) {
        expect(await controller.requestCheckin('u1', parts: {CheckinPart.note}, now: true), isNotNull);
      }
      expect(await controller.requestCheckin('u1', parts: {CheckinPart.note}, now: true), isNull);
      expect(controller.error, CoachApiError.tooManyCheckins);
      expect(await controller.requestCheckin('u2', parts: {CheckinPart.note}, now: true), isNull);
      expect(controller.error, CoachApiError.notLinked);
    });

    test('offline sets offline', () async {
      api.offline = true;
      expect(await controller.requestCheckin('u1', parts: {CheckinPart.note}, now: true), isNull);
      expect(controller.error, CoachApiError.offline);
    });
  });
}
