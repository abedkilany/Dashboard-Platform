import 'dart:convert';

const int defaultJsonImportMaxBytes = 250 * 1024 * 1024;
/// Conservative proposal; requires architect approval before product default use.
const int proposedJsonImportMaxRows = 100000;
const int defaultJsonImportMaxRows = proposedJsonImportMaxRows;
const int defaultJsonImportMaxDepth = 64;
const int defaultJsonImportMaxDecodedChars = 250 * 1024 * 1024;

/// Parses bounded JSON rows; pre-scans depth and root row count before decoding.
/// Nested values retain decoded JSON types; schema typing is separate.
List<Map<String, Object?>> parseJsonRows(
  List<int> bytes, {
  int maxBytes = defaultJsonImportMaxBytes,
  int maxRows = defaultJsonImportMaxRows,
  int maxDepth = defaultJsonImportMaxDepth,
  int maxDecodedChars = defaultJsonImportMaxDecodedChars,
}) {
  if (maxBytes < 0 || bytes.length > maxBytes) {
    throw const FormatException('JSON exceeds the byte limit');
  }
  final text = utf8.decode(bytes, allowMalformed: false);
  if (text.length > maxDecodedChars) {
    throw const FormatException('JSON exceeds decoded character limit');
  }
  _preflight(text, maxRows: maxRows, maxDepth: maxDepth);
  final decoded = jsonDecode(text);
  if (decoded is! List<Object?>) {
    throw const FormatException('JSON root must be an array');
  }
  final rows = <Map<String, Object?>>[];
  for (final value in decoded) {
    if (value is! Map<String, Object?>) {
      throw const FormatException('JSON rows must be objects with string keys');
    }
    rows.add(Map<String, Object?>.unmodifiable(value));
  }
  return List<Map<String, Object?>>.unmodifiable(rows);
}

void _preflight(String text, {required int maxRows, required int maxDepth}) {
  if (maxRows < 0 || maxDepth < 1) throw const FormatException('Invalid JSON limits');
  var depth = 0;
  var inString = false;
  var escaped = false;
  var rootStarted = false;
  var rootClosed = false;
  var expectRow = true;
  var rowCount = 0;
  for (var i = 0; i < text.length; i++) {
    final c = text[i];
    if (inString) {
      if (escaped) {
        escaped = false;
      } else if (c == r'\') {
        escaped = true;
      } else if (c == '"') {
        inString = false;
      }
      continue;
    }
    if (c == '"') {
      inString = true;
      continue;
    }
    if (!rootStarted) {
      if (c.trim().isEmpty) continue;
      if (c != '[') throw const FormatException('JSON root must be an array');
      rootStarted = true;
      depth = 1;
      continue;
    }
    if (rootClosed) {
      if (c.trim().isNotEmpty) throw const FormatException('Trailing JSON content');
      continue;
    }
    if (depth == 1) {
      if (c.trim().isEmpty) continue;
      if (expectRow) {
        if (c == ']' && rowCount == 0) {
          depth = 0;
          rootClosed = true;
          continue;
        }
        if (c != '{') {
          throw const FormatException('JSON rows must be objects with string keys');
        }
        rowCount++;
        if (rowCount > maxRows) throw const FormatException('JSON exceeds row limit');
        expectRow = false;
        depth++;
        if (depth > maxDepth) throw const FormatException('JSON exceeds nesting limit');
        continue;
      }
      if (c == ',') {
        expectRow = true;
        continue;
      }
      if (c == ']') {
        depth = 0;
        rootClosed = true;
        continue;
      }
      throw const FormatException('Malformed JSON array');
    }
    if (c == '[' || c == '{') {
      depth++;
      if (depth > maxDepth) throw const FormatException('JSON exceeds nesting limit');
    } else if (c == ']' || c == '}') {
      depth--;
      if (depth < 1) throw const FormatException('Malformed JSON structure');
    }
  }
  if (!rootStarted || !rootClosed || depth != 0 || inString || escaped ||
      (expectRow && rowCount > 0)) {
    throw const FormatException('Malformed JSON structure');
  }
}
