import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_storage/firebase_storage.dart';
import 'package:flutter/foundation.dart';

import '../../cloud/cloud_bootstrap.dart';
import '../../models/checkin.dart' show PhotoPose;
import '../../models/progress_photo.dart';
import 'coach_links.dart';
import 'photo_storage.dart';
import 'sync_remote.dart';

/// A progress photo a client shared with the coach (coach-4): what the coach
/// may know of it. The image is [SharedPhotos.image].
@immutable
class SharedPhoto {
  const SharedPhoto({required this.id, required this.takenAt, this.pose, this.checkinId});

  final String id;
  final DateTime takenAt;
  final PhotoPose? pose;

  /// The check-in the photo was sent with, if any.
  final String? checkinId;

  @override
  bool operator ==(Object other) =>
      other is SharedPhoto &&
      other.id == id &&
      other.takenAt == takenAt &&
      other.pose == pose &&
      other.checkinId == checkinId;

  @override
  int get hashCode => Object.hash(id, takenAt, pose, checkinId);
}

/// The photos one client shares with the coach's link. The coach only reads:
/// the client shares and unshares (`PhotoSharing`).
abstract interface class SharedPhotos {
  /// The photos shared with [linkId] by [clientUid], newest first, as they
  /// change: an unshare pushes nothing to the coach, so the list is live.
  Stream<List<SharedPhoto>> watch(String clientUid, String linkId);

  /// The image of [photoId], at most [PhotoStorage.maxBytes].
  Future<Uint8List> image(String clientUid, String photoId);
}

/// Whether the rules refused [e] (the link has ended, or isn't this coach's):
/// trying again won't help.
bool isRefusal(Object e) =>
    (e is SyncRemoteException && e.kind == SyncErrorKind.permissionDenied) ||
    (e is FirebaseException && e.code == 'permission-denied');

/// The coach's memory of the last [capacity] images read, and nothing on
/// disk (P12). A photo that leaves the shared list leaves the cache with it
/// ([keepOnly]), so an unshared image isn't kept on the coach's phone.
class SharedImageCache {
  SharedImageCache({this.capacity = 50});

  final int capacity;

  // Least recently used first.
  final _images = <String, Uint8List>{};

  // Photos each client is known to share, once a list has been seen: an
  // image whose fetch ends after its id left the list is not kept.
  final _live = <String, Set<String>>{};

  int get length => _images.length;

  static String _key(String clientUid, String photoId) => '$clientUid/$photoId';

  /// The cached image, or what [fetch] brings (then cached).
  Future<Uint8List> read(String clientUid, String photoId, Future<Uint8List> Function() fetch) async {
    final key = _key(clientUid, photoId);
    final hit = _images.remove(key);
    if (hit != null) return _images[key] = hit;
    final bytes = await fetch();
    final live = _live[clientUid];
    if (live != null && !live.contains(photoId)) return bytes;
    _images.remove(key);
    _images[key] = bytes;
    while (_images.length > capacity) {
      _images.remove(_images.keys.first);
    }
    return bytes;
  }

  /// [watch] as it is, except that a refusal ([isRefusal]) first drops every
  /// image of [clientUid]: a link that ended shares nothing, and its watch
  /// errors rather than emitting an empty list (coach-4 M5).
  Stream<T> forgetOnRefusal<T>(String clientUid, Stream<T> watch) => watch.transform(
    StreamTransformer<T, T>.fromHandlers(
      handleError: (e, st, sink) {
        if (isRefusal(e)) keepOnly(clientUid, const {});
        sink.addError(e, st);
      },
    ),
  );

  /// Of [clientUid]'s images, keeps only those of [photoIds].
  void keepOnly(String clientUid, Set<String> photoIds) {
    _live[clientUid] = {...photoIds};
    final prefix = '$clientUid/';
    _images.removeWhere((key, _) => key.startsWith(prefix) && !photoIds.contains(key.substring(prefix.length)));
  }
}

/// The real one: a listener on the client's `photos` records shared with the
/// link, and Storage `getData` for an image. Firebase is touched only once
/// [CloudBootstrap] is ready; until then (or without it) a watch is empty.
class FirestoreSharedPhotos implements SharedPhotos {
  FirestoreSharedPhotos(this._cloud, {FirebaseFirestore? firestore, FirebaseStorage? storage})
    : _firestore = firestore,
      _storage = storage;

  final CloudBootstrap _cloud;
  final FirebaseFirestore? _firestore;
  final FirebaseStorage? _storage;
  final _cache = SharedImageCache();

  /// The most photos a watch reads.
  static const watchLimit = 200;

  @override
  Stream<List<SharedPhoto>> watch(String clientUid, String linkId) async* {
    if (!await _cloud.ready) {
      yield const [];
      return;
    }
    final db = _firestore ?? FirebaseFirestore.instance;
    yield* _cache.forgetOnRefusal(
      clientUid,
      db
          .collection('users/$clientUid/photos')
          .where('sharedWithLink', isEqualTo: linkId)
          .limit(watchLimit)
          .snapshots()
          .map((s) {
            final photos = parse(s.docs.map((d) => (d.id, d.data())));
            _cache.keepOnly(clientUid, {for (final p in photos) p.id});
            return photos;
          }),
    );
  }

