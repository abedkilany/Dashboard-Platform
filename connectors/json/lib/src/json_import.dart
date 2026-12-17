import 'dart:convert';

const int defaultJsonImportMaxBytes = 250 * 1024 * 1024;
const int defaultJsonImportMaxRows = 1000000;

/// Parses a JSON array of objects without filesystem access or side effects.
/// Nested values are retained as decoded JSON values; schema typing is separate.
List<Map<String, Object?>> parseJsonRows(
  List<int> bytes, {
  int maxBytes = defaultJsonImportMaxBytes,
  int maxRows = defaultJsonImportMaxRows,
}) {
  if (maxBytes < 0 || bytes.length > maxBytes) {
    throw const FormatException('JSON exceeds the byte limit');
  }
  final Object? decoded;
  try {
    decoded = jsonDecode(utf8.decode(bytes, allowMalformed: false));
  } on FormatException {
    rethrow;
  }
  if (decoded is! List<Object?>) {
    throw const FormatException('JSON root must be an array');
  }
  if (maxRows < 0 || decoded.length > maxRows) {
    throw const FormatException('JSON exceeds row limit');
  }
  final rows = <Map<String, Object?>>[];
  for (final value in decoded) {
    if (value is! Map<String, Object?> || value.keys.any((k) => k is! String)) {
      throw const FormatException('JSON rows must be objects with string keys');
    }
    rows.add(Map<String, Object?>.unmodifiable(value));
  }
  return List<Map<String, Object?>>.unmodifiable(rows);
}
