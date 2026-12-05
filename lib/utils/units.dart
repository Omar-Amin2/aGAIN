import '../config/training_limits.dart';
import '../l10n/l10n.dart';

export '../l10n/l10n.dart' show plural;

enum LengthUnit {
  cm,
  inch;

  String get label => this == LengthUnit.cm ? 'cm' : 'in';
  String get heightLabel => this == LengthUnit.cm ? 'cm' : 'ft · in';
}

enum UnitPreset { metric, imperial, custom }

enum WeightUnit {
  kg,
  lb;

  static const _lbPerKg = 2.2046226218;

  String get label => name;

  /// The unit as a screen reader says it: "kilograms", "pounds".
  String get spokenName => this == WeightUnit.kg ? tr('kilograms') : tr('pounds');

  /// kg (storage) -> display unit.
  double fromKg(double kilograms) =>
      this == WeightUnit.kg ? kilograms : kilograms * _lbPerKg;

  /// display unit -> kg (storage).
  double toKg(double value) =>
      this == WeightUnit.kg ? value : value / _lbPerKg;

  /// The workout's ± on the weight in this unit: 2.5 kg or 5 lb
  /// ([TrainingLimits.fineStep]).
  double get step => TrainingLimits.fineStep(this);

  String format(double kilograms, {bool withUnit = true}) {
    final v = fromKg(kilograms);
    final text = formatNumber(v);
    return withUnit ? '$text $label' : text;
  }
}

/// 60 -> "60", 62.5 -> "62.5", 62.456 -> "62.5".
String formatNumber(double v) {
  final r = (v * 10).round() / 10;
  return r == r.roundToDouble() ? r.toStringAsFixed(0) : r.toStringAsFixed(1);
}

/// Plate loads come in 1.25 kg steps: 41.25 -> "41.25", 40 -> "40".
String formatPlateWeight(double v) {
  final r = (v * 100).round() / 100;
  var t = r.toStringAsFixed(2);
  t = t.replaceFirst(RegExp(r'0+$'), '').replaceFirst(RegExp(r'\.$'), '');
  return t;
}

/// 12500 -> "12.5k"
String formatCompact(double v) {
  if (v >= 1000000) return tr('{0}M', [formatNumber(v / 1000000)]);
  if (v >= 1000) return '${formatNumber(v / 1000)}k';
  return formatNumber(v);
}

/// 1 -> "1 set", 3 -> "3 sets".

/// Length of a workout: "48 min", "1h 04m"; "—" for 0, an unknown length
/// (an imported workout whose file had none).
String formatWorkoutLength(int seconds) {
  if (seconds <= 0) return '—';
  final minutes = (seconds / 60).round();
  if (minutes < 60) return '$minutes min';
  return tr('{0}h {1}m', [minutes ~/ 60, (minutes % 60).toString().padLeft(2, '0')]);
}

String formatDuration(int seconds) {
  final h = seconds ~/ 3600;
  final m = (seconds % 3600) ~/ 60;
  final s = seconds % 60;
  if (h > 0) return tr('{0}h {1}m', [h, m.toString().padLeft(2, '0')]);
  return '$m:${s.toString().padLeft(2, '0')}';
}

/// Meters per mile.
const metersPerMile = 1609.344;

/// A distance stored in meters, in the unit that goes with [unit] (logging.md
/// §14.5, as CSV export has it): kilometers with kg ("5.25 km", "5 km",
/// "800 m" under one), miles with lb ("3.11 mi"). Two decimals at most, so a
/// run's record keeps its 5.25. One function for the exercise page, its
/// records and the summary's replace of a run (the merge of main into p8ui
/// joined P5b's one-decimal copy into this one). The meters are rounded
/// before the 1 km test, so 999.6 m reads "1 km", never "1000 m".
String formatDistance(double meters, WeightUnit unit) {
  String two(double v) => formatPlateWeight(v);
  if (unit == WeightUnit.lb) return '${two(meters / metersPerMile)} mi';
  final m = meters.round();
  return m < 1000 ? '$m m' : '${two(meters / 1000)} km';
}

/// Height stored in cm formatted for [unit] ("180 cm" or "5 ft 10.9 in").
String formatHeight(double cm, LengthUnit unit) {
  if (unit == LengthUnit.cm) return tr('{0} cm', [formatNumber(cm)]);
  final total = cm / 2.54;
  var ft = total ~/ 12;
  var inch = ((total - ft * 12) * 10).round() / 10;
  if (inch >= 12) {
    ft += 1;
    inch = 0;
  }
  return tr('{0} ft {1} in', [ft, formatNumber(inch)]);
}
