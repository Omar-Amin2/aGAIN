import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'inbody_sheet_parser.dart';

/// Why a photo's text couldn't be read.
enum SheetReadFailure {
  /// Not an image the phone can open.
  unreadable,

  /// Android: Play services hasn't installed the text model yet (a new
  /// install offline). Trying again later works.
  unavailable,

  /// Anything else, including a phone with no text recognition.
  failed,
}

class SheetReadException implements Exception {
  const SheetReadException(this.failure, [this.detail]);
  final SheetReadFailure failure;
  final String? detail;

  @override
  String toString() => 'SheetReadException($failure, $detail)';
}

/// Reads the lines of text on a photo, on the phone (decisions, 18 Oct):
/// Apple Vision on iOS, ML Kit through Play services on Android. Nothing
/// leaves the phone.
abstract interface class SheetTextReader {
  /// The lines on the image at [path]. Throws a [SheetReadException].
  Future<List<OcrLine>> read(String path);
}

/// [SheetTextReader] on the platform channel `workout_tracker/text_recognition`
/// (`TextRecognitionChannel` in ios/Runner/AppDelegate.swift,
/// `registerTextRecognition` in MainActivity.kt).
class MethodChannelSheetTextReader implements SheetTextReader {
  const MethodChannelSheetTextReader();

  @visibleForTesting
  static const channel = MethodChannel('workout_tracker/text_recognition');

  @override
  Future<List<OcrLine>> read(String path) async {
    final List<Object?>? raw;
    try {
      raw = await channel.invokeListMethod<Object?>('recognize', path);
    } on PlatformException catch (e) {
      throw SheetReadException(
          switch (e.code) {
            'unreadable' => SheetReadFailure.unreadable,
            'unavailable' => SheetReadFailure.unavailable,
            _ => SheetReadFailure.failed,
          },
          e.message);
    } on MissingPluginException catch (e) {
      throw SheetReadException(SheetReadFailure.failed, e.message);
    }
    return [
      for (final l in raw ?? const [])
        if (l is Map && l['t'] is String) OcrLine.fromJson(l),
    ];
  }
}
