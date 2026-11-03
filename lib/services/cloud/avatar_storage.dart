import 'dart:async';
import 'dart:io';

import 'package:firebase_storage/firebase_storage.dart';
import 'package:path/path.dart' as p;

import '../../cloud/cloud_bootstrap.dart';
import 'photo_storage.dart';

/// Profile photos (spec §4): one JPEG of at most 512 px per version at
/// `users/{uid}/avatar/{version}.jpg`, the version being
/// `profiles/{uid}.photoVersion`. A new photo is a new version, so a phone
/// that cached the old one never shows it for the new number, and the cache
/// needs no expiry. Every call fails only with [PhotoStorageException].
///
/// The local cache and the version cleanup live here once; [AvatarStorage.put],
/// [AvatarStorage.fetch], [AvatarStorage.removeBelow] and [AvatarStorage.wipe]
/// are the bucket's side, which [FirebaseAvatarStorage] and
/// `FakeAvatarStorage` each do.
abstract class AvatarStorage {
  AvatarStorage(this.documents);

  /// The most a photo may weigh: must match storage.rules. A 512 px JPEG is
  /// a few tens of KB.
  static const maxBytes = 1024 * 1024;

  /// The object path of [uid]'s photo [version].
  static String pathOf(String uid, int version) => 'users/$uid/avatar/$version.jpg';

  /// The folder every photo of [uid] is in.
  static String folderOf(String uid) => 'users/$uid/avatar';

  /// The app's documents folder; photos are cached in `avatars` inside it.
  final Directory documents;

  /// Where [uid]'s photo [version] is kept on this phone.
  File localFile(String uid, int version) => File(p.join(documents.path, 'avatars', '${uid}_$version.jpg'));

  /// The photo if it is already on this phone, without waiting.
  File? local(String uid, int version) {
    final f = localFile(uid, version);
    return f.existsSync() ? f : null;
  }

  /// Uploads [jpeg] as [uid]'s photo [version], keeps it as the local copy
  /// (the lifter's own phone never downloads what it just sent) and deletes
  /// the versions below it.
  Future<void> upload(String uid, int version, File jpeg) async {
    final size = jpeg.lengthSync();
    if (size == 0 || size >= maxBytes) {
      throw PhotoStorageException(PhotoStorageErrorKind.denied, '$size bytes');
    }
    await put(uid, version, jpeg);
    final f = localFile(uid, version)..parent.createSync(recursive: true);
    jpeg.copySync(f.path);
    _forgetLocalBelow(uid, version);
    try {
      await removeBelow(uid, version);
    } on PhotoStorageException {
      // The new photo is up; an old one left over is harmless and goes with
      // the next upload or the account.
    }
  }

  /// The local file of [uid]'s photo [version], downloaded once; null when
  /// there is none, or the phone is offline with nothing cached.
  Future<File?> cached(String uid, int version) async {
    final have = local(uid, version);
    if (have != null) return have;
    // The same photo twice on one screen shares one download: two writers
    // on one temp file would break each other's rename.
    final key = '$uid/$version';
    final running = _inFlight[key];
    if (running != null) return running;
    final download = _download(uid, version);
    _inFlight[key] = download;
    try {
      return await download;
    } finally {
      _inFlight.remove(key);
    }
  }

  final _inFlight = <String, Future<File?>>{};

  Future<File?> _download(String uid, int version) async {
    final f = localFile(uid, version);
    final part = File('${f.path}.part');
    try {
      part.parent.createSync(recursive: true);
      await fetch(uid, version, part);
      // A download that stops half way never becomes the cache.
      return part.renameSync(f.path);
    } on PhotoStorageException {
      return null;
    } on FileSystemException {
      return null;
    } finally {
      try {
        if (part.existsSync()) part.deleteSync();
      } on FileSystemException {
        // Nothing to do about a temp file that stays.
      }
    }
  }

  /// Deletes every photo of [uid], remote and cached (account deletion).
  Future<void> deleteAll(String uid) async {
    await wipe(uid);
    final dir = Directory(p.join(documents.path, 'avatars'));
    if (!dir.existsSync()) return;
    for (final f in dir.listSync().whereType<File>()) {
      if (p.basename(f.path).startsWith('${uid}_')) f.deleteSync();
    }
  }

  void _forgetLocalBelow(String uid, int version) {
    final dir = Directory(p.join(documents.path, 'avatars'));
    if (!dir.existsSync()) return;
    final pattern = RegExp('^${RegExp.escape(uid)}_([0-9]+)\\.jpg\$');
    for (final f in dir.listSync().whereType<File>()) {
      final v = int.tryParse(pattern.firstMatch(p.basename(f.path))?.group(1) ?? '');
      if (v != null && v < version) f.deleteSync();
    }
  }

  /// Stores [jpeg] as the object for [version] (`image/jpeg`).
  Future<void> put(String uid, int version, File jpeg);

  /// Downloads [version]'s object into [into]; [PhotoStorageErrorKind.notFound]
  /// when there is none.
  Future<void> fetch(String uid, int version, File into);

  /// Deletes the objects of [uid] with a version below [version].
  Future<void> removeBelow(String uid, int version);

