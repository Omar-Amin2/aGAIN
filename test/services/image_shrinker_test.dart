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

  // Coach-4 final review M4: nothing passes untouched, so no metadata the
  // decoder doesn't read (XMP, IPTC) goes to a coach either.
  test('a 1440 px JPEG is written again, at its size', () async {
    final source = write('small.jpg', img.encodeJpg(img.Image(width: 1440, height: 960)));

    final shrunk = await IsolateImageShrinker().jpegAtMost(source, out);

    expect(shrunk.path, isNot(source.path));
    expect(p.dirname(shrunk.path), out.path);
    final decoded = img.decodeJpg(shrunk.readAsBytesSync())!;
    expect((decoded.width, decoded.height), (1440, 960));
  });

  test('a small JPEG with XMP and IPTC but no EXIF comes out without them', () async {
    List<int> segment(int marker, List<int> payload) =>
        [0xFF, marker, (payload.length + 2) >> 8, (payload.length + 2) & 0xFF, ...payload];
    const xmp = 'http://ns.adobe.com/xap/1.0/\x00<x:xmpmeta><exif:GPSLatitude>25,12N</exif:GPSLatitude></x:xmpmeta>';
    const iptc = 'Photoshop 3.0\x008BIM Cairo';
    final plain = img.encodeJpg(img.Image(width: 800, height: 600));
    final source = write('xmp.jpg', [
      ...plain.take(2), // SOI
      ...segment(0xE1, xmp.codeUnits),
      ...segment(0xED, iptc.codeUnits),
      ...plain.skip(2),
    ]);
    expect(img.decodeJpg(source.readAsBytesSync())!.exif.isEmpty, isTrue, reason: 'the fixture has no EXIF');

    final shrunk = await IsolateImageShrinker().jpegAtMost(source, out);

    expect(shrunk.path, isNot(source.path));
    final text = String.fromCharCodes(shrunk.readAsBytesSync());
    expect(text, isNot(contains('ns.adobe.com/xap')));
    expect(text, isNot(contains('GPSLatitude')));
    expect(text, isNot(contains('8BIM')));
  });

  test('an undecodable file throws', () async {
    final source = write('junk.jpg', [1, 2, 3, 4]);

    await expectLater(IsolateImageShrinker().jpegAtMost(source, out), throwsA(isA<FormatException>()));
  });

  test('a JPEG with a location comes out with no EXIF, however small', () async {
    final tagged = img.Image(width: 800, height: 600);
    tagged.exif.gpsIfd.gpsLatitude = 25.2;
    tagged.exif.gpsIfd.gpsLatitudeRef = 'N';
    final source = write('gps.jpg', img.encodeJpg(tagged));
    expect(img.decodeJpg(source.readAsBytesSync())!.exif.gpsIfd.hasGPSLatitude, isTrue, reason: 'the fixture has it');

    final shrunk = await IsolateImageShrinker().jpegAtMost(source, out);

    expect(shrunk.path, isNot(source.path));
    final exif = img.decodeJpg(shrunk.readAsBytesSync())!.exif;
    expect(exif.gpsIfd.isEmpty, isTrue);
    expect(exif.isEmpty, isTrue);
  });

  test('EXIF orientation 6 comes out upright: width and height swapped, no EXIF', () async {
    final sideways = img.Image(width: 600, height: 400);
    sideways.exif.imageIfd.orientation = 6;
    final source = write('turned.jpg', img.encodeJpg(sideways));

    final shrunk = await IsolateImageShrinker().jpegAtMost(source, out);

    final decoded = img.decodeJpg(shrunk.readAsBytesSync())!;
    expect((decoded.width, decoded.height), (400, 600));
    expect(decoded.exif.isEmpty, isTrue);
  });

  test('sources with the same basename do not overwrite each other', () async {
    final a = Directory(p.join(dir.path, 'a'))..createSync();
    final b = Directory(p.join(dir.path, 'b'))..createSync();
    final one = File(p.join(a.path, 'photo.png'))..writeAsBytesSync(img.encodePng(img.Image(width: 2000, height: 1000)));
    final two = File(p.join(b.path, 'photo.png'))..writeAsBytesSync(img.encodePng(img.Image(width: 1000, height: 2000)));

    final x = await IsolateImageShrinker().jpegAtMost(one, out);
    final y = await IsolateImageShrinker().jpegAtMost(two, out);

    expect(x.path, isNot(y.path));
    expect(img.decodeJpg(x.readAsBytesSync())!.width, 1600);
    expect(img.decodeJpg(y.readAsBytesSync())!.height, 1600);
  });

  test('the fake returns the source and logs it', () async {
    final source = write('a.jpg', [1]);
    final fake = FakeImageShrinker();

    expect((await fake.jpegAtMost(source, out)).path, source.path);
    expect(fake.shrunk, [source.path]);
  });
}
