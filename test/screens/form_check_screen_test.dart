import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:path/path.dart' as p;
import 'package:workout_tracker/screens/account_screen.dart';
import 'package:workout_tracker/screens/exercise_detail_screen.dart';
import 'package:workout_tracker/screens/form_check_screen.dart';
import 'package:workout_tracker/screens/main_shell.dart';
import 'package:workout_tracker/services/cloud/form_check_api.dart';
import 'package:workout_tracker/services/form_video_service.dart';

import '../support/fonts.dart';
import '../support/harness.dart';

class _FakeFormVideoService extends FormVideoService {
  _FakeFormVideoService({
    required this.onLibrary,
    this.onCamera,
  });

  final Future<PreparedFormVideo?> Function({void Function(double progress)? onProgress}) onLibrary;
  final Future<PreparedFormVideo?> Function({void Function(double progress)? onProgress})? onCamera;

  @override
  bool get cameraSupported => true;

  @override
  Future<PreparedFormVideo?> pickFromLibrary({void Function(double progress)? onProgress}) =>
      onLibrary(onProgress: onProgress);

  @override
  Future<PreparedFormVideo?> recordVideo({void Function(double progress)? onProgress}) =>
      (onCamera ?? onLibrary)(onProgress: onProgress);
}

void main() {
  setUpAll(loadAppFonts);

  testWidgets('2-step flow: pick & preview clip, filming tips/disclosure, quota pill, and cancelable review',
      (tester) async {
    final tmp = Directory.systemTemp.createTempSync('form_check_test_');
    addTearDown(() {
      if (tmp.existsSync()) tmp.deleteSync(recursive: true);
    });
    final clipFile = File(p.join(tmp.path, 'clip.mp4'))..writeAsBytesSync([0, 0, 0, 0x18, 0x66, 0x74, 0x79, 0x70]);

    final pickCompleter = Completer<PreparedFormVideo?>();
    var apiCompleter = Completer<http.Response>();
    var apiCalls = 0;

    final api = FormCheckApi(
      idToken: () async => 'tok',
      runInBackground: false,
      client: MockClient((_) {
        apiCalls++;
        return apiCompleter.future;
      }),
    );
    final videos = _FakeFormVideoService(onLibrary: ({onProgress}) => pickCompleter.future);

    final app = await pumpApp(
      tester,
      formCheckApi: api,
      formVideos: videos,
      beforeLaunch: (auth, _) {
        auth.addAccount(email: 'u1@example.com', password: 'secret123');
        auth.signInAs('u1@example.com');
      },
    );
    unawaited(openExerciseDetail(
      tester.element(find.byType(MainShell)),
      app.library.find('seed-back-squat')!,
      tab: ExerciseDetailTab.howTo,
    ));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Check my form'));
    await tester.pumpAndSettle();
    expect(find.byType(FormCheckScreen), findsOneWidget);
    expect(find.text('Record video'), findsOneWidget);
    expect(find.text('Pick video from library'), findsOneWidget);
    expect(find.text('Filming tips'), findsOneWidget);
    expect(find.textContaining('Gemini free tier'), findsOneWidget);

    // Step 1: pick video -> only one loading indicator is shown.
    await tester.tap(find.text('Pick video from library'));
    await tester.pump();
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    expect(find.text('Preparing clip…'), findsOneWidget);
    expect(apiCalls, 0);

    pickCompleter.complete(PreparedFormVideo(
      path: clipFile.path,
      bytes: Uint8List.fromList([0, 0, 0, 0x18, 0x66, 0x74, 0x79, 0x70]),
      durationSec: 12,
    ));
    await tester.pumpAndSettle();

    // Clip is ready to preview before AI analysis runs.
    expect(apiCalls, 0);
    expect(find.text('Analyze form'), findsOneWidget);

    // Step 2: start Analyze form, then cancel mid-flight.
    await tester.tap(find.text('Analyze form'));
    await tester.pump();
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    expect(find.text('Reviewing form…'), findsOneWidget);
    expect(find.text('Cancel'), findsOneWidget);

    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(find.text('Analyze form'), findsOneWidget);

    // Retry Analyze form -> renders critique + remaining quota pill.
    apiCompleter = Completer<http.Response>();
    await tester.tap(find.text('Analyze form'));
    await tester.pump();
    apiCompleter.complete(http.Response(
      jsonEncode({
        'critique': {
          'cameraAngle': 'side',
          'angleNote': '',
          'score': 8,
          'summary': 'Controlled descent and strong drive.',
          'topFix': 'Keep your chest up at the bottom.',
          'checkpoints': [
            {'name': 'Depth', 'status': 'good', 'timestampSec': 2.5, 'note': 'Hits parallel.'},
          ],
        },
        'usage': {'remainingToday': 49, 'remainingMonth': 299},
      }),
      200,
    ));
    await tester.pumpAndSettle();

    expect(find.text('49 left today'), findsOneWidget);
    expect(find.text('Form score: 8/10'), findsOneWidget);
    expect(find.text('Side view'), findsOneWidget);
    expect(find.text('Controlled descent and strong drive.'), findsOneWidget);
    expect(find.text('Keep your chest up at the bottom.'), findsOneWidget);
    expect(find.text('Depth'), findsOneWidget);
    expect(find.text('0:03'), findsOneWidget);
  });

  testWidgets('Signed-out prompt links to Account', (tester) async {
    final app = await pumpApp(
      tester,
      formCheckApi: FormCheckApi(idToken: () async => null, runInBackground: false),
      formVideos: _FakeFormVideoService(onLibrary: ({onProgress}) async => null),
    );
    unawaited(FormCheckScreen.open(tester.element(find.byType(MainShell)), app.library.find('seed-back-squat')!));
    await tester.pumpAndSettle();

    expect(find.text('Sign in to analyze your form clips.'), findsOneWidget);
    await tester.tap(find.text('Sign in'));
    await tester.pumpAndSettle();
    expect(find.byType(AccountScreen), findsOneWidget);
  });

  testWidgets('Camera capture and tailored error cards render when signed in', (tester) async {
    final tmp = Directory.systemTemp.createTempSync('form_check_err_');
    addTearDown(() {
      if (tmp.existsSync()) tmp.deleteSync(recursive: true);
    });
    final clipFile = File(p.join(tmp.path, 'clip.mp4'))..writeAsBytesSync([0, 0, 0, 0x18, 0x66, 0x74, 0x79, 0x70]);

    var step = 0;
    final videos = _FakeFormVideoService(
      onLibrary: ({onProgress}) async => throw const FormVideoException(FormVideoFailure.videoTooLong),
      onCamera: ({onProgress}) async => PreparedFormVideo(
        path: clipFile.path,
        bytes: Uint8List.fromList([0, 0, 0, 0x18, 0x66, 0x74, 0x79, 0x70]),
        durationSec: 8,
      ),
    );
    final api = FormCheckApi(
      idToken: () async => 'tok',
      runInBackground: false,
      client: MockClient((_) async {
        step++;
        if (step == 1) return http.Response(jsonEncode({'error': 'dailyLimitReached'}), 429);
        return http.Response(jsonEncode({'error': 'formCheckTimedOut'}), 504);
      }),
    );

    final app = await pumpApp(
      tester,
      formCheckApi: api,
      formVideos: videos,
      beforeLaunch: (auth, _) {
        auth.addAccount(email: 'u2@example.com', password: 'secret123');
        auth.signInAs('u2@example.com');
      },
    );
    unawaited(FormCheckScreen.open(tester.element(find.byType(MainShell)), app.library.find('seed-back-squat')!));
    await tester.pumpAndSettle();

    // Gallery >30s error card.
    await tester.tap(find.text('Pick video from library'));
    await tester.pumpAndSettle();
    expect(find.text('That clip is longer than 30 seconds. Trim it to 30 seconds or less and try again.'), findsOneWidget);

    // Record video via camera works and renders Analyze form.
    await tester.tap(find.text('Record video'));
    await tester.pumpAndSettle();
    expect(find.text('Analyze form'), findsOneWidget);

    await tester.tap(find.text('Analyze form'));
    await tester.pumpAndSettle();
    expect(find.text('You\'ve reached today\'s form check limit. Come back tomorrow (UTC).'), findsOneWidget);
    expect(find.text('0 left today'), findsOneWidget);

    await tester.tap(find.text('Analyze form'));
    await tester.pumpAndSettle();
    expect(find.text('Form check took too long. Try again or use a shorter clip.'), findsOneWidget);
    expect(find.text('Try again'), findsOneWidget);
  });
}
