import 'package:dashboard_connector_excel/src/xlsx_archive_policy.dart';
import 'package:test/test.dart';

void main() {
  test('accepts a bounded stored OOXML inventory without extracting files', () {
    final entries = inspectXlsxArchive(_zip([
      '[Content_Types].xml',
      'xl/workbook.xml',
      'xl/worksheets/sheet1.xml',
    ]));
    expect(entries.map((entry) => entry.name), contains('xl/workbook.xml'));
    expect(entries, hasLength(3));
  });

  test('rejects malformed archives and archives above configured byte limits', () {
    expect(() => inspectXlsxArchive([0, 1, 2, 3]),
        throwsA(isA<XlsxArchiveException>()));
    expect(
      () => inspectXlsxArchive(_zip(['[Content_Types].xml', 'xl/workbook.xml']),
          maxArchiveBytes: 10),
      throwsA(isA<XlsxArchiveException>()),
    );
  });

  test('rejects traversal, macro content, duplicate names, and entry bombs', () {
    expect(
      () => inspectXlsxArchive(_zip([
        '[Content_Types].xml',
        'xl/workbook.xml',
        '../outside.xml',
      ])),
      throwsA(isA<XlsxArchiveException>()),
    );
    expect(
      () => inspectXlsxArchive(_zip([
        '[Content_Types].xml',
        'xl/workbook.xml',
        'xl/vbaProject.bin',
      ])),
      throwsA(isA<XlsxArchiveException>()),
    );
    expect(
      () => inspectXlsxArchive(_zip([
        '[Content_Types].xml',
        'xl/workbook.xml',
        'xl/worksheets/sheet1.xml',
        'xl/worksheets/sheet1.xml',
      ])),
      throwsA(isA<XlsxArchiveException>()),
    );
    expect(
      () => inspectXlsxArchive(
        _zip(['[Content_Types].xml', 'xl/workbook.xml'],
            expandedBytes: 64),
        maxEntryBytes: 32,
      ),
      throwsA(isA<XlsxArchiveException>()),
    );
  });
}

/// Synthetic empty stored ZIP entries; tests exercise directory metadata only.
List<int> _zip(List<String> names, {int expandedBytes = 0}) {
  final local = <int>[];
  final central = <int>[];
  for (final name in names) {
    final encoded = name.codeUnits;
    final offset = local.length;
    _u32(local, 0x04034b50);
    _u16(local, 20);
    _u16(local, 0);
    _u16(local, 0);
    _u16(local, 0);
    _u16(local, 0);
    _u32(local, 0);
    _u32(local, 0);
    _u32(local, 0);
    _u16(local, encoded.length);
    _u16(local, 0);
    local.addAll(encoded);

    _u32(central, 0x02014b50);
    _u16(central, 20);
    _u16(central, 20);
    _u16(central, 0);
    _u16(central, 0);
    _u16(central, 0);
    _u16(central, 0);
    _u32(central, 0);
    _u32(central, 0);
    _u32(central, name.endsWith('sheet1.xml') ? expandedBytes : 0);
    _u16(central, encoded.length);
    _u16(central, 0);
    _u16(central, 0);
    _u16(central, 0);
    _u16(central, 0);
    _u32(central, 0);
    _u32(central, offset);
    central.addAll(encoded);
  }
  final bytes = <int>[...local, ...central];
  final centralOffset = local.length;
  final centralLength = central.length;
  _u32(bytes, 0x06054b50);
  _u16(bytes, 0);
  _u16(bytes, 0);
  _u16(bytes, names.length);
  _u16(bytes, names.length);
  _u32(bytes, centralLength);
  _u32(bytes, centralOffset);
  _u16(bytes, 0);
  return bytes;
}

void _u16(List<int> target, int value) {
  target.add(value & 0xff);
  target.add((value >> 8) & 0xff);
}

void _u32(List<int> target, int value) {
  target.add(value & 0xff);
  target.add((value >> 8) & 0xff);
  target.add((value >> 16) & 0xff);
  target.add((value >> 24) & 0xff);
}
