import 'dart:convert';
import 'dart:typed_data';

const int defaultXlsxMaxArchiveBytes = 250 * 1024 * 1024;
const int defaultXlsxMaxEntries = 10000;
const int defaultXlsxMaxExpandedBytes = 512 * 1024 * 1024;
const int defaultXlsxMaxEntryBytes = 128 * 1024 * 1024;
const int defaultXlsxMaxCompressionRatio = 1000;

final class XlsxArchiveException implements Exception {
  const XlsxArchiveException(this.code);
  final String code;

  @override
  String toString() => 'XlsxArchiveException($code)';
}

final class XlsxArchiveEntry {
  const XlsxArchiveEntry({
    required this.name,
    required this.compressedBytes,
    required this.expandedBytes,
    required this.method,
  });

  final String name;
  final int compressedBytes;
  final int expandedBytes;
  final int method;
}

/// Validates ZIP structure and resource claims before a separately approved
/// decoder sees bytes. This does not inflate entries or parse worksheet data.
/// The returned inventory is not proof of workbook validity or safety by
/// itself; decoder integration must verify CRC, OOXML relationships and reject
/// external relationships/macros before materializing cells.
List<XlsxArchiveEntry> inspectXlsxArchive(
  List<int> source, {
  int maxArchiveBytes = defaultXlsxMaxArchiveBytes,
  int maxEntries = defaultXlsxMaxEntries,
  int maxExpandedBytes = defaultXlsxMaxExpandedBytes,
  int maxEntryBytes = defaultXlsxMaxEntryBytes,
  int maxCompressionRatio = defaultXlsxMaxCompressionRatio,
}) {
  if (maxArchiveBytes < 1 || source.length > maxArchiveBytes ||
      maxEntries < 1 || maxExpandedBytes < 1 || maxEntryBytes < 1 ||
      maxCompressionRatio < 1) {
    throw const XlsxArchiveException('archive_limit');
  }
  final bytes = Uint8List.fromList(source);
  final end = _findEndRecord(bytes);
  if (end < 0 || end + 22 > bytes.length) {
    throw const XlsxArchiveException('invalid_zip_end_record');
  }
  final disk = _u16(bytes, end + 4);
  final centralDisk = _u16(bytes, end + 6);
  final diskCount = _u16(bytes, end + 8);
  final count = _u16(bytes, end + 10);
  final centralBytes = _u32(bytes, end + 12);
  final centralOffset = _u32(bytes, end + 16);
  final commentBytes = _u16(bytes, end + 20);
  if (disk != 0 || centralDisk != 0 || diskCount != count ||
      count == 0 || count == 0xffff || centralBytes == 0xffffffff ||
      centralOffset == 0xffffffff || count > maxEntries ||
      end + 22 + commentBytes != bytes.length ||
      centralOffset + centralBytes != end || centralOffset > bytes.length) {
    throw const XlsxArchiveException('unsupported_or_invalid_zip_layout');
  }

  final decoder = const Utf8Decoder(allowMalformed: false);
  final entries = <XlsxArchiveEntry>[];
  final names = <String>{};
  var cursor = centralOffset;
  var expandedTotal = 0;
  var hasContentTypes = false;
  var hasWorkbook = false;
  for (var index = 0; index < count; index++) {
    if (cursor + 46 > end || _u32(bytes, cursor) != 0x02014b50) {
      throw const XlsxArchiveException('invalid_central_directory');
    }
    final flags = _u16(bytes, cursor + 8);
    final method = _u16(bytes, cursor + 10);
    final compressed = _u32(bytes, cursor + 20);
    final expanded = _u32(bytes, cursor + 24);
    final nameLength = _u16(bytes, cursor + 28);
    final extraLength = _u16(bytes, cursor + 30);
    final commentLength = _u16(bytes, cursor + 32);
    final entryDisk = _u16(bytes, cursor + 34);
    final externalAttributes = _u32(bytes, cursor + 38);
    final localOffset = _u32(bytes, cursor + 42);
    final variableEnd = cursor + 46 + nameLength + extraLength + commentLength;
    if (variableEnd > end || nameLength == 0 || entryDisk != 0 ||
        localOffset >= centralOffset || compressed == 0xffffffff ||
        expanded == 0xffffffff || (flags & 0x0001) != 0 ||
        (flags & 0x0040) != 0 || (method != 0 && method != 8)) {
      throw const XlsxArchiveException('unsupported_or_invalid_entry');
    }
    String name;
    try {
      name = decoder.convert(bytes.sublist(cursor + 46, cursor + 46 + nameLength));
    } on FormatException {
      throw const XlsxArchiveException('invalid_entry_name');
    }
    if (!_safeEntryName(name) || !names.add(name.toLowerCase())) {
      throw const XlsxArchiveException('unsafe_or_duplicate_entry_name');
    }
    final unixMode = externalAttributes >> 16;
    if ((unixMode & 0xf000) == 0xa000) {
      throw const XlsxArchiveException('symbolic_link_entry');
    }
    if (name == '[Content_Types].xml') hasContentTypes = true;
    if (name == 'xl/workbook.xml') hasWorkbook = true;
    final lower = name.toLowerCase();
    if (lower.endsWith('.xlsm') || lower.endsWith('.xlsb') ||
        lower.contains('vbaproject') ||
        lower.startsWith('xl/externallinks/')) {
      throw const XlsxArchiveException('active_or_external_content');
    }
    if (expanded > maxEntryBytes || expandedTotal > maxExpandedBytes - expanded) {
      throw const XlsxArchiveException('expanded_size_limit');
    }
    if (expanded > 0 && compressed == 0 ||
        compressed > 0 && expanded ~/ compressed > maxCompressionRatio) {
      throw const XlsxArchiveException('compression_ratio_limit');
    }
    expandedTotal += expanded;
    _checkLocalHeader(bytes, localOffset, centralOffset, name, flags, method, compressed);
    entries.add(XlsxArchiveEntry(
      name: name,
      compressedBytes: compressed,
      expandedBytes: expanded,
      method: method,
    ));
    cursor = variableEnd;
  }
  if (cursor != end || !hasContentTypes || !hasWorkbook) {
    throw const XlsxArchiveException('not_an_ooxml_workbook');
  }
  return List.unmodifiable(entries);
}

