import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// Why the camera or the library didn't open. [cameraRestricted] is iOS's
/// Screen Time or device-profile block, which its Settings switch can't lift.
enum PhotoFailure { cameraDenied, libraryDenied, cameraUnavailable, cameraRestricted, unknown }

class PhotoException implements Exception {
  const PhotoException(this.failure, [this.detail]);
  final PhotoFailure failure;
  final String? detail;
}

/// Captures/picks machine photos and stores them in the app's documents
/// directory. Only a path *relative* to that directory is persisted, since
/// the absolute container path can change across iOS app updates.
///
/// It also opens the camera and library for progress photos, which
/// `ProgressPhotoStore` keeps.
class PhotoService {
  PhotoService._(this._docsDir, [ImagePicker? picker]) : _picker = picker ?? ImagePicker();

  /// For tests: a service rooted in [documents] (the system temp folder by
  /// default), picking through [picker] (a fake, as the real one needs a
  /// phone).
  @visibleForTesting
  factory PhotoService.forTesting([Directory? documents, ImagePicker? picker]) =>
      PhotoService._(documents ?? Directory.systemTemp, picker);

  static const folder = 'machine_photos';

  final Directory _docsDir;
  final ImagePicker _picker;

  /// The app's documents folder, which stored relative paths start from.
  Directory get documents => _docsDir;

  static Future<PhotoService> init() async =>
      PhotoService._(await getApplicationDocumentsDirectory())..emptyRemoved();

  /// Where a photo taken off an exercise, or replaced, waits for its Undo
  /// ([setAside]): beside [folder], not in it, so no backup carries it, and
  /// emptied at launch ([emptyRemoved]), so a photo whose Undo never came
  /// (the app closed first) is still deleted.
  static const removedFolder = 'machine_photos_removed';

  /// The folder the photos are kept in (a backup copies it whole).
  Directory get directory => Directory(p.join(_docsDir.path, folder));

  File? resolve(String? relativePath) {
    if (relativePath == null || relativePath.isEmpty) return null;
    final f = File(p.join(_docsDir.path, relativePath));
    return f.existsSync() ? f : null;
  }

  bool get cameraSupported => _picker.supportsImageSource(ImageSource.camera);

  /// Returns the stored relative path, or null if the user cancelled.
  /// Throws [PhotoException] on permission problems.
  Future<String?> pickAndStore(ImageSource source, String exerciseId) async {
    final XFile? picked;
    try {
      picked = await _picker.pickImage(
        source: source,
        maxWidth: 1600,
        maxHeight: 1600,
        imageQuality: 85,
      );
    } on PlatformException catch (e) {
      throw PhotoException(_mapError(e.code, source), e.message);
    }
    if (picked == null) return null;

    final dir = Directory(p.join(_docsDir.path, folder));
    if (!dir.existsSync()) dir.createSync(recursive: true);
    final ext = p.extension(picked.path).isEmpty ? '.jpg' : p.extension(picked.path);
    final relative =
        p.join(folder, '${exerciseId}_${DateTime.now().millisecondsSinceEpoch}$ext');
    await File(picked.path).copy(p.join(_docsDir.path, relative));
    return relative;
  }

  /// A progress photo from the front camera, as compressed as the library
  /// ones, or null if the lifter backed out. The file is the picker's
  /// temporary copy. Throws [PhotoException] on permission problems.
  Future<XFile?> takeProgressPhoto() => _guard(
        ImageSource.camera,
        () => _picker.pickImage(
          source: ImageSource.camera,
          preferredCameraDevice: CameraDevice.front,
          imageQuality: 85,
          maxWidth: 1440,
        ),
      );

  /// A profile photo from the front camera: at most 512 px on the longest
  /// side (what the coach and the client see in a circle), or null if the
  /// lifter backed out. Throws [PhotoException] on permission problems.
  Future<XFile?> takeAvatarPhoto() => _guard(
        ImageSource.camera,
        () => _picker.pickImage(
          source: ImageSource.camera,
          preferredCameraDevice: CameraDevice.front,
          imageQuality: 85,
          maxWidth: 512,
          maxHeight: 512,
        ),
      );

  /// A profile photo from the library, compressed as [takeAvatarPhoto]'s.
  Future<XFile?> chooseAvatarPhoto() => _guard(
        ImageSource.gallery,
        () => _picker.pickImage(source: ImageSource.gallery, imageQuality: 85, maxWidth: 512, maxHeight: 512),
      );

  /// Up to [limit] photos from the library; empty if the lifter backed out.
  /// Throws [PhotoException] on permission problems.
  Future<List<XFile>> chooseProgressPhotos({required int limit}) => _guard(
        ImageSource.gallery,
        () => _picker.pickMultiImage(limit: limit, imageQuality: 85, maxWidth: 1440),
      );

  /// One photo from the library, compressed as [chooseProgressPhotos]'
  /// are (Measures' sheet adds one to the entry it logs); null if the
  /// lifter backed out. Throws [PhotoException] on permission problems.
  Future<XFile?> chooseProgressPhoto() => _guard(
        ImageSource.gallery,
        () => _picker.pickImage(source: ImageSource.gallery, imageQuality: 85, maxWidth: 1440),
      );

