import 'dart:async';
import 'dart:io';

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_storage/firebase_storage.dart' show FirebaseStorage, ListResult, Reference;
import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/services/cloud/auth_service.dart';
import 'package:workout_tracker/services/cloud/cloud_data_eraser.dart';
import 'package:workout_tracker/services/cloud/photo_storage.dart';

/// An account's documents in memory, with the failures Firestore has.
class _Docs implements AccountDocuments {
  _Docs(Map<String, int> counts) {
    for (final MapEntry(key: c, value: n) in counts.entries) {
      cols[c] = {for (var i = 0; i < n; i++) '$c-${i.toString().padLeft(5, '0')}'};
    }
  }

  final cols = <String, Set<String>>{};
  var head = true;
  final calls = <String>[];

  /// The next call of this kind throws.
  Object? failNext;
  String? failOn;

  /// The next commit never answers (the network dropped, cache off).
  var hangNextDelete = false;

  int get left => cols.values.fold(0, (n, s) => n + s.length);

  void _maybeFail(String call) {
    if (failOn == call && failNext != null) {
      final f = failNext!;
      failNext = null;
      throw f;
    }
  }

  @override
  Future<List<String>> pageOfIds(String uid, String collection, int limit) async {
    calls.add('page $collection');
    _maybeFail('page');
    return (cols[collection]?.toList() ?? <String>[]).take(limit).toList();
  }

  @override
  Future<void> deleteAll(String uid, String collection, List<String> ids) async {
    calls.add('delete $collection ${ids.length}');
    expect(ids.length, lessThanOrEqualTo(500), reason: 'Firestore batch limit');
    if (hangNextDelete) {
      hangNextDelete = false;
      return Completer<void>().future;
    }
    _maybeFail('delete');
    cols[collection]?.removeAll(ids);
  }

  /// What `users/{uid}.consent` was last set to.
  Map<String, Object?>? headConsent;

  @override
  Future<void> setHeadConsent(String uid, Map<String, Object?> consent) async {
    calls.add('consent');
    _maybeFail('consent');
    headConsent = consent;
  }

  @override
  Future<void> deleteHead(String uid) async {
    calls.add('head');
    _maybeFail('head');
    head = false;
  }
}

