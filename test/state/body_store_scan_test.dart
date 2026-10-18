// InBody scans in BodyStore (decisions, 18 Oct): a scan's values are saved
// together or not at all, grouped by their scan id, corrected in place and
// deleted together; and the measurements export carries them.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:workout_tracker/db/repositories/body_measurement_repository.dart';
import 'package:workout_tracker/models/body_measurement.dart';
import 'package:workout_tracker/services/export/csv_export_service.dart';
import 'package:workout_tracker/state/body_store.dart';

import '../support/harness.dart';

void main() {
  late Database db;
  late BodyStore store;

  setUp(() async {
    db = (await openTestDatabase()).db;
    store = BodyStore(BodyMeasurementRepository(db));
    await store.load();
  });

  final at = DateTime(2026, 10, 12, 9, 5);
  const main = {
    MeasurementKind.weight: 81.3,
    MeasurementKind.skeletalMuscle: 36.8,
    MeasurementKind.bodyFatMass: 16.9,
    MeasurementKind.bodyFat: 20.8,
    MeasurementKind.bmi: 25.1,
    MeasurementKind.visceralFat: 7.0,
    MeasurementKind.bmr: 1780.0,
    MeasurementKind.inBodyScore: 80.0,
  };

  test('a scan is its rows: one id, one moment, each kind charted on its own', () async {
    final scan = await store.saveScan(values: main, measuredAt: at, note: ' fasted ');
    expect(scan.values.keys, unorderedEquals(main.keys));
    expect(scan.measuredAt, at);
    expect(scan.note, 'fasted');
    expect(store.measurements, hasLength(8));
    expect(store.measurements.every((m) => m.scanId == scan.id), isTrue);
    expect(store.latest(MeasurementKind.bmr)!.value, 1780);
    expect(store.currentWeightKg, 81.3, reason: "the scan's weight is a weigh-in");
    // A measurement on its own is no scan.
    await store.add(kind: MeasurementKind.waist, value: 86, measuredAt: at);
    expect(store.scans.single.id, scan.id);
  });

  test('all or nothing: one refused value writes none', () async {
    await expectLater(
        store.saveScan(values: {...main, MeasurementKind.bodyFat: 80}, measuredAt: at), throwsArgumentError);
    await expectLater(store.saveScan(values: const {}, measuredAt: at), throwsArgumentError);
    expect(await BodyMeasurementRepository(db).list(), isEmpty);
    expect(store.scans, isEmpty);
  });

  test('newest first; a correction keeps its rows ids, drops a cleared kind and adds a new one', () async {
    final first = await store.saveScan(values: main, measuredAt: at.subtract(const Duration(days: 30)));
    final second = await store.saveScan(values: main, measuredAt: at);
    expect(store.scans.map((s) => s.id), [second.id, first.id]);

    final ids = {for (final MapEntry(:key, :value) in second.values.entries) key: value.id};
    final edited = await store.saveScan(
      values: {...main, MeasurementKind.weight: 81.0}..remove(MeasurementKind.inBodyScore),
      measuredAt: at,
      editing: second,
    );
    expect(edited.id, second.id);
    expect(edited.values.containsKey(MeasurementKind.inBodyScore), isFalse);
    expect(edited.values[MeasurementKind.weight]!.id, ids[MeasurementKind.weight]);
    expect(edited.valueOf(MeasurementKind.weight), 81.0);
    expect(store.measurements, hasLength(15));

    await store.deleteScan(first.id);
    expect(store.scans.single.id, second.id);
    expect(store.measurements, hasLength(7));
  });

  test('the measurements export: every row, its kind, unit and scan', () async {
    final scan = await store.saveScan(values: {MeasurementKind.bmr: 1650, MeasurementKind.bmi: 24.1}, measuredAt: at);
    await store.add(kind: MeasurementKind.waist, value: 86, measuredAt: at.subtract(const Duration(days: 1)));
    final dir = Directory.systemTemp.createTempSync('wt_measures_export');
    addTearDown(() => dir.deleteSync(recursive: true));
    final export = await CsvExportService(db, directory: () async => dir).exportMeasurements();
    expect(export.rows, 3);
    final text = export.file.readAsStringSync();
    final lines = text.replaceFirst('\uFEFF', '').trim().split('\r\n');
    expect(lines.first, 'Date,Kind,Measurement,Value,Unit,Scan,Note');
    expect(lines[1], '2026-10-11 09:05,waist,Waist,86.0,cm,,');
    expect(lines.skip(2), unorderedEquals(['2026-10-12 09:05,bmi,BMI,24.1,,${scan.id},', '2026-10-12 09:05,bmr,BMR,1650.0,kcal,${scan.id},']));
    expect(export.file.path, endsWith(CsvExportService.measurementsFileName(DateTime.now())));
  });
}