  static Future<T> _guard<T>(ImageSource source, Future<T> Function() pick) async {
    try {
      return await pick();
    } on PlatformException catch (e) {
      throw PhotoException(_mapError(e.code, source), e.message);
    }
  }

  Future<void> delete(String? relativePath) async {
    final f = resolve(relativePath);
    if (f != null) await f.delete();
  }

  File _aside(String relativePath) => File(p.join(_docsDir.path, removedFolder, p.basename(relativePath)));

  /// Moves the photo at [relativePath] aside ([removedFolder]) while its
  /// Undo shows; [putBack] returns it, [forget] deletes it.
  void setAside(String relativePath) {
    final f = resolve(relativePath);
    if (f == null) return;
    final aside = _aside(relativePath)..parent.createSync(recursive: true);
    try {
      f.renameSync(aside.path);
    } on FileSystemException catch (e) {
      // On Windows an open Image.file decoder handle can block renameSync; copy
      // aside so Undo still works and delete the original best-effort.
      try {
        f.copySync(aside.path);
        try {
          f.deleteSync();
        } on FileSystemException catch (_) {}
      } on FileSystemException catch (_) {
        // It stays where it was; [forget] deletes it there.
        debugPrint('Machine photos: could not set $relativePath aside: $e');
      }
    }
  }

  /// Puts back at [relativePath] a photo [setAside] moved.
  void putBack(String relativePath) {
    final aside = _aside(relativePath);
    final target = File(p.join(_docsDir.path, relativePath));
    if (!aside.existsSync()) return;
    if (target.existsSync()) {
      try {
        aside.deleteSync();
      } on FileSystemException catch (_) {}
      return;
    }
    target.parent.createSync(recursive: true);
    aside.renameSync(target.path);
  }

  /// Deletes a photo [setAside] moved (or failed to move): its Undo is gone.
  Future<void> forget(String relativePath) async {
    for (final f in [_aside(relativePath), File(p.join(_docsDir.path, relativePath))]) {
      try {
        if (f.existsSync()) await f.delete();
      } on FileSystemException catch (e) {
        debugPrint('Machine photos: could not delete ${f.path}: $e');
      }
    }
  }

  /// Deletes every photo set aside: their Undo went with the app that
  /// offered it.
  void emptyRemoved() {
    final dir = Directory(p.join(_docsDir.path, removedFolder));
    try {
      if (dir.existsSync()) dir.deleteSync(recursive: true);
    } on FileSystemException catch (e) {
      debugPrint('Machine photos: could not empty $removedFolder: $e');
    }
  }

  /// Deletes every stored machine photo and InBody sheet ("Erase all data").
  Future<void> deleteAll() async {
    for (final name in [folder, sheetFolder]) {
      final dir = Directory(p.join(_docsDir.path, name));
      if (await dir.exists()) await dir.delete(recursive: true);
    }
    emptyRemoved();
  }

  /// Where the InBody sheets' photos are kept (decisions, 18 Oct): on this
  /// phone only, one per scan, `<scan id>.jpg`. Never uploaded, and not in
  /// the backup file or Android's backups.
  static const sheetFolder = 'inbody_sheets';

  /// A photo of an InBody sheet, from the back camera, large enough for
  /// its small print to be read.
  Future<XFile?> takeSheetPhoto() => _guard(
        ImageSource.camera,
        () => _picker.pickImage(source: ImageSource.camera, imageQuality: 90, maxWidth: 2400, maxHeight: 2400),
      );

  /// A photo of an InBody sheet from the library.
  Future<XFile?> chooseSheetPhoto() => _guard(
        ImageSource.gallery,
        () => _picker.pickImage(source: ImageSource.gallery, imageQuality: 90, maxWidth: 2400, maxHeight: 2400),
      );

  File _sheet(String scanId) => File(p.join(_docsDir.path, sheetFolder, '$scanId.jpg'));

  /// The scan [scanId]'s sheet photo on this phone; null when there is none
  /// (typed in, deleted, or synced from another phone).
  File? sheetPhotoOf(String scanId) {
    final f = _sheet(scanId);
    return f.existsSync() ? f : null;
  }

  /// Keeps a copy of [path] as the scan [scanId]'s sheet photo. Sync, as
  /// the progress photos' copies are: one photo of a few hundred KB.
  void keepSheetPhoto(String scanId, String path) {
    final f = _sheet(scanId);
    f.parent.createSync(recursive: true);
    File(path).copySync(f.path);
  }

  /// Deletes the scan [scanId]'s sheet photo, if it has one.
  void deleteSheetPhoto(String scanId) {
    final f = _sheet(scanId);
    if (f.existsSync()) f.deleteSync();
  }

  static PhotoFailure _mapError(String code, ImageSource source) {
    switch (code) {
      case 'camera_access_denied':
        return PhotoFailure.cameraDenied;
      case 'photo_access_denied':
        return PhotoFailure.libraryDenied;
      case 'no_available_camera':
        return PhotoFailure.cameraUnavailable;
      case 'camera_access_restricted':
        return PhotoFailure.cameraRestricted;
      default:
        // Not a denial: the app declares no camera permission on Android
        // (the system camera and photo picker need none), so "allow camera
        // access" would point at a switch that isn't there.
        return PhotoFailure.unknown;
    }
  }
}