  /// Deletes every object of [uid]; none (or no bucket yet) counts as done.
  Future<void> wipe(String uid);
}

/// The version in an object name like `12.jpg`, or null for any other.
int? avatarVersionOf(String name) {
  final m = RegExp(r'^([0-9]{1,13})\.jpg$').firstMatch(name);
  return m == null ? null : int.parse(m.group(1)!);
}

/// [AvatarStorage] on Cloud Storage for Firebase. Firebase is touched only
/// once [CloudBootstrap] is ready; before that a call fails as offline.
class FirebaseAvatarStorage extends AvatarStorage {
  FirebaseAvatarStorage(
    this._cloud,
    super.documents, {
    this.retryFor = const Duration(seconds: 30),
    this.timeout = const Duration(minutes: 1),
  });

  final CloudBootstrap _cloud;
  final Duration retryFor;
  final Duration timeout;
  var _configured = false;

  Future<FirebaseStorage> _storage() async {
    if (!await _cloud.ready) throw const PhotoStorageException(PhotoStorageErrorKind.network, 'cloud unavailable');
    final s = FirebaseStorage.instance;
    if (!_configured) {
      _configured = true;
      s
        ..setMaxUploadRetryTime(retryFor)
        ..setMaxDownloadRetryTime(retryFor)
        ..setMaxOperationRetryTime(retryFor);
    }
    return s;
  }

  @override
  Future<void> put(String uid, int version, File jpeg) => _guard(() async {
    final s = await _storage();
    await s
        .ref(AvatarStorage.pathOf(uid, version))
        .putFile(jpeg, SettableMetadata(contentType: 'image/jpeg'))
        .timeout(timeout);
  });

  @override
  Future<void> fetch(String uid, int version, File into) => _guard(() async {
    final s = await _storage();
    await s.ref(AvatarStorage.pathOf(uid, version)).writeToFile(into).timeout(timeout);
  });

  @override
  Future<void> removeBelow(String uid, int version) => _deleteWhere(uid, (v) => v < version);

  @override
  Future<void> wipe(String uid) => _deleteWhere(uid, (_) => true);

  Future<void> _deleteWhere(String uid, bool Function(int) test) => _guard(() async {
    final s = await _storage();
    final ListResult listed;
    try {
      listed = await s.ref(AvatarStorage.folderOf(uid)).listAll().timeout(timeout);
    } on FirebaseException catch (e) {
      // No folder, or no bucket yet: nothing to delete.
      if (FirebasePhotoStorage.kindFor(e.code) == PhotoStorageErrorKind.notFound) return;
      rethrow;
    }
    for (final item in listed.items) {
      final v = avatarVersionOf(item.name);
      if (v == null || !test(v)) continue;
      try {
        await item.delete().timeout(timeout);
      } on FirebaseException catch (e) {
        if (e.code != 'object-not-found') rethrow;
      }
    }
  });

  static Future<T> _guard<T>(Future<T> Function() body) async {
    try {
      return await body();
    } on FirebaseException catch (e) {
      throw PhotoStorageException(FirebasePhotoStorage.kindFor(e.code), 'storage/${e.code}');
    } on TimeoutException {
      throw const PhotoStorageException(PhotoStorageErrorKind.network, 'timeout');
    } on FileSystemException catch (e) {
      throw PhotoStorageException(PhotoStorageErrorKind.other, '$e');
    }
  }
}

/// In memory, refusing what storage.rules refuses, for tests: no network.
class FakeAvatarStorage extends AvatarStorage {
  FakeAvatarStorage(super.documents);

  /// Stored objects by path.
  final objects = <String, List<int>>{};

  /// Every call fails as if there were no network.
  bool offline = false;

  int uploads = 0;
  int downloads = 0;

  /// Stores a photo directly (existing server state).
  void seed(String uid, int version, List<int> bytes) => objects[AvatarStorage.pathOf(uid, version)] = bytes;

  void _gate() {
    if (offline) throw const PhotoStorageException(PhotoStorageErrorKind.network, 'offline');
  }

  @override
  Future<void> put(String uid, int version, File jpeg) async {
    _gate();
    if (version < 0) throw PhotoStorageException(PhotoStorageErrorKind.denied, 'version $version');
    objects[AvatarStorage.pathOf(uid, version)] = jpeg.readAsBytesSync();
    uploads++;
  }

  @override
  Future<void> fetch(String uid, int version, File into) async {
    _gate();
    final bytes = objects[AvatarStorage.pathOf(uid, version)];
    if (bytes == null) throw const PhotoStorageException(PhotoStorageErrorKind.notFound);
    into.writeAsBytesSync(bytes, flush: true);
    downloads++;
  }

  @override
  Future<void> removeBelow(String uid, int version) async {
    _gate();
    _remove(uid, (v) => v < version);
  }

  @override
  Future<void> wipe(String uid) async {
    _gate();
    _remove(uid, (_) => true);
  }

  void _remove(String uid, bool Function(int) test) {
    final prefix = '${AvatarStorage.folderOf(uid)}/';
    objects.removeWhere((path, _) {
      if (!path.startsWith(prefix)) return false;
      final v = avatarVersionOf(path.substring(prefix.length));
      return v != null && test(v);
    });
  }
}
