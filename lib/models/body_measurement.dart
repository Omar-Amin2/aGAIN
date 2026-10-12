import '../utils/units.dart';
import '../l10n/l10n.dart';

/// What a [BodyMeasurement] measures (`body_measurements.kind`; logging.md
/// §16.1). The stored names are the column's CHECK vocabulary.
enum MeasurementKind {
  weight('weight', 'Body weight', MeasurementUnit.kg),
  bodyFat('bodyFat', 'Body fat', MeasurementUnit.percent),
  waist('waist', 'Waist', MeasurementUnit.cm),
  chest('chest', 'Chest', MeasurementUnit.cm),
  hips('hips', 'Hips', MeasurementUnit.cm),
  arm('arm', 'Arm', MeasurementUnit.cm),
  thigh('thigh', 'Thigh', MeasurementUnit.cm),
  calf('calf', 'Calf', MeasurementUnit.cm),
  neck('neck', 'Neck', MeasurementUnit.cm),
  shoulders('shoulders', 'Shoulders', MeasurementUnit.cm);

  const MeasurementKind(this.dbName, this._label, this.unit);

  /// The value stored in the database.
  final String dbName;
  final String _label;
  String get label => tr(_label);

  /// The unit [BodyMeasurement.value] is stored in.
  final MeasurementUnit unit;

  /// Null for anything else.
  static MeasurementKind? fromDbName(Object? value) {
    for (final k in values) {
      if (k.dbName == value) return k;
    }
    return null;
  }

  /// Most body fat the table accepts, in percent.
  static const maxBodyFat = 75.0;

  /// Whether the table accepts [value] (stored units): above 0 and below
  /// 1000 (`value < 1000`), and at most [maxBodyFat] for body fat.
  bool accepts(double value) =>
      value.isFinite &&
      value > 0 &&
      value < BodyMeasurement.below &&
      (this != bodyFat || value <= maxBodyFat);

  /// [value] (stored units) in the unit shown with [unit] (Settings' weight
  /// unit): pounds and inches when it is lb (logging.md §16.4). Body fat is
  /// a percentage either way.
  double toDisplay(double value, WeightUnit unit) => switch (this.unit) {
        MeasurementUnit.kg => unit.fromKg(value),
        MeasurementUnit.cm => unit == WeightUnit.lb ? value / BodyMeasurement.cmPerInch : value,
        MeasurementUnit.percent => value,
      };

  /// A [shown] value back in stored units: kg, cm or %.
  double fromDisplay(double shown, WeightUnit unit) => switch (this.unit) {
        MeasurementUnit.kg => unit.toKg(shown),
        MeasurementUnit.cm => unit == WeightUnit.lb ? shown * BodyMeasurement.cmPerInch : shown,
        MeasurementUnit.percent => shown,
      };

  /// "kg" or "lb", "cm" or "in", "%".
  String displayUnit(WeightUnit unit) => switch (this.unit) {
        MeasurementUnit.kg => unit.label,
        MeasurementUnit.cm => unit == WeightUnit.lb ? 'in' : 'cm',
        MeasurementUnit.percent => '%',
      };

  /// [value] (stored units) as shown, to one decimal: "81.1 kg",
  /// "178.8 lb", "86 cm", "33.9 in", "18.5%".
  String format(double value, WeightUnit unit) => _withUnit(formatNumber(toDisplay(value, unit)), unit);

  /// A change of [delta] (stored units) as shown, signed: "−0.4 kg",
  /// "+1.2 in", "±0 cm" when it rounds to nothing.
  String formatChange(double delta, WeightUnit unit) {
    final shown = (toDisplay(delta.abs(), unit) * 10).round() / 10;
    final sign = shown == 0 ? '±' : (delta < 0 ? '−' : '+');
    return _withUnit('$sign${formatNumber(shown)}', unit);
  }

  String _withUnit(String number, WeightUnit unit) =>
      this.unit == MeasurementUnit.percent ? '$number%' : '$number ${displayUnit(unit)}';
}

/// How a kind's value is stored: always metric (logging.md §16.4).
enum MeasurementUnit { kg, cm, percent }

/// One body measurement on a day: a weigh-in, a body-fat reading or a tape
/// measurement (`body_measurements`, schema v6). In SQLite rather than a
/// Hive box because bodyweight volume joins them with sets by date
/// (logging.md §17). [value] is in [MeasurementKind.unit]: kg, % or cm,
/// whatever unit the lifter enters it in.
class BodyMeasurement {
  const BodyMeasurement({
    required this.id,
    required this.kind,
    required this.value,
    required this.measuredAt,
    this.note,
  });

  /// Values must be below this (the table's `value < 1000`).
  static const below = 1000.0;

  /// Centimeters in an inch, exactly.
  static const cmPerInch = 2.54;

  final String id;
  final MeasurementKind kind;

  /// In [MeasurementKind.unit].
  final double value;
  final DateTime measuredAt;
  final String? note;

  /// Whether the table accepts [value] for [kind].
  bool get isValid => kind.accepts(value);

  BodyMeasurement copyWith({
    MeasurementKind? kind,
    double? value,
    DateTime? measuredAt,
    String? Function()? note,
  }) =>
      BodyMeasurement(
        id: id,
        kind: kind ?? this.kind,
        value: value ?? this.value,
        measuredAt: measuredAt ?? this.measuredAt,
        note: note != null ? note() : this.note,
      );

  Map<String, Object?> toMap() => {
        'id': id,
        'measured_at': measuredAt.millisecondsSinceEpoch,
        'kind': kind.dbName,
        'value': value,
        'note': note,
      };

  /// Reads a row; null for a kind this build doesn't know.
  static BodyMeasurement? fromMap(Map<String, Object?> m) {
    final kind = MeasurementKind.fromDbName(m['kind']);
    if (kind == null) return null;
    return BodyMeasurement(
      id: m['id'] as String,
      kind: kind,
      value: (m['value'] as num).toDouble(),
      measuredAt: DateTime.fromMillisecondsSinceEpoch(m['measured_at'] as int),
      note: m['note'] as String?,
    );
  }

  @override
  String toString() => 'BodyMeasurement(${kind.dbName} $value at $measuredAt)';
}
