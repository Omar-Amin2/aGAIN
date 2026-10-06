import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/utils/csv.dart';

void main() {
  group('encode', () {
    test('quotes only the fields that need it, doubling quotes', () {
      expect(Csv.row(['plain', 'a,b', 'say "hi"', 'two\nlines', 'cr\rhere', null, 42, 2.5]),
          'plain,"a,b","say ""hi""","two\nlines","cr\rhere",,42,2.5');
    });

    test('keeps edge whitespace by quoting it, and empty stays empty', () {
      expect(Csv.row([' lead', 'trail ', '', 'mid dle']), '" lead","trail ",,mid dle');
    });

    test('a semicolon only needs quotes when it is the delimiter', () {
      expect(Csv.row(['a;b', 'c,d'], delimiter: ';'), '"a;b";c,d');
      expect(Csv.row(['a;b']), 'a;b');
    });

    test('every record ends in CRLF, after a BOM', () {
      final text = Csv.encode([
        ['a', 'b'],
        ['1', '2'],
      ]);
      expect(text, '\uFEFFa,b\r\n1,2\r\n');
      expect(Csv.encode([['x']], withBom: false), 'x\r\n');
    });

    test('the bytes are UTF-8 with the BOM first', () {
      final bytes = Csv.encodeBytes([
        ['تمرين الضغط'],
      ]);
      expect(bytes.take(3), [0xEF, 0xBB, 0xBF]);
      expect(utf8.decode(bytes.sublist(3)), 'تمرين الضغط\r\n');
    });
  });

  group('decode', () {
    test('handles quotes, embedded delimiters and line breaks, CRLF and a BOM', () {
      expect(Csv.decode('\uFEFFa,b\r\n"x, ""y""","line\nbreak"\r\n\r\n'), [
        ['a', 'b'],
        ['x, "y"', 'line\nbreak'],
      ]);
    });

    test('sniffs a semicolon delimiter, keeping decimal commas in the field', () {
      expect(Csv.decode('a;b;c\n1;2,5;3'), [
        ['a', 'b', 'c'],
        ['1', '2,5', '3'],
      ]);
      expect(Csv.sniffDelimiter('"Workout #";"Date";"Workout Name"'), ';');
      expect(Csv.sniffDelimiter('Date,Workout Name,"a;b;c;d"'), ',', reason: 'quoted ; ignored');
    });

    test('LF and CR line endings, trailing empty fields and no final break', () {
      expect(Csv.decode('a,b,\n1,,\r2,3,4'), [
        ['a', 'b', ''],
        ['1', '', ''],
        ['2', '3', '4'],
      ]);
    });

    test('a line holding one empty quoted field is a record; a blank line is not', () {
      expect(Csv.decode('a\n\n""\n'), [
        ['a'],
        [''],
      ]);
    });

    test('round-trips anything encode writes', () {
      final rows = [
        ['id', 'name', 'notes'],
        ['1', 'Bench, "Paused"', 'first line\r\nsecond line'],
        ['2', ' ضغط البنش ', ''],
        ['3', 'Squat 🏋️', ';'],
      ];
      expect(Csv.decode(Csv.encode(rows)), rows);
      expect(Csv.decode(utf8.decode(Csv.encodeBytes(rows))), rows);
    });
  });
}
