import 'dart:io';
import 'dart:isolate';

import 'package:image/image.dart' as img;
import 'package:path/path.dart' as p;

/// Makes a photo small enough to share with a coach: a JPEG whose longest
/// side is at most 1600 px (decisions.md, coach-4 T5).
abstract interface class ImageShrinker {
  /// [source] itself when it is a JPEG at most [longest] px on its long
  /// side; else a JPEG (quality 85) of it, scaled to [longest] on the long
  /// side, written into [into]. Throws a [FormatException] for a file that
  /// isn't a picture.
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
    return written == null ? source : File(written);
  }

  /// The path written, or null when [path] is fine as it is.
  static String? _shrink(String path, String target, int longest, String intoPath) {
    final bytes = File(path).readAsBytesSync();
    final isJpeg = bytes.length > 2 && bytes[0] == 0xFF && bytes[1] == 0xD8;
    // The decoders can throw on bytes that are no picture, as well as return null.
    img.Image? decoded;
    try {
      decoded = img.decodeImage(bytes);
    } catch (_) {
      decoded = null;
    }
    if (decoded == null) throw FormatException('Not a picture: ${p.basename(path)}');
    final side = decoded.width > decoded.height ? decoded.width : decoded.height;
    // Untouched only when there is no EXIF at all (a camera's carries the
    // location); anything else is re-encoded without it.
    if (isJpeg && side <= longest && decoded.exif.isEmpty) return null;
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
