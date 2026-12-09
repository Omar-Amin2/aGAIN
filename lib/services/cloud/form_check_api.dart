import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import '../../data/form_cues.dart';
import '../../models/exercise.dart';
import '../../models/form_check.dart';
import 'auth_service.dart';
import 'mcp_pairing.dart';

enum FormCheckApiError {
  signedOut,
  offline,
  cancelled,
  notAVideo,
  videoTooLarge,
  videoTooLong,
  formCheckOff,
  wrongExercise,
  refused,
  timedOut,
  dailyLimitReached,
  monthlyLimitReached,
  server,
}

class FormCheckApiException implements Exception {
  const FormCheckApiException(this.error);
  final FormCheckApiError error;

  @override
  String toString() => 'FormCheckApiException(${error.name})';
}

/// Allows an in-flight [FormCheckApi.checkForm] call to be cancelled cleanly.
class FormCheckCancelToken {
  bool _cancelled = false;
  final Completer<void> _completer = Completer<void>();

  bool get isCancelled => _cancelled;
  Future<void> get whenCancelled => _completer.future;

  void cancel() {
    if (_cancelled) return;
    _cancelled = true;
    _completer.complete();
  }
}

/// Calls `POST /api/form/check` with the lifter's Firebase ID token.
class FormCheckApi {
  static const defaultOrigin = String.fromEnvironment(
    'FORM_CHECK_ORIGIN',
    defaultValue: McpConnect.origin,
  );

  FormCheckApi({
    http.Client? client,
    this.origin = defaultOrigin,
    required Future<String?> Function() idToken,
    this.runInBackground = true,
  })  : _client = client ?? http.Client(),
        _idToken = idToken;

  final http.Client _client;
  final String origin;
  final Future<String?> Function() _idToken;
  final bool runInBackground;

  static const timeout = Duration(seconds: 65);
  static const _tokenTimeout = Duration(seconds: 15);

  /// Sends [videoBytes] (MP4, <= 12 MB, [durationSec] <= 30) for [exercise]
  /// and returns the structured [FormCritique].
  Future<FormCritique> checkForm({
    required Uint8List videoBytes,
    required double durationSec,
    required Exercise exercise,
    required String locale,
    FormCheckCancelToken? cancelToken,
  }) async {
    if (cancelToken?.isCancelled ?? false) {
      throw const FormCheckApiException(FormCheckApiError.cancelled);
    }

    final String? token;
    try {
      token = await _idToken().timeout(_tokenTimeout);
    } on AuthFailure catch (e) {
      throw FormCheckApiException(
        e.code == AuthErrorCode.network ? FormCheckApiError.offline : FormCheckApiError.signedOut,
      );
    } on SocketException {
      throw const FormCheckApiException(FormCheckApiError.offline);
    } on TimeoutException {
      throw const FormCheckApiException(FormCheckApiError.offline);
    } on Object {
      throw const FormCheckApiException(FormCheckApiError.server);
    }
    if (cancelToken?.isCancelled ?? false) {
      throw const FormCheckApiException(FormCheckApiError.cancelled);
    }
    if (token == null) throw const FormCheckApiException(FormCheckApiError.signedOut);

    final name = exercise.name;
    final equipment = exercise.equipmentType;
    final muscles = List<String>.of(exercise.primaryMuscles);
    final instructions = List<String>.of(exercise.instructions);
    final cues = List<String>.of(FormCues.tipsFor(exercise.id));
    final normalizedLocale = locale == 'ar' ? 'ar' : 'en';

    // Encode multi-megabyte MP4 base64 + JSON off the UI isolate so the spinner never stutters.
    String encode() => jsonEncode({
          'video': base64Encode(videoBytes),
          'durationSec': durationSec,
          'exerciseName': name,
          'equipmentType': equipment,
          'primaryMuscles': muscles,
          'instructions': instructions,
          'cues': cues,
          'locale': normalizedLocale,
        });
    final payload = runInBackground ? await Isolate.run(encode) : encode();
    if (cancelToken?.isCancelled ?? false) {
      throw const FormCheckApiException(FormCheckApiError.cancelled);
    }

    final http.Response res;
    Timer? timer;
    try {
      final postFuture = _client.post(
        Uri.parse('$origin/api/form/check'),
        headers: {
          'authorization': 'Bearer $token',
          'content-type': 'application/json',
        },
        body: payload,
      );
      if (cancelToken == null) {
        res = await postFuture.timeout(timeout);
      } else {
        postFuture.ignore();
        final race = Completer<http.Response?>();
        timer = Timer(timeout, () {
          if (!race.isCompleted) race.completeError(TimeoutException('Form check timed out', timeout));
        });
        unawaited(cancelToken.whenCancelled.then((_) {
          if (!race.isCompleted) race.complete(null);
        }));
        unawaited(postFuture.then(
          (r) {
            if (!race.isCompleted) race.complete(r);
          },
          onError: (Object e, StackTrace st) {
            if (!race.isCompleted) race.completeError(e, st);
          },
        ));
        final winner = await race.future;
        if (winner == null || cancelToken.isCancelled) {
          throw const FormCheckApiException(FormCheckApiError.cancelled);
        }
        res = winner;
      }
    } on FormCheckApiException {
      rethrow;
    } on SocketException {
      throw const FormCheckApiException(FormCheckApiError.offline);
    } on TimeoutException {
      throw const FormCheckApiException(FormCheckApiError.offline);
    } on http.ClientException {
      throw const FormCheckApiException(FormCheckApiError.offline);
    } finally {
      timer?.cancel();
    }

    Map<String, Object?>? body;
    try {
      final decoded = jsonDecode(res.body);
      if (decoded is Map<String, Object?>) body = decoded;
    } on FormatException {
      body = null;
    }

    if (res.statusCode >= 200 && res.statusCode < 300) {
      final critique = body?['critique'];
      if (critique != null) {
        try {
          return FormCritique.fromJson(critique, usage: body?['usage']);
        } on FormatException {
          // Falls through to server error below.
        }
      }
      throw const FormCheckApiException(FormCheckApiError.server);
    }

    final mapped = _errorFor(body?['error']);
    throw FormCheckApiException(
      mapped == FormCheckApiError.server && res.statusCode == 401 ? FormCheckApiError.signedOut : mapped,
    );
  }

  static FormCheckApiError _errorFor(Object? code) => switch (code) {
        'signedOut' => FormCheckApiError.signedOut,
        'notAVideo' => FormCheckApiError.notAVideo,
        'videoTooLarge' => FormCheckApiError.videoTooLarge,
        'videoTooLong' => FormCheckApiError.videoTooLong,
        'formCheckOff' => FormCheckApiError.formCheckOff,
        'wrongExercise' => FormCheckApiError.wrongExercise,
        'formCheckRefused' => FormCheckApiError.refused,
        'formCheckTimedOut' => FormCheckApiError.timedOut,
        'dailyLimitReached' => FormCheckApiError.dailyLimitReached,
        'monthlyLimitReached' => FormCheckApiError.monthlyLimitReached,
        _ => FormCheckApiError.server,
      };
}
