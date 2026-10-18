import 'dart:math' as math;

import '../../models/body_measurement.dart';

/// One line of text recognised on a photo (`SheetTextReader`): its text and
/// where it sits, as fractions of the image (0 to 1, from the top left).
class OcrLine {
  const OcrLine(this.text, {required this.left, required this.top, required this.right, required this.bottom});

  /// A line from a fixture or the channel: `{t, l, tp, r, b}`.
  factory OcrLine.fromJson(Map<Object?, Object?> json) => OcrLine(
        json['t'] as String,
        left: (json['l'] as num).toDouble(),
        top: (json['tp'] as num).toDouble(),
        right: (json['r'] as num).toDouble(),
        bottom: (json['b'] as num).toDouble(),
      );

  final String text;
  final double left, top, right, bottom;

  double get height => bottom - top;
  double get middle => (top + bottom) / 2;

  Map<String, Object?> toJson() => {'t': text, 'l': left, 'tp': top, 'r': right, 'b': bottom};

  @override
  String toString() => 'OcrLine("$text" @ ${left.toStringAsFixed(2)},${top.toStringAsFixed(2)})';
}

/// What [InBodySheetParser] read: the values it is sure enough of to put
/// on the check screen, and what it couldn't.
class InBodyReading {
  const InBodyReading({
    required this.values,
    required this.flagged,
    this.model,
    this.measuredAt,
    this.heightCm,
    this.inPounds = false,
  });

  /// Each kind read, in stored units (kg, %, kcal; [InBodySheetParser]
  /// converts a sheet printed in pounds).
  final Map<MeasurementKind, double> values;

  /// Kinds read whose values disagree with each other (body fat mass
  /// against weight and body fat %, BMI against weight and height): kept,
  /// but the check screen marks them to look at.
  final Set<MeasurementKind> flagged;

  /// "InBody270", "InBody570", "InBody770"; null when the sheet didn't say.
  final String? model;

  /// The test's date and time, from the sheet's header.
  final DateTime? measuredAt;

  /// The height in the sheet's header (cm), for the BMI check only.
  final double? heightCm;

  /// The sheet was printed in pounds.
  final bool inPounds;

  /// Kinds of the scan's main table it didn't find.
  Iterable<MeasurementKind> get missing => MeasurementKind.scan.where((k) => !values.containsKey(k));

  /// Nothing read at all: not an InBody sheet, or too blurred.
  bool get isEmpty => values.isEmpty;
}

/// Reads an InBody result sheet's main table from the lines text
/// recognition found on its photo (decisions, 18 Oct): the 270, 570 and 770
/// sheets, which print each value beside its English label.
///
/// For each kind it finds the label's line, then the number after the label
/// on that line or, failing that, the nearest number to its right on the
/// same row. The sheet's normal ranges ("(55.0~74.4)") and its bar scales
/// (a line of three or more numbers) are never taken for a value. A value
/// outside the kind's sane range ([saneRanges]) is left out, never guessed:
/// the check screen shows it blank.
abstract final class InBodySheetParser {
  /// What a value of each kind can be, in stored units: anything else is a
  /// misread.
  static const saneRanges = <MeasurementKind, (double, double)>{
    MeasurementKind.weight: (20, 300),
    MeasurementKind.skeletalMuscle: (5, 90),
    MeasurementKind.bodyFatMass: (0.5, 200),
    MeasurementKind.bodyFat: (2, 75),
    MeasurementKind.bmi: (10, 80),
    MeasurementKind.visceralFat: (1, 30),
    MeasurementKind.bmr: (500, 5000),
    MeasurementKind.inBodyScore: (10, 100),
  };

  /// Each kind's label as printed (lower case, spaces collapsed).
  static final _labels = <MeasurementKind, RegExp>{
    MeasurementKind.weight: RegExp(r'^(?:weight|wt)\b'),
    MeasurementKind.skeletalMuscle: RegExp(r'skeletal\s?muscle\s?mass|^smm\b'),
    MeasurementKind.bodyFatMass: RegExp(r'body\s?fat\s?mass'),
    MeasurementKind.bodyFat: RegExp(r'percent\s?body\s?fat|^pbf\b'),
    MeasurementKind.bmi: RegExp(r'^bmi\b|body\s?mass\s?index'),
    MeasurementKind.visceralFat: RegExp(r'visceral\s?fat\s?level'),
    MeasurementKind.bmr: RegExp(r'basal\s?metabolic\s?rate|^bmr\b'),
    MeasurementKind.inBodyScore: RegExp(r'inbody\s?score'),
  };