void main() {
  test('erases every page of every collection, then the head last', () async {
    final docs = _Docs({'sets': 1000, 'sessions': 3, 'meta': 2});
    final progress = <int>[];
    await FirestoreDataEraser(documents: docs).eraseUserData('u', onProgress: progress.add);
    expect(docs.left, 0);
    expect(docs.head, isFalse);
    expect(docs.calls.last, 'head');
    expect(docs.calls.where((c) => c.startsWith('delete sets')), ['delete sets 400', 'delete sets 400', 'delete sets 200']);
    expect(progress.last, 1005);
    expect(progress, orderedEquals([...progress]..sort()));
  });

  test('eraseUserData deletes pushTokens and coachEvents', () async {
    final docs = _Docs({'sessions': 1, 'pushTokens': 2, 'coachEvents': 4});
    await FirestoreDataEraser(documents: docs).eraseUserData('u');
    expect(docs.left, 0);
    expect(docs.calls, contains('delete pushTokens 2'));
    expect(docs.calls, contains('delete coachEvents 4'));
    expect(docs.calls.last, 'head');
  });

  test("what a coach sent the account is erased too (backup off leaves nothing behind)", () async {
    final docs = _Docs({'sessions': 2, 'coachPrograms': 3});
    await FirestoreDataEraser(documents: docs).eraseUserData('u');
    expect(docs.left, 0);
    expect(docs.calls, contains('delete coachPrograms 3'));
    expect(docs.calls.last, 'head');
  });

  test('eraseUserData deletes checkins and checkinRequests', () async {
    final docs = _Docs({'sessions': 1, 'checkins': 2, 'checkinRequests': 3});
    await FirestoreDataEraser(documents: docs).eraseUserData('u');
    expect(docs.left, 0);
    expect(docs.calls, contains('delete checkins 2'));
    expect(docs.calls, contains('delete checkinRequests 3'));
    expect(docs.calls.last, 'head');
  });

  test('an exact multiple of the page size reads one more, empty page', () async {
    final docs = _Docs({'sets': 800});
    await FirestoreDataEraser(documents: docs).eraseUserData('u');
    expect(docs.left, 0);
    expect(docs.calls.where((c) => c == 'page sets'), hasLength(3));
  });

  test('a failure half-way keeps the head, and running it again finishes', () async {
    final docs = _Docs({'sets': 900, 'goals': 1});
    await expectLater(
      FirestoreDataEraser(documents: _FailSecondDelete(docs)).eraseUserData('u'),
      throwsA(isA<AuthFailure>().having((f) => f.code, 'code', AuthErrorCode.network)),
    );
    expect(docs.head, isTrue, reason: 'the head goes last, so the account still shows what is left');
    expect(docs.left, 501);
    await FirestoreDataEraser(documents: docs).eraseUserData('u');
    expect(docs.left, 0);
    expect(docs.head, isFalse);
  });

  test('a batch that never answers times out as "no connection"', () async {
    final docs = _Docs({'sets': 5})..hangNextDelete = true;
    final eraser = FirestoreDataEraser(documents: docs, timeout: const Duration(milliseconds: 20));
    await expectLater(
      eraser.eraseUserData('u'),
      throwsA(isA<AuthFailure>().having((f) => f.code, 'code', AuthErrorCode.network)),
    );
    expect(docs.head, isTrue);
  });

  test('Firestore errors map to account errors, and anything else to unknown', () async {
    Future<AuthErrorCode> codeFor(Object error) async {
      final docs = _Docs({'sets': 1})
        ..failOn = 'page'
        ..failNext = error;
      try {
        await FirestoreDataEraser(documents: docs).eraseUserData('u');
      } on AuthFailure catch (f) {
        return f.code;
      }
      fail('no failure');
    }

    expect(await codeFor(FirebaseException(plugin: 'cloud_firestore', code: 'unavailable')), AuthErrorCode.network);
    expect(await codeFor(FirebaseException(plugin: 'cloud_firestore', code: 'unauthenticated')), AuthErrorCode.sessionExpired);
    expect(await codeFor(FirebaseException(plugin: 'cloud_firestore', code: 'permission-denied')), AuthErrorCode.unknown);
    expect(await codeFor(StateError('bug')), AuthErrorCode.unknown);
  });

  test('no photos bucket yet, or no folder: the account is still erased; a refusal still fails', () async {
    // store-setup.md §8.1: an account that never backed up a photo may have no bucket to list.
    for (final code in ['bucket-not-found', 'object-not-found']) {
      final docs = _Docs({'sessions': 2});
      final files = FirebasePhotoStorage(storage: _Storage(code));
      await FirestoreDataEraser(documents: docs, photoFiles: files).eraseUserData('u');
      expect(docs.left, 0, reason: code);
      expect(docs.head, isFalse, reason: code);
    }
    // Refused is not "nothing there": the erase stops before any document goes.
    final docs = _Docs({'sessions': 2});
    await expectLater(
      FirestoreDataEraser(documents: docs, photoFiles: FirebasePhotoStorage(storage: _Storage('unauthorized')))
          .eraseUserData('u'),
      throwsA(isA<AuthFailure>()),
    );
    expect(docs.left, 2);
  });

  // That refusal is what the bucket's production-mode rules (store-setup.md §8.1) answer every account until
  // §8.3 deploys storage.rules, so the runbook deploys them before a build reaches testers or App Review, which
  // checks deleting an account in the app (5.1.1(v)).
  test('the store runbook deploys the Storage rules before the first build', () {
    final doc = File('docs/plan/store-setup.md').readAsStringSync();
    String part(String from, String to) => doc.substring(doc.indexOf(from), doc.indexOf(to, doc.indexOf(from)));
    final after = part('- **After the owner says', '### Accounts and ids');
    expect(after.indexOf('8.3'), allOf(isNonNegative, lessThan(after.indexOf('sections 5'))));
    final builds = part('## 5. Builds with the keys', '## 6. Submitting');
    expect(builds.indexOf('8.3'), allOf(isNonNegative, lessThan(builds.indexOf('- [ ] Android: `flutter build'))));
    expect(part('### 8.3 Storage rules', '### 8.4'), contains('Delete account fails'));
  });
}

/// Fails the second delete batch with "unavailable".
class _FailSecondDelete implements AccountDocuments {
  _FailSecondDelete(this.inner);
  final _Docs inner;
  var _deletes = 0;

  @override
  Future<List<String>> pageOfIds(String uid, String collection, int limit) => inner.pageOfIds(uid, collection, limit);

  @override
  Future<void> deleteAll(String uid, String collection, List<String> ids) {
    if (++_deletes == 2) throw FirebaseException(plugin: 'cloud_firestore', code: 'unavailable');
    return inner.deleteAll(uid, collection, ids);
  }

  @override
  Future<void> deleteHead(String uid) => inner.deleteHead(uid);

  @override
  Future<void> setHeadConsent(String uid, Map<String, Object?> consent) => inner.setHeadConsent(uid, consent);
}

/// Cloud Storage whose every listing fails with [code] (no bucket, or rules
/// that refuse).
class _Storage implements FirebaseStorage {
  _Storage(this.code);
  final String code;

  @override
  Reference ref([String? path]) => _Folder(code);

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _Folder implements Reference {
  _Folder(this.code);
  final String code;

  @override
  Future<ListResult> listAll() async => throw FirebaseException(plugin: 'firebase_storage', code: code);

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}
