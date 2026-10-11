// DemoService with media of every kind: the order an exercise's demos are
// tried in, what a list thumbnail can show without waiting, what prefetch
// keeps ready, refusing a captive portal's page, and the background
// thumbnail downloads (off unless asked, the newest first, three at a time,
// a pause while offline, never twice for a refused file).
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:clock/clock.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:workout_tracker/models/exercise.dart';
import 'package:workout_tracker/services/demo_media.dart';
import 'package:workout_tracker/services/demo_service.dart';

final _png = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg==',
);

Exercise _exercise(String id, [List<String> frames = const []]) => Exercise(
      id: id,
      name: id,
      muscleGroup: MuscleGroups.legs,
      equipmentType: 'Barbell',
      demoImages: frames,
    );

/// A starter exercise: its frames ship with the app.
final _backSquat = _exercise('seed-back-squat', ['Barbell_Squat/0.jpg', 'Barbell_Squat/1.jpg']);
final _squat = _exercise('fedb-Squat', ['Squat/0.jpg', 'Squat/1.jpg']);

/// Waits (in real time: writing a download is file I/O) until [done], for
/// at most 5 s.
Future<void> _until(bool Function() done) async {
  for (var i = 0; i < 500 && !done(); i++) {
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
}

DemoPack _pack(Map<String, Object?> exercises, {Set<String> bundled = const {}}) => DemoPack.parse(
      jsonEncode({'baseUrl': 'https://cdn.example.com/', 'exercises': exercises}),
      bundled: bundled,
    );

void main() {
  late Directory dir;
  setUp(() => dir = Directory.systemTemp.createTempSync('wt_demo_media'));
  tearDown(() => dir.deleteSync(recursive: true));

  void cache(String path) => File('${dir.path}/$path')
    ..createSync(recursive: true)
    ..writeAsBytesSync(_png);

  test('an exercise\'s demos: the pack\'s first, then the dataset\'s frames', () {
    final demos = DemoService.withOptions(dir, pack: _pack({'fedb-Squat': 'squat.gif'}));
    final media = demos.mediaFor(_squat);
    expect(media, hasLength(2));
    expect(media.first, isA<DemoAnimation>());
    expect(media.last, isA<DemoFrames>());
    expect((media.last as DemoFrames).frames,
        [DemoDownload(url: DemoService.urlFor('Squat/0.jpg'), cachePath: 'Squat/0.jpg'), isA<DemoDownload>()]);
    final bundled = demos.mediaFor(_backSquat).single as DemoFrames;
    expect(bundled.frames.first, const DemoAsset('assets/demos/Barbell_Squat_0.webp'));
    expect(demos.mediaFor(_exercise('custom')), isEmpty, reason: 'instructions only');
  });

  test('a thumbnail shows what is on the phone: the pack\'s, else the bundled or downloaded frame', () {
    final demos = DemoService.withOptions(dir,
        pack: _pack({
          'seed-back-squat': {'file': 'back_squat.mp4', 'thumbnail': 'back_squat.png'},
          'fedb-Squat': 'squat.gif',
        }));
    // The pack's still isn't downloaded: the bundled frame shows.
    expect(demos.thumbnailOnPhone(_backSquat), const DemoStill(DemoAsset('assets/demos/Barbell_Squat_0.webp')));
    cache('pack/back_squat.png');
    expect(demos.thumbnailOnPhone(_backSquat)!.source,
        const DemoDownload(url: 'https://cdn.example.com/back_squat.png', cachePath: 'pack/back_squat.png'));

    expect(demos.thumbnailOnPhone(_squat), isNull, reason: 'nothing downloaded yet');
    cache('Squat/0.jpg');
    expect(demos.thumbnailOnPhone(_squat)!.source, isA<DemoDownload>());
    expect(demos.thumbnailOnPhone(_squat)!.animated, isFalse, reason: 'the dataset photo');
    cache('pack/squat.gif');
    expect(demos.thumbnailOnPhone(_squat), isA<DemoStill>().having((s) => s.animated, 'animated', isTrue),
        reason: 'the animation\'s first frame wins once it is there');
  });

  test('prefetch keeps the pack\'s demo and its still ready, not the photos it replaces', () async {
    final requests = <String>[];
    final demos = DemoService.withOptions(
      dir,
      client: MockClient((req) async {
        requests.add(req.url.toString());
        return http.Response.bytes(_png, 200, headers: {'content-type': 'image/png'});
      }),
      pack: _pack({
        'fedb-Squat': {'file': 'squat.mp4', 'thumbnail': 'squat.png'},
      }),
    );
    expect(demos.missingFrames([_squat, _backSquat]), {'pack/squat.mp4', 'pack/squat.png'});
    await demos.prefetch([_squat, _backSquat]);
    expect(requests..sort(), ['https://cdn.example.com/squat.mp4', 'https://cdn.example.com/squat.png']);
    expect(demos.isReady(demos.mediaFor(_squat).first), isTrue);
    expect(demos.missingFrames([_squat]), isEmpty);
    expect(demos.downloads.value, 2, reason: 'a tick per file');
  });

  test('a sign-in page answering 200 is never kept as a demo', () async {
    final demos = DemoService(
      dir,
      MockClient((_) async => http.Response('<html>Sign in</html>', 200,
          headers: {'content-type': 'text/html; charset=utf-8'})),
    );
    expect(await demos.download(demos.framesOf(_squat)!), isFalse);
    expect(File('${dir.path}/Squat/0.jpg').existsSync(), isFalse);
    expect(demos.isCached(_squat), isFalse);
  });

  test('thumbnails download nothing unless the app asks for it', () async {
    var requests = 0;
    final demos = DemoService(dir, MockClient((_) async {
      requests++;
      return http.Response.bytes(_png, 200);
    }));
    expect(demos.fetchThumbnails, isFalse);
    demos.fetchThumbnail(_squat);
    await pumpEventQueue();
    expect(requests, 0);
  });

  test('a thumbnail downloads only the first frame, once, and says so', () async {
    final requests = <String>[];
    final demos = DemoService.withOptions(
      dir,
      fetchThumbnails: true,
      client: MockClient((req) async {
        requests.add(req.url.path.split('/exercises/').last);
        return http.Response.bytes(_png, 200);
      }),
    );
    final ticks = <int>[];
    demos.downloads.addListener(() => ticks.add(demos.downloads.value));
    demos.fetchThumbnail(_squat);
    demos.fetchThumbnail(_squat);
    await _until(() => ticks.isNotEmpty);
    expect(requests, ['Squat/0.jpg'], reason: 'the end frame waits for the demo');
    expect(ticks, [1]);
    expect(demos.thumbnailOnPhone(_squat), isNotNull);
    demos.fetchThumbnail(_squat);
    demos.fetchThumbnail(_backSquat);
    await pumpEventQueue();
    expect(requests, hasLength(1), reason: 'there already, and bundled');
  });

  test('three at a time, the newest first; a fast scroll only keeps the last ones', () async {
    final gates = <String, Completer<void>>{};
    final started = <String>[];
    final demos = DemoService.withOptions(
      dir,
      fetchThumbnails: true,
      client: MockClient((req) async {
        final path = req.url.path.split('/exercises/').last;
        started.add(path);
        await (gates[path] = Completer<void>()).future;
        return http.Response.bytes(_png, 200);
      }),
    );
    final scrolled = [
      for (var i = 0; i < DemoService.thumbnailQueue + 10; i++) _exercise('fedb-E$i', ['E$i/0.jpg', 'E$i/1.jpg']),
    ];
    for (final e in scrolled) {
      demos.fetchThumbnail(e);
    }
    await pumpEventQueue();
    expect(started, ['E0/0.jpg', 'E1/0.jpg', 'E2/0.jpg'], reason: 'the first three start at once');
    gates['E0/0.jpg']!.complete();
    await _until(() => started.length == 4);
    final last = 'E${scrolled.length - 1}/0.jpg';
    expect(started.last, last, reason: 'then the newest waiting one');
    final all = 3 + DemoService.thumbnailQueue;
    await _until(() {
      for (final g in gates.values) {
        if (!g.isCompleted) g.complete();
      }
      return demos.downloads.value == all;
    });
    await pumpEventQueue();
    expect(started, hasLength(all),
        reason: 'the ones scrolled past early were dropped');
    expect(started, isNot(contains('E3/0.jpg')));
  });

  test('offline, thumbnails stop asking for a while; a refused file is never asked again', () async {
    var now = DateTime(2026, 10, 10, 9);
    var online = false;
    final requests = <String>[];
    final demos = DemoService.withOptions(
      dir,
      fetchThumbnails: true,
      client: MockClient((req) async {
        final path = req.url.path.split('/exercises/').last;
        requests.add(path);
        if (!online) throw const SocketException('No route to host');
        return path.startsWith('Gone') ? http.Response('', 404) : http.Response.bytes(_png, 200);
      }),
    );
    final other = _exercise('fedb-Other', ['Other/0.jpg']);
    final gone = _exercise('fedb-Gone', ['Gone/0.jpg']);
    await withClock(Clock(() => now), () async {
      demos.fetchThumbnail(_squat);
      await pumpEventQueue();
      expect(requests, ['Squat/0.jpg']);
      demos.fetchThumbnail(other);
      demos.fetchThumbnail(_squat);
      await pumpEventQueue();
      expect(requests, hasLength(1), reason: 'paused after the network failed');

      now = now.add(DemoService.offlinePause + const Duration(seconds: 1));
      online = true;
      demos.fetchThumbnail(other);
      demos.fetchThumbnail(gone);
      await _until(() => demos.thumbnailOnPhone(other) != null && requests.length == 3);
      await pumpEventQueue();
      expect(requests, ['Squat/0.jpg', 'Other/0.jpg', 'Gone/0.jpg'], reason: 'asking again');
      expect(demos.thumbnailOnPhone(other), isNotNull);
      demos.fetchThumbnail(gone);
      await pumpEventQueue();
      expect(requests.where((r) => r.startsWith('Gone')), hasLength(1), reason: 'the server said no');
    });
    // The demo's own Try again still asks.
    expect(await demos.download(demos.framesOf(gone)!), isFalse);
    expect(requests.where((r) => r.startsWith('Gone')), hasLength(2));
  });
}