  @override
  Future<Uint8List> image(String clientUid, String photoId) => _cache.read(clientUid, photoId, () async {
    if (!await _cloud.ready) throw const PhotoStorageException(PhotoStorageErrorKind.network, 'cloud unavailable');
    try {
      final bytes = await (_storage ?? FirebaseStorage.instance)
          .ref(PhotoStorage.pathOf(clientUid, photoId))
          .getData(PhotoStorage.maxBytes);
      if (bytes == null) throw const PhotoStorageException(PhotoStorageErrorKind.notFound, 'no image');
      return bytes;
    } on FirebaseException catch (e) {
      throw PhotoStorageException(FirebasePhotoStorage.kindFor(e.code), 'storage/${e.code}');
    }
  });

  /// The live records among [docs], newest first; deleted ones and odd ones
  /// are skipped.
  @visibleForTesting
  static List<SharedPhoto> parse(Iterable<(String, Map<String, Object?>)> docs) {
    final out = <SharedPhoto>[];
    for (final (id, data) in docs) {
      final takenAt = data['takenAt'];
      if (data['deleted'] == true || takenAt is! int || id.isEmpty || id.contains('/')) continue;
      final checkin = data['checkinId'];
      out.add(
        SharedPhoto(
          id: id,
          takenAt: DateTime.fromMillisecondsSinceEpoch(takenAt),
          pose: ProgressPhoto.poseNamed(data['pose']),
          checkinId: checkin is String && checkin.isNotEmpty ? checkin : null,
        ),
      );
    }
    return out..sort((a, b) => b.takenAt.compareTo(a.takenAt));
  }
}

/// In memory: live like the real one, and refusing what the rules refuse,
/// a coach whose link to the client isn't active.
class FakeSharedPhotos implements SharedPhotos {
  FakeSharedPhotos({required this.links, required String? Function() coachUid}) : _coachUid = coachUid;

  final FakeCoachLinks links;
  final String? Function() _coachUid;
  final _cache = SharedImageCache();
  final _photos = <String, ({String client, String link, SharedPhoto photo, Uint8List bytes})>{};
  final _changes = StreamController<void>.broadcast(sync: true);

  /// Image reads that went to "Storage" rather than the cache.
  int fetches = 0;

  /// Images held in the cache.
  int get cached => _cache.length;

  /// The client sharing [photo] with [linkId].
  void share(String clientUid, SharedPhoto photo, {required String linkId, List<int> bytes = const [0xFF, 0xD8]}) {
    _photos[photo.id] = (client: clientUid, link: linkId, photo: photo, bytes: Uint8List.fromList(bytes));
    _changes.add(null);
  }

  /// The client unsharing photo [id]: nothing is pushed to the coach.
  void unshare(String id) {
    _photos.remove(id);
    _changes.add(null);
  }

  void _allow(String clientUid) {
    final coach = _coachUid();
    final link = coach == null ? null : links['${coach}_$clientUid'];
    if (link == null || !link.active) throw const SyncRemoteException(SyncErrorKind.permissionDenied, 'shared photos');
  }

  List<SharedPhoto> _read(String clientUid, String linkId) {
    _allow(clientUid);
    final out = [
      for (final e in _photos.values)
        if (e.client == clientUid && e.link == linkId) e.photo,
    ]..sort((a, b) => b.takenAt.compareTo(a.takenAt));
    _cache.keepOnly(clientUid, {for (final p in out) p.id});
    return out;
  }

  /// Like Firestore's listener: a refusal is its last word, the watch is
  /// done after it (coach-4 M7).
  @override
  Stream<List<SharedPhoto>> watch(String clientUid, String linkId) {
    late StreamController<List<SharedPhoto>> c;
    StreamSubscription<void>? changes;
    void emit() {
      if (c.isClosed) return;
      try {
        c.add(_read(clientUid, linkId));
      } on Object catch (e) {
        c.addError(e);
        if (isRefusal(e)) {
          changes?.cancel();
          c.close();
        }
      }
    }

    c = StreamController<List<SharedPhoto>>(
      onListen: () {
        emit();
        if (!c.isClosed) changes = _changes.stream.listen((_) => emit());
      },
      onCancel: () => changes?.cancel(),
    );
    return _cache.forgetOnRefusal(clientUid, c.stream);
  }

  @override
  Future<Uint8List> image(String clientUid, String photoId) async {
    _allow(clientUid);
    return _cache.read(clientUid, photoId, () async {
      final e = _photos[photoId];
      if (e == null || e.client != clientUid) throw const PhotoStorageException(PhotoStorageErrorKind.notFound, 'photo image');
      fetches++;
      return e.bytes;
    });
  }
}
