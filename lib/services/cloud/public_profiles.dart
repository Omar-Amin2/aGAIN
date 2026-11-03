import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';

import '../../cloud/cloud_bootstrap.dart';
import '../../models/public_profile.dart';

/// `profiles/{uid}`: the one document a linked account may read about
/// another (spec §4). Only its owner writes it (firestore.rules).
abstract interface class PublicProfiles {
  /// Replaces [p.uid]'s profile.
  Future<void> save(PublicProfile p);

  /// Sets only the name, leaving every other field as it is: the account's
  /// display name is mirrored here without knowing the rest.
  Future<void> saveName(String uid, String name);

  /// The profile as it changes; null while there is none.
  Stream<PublicProfile?> watch(String uid);

  Future<void> delete(String uid);
}

/// The real one. Firebase is touched only once [CloudBootstrap] is ready;
/// until then (or without it) a watch is empty and a write fails.
class FirestorePublicProfiles implements PublicProfiles {
  FirestorePublicProfiles(this._cloud);

  final CloudBootstrap _cloud;

  Future<DocumentReference<Map<String, dynamic>>> _doc(String uid) async {
    if (!await _cloud.ready) throw StateError('The cloud is unavailable.');
    return FirebaseFirestore.instance.doc('profiles/$uid');
  }

  @override
  Future<void> save(PublicProfile p) async => (await _doc(p.uid)).set(p.toJson());

  @override
  Future<void> saveName(String uid, String name) async =>
      (await _doc(uid)).set({'name': name}, SetOptions(merge: true));

  @override
  Stream<PublicProfile?> watch(String uid) async* {
    if (!await _cloud.ready) {
      yield null;
      return;
    }
    yield* FirebaseFirestore.instance.doc('profiles/$uid').snapshots().map(
      (s) => s.exists ? PublicProfile.fromJson(uid, s.data()!.cast<String, Object?>()) : null,
    );
  }

  @override
  Future<void> delete(String uid) async => (await _doc(uid)).delete();
}

/// In memory, refusing what firestore.rules refuses.
class FakePublicProfiles implements PublicProfiles {
  final _profiles = <String, PublicProfile>{};
  final _changes = StreamController<String>.broadcast();

  /// Every write fails, as if offline.
  bool offline = false;

  PublicProfile? operator [](String uid) => _profiles[uid];

  bool get isEmpty => _profiles.isEmpty;

  void _check(PublicProfile p) {
    if (offline) throw StateError('offline');
    final bad =
        p.name.length > ProfileLimits.name ||
        (p.bio?.length ?? 0) > ProfileLimits.bio ||
        (p.gym?.length ?? 0) > ProfileLimits.gym ||
        (p.phone != null && !ProfileLimits.phone.hasMatch(p.phone!)) ||
        (p.whatsapp != null && !ProfileLimits.phone.hasMatch(p.whatsapp!)) ||
        (p.instagram != null && !ProfileLimits.instagram.hasMatch(p.instagram!));
    if (bad) throw StateError('permission-denied: not a valid profile');
  }

  void _put(PublicProfile p) {
    _check(p);
    _profiles[p.uid] = p;
    _changes.add(p.uid);
  }

  @override
  Future<void> save(PublicProfile p) async => _put(p);

  @override
  Future<void> saveName(String uid, String name) async =>
      _put((_profiles[uid] ?? PublicProfile(uid: uid, name: name)).copyWith(name: name));

  @override
  Stream<PublicProfile?> watch(String uid) async* {
    yield _profiles[uid];
    yield* _changes.stream.where((u) => u == uid).map((_) => _profiles[uid]);
  }

  @override
  Future<void> delete(String uid) async {
    if (offline) throw StateError('offline');
    _profiles.remove(uid);
    _changes.add(uid);
  }
}
