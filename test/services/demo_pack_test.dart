// The licensed demo pack's manifest (`assets/demo_pack/manifest.json`):
// what each entry becomes (frames, an animation or a video), where its files
// come from (the bundle, a base URL or an address), what is refused, and the
// pack the app ships (empty).
import 'dart:convert';

import 'package:flutter/foundation.dart' show FlutterError;
import 'package:flutter/painting.dart' show Alignment;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/services/demo_media.dart';

/// An asset bundle with only [files] in it (and no AssetManifest.bin).
class _Bundle extends CachingAssetBundle {
  _Bundle(this.files);
  final Map<String, String> files;

  @override
  Future<ByteData> load(String key) async {
    final text = files[key];
    if (text == null) throw FlutterError('Unable to load asset: $key');
    return ByteData.sublistView(Uint8List.fromList(utf8.encode(text)));
  }
}

String _manifest(Map<String, Object?> exercises, {Map<String, Object?> extra = const {}}) =>
    jsonEncode({'format': 1, ...extra, 'exercises': exercises});

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const base = {'baseUrl': 'https://cdn.example.com/demos'};

  test('the app ships an empty pack that reads without a problem', () async {
    final pack = await DemoPack.load(rootBundle);
    expect(pack.isEmpty, isTrue);
    expect(pack.problems, isEmpty);
    expect(pack.credit, isNull);
    final shipped = DemoPack.parse(await rootBundle.loadString(DemoPack.manifestAsset));
    expect(shipped.problems, isEmpty, reason: 'the empty manifest is a valid one');
  });

  test('a file name says what it is: animation, video or a still', () {
    final pack = DemoPack.parse(
      _manifest({
        'squat': 'squat.gif',
        'curl': 'curl.webp',
        'press': 'press.MP4',
        'row': 'row.mov',
        'plank': 'plank.png',
      }, extra: base),
      bundled: {'assets/demo_pack/squat.gif'},
    );
    expect(pack.problems, isEmpty);
    final squat = pack.mediaFor('squat')!;
    expect(squat, isA<DemoAnimation>());
    expect((squat as DemoAnimation).source, const DemoAsset('assets/demo_pack/squat.gif'),
        reason: 'bundled: plays from the app');
    expect(squat.fromPack, isTrue);
    expect(squat.aspectRatio, 1, reason: 'animations default to square');
    expect(squat.still, const DemoStill(DemoAsset('assets/demo_pack/squat.gif'), animated: true));

    final curl = pack.mediaFor('curl') as DemoAnimation;
    expect(curl.source,
        const DemoDownload(url: 'https://cdn.example.com/demos/curl.webp', cachePath: 'pack/curl.webp'),
        reason: 'not bundled: downloaded from baseUrl, a slash added');
    expect(pack.mediaFor('press'), isA<DemoVideo>(), reason: 'the extension in any case');
    expect(pack.mediaFor('row'), isA<DemoVideo>());
    expect(pack.mediaFor('press')!.still, isNull, reason: 'a video has no frame for a list');
    final plank = pack.mediaFor('plank') as DemoFrames;
    expect(plank.frames, hasLength(1));
    expect(plank.aspectRatio, DemoFrames.datasetAspectRatio);
    expect(pack.mediaFor('missing'), isNull);
  });

  test('the object form: frames, a thumbnail, the box, the crop and an explicit kind', () {
    final pack = DemoPack.parse(
      _manifest({
        'crunch': {
          'frames': ['crunch_0.png', 'crunch_1.png', 'crunch_2.png'],
          'aspectRatio': 1.5,
        },
        'curl': {
          'file': 'curl.mp4',
          'thumbnail': 'curl.png',
          'aspectRatio': 0.75,
          'focus': [0, -0.4],
        },
        'clip': {'file': 'clip.bin', 'kind': 'video'},
      }, extra: {...base, 'name': ' Studio pack ', 'credit': 'Animations © Studio', 'licence': 'Text'}),
      bundled: {'assets/demo_pack/curl.png'},
    );
    expect(pack.problems, isEmpty);
    expect(pack.name, 'Studio pack', reason: 'trimmed');
    expect(pack.credit, 'Animations © Studio');
    expect(pack.licence, 'Text');

    final crunch = pack.mediaFor('crunch') as DemoFrames;
    expect(crunch.frames.map((f) => (f as DemoDownload).cachePath),
        ['pack/crunch_0.png', 'pack/crunch_1.png', 'pack/crunch_2.png']);
    expect(crunch.still.source, crunch.frames.first);

    final curl = pack.mediaFor('curl') as DemoVideo;
    expect(curl.aspectRatio, 0.75);
    expect(curl.focus, const Alignment(0, -0.4));
    expect(curl.thumbnail, const DemoAsset('assets/demo_pack/curl.png'));
    expect(curl.still, const DemoStill(DemoAsset('assets/demo_pack/curl.png'), focus: Alignment(0, -0.4)));
    expect(curl.files, [curl.source, curl.thumbnail], reason: 'prefetch keeps both ready');
    expect(pack.mediaFor('clip'), isA<DemoVideo>(), reason: '"kind" wins over the extension');
  });

  test('an https address downloads from there, into the pack folder', () {
    final pack = DemoPack.parse(_manifest({
      'squat': 'https://media.example.org/v2/Squat demo.gif?sig=1',
    }));
    expect(pack.problems, isEmpty);
    final squat = pack.mediaFor('squat') as DemoAnimation;
    final source = squat.source as DemoDownload;
    expect(source.url, 'https://media.example.org/v2/Squat demo.gif?sig=1');
    expect(source.cachePath, 'pack/media.example.org/v2/Squat_demo.gif',
        reason: 'only safe characters, inside pack/');
  });

  test('entries that can\'t be used are skipped and say why; the rest load', () {
    final pack = DemoPack.parse(
      _manifest({
        'ok': 'ok.gif',
        'nowhere': 'nowhere.gif',
        'escape': '../secrets.gif',
        'absolute': '/etc/passwd.gif',
        'plain http': 'http://example.com/a.gif',
        'webm': 'a.webm',
        'unknown': 'a.txt',
        'both': {'file': 'a.gif', 'frames': ['b.png']},
        'neither': {'thumbnail': 'a.png'},
        'too many': {'frames': List.filled(DemoPack.maxFrames + 1, 'f.png')},
        'focus': {'file': 'a.gif', 'focus': [2, 0]},
        'ratio': {'file': 'a.gif', 'aspectRatio': 10},
        'kind': {'file': 'a.gif', 'kind': 'hologram'},
        'number': 42,
      }),
      bundled: {'assets/demo_pack/ok.gif'},
    );
    expect(pack.entries.keys, ['ok'], reason: 'no baseUrl: only the bundled file works');
    final problems = pack.problems.join('\n');
    for (final id in [
      'nowhere',
      'escape',
      'absolute',
      'plain http',
      'webm',
      'unknown',
      'both',
      'neither',
      'too many',
      'focus',
      'ratio',
      'kind',
      'number',
    ]) {
      expect(problems, contains('$id: '), reason: id);
    }
    expect(problems, contains('MP4'), reason: 'WebM says what to use instead');
  });

  test('a bad baseUrl is reported, and only bundled files are used', () {
    final pack = DemoPack.parse(
      _manifest({'a': 'a.gif', 'b': 'b.gif'}, extra: {'baseUrl': 'http://insecure.example.com/'}),
      bundled: {'assets/demo_pack/a.gif'},
    );
    expect(pack.entries.keys, ['a']);
    expect(pack.problems.first, contains('https'));
  });

  test('a newer format is ignored whole; what isn\'t a manifest throws', () {
    final newer = DemoPack.parse(jsonEncode({'format': 2, 'exercises': {'a': 'a.gif'}}),
        bundled: {'assets/demo_pack/a.gif'});
    expect(newer.isEmpty, isTrue);
    expect(newer.problems.single, contains('newer'));
    expect(() => DemoPack.parse('not json'), throwsFormatException);
    expect(() => DemoPack.parse('[1, 2]'), throwsFormatException);
    expect(() => DemoPack.parse(jsonEncode({'exercises': []})), throwsFormatException);
    expect(() => DemoPack.parse(jsonEncode({'format': 'one'})), throwsFormatException);
  });

  test('load never throws: no manifest, or a broken one, is no pack', () async {
    expect((await DemoPack.load(_Bundle({}))).isEmpty, isTrue);
    expect((await DemoPack.load(_Bundle({DemoPack.manifestAsset: '{broken'}))).isEmpty, isTrue);
    // Entries need the bundle's AssetManifest, which this bundle hasn't.
    final pack = await DemoPack.load(_Bundle({DemoPack.manifestAsset: _manifest({'a': 'a.gif'})}));
    expect(pack.isEmpty, isTrue);
    // With no entries it doesn't ask for it.
    final named = await DemoPack.load(
        _Bundle({DemoPack.manifestAsset: _manifest({}, extra: {'name': 'Studio'})}));
    expect(named.name, 'Studio');
  });
}
