// CheckinStore over a real in-memory database (coach-4 T4): what the check-in
// screen and the coach's request card read, and what a save queues for sync.
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:workout_tracker/db/repositories/checkin_repository.dart';
import 'package:workout_tracker/models/body_measurement.dart';
import 'package:workout_tracker/models/checkin.dart';
import 'package:workout_tracker/state/checkin_store.dart';

import '../support/harness.dart';

void main() {
  late Database db;
  late CheckinStore store;
  var notified = 0;
  final day = DateTime(2026, 11, 2, 8);

  setUp(() async {
    db = (await openTestDatabase()).db;
    store = CheckinStore(CheckinRepository(db));
    notified = 0;
    store.addListener(() => notified++);
  });

  Checkin checkin(String id, DateTime at, {String? request, double? kg}) =>
      Checkin(id: id, linkId: 'coach_me', requestId: request, submittedAt: at, weightKg: kg);

  test('loads empty, then every check-in newest first', () async {
    await store.load();
    expect(store.all, isEmpty);
    await store.add(checkin('a', day));
    await store.add(checkin('b', day.add(const Duration(days: 7))));
    await store.add(checkin('c', day.add(const Duration(days: 3))));
    expect([for (final c in store.all) c.id], ['b', 'c', 'a']);
    expect(notified, 4);
    final again = CheckinStore(CheckinRepository(db));
    await again.load();
    expect([for (final c in again.all) c.id], ['b', 'c', 'a']);
  });

  test('a saved check-in reads back whole', () async {
    final c = Checkin(
      id: 'a',
      linkId: 'coach_me',
      requestId: 'r1',
      submittedAt: day,
      weightKg: 80.5,
      inbody: const {MeasurementKind.bodyFat: 18.5},
      note: 'good week',
      photoIds: const ['p1'],
      measurementIds: const ['m1', 'm2'],
    );
    await store.add(c);
    expect(store.all.single.toRow(), c.toRow());
  });

  test('forRequest finds the answer', () async {
    await store.add(checkin('a', day, request: 'r1'));
    await store.add(checkin('b', day.add(const Duration(days: 1))));
    expect(store.forRequest('r1')!.id, 'a');
    expect(store.forRequest('r2'), isNull);
  });

  test('a check-in the account would refuse is not saved', () async {
    final tooMany = Checkin(
        id: 'a', linkId: 'coach_me', submittedAt: day, photoIds: [for (var i = 0; i < 21; i++) 'p$i']);
    await expectLater(store.add(tooMany), throwsArgumentError);
    expect(await db.query('checkins'), isEmpty);
    expect(store.all, isEmpty);
  });

  test('inserting queues one outbox row', () async {
    await db.rawUpdate("UPDATE sync_state SET owner_uid = 'alice' WHERE id = 1");
    await store.add(checkin('a', day, kg: 80));
    final queued = await db.query('sync_outbox');
    expect([for (final r in queued) (r['entity'], r['entity_id'])], [('checkin', 'a')]);
    expect(((await db.query('checkins')).single['updated_at'] as int), greaterThan(0));
  });

  test('a guest queues nothing', () async {
    await store.add(checkin('a', day));
    expect(await db.query('sync_outbox'), isEmpty);
  });
}
