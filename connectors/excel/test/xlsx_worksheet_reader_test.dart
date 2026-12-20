import 'dart:convert';
import 'dart:typed_data';

import 'package:dashboard_connector_excel/excel.dart';
import 'package:test/test.dart';

void main() {
  Map<String, String> workbook({bool formula = false, bool external = false}) => {
    '[Content_Types].xml': '<Types/>',
    'xl/workbook.xml': '<workbook xmlns:r="urn:relationships"><sheets>'
      '<sheet name="Data" r:id="rId1"/></sheets></workbook>',
    'xl/_rels/workbook.xml.rels': '<Relationships><Relationship Id="rId1" '
      'Type="urn:worksheet/worksheet" Target="worksheets/sheet1.xml" ' +
      (external ? 'TargetMode="External"' : '') + '/></Relationships>',
    'xl/worksheets/sheet1.xml': '<worksheet><sheetData>'
      '<row r="1"><c r="A1" t="inlineStr"><is><t>Name</t></is></c></row>'
      '<row r="2"><c r="A2" t="inlineStr"><is><t>Example</t></is>' +
      (formula ? '<f>1+1</f>' : '') + '</c></row></sheetData></worksheet>',
  };

  test('reads a bounded inline-string worksheet', () {
    final rows = const XlsxWorksheetReader().read(_zip(workbook()), sheetName: 'Data');
    expect(rows.toList(), [{'Name': 'Example'}]);
  });
  test('rejects external links, formulas and corrupt archives', () {
    for (final files in [workbook(external: true), workbook(formula: true)]) {
      expect(() => const XlsxWorksheetReader().read(_zip(files)).toList(),
          throwsA(isA<XlsxArchiveException>()));
    }
    final corrupt = _zip(workbook());
    corrupt[35] ^= 1;
    expect(() => const XlsxWorksheetReader().read(corrupt).toList(), throwsA(anything));
  });
}

List<int> _zip(Map<String, String> files) {
  final output = BytesBuilder();
  final central = BytesBuilder();
  void u16(BytesBuilder b, int n) => b.add([n & 255, (n >> 8) & 255]);
  void u32(BytesBuilder b, int n) { u16(b, n); u16(b, n >> 16); }
  int crc(List<int> bytes) {
    var c = 0xffffffff;
    for (final byte in bytes) {
      c ^= byte;
      for (var i = 0; i < 8; i++) { c = (c & 1) == 1 ? (c >> 1) ^ 0xedb88320 : c >> 1; }
    }
    return (c ^ 0xffffffff) & 0xffffffff;
  }
  for (final entry in files.entries) {
    final name = utf8.encode(entry.key), data = utf8.encode(entry.value);
    final offset = output.length, checksum = crc(data);
    u32(output, 0x04034b50); u16(output, 20); u16(output, 0); u16(output, 0);
    u16(output, 0); u16(output, 0); u32(output, checksum);
    u32(output, data.length); u32(output, data.length);
    u16(output, name.length); u16(output, 0); output.add(name); output.add(data);
    u32(central, 0x02014b50); u16(central, 20); u16(central, 20);
    u16(central, 0); u16(central, 0); u16(central, 0); u16(central, 0);
    u32(central, checksum); u32(central, data.length); u32(central, data.length);
    u16(central, name.length); u16(central, 0); u16(central, 0);
    u16(central, 0); u16(central, 0); u32(central, 0); u32(central, offset);
    central.add(name);
  }
  final start = output.length, size = central.length;
  output.add(central.takeBytes());
  u32(output, 0x06054b50); u16(output, 0); u16(output, 0);
  u16(output, files.length); u16(output, files.length);
  u32(output, size); u32(output, start); u16(output, 0);
  return output.takeBytes();
}
