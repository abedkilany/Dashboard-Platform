import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:xml/xml.dart';

import 'xlsx_archive_policy.dart';

/// Reads a selected worksheet from a bounded, non-macro OOXML workbook.
/// Formulas, external relationships, errors and unsupported cell types fail
/// closed. Numeric cells retain their original decimal text.
final class XlsxWorksheetReader {
  const XlsxWorksheetReader();

  static const _relationships = {
    'http://schemas.openxmlformats.org/officeDocument/2006/relationships',
    'http://purl.oclc.org/ooxml/officeDocument/relationships',
  };
  static final _numeric = RegExp(
    r'^-?(?:[0-9]+(?:\.[0-9]*)?|\.[0-9]+)(?:[eE][+-]?[0-9]+)?$',
  );

  Iterable<Map<String, Object?>> read(
    List<int> input, {
    String? sheetName,
    int maxRows = 100000,
  }) sync* {
    if (maxRows < 1 || maxRows > 100000) _fail('row_limit');
    final inventory = inspectXlsxArchive(
      input,
      maxEntryBytes: 16 * 1024 * 1024,
      maxExpandedBytes: 64 * 1024 * 1024,
    );
    final bytes = Uint8List.fromList(input);
    final entries = _index(bytes, inventory);
    final documents = <String, XmlDocument>{};
    XmlDocument document(String name) => documents.putIfAbsent(name, () {
      final entry = entries[name];
      if (entry == null) _fail('missing_part');
      final data = _inflate(bytes, entry);
      final text = utf8.decode(data, allowMalformed: false);
      _checkXml(text);
      return XmlDocument.parse(text);
    });
    // Inspect every relationship part before reading any worksheet.
    for (final name in entries.keys.where((name) => name.endsWith('.rels'))) {
      for (final rel in document(name).findAllElements('Relationship')) {
        if ((rel.getAttribute('TargetMode') ?? '').toLowerCase() ==
            'external') {
          _fail('external_relationship');
        }
      }
    }
    final types = document('[Content_Types].xml').toXmlString().toLowerCase();
    if (types.contains('macroenabled') ||
        types.contains('vbaproject') ||
        types.contains('externallink'))
      _fail('active_content');
    final workbook = document('xl/workbook.xml');
    final sheets = workbook
        .findAllElements('sheet')
        .where((s) => sheetName == null || s.getAttribute('name') == sheetName)
        .toList();
    if (sheets.isEmpty || (sheetName != null && sheets.length != 1))
      _fail('sheet_missing');
    final id = sheets.first.attributes
        .where(
          (a) =>
              a.name.local == 'id' &&
              _relationships.contains(a.name.namespaceUri),
        )
        .map((a) => a.value)
        .toList();
    if (id.length != 1) _fail('sheet_relationship');
    final rels = document('xl/_rels/workbook.xml.rels')
        .findAllElements('Relationship')
        .where((r) => r.getAttribute('Id') == id.single)
        .toList();
    if (rels.length != 1 ||
        !(rels.single.getAttribute('Type') ?? '').endsWith('/worksheet')) {
      _fail('sheet_relationship');
    }
    final target = rels.single.getAttribute('Target');
    if (target == null ||
        target.contains('\\') ||
        target.contains('%') ||
        target.contains('..') ||
        target.contains('?') ||
        target.contains('#')) {
      _fail('sheet_relationship');
    }
    final path = target.startsWith('/') ? target.substring(1) : 'xl/' + target;
    if (!RegExp(r'^xl/worksheets/[A-Za-z0-9_.-]+\.xml$').hasMatch(path)) {
      _fail('sheet_relationship');
    }
    final shared = entries.containsKey('xl/sharedStrings.xml')
        ? document('xl/sharedStrings.xml')
              .findAllElements('si')
              .map(_richText)
              .toList()
        : <String>[];
    if (shared.length > 1000000 || shared.any((s) => s.length > 1024 * 1024)) {
      _fail('shared_string_limit');
    }
    List<String>? headers;
    var count = 0;
    var previousRow = 0;
    for (final row in document(path).findAllElements('row')) {
      final rowNumber = int.tryParse(row.getAttribute('r') ?? '');
      if (rowNumber == null ||
          rowNumber <= previousRow ||
          rowNumber > 1048576) {
        _fail('row_identity');
      }
      previousRow = rowNumber;
      final cells = <int, String?>{};
      for (final cell in row.findElements('c')) {
        if (cell.findElements('f').isNotEmpty) _fail('formula_unsupported');
        final address = cell.getAttribute('r') ?? '';
        final match = RegExp(r'^([A-Z]{1,3})([1-9][0-9]{0,6})$')
            .firstMatch(address);
        if (match == null || int.tryParse(match.group(2)!) != rowNumber)
          _fail('cell_identity');
        var column = 0;
        for (final char in match.group(1)!.codeUnits) {
          column = column * 26 + char - 64;
        }
        if (column < 1 || column > 4096 || cells.containsKey(column))
          _fail('column_limit');
        final type = cell.getAttribute('t') ?? 'n';
        final valueElements = cell.findElements('v').toList(growable: false);
        if (valueElements.length > 1) _fail('cell_value');
        final value = valueElements.firstOrNull?.innerText;
        String? result;
        switch (type) {
          case 's':
            final index = int.tryParse(value ?? '');
            if (index == null || index < 0 || index >= shared.length)
              _fail('shared_string_index');
            result = shared[index];
          case 'inlineStr':
            final text = cell.findElements('is').singleOrNull;
            if (text == null) _fail('cell_value');
            result = _richText(text);
          case 'n':
            if (value != null &&
                (value.length > 512 || !_numeric.hasMatch(value))) {
              _fail('numeric_value');
            }
            result = value;
          case 'str':
            result = value;
          case 'b':
            if (value != '0' && value != '1') _fail('boolean_value');
            result = value == '1' ? 'true' : 'false';
          default:
            _fail('cell_type');
        }
        if (result != null && result.length > 1024 * 1024) _fail('cell_limit');
        cells[column] = result;
      }
      if (headers == null) {
        if (cells.isEmpty) _fail('header_missing');
        final width = cells.keys.reduce((a, b) => a > b ? a : b);
        headers = [for (var i = 1; i <= width; i++) cells[i] ?? ''];
        if (headers.any((h) => h.isEmpty) ||
            headers.toSet().length != headers.length) {
          _fail('header_invalid');
        }
        continue;
      }
      final names = headers;
      if (++count > maxRows || cells.keys.any((i) => i > names.length))
        _fail('row_limit');
      yield {for (var i = 0; i < names.length; i++) names[i]: cells[i + 1]};
    }
    if (headers == null) _fail('header_missing');
  }