  /// Lines that hold a label's words but another value: the weight control
  /// advice, the segmental tables, the fat-free mass.
  static final _notTheValue = RegExp(
      r'control|target|ideal|standard|segmental|fat\s?free|lean|history|change|area|analysis');

  /// A normal range: "(55.0~74.4)", "55.0 ~ 74.4", "(1667-1949)".
  static final _range = RegExp(r'\(?\s*\d+(?:[.,]\d+)?\s*[~～\-–]\s*\d+(?:[.,]\d+)?\s*\)?');

  /// Units that hold digits ("kg/m²", "cm²").
  static final _units = RegExp(r'kg\s?/\s?m[²2]|c?m[²2]|\(\s*(?:kg|lbs?|%|l|kcal|cm)\s*\)');

  static final _number = RegExp(r'(?<![\d.,])\d{1,4}(?:[.,]\d{1,2})?(?![\d])');

  /// Reads [lines] (in any order). [now] bounds the test date, which can't
  /// be in the future.
  static InBodyReading parse(List<OcrLine> lines, {DateTime? now}) {
    final sorted = [...lines]..sort((a, b) {
        final byRow = a.top.compareTo(b.top);
        return byRow != 0 ? byRow : a.left.compareTo(b.left);
      });
    final all = sorted.map((l) => l.text).join('\n');
    final lower = all.toLowerCase();
    final inPounds = RegExp(r'\(\s*lbs?\s*\)|\blbs\b').hasMatch(lower) && !RegExp(r'\(\s*kg\s*\)').hasMatch(lower);
    final values = <MeasurementKind, double>{};
    for (final MapEntry(key: kind, value: label) in _labels.entries) {
      final raw = _find(kind, label, sorted);
      if (raw == null) continue;
      final stored = inPounds && kind.unit == MeasurementUnit.kg ? raw * _kgPerLb : raw;
      final (lo, hi) = saneRanges[kind]!;
      if (stored < lo || stored > hi) continue;
      values[kind] = _round(kind, stored);
    }
    final height = _height(sorted);
    return InBodyReading(
      values: values,
      flagged: _disagreeing(values, height),
      model: _model(all),
      measuredAt: _date(sorted, now ?? DateTime.now()),
      heightCm: height,
      inPounds: inPounds,
    );
  }

  static const _kgPerLb = 0.45359237;

  /// One decimal; BMR, the visceral level and the score whole.
  static double _round(MeasurementKind kind, double v) => switch (kind) {
        MeasurementKind.bmr || MeasurementKind.visceralFat || MeasurementKind.inBodyScore => v.roundToDouble(),
        _ => (v * 10).round() / 10,
      };

  static String _clean(String text) => text.toLowerCase().replaceAll(RegExp(r'\s+'), ' ').trim();

  static double? _find(MeasurementKind kind, RegExp label, List<OcrLine> lines) {
    // The visceral fat level is printed "Level 6" on some sheets, and the
    // score "78/100 Points": both say which number is the value.
    if (kind == MeasurementKind.visceralFat) {
      for (final l in lines) {
        final m = RegExp(r'\blevel\s*(\d{1,2})\b').firstMatch(_clean(l.text));
        if (m != null && !_clean(l.text).contains('visceral fat area')) return double.parse(m[1]!);
      }
    }
    if (kind == MeasurementKind.inBodyScore) {
      for (final l in lines) {
        final m = RegExp(r'(\d{1,3})\s*/\s*100').firstMatch(l.text);
        if (m != null) return double.parse(m[1]!);
      }
    }
    for (final l in lines) {
      final text = _clean(l.text);
      final at = label.firstMatch(text);
      if (at == null || _notTheValue.hasMatch(text)) continue;
      // After the label on its own line ("Weight (kg) 72.6 (59.4~80.4)").
      final same = _value(text.substring(at.end));
      if (same != null) return same;
      // Else the row's nearest number to the right of the label.
      final row = [
        for (final o in lines)
          if (!identical(o, l) && o.left >= l.left + 0.01 && _sameRow(l, o)) o,
      ]..sort((a, b) => a.left.compareTo(b.left));
      for (final o in row) {
        final t = _clean(o.text);
        if (_labels.values.any((r) => r.hasMatch(t))) break; // the next column's label
        final v = _value(t);
        if (v != null) return v;
      }
    }
    return null;
  }

  /// The two lines' middles are within a line's height of each other.
  static bool _sameRow(OcrLine a, OcrLine b) =>
      (a.middle - b.middle).abs() <= math.max(a.height, b.height) * 0.6;

