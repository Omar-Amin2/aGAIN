// The InBody sheet parser (decisions, 18 Oct) on what text recognition
// returns for a result sheet: the synthetic fixtures written to the 270,
// 570 and 770 layouts, and every real photo's dump in
// test/fixtures/inbody/photos/ (README there). Each fixture says what must
// be read; a value the parser isn't sure of must be missing, never guessed.
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/models/body_measurement.dart';
import 'package:workout_tracker/services/inbody/inbody_sheet_parser.dart';

List<File> _fixtures() => [
      for (final dir in ['synthetic', 'photos'])
        ...Directory('test/fixtures/inbody/$dir')
            .listSync()
            .whereType<File>()
            .where((f) => f.path.endsWith('.json')),
    ]..sort((a, b) => a.path.compareTo(b.path));

List<OcrLine> _lines(Map<String, Object?> fixture) =>
    [for (final l in fixture['lines'] as List) OcrLine.fromJson(l as Map<Object?, Object?>)];

void main() {
  // A hand-held photo is rarely level: each line's box shifts with where it
  // sits across the sheet, and grows by its own rise.
  group('a tilted photo reads as a level one', () {
    for (final file in Directory('test/fixtures/inbody/synthetic').listSync().whereType<File>()) {
      final json = jsonDecode(file.readAsStringSync()) as Map<String, Object?>;
      final level = [for (final l in json['lines'] as List) OcrLine.fromJson(l as Map)];
      for (final degrees in [-5, -3, -2, -1, 1, 2, 3, 5]) {
        test('${file.uri.pathSegments.last} at $degrees°', () {
          // A4 (210×297), turned about its middle, in fractions of the image.
          final slope = math.tan(degrees * math.pi / 180) * 210 / 297;
          final tilted = [
            for (final l in level)
              () {
                final shift = slope * ((l.left + l.right) / 2 - 0.5);
                final rise = slope.abs() * (l.right - l.left);
                return OcrLine(l.text,
                    left: l.left,
                    right: l.right,
                    top: l.top + shift - rise / 2,
                    bottom: l.bottom + shift + rise / 2,
                    slope: slope);
              }(),
          ];
          final want = InBodySheetParser.parse(level, now: DateTime(2027));
          final got = InBodySheetParser.parse(tilted, now: DateTime(2027));
          expect(got.values, want.values);
          expect(got.measuredAt, want.measuredAt);
        });
      }
    }
  });

  final now = DateTime(2026, 12, 31);

  for (final file in _fixtures()) {
    final name = file.uri.pathSegments.last;
    test(name, () {
      final fixture = jsonDecode(file.readAsStringSync()) as Map<String, Object?>;
      final expected = fixture['expect'] as Map<String, Object?>;
      final reading = InBodySheetParser.parse(_lines(fixture), now: now);
      final values = {
        for (final MapEntry(:key, :value) in (expected['values'] as Map<String, Object?>).entries)
          MeasurementKind.fromDbName(key)!: (value as num).toDouble(),
      };
      expect(reading.values.keys, unorderedEquals(values.keys), reason: 'what was read');
      for (final MapEntry(key: kind, :value) in values.entries) {
        expect(reading.values[kind], closeTo(value, 0.051), reason: kind.dbName);
      }
      expect(reading.flagged.map((k) => k.dbName),
          unorderedEquals((expected['flagged'] as List?) ?? const []), reason: 'flagged');
      expect(reading.model, expected['model']);
      final date = expected['date'] as String?;
      expect(reading.measuredAt, date == null ? isNull : DateTime.parse(date));
      final height = expected['heightCm'] as num?;
      expect(reading.heightCm, height == null ? isNull : closeTo(height, 0.1));
      expect(reading.inPounds, expected['inPounds'] ?? false);
    });
  }

  group('rules', () {
    OcrLine at(String text, double x, double y) =>
        OcrLine(text, left: x, top: y, right: x + 0.01 * text.length, bottom: y + 0.012);

    test('a normal range or a bar scale is never the value', () {
      final r = InBodySheetParser.parse([
        at('Skeletal Muscle Mass (kg)', 0.05, 0.10),
        at('(29.5~36.1)', 0.40, 0.10),
        at('70 80 90 100 110 120 %', 0.55, 0.101),
      ], now: now);
      expect(r.values, isEmpty);
    });

    test('out of its sane range: left out, not clamped', () {
      final r = InBodySheetParser.parse([at('PBF 81.0', 0.05, 0.1), at('Weight (kg) 900', 0.05, 0.2)], now: now);
      expect(r.values, isEmpty);
      expect(r.missing, contains(MeasurementKind.bodyFat));
    });

    test('the weight control advice is not the weight', () {
      final r = InBodySheetParser.parse([
        at('Target Weight 70.1 kg', 0.7, 0.1),
        at('Weight Control -2.5 kg', 0.7, 0.12),
      ], now: now);
      expect(r.values, isEmpty);
    });

    test('a test date in the future is not taken; a day above 12 says which is the day', () {
      expect(InBodySheetParser.parse([at('Test Date 2027.01.02', 0.1, 0.1)], now: now).measuredAt, isNull);
      expect(InBodySheetParser.parse([at('Test Date 10/13/2026', 0.1, 0.1)], now: now).measuredAt,
          DateTime(2026, 10, 13));
      expect(InBodySheetParser.parse([at('Test Date 13/10/2026', 0.1, 0.1)], now: now).measuredAt,
          DateTime(2026, 10, 13));
      expect(InBodySheetParser.parse([at('Test Date 30.02.2026', 0.1, 0.1)], now: now).measuredAt, isNull);
    });

    test('the values it reads are what the table accepts', () {
      for (final MapEntry(key: kind, value: (lo, hi)) in InBodySheetParser.saneRanges.entries) {
        expect(kind.accepts(lo) && kind.accepts(hi), isTrue, reason: kind.dbName);
      }
      expect(InBodySheetParser.saneRanges.keys, unorderedEquals(MeasurementKind.scan));
    });
  });
}
