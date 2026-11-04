import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/models/coach_link.dart';
import 'package:workout_tracker/models/coach_program.dart';
import 'package:workout_tracker/services/cloud/coach_api.dart';
import 'package:workout_tracker/services/cloud/coach_links.dart';
import 'package:workout_tracker/services/cloud/coach_programs.dart';
import 'package:workout_tracker/services/cloud/fake_sync_remote.dart';
import 'package:workout_tracker/services/cloud/public_profiles.dart';
import 'package:workout_tracker/services/routine_share.dart';

SharedExercise _ex(String name, {String? id, double? kg}) => SharedExercise(
  exerciseId: id,
  name: name,
  muscleGroup: 'Chest',
  equipment: 'Barbell',
  sets: 3,
  reps: 8,
  weightKg: kg,
);

CoachProgramPayload _program(List<String> days, {int perWeek = 3}) => CoachProgramPayload(
  name: 'Strength',
  daysPerWeek: perWeek,
  days: [
    for (final (i, d) in days.indexed)
      SharedRoutine(
        name: d,
        includesWeights: true,
        folder: 'Strength',
        program: SharedProgramDay(name: 'Strength', day: i, daysPerWeek: perWeek),
        exercises: [_ex('Barbell Bench Press', id: 'seed-bench-press', kg: 60), _ex('Banded Face Pull', kg: 5)],
      ),
  ],
);

Future<CoachApiError> errorOf(Future<Object?> call) async {
  try {
    await call;
  } on CoachApiException catch (e) {
    return e.error;
  }
  fail('did not throw');
}

