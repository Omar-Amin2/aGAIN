// The demo player is media-agnostic: a licensed pack's animated image (a
// GIF here) plays, pauses and waits with Reduce Motion; its MP4 plays muted
// and looping through video_player (a fake platform); a pack demo not on the
// phone yet lets the bundled photos play offline and downloads for next
// time; with nothing anywhere it says it is offline. Plus FirstFrameImage,
// the still a list shows of an animation.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:video_player_platform_interface/video_player_platform_interface.dart';
import 'package:workout_tracker/models/exercise.dart';
import 'package:workout_tracker/services/demo_media.dart';
import 'package:workout_tracker/services/demo_service.dart';
import 'package:workout_tracker/theme/app_palette.dart';
import 'package:workout_tracker/theme/app_theme.dart';
import 'package:workout_tracker/widgets/exercise_demo.dart';
import 'package:workout_tracker/widgets/first_frame_image.dart';

/// A 1 × 1 GIF of two frames, red then blue, looping.
final _gif = Uint8List.fromList([
  ...ascii.encode('GIF89a'),
  1, 0, 1, 0, 0x80, 0, 0, // 1 × 1, a global table of 2 colours
  0xFF, 0, 0, 0, 0, 0xFF, // red, blue
  0x21, 0xFF, 0x0B, ...ascii.encode('NETSCAPE2.0'), 3, 1, 0, 0, 0, // loop
  for (final pixel in [0x44, 0x4C]) ...[
    0x21, 0xF9, 4, 0, 10, 0, 0, 0, // 100 ms
    0x2C, 0, 0, 0, 0, 1, 0, 1, 0, 0, // the frame
    2, 2, pixel, 1, 0, // LZW: colour 0, then colour 1
  ],
  0x3B,
]);

const _squat = Exercise(
  id: 'fedb-Squat',
  name: 'Squat',
  muscleGroup: MuscleGroups.legs,
  equipmentType: 'Barbell',
  instructions: ['Sit down between your heels.'],
  demoImages: ['Squat/0.jpg', 'Squat/1.jpg'],
);

/// A starter exercise: its frames ship with the app.
const _backSquat = Exercise(
  id: 'seed-back-squat',
  name: 'Back Squat',
  muscleGroup: MuscleGroups.legs,
  equipmentType: 'Barbell',
  demoImages: ['Barbell_Squat/0.jpg', 'Barbell_Squat/1.jpg'],
);

DemoPack _pack(Map<String, Object?> exercises) => DemoPack.parse(jsonEncode({
      'credit': 'Animations © Studio',
      'baseUrl': 'https://cdn.example.com/',
      'exercises': exercises,
    }));

/// video_player's platform, answering in memory.
class _FakeVideoPlatform extends VideoPlayerPlatform {
  final calls = <String>[];
  final _events = <int, StreamController<VideoEvent>>{};
  var _next = 0;

  /// The next player fails to open its file.
  bool fail = false;

  @override
  Future<void> init() async {}

  @override
  Future<int?> createWithOptions(VideoCreationOptions options) async {
    final id = _next++;
    calls.add('create ${options.dataSource.sourceType.name} ${options.dataSource.uri ?? options.dataSource.asset}');
    _events[id] = StreamController<VideoEvent>();
    return id;
  }

  @override
  Stream<VideoEvent> videoEventsFor(int playerId) {
    final events = _events[playerId]!;
    final failing = fail;
    scheduleMicrotask(() {
      if (failing) {
        events.addError(PlatformException(code: 'VideoError', message: 'Cannot open'));
      } else {
        events.add(VideoEvent(
          eventType: VideoEventType.initialized,
          duration: const Duration(seconds: 3),
          size: const Size(400, 400),
        ));
      }
    });
    return events.stream;
  }

