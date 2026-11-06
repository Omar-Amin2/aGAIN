import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// A file the lifter picked, read into memory.
class PickedDocument {
  const PickedDocument({required this.name, required this.bytes});
  final String name;
  final Uint8List bytes;
}

/// A picked file over the `maxBytes` its caller takes, refused before it is
/// read into memory.
class DocumentTooLarge implements Exception {
  const DocumentTooLarge(this.bytes);
  final int bytes;

  @override
  String toString() => 'DocumentTooLarge($bytes)';
}

/// Lets the lifter pick a file to import. An interface, so tests can hand
/// over a fixture instead of opening the system picker.
abstract class DocumentPicker {
  /// The picked file, or null if the picker was closed. A file over
  /// [maxBytes] throws [DocumentTooLarge] without being read.
  Future<PickedDocument?> pickDocument({int? maxBytes});
}

/// The system file picker (`file_selector`): Android's document picker
/// (the Storage Access Framework, so no storage permission) and iOS's
/// Files. Every file type is offered, because a CSV shared from Drive or
/// mail often arrives as text/plain or with no type; the importer reads the
/// content to tell what it is.
class SystemDocumentPicker implements DocumentPicker {
  const SystemDocumentPicker();

  @override
  Future<PickedDocument?> pickDocument({int? maxBytes}) async {
    final file = await openFile();
    if (file == null) return null;
    try {
      final size = await file.length();
      if (maxBytes != null && size > maxBytes) throw DocumentTooLarge(size);
      return PickedDocument(name: file.name, bytes: await file.readAsBytes());
    } finally {
      try {
        await deleteTemporaryCopy(file.path, await getTemporaryDirectory());
      } catch (e) {
        debugPrint('Picked file copy not removed: $e');
      }
    }
  }

  /// Deletes [path] if it is a copy the picker made in [temporary] (Android
  /// copies each picked file to `cache/<uuid>/<name>` and never removes it,
  /// so a picked backup would stay there whole), with its folder once
  /// empty. A file anywhere else (the lifter's own) is never touched.
  /// Returns whether it deleted it. The copy of a file another app opened
  /// in this one goes the same way (`PlatformOpenedFiles.read`).
  static Future<bool> deleteTemporaryCopy(String path, Directory temporary) async {
    final file = File(path);
    if (path.isEmpty || !await file.exists() || !await temporary.exists()) return false;
    final tmp = await temporary.resolveSymbolicLinks();
    final real = await file.resolveSymbolicLinks();
    if (!p.isWithin(tmp, real)) return false;
    await File(real).delete();
    final folder = Directory(p.dirname(real));
    if (p.isWithin(tmp, folder.path) && await folder.list().isEmpty) await folder.delete();
    return true;
  }
}