  /// The value in [text]: its first number once ranges and units are out;
  /// null when there is none, or three or more (a bar's scale).
  static double? _value(String text) {
    final rest = text.replaceAll(_range, ' ').replaceAll(_units, ' ');
    final numbers = _number.allMatches(rest).toList();
    if (numbers.isEmpty || numbers.length >= 3) return null;
    return double.parse(numbers.first[0]!.replaceAll(',', '.'));
  }

  static String? _model(String all) {
    final m = RegExp(r'inbody\s?(\d{3})', caseSensitive: false).firstMatch(all);
    return m == null ? null : 'InBody${m[1]}';
  }

  static double? _height(List<OcrLine> lines) {
    for (final l in lines) {
      final t = _clean(l.text);
      if (!t.startsWith('height')) continue;
      final m = RegExp(r'(\d{3}(?:[.,]\d)?)\s*cm').firstMatch(t) ?? RegExp(r'(\d{3}(?:[.,]\d)?)').firstMatch(t);
      if (m != null) {
        final v = double.parse(m[1]!.replaceAll(',', '.'));
        if (v >= 100 && v <= 230) return v;
      }
      // "5ft. 10.0in."
      final ft = RegExp(r'(\d)\s*ft\.?\s*(\d{1,2}(?:\.\d)?)\s*in').firstMatch(t);
      if (ft != null) return (int.parse(ft[1]!) * 12 + double.parse(ft[2]!)) * 2.54;
    }
    return null;
  }

  /// Values read that disagree: body fat mass ÷ weight against body fat %
  /// (more than 1.5 points apart), BMI against weight ÷ height² (more than
  /// 1 apart), skeletal muscle at or above the weight.
  static Set<MeasurementKind> _disagreeing(Map<MeasurementKind, double> v, double? heightCm) {
    final out = <MeasurementKind>{};
    final w = v[MeasurementKind.weight];
    final bfm = v[MeasurementKind.bodyFatMass];
    final pbf = v[MeasurementKind.bodyFat];
    if (w != null && bfm != null && pbf != null && (bfm / w * 100 - pbf).abs() > 1.5) {
      out.addAll([MeasurementKind.weight, MeasurementKind.bodyFatMass, MeasurementKind.bodyFat]);
    }
    final bmi = v[MeasurementKind.bmi];
    if (w != null && bmi != null && heightCm != null) {
      final m = heightCm / 100;
      if ((w / (m * m) - bmi).abs() > 1) out.addAll([MeasurementKind.bmi, MeasurementKind.weight]);
    }
    final smm = v[MeasurementKind.skeletalMuscle];
    if (w != null && smm != null && smm >= w) out.add(MeasurementKind.skeletalMuscle);
    return out;
  }

  /// The test date: on the "Test Date" line or the line after it, else the
  /// sheet's first date. "2024.03.15 18:22", "15.03.2024", "03/15/2024"
  /// (a day above 12 decides between day and month; otherwise the year
  /// first or the day first, as Egypt's and most sheets print it).
  static DateTime? _date(List<OcrLine> lines, DateTime now) {
    final labelled = lines.indexWhere((l) => _clean(l.text).contains('test date'));
    final order = [
      if (labelled >= 0) ...lines.skip(labelled).take(3),
      ...lines,
    ];
    for (final l in order) {
      final d = _dateIn(l.text);
      if (d != null && d.year >= 2000 && !d.isAfter(now)) return d;
    }
    return null;
  }

  static DateTime? _dateIn(String text) {
    final time = RegExp(r'(\d{1,2}):(\d{2})').firstMatch(text);
    final h = time == null ? 0 : int.parse(time[1]!);
    final min = time == null ? 0 : int.parse(time[2]!);
    DateTime? make(int y, int mo, int d) {
      if (mo < 1 || mo > 12 || d < 1 || d > 31 || h > 23 || min > 59) return null;
      final out = DateTime(y, mo, d, h, min);
      return out.month == mo ? out : null; // not Feb 30
    }

    final ymd = RegExp(r'(20\d{2})\s?[./-]\s?(\d{1,2})\s?[./-]\s?(\d{1,2})').firstMatch(text);
    if (ymd != null) return make(int.parse(ymd[1]!), int.parse(ymd[2]!), int.parse(ymd[3]!));
    final dmy = RegExp(r'(\d{1,2})\s?[./-]\s?(\d{1,2})\s?[./-]\s?(20\d{2})').firstMatch(text);
    if (dmy != null) {
      final a = int.parse(dmy[1]!), b = int.parse(dmy[2]!), y = int.parse(dmy[3]!);
      return b > 12 ? make(y, a, b) : make(y, b, a);
    }
    return null;
  }
}
