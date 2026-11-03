// The coach's side of a link (coach-1 T12): making invites and removing clients.
import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/models/coach_link.dart';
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
}
