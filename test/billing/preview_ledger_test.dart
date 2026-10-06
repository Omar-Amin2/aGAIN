import 'dart:async';

import 'package:firebase_core/firebase_core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/services/billing/billing.dart';
import 'package:workout_tracker/services/billing/preview_ledger.dart';

/// `users/{uid}.proPreviewStartedAt` with the rules' set-once check.
class _Records implements PreviewRecords {
  final values = <String, int>{};
  var writes = 0;

  /// Runs between a read and the next write (another phone racing us).
  void Function()? beforeWrite;
  Object? failReads;
  var hang = false;

  @override
  Future<int?> read(String uid) async {
    if (hang) return Completer<int?>().future;
    if (failReads != null) throw failReads!;
    return values[uid];
  }

  @override
  Future<void> write(String uid, int startedAtMs) async {
    beforeWrite?.call();
    beforeWrite = null;
    final old = values[uid];
    if (old != null && old != startedAtMs) {
      throw FirebaseException(plugin: 'cloud_firestore', code: 'permission-denied');
    }
    values[uid] = startedAtMs;
    writes++;
  }
}

void main() {
  late _Records records;
  late bool ready;
  final monday = DateTime(2026, 10, 5, 9);
  final tuesday = DateTime(2026, 10, 6, 9);

  setUp(() {
    records = _Records();
    ready = true;
  });

  FirestorePreviewLedger ledger({Duration timeout = const Duration(seconds: 10)}) =>
      FirestorePreviewLedger(cloudReady: () async => ready, records: records, timeout: timeout);

  test('records the first start and returns it', () async {
    expect(await ledger().startedAt('u'), isNull);
    expect(await ledger().recordStart('u', tuesday), tuesday);
    expect(records.values['u'], tuesday.millisecondsSinceEpoch);
    expect(await ledger().startedAt('u'), tuesday);
  });

  test('an account that already had its preview keeps the first start', () async {
    records.values['u'] = monday.millisecondsSinceEpoch;
    expect(await ledger().recordStart('u', tuesday), monday);
    expect(records.writes, 0, reason: 'nothing to write');
  });

  test('another phone recording first, between our read and write: theirs wins', () async {
    records.beforeWrite = () => records.values['u'] = monday.millisecondsSinceEpoch;
    expect(await ledger().recordStart('u', tuesday), monday);
    expect(records.values['u'], monday.millisecondsSinceEpoch);
  });

  test('offline, a slow answer or no Firebase: a network failure the caller retries', () async {
    records.failReads = FirebaseException(plugin: 'cloud_firestore', code: 'unavailable');
    await expectLater(ledger().recordStart('u', tuesday), throwsA(_billing(BillingErrorCode.network)));

    records
      ..failReads = null
      ..hang = true;
    await expectLater(
      ledger(timeout: const Duration(milliseconds: 20)).startedAt('u'),
      throwsA(_billing(BillingErrorCode.network)),
    );

    records.hang = false;
    ready = false;
    await expectLater(ledger().startedAt('u'), throwsA(_billing(BillingErrorCode.network)));
  });

  test('any other Firestore error is unknown and changes nothing', () async {
    records.failReads = FirebaseException(plugin: 'cloud_firestore', code: 'internal');
    await expectLater(ledger().recordStart('u', tuesday), throwsA(_billing(BillingErrorCode.unknown)));
    expect(records.values, isEmpty);
  });
}

Matcher _billing(BillingErrorCode code) => isA<BillingFailure>().having((f) => f.code, 'code', code);
