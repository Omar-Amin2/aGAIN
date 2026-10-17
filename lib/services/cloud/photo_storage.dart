import 'dart:async';
import 'dart:io';

import 'package:firebase_storage/firebase_storage.dart';
import 'package:path/path.dart' as p;

/// Where progress-photo backup (Pro, `PhotoBackup`) keeps the images: Cloud
/// Storage for Firebase, one object per photo at `users/{uid}/photos/{id}`
/// in the project's default bucket (docs/plan/store-setup.md §8.1).
/// storage.rules lets only the signed-in owner read, write or delete there,
/// and only images under [maxBytes].
///
/// [FirebasePhotoStorage] is the real one; `FakePhotoStorage` keeps the
/// objects in memory and refuses what the rules refuse, for tests. Every call
/// fails only with [PhotoStorageException].
abstract class PhotoStorage {
  /// The most an image may weigh: must match storage.rules. The picker's
  /// 1440 px JPEGs are a few hundred KB, so only an odd file reaches it.
  static const maxBytes = 10 * 1024 * 1024;

  /// The object path of [photoId]'s image.
  static String pathOf(String uid, String photoId) => 'users/$uid/photos/$photoId';

  /// The folder every image of [uid] is in.
  static String folderOf(String uid) => 'users/$uid/photos';

  /// The image type storage.rules accepts for a file named [path], or null
  /// for one it doesn't (it is then never uploaded).
  static String? contentTypeFor(String path) => switch (p.extension(path).toLowerCase()) {
    '.jpg' || '.jpeg' => 'image/jpeg',
    '.png' => 'image/png',
    '.heic' => 'image/heic',
    '.heif' => 'image/heif',
    '.webp' => 'image/webp',
    '.gif' => 'image/gif',
    _ => null,
  };

  /// Uploads [file] as [photoId]'s image, replacing any.
  Future<void> upload(String uid, String photoId, File file, {required String contentType});

  /// Downloads [photoId]'s image into [into] (its folder exists).
  /// [PhotoStorageErrorKind.notFound] when there is none.
  Future<void> download(String uid, String photoId, File into);

  /// Deletes [photoId]'s image; one already gone counts as deleted.
  Future<void> delete(String uid, String photoId);

  /// Deletes every image of [uid] (account deletion, turning photo backup
  /// off) and returns how many there were. Safe to run again. No folder, or
  /// no bucket yet (store-setup.md §8.1), counts as none.
  Future<int> deleteAll(String uid);
}

enum PhotoStorageErrorKind {
  /// No network, a timeout, the service unavailable or out of quota: retry
  /// later.
  network,

  /// No such image.
  notFound,

  /// The rules refused it (signed out, not the owner, not an image, too
  /// large).
  denied,

  /// Anything else.
  other,
}

class PhotoStorageException implements Exception {
  const PhotoStorageException(this.kind, [this.detail]);

  final PhotoStorageErrorKind kind;
  final String? detail;

  bool get isTransient => kind == PhotoStorageErrorKind.network || kind == PhotoStorageErrorKind.other;

  @override
  String toString() => 'PhotoStorageException(${kind.name}${detail == null ? '' : ': $detail'})';
}

/// [PhotoStorage] on Cloud Storage for Firebase.
///
/// The SDK retries a failed transfer by itself for up to 10 minutes; that
/// is cut to [retryFor], so a pass offline ends and the next one (after the
/// next sync, money.md §3.7) tries again. Each call also has [timeout].
class FirebasePhotoStorage implements PhotoStorage {
  FirebasePhotoStorage({
    FirebaseStorage? storage,
    this.retryFor = const Duration(minutes: 1),
    this.timeout = const Duration(minutes: 3),
  }) : _override = storage;

  final FirebaseStorage? _override;
  final Duration retryFor;
  final Duration timeout;
  var _configured = false;

  FirebaseStorage get _storage {
    final s = _override ?? FirebaseStorage.instance;
    if (!_configured) {
      _configured = true;
      s
        ..setMaxUploadRetryTime(retryFor)
        ..setMaxDownloadRetryTime(retryFor)
        ..setMaxOperationRetryTime(retryFor);
    }
    return s;
  }

  Reference _ref(String uid, String photoId) => _storage.ref(PhotoStorage.pathOf(uid, photoId));

  @override
  Future<void> upload(String uid, String photoId, File file, {required String contentType}) =>
      _guard(() async {
        await _ref(uid, photoId).putFile(file, SettableMetadata(contentType: contentType)).timeout(timeout);
      });

  @override
  Future<void> download(String uid, String photoId, File into) => _guard(() async {
    await _ref(uid, photoId).writeToFile(into).timeout(timeout);
  });

  @override
  Future<void> delete(String uid, String photoId) => _guard(() async {
    try {
      await _ref(uid, photoId).delete().timeout(timeout);
    } on FirebaseException catch (e) {
      if (e.code != 'object-not-found') rethrow;
    }
  });

  @override
  Future<int> deleteAll(String uid) => _guard(() async {
    final ListResult listed;
    try {
      listed = await _storage.ref(PhotoStorage.folderOf(uid)).listAll().timeout(timeout);
    } on FirebaseException catch (e) {
      // Nothing to delete: an account that never backed up a photo is still
      // deleted, or turns backup off, while Storage isn't set up.
      if (kindFor(e.code) == PhotoStorageErrorKind.notFound) return 0;
      rethrow;
    }
    for (final item in listed.items) {
      try {
        await item.delete().timeout(timeout);
      } on FirebaseException catch (e) {
        if (e.code != 'object-not-found') rethrow;
      }
    }
    return listed.items.length;
  });

  static Future<T> _guard<T>(Future<T> Function() body) async {
    try {
      return await body();
    } on FirebaseException catch (e) {
      throw PhotoStorageException(kindFor(e.code), 'storage/${e.code}');
    } on TimeoutException {
      throw const PhotoStorageException(PhotoStorageErrorKind.network, 'timeout');
    } on FileSystemException catch (e) {
      throw PhotoStorageException(PhotoStorageErrorKind.other, '$e');
    }
  }

  /// Cloud Storage's error codes (firebase_storage), as kinds.
  static PhotoStorageErrorKind kindFor(String code) => switch (code) {
    'retry-limit-exceeded' || 'quota-exceeded' || 'canceled' || 'unavailable' || 'deadline-exceeded' =>
      PhotoStorageErrorKind.network,
    'object-not-found' || 'bucket-not-found' => PhotoStorageErrorKind.notFound,
    'unauthorized' || 'unauthenticated' || 'permission-denied' => PhotoStorageErrorKind.denied,
    _ => PhotoStorageErrorKind.other,
  };
}
