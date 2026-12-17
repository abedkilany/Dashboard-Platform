import 'dart:convert';

/// Limits used by file import. Callers may lower them for a specific operation.
const int defaultMaxImportBytes = 250 * 1024 * 1024;
const int defaultMaxImportRows = 1000000;

/// A bounded, typed CSV table. Values remain strings until schema conversion.
final class CsvTable {
  const CsvTable({required this.columns, required this.rows});
  final List<String> columns;
  final List<List<String>> rows;
}

/// Parses UTF-8 CSV from already bounded bytes; never opens a path or writes data.
CsvTable parseCsv(
  List<int> bytes, {
  int maxBytes = defaultMaxImportBytes,
  int maxRows = defaultMaxImportRows,
}) {
  if (maxBytes < 0 || bytes.length > maxBytes) {
    throw const FormatException('CSV exceeds the byte limit');
  }
  final text = utf8.decode(bytes, allowMalformed: false);
  final records = _records(text);
  if (records.isEmpty) throw const FormatException('CSV is empty');
  final columns = records.first;
  if (columns.isEmpty || columns.any((v) => v.isEmpty) ||
      columns.toSet().length != columns.length) {
    throw const FormatException('CSV header is empty or duplicated');
  }
  final data = records.skip(1).toList(growable: false);
  if (data.length > maxRows) throw const FormatException('CSV exceeds row limit');
  if (data.any((row) => row.length != columns.length)) {
    throw const FormatException('CSV row width does not match header');
  }
  return CsvTable(
    columns: List.unmodifiable(columns),
    rows: List.unmodifiable(data.map((row) => List<String>.unmodifiable(row))),
  );
}

List<List<String>> _records(String input) {
  final result = <List<String>>[];
  var row = <String>[];
  final field = StringBuffer();
  var quoted = false;
  for (var i = 0; i < input.length; i++) {
    final c = input[i];
    if (quoted) {
      if (c == '"') {
        if (i + 1 < input.length && input[i + 1] == '"') {
          field.write('"');
          i++;
        } else {
          quoted = false;
        }
      } else {
        field.write(c);
      }
    } else if (c == '"') {
      if (field.length != 0) throw const FormatException('Unexpected quote');
      quoted = true;
    } else if (c == ',') {
      row.add(field.toString());
      field.clear();
    } else if (c == '\n' || c == '\r') {
      if (c == '\r' && i + 1 < input.length && input[i + 1] == '\n') i++;
      row.add(field.toString());
      field.clear();
      result.add(row);
      row = <String>[];
    } else {
      field.write(c);
    }
  }
  if (quoted) throw const FormatException('Unterminated quoted field');
  if (field.length > 0 || row.isNotEmpty) {
    row.add(field.toString());
    result.add(row);
  }
  return result;
}
