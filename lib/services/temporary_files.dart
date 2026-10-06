import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

/// The app's temporary folder (Android's cache, iOS's `tmp`): nothing the
/// lifter keeps lives there, but copies of their data do. share_plus
/// copies every shared file into it (on Android, `cache/share_plus`, kept
/// until the next share), the file picker copies picked files into it, and
/// the app writes its exports, backups and shared routines there for the
/// share sheet.
class TemporaryFiles {
  /// [directory] stands in for the platform's folder (tests).
  const TemporaryFiles({Future<Directory> Function()? directory}) : _directory = directory;

  final Future<Directory> Function()? _directory;

  /// Deletes everything in the folder ("Erase all data", so the phone is
  /// left as a fresh install). Every entry is tried; the first failure is
  /// rethrown after.
  Future<void> clear() async {
    final dir = await (_directory?.call() ?? getTemporaryDirectory());
    if (!await dir.exists()) return;
    Object? failure;
    await for (final entry in dir.list(followLinks: false)) {
      try {
        await entry.delete(recursive: true);
      } catch (e) {
        debugPrint('Temporary files: ${entry.path} not removed: $e');
        failure ??= e;
      }
    }
    if (failure != null) throw failure;
  }
}
