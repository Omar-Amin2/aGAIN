import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:video_compress_next/video_compress_next.dart';

enum FormVideoFailure {
  libraryDenied,
  cameraDenied,
  cameraUnavailable,
  cameraRestricted,
  videoTooLong,
  videoTooLarge,
  unsupported,
  cancelled,
  failed,
}

class FormVideoException implements Exception {
  const FormVideoException(this.failure);
  final FormVideoFailure failure;

  @override
  String toString() => 'FormVideoException(${failure.name})';
}

/// Compressed 480p MP4 clip ready for upload and local playback.
class PreparedFormVideo {
  const PreparedFormVideo({
    required this.path,
    required this.bytes,
    required this.durationSec,
  });

  final String path;
  final Uint8List bytes;
  final double durationSec;
}

/// Picks or records an exercise clip, checks duration (<= 30 s), and
/// compresses it to a silent 480p H.264 MP4 (<= 12 MB).
class FormVideoService {
  FormVideoService({
    ImagePicker? picker,
    Future<VideoInfo> Function(String path)? getMediaInfo,
    Future<VideoInfo> Function(
      String path,
      CompressOptions options, {
      void Function(double progress)? onProgress,
    })? compress,
  })  : _picker = picker ?? ImagePicker(),
        _getMediaInfo = getMediaInfo ?? VideoCompressor.getMediaInfo,
        _compress = compress ?? _defaultCompress;

  @visibleForTesting
  factory FormVideoService.forTesting({
    ImagePicker? picker,
    Future<VideoInfo> Function(String path)? getMediaInfo,
    Future<VideoInfo> Function(
      String path,
      CompressOptions options, {
      void Function(double progress)? onProgress,
    })? compress,
  }) =>
      FormVideoService(picker: picker, getMediaInfo: getMediaInfo, compress: compress);

  static const maxDuration = Duration(seconds: 30);
  static const maxCameraDuration = Duration(seconds: 25);
  static const maxBytes = 12 * 1024 * 1024;

  // 480p @ 24 fps / 800 kbps keeps clips small (~2 MB for 20s) for fast
  // compression and upload while preserving clear joint visibility.
  static const _compressOptions = CompressOptions(
    maxShortSide: 480,
    maxFrameRate: 24,
    videoBitrate: 800_000,
    includeAudio: false,
    codec: VideoCodec.h264,
  );

  static Future<VideoInfo> _defaultCompress(
    String path,
    CompressOptions options, {
    void Function(double progress)? onProgress,
  }) async {
    final task = VideoCompressor.compress(path, options: options);
    final sub = onProgress == null ? null : task.progress.listen(onProgress);
    try {
      return await task.result;
    } finally {
      await sub?.cancel();
    }
  }

  final ImagePicker _picker;
  final Future<VideoInfo> Function(String path) _getMediaInfo;
  final Future<VideoInfo> Function(
    String path,
    CompressOptions options, {
    void Function(double progress)? onProgress,
  }) _compress;

  bool get cameraSupported => _picker.supportsImageSource(ImageSource.camera);

  /// Picks a clip from the photo library, or returns `null` if cancelled.
  Future<PreparedFormVideo?> pickFromLibrary({
    void Function(double progress)? onProgress,
  }) =>
      _pickAndPrepare(ImageSource.gallery, onProgress: onProgress);

  /// Records a clip up to 25 s with the camera, or returns `null` if cancelled.
  Future<PreparedFormVideo?> recordVideo({
    void Function(double progress)? onProgress,
  }) =>
      _pickAndPrepare(
        ImageSource.camera,
        maxCameraDuration: maxCameraDuration,
        onProgress: onProgress,
      );

  Future<PreparedFormVideo?> _pickAndPrepare(
    ImageSource source, {
    Duration? maxCameraDuration,
    void Function(double progress)? onProgress,
  }) async {
    final XFile? picked;
    try {
      picked = await _picker.pickVideo(
        source: source,
        maxDuration: maxCameraDuration,
      );
    } on PlatformException catch (e) {
      throw FormVideoException(_mapPickerError(e.code, source));
    }
    if (picked == null) return null;

    try {
      final sourceInfo = await _getMediaInfo(picked.path);
      if (sourceInfo.duration > maxDuration) {
        throw const FormVideoException(FormVideoFailure.videoTooLong);
      }
      final out = await _compress(picked.path, _compressOptions, onProgress: onProgress);
      final bytes = await File(out.path).readAsBytes();
      if (bytes.length > maxBytes) {
        throw const FormVideoException(FormVideoFailure.videoTooLarge);
      }
      final ms = out.duration.inMilliseconds > 0
          ? out.duration.inMilliseconds
          : sourceInfo.duration.inMilliseconds;
      if (ms <= 0) throw const FormVideoException(FormVideoFailure.unsupported);
      return PreparedFormVideo(
        path: out.path,
        bytes: bytes,
        durationSec: ms / 1000.0,
      );
    } on FormVideoException {
      rethrow;
    } on VideoCompressException catch (e) {
      throw FormVideoException(switch (e.error) {
        VideoCompressError.unsupported => FormVideoFailure.unsupported,
        VideoCompressError.cancelled => FormVideoFailure.cancelled,
        _ => FormVideoFailure.failed,
      });
    } on Object {
      throw const FormVideoException(FormVideoFailure.failed);
    }
  }

  static FormVideoFailure _mapPickerError(String code, ImageSource source) {
    final c = code.toLowerCase();
    if (source == ImageSource.camera) {
      if (c.contains('restricted')) return FormVideoFailure.cameraRestricted;
      if (c.contains('no_available_camera') || c.contains('camera_unavailable')) {
        return FormVideoFailure.cameraUnavailable;
      }
      if (c.contains('denied') || c.contains('permission')) {
        return FormVideoFailure.cameraDenied;
      }
    } else if (c.contains('denied') || c.contains('permission')) {
      return FormVideoFailure.libraryDenied;
    }
    return FormVideoFailure.failed;
  }
}
