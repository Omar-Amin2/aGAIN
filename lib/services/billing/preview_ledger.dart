import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';

import '../../cloud/cloud_bootstrap.dart';
import 'billing.dart';

/// Where an account's Pro preview start is recorded, so the free 14 days
/// happen once per account even across phones (money.md §1.4). Guests are
/// limited per phone by `EntitlementCache` alone.
abstract class PreviewLedger {
  /// When the account started its preview, or null if it never did.
  /// Throws [BillingFailure] when the record can't be read.
  Future<DateTime?> startedAt(String uid);

  /// Records [at] as the start unless one is already recorded, and returns
  /// the recorded start. Throws [BillingFailure].
  Future<DateTime> recordStart(String uid, DateTime at);
}

/// The two Firestore calls [FirestorePreviewLedger] makes, so its logic can
/// be tested without Firestore. Each may throw a `FirebaseException`.
abstract class PreviewRecords {
  /// `users/{uid}.proPreviewStartedAt` (epoch ms), read from the server.
  Future<int?> read(String uid);

  /// Merges the start into `users/{uid}`. The rules refuse to change one
  /// that is already there (`permission-denied`).
  Future<void> write(String uid, int startedAtMs);
}

/// `users/{uid}.proPreviewStartedAt` (epoch ms), which the security rules
/// let the owner set once and never change.
///
/// It is account bookkeeping, not workout data, and is written only for a
/// signed-in user (who has agreed to the cloud consent to sign in). It is
/// merged into the head document, so it never clobbers what the sync
/// engine keeps there.
class FirestorePreviewLedger implements PreviewLedger {
  FirestorePreviewLedger({
    required Future<bool> Function() cloudReady,
    FirebaseFirestore? db,
    PreviewRecords? records,
    this.timeout = const Duration(seconds: 10),
  }) : _cloudReady = cloudReady,
       _db = db,
       _records = records;

  factory FirestorePreviewLedger.forCloud(CloudBootstrap cloud) =>
      FirestorePreviewLedger(cloudReady: () => cloud.ready);

  static const field = 'proPreviewStartedAt';

  final Future<bool> Function() _cloudReady;
  final FirebaseFirestore? _db;
  PreviewRecords? _records;

  /// For each call; a slower answer counts as offline.
  final Duration timeout;

  Future<PreviewRecords> _ready() async {
    if (!await _cloudReady()) {
      throw const BillingFailure(BillingErrorCode.network, 'cloud unavailable');
    }
    return _records ??= _FirestorePreviewRecords(_db ?? FirebaseFirestore.instance);
  }

  @override
  Future<DateTime?> startedAt(String uid) => _guard(() async {
    final ms = await (await _ready()).read(uid);
    return ms == null ? null : DateTime.fromMillisecondsSinceEpoch(ms);
  });

  @override
  Future<DateTime> recordStart(String uid, DateTime at) => _guard(() async {
    final records = await _ready();
    final existing = await records.read(uid);
    if (existing != null) return DateTime.fromMillisecondsSinceEpoch(existing);
    try {
      await records.write(uid, at.millisecondsSinceEpoch);
      return at;
    } on FirebaseException catch (e) {
      if (e.code != 'permission-denied') rethrow;
      // Another phone recorded one between the read and the write; the
      // rules refuse a second. The earlier start is the account's.
      final theirs = await records.read(uid);
      return theirs == null ? at : DateTime.fromMillisecondsSinceEpoch(theirs);
    }
  });

  Future<T> _guard<T>(Future<T> Function() op) async {
    try {
      return await op().timeout(timeout);
    } on BillingFailure {
      rethrow;
    } on TimeoutException catch (e) {
      throw BillingFailure(BillingErrorCode.network, '$e');
    } on FirebaseException catch (e) {
      throw BillingFailure(
        e.code == 'unavailable' || e.code == 'deadline-exceeded'
            ? BillingErrorCode.network
            : BillingErrorCode.unknown,
        '${e.code}: ${e.message}',
      );
    }
  }
}

class _FirestorePreviewRecords implements PreviewRecords {
  _FirestorePreviewRecords(this._db);

  final FirebaseFirestore _db;

  DocumentReference<Map<String, dynamic>> _doc(String uid) => _db.collection('users').doc(uid);

  @override
  Future<int?> read(String uid) async {
    final snap = await _doc(uid).get(const GetOptions(source: Source.server));
    final ms = snap.data()?[FirestorePreviewLedger.field];
    return ms is int ? ms : null;
  }

  @override
  Future<void> write(String uid, int startedAtMs) =>
      _doc(uid).set({FirestorePreviewLedger.field: startedAtMs}, SetOptions(merge: true));
}

/// In-memory [PreviewLedger] for tests.
class FakePreviewLedger implements PreviewLedger {
  final records = <String, DateTime>{};

  /// False: every call fails as if offline.
  var online = true;

  @override
  Future<DateTime?> startedAt(String uid) async {
    if (!online) throw const BillingFailure(BillingErrorCode.network, 'offline');
    return records[uid];
  }

  @override
  Future<DateTime> recordStart(String uid, DateTime at) async {
    if (!online) throw const BillingFailure(BillingErrorCode.network, 'offline');
    return records.putIfAbsent(uid, () => at);
  }
}
