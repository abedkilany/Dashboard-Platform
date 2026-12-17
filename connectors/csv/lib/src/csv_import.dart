import 'dart:convert';

/// File import ceiling approved by G0.3. Callers may lower it per operation.
const int defaultMaxImportBytes = 250 * 1024 * 1024;
/// Conservative proposal; requires architect approval before product default use.
const int proposedMaxImportRows = 100000;
const int defaultMaxImportRows = proposedMaxImportRows;
const int defaultMaxImportColumns = 4096;
const int defaultMaxImportFieldChars = 1024 * 1024;
const int defaultMaxImportDecodedChars = 250 * 1024 * 1024;

/// A bounded CSV table. Values remain strings until schema conversion.
final class CsvTable {
  const CsvTable({required this.columns, required this.rows});
  final List<String> columns;
  final List<List<String>> rows;
}

/// Parses UTF-8 CSV from bounded bytes; never opens a path or writes data.
CsvTable parseCsv(
  List<int> bytes, {
  int maxBytes = defaultMaxImportBytes,
  int maxRows = defaultMaxImportRows,
  int maxColumns = defaultMaxImportColumns,
  int maxFieldChars = defaultMaxImportFieldChars,
  int maxDecodedChars = defaultMaxImportDecodedChars,
}) {
  if (maxBytes < 0 || bytes.length > maxBytes) {
    throw const FormatException('CSV exceeds the byte limit');
  }
  final text = utf8.decode(bytes, allowMalformed: false);
  if (text.length > maxDecodedChars) {
    throw const FormatException('CSV exceeds decoded character limit');
  }
  final rows = <List<String>>[];
  List<String>? columns;
  var row = <String>[];
  final field = StringBuffer();
  var quoted = false;
  var closedQuote = false;
  void finishField() {
    if (field.length > maxFieldChars) {
      throw const FormatException('CSV field exceeds character limit');
    }
    row.add(field.toString());
    field.clear();
    closedQuote = false;
    if (row.length > maxColumns) {
      throw const FormatException('CSV exceeds column limit');
    }
  }
  void finishRow() {
    finishField();
    if (columns == null) {
      if (row.isEmpty || row.any((v) => v.isEmpty) || row.toSet().length != row.length) {
        throw const FormatException('CSV header is empty or duplicated');
      }
      columns = List.unmodifiable(row);
    } else {
      if (row.length != columns!.length) {
        throw const FormatException('CSV row width does not match header');
      }
      if (rows.length >= maxRows) {
        throw const FormatException('CSV exceeds row limit');
      }
      rows.add(List.unmodifiable(row));
    }
    row = <String>[];
  }

  for (var i = 0; i < text.length; i++) {
    final c = text[i];
    if (quoted) {
      if (c == '"') {
        if (i + 1 < text.length && text[i + 1] == '"') {
          field.write('"');
          i++;
        } else {
          quoted = false;
          closedQuote = true;
        }
      } else {
        field.write(c);
        if (field.length > maxFieldChars) {
          throw const FormatException('CSV field exceeds character limit');
        }
      }
    } else if (closedQuote) {
      if (c == ',') {
        finishField();
      } else if (c == '\n' || c == '\r') {
        if (c == '\r' && i + 1 < text.length && text[i + 1] == '\n') i++;
        finishRow();
      } else {
        throw const FormatException('Unexpected character after closing quote');
      }
    } else if (c == '"') {
      if (field.length != 0) throw const FormatException('Unexpected quote');
      quoted = true;
    } else if (c == ',') {
      finishField();
    } else if (c == '\n' || c == '\r') {
      if (c == '\r' && i + 1 < text.length && text[i + 1] == '\n') i++;
      finishRow();
    } else {
      field.write(c);
      if (field.length > maxFieldChars) {
        throw const FormatException('CSV field exceeds character limit');
      }
    }
  }
  if (quoted) throw const FormatException('Unterminated quoted field');
  if (closedQuote || field.length > 0 || row.isNotEmpty) finishRow();
  if (columns == null) throw const FormatException('CSV is empty');
  return CsvTable(columns: columns!, rows: List.unmodifiable(rows));
}
