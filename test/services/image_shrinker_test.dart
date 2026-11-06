// IsolateImageShrinker on real files in a temporary folder.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:path/path.dart' as p;
import 'package:workout_tracker/services/image_shrinker.dart';

void main() {
  late Directory dir;
  late Directory out;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('wt_shrinker');
    out = Directory(p.join(dir.path, 'out'))..createSync();
  });
  tearDown(() => dir.deleteSync(recursive: true));

  File write(String name, List<int> bytes) => File(p.join(dir.path, name))..writeAsBytesSync(bytes);

  test('a 3000x2000 PNG becomes a 1600x1067 JPEG', () async {
    final source = write('big.png', img.encodePng(img.Image(width: 3000, height: 2000)));

    final shrunk = await IsolateImageShrinker().jpegAtMost(source, out);

    expect(p.dirname(shrunk.path), out.path);
    final decoded = img.decodeJpg(shrunk.readAsBytesSync())!;
    expect((decoded.width, decoded.height), (1600, 1067));
  });

  test('a portrait picture is limited on its long side', () async {
    final source = write('tall.png', img.encodePng(img.Image(width: 1000, height: 2000)));

    final shrunk = await IsolateImageShrinker().jpegAtMost(source, out, longest: 800);

    final decoded = img.decodeJpg(shrunk.readAsBytesSync())!;
    expect((decoded.width, decoded.height), (400, 800));
  });

  test('a 1440 px JPEG is returned untouched', () async {
    final source = write('small.jpg', img.encodeJpg(img.Image(width: 1440, height: 960)));

    final shrunk = await IsolateImageShrinker().jpegAtMost(source, out);

    expect(shrunk.path, source.path);
    expect(out.listSync(), isEmpty);
  });

  test('an undecodable file throws', () async {
    final source = write('junk.jpg', [1, 2, 3, 4]);

    await expectLater(IsolateImageShrinker().jpegAtMost(source, out), throwsA(isA<FormatException>()));
  });

  test('the fake returns the source and logs it', () async {
    final source = write('a.jpg', [1]);
    final fake = FakeImageShrinker();

    expect((await fake.jpegAtMost(source, out)).path, source.path);
    expect(fake.shrunk, [source.path]);
  });
}
