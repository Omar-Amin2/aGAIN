// ExerciseDemo: the start frame from the web on first view while the files
// download, the files after that, the offline message, pausing the loop,
// and the "How to do it" section.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:workout_tracker/models/exercise.dart';
import 'package:workout_tracker/services/demo_service.dart';
import 'package:workout_tracker/theme/app_palette.dart';
import 'package:workout_tracker/theme/app_theme.dart';
import 'package:workout_tracker/widgets/exercise_demo.dart';

/// A 1 × 1 PNG, so the frame files decode.
final _png = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg==',
);

const _squat = Exercise(
  id: 'fedb-Squat',
  name: 'Squat',
  muscleGroup: 'Legs',
  equipmentType: 'Barbell',
  instructions: ['Set the bar on your back.', 'Sit down between your heels.', 'Stand up.'],
  demoImages: ['Squat/0.jpg', 'Squat/1.jpg'],
);

/// A starter-program exercise: its frames ship with the app.
const _bundledSquat = Exercise(
  id: 'seed-back-squat',
  name: 'Back Squat',
  muscleGroup: 'Legs',
  equipmentType: 'Barbell',
  demoImages: ['Barbell_Squat/0.jpg', 'Barbell_Squat/1.jpg'],
);

/// The image providers on screen.
List<ImageProvider> images(WidgetTester tester) => [
  for (final i in tester.widgetList<Image>(find.byType(Image))) i.image,
];

