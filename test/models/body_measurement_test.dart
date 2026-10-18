import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/models/body_measurement.dart';
import 'package:workout_tracker/utils/units.dart';

void main() {
  group('MeasurementKind', () {
    test("the stored names are the table's CHECK vocabulary; anything else is null", () {
      expect(MeasurementKind.values.map((k) => k.dbName), [
        'weight', 'bodyFat', 'waist', 'chest', 'hips', 'arm', 'thigh', 'calf', 'neck', 'shoulders',
        // An InBody scan's (v8).
        'skeletalMuscle', 'bodyFatMass', 'bmi', 'visceralFat', 'bmr', 'inBodyScore',
      ]);
      expect(MeasurementKind.fromDbName('bodyFat'), MeasurementKind.bodyFat);
      expect(MeasurementKind.fromDbName('body_fat'), isNull);
      expect(MeasurementKind.fromDbName(null), isNull);
    });

    test('stored metric: kg, % or cm (logging.md §16.4); a scan adds kcal and plain numbers', () {
      expect(MeasurementKind.weight.unit, MeasurementUnit.kg);
      expect(MeasurementKind.bodyFat.unit, MeasurementUnit.percent);
      for (final k in MeasurementKind.everyday.skip(2)) {
        expect(k.unit, MeasurementUnit.cm, reason: k.name);
      }
      expect([for (final k in MeasurementKind.values) if (k.scanOnly) k.unit], [
        MeasurementUnit.kg, MeasurementUnit.kg, MeasurementUnit.none, MeasurementUnit.none,
        MeasurementUnit.kcal, MeasurementUnit.none,
      ]);
    });

    test("a scan's kinds: lb converts its masses only; BMR goes above 1000", () {
      expect(MeasurementKind.skeletalMuscle.toDisplay(10, WeightUnit.lb), closeTo(22.046, 1e-3));
      expect(MeasurementKind.bmr.toDisplay(1650, WeightUnit.lb), 1650);
      expect(MeasurementKind.bmi.format(24.1, WeightUnit.lb), '24.1');
      expect(MeasurementKind.bmr.format(1650, WeightUnit.kg), contains('kcal'));
      expect(MeasurementKind.bmr.accepts(1650), isTrue);
      expect(MeasurementKind.bmr.accepts(10000), isFalse);
      expect(MeasurementKind.inBodyScore.accepts(1000), isFalse);
      expect(MeasurementKind.everyday, isNot(contains(MeasurementKind.bmi)));
      expect(MeasurementKind.scan.first, MeasurementKind.weight);
    });

    test('shown in lb and inches when the unit is lb; percent either way', () {
      expect(MeasurementKind.weight.toDisplay(100, WeightUnit.lb), closeTo(220.462, 1e-3));
      expect(MeasurementKind.weight.fromDisplay(220.46226218, WeightUnit.lb), closeTo(100, 1e-9));
      expect(MeasurementKind.waist.toDisplay(81.28, WeightUnit.lb), closeTo(32, 1e-9));
      expect(MeasurementKind.waist.fromDisplay(32, WeightUnit.lb), closeTo(81.28, 1e-9));
      expect(MeasurementKind.waist.toDisplay(81.28, WeightUnit.kg), 81.28);
      expect(MeasurementKind.bodyFat.toDisplay(18, WeightUnit.lb), 18);
      expect([for (final u in WeightUnit.values) MeasurementKind.weight.displayUnit(u)], ['kg', 'lb']);
      expect([for (final u in WeightUnit.values) MeasurementKind.arm.displayUnit(u)], ['cm', 'in']);
      expect(MeasurementKind.bodyFat.displayUnit(WeightUnit.lb), '%');
    });

    test("accepts what the table's CHECKs accept", () {
      expect(MeasurementKind.weight.accepts(82.4), isTrue);
      expect(MeasurementKind.weight.accepts(999.9), isTrue);
      for (final bad in [0.0, -1.0, 1000.0, double.nan, double.infinity]) {
        expect(MeasurementKind.weight.accepts(bad), isFalse, reason: '$bad');
      }
      expect(MeasurementKind.bodyFat.accepts(75), isTrue);
      expect(MeasurementKind.bodyFat.accepts(75.1), isFalse);
      expect(MeasurementKind.waist.accepts(120), isTrue, reason: 'only body fat stops at 75');
    });
  });

  group('BodyMeasurement', () {
    final m = BodyMeasurement(
        id: 'm1', kind: MeasurementKind.waist, value: 84.5, measuredAt: DateTime(2026, 10, 1, 7, 30),
        note: 'Morning');

    test('round trips through a row', () {
      expect(m.toMap(), {
        'id': 'm1',
        'measured_at': DateTime(2026, 10, 1, 7, 30).millisecondsSinceEpoch,
        'kind': 'waist',
        'value': 84.5,
        'note': 'Morning',
        'scan_id': null,
      });
      final back = BodyMeasurement.fromMap(m.toMap())!;
      expect(back.toMap(), m.toMap());
      expect(BodyMeasurement.fromMap({...m.toMap(), 'value': 84}), isNotNull,
          reason: 'an integer value reads as a double');
      expect(BodyMeasurement.fromMap({...m.toMap(), 'kind': 'bicep'}), isNull,
          reason: 'a kind this build does not know');
    });

    test('copyWith changes what it is given and can clear the note', () {
      final edited = m.copyWith(value: 83, note: () => null);
      expect((edited.id, edited.kind, edited.value, edited.note), ('m1', MeasurementKind.waist, 83.0, null));
      expect(m.copyWith().toMap(), m.toMap());
      expect(m.copyWith(kind: MeasurementKind.bodyFat, value: 80).isValid, isFalse);
    });
  });
}