bool _safeEntryName(String name) {
  if (name.isEmpty || name.startsWith('/') || name.contains('\\') ||
      name.contains('\u0000') || name.contains(':')) return false;
  final normalized = name.endsWith('/') ? name.substring(0, name.length - 1) : name;
  final parts = normalized.split('/');
  return parts.every((part) => part.isNotEmpty && part != '.' && part != '..');
}

int _findEndRecord(Uint8List bytes) {
  final lower = bytes.length - 22 - 65535;
  final start = lower < 0 ? 0 : lower;
  for (var index = bytes.length - 22; index >= start; index--) {
    if (_u32(bytes, index) == 0x06054b50 &&
        index + 22 + _u16(bytes, index + 20) == bytes.length) return index;
  }
  return -1;
}

void _checkLocalHeader(Uint8List bytes, int offset, int centralOffset,
    String expectedName, int centralFlags, int centralMethod, int compressed) {
  if (offset + 30 > centralOffset || _u32(bytes, offset) != 0x04034b50) {
    throw const XlsxArchiveException('invalid_local_header');
  }
  final flags = _u16(bytes, offset + 6);
  final method = _u16(bytes, offset + 8);
  final nameLength = _u16(bytes, offset + 26);
  final extraLength = _u16(bytes, offset + 28);
  final dataStart = offset + 30 + nameLength + extraLength;
  if (flags != centralFlags || method != centralMethod ||
      dataStart > centralOffset || dataStart + compressed > centralOffset) {
    throw const XlsxArchiveException('local_entry_mismatch');
  }
  final localName = const Utf8Decoder(allowMalformed: false)
      .convert(bytes.sublist(offset + 30, offset + 30 + nameLength));
  if (localName != expectedName) {
    throw const XlsxArchiveException('local_entry_mismatch');
  }
}

int _u16(Uint8List bytes, int offset) =>
    bytes[offset] | (bytes[offset + 1] << 8);

int _u32(Uint8List bytes, int offset) =>
    bytes[offset] |
    (bytes[offset + 1] << 8) |
    (bytes[offset + 2] << 16) |
    (bytes[offset + 3] << 24);
