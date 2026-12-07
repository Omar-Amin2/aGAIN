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
  shoulders('shoulders', 'Shoulders', MeasurementUnit.cm),
  // An InBody result sheet's main table (schema v8; decisions, 18 Oct):
  // read from a photo of the sheet (Pro) or typed in (free).
  skeletalMuscle('skeletalMuscle', 'Skeletal muscle', MeasurementUnit.kg),
  bodyFatMass('bodyFatMass', 'Body fat mass', MeasurementUnit.kg),
  bmi('bmi', 'BMI', MeasurementUnit.none),
  visceralFat('visceralFat', 'Visceral fat level', MeasurementUnit.none),
  bmr('bmr', 'BMR', MeasurementUnit.kcal),
  inBodyScore('inBodyScore', 'InBody score', MeasurementUnit.none);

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

  /// The kinds logged one at a time in the measurement sheet, in its
  /// chips' order: every kind but the scan's own ([scanOnly]), which are
  /// logged together as a scan.
  static final everyday = [for (final k in values) if (!k.scanOnly) k];

  /// The kinds an InBody scan logs, in the sheet's order (its
  /// "Body Composition Analysis" and "Obesity Analysis" tables).
  static const scan = [weight, skeletalMuscle, bodyFatMass, bodyFat, bmi, visceralFat, bmr, inBodyScore];

  /// Only a scan logs it (its check screen, typed in or read); the
  /// measurement sheet edits one but doesn't offer it.
  bool get scanOnly => index >= skeletalMuscle.index;

  /// Most body fat the table accepts, in percent.
  static const maxBodyFat = 75.0;

  /// BMR must be below this, in kcal (`value < 10000`); every other kind
  /// below [BodyMeasurement.below].
  static const bmrBelow = 10000.0;

  /// Whether the table accepts [value] (stored units): above 0 and below
  /// 1000 (`value < 1000`; BMR below [bmrBelow]), and at most [maxBodyFat]
  /// for body fat.
  bool accepts(double value) =>
      value.isFinite &&
      value > 0 &&
      value < (this == bmr ? bmrBelow : BodyMeasurement.below) &&
      (this != bodyFat || value <= maxBodyFat);

  static LengthUnit _length(WeightUnit unit, LengthUnit? length) =>
      length ?? (unit == WeightUnit.lb ? LengthUnit.inch : LengthUnit.cm);

  /// [value] (stored units) in the unit shown with [unit] / [length].
  /// Body fat is a percentage either way.
  double toDisplay(double value, WeightUnit unit, {LengthUnit? length}) => switch (this.unit) {
        MeasurementUnit.kg => unit.fromKg(value),
        MeasurementUnit.cm => _length(unit, length) == LengthUnit.inch ? value / BodyMeasurement.cmPerInch : value,
        MeasurementUnit.percent || MeasurementUnit.kcal || MeasurementUnit.none => value,
      };

  /// A [shown] value back in stored units: kg, cm or %.
  double fromDisplay(double shown, WeightUnit unit, {LengthUnit? length}) => switch (this.unit) {
        MeasurementUnit.kg => unit.toKg(shown),
        MeasurementUnit.cm => _length(unit, length) == LengthUnit.inch ? shown * BodyMeasurement.cmPerInch : shown,
        MeasurementUnit.percent || MeasurementUnit.kcal || MeasurementUnit.none => shown,
      };

  /// "kg" or "lb", "cm" or "in", "%", "kcal"; empty for BMI, the visceral
  /// fat level and the InBody score, which have no unit.
  String displayUnit(WeightUnit unit, {LengthUnit? length}) => switch (this.unit) {
        MeasurementUnit.kg => unit.label,
        MeasurementUnit.cm => _length(unit, length).label,
        MeasurementUnit.percent => '%',
        MeasurementUnit.kcal => 'kcal',
        MeasurementUnit.none => '',
      };

  /// [value] (stored units) as shown, to one decimal: "81.1 kg",
  /// "178.8 lb", "86 cm", "33.9 in", "18.5%", "1650 kcal", "24.1".
  String format(double value, WeightUnit unit, {LengthUnit? length}) =>
      _withUnit(formatNumber(toDisplay(value, unit, length: length)), unit, length: length);

  /// A change of [delta] (stored units) as shown, signed: "−0.4 kg",
  /// "+1.2 in", "±0 cm" when it rounds to nothing. With [withUnit] false the
  /// number alone: "−0.4".
  String formatChange(double delta, WeightUnit unit, {LengthUnit? length, bool withUnit = true}) {
    final shown = (toDisplay(delta.abs(), unit, length: length) * 10).round() / 10;
    final sign = shown == 0 ? '±' : (delta < 0 ? '−' : '+');
    final number = '$sign${formatNumber(shown)}';
    return withUnit ? _withUnit(number, unit, length: length) : number;
  }

  String _withUnit(String number, WeightUnit unit, {LengthUnit? length}) => switch (this.unit) {
        MeasurementUnit.percent => '$number%',
        MeasurementUnit.none => number,
        _ => '$number ${displayUnit(unit, length: length)}',
      };
}

/// How a kind's value is stored: always metric (logging.md §16.4). [kcal]
/// is BMR's; [none] is a number with no unit (BMI, the visceral fat level,
/// the InBody score).
enum MeasurementUnit { kg, cm, percent, kcal, none }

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
    this.scanId,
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

  /// The InBody scan it was logged in (`body_measurements.scan_id`, v8):
  /// the scan's rows share it. Null for one logged on its own.
  final String? scanId;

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
        scanId: scanId,
      );

  Map<String, Object?> toMap() => {
        'id': id,
        'measured_at': measuredAt.millisecondsSinceEpoch,
        'kind': kind.dbName,
        'value': value,
        'note': note,
        'scan_id': scanId,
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
      scanId: m['scan_id'] as String?,
    );
  }

  @override
  String toString() => 'BodyMeasurement(${kind.dbName} $value at $measuredAt)';
}
