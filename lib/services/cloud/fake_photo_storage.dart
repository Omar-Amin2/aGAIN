import 'dart:io';
import 'dart:typed_data';

import 'photo_storage.dart';

/// An in-memory [PhotoStorage] that refuses what storage.rules refuses (an
/// image type it doesn't take, an empty or too large file, a revoked
/// account), for tests: no network.
class FakePhotoStorage implements PhotoStorage {
  /// Stored objects by path: the bytes and their content type.
  final objects = <String, ({Uint8List bytes, String contentType})>{};

  /// Every call fails as if there were no network.
  bool offline = false;

  final _denied = <String>{};
  final _failures = <PhotoStorageErrorKind>[];

  int uploads = 0;
  int downloads = 0;
  int deletes = 0;

  /// The next call fails with [kind].
  void failNext(PhotoStorageErrorKind kind) => _failures.add(kind);

  /// Awaited at the start of each upload, before anything is stored: a test
  /// holds an upload in flight with it.
  Future<void> Function(String photoId)? beforeUpload;

  /// Awaited at the start of each delete, before anything is removed: a test
  /// holds a purge in the middle of its deletes with it.
  Future<void> Function(String photoId)? beforeDelete;

  /// Every call for [uid] is refused (signed out on the server).
  void revokeAccess(String uid) => _denied.add(uid);

  /// The images stored for [uid], by photo id.
  Map<String, Uint8List> imagesOf(String uid) {
    final prefix = '${PhotoStorage.folderOf(uid)}/';
    return {
      for (final e in objects.entries)
        if (e.key.startsWith(prefix)) e.key.substring(prefix.length): e.value.bytes,
    };
  }

  /// Stores an image directly (existing server state).
  void seed(String uid, String photoId, List<int> bytes, {String contentType = 'image/jpeg'}) =>
      objects[PhotoStorage.pathOf(uid, photoId)] = (bytes: Uint8List.fromList(bytes), contentType: contentType);

  void _gate(String uid) {
    if (offline) throw const PhotoStorageException(PhotoStorageErrorKind.network, 'offline');
    if (_failures.isNotEmpty) throw PhotoStorageException(_failures.removeAt(0), 'injected');
    if (_denied.contains(uid)) throw const PhotoStorageException(PhotoStorageErrorKind.denied, 'revoked');
  }

  @override
  Future<void> upload(String uid, String photoId, File file, {required String contentType}) async {
    await beforeUpload?.call(photoId);
    _gate(uid);
    // Synchronous, so a test's fake time needs no real I/O to finish.
    final bytes = file.readAsBytesSync();
    if (!RegExp(r'^image/(jpeg|png|heic|heif|webp|gif)$').hasMatch(contentType)) {
      throw PhotoStorageException(PhotoStorageErrorKind.denied, 'content type $contentType');
    }
    if (bytes.isEmpty || bytes.length >= PhotoStorage.maxBytes) {
      throw PhotoStorageException(PhotoStorageErrorKind.denied, '${bytes.length} bytes');
    }
    if (!RegExp(r'^[A-Za-z0-9-]{1,64}$').hasMatch(photoId)) {
      throw PhotoStorageException(PhotoStorageErrorKind.denied, 'id $photoId');
    }
    objects[PhotoStorage.pathOf(uid, photoId)] = (bytes: bytes, contentType: contentType);
    uploads++;
  }

  @override
  Future<void> download(String uid, String photoId, File into) async {
    _gate(uid);
    final object = objects[PhotoStorage.pathOf(uid, photoId)];
    if (object == null) throw const PhotoStorageException(PhotoStorageErrorKind.notFound);
    into.writeAsBytesSync(object.bytes, flush: true);
    downloads++;
  }

  @override
  Future<void> delete(String uid, String photoId) async {
    await beforeDelete?.call(photoId);
    _gate(uid);
    if (objects.remove(PhotoStorage.pathOf(uid, photoId)) != null) deletes++;
  }

  @override
  Future<int> deleteAll(String uid) async {
    _gate(uid);
    final prefix = '${PhotoStorage.folderOf(uid)}/';
    final paths = [for (final path in objects.keys) if (path.startsWith(prefix)) path];
    for (final path in paths) {
      objects.remove(path);
      deletes++;
    }
    return paths.length;
  }
}