  static String _richText(XmlElement element) => [
    for (final child in element.childElements)
      if (child.name.local == 't')
        child.innerText
      else if (child.name.local == 'r')
        for (final part in child.findElements('t')) part.innerText,
  ].join();

  Never _fail(String code) => throw XlsxArchiveException(code);

  void _checkXml(String text) {
    if (text.contains('<!') || text.length > 16 * 1024 * 1024)
      _fail('xml_declaration');
    var depth = 0;
    var nodes = 0;
    for (final match in RegExp(r'<[^>]*>').allMatches(text)) {
      final tag = match.group(0)!;
      if (tag.startsWith('<?')) {
        if (!tag.startsWith('<?xml ') || match.start > 1)
          _fail('xml_instruction');
        continue;
      }
      if (++nodes > 500000) _fail('xml_node_limit');
      if (tag.startsWith('</')) {
        if (--depth < 0) _fail('xml_depth');
      } else if (!tag.endsWith('/>')) {
        if (++depth > 64) _fail('xml_depth');
      }
    }
    if (depth != 0) _fail('xml_depth');
  }

  Map<String, _ZipPart> _index(
    Uint8List bytes,
    List<XlsxArchiveEntry> inventory,
  ) {
    int u16(int p) => bytes[p] | bytes[p + 1] << 8;
    int u32(int p) => u16(p) | u16(p + 2) << 16;
    var end = bytes.length - 22;
    while (end >= 0 &&
        (u32(end) != 0x06054b50 || end + 22 + u16(end + 20) != bytes.length)) {
      end--;
    }
    if (end < 0) _fail('zip_end');
    var cursor = u32(end + 16);
    final parts = <String, _ZipPart>{};
    for (final entry in inventory) {
      final local = u32(cursor + 42);
      final start = local + 30 + u16(local + 26) + u16(local + 28);
      parts[entry.name] = _ZipPart(
        start,
        entry.compressedBytes,
        entry.expandedBytes,
        entry.method,
        u32(cursor + 16),
      );
      cursor += 46 + u16(cursor + 28) + u16(cursor + 30) + u16(cursor + 32);
    }
    return parts;
  }

  Uint8List _inflate(Uint8List bytes, _ZipPart entry) {
    if (entry.start + entry.compressed > bytes.length) _fail('zip_bounds');
    final compressed = Uint8List.sublistView(
      bytes,
      entry.start,
      entry.start + entry.compressed,
    );
    final sink = _BoundedBytes(entry.expanded);
    if (entry.method == 0) {
      sink.add(compressed);
    } else {
      final decoder = ZLibDecoder(raw: true).startChunkedConversion(sink);
      decoder.add(compressed);
      decoder.close();
    }
    final result = sink.bytes.takeBytes();
    if (result.length != entry.expanded || _crc32(result) != entry.crc)
      _fail('zip_integrity');
    return result;
  }

  int _crc32(List<int> bytes) {
    var crc = 0xffffffff;
    for (final byte in bytes) {
      crc ^= byte;
      for (var i = 0; i < 8; i++) {
        crc = (crc & 1) == 1 ? (crc >> 1) ^ 0xedb88320 : crc >> 1;
      }
    }
    return (crc ^ 0xffffffff) & 0xffffffff;
  }
}

final class _ZipPart {
  const _ZipPart(
    this.start,
    this.compressed,
    this.expanded,
    this.method,
    this.crc,
  );
  final int start, compressed, expanded, method, crc;
}

final class _BoundedBytes implements Sink<List<int>> {
  _BoundedBytes(this.limit);
  final int limit;
  final BytesBuilder bytes = BytesBuilder(copy: true);
  @override
  void add(List<int> data) {
    if (data.length > limit - bytes.length)
      throw const XlsxArchiveException('expanded_size_limit');
    bytes.add(data);
  }

  @override
  void close() {}
}
