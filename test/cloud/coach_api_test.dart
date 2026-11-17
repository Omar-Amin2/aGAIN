import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:workout_tracker/models/checkin.dart';
import 'package:workout_tracker/models/coach_program.dart';
import 'package:workout_tracker/models/exercise.dart';
import 'package:workout_tracker/models/routine.dart';
import 'package:workout_tracker/models/routine_exercise.dart';
import 'package:workout_tracker/services/cloud/auth_service.dart';
import 'package:workout_tracker/services/cloud/coach_api.dart';

CoachApi apiOn(MockClient client, {Future<String?> Function()? idToken}) =>
    CoachApi(client: client, idToken: idToken ?? () async => 'tok');

http.Response json(Object body, int status) =>
    http.Response(jsonEncode(body), status, headers: {'content-type': 'application/json'});

Future<CoachApiError> errorOf(Future<Object?> call) async {
  try {
    await call;
  } on CoachApiException catch (e) {
    return e.error;
  }
  fail('did not throw');
}

void main() {
  group('routes', () {
    test('createInvite posts with the bearer token and parses the answer', () async {
      late http.Request seen;
      final api = apiOn(MockClient((req) async {
        seen = req;
        return json({'code': 'K7Q2-MPX4', 'link': 'https://againgym.web.app/c/K7Q2MPX4', 'expiresAt': 1800000000000}, 201);
      }));
      final invite = await api.createInvite();
      expect(seen.method, 'POST');
      expect(seen.url.toString(), 'https://againgym.web.app/api/coach/invites');
      expect(seen.headers['authorization'], 'Bearer tok');
      expect(invite.code, 'K7Q2-MPX4');
      expect(invite.link, Uri.parse('https://againgym.web.app/c/K7Q2MPX4'));
      expect(invite.expiresAt, DateTime.fromMillisecondsSinceEpoch(1800000000000));
    });

    test('preview sends the code and decodes the avatar', () async {
      late http.Request seen;
      final api = apiOn(MockClient((req) async {
        seen = req;
        return json({
          'coach': {'uid': 'c1', 'name': 'Sam', 'bio': 'Hi', 'gym': 'Iron', 'avatarJpeg': base64Encode([1, 2, 3])}
        }, 200);
      }));
      final p = await api.preview('K7Q2-MPX4');
      expect(seen.url.path, '/api/coach/invites/preview');
      expect(seen.headers['authorization'], 'Bearer tok');
      expect(jsonDecode(seen.body), {'code': 'K7Q2-MPX4'});
      expect((p.uid, p.name, p.bio, p.gym), ('c1', 'Sam', 'Hi', 'Iron'));
      expect(p.avatarJpeg, Uint8List.fromList([1, 2, 3]));
    });

    test('preview without the optional fields', () async {
      final api = apiOn(MockClient((_) async => json({'coach': {'uid': 'c1', 'name': 'Sam'}}, 200)));
      final p = await api.preview('K7Q2-MPX4');
      expect((p.bio, p.gym, p.avatarJpeg), (null, null, null));
    });

    test('accept returns the link id', () async {
      late http.Request seen;
      final api = apiOn(MockClient((req) async {
        seen = req;
        return json({'linkId': 'c1_u1'}, 201);
      }));
      expect(await api.accept('K7Q2-MPX4', body: true), 'c1_u1');
      expect(seen.url.path, '/api/coach/links/accept');
      expect(seen.headers['authorization'], 'Bearer tok');
      expect(jsonDecode(seen.body), {'code': 'K7Q2-MPX4', 'body': true});
    });

    test('end posts to the link', () async {
      late http.Request seen;
      final api = apiOn(MockClient((req) async {
        seen = req;
        return json({}, 200);
      }));
      await api.end('c1_u1');
      expect(seen.method, 'POST');
      expect(seen.url.path, '/api/coach/links/c1_u1/end');
      expect(seen.headers['authorization'], 'Bearer tok');
    });
  });

  group('notify', () {
    test('setNotify posts {prs:true} and parses the answer', () async {
      late http.Request seen;
      final api = apiOn(MockClient((req) async {
        seen = req;
        return json({'notifyWorkouts': false, 'notifyPRs': true}, 200);
      }));
      final r = await api.setNotify('c1_u1', prs: true);
      expect(seen.method, 'POST');
      expect(seen.url.path, '/api/coach/links/c1_u1/notify');
      expect(jsonDecode(seen.body), {'prs': true});
      expect(r, (workouts: false, prs: true));
    });

    test('both switches are sent when both are given', () async {
      late http.Request seen;
      final api = apiOn(MockClient((req) async {
        seen = req;
        return json({'notifyWorkouts': true, 'notifyPRs': false}, 200);
      }));
      await api.setNotify('c1_u1', workouts: true, prs: false);
      expect(jsonDecode(seen.body), {'workouts': true, 'prs': false});
    });

    test('codes map, and an answer of the wrong shape is server', () async {
      Future<Object?> call(MockClient c) => apiOn(c).setNotify('c1_u1', workouts: true);
      expect(await errorOf(call(MockClient((_) async => json({'error': 'notYourLink'}, 403)))), CoachApiError.notYourLink);
      expect(await errorOf(call(MockClient((_) async => json({'error': 'notLinked'}, 403)))), CoachApiError.notLinked);
      expect(await errorOf(call(MockClient((_) async => json({'error': 'notFound'}, 404)))), CoachApiError.notYourLink);
      expect(await errorOf(call(MockClient((_) async => json({'error': 'badRequest'}, 400)))), CoachApiError.server);
      expect(await errorOf(call(MockClient((_) async => json({'workouts': true}, 200)))), CoachApiError.server);
      expect(await errorOf(call(MockClient((_) async => throw http.ClientException('x')))), CoachApiError.offline);
    });
  });

  group('errors', () {
    const codes = {
      'signedOut': (401, CoachApiError.signedOut),
      'notAllowed': (403, CoachApiError.notAllowed),
      'invalidCode': (404, CoachApiError.invalidCode),
      'expired': (410, CoachApiError.expired),
      'used': (410, CoachApiError.used),
      'ownCode': (400, CoachApiError.ownCode),
      'alreadyCoached': (409, CoachApiError.alreadyCoached),
      'coachFull': (409, CoachApiError.coachFull),
      'tooManyInvites': (409, CoachApiError.tooManyInvites),
      'notYourLink': (403, CoachApiError.notYourLink),
      'badRequest': (400, CoachApiError.server),
      'notFound': (404, CoachApiError.server),
      'internal': (500, CoachApiError.server),
      'somethingNew': (418, CoachApiError.server),
    };
    for (final e in codes.entries) {
      test('${e.key} maps to ${e.value.$2.name}', () async {
        final api = apiOn(MockClient((_) async => json({'error': e.key}, e.value.$1)));
        expect(await errorOf(api.accept('K7Q2-MPX4', body: false)), e.value.$2);
      });
    }

    test('notFound from end is notYourLink', () async {
      final api = apiOn(MockClient((_) async => json({'error': 'notFound'}, 404)));
      expect(await errorOf(api.end('x')), CoachApiError.notYourLink);
    });

    test('a body that is not JSON is server', () async {
      final api = apiOn(MockClient((_) async => http.Response('<html>', 502)));
      expect(await errorOf(api.createInvite()), CoachApiError.server);
    });

    test('a success body of the wrong shape is server', () async {
      final api = apiOn(MockClient((_) async => json({'nope': 1}, 200)));
      expect(await errorOf(api.createInvite()), CoachApiError.server);
    });

    test('no token is signedOut without a request', () async {
      final api = apiOn(MockClient((_) async => fail('no call')), idToken: () async => null);
      expect(await errorOf(api.createInvite()), CoachApiError.signedOut);
    });

    test('a 401 without one of our codes is signedOut', () async {
      expect(await errorOf(apiOn(MockClient((_) async => http.Response('nope', 401))).createInvite()),
          CoachApiError.signedOut);
    });

    test('a failing token lookup maps by cause, without a request', () async {
      final noCall = MockClient((_) async => fail('no call'));
      Future<CoachApiError> with_(Object e) =>
          errorOf(apiOn(noCall, idToken: () async => throw e).createInvite());
      expect(await with_(const AuthFailure(AuthErrorCode.network)), CoachApiError.offline);
      expect(await with_(const AuthFailure(AuthErrorCode.cancelled)), CoachApiError.signedOut);
      expect(await with_(const SocketException('x')), CoachApiError.offline);
      expect(await with_(TimeoutException('x')), CoachApiError.offline);
      expect(await with_(StateError('x')), CoachApiError.server);
    });

    test('socket and client failures are offline', () async {
      expect(await errorOf(apiOn(MockClient((_) async => throw const SocketException('x'))).createInvite()),
          CoachApiError.offline);
      expect(await errorOf(apiOn(MockClient((_) async => throw http.ClientException('x'))).end('a')),
          CoachApiError.offline);
    });

    test('no answer within 15 s is offline', () {
      fakeAsync((async) {
        final api = apiOn(MockClient((_) => Completer<http.Response>().future));
        CoachApiError? got;
        errorOf(api.createInvite()).then((e) => got = e);
        async.elapse(const Duration(seconds: 14));
        expect(got, isNull);
        async.elapse(const Duration(seconds: 2));
        expect(got, CoachApiError.offline);
      });
    });

    test('a token lookup that never answers is offline within 15 s', () {
      fakeAsync((async) {
        final api = apiOn(MockClient((_) async => fail('no call')), idToken: () => Completer<String?>().future);
        CoachApiError? got;
        errorOf(api.createInvite()).then((e) => got = e);
        async.elapse(const Duration(seconds: 14));
        expect(got, isNull);
        async.elapse(const Duration(seconds: 2));
        expect(got, CoachApiError.offline);
      });
    });
  });

  group('codeFrom', () {
    test('accepted forms', () {
      expect(CoachApi.codeFrom('K7Q2-MPX4'), 'K7Q2MPX4');
      expect(CoachApi.codeFrom('K7Q2MPX4'), 'K7Q2MPX4');
      expect(CoachApi.codeFrom('k7q2-mpx4'), 'K7Q2MPX4');
      expect(CoachApi.codeFrom('https://againgym.web.app/c/K7Q2MPX4'), 'K7Q2MPX4');
      expect(CoachApi.codeFrom('https://againgym.web.app/c/k7q2mpx4'), 'K7Q2MPX4');
      expect(CoachApi.codeFrom('  https://againgym.web.app/c/K7Q2MPX4/ \n'), 'K7Q2MPX4');
      expect(CoachApi.codeFrom(' K7Q2-MPX4 '), 'K7Q2MPX4');
    });

    test('everything else is null', () {
      for (final s in [
        'https://example.com/c/K7Q2MPX4',
        'http://againgym.web.app/c/K7Q2MPX4',
        'https://againgym.web.app/x/K7Q2MPX4',
        'https://againgym.web.app/c/K7Q2MPX',
        'https://againgym.web.app/c/K7Q2MPX4X',
        'hello',
        '',
        'K7Q2-MPX',
        'K7Q2-MPX0', // 0 is not in the alphabet
        'K7Q2-MPXO',
        'K7Q2-MPXI',
      ]) {
        expect(CoachApi.codeFrom(s), isNull, reason: s);
      }
    });
  });

  group('programs and templates', () {
    final program = CoachProgramPayload.fromRoutines(
      name: 'Strength',
      daysPerWeek: 3,
      library: {
        'seed-bench-press': const Exercise(
          id: 'seed-bench-press',
          name: 'Barbell Bench Press',
          muscleGroup: 'Chest',
          equipmentType: 'Barbell',
        ),
      },
      days: [
        (
          Routine(id: 'r1', name: 'Push A', createdAt: DateTime(2026)),
          [
            const RoutineExercise(
              id: 'i1',
              routineId: 'r1',
              exerciseId: 'seed-bench-press',
              targetSets: 3,
              targetReps: 8,
              targetWeight: 60,
              orderInRoutine: 0,
            ),
          ],
        ),
      ],
    );

    test('sendProgram posts /api/coach/clients/c1/programs with the payload and returns the id', () async {
      late http.Request seen;
      final api = apiOn(MockClient((req) async {
        seen = req;
        return json({'id': 'send-1'}, 201);
      }));
      expect(await api.sendProgram('c1', program), 'send-1');
      expect(seen.method, 'POST');
      expect(seen.url.path, '/api/coach/clients/c1/programs');
      expect(seen.headers['authorization'], 'Bearer tok');
      expect(jsonDecode(seen.body), jsonDecode(jsonEncode(program.toJson())));
    });

    test('acceptProgram posts {folder} and parses updated/added', () async {
      late http.Request seen;
      final api = apiOn(MockClient((req) async {
        seen = req;
        return json({'programId': 'p1', 'updated': ['Push A'], 'added': ['Pull A']}, 200);
      }));
      final r = await api.acceptProgram('send-1', folder: 'From Coach Karim');
      expect(seen.url.path, '/api/coach/programs/send-1/accept');
      expect(jsonDecode(seen.body), {'folder': 'From Coach Karim'});
      expect(r.programId, 'p1');
      expect(r.updated, ['Push A']);
      expect(r.added, ['Pull A']);
    });

    test('saveTemplate posts the payload with the id when given, deleteTemplate posts its delete', () async {
      final seen = <http.Request>[];
      final api = apiOn(MockClient((req) async {
        seen.add(req);
        return req.url.path.endsWith('/delete') ? json({}, 200) : json({'id': 't1'}, 201);
      }));
      expect(await api.saveTemplate(program), 't1');
      expect((jsonDecode(seen.last.body) as Map).containsKey('id'), isFalse);
      expect(await api.saveTemplate(program, id: 't1'), 't1');
      expect((jsonDecode(seen.last.body) as Map)['id'], 't1');
      expect(seen.last.url.path, '/api/coach/templates');
      await api.deleteTemplate('t1');
      expect(seen.last.url.path, '/api/coach/templates/t1/delete');
    });

    Future<CoachApiError> failing(String code, int status, Future<Object?> Function(CoachApi) call) =>
        errorOf(call(apiOn(MockClient((_) async => json({'error': code}, status)))));

    test('send and template codes map', () async {
      Future<Object?> send(CoachApi a) => a.sendProgram('c1', program);
      expect(await failing('notLinked', 403, send), CoachApiError.notLinked);
      expect(await failing('backupOff', 409, send), CoachApiError.backupOff);
      expect(await failing('invalidProgram', 400, send), CoachApiError.invalidProgram);
      expect(await failing('tooManyTemplates', 409, (a) => a.saveTemplate(program)), CoachApiError.tooManyTemplates);
      expect(await failing('internal', 500, send), CoachApiError.server);
    });

    test('on accept: replaced is programReplaced, notFound and notLinked are programGone, backupOff is backupOffSelf',
        () async {
      Future<Object?> accept(CoachApi a) => a.acceptProgram('s1', folder: 'F');
      expect(await failing('replaced', 410, accept), CoachApiError.programReplaced);
      expect(await failing('notFound', 404, accept), CoachApiError.programGone);
      expect(await failing('notLinked', 403, accept), CoachApiError.programGone);
      expect(await failing('backupOff', 409, accept), CoachApiError.backupOffSelf);
      expect(await failing('invalidProgram', 400, accept), CoachApiError.invalidProgram);
    });

    test('a timeout is offline', () {
      fakeAsync((async) {
        final api = apiOn(MockClient((_) => Completer<http.Response>().future));
        CoachApiError? got;
        errorOf(api.sendProgram('c1', program)).then((e) => got = e);
        async.elapse(CoachApi.timeout + const Duration(seconds: 1));
        async.flushMicrotasks();
        expect(got, CoachApiError.offline);
      });
    });
  });

  group('requestCheckin', () {
    late http.Request seen;
    CoachApi answering(Object body, [int status = 201]) => apiOn(MockClient((req) async {
      seen = req;
      return json(body, status);
    }));

    test('posts {parts:[photos,weight], now:true} and answers the id', () async {
      final api = answering({'id': 'r1', 'repeat': null});
      final r = await api.requestCheckin('u1', parts: {CheckinPart.weight, CheckinPart.photos}, now: true);
      expect(seen.url.path, '/api/coach/clients/u1/checkins');
      expect(seen.headers['authorization'], 'Bearer tok');
      expect(jsonDecode(seen.body), {'parts': ['photos', 'weight'], 'now': true});
      expect((r.id, r.repeat), ('r1', null));
    });

    test('a repeat posts the weekday, minute and zone, and parses what is stored', () async {
      final api = answering({
        'id': null,
        'repeat': {'parts': ['photos'], 'weekday': 5, 'minute': 1080, 'tz': 'Africa/Cairo', 'nextAt': 1800000000000},
      });
      final r = await api.requestCheckin(
        'u1',
        parts: {CheckinPart.photos},
        repeat: (weekday: 5, minute: 1080, tz: 'Africa/Cairo'),
      );
      expect(jsonDecode(seen.body), {
        'parts': ['photos'],
        'repeat': {'weekday': 5, 'minute': 1080, 'tz': 'Africa/Cairo'},
      });
      expect(r.id, isNull);
      expect(r.repeat?.weekday, 5);
      expect(r.repeat?.tz, 'Africa/Cairo');
      expect(r.repeat?.nextAt, DateTime.fromMillisecondsSinceEpoch(1800000000000));
    });

    test('stopRepeat posts exactly {repeat:null}', () async {
      final api = answering({'id': null, 'repeat': null});
      final r = await api.requestCheckin('u1', stopRepeat: true);
      expect(jsonDecode(seen.body), {'repeat': null});
      expect((r.id, r.repeat), (null, null));
    });

    test('a call that asks for nothing sensible throws before any call', () async {
      var calls = 0;
      final api = apiOn(MockClient((_) async {
        calls++;
        return json({}, 201);
      }));
      expect(() => api.requestCheckin('u1', now: true), throwsArgumentError);
      expect(
        () => api.requestCheckin('u1', repeat: (weekday: 1, minute: 0, tz: 'UTC')),
        throwsArgumentError,
        reason: 'no parts',
      );
      expect(() => api.requestCheckin('u1', parts: {CheckinPart.note}), throwsArgumentError, reason: 'neither');
      expect(() => api.requestCheckin('u1', parts: {CheckinPart.note}, now: true, stopRepeat: true), throwsArgumentError);
      expect(calls, 0);
    });

    test('an answer without what was asked for is a server error', () async {
      expect(
        await errorOf(answering({'id': null, 'repeat': null}).requestCheckin('u1', parts: {CheckinPart.note}, now: true)),
        CoachApiError.server,
      );
    });

    test('429 tooManyCheckins maps; notLinked and offline too', () async {
      Future<CoachApiError> failing(String code, int status) => errorOf(
        apiOn(MockClient((_) async => json({'error': code}, status)))
            .requestCheckin('u1', parts: {CheckinPart.note}, now: true),
      );
      expect(await failing('tooManyCheckins', 429), CoachApiError.tooManyCheckins);
      expect(await failing('notLinked', 403), CoachApiError.notLinked);
      expect(await failing('badRequest', 400), CoachApiError.server);
    });
  });

  group('importPlan (coach-4 T12)', () {
    final pdf = Uint8List.fromList(utf8.encode('%PDF-1.7 a plan'));
    Map<String, Object?> day(String name, String exercise) => {
      'format': 'workout_tracker_routine',
      'version': 2,
      'name': name,
      'weights': true,
      'exercises': [
        {'name': exercise, 'muscle_group': 'Chest', 'equipment': 'Barbell', 'sets': 3, 'reps': 8, 'reps_max': 12, 'rest_seconds': 120},
      ],
    };

    test('importPlan posts the base64 PDF and parses days with SharedRoutine.fromJson', () async {
      late http.Request seen;
      final api = apiOn(MockClient((req) async {
        seen = req;
        return json({
          'program': {'name': 'Push Pull', 'daysPerWeek': 2, 'days': [day('Push', 'Barbell Bench Press'), day('Pull', 'Lat Pulldown')]},
          'used': 3,
          'allowance': 100,
        }, 200);
      }));
      final plan = await api.importPlan(pdf);
      expect(seen.method, 'POST');
      expect(seen.url.path, '/api/coach/import');
      expect(seen.headers['authorization'], 'Bearer tok');
      expect(jsonDecode(seen.body), {'pdf': base64Encode(pdf)});
      expect((plan.name, plan.daysPerWeek, plan.used, plan.allowance), ('Push Pull', 2, 3, 100));
      expect(plan.days.map((d) => d.name), ['Push', 'Pull']);
      final bench = plan.days.first.exercises.single;
      expect((bench.name, bench.sets, bench.reps, bench.repsMax, bench.restSeconds), ('Barbell Bench Press', 3, 8, 12, 120));

      // Kept while pending: the same plan back from its JSON.
      final again = ImportedPlan.fromJson(jsonDecode(jsonEncode(plan.toJson())) as Map<String, Object?>);
      expect((again.name, again.daysPerWeek, again.used, again.allowance), ('Push Pull', 2, 3, 100));
      expect(again.days.map((d) => d.toJson()), plan.days.map((d) => d.toJson()));
    });

    test('an answer without days or counts is a server error', () async {
      Future<CoachApiError> answering(Map<String, Object?> body) =>
          errorOf(apiOn(MockClient((_) async => json(body, 200))).importPlan(pdf));
      expect(await answering({'program': {'name': 'X', 'daysPerWeek': null, 'days': []}, 'used': 1, 'allowance': 100}),
          CoachApiError.server);
      expect(await answering({'program': {'name': 'X', 'days': [day('A', 'Squat')]}}), CoachApiError.server);
      expect(await answering({'program': {'name': 'X', 'days': [{'name': 'A'}]}, 'used': 1, 'allowance': 100}),
          CoachApiError.server);
    });

    test('each error code maps', () async {
      Future<CoachApiError> failing(String code, int status) =>
          errorOf(apiOn(MockClient((_) async => json({'error': code}, status))).importPlan(pdf));
      expect(await failing('notAPdf', 400), CoachApiError.notAPdf);
      expect(await failing('pdfTooLarge', 413), CoachApiError.pdfTooLarge);
      expect(await failing('tooManyPages', 400), CoachApiError.tooManyPages);
      expect(await failing('importsUsedUp', 429), CoachApiError.importsUsedUp);
      expect(await failing('importTimedOut', 504), CoachApiError.importTimedOut);
      expect(await failing('importFailed', 502), CoachApiError.importFailed);
      expect(await failing('notAPlan', 422), CoachApiError.notAPlan);
      expect(await failing('importOff', 503), CoachApiError.server);
      expect(await failing('notAllowed', 403), CoachApiError.notAllowed);
    });

    test('importTimeoutFor(0) is 65 s and importTimeoutFor(18 MiB) is 137 s', () {
      expect(CoachApi.importTimeoutFor(0), const Duration(seconds: 65));
      expect(CoachApi.importTimeoutFor(18 * 1024 * 1024), const Duration(seconds: 137));
      expect(CoachApi.importTimeoutFor(256 * 1024), const Duration(seconds: 66));
    });

    test('silence past importTimeoutFor → offline', () {
      fakeAsync((async) {
        final api = apiOn(MockClient((_) => Completer<http.Response>().future));
        final wait = CoachApi.importTimeoutFor(base64Encode(pdf).length);
        CoachApiError? got;
        errorOf(api.importPlan(pdf)).then((e) => got = e);
        async.elapse(wait - const Duration(seconds: 1));
        expect(got, isNull, reason: 'past the 15 s of the other calls, still waiting');
        async.elapse(const Duration(seconds: 2));
        expect(got, CoachApiError.offline);
      });
    });
  });
}
