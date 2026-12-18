import 'dart:convert';

import 'package:test/test.dart';

import '../lib/src/json_import.dart';

void main() {
  test('preserves typed JSON values', () {
    final rows = parseJsonRows(utf8.encode('[{"n":2,"ok":true,"v":null}]'));
    expect(rows.single, {'n': 2, 'ok': true, 'v': null});
  });

  test('rejects non-array, non-object row, invalid encoding and limits', () {
    expect(() => parseJsonRows(utf8.encode('{}')), throwsFormatException);
    expect(() => parseJsonRows(utf8.encode('[1]')), throwsFormatException);
    expect(() => parseJsonRows(utf8.encode('[\"large\",\"large\"]'), maxRows: 1), throwsFormatException);
    expect(() => parseJsonRows([0xff]), throwsFormatException);
    expect(() => parseJsonRows(utf8.encode('[{}]'), maxRows: 0), throwsFormatException);
    expect(() => parseJsonRows(utf8.encode('[]'), maxBytes: 1), throwsFormatException);
    expect(() => parseJsonRows(utf8.encode('[{},{}]'), maxRows: 1), throwsFormatException);
    expect(() => parseJsonRows(utf8.encode('[{\"x\":[[[1]]]}]'), maxDepth: 3), throwsFormatException);
  });
}