  @override
  Future<void> setMixWithOthers(bool mixWithOthers) async => calls.add('mix $mixWithOthers');
  @override
  Future<void> setLooping(int playerId, bool looping) async => calls.add('loop $looping');
  @override
  Future<void> setVolume(int playerId, double volume) async => calls.add('volume $volume');
  @override
  Future<void> play(int playerId) async => calls.add('play');
  @override
  Future<void> pause(int playerId) async => calls.add('pause');
  @override
  Future<void> seekTo(int playerId, Duration position) async {}
  @override
  Future<void> setPlaybackSpeed(int playerId, double speed) async {}
  @override
  Future<Duration> getPosition(int playerId) async => Duration.zero;
  @override
  Widget buildViewWithOptions(VideoViewOptions options) => ColoredBox(
        key: ValueKey('video ${options.playerId}'),
        color: Colors.white,
      );
  @override
  Future<void> dispose(int playerId) async {
    calls.add('dispose');
    await _events.remove(playerId)?.close();
  }
}

void main() {
  late Directory dir;
  setUp(() => dir = Directory.systemTemp.createTempSync('wt_demo_media_player'));
  tearDown(() => dir.deleteSync(recursive: true));

  File cache(String path, List<int> bytes) => File('${dir.path}/$path')
    ..createSync(recursive: true)
    ..writeAsBytesSync(bytes);

  Future<void> pumpDemo(WidgetTester tester, DemoService demos,
      {Exercise exercise = _squat, bool reduceMotion = false, bool inView = true}) async {
    await tester.pumpWidget(
      // Out of view as a tab not shown, or a route covered, is.
      TickerMode(
        enabled: inView,
        child: MaterialApp(
          theme: buildAppTheme(AppPalettes.competition),
          home: MediaQuery(
            data: MediaQueryData(disableAnimations: reduceMotion, size: const Size(360, 800)),
            child: Scaffold(
              body: Provider.value(
                value: demos,
                child: SingleChildScrollView(child: ExerciseDemo(exercise: exercise)),
              ),
            ),
          ),
        ),
      ),
    );
  }

  bool ticking(WidgetTester tester) => tester
      .widget<TickerMode>(find.ancestor(of: find.byType(Image), matching: find.byType(TickerMode)).first)
      .enabled;

  test('the GIF is a real two-frame animation', () async {
    final codec = await ui.instantiateImageCodec(_gif);
    expect(codec.frameCount, 2);
    codec.dispose();
  });

  testWidgets('a pack\'s animation plays from the phone, pauses on a tap, and credits the pack',
      (tester) async {
    final file = cache('pack/squat.gif', _gif);
    var requests = 0;
    final demos = DemoService.withOptions(
      dir,
      client: MockClient((_) async {
        requests++;
        return http.Response('', 404);
      }),
      pack: _pack({'fedb-Squat': 'squat.gif'}),
    );
    final semantics = tester.ensureSemantics();
    await pumpDemo(tester, demos);
    final image = tester.widget<Image>(find.byType(Image));
    expect(
      image.image,
      isA<FileImage>().having((f) => f.file.path.replaceAll(r'\', '/'), 'file', file.path.replaceAll(r'\', '/')),
    );
    expect(image.semanticLabel, 'Squat demo');
    expect(image.fit, BoxFit.cover);
    expect(ticking(tester), isTrue, reason: 'it plays');
    expect(find.text('Animations © Studio'), findsOneWidget);
    expect(find.text('How to do it · 1 step'), findsOneWidget, reason: 'the steps stay below');
    expect(tester.getSize(find.byType(AspectRatio)).aspectRatio, closeTo(1, 0.01),
        reason: 'a square box by default');
    expect(requests, 0, reason: 'on the phone: no photos fetched');

    await tester.tap(find.bySemanticsLabel(RegExp('^Pause demo')));
    await tester.pump();
    expect(find.bySemanticsLabel(RegExp('^Play demo')), findsOneWidget);
    expect(ticking(tester), isFalse, reason: 'paused on the frame it is on');
    await tester.tap(find.bySemanticsLabel(RegExp('^Play demo')));
    await tester.pump();
    expect(ticking(tester), isTrue);
    semantics.dispose();
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('with Reduce Motion an animation waits on its first frame until played', (tester) async {
    cache('pack/squat.gif', _gif);
    final demos = DemoService.withOptions(dir, pack: _pack({'fedb-Squat': 'squat.gif'}));
    final semantics = tester.ensureSemantics();
    await pumpDemo(tester, demos, reduceMotion: true);
    expect(ticking(tester), isFalse);
    expect(find.bySemanticsLabel(RegExp('^Play demo')), findsOneWidget);
    await tester.tap(find.bySemanticsLabel(RegExp('^Play demo')));
    await tester.pump();
    expect(ticking(tester), isTrue, reason: 'played when asked');
    final query = tester.widget<MediaQuery>(
        find.ancestor(of: find.byType(TickerMode).last, matching: find.byType(MediaQuery)).first);
    expect(query.data.disableAnimations, isFalse, reason: 'Image itself would hold it still');
    semantics.dispose();
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a pack demo not downloaded yet: the bundled photos play now, it downloads for next time',
      (tester) async {
    final requests = <String>[];
    final demos = DemoService.withOptions(
      dir,
      client: MockClient((req) async {
        requests.add(req.url.toString());
        throw const SocketException('offline');
      }),
      pack: _pack({'seed-back-squat': 'back_squat.mp4'}),
    );
    await pumpDemo(tester, demos, exercise: _backSquat);
    await tester.pump();
    final first = tester.widget<Image>(find.byType(Image)).image;
    expect(first, const AssetImage('assets/demos/Barbell_Squat_0.webp'));
    expect(find.textContaining('Connect to the internet'), findsNothing);
    expect(find.text('Animations © Studio'), findsNothing, reason: 'the photos aren\'t the pack\'s');
    expect(requests, ['https://cdn.example.com/back_squat.mp4']);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('nothing on the phone and offline: the pack, then the photos, are tried; then it says so',
      (tester) async {
    final requests = <String>[];
    final demos = DemoService.withOptions(
      dir,
      client: MockClient((req) async {
        requests.add(req.url.path.split('/').last);
        return http.Response('', 404);
      }),
      pack: _pack({'fedb-Squat': 'squat.gif'}),
    );
    await pumpDemo(tester, demos);
    expect(find.byType(CircularProgressIndicator), findsOneWidget,
        reason: 'a pack\'s file has no web preview');
    await tester.pumpAndSettle();
    expect(requests, ['squat.gif', '0.jpg', '1.jpg']);
    expect(find.textContaining('Connect to the internet once'), findsOneWidget);
  });

  testWidgets('a pack\'s MP4 plays muted, looping, beside the lifter\'s music; a tap pauses it',
      (tester) async {
    final platform = _FakeVideoPlatform();
    VideoPlayerPlatform.instance = platform;
    final file = cache('pack/squat.mp4', [0, 0, 0, 0x18, ...ascii.encode('ftypmp42')]);
    final demos = DemoService.withOptions(dir, pack: _pack({'fedb-Squat': {'file': 'squat.mp4', 'aspectRatio': 1.25}}));
    final semantics = tester.ensureSemantics();
    await pumpDemo(tester, demos);
    await tester.pump();
    await tester.pump();
    expect(platform.calls, [
      'mix true',
      'create file ${Uri.file(file.path)}',
      // Set before it opened: never a moment of sound or a stop at the end.
      'loop true',
      'volume 0.0',
      'pause',
      'play',
    ]);
    expect(find.byKey(const ValueKey('video 0')), findsOneWidget);
    expect(tester.getSize(find.byType(AspectRatio)).aspectRatio, closeTo(1.25, 0.01),
        reason: 'the manifest\'s box');
    expect(find.bySemanticsLabel(RegExp('Squat demo')), findsOneWidget);
    await tester.tap(find.bySemanticsLabel(RegExp('^Pause demo')));
    await tester.pump();
    expect(platform.calls.last, 'pause');
    expect(find.bySemanticsLabel(RegExp('^Play demo')), findsOneWidget);
    semantics.dispose();
    await tester.pumpWidget(const SizedBox());
    // The controller's dispose finishes outside fake time.
    for (var i = 0; i < 20 && !platform.calls.contains('dispose'); i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 5)));
      await tester.pump();
    }
    expect(platform.calls, contains('dispose'), reason: 'the player goes with the sheet');
  });

  testWidgets('out of view (a kept tab, a covered route) the video pauses, and plays again in view '
      '(the merge\'s review)', (tester) async {
    final platform = _FakeVideoPlatform();
    VideoPlayerPlatform.instance = platform;
    cache('pack/squat.mp4', [0, 0, 0, 0x18, ...ascii.encode('ftypmp42')]);
    final demos = DemoService.withOptions(dir, pack: _pack({'fedb-Squat': 'squat.mp4'}));
    final semantics = tester.ensureSemantics();
    await pumpDemo(tester, demos, inView: false);
    await tester.pump();
    await tester.pump();
    expect(platform.calls, contains('volume 0.0'), reason: 'opened');
    expect(platform.calls, isNot(contains('play')), reason: 'out of view it waits');

    await pumpDemo(tester, demos);
    await tester.pump();
    expect(platform.calls.last, 'play');
    await pumpDemo(tester, demos, inView: false);
    await tester.pump();
    expect(platform.calls.last, 'pause');
    expect(find.bySemanticsLabel(RegExp('^Pause demo')), findsOneWidget, reason: 'not paused by the lifter');

    // Paused by a tap, it stays paused back in view.
    await pumpDemo(tester, demos);
    await tester.pump();
    await tester.tap(find.bySemanticsLabel(RegExp('^Pause demo')));
    await tester.pump();
    final plays = platform.calls.where((c) => c == 'play').length;
    await pumpDemo(tester, demos, inView: false);
    await tester.pump();
    await pumpDemo(tester, demos);
    await tester.pump();
    expect(platform.calls.where((c) => c == 'play'), hasLength(plays));
    expect(find.bySemanticsLabel(RegExp('^Play demo')), findsOneWidget);
    semantics.dispose();
    await tester.pumpWidget(const SizedBox());
    for (var i = 0; i < 20 && !platform.calls.contains('dispose'); i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 5)));
      await tester.pump();
    }
  });

  testWidgets('with Reduce Motion the video waits; a file that won\'t play says so', (tester) async {
    final platform = _FakeVideoPlatform();
    VideoPlayerPlatform.instance = platform;
    cache('pack/squat.mp4', [1, 2, 3]);
    final demos = DemoService.withOptions(dir, pack: _pack({'fedb-Squat': 'squat.mp4'}));
    await pumpDemo(tester, demos, reduceMotion: true);
    await tester.pump();
    await tester.pump();
    expect(platform.calls, isNot(contains('play')));
    expect(find.byIcon(Icons.play_arrow_rounded), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await tester.pump();

    platform.fail = true;
    await pumpDemo(tester, demos);
    await tester.pump();
    await tester.pump();
    expect(find.text('This demo couldn\'t play.'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
  });

  test('FirstFrameImage keeps only the first frame, and is equal by file and size', () async {
    final file = cache('pack/squat.gif', _gif);
    final provider = FirstFrameImage.file(file, height: 1);
    expect(provider, FirstFrameImage.file(File(file.path), height: 1));
    expect(provider, isNot(FirstFrameImage.file(file, height: 2)));
    expect(provider, isNot(const FirstFrameImage.asset('assets/demo_pack/squat.gif')));
    TestWidgetsFlutterBinding.ensureInitialized();
    final stream = provider.resolve(ImageConfiguration.empty);
    final info = Completer<ImageInfo>();
    var frames = 0;
    stream.addListener(ImageStreamListener((image, _) {
      frames++;
      if (!info.isCompleted) info.complete(image);
    }));
    final first = await info.future;
    expect(first.image.width, 1);
    expect(first.image.height, 1);
    // The red pixel: the first frame.
    final pixel = await first.image.toByteData();
    expect(pixel!.getUint8(0), 0xFF);
    expect(pixel.getUint8(2), 0);
    await Future<void>.delayed(const Duration(milliseconds: 300));
    expect(frames, 1, reason: 'a still: no second frame follows');
  });
}