void main() {
  late Directory dir;
  setUp(() => dir = Directory.systemTemp.createTempSync('wt_demos'));
  tearDown(() => dir.deleteSync(recursive: true));

  Future<void> pumpDemo(
    WidgetTester tester,
    DemoService demos, {
    bool instructionsExpanded = false,
    Exercise exercise = _squat,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: buildAppTheme(AppPalettes.competition),
        home: Scaffold(
          body: Provider.value(
            value: demos,
            child: SingleChildScrollView(
              child: ExerciseDemo(exercise: exercise, instructionsExpanded: instructionsExpanded),
            ),
          ),
        ),
      ),
    );
  }

  testWidgets('bundled frames show at once from the app, offline, and loop', (tester) async {
    var requests = 0;
    final demos = DemoService(
      dir,
      MockClient((_) async {
        requests++;
        return http.Response('', 404);
      }),
    );
    expect(demos.isCached(_bundledSquat), isTrue, reason: 'on the phone from the start');
    expect(demos.bundledAssets(_bundledSquat),
        ['assets/demos/Barbell_Squat_0.webp', 'assets/demos/Barbell_Squat_1.webp']);
    await pumpDemo(tester, demos, exercise: _bundledSquat);
    final first = images(tester).whereType<AssetImage>().single;
    expect(first.assetName, 'assets/demos/Barbell_Squat_0.webp');
    expect(images(tester).whereType<NetworkImage>(), isEmpty);
    expect(find.textContaining('Connect to the internet once'), findsNothing);
    await tester.pump(const Duration(milliseconds: 1100));
    await tester.pump(const Duration(milliseconds: 400));
    expect(images(tester).whereType<AssetImage>().last.assetName,
        'assets/demos/Barbell_Squat_1.webp', reason: 'it loops');
    expect(requests, 0, reason: 'nothing downloaded');
    await tester.pumpWidget(const SizedBox());
  });

  test('prefetch skips bundled frames and completes when the rest have downloaded', () async {
    final requests = <String>[];
    final demos = DemoService(
      dir,
      MockClient((req) async {
        requests.add(req.url.path.split('/exercises/').last);
        return http.Response.bytes(_png, 200);
      }),
    );
    expect(demos.missingFrames([_bundledSquat, _squat]), {'Squat/0.jpg', 'Squat/1.jpg'});
    await demos.prefetch([_bundledSquat, _squat]);
    expect(requests..sort(), ['Squat/0.jpg', 'Squat/1.jpg']);
    expect(demos.isCached(_squat), isTrue);
    expect(demos.missingFrames([_bundledSquat, _squat]), isEmpty);
    await demos.prefetch([_squat]);
    expect(requests, hasLength(2), reason: 'downloaded once');
    expect(demos.bundledAssets(_squat), isNull, reason: 'not one of the bundled frames');
  });

  testWidgets('first view: the start frame from the web while the files download, then the files', (
    tester,
  ) async {
    final gate = Completer<void>();
    final requests = <Uri>[];
    final demos = DemoService(
      dir,
      MockClient((req) async {
        requests.add(req.url);
        await gate.future;
        return http.Response.bytes(_png, 200);
      }),
    );
    await pumpDemo(tester, demos);
    await tester.pump();

    final network = images(tester).whereType<NetworkImage>().single;
    expect(network.url, DemoService.urlFor('Squat/0.jpg'));
    expect(network.url, startsWith(DemoService.baseUrl));
    expect(tester.widget<Image>(find.byType(Image)).semanticLabel, 'Squat, start position');
    expect(requests, hasLength(2), reason: 'both frames download meanwhile');

    // The download finishes. Writing the files is real I/O, which only
    // moves outside fake time; each pump runs what it completed.
    gate.complete();
    for (var i = 0; i < 50 && images(tester).whereType<FileImage>().isEmpty; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
      await tester.pump();
    }
    // Not pumpAndSettle: the loop never settles.
    await tester.pump(const Duration(milliseconds: 400));
    expect(images(tester).whereType<NetworkImage>(), isEmpty);
    expect(images(tester).whereType<FileImage>().single.file.path, endsWith('Squat/0.jpg'));
    expect(demos.isCached(_squat), isTrue);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('frames already on the phone never touch the network', (tester) async {
    for (final f in _squat.demoImages) {
      File('${dir.path}/$f')
        ..createSync(recursive: true)
        ..writeAsBytesSync(_png);
    }
    var requests = 0;
    final demos = DemoService(
      dir,
      MockClient((_) async {
        requests++;
        return http.Response('', 500);
      }),
    );
    await pumpDemo(tester, demos);
    expect(images(tester).whereType<NetworkImage>(), isEmpty, reason: 'not even for a frame');
    await tester.pump();
    expect(images(tester).whereType<FileImage>(), hasLength(1));
    expect(requests, 0);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a tap pauses the loop and another plays it', (tester) async {
    for (final f in _squat.demoImages) {
      File('${dir.path}/$f')
        ..createSync(recursive: true)
        ..writeAsBytesSync(_png);
    }
    final semantics = tester.ensureSemantics();
    await pumpDemo(tester, DemoService(dir, MockClient((_) async => http.Response('', 500))));
    await tester.pump();
    String frame() => images(tester).whereType<FileImage>().last.file.path;
    expect(frame(), endsWith('0.jpg'));
    await tester.pump(const Duration(milliseconds: 1100));
    await tester.pump(const Duration(milliseconds: 400));
    expect(frame(), endsWith('1.jpg'), reason: 'it loops');

    await tester.tap(find.bySemanticsLabel(RegExp('^Pause demo')));
    await tester.pump();
    expect(find.bySemanticsLabel(RegExp('^Play demo')), findsOneWidget);
    await tester.pump(const Duration(seconds: 3));
    expect(frame(), endsWith('1.jpg'), reason: 'paused');

    await tester.tap(find.bySemanticsLabel(RegExp('^Play demo')));
    await tester.pump(const Duration(milliseconds: 1100));
    await tester.pump(const Duration(milliseconds: 400));
    expect(frame(), endsWith('0.jpg'));
    semantics.dispose();
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('offline, it says so, and Try again asks again', (tester) async {
    var requests = 0;
    final demos = DemoService(
      dir,
      MockClient((_) async {
        requests++;
        return http.Response('', 404);
      }),
    );
    await pumpDemo(tester, demos);
    await tester.pumpAndSettle();
    expect(find.textContaining('Connect to the internet once'), findsOneWidget);
    expect(requests, 2);

    await tester.tap(find.text('Try again'));
    await tester.pumpAndSettle();
    expect(requests, 4);
  });

  testWidgets('offline at 200% text the box grows: the message and Try again fit, 48 dp',
      (tester) async {
    // A 360 dp phone's sheet: the box is a frame's height (3:2) at 100%.
    tester.view.physicalSize = const Size(328, 900) * 3;
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    final offline = DemoService(dir, MockClient((_) async => http.Response('', 404)));
    for (final scale in [1.0, 2.0]) {
      tester.platformDispatcher.textScaleFactorTestValue = scale;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await pumpDemo(tester, offline);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull, reason: 'no overflow at $scale');
      final message = find.textContaining('Connect to the internet once');
      // The frame's rounded box.
      final box = tester.getRect(find.ancestor(of: message, matching: find.byType(DecoratedBox)).first);
      expect(box.height, greaterThanOrEqualTo(328 / 1.5 - 0.5), reason: 'a frame\'s height');
      final retry = tester.getRect(find.widgetWithText(TextButton, 'Try again'));
      expect(box.contains(retry.topLeft) && box.contains(retry.bottomRight - const Offset(1, 1)),
          isTrue, reason: 'Try again inside the box at $scale');
      expect(retry.height, greaterThanOrEqualTo(48));
      await tester.pumpWidget(const SizedBox());
    }
  });

  testWidgets('"How to do it · 3 steps" is collapsed until tapped, or open when asked', (
    tester,
  ) async {
    final offline = DemoService(dir, MockClient((_) async => http.Response('', 404)));
    await pumpDemo(tester, offline);
    await tester.pumpAndSettle();
    expect(find.widgetWithText(ExpansionTile, 'How to do it · 3 steps'), findsOneWidget);
    expect(find.text('Sit down between your heels.'), findsNothing);

    await tester.tap(find.text('How to do it · 3 steps'));
    await tester.pumpAndSettle();
    expect(find.text('Sit down between your heels.'), findsOneWidget);
    expect(find.text('3'), findsOneWidget, reason: 'numbered');

    // A fresh demo for an exercise the lifter is new to.
    await tester.pumpWidget(const SizedBox());
    await pumpDemo(tester, offline, instructionsExpanded: true);
    await tester.pumpAndSettle();
    expect(find.text('Set the bar on your back.'), findsOneWidget);
  });
}