void main() {
  late FakeCoachLinks links;
  late FakeCoachPrograms programs;
  late FakeCoachTemplates templates;
  late FakeSyncRemote remote;
  late String? caller;
  late FakeCoachApi api;

  setUp(() {
    links = FakeCoachLinks()
      ..put(CoachLink(id: 'coach1_client1', coachUid: 'coach1', clientUid: 'client1', active: true, shareBody: false, createdAt: DateTime(2020)));
    programs = FakeCoachPrograms();
    templates = FakeCoachTemplates();
    remote = FakeSyncRemote()
      ..seedHead('client1', {
        'lastWriteAt': 1,
        'consent': {'cloudAt': 1, 'version': 1},
      });
    caller = 'coach1';
    api = FakeCoachApi(
      links: links,
      profiles: FakePublicProfiles(),
      uid: () => caller,
      programs: programs,
      templates: templates,
      remote: remote,
    );
  });

  Future<AcceptedProgram> sendAndAccept(CoachProgramPayload p) async {
    caller = 'coach1';
    final id = await api.sendProgram('client1', p);
    caller = 'client1';
    return api.acceptProgram(id, folder: 'From Coach');
  }

  test('accept seeds routines and a program for the client as deviceId coach, and moves the head', () async {
    final before = remote.headData('client1')!['lastWriteAt']! as int;
    final r = await sendAndAccept(_program(['Push A', 'Pull A']));
    expect(r.added, ['Push A', 'Pull A']);
    expect(r.updated, isEmpty);

    final routines = remote.docs('client1', 'routines').values.toList()..sort((a, b) => (a['position']! as int).compareTo(b['position']! as int));
    expect(routines.map((d) => d['name']), ['Push A', 'Pull A']);
    for (final d in routines) {
      expect(d['deviceId'], 'coach');
      expect(d['deleted'], false);
      expect(d['programId'], r.programId);
      expect(d['folder'], 'From Coach');
      expect(d['coachLinkId'], 'coach1_client1');
    }
    final items = (routines.first['items']! as List).cast<Map<String, Object?>>();
    expect(items.map((i) => i['exerciseName']), ['Barbell Bench Press', 'Banded Face Pull']);
    expect(items.first['exerciseId'], 'seed-bench-press');
    expect(items.first['targetWeightKg'], 60);
    // The custom exercise was made once, for both days.
    final customs = remote.docs('client1', 'exercises').values.where((d) => d['isCustom'] == true);
    expect(customs.single['name'], 'Banded Face Pull');
    expect(items.last['exerciseId'], remote.docs('client1', 'exercises').keys.single);

    final program = remote.doc('client1', 'programs', r.programId)!;
    expect((program['name'], program['templateId'], program['deviceId']), ('Strength', 'custom:3', 'coach'));
    final head = remote.headData('client1')!;
    expect(head['lastWriteAt'], greaterThan(before));
    expect(head['lastWriteDevice'], 'coach');
    expect((head['consent']! as Map)['cloudAt'], 1);
    expect(programs[api.accepted.single]!.status, PendingStatus.accepted);
    expect(programs[api.accepted.single]!.acceptedAt, isNotNull);
  });

  test("a second accept tombstones the first version's routines", () async {
    final first = await sendAndAccept(_program(['Push A', 'Pull A']));
    final second = await sendAndAccept(_program(['Push A', 'Legs']));
    expect(second.updated, ['Push A']);
    expect(second.added, ['Legs']);
    expect(programs[api.accepted.last]!.update, isTrue);

    final routines = remote.docs('client1', 'routines').values;
    final live = routines.where((d) => d['deleted'] == false).toList();
    expect(live.map((d) => d['name']).toSet(), {'Push A', 'Legs'});
    expect(live.every((d) => d['programId'] == second.programId), isTrue);
    final dead = routines.where((d) => d['deleted'] == true).toList();
    expect(dead, hasLength(2));
    for (final d in dead) {
      expect(d['deviceId'], 'coach');
      expect(d.keys.toSet(), {'updatedAt', 'serverUpdatedAt', 'deviceId', 'deleted'});
    }
    expect(remote.doc('client1', 'programs', first.programId)!['deleted'], true);
  });

  test('accepting a replaced send → programReplaced', () async {
    final old = await api.sendProgram('client1', _program(['A']));
    await api.sendProgram('client1', _program(['B']));
    expect(programs[old]!.status, PendingStatus.replaced);
    caller = 'client1';
    expect(await errorOf(api.acceptProgram(old, folder: 'F')), CoachApiError.programReplaced);
  });

  test('accepting twice returns the first answer and writes nothing more', () async {
    caller = 'coach1';
    final id = await api.sendProgram('client1', _program(['A']));
    caller = 'client1';
    final a = await api.acceptProgram(id, folder: 'F');
    final writes = remote.writes;
    final b = await api.acceptProgram(id, folder: 'F');
    expect(b.programId, a.programId);
    expect(remote.writes, writes);
  });

  test("send mirrors the server's checks", () async {
    expect(await errorOf(api.sendProgram('client2', _program(['A']))), CoachApiError.notLinked);
    expect(await errorOf(api.sendProgram('client1', _program([]))), CoachApiError.invalidProgram);
    expect(await errorOf(api.sendProgram('client1', _program([for (var i = 0; i < 29; i++) 'D$i']))),
        CoachApiError.invalidProgram);
    api.backupOff.add('client1');
    expect(await errorOf(api.sendProgram('client1', _program(['A']))), CoachApiError.backupOff);
    api.backupOff.clear();
    remote.seedHead('client1', {'lastWriteAt': 1});
    expect(await errorOf(api.sendProgram('client1', _program(['A']))), CoachApiError.backupOff);
    caller = null;
    expect(await errorOf(api.sendProgram('client1', _program(['A']))), CoachApiError.signedOut);
    api.offline = true;
    caller = 'coach1';
    expect(await errorOf(api.sendProgram('client1', _program(['A']))), CoachApiError.offline);
    expect(api.sent, isEmpty);
  });

  test('accept: not yours or no longer linked is programGone; backup off is backupOffSelf', () async {
    caller = 'coach1';
    final id = await api.sendProgram('client1', _program(['A']));
    expect(await errorOf(api.acceptProgram(id, folder: 'F')), CoachApiError.programGone, reason: 'the coach is not the client');
    caller = 'client1';
    expect(await errorOf(api.acceptProgram('nope', folder: 'F')), CoachApiError.programGone);
    remote.seedHead('client1', {'lastWriteAt': 1});
    expect(await errorOf(api.acceptProgram(id, folder: 'F')), CoachApiError.backupOffSelf);
    remote.seedHead('client1', {'lastWriteAt': 1, 'consent': {'cloudAt': 1, 'version': 1}});
    await api.end('coach1_client1');
    expect(await errorOf(api.acceptProgram(id, folder: 'F')), CoachApiError.programGone);
  });

  test('latestSent follows the link and pendingFor lists only pending sends', () async {
    final id = await api.sendProgram('client1', _program(['A']));
    expect((await programs.latestSent('client1', 'coach1_client1').first)?.id, id);
    expect(await programs.latestSent('client1', 'other_client1').first, isNull);
    expect((await programs.pendingFor('client1').first).map((p) => p.id), [id]);
    caller = 'client1';
    await api.acceptProgram(id, folder: 'F');
    expect(await programs.pendingFor('client1').first, isEmpty);
    expect((await programs.latestSent('client1', 'coach1_client1').first)?.status, PendingStatus.accepted);
  });

  test("send and templates need a coach (requireCoach); delete removes only the caller's template", () async {
    final id = await api.saveTemplate(_program(['A']));
    caller = 'coach2';
    await api.deleteTemplate(id);
    expect(templates[id], isNotNull, reason: "another coach's template is not theirs to delete");
    caller = 'coach1';
    api.isCoach = false;
    expect(await errorOf(api.sendProgram('client1', _program(['A']))), CoachApiError.notAllowed);
    expect(await errorOf(api.saveTemplate(_program(['A']))), CoachApiError.notAllowed);
    expect(await errorOf(api.deleteTemplate(id)), CoachApiError.notAllowed);
    expect(templates[id], isNotNull);
    expect(api.sent, isEmpty);
  });

  test('templates: save, overwrite, the 100 limit, delete', () async {
    final id = await api.saveTemplate(_program(['A']));
    expect(templates[id]!.program.days.single.name, 'A');
    expect(await api.saveTemplate(_program(['B']), id: id), id);
    expect(templates[id]!.program.days.single.name, 'B');
    expect(api.savedTemplates, hasLength(2));
    for (var i = 0; i < 99; i++) {
      await api.saveTemplate(_program(['A']));
    }
    expect(await errorOf(api.saveTemplate(_program(['A']))), CoachApiError.tooManyTemplates);
    await api.saveTemplate(_program(['C']), id: id);
    await api.deleteTemplate(id);
    expect(templates[id], isNull);
    await api.saveTemplate(_program(['A']));
    expect(await templates.of('coach1').first, hasLength(100));
  });
}
