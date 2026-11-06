import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart';

import 'auth_service.dart';
import 'cloud_consent.dart';
import 'photo_storage.dart';

/// Erases an account's cloud copy before the account itself is deleted
/// (money.md §3.3: Play and App Store require deletion of the data, not just
/// the login), or when the user withdraws the backup consent (§3.9).
abstract class CloudDataEraser {
  /// Deletes every document under `users/{uid}`, then the head document,
  /// and the account's progress-photo images in Cloud Storage first.
  /// Safe to run again after an interruption: it just finds less to delete.
  /// [onProgress] gets the running count of deleted documents.
  /// Throws only [AuthFailure] (usually [AuthErrorCode.network]).
  Future<void> eraseUserData(String uid, {void Function(int deleted)? onProgress});

  /// After the user turned backup off and [eraseUserData] erased the cloud
  /// copy: records in `users/{uid}.consent` that backup was turned off at
  /// [at], so the account's other phones stop too instead of filling the
  /// erased copy again (`reconcileConsent`). Nothing else is written. Not
  /// for account deletion, which leaves nothing behind. Throws only
  /// [AuthFailure].
  Future<void> recordWithdrawal(String uid, DateTime at);
}

/// The few calls [FirestoreDataEraser] makes, so its loop can be tested
/// without Firestore. Each call may throw a `FirebaseException`.
abstract class AccountDocuments {
  /// Up to [limit] document ids of `users/{uid}/{collection}`, read from the
  /// server (never a cache, which offline could look empty).
  Future<List<String>> pageOfIds(String uid, String collection, int limit);

  /// Deletes those documents in one batch.
  Future<void> deleteAll(String uid, String collection, List<String> ids);

  /// Deletes `users/{uid}` itself.
  Future<void> deleteHead(String uid);

  /// Replaces `users/{uid}.consent` with [consent] (creating the head if
  /// it is gone), leaving the head's other fields as they are.
  Future<void> setHeadConsent(String uid, Map<String, Object?> consent);
}

/// Deletes the user's tree in client-side batches.
///
/// The security rules allow hard deletes only under the owner's own tree, so
/// this must run while the account is still signed in. Every call has a
/// timeout: with Firestore's offline cache off, a batch committed after the
/// network drops waits for the network instead of failing, and deletion
/// would hang on "Erasing your cloud backup…".
class FirestoreDataEraser implements CloudDataEraser {
  FirestoreDataEraser({
    AccountDocuments? documents,
    this.photoFiles,
    this.timeout = const Duration(seconds: 30),
  }) : _documents = documents ?? FirestoreAccountDocuments();

  final AccountDocuments _documents;

  /// Progress-photo backup's images (`users/{uid}/photos/*` in Cloud
  /// Storage), deleted before the documents that list them; null in tests
  /// that have none.
  final PhotoStorage? photoFiles;

  /// Per Firestore call; a call that takes longer counts as offline.
  final Duration timeout;

  /// Must match `syncedCollection()` in firestore.rules (a test checks it).
  static const collections = [
    'routines',
    'sessions',
    'sets',
    'exercises',
    'goals',
    'programs',
    'measurements',
    'meta',
    'photos',
    'checkins',
  ];

  /// Under `users/{uid}` too, outside sync: the account's phones (the
  /// `devices` registry in firestore.rules, `backup_phone.dart`).
  static const registryCollections = ['devices'];

  /// Under `users/{uid}` too, outside sync: what a coach sent the account
  /// (`coachPrograms`, written by the coach function). The owner may delete
  /// them (Ruling P10), and turning backup off must not leave them behind.
  /// `pushTokens` (this phone's push registrations) and `coachEvents` (the
  /// finished-workout events the phone wrote for the coach triggers) are the
  /// phone's own writes; the owner reads and deletes both (firestore.rules).
  /// `checkinRequests` are what the coach function asked of the account.
  static const coachCollections = ['coachPrograms', 'pushTokens', 'coachEvents', 'checkinRequests'];

  /// Firestore commits at most 500 writes per batch; stay well under it.
  static const pageSize = 400;

  @override
  Future<void> eraseUserData(String uid, {void Function(int deleted)? onProgress}) => _guard(() async {
    var deleted = 0;
    final files = photoFiles;
    if (files != null) {
      // Each Storage call has its own timeout (FirebasePhotoStorage).
      deleted += await files.deleteAll(uid);
      if (deleted > 0) onProgress?.call(deleted);
    }
    for (final name in [...collections, ...registryCollections, ...coachCollections]) {
      while (true) {
        final ids = await _timed(_documents.pageOfIds(uid, name, pageSize));
        if (ids.isEmpty) break;
        await _timed(_documents.deleteAll(uid, name, ids));
        deleted += ids.length;
        onProgress?.call(deleted);
        if (ids.length < pageSize) break;
      }
    }
    // Last, so an interrupted erase still finds the account to finish.
    await _timed(_documents.deleteHead(uid));
  });

  @override
  Future<void> recordWithdrawal(String uid, DateTime at) =>
      _guard(() => _timed(_documents.setHeadConsent(uid, AccountConsent.withdrawn(at).toFirestore())));

  /// Every failure as an [AuthFailure].
  static Future<void> _guard(Future<void> Function() body) async {
    try {
      await body();
    } on AuthFailure {
      rethrow;
    } on TimeoutException {
      throw const AuthFailure(AuthErrorCode.network, detail: 'firestore/timeout');
    } on FirebaseException catch (e) {
      throw AuthFailure(codeFor(e.code), detail: 'firestore/${e.code}');
    } on PhotoStorageException catch (e) {
      throw AuthFailure(
        e.kind == PhotoStorageErrorKind.network ? AuthErrorCode.network : AuthErrorCode.unknown,
        detail: '$e',
      );
    } catch (e) {
      throw AuthFailure(AuthErrorCode.unknown, detail: '$e');
    }
  }

  Future<T> _timed<T>(Future<T> call) => call.timeout(timeout);

  @visibleForTesting
  static AuthErrorCode codeFor(String firestoreCode) => switch (firestoreCode) {
    'unavailable' || 'deadline-exceeded' || 'resource-exhausted' => AuthErrorCode.network,
    'unauthenticated' => AuthErrorCode.sessionExpired,
    _ => AuthErrorCode.unknown,
  };
}

/// [AccountDocuments] on Firestore.
class FirestoreAccountDocuments implements AccountDocuments {
  FirestoreAccountDocuments({FirebaseFirestore? firestore}) : _override = firestore;

  final FirebaseFirestore? _override;
  FirebaseFirestore get _db => _override ?? FirebaseFirestore.instance;

  DocumentReference<Map<String, dynamic>> _head(String uid) => _db.collection('users').doc(uid);

  @override
  Future<List<String>> pageOfIds(String uid, String collection, int limit) async {
    final page = await _head(uid).collection(collection).limit(limit).get(const GetOptions(source: Source.server));
    return [for (final d in page.docs) d.id];
  }

  @override
  Future<void> deleteAll(String uid, String collection, List<String> ids) async {
    final batch = _db.batch();
    final col = _head(uid).collection(collection);
    for (final id in ids) {
      batch.delete(col.doc(id));
    }
    await batch.commit();
  }

  @override
  Future<void> deleteHead(String uid) => _head(uid).delete();

  @override
  Future<void> setHeadConsent(String uid, Map<String, Object?> consent) =>
      _head(uid).set({'consent': consent}, SetOptions(mergeFields: ['consent']));
}
