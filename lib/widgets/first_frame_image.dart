import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';
import 'package:flutter/services.dart' show AssetBundle, rootBundle;
import '../l10n/l10n.dart';

/// The first frame of an image, as a still: a GIF or animated WebP shown
/// without playing, as a list thumbnail or with Reduce Motion on. A still
/// image is itself. [height] decodes it smaller (device pixels), as
/// `ResizeImage` does for other images.
@immutable
class FirstFrameImage extends ImageProvider<FirstFrameImage> {
  const FirstFrameImage.asset(String this.asset, {this.bundle, this.height}) : file = null;
  const FirstFrameImage.file(File this.file, {this.height})
      : asset = null,
        bundle = null;

  final String? asset;
  final AssetBundle? bundle;
  final File? file;
  final int? height;

  @override
  Future<FirstFrameImage> obtainKey(ImageConfiguration configuration) =>
      SynchronousFuture<FirstFrameImage>(this);

  @override
  ImageStreamCompleter loadImage(FirstFrameImage key, ImageDecoderCallback decode) =>
      OneFrameImageStreamCompleter(
        _load(decode),
        informationCollector: () => [DiagnosticsProperty<ImageProvider>(tr('Image provider'), this)],
      );

  Future<ImageInfo> _load(ImageDecoderCallback decode) async {
    final buffer = asset != null
        ? await (bundle ?? rootBundle).loadBuffer(asset!)
        : await ui.ImmutableBuffer.fromFilePath(file!.path);
    final h = height;
    final codec = await decode(
      buffer,
      getTargetSize: h == null ? null : (_, _) => ui.TargetImageSize(height: h),
    );
    try {
      final frame = await codec.getNextFrame();
      return ImageInfo(image: frame.image);
    } finally {
      codec.dispose();
    }
  }

  @override
  bool operator ==(Object other) =>
      other is FirstFrameImage &&
      other.asset == asset &&
      other.bundle == bundle &&
      other.file?.path == file?.path &&
      other.height == height;

  @override
  int get hashCode => Object.hash(asset, bundle, file?.path, height);

  @override
  String toString() =>
      '${objectRuntimeType(this, 'FirstFrameImage')}(${asset ?? file?.path}, height: $height)';
}
