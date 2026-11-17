import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart';

import '../../cloud/cloud_bootstrap.dart';

/// One phone's entry in `users/{uid}/pushTokens/{installId}`: where the coach
/// triggers send, in which language.
@immutable
class PushTokenEntry {
  const PushTokenEntry({required this.token, required this.lang, required this.platform});

  final String token;

  /// `'en'` or `'ar'`.
  final String lang;

  /// `'android'` or `'ios'`.
  final String platform;

  @override
  bool operator ==(Object other) =>
      other is PushTokenEntry && other.token == token && other.lang == lang && other.platform == platform;

  @override
  int get hashCode => Object.hash(token, lang, platform);
}

/// The account's push tokens, one document per install (firestore.rules:
/// owner only, exactly `{token, lang, platform, updatedAt}`).
abstract interface class PushTokens {
  Future<void> put(String uid, String installId, PushTokenEntry entry);
  Future<void> delete(String uid, String installId);
}

/// The real one. Fails within [timeout] offline, and when Firebase didn't start.
class FirestorePushTokens implements PushTokens {
  FirestorePushTokens(this._cloud);

  final CloudBootstrap _cloud;

  static const timeout = Duration(seconds: 15);

  Future<DocumentReference<Map<String, dynamic>>> _doc(String uid, String installId) async {
    if (!await _cloud.ready) throw StateError('The cloud is unavailable.');
    return FirebaseFirestore.instance.doc('users/$uid/pushTokens/$installId');
  }

  @override
  Future<void> put(String uid, String installId, PushTokenEntry entry) async =>
      (await _doc(uid, installId)).set({
        'token': entry.token,
        'lang': entry.lang,
        'platform': entry.platform,
        'updatedAt': FieldValue.serverTimestamp(),
      }).timeout(timeout);

  @override
  Future<void> delete(String uid, String installId) async =>
      (await _doc(uid, installId)).delete().timeout(timeout);
}

/// In memory, for tests. Refuses what firestore.rules refuses.
class FakePushTokens implements PushTokens {
  final Map<String, Map<String, PushTokenEntry>> byUid = {};

  /// The next this many writes fail, as offline.
  int failNext = 0;

  void _maybeFail() {
    if (failNext > 0) {
      failNext--;
      throw StateError('offline');
    }
  }

  @override
  Future<void> put(String uid, String installId, PushTokenEntry entry) async {
    _maybeFail();
    if (installId.isEmpty ||
        installId.length > 64 ||
        entry.token.isEmpty ||
        entry.token.length > 4096 ||
        !const {'en', 'ar'}.contains(entry.lang) ||
        !const {'android', 'ios'}.contains(entry.platform)) {
      throw StateError('permission-denied');
    }
    (byUid[uid] ??= {})[installId] = entry;
  }

  @override
  Future<void> delete(String uid, String installId) async {
    _maybeFail();
    byUid[uid]?.remove(installId);
  }
}
