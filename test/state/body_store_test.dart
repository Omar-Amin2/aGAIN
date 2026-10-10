// BodyStore over a real in-memory database (logging.md §16.1, §16.5): what
// Measures, Settings' body weight, the photo compare and bodyweight volume
// read, and its writes, Undo included.
import 'package:clock/clock.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:workout_tracker/db/repositories/body_measurement_repository.dart';
import 'package:workout_tracker/models/body_measurement.dart';
import 'package:workout_tracker/models/user_profile.dart';
import 'package:workout_tracker/state/body_store.dart';
import 'package:workout_tracker/utils/units.dart';

import '../support/harness.dart';

/// Fails its deletes, for the rollback.
class _FailingDeletes extends BodyMeasurementRepository {
  _FailingDeletes(super.db);

  @override
  Future<bool> delete(String id) async => throw StateError('disk full (test)');
}

void main() {
  late Database db;
  late BodyStore store;
  var notified = 0;

  setUp(() async {
    db = (await openTestDatabase()).db;
    store = BodyStore(BodyMeasurementRepository(db));
    notified = 0;
    store.addListener(() => notified++);
  });

  Future<BodyMeasurement> add(MeasurementKind kind, double value, DateTime at, {String? note}) =>
      store.add(kind: kind, value: value, measuredAt: at, note: note);

  test('loads empty, then every measurement newest first, the latest saved first on a tie',
      () async {
    expect(store.isLoaded, isFalse);
    await store.load();
    expect((store.isLoaded, store.isEmpty, store.currentWeightKg), (true, true, null));

    final a = await add(MeasurementKind.weight, 82.4, DateTime(2026, 9, 1, 7));
    final b = await add(MeasurementKind.waist, 86, DateTime(2026, 9, 1, 7));
    final c = await add(MeasurementKind.weight, 81.6, DateTime(2026, 9, 15, 7));
    expect([for (final m in store.measurements) m.id], [c.id, b.id, a.id]);
    expect([for (final m in store.history(MeasurementKind.weight)) m.value], [81.6, 82.4]);
    expect(store.history(MeasurementKind.chest), isEmpty);

    // A fresh store reads the same order back from the database.
    final again = BodyStore(BodyMeasurementRepository(db));
    await again.load();
    expect([for (final m in again.measurements) m.id], [c.id, b.id, a.id]);
  });

  test('latest and latestPerKind', () async {
    await store.load();
    await add(MeasurementKind.weight, 82.4, DateTime(2026, 9, 1));
    await add(MeasurementKind.weight, 81.6, DateTime(2026, 9, 15));
    await add(MeasurementKind.bodyFat, 18.5, DateTime(2026, 9, 10));
    expect(store.latest(MeasurementKind.weight)!.value, 81.6);
    expect(store.latest(MeasurementKind.neck), isNull);
    expect({for (final e in store.latestPerKind.entries) e.key: e.value.value},
        {MeasurementKind.weight: 81.6, MeasurementKind.bodyFat: 18.5});
  });

  test('add trims the note (blank is none) and notifies', () async {
    await store.load();
    notified = 0;
    final m = await add(MeasurementKind.weight, 80, DateTime(2026, 9, 1), note: '  Morning  ');
    expect(m.note, 'Morning');
    expect(store.find(m.id)!.note, 'Morning');
    final blank = await add(MeasurementKind.weight, 80, DateTime(2026, 9, 2), note: '   ');
    expect(store.find(blank.id)!.note, isNull);
    expect(notified, greaterThanOrEqualTo(2));
  });

  test('update corrects the kind, value, day and note', () async {
    await store.load();
    final m = await add(MeasurementKind.weight, 80, DateTime(2026, 9, 1, 7), note: 'x');
    await store.update(m.copyWith(
        kind: MeasurementKind.waist, value: 84, measuredAt: DateTime(2026, 9, 2, 12), note: () => ' '));
    final back = store.find(m.id)!;
    expect((back.kind, back.value, back.measuredAt, back.note),
        (MeasurementKind.waist, 84.0, DateTime(2026, 9, 2, 12), null));
    expect(store.history(MeasurementKind.weight), isEmpty);
  });

  test("the table's CHECKs: a refused value throws and nothing changes", () async {
    await store.load();
    for (final (kind, value) in [
      (MeasurementKind.weight, 0.0),
      (MeasurementKind.weight, -1.0),
      (MeasurementKind.weight, 1000.0),
      (MeasurementKind.bodyFat, 75.5),
    ]) {
      await expectLater(add(kind, value, DateTime(2026, 9, 1)), throwsArgumentError,
          reason: '$kind $value');
    }
    expect(store.isEmpty, isTrue);
    final ok = await add(MeasurementKind.bodyFat, 75, DateTime(2026, 9, 1));
    await expectLater(store.update(ok.copyWith(value: 80)), throwsArgumentError);
    expect(store.find(ok.id)!.value, 75);
  });

  test('delete leaves the list at once, and Undo puts it back with its id', () async {
    await store.load();
    final a = await add(MeasurementKind.weight, 82.4, DateTime(2026, 9, 1));
    final b = await add(MeasurementKind.weight, 81.6, DateTime(2026, 9, 15));
    final deleting = store.delete(b.id);
    expect(store.find(b.id), isNull, reason: 'gone before the write finishes');
    expect(store.currentWeightKg, 82.4);
    final gone = await deleting;
    expect(gone!.id, b.id);
    expect(await BodyMeasurementRepository(db).find(b.id), isNull);
    expect(await store.delete('nope'), isNull);

    await store.restore(gone);
    expect(store.find(b.id)!.toMap(), b.toMap());
    expect([for (final m in store.measurements) m.id], [b.id, a.id]);
    await store.restore(gone);
    expect(store.measurements, hasLength(2), reason: 'a second Undo adds nothing');
  });

  test('a delete that fails puts the row back and rethrows', () async {
    final failing = BodyStore(_FailingDeletes(db));
    await failing.load();
    final m = await failing.add(kind: MeasurementKind.weight, value: 80, measuredAt: DateTime(2026, 9, 1));
    await expectLater(failing.delete(m.id), throwsStateError);
    expect(failing.find(m.id), isNotNull);
    expect(failing.currentWeightKg, 80);
  });

  test('weightTimeline.at: before, between, on the day and after the weigh-ins (§16.5)',
      () async {
    await store.load();
    await add(MeasurementKind.weight, 82.0, DateTime(2026, 9, 1, 7));
    await add(MeasurementKind.weight, 81.0, DateTime(2026, 9, 15, 7));
    await add(MeasurementKind.waist, 999, DateTime(2026, 9, 10), note: 'not a weight');
    final t = store.weightTimeline;
    expect([
      for (final day in [DateTime(2026, 8, 1), DateTime(2026, 9, 10), DateTime(2026, 9, 15, 6),
        DateTime(2027)])
        t.at(day),
    ], [82.0, 82.0, 81.0, 81.0], reason: 'before, between, the same day (a 06:00 workout), after');
    // A new weigh-in shows in the next read of the timeline.
    await add(MeasurementKind.weight, 80.0, DateTime(2026, 10, 1, 7));
    expect(store.weightTimeline.at(DateTime(2027)), 80.0);
  });

  test("the old profile weight is the fallback, and a weigh-in wins over it", () async {
    await db.insert('user_profile', const UserProfile(heightCm: 180, weightKg: 90).toMap());
    await store.load();
    expect(store.weightTimeline.at(DateTime(2026, 9, 1)), 90);
    expect(store.weightTimeline.profileWeightKg, 90);
    await withClock(Clock.fixed(DateTime(2026, 9, 2)), () async {
      expect(store.currentWeightKg, 90);
      await add(MeasurementKind.weight, 85, DateTime(2026, 9, 1));
      expect(store.currentWeightKg, 85);
    });
  });

  test('nearestWeighIn: either side of a moment, the earlier on a tie, weights only', () async {
    await store.load();
    expect(store.nearestWeighIn(DateTime(2026, 9, 1)), isNull);
    await add(MeasurementKind.waist, 84, DateTime(2026, 9, 9));
    final early = await add(MeasurementKind.weight, 82, DateTime(2026, 9, 1, 12));
    final late = await add(MeasurementKind.weight, 81, DateTime(2026, 9, 21, 12));
    expect(store.nearestWeighIn(DateTime(2026, 9, 9))!.id, early.id);
    expect(store.nearestWeighIn(DateTime(2026, 9, 12))!.id, late.id);
    expect(store.nearestWeighIn(DateTime(2026, 9, 11, 12))!.id, early.id, reason: 'a tie');
    expect(store.nearestWeighIn(DateTime(2030))!.id, late.id);
  });

  // logging.md §16.2's change over 30 days, honest about its days.
  test('recentChange: the latest against the entry nearest 30 days back, either side', () async {
    await store.load();
    final now = DateTime(2026, 1, 5, 18);
    expect(store.recentChange(MeasurementKind.weight, now: now), isNull);

    await add(MeasurementKind.weight, 83, DateTime(2025, 10, 1, 7));
    var c = store.recentChange(MeasurementKind.weight, now: now)!;
    expect((c.isFirst, c.isStale, c.delta), (true, false, null), reason: 'one, however old');

    await add(MeasurementKind.weight, 82, DateTime(2025, 11, 1, 7));
    c = store.recentChange(MeasurementKind.weight, now: now)!;
    expect((c.isFirst, c.isStale, c.before), (false, true, null), reason: 'none in the 30 days');

    final month = await add(MeasurementKind.weight, 81.5, DateTime(2025, 12, 5, 7));
    await add(MeasurementKind.waist, 86, DateTime(2026, 1, 5, 7));
    final latest = await add(MeasurementKind.weight, 81, DateTime(2026, 1, 5, 7));
    c = store.recentChange(MeasurementKind.weight, now: now)!;
    expect((c.latest.id, c.before!.id, c.delta, c.spansWindow), (latest.id, month.id, -0.5, true));

    // Nearer the window's start after it than before it: that one, by its day.
    final week = await add(MeasurementKind.weight, 81.2, DateTime(2025, 12, 10, 7));
    c = store.recentChange(MeasurementKind.weight, now: now)!;
    expect(c.before!.id, month.id, reason: 'Dec 5 is nearer Dec 6 than Dec 10 is');
    await store.delete(month.id);
    c = store.recentChange(MeasurementKind.weight, now: now)!;
    expect((c.before!.id, c.spansWindow), (week.id, false));
    expect(store.recentChange(MeasurementKind.waist, now: now)!.isFirst, isTrue, reason: 'per kind');
  });

  test('formatting in kg, lb, cm, in and %', () {
    expect(MeasurementKind.weight.format(81.1, WeightUnit.kg), '81.1 kg');
    expect(MeasurementKind.weight.format(81.1, WeightUnit.lb), '178.8 lb');
    expect(MeasurementKind.waist.format(86, WeightUnit.kg), '86 cm');
    expect(MeasurementKind.waist.format(86, WeightUnit.lb), '33.9 in');
    expect(MeasurementKind.bodyFat.format(18.5, WeightUnit.lb), '18.5%');
    expect(MeasurementKind.weight.formatChange(-1.3, WeightUnit.kg), '−1.3 kg');
    expect(MeasurementKind.arm.formatChange(2.54, WeightUnit.lb), '+1 in');
    expect(MeasurementKind.weight.formatChange(0.02, WeightUnit.kg), '±0 kg');
    expect(MeasurementKind.bodyFat.formatChange(-0.5, WeightUnit.kg), '−0.5%');
  });
}
