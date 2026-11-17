import 'dart:io';
import 'dart:isolate';

import 'package:image/image.dart' as img;
import 'package:path/path.dart' as p;

/// Makes a photo small enough to share with a coach: a JPEG whose longest
/// side is at most 1600 px (decisions.md, coach-4 T5).
abstract interface class ImageShrinker {
  /// A JPEG (quality 85) of [source], scaled to at most [longest] px on its
  /// long side, written into [into], with no metadata: always a new file,
  /// so EXIF, XMP and IPTC (where editors keep a location) never pass
  /// through (coach-4 M4). Throws a [FormatException] for a file that isn't
  /// a picture.
  Future<File> jpegAtMost(File source, Directory into, {int longest = 1600});
}

/// [ImageShrinker] with the pure-Dart `image` package, decoding and
/// encoding in an isolate so the screen doesn't stall.
class IsolateImageShrinker implements ImageShrinker {
  const IsolateImageShrinker();

  /// Quality of the JPEG made.
  static const quality = 85;

  @override
  Future<File> jpegAtMost(File source, Directory into, {int longest = 1600}) async {
    // Named by its source too: two pickers' files can share a basename.
    final name = '${p.basenameWithoutExtension(source.path)}_${source.path.hashCode.toRadixString(36)}.jpg';
    final target = p.join(into.path, name);
    final path = source.path;
    final written = await Isolate.run(() => _shrink(path, target, longest, into.path));
    return File(written);
  }

  /// The path written.
  static String _shrink(String path, String target, int longest, String intoPath) {
    final bytes = File(path).readAsBytesSync();
    // The decoders can throw on bytes that are no picture, as well as return null.
    img.Image? decoded;
    try {
      decoded = img.decodeImage(bytes);
    } catch (_) {
      decoded = null;
    }
    if (decoded == null) throw FormatException('Not a picture: ${p.basename(path)}');
    // Always encoded again, even a small JPEG with no EXIF: the decoder
    // keeps no XMP or IPTC segment, so none reaches the file written.
    // The orientation goes into the pixels before the EXIF is dropped.
    final upright = img.bakeOrientation(decoded);
    final uprightSide = upright.width > upright.height ? upright.width : upright.height;
    final scaled = uprightSide <= longest
        ? upright
        : img.copyResize(
            upright,
            width: upright.width >= upright.height ? longest : null,
            height: upright.height > upright.width ? longest : null,
            interpolation: img.Interpolation.average,
          );
    scaled.exif = img.ExifData();
    Directory(intoPath).createSync(recursive: true);
    File(target).writeAsBytesSync(img.encodeJpg(scaled, quality: quality));
    return target;
  }
}

/// An [ImageShrinker] for tests: gives the source back and logs it.
class FakeImageShrinker implements ImageShrinker {
  final shrunk = <String>[];

  @override
  Future<File> jpegAtMost(File source, Directory into, {int longest = 1600}) async {
    shrunk.add(source.path);
    return source;
  }
}
