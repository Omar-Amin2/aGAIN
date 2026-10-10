import '../config/training_limits.dart';

enum WeightUnit {
  kg,
  lb;

  static const _lbPerKg = 2.2046226218;

  String get label => name;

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
  if (v >= 1000000) return '${formatNumber(v / 1000000)}M';
  if (v >= 1000) return '${formatNumber(v / 1000)}k';
  return formatNumber(v);
}

/// 1 -> "1 set", 3 -> "3 sets".
String plural(int n, String noun) => '$n $noun${n == 1 ? '' : 's'}';

/// Length of a workout: "48 min", "1h 04m"; "—" for 0, an unknown length
/// (an imported workout whose file had none).
String formatWorkoutLength(int seconds) {
  if (seconds <= 0) return '—';
  final minutes = (seconds / 60).round();
  if (minutes < 60) return '$minutes min';
  return '${minutes ~/ 60}h ${(minutes % 60).toString().padLeft(2, '0')}m';
}

/// A distance of [meters] in the unit that goes with [unit] (logging.md
/// §14.5, as CSV export has it): "5 km" with kg, "3.1 mi" with lb.
String formatDistance(double meters, WeightUnit unit) => unit == WeightUnit.kg
    ? '${formatNumber(meters / 1000)} km'
    : '${formatNumber(meters / _metersPerMile)} mi';

const _metersPerMile = 1609.344;

String formatDuration(int seconds) {
  final h = seconds ~/ 3600;
  final m = (seconds % 3600) ~/ 60;
  final s = seconds % 60;
  if (h > 0) return '${h}h ${m.toString().padLeft(2, '0')}m';
  return '$m:${s.toString().padLeft(2, '0')}';
}
