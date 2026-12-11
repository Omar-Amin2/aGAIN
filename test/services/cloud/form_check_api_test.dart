import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:workout_tracker/models/exercise.dart';
import 'package:workout_tracker/services/cloud/auth_service.dart';
import 'package:workout_tracker/services/cloud/form_check_api.dart';

const _squat = Exercise(
  id: 'seed-back-squat',
  name: 'Barbell Squat',
  muscleGroup: MuscleGroups.legs,
  equipmentType: 'Barbell',
  primaryMuscles: ['quadriceps', 'glutes'],
  instructions: ['Sit between your heels.'],
);

FormCheckApi _api(MockClient client, {Future<String?> Function()? idToken}) =>
    FormCheckApi(client: client, idToken: idToken ?? () async => 'tok1');

Future<FormCheckApiError> _errorOf(Future<Object?> call) async {
  try {
    await call;
  } on FormCheckApiException catch (e) {
    return e.error;
  }
  fail('expected FormCheckApiException');
}

void main() {
  test('checkForm posts MP4 base64, exercise context, and bearer token and parses critique + usage', () async {
    late http.Request seen;
    final api = _api(MockClient((req) async {
      seen = req;
      return http.Response(
        jsonEncode({
          'critique': {
            'cameraAngle': 'side',
            'angleNote': '',
            'score': 9,
            'summary': 'Clean squat.',
            'topFix': '',
            'checkpoints': [
              {'name': 'Depth', 'status': 'good', 'timestampSec': 2.0, 'note': 'Below parallel.'},
            ],
          },
          'usage': {'remainingToday': 49, 'remainingMonth': 299},
        }),
        200,
      );
    }));

    final bytes = Uint8List.fromList([1, 2, 3, 4]);
    final critique = await api.checkForm(
      videoBytes: bytes,
      durationSec: 10.5,
      exercise: _squat,
      locale: 'en',
    );

    expect(seen.method, 'POST');
    expect(seen.url.toString(), 'https://againgym.web.app/api/form/check');
    expect(seen.headers['authorization'], 'Bearer tok1');
    final body = jsonDecode(seen.body) as Map<String, Object?>;
    expect(body['video'], base64Encode(bytes));
    expect(body['durationSec'], 10.5);
    expect(body['exerciseName'], 'Barbell Squat');
    expect(body['equipmentType'], 'Barbell');
    expect(body['primaryMuscles'], ['quadriceps', 'glutes']);
    expect(body['instructions'], ['Sit between your heels.']);
    expect(body['cues'], isA<List<Object?>>());
    expect((body['cues'] as List<Object?>), isNotEmpty);
    expect(body['locale'], 'en');

    expect(critique.score, 9);
    expect(critique.checkpoints.single.timestampSec, 2.0);
    expect(critique.remainingToday, 49);
    expect(critique.remainingMonth, 299);
  });

  test('checkForm supports cancelling an in-flight request', () async {
    final cancelToken = FormCheckCancelToken();
    final api = _api(MockClient((_) => Completer<http.Response>().future));
    final future = api.checkForm(
      videoBytes: Uint8List(4),
      durationSec: 5,
      exercise: _squat,
      locale: 'en',
      cancelToken: cancelToken,
    );
    cancelToken.cancel();
    expect(await _errorOf(future), FormCheckApiError.cancelled);
  });

  test('checkForm maps signedOut, offline, and server error codes', () async {
    final noToken = _api(MockClient((_) async => http.Response('{}', 200)), idToken: () async => null);
    expect(
      await _errorOf(noToken.checkForm(videoBytes: Uint8List(4), durationSec: 5, exercise: _squat, locale: 'en')),
      FormCheckApiError.signedOut,
    );

    final netToken = _api(
      MockClient((_) async => http.Response('{}', 200)),
      idToken: () async => throw const AuthFailure(AuthErrorCode.network),
    );
    expect(
      await _errorOf(netToken.checkForm(videoBytes: Uint8List(4), durationSec: 5, exercise: _squat, locale: 'en')),
      FormCheckApiError.offline,
    );

    final offline = _api(MockClient((_) async => throw const SocketException('down')));
    expect(
      await _errorOf(offline.checkForm(videoBytes: Uint8List(4), durationSec: 5, exercise: _squat, locale: 'en')),
      FormCheckApiError.offline,
    );

    final timedOut = _api(MockClient((_) async => throw TimeoutException('slow')));
    expect(
      await _errorOf(timedOut.checkForm(videoBytes: Uint8List(4), durationSec: 5, exercise: _squat, locale: 'en')),
      FormCheckApiError.offline,
    );

    const cases = {
      'signedOut': (401, FormCheckApiError.signedOut),
      'notAVideo': (400, FormCheckApiError.notAVideo),
      'videoTooLarge': (413, FormCheckApiError.videoTooLarge),
      'videoTooLong': (400, FormCheckApiError.videoTooLong),
      'formCheckOff': (503, FormCheckApiError.formCheckOff),
      'wrongExercise': (422, FormCheckApiError.wrongExercise),
      'formCheckRefused': (422, FormCheckApiError.refused),
      'formCheckTimedOut': (504, FormCheckApiError.timedOut),
      'dailyLimitReached': (429, FormCheckApiError.dailyLimitReached),
      'monthlyLimitReached': (429, FormCheckApiError.monthlyLimitReached),
      'formCheckFailed': (502, FormCheckApiError.server),
    };
    for (final entry in cases.entries) {
      final api = _api(MockClient((_) async => http.Response(jsonEncode({'error': entry.key}), entry.value.$1)));
      expect(
        await _errorOf(api.checkForm(videoBytes: Uint8List(4), durationSec: 5, exercise: _squat, locale: 'en')),
        entry.value.$2,
        reason: entry.key,
      );
    }
  });
}
