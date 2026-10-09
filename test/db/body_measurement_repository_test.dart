// Body measurements in SQLite (schema v6, logging.md §16): the repository's
// reads and writes, the table's CHECKs, the index its kind reads use, and
// the measurements' trip through a backup to another phone.

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:workout_tracker/db/database_helper.dart';
import 'package:workout_tracker/db/repositories/body_measurement_repository.dart';
import 'package:workout_tracker/db/repositories/profile_repository.dart';
import 'package:workout_tracker/models/body_measurement.dart';
import 'package:workout_tracker/models/user_profile.dart';
import 'package:workout_tracker/services/backup/backup_service.dart';

import '../support/harness.dart';

BodyMeasurement _m(String id, MeasurementKind kind, double value, DateTime at, {String? note}) =>
    BodyMeasurement(id: id, kind: kind, value: value, measuredAt: at, note: note);

void main() {
  late Database db;
  late BodyMeasurementRepository repo;

  setUp(() async {
    db = (await openTestDatabase()).db;
    repo = BodyMeasurementRepository(db);
  });

  /// Four weigh-ins a week apart (82.0 → 80.5 kg), a waist and a body fat.
  Future<void> fill() async {
    for (final (i, kg) in [82.0, 81.6, 81.0, 80.5].indexed) {
      await repo.insert(_m('w$i', MeasurementKind.weight, kg, DateTime(2026, 9, 1 + 7 * i, 7)));
    }
    await repo.insert(_m('waist', MeasurementKind.waist, 84, DateTime(2026, 9, 15), note: 'Tape'));
    await repo.insert(_m('fat', MeasurementKind.bodyFat, 18.5, DateTime(2026, 9, 10)));
  }

  test('insert, find, update and delete', () async {
    final m = _m('a', MeasurementKind.weight, 82.4, DateTime(2026, 10, 1, 7, 30), note: 'Morning');
    await repo.insert(m);
    expect((await repo.find('a'))!.toMap(), m.toMap());

    final edited = m.copyWith(value: 82.1, measuredAt: DateTime(2026, 10, 2), note: () => null);
    expect(await repo.update(edited), isTrue);
    expect((await repo.find('a'))!.toMap(), edited.toMap());
    expect(await repo.update(edited.copyWith().copyWithId('nope')), isFalse);

    expect(await repo.delete('a'), isTrue);
    expect(await repo.find('a'), isNull);
    expect(await repo.delete('a'), isFalse);
  });

  test('list by kind and dates, newest or oldest first, with a limit', () async {
    await fill();
    List<String> ids(List<BodyMeasurement> list) => [for (final m in list) m.id];
    expect(ids(await repo.list(kind: MeasurementKind.weight)), ['w3', 'w2', 'w1', 'w0']);
    expect(ids(await repo.list(kind: MeasurementKind.weight, newestFirst: false)),
        ['w0', 'w1', 'w2', 'w3']);
    expect(
        ids(await repo.list(
            kind: MeasurementKind.weight, from: DateTime(2026, 9, 8, 7), to: DateTime(2026, 9, 15, 7))),
        ['w2', 'w1'],
        reason: 'both ends included');
    expect(ids(await repo.list(from: DateTime(2026, 9, 10))), ['w3', 'w2', 'waist', 'fat']);
    expect(ids(await repo.list(limit: 2)), ['w3', 'w2']);
    expect(await repo.list(kind: MeasurementKind.neck), isEmpty);
  });

  test('two on the same moment come in the order they were saved', () async {
    final at = DateTime(2026, 9, 1, 7);
    await repo.insert(_m('first', MeasurementKind.weight, 82, at));
    await repo.insert(_m('second', MeasurementKind.weight, 81.8, at));
    expect([for (final m in await repo.list()) m.id], ['second', 'first']);
    expect((await repo.latest(MeasurementKind.weight))!.id, 'second');
    expect((await repo.latestPerKind())[MeasurementKind.weight]!.id, 'second');
  });

  test('latest of a kind, at a date, and per kind', () async {
    expect(await repo.latest(MeasurementKind.weight), isNull);
    expect(await repo.latestPerKind(), isEmpty);
    await fill();
    expect((await repo.latest(MeasurementKind.weight))!.value, 80.5);
    expect((await repo.latest(MeasurementKind.weight, at: DateTime(2026, 9, 14)))!.id, 'w1',
        reason: 'the newest at or before the moment');
    expect((await repo.latest(MeasurementKind.weight, at: DateTime(2026, 9, 8, 6, 30)))!.id, 'w0',
        reason: "a moment: the 07:00 weigh-in that day is after it (the day is weightTimeline's)");
    expect(await repo.latest(MeasurementKind.weight, at: DateTime(2026, 8, 31)), isNull);
    final latest = await repo.latestPerKind();
    expect({for (final e in latest.entries) e.key: e.value.id}, {
      MeasurementKind.weight: 'w3',
      MeasurementKind.waist: 'waist',
      MeasurementKind.bodyFat: 'fat',
    });
    expect(latest[MeasurementKind.waist]!.note, 'Tape');
  });

  test("weightTimeline: the weigh-ins by day, else the profile's weight", () async {
    expect((await repo.weightTimeline()).at(DateTime(2026, 9, 8)), isNull);
    await db.insert('user_profile', const UserProfile(heightCm: 180, weightKg: 90).toMap());
    expect((await repo.weightTimeline()).at(DateTime(2026, 9, 8)), 90, reason: 'no weigh-in yet');
    await fill();
    final timeline = await repo.weightTimeline();
    expect([
      for (final day in [DateTime(2026, 8, 1), DateTime(2026, 9, 8, 6, 30), DateTime(2026, 9, 20),
        DateTime(2027)])
        timeline.at(day),
    ], [82.0, 81.6, 81.0, 80.5], reason: 'before, the same day, between and after');
    expect(timeline.profileWeightKg, 90);
  });

  test('a body weight saved in Settings is logged as a weigh-in when it changes', () async {
    final profile = ProfileRepository(db);
    Future<List<double>> weighIns() async =>
        [for (final m in await repo.list(kind: MeasurementKind.weight, newestFirst: false)) m.value];
    await profile.save(const UserProfile(heightCm: 180));
    expect(await weighIns(), isEmpty, reason: 'no weight');
    await profile.save(const UserProfile(heightCm: 180, weightKg: 82.4));
    expect(await weighIns(), [82.4], reason: 'the first weight');
    await profile.save(const UserProfile(heightCm: 181, weightKg: 82.4));
    await profile.save(const UserProfile(heightCm: 181, weightKg: 82.4 + 0.04));
    expect(await weighIns(), [82.4], reason: 'height only, or the same weight shown rounded');
    await profile.save(const UserProfile(heightCm: 181, weightKg: 81.9));
    await profile.save(const UserProfile(heightCm: 181));
    await profile.save(const UserProfile(heightCm: 181, weightKg: 1200));
    expect(await weighIns(), [82.4, 81.9], reason: 'cleared or 1200 kg: the profile only');
    expect((await profile.get()).weightKg, 1200);
    expect((await repo.weightTimeline()).at(DateTime.now()), 81.9,
        reason: 'the timeline follows the edit');
  });

  test('values the table refuses throw before anything is written', () async {
    final at = DateTime(2026, 9, 1);
    for (final bad in [
      _m('a', MeasurementKind.weight, 0, at),
      _m('b', MeasurementKind.weight, -5, at),
      _m('c', MeasurementKind.weight, 1000, at),
      _m('d', MeasurementKind.bodyFat, 76, at),
      _m('e', MeasurementKind.waist, double.nan, at),
    ]) {
      await expectLater(repo.insert(bad), throwsArgumentError, reason: bad.toString());
    }
    expect(await repo.list(), isEmpty);
    await repo.insert(_m('ok', MeasurementKind.bodyFat, 75, at));
    await expectLater(
        repo.update(_m('ok', MeasurementKind.bodyFat, 80, at)), throwsArgumentError);
    expect((await repo.find('ok'))!.value, 75);
  });

  test("the table's own CHECKs hold whatever writes to it", () async {
    Future<void> raw(String kind, double value) => db.insert('body_measurements',
        {'id': '$kind$value', 'measured_at': 0, 'kind': kind, 'value': value});
    await expectLater(raw('bodyFat', 80), throwsA(isA<DatabaseException>()));
    await expectLater(raw('weight', 1000), throwsA(isA<DatabaseException>()));
    await expectLater(raw('bicep', 30), throwsA(isA<DatabaseException>()));
    await raw('waist', 120);
  });

  test("a kind's reads use idx_body_measurements_kind_date", () async {
    await fill();
    final plan = await db.rawQuery(
        'EXPLAIN QUERY PLAN SELECT * FROM body_measurements WHERE kind = ? '
        'ORDER BY measured_at DESC, rowid DESC',
        ['weight']);
    expect(plan.map((r) => r['detail']).join(' '), contains('idx_body_measurements_kind_date'));
    final perKind = await db.rawQuery('EXPLAIN QUERY PLAN ${BodyMeasurementRepository.latestPerKindSql}');
    expect(perKind.map((r) => r['detail']).join(' '), contains('idx_body_measurements_kind_date'));
  });

  test('works inside a transaction', () async {
    await db.transaction((txn) async {
      final inTxn = BodyMeasurementRepository(txn);
      await inTxn.insert(_m('t', MeasurementKind.arm, 38, DateTime(2026)));
      expect(await inTxn.find('t'), isNotNull);
    });
    expect((await repo.find('t'))!.kind, MeasurementKind.arm);
  });

  test('a backup takes them to another phone, and merging it again adds none twice', () async {
    Future<(Database, BackupService)> phone(String name) async {
      final dir = await Directory.systemTemp.createTemp('wt_body_$name');
      addTearDown(() => dir.delete(recursive: true));
      final helper = await DatabaseHelper.open(
          factory: databaseFactoryFfiNoIsolate, path: p.join(dir.path, DatabaseHelper.fileName));
      addTearDown(helper.close);
      SharedPreferences.setMockInitialValues({});
      final service = BackupService.standard(
        db: helper.db,
        prefs: await SharedPreferences.getInstance(),
        machinePhotos: () async => Directory(p.join(dir.path, 'photos')),
        shareDirectory: () async => Directory(p.join(dir.path, 'share')),
        safetyDirectory: () async => Directory(p.join(dir.path, 'backups')),
        runInBackground: runInPlace,
      );
      return (helper.db, service);
    }

    final (oldDb, oldBackup) = await phone('old');
    repo = BodyMeasurementRepository(oldDb);
    await fill();
    final before = [for (final m in await repo.list()) m.toMap()];
    final file = await oldBackup.createBackup();
    final bytes = await file.file.readAsBytes();

    final (newDb, newBackup) = await phone('new');
    final mine = BodyMeasurementRepository(newDb);
    await mine.insert(_m('mine', MeasurementKind.weight, 79.9, DateTime(2026, 10, 1)));
    await newBackup.merge(await newBackup.inspect(bytes));
    await newBackup.merge(await newBackup.inspect(bytes));
    final merged = await mine.list();
    expect(merged, hasLength(before.length + 1), reason: "the backup's once, and the phone's own");
    expect([for (final m in merged) if (m.id != 'mine') m.toMap()], before);

    await newBackup.restore(await newBackup.inspect(bytes));
    expect([for (final m in await mine.list()) m.toMap()], before,
        reason: 'a restore makes the phone the backup');
  });
}

extension on BodyMeasurement {
  BodyMeasurement copyWithId(String id) =>
      BodyMeasurement(id: id, kind: kind, value: value, measuredAt: measuredAt, note: note);
}
