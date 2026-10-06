import 'dart:convert';

/// Our own RFC 4180 CSV codec: quoting, `""` escapes, CRLF, a UTF-8 BOM and
/// delimiter sniffing. The exporter writes with it and the importer (P7)
/// reads with it, so both agree on every edge case.
class Csv {
  Csv._();

  /// U+FEFF. Excel needs it to open a UTF-8 file (Arabic names) correctly.
  static const bom = '\uFEFF';

  /// RFC 4180 line ending, which every spreadsheet app reads.
  static const lineBreak = '\r\n';

  /// [value] as one field: null is empty, and a field holding the
  /// delimiter, a quote, a line break or edge whitespace is quoted with its
  /// quotes doubled.
  static String field(Object? value, {String delimiter = ','}) {
    final text = value?.toString() ?? '';
    final quote = text.contains(delimiter) ||
        text.contains('"') ||
        text.contains('\n') ||
        text.contains('\r') ||
        (text.isNotEmpty && text.trim().length != text.length);
    return quote ? '"${text.replaceAll('"', '""')}"' : text;
  }

  /// One record, without its line break.
  static String row(Iterable<Object?> values, {String delimiter = ','}) =>
      values.map((v) => field(v, delimiter: delimiter)).join(delimiter);

  /// [rows] as CSV text, every record (the last too) ending in CRLF, with
  /// a leading [bom] unless [withBom] is false.
  static String encode(Iterable<Iterable<Object?>> rows,
      {String delimiter = ',', bool withBom = true}) {
    final out = StringBuffer(withBom ? bom : '');
    for (final r in rows) {
      out
        ..write(row(r, delimiter: delimiter))
        ..write(lineBreak);
    }
    return out.toString();
  }

  /// [encode] as UTF-8 bytes: the file's contents.
  static List<int> encodeBytes(Iterable<Iterable<Object?>> rows, {String delimiter = ','}) =>
      utf8.encode(encode(rows, delimiter: delimiter));

  /// The delimiter of a file whose first line is [header]: `;` when it has
  /// more semicolons than commas outside quotes (Strong 6.x), otherwise `,`.
  static String sniffDelimiter(String header) {
    var commas = 0, semicolons = 0;
    var quoted = false;
    for (final ch in header.codeUnits) {
      if (ch == _quote) {
        quoted = !quoted;
      } else if (!quoted) {
        if (ch == _lf || ch == _cr) break;
        if (ch == _comma) commas++;
        if (ch == _semicolon) semicolons++;
      }
    }
    return semicolons > commas ? ';' : ',';
  }

  /// Reads CSV [text]: a leading BOM is dropped, the delimiter is sniffed
  /// from the first line unless given, CRLF, LF and CR all end a record, and
  /// blank lines are skipped. Quoted fields keep their delimiters, line
  /// breaks and (undoubled) quotes.
  static List<List<String>> decode(String text, {String? delimiter}) {
    if (text.startsWith(bom)) text = text.substring(1);
    final sep = (delimiter ?? sniffDelimiter(text)).codeUnitAt(0);
    final units = text.codeUnits;
    final rows = <List<String>>[];
    var record = <String>[];
    final value = StringBuffer();
    var quoted = false;
    // Whether the current record has anything at all, so a blank line is
    // skipped while a line holding one empty quoted field is not.
    var started = false;

    void endField() {
      record.add(value.toString());
      value.clear();
    }

    void endRecord() {
      endField();
      if (started) rows.add(record);
      record = <String>[];
      started = false;
    }

    for (var i = 0; i < units.length; i++) {
      final ch = units[i];
      if (quoted) {
        if (ch != _quote) {
          value.writeCharCode(ch);
        } else if (i + 1 < units.length && units[i + 1] == _quote) {
          value.writeCharCode(_quote);
          i++;
        } else {
          quoted = false;
        }
      } else if (ch == _quote) {
        quoted = true;
        started = true;
      } else if (ch == sep) {
        endField();
        started = true;
      } else if (ch == _cr || ch == _lf) {
        if (ch == _cr && i + 1 < units.length && units[i + 1] == _lf) i++;
        endRecord();
      } else {
        value.writeCharCode(ch);
        started = true;
      }
    }
    if (started) endRecord();
    return rows;
  }

  static const _quote = 0x22, _comma = 0x2C, _semicolon = 0x3B, _cr = 0x0D, _lf = 0x0A;
}
