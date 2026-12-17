import 'dart:convert';

import 'package:test/test.dart';

import '../lib/src/csv_import.dart';

void main() {
  test('parses quoted commas and doubled quotes', () {
    final table = parseCsv(utf8.encode('name,note\nAda,"a, ""quote"""\n'));
    expect(table.columns, ['name', 'note']);
    expect(table.rows, [['Ada', 'a, "quote"']]);
  });

  test('rejects malformed UTF-8, row width and byte overflow', () {
    expect(() => parseCsv([0xff]), throwsFormatException);
    expect(() => parseCsv(utf8.encode('a,b\n1\n')), throwsFormatException);
    expect(() => parseCsv(utf8.encode('a\n'), maxBytes: 1), throwsFormatException);
  });

  test('rejects unterminated quotes and duplicate headers', () {
    expect(() => parseCsv(utf8.encode('a\n"x')), throwsFormatException);
    expect(() => parseCsv(utf8.encode('a,a\n1,2')), throwsFormatException);
    expect(() => parseCsv(utf8.encode('a\n\"x\"tail')), throwsFormatException);
    expect(() => parseCsv(utf8.encode('a\n1\n2\n'), maxRows: 1), throwsFormatException);
    expect(() => parseCsv(utf8.encode('a\nlong'), maxFieldChars: 2), throwsFormatException);
  });
}
