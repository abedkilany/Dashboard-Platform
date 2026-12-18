import 'package:dashboard_contracts/dashboard_contracts.dart';

final class TableViewData {
  TableViewData({required this.batch, required this.wasCapped});

  factory TableViewData.fromVisualData(VisualData data) {
    const expectedFields = <String>{
      'visualSchema',
      'kind',
      'state',
      'complete',
      'columns',
      'rows',
      'warnings',
      'wasCapped',
    };
    final fields = data.fields;
    final keys = fields.keys.toSet();
    final state = fields['state'];
    final complete = fields['complete'];
    if (data.schemaVersion != 1 ||
        keys.difference(expectedFields).isNotEmpty ||
        expectedFields.difference(keys).isNotEmpty ||
        fields['visualSchema'] != 1 ||
        fields['kind'] != 'table' ||
        (state != 'ready' && state != 'partial' && state != 'empty') ||
        complete is! bool ||
        complete != (state != 'partial')) {
      throw const FormatException(
        'Unsupported or inconsistent table visual data.',
      );
    }

    final rawColumns = fields['columns'];
    final rawRows = fields['rows'];
    final rawWarnings = fields['warnings'];
    final wasCapped = fields['wasCapped'];
    if (rawColumns is! List ||
        rawColumns.isEmpty ||
        rawColumns.length > 50 ||
        rawColumns.any((column) => column is! QueryColumn) ||
        rawRows is! List ||
        rawRows.length > 1000 ||
        rawWarnings is! List ||
        rawWarnings.any((warning) => warning is! String) ||
        wasCapped is! bool ||
        (wasCapped && complete)) {
      throw const FormatException('Table visual data exceeds its bounds.');
    }
    final columns = rawColumns.cast<QueryColumn>();
    final rows = <List<TypedValue>>[];
    for (final rawRow in rawRows) {
      if (rawRow is! List ||
          rawRow.length != columns.length ||
          rawRow.any((value) => value is! TypedValue)) {
        throw const FormatException(
          'Table visual row does not match its columns.',
        );
      }
      rows.add(rawRow.cast<TypedValue>());
    }
    if (columns.map((column) => column.id).toSet().length != columns.length ||
        (state == 'ready' && rows.isEmpty) ||
        (state == 'empty' && rows.isNotEmpty)) {
      throw const FormatException('Table visual state or columns are invalid.');
    }
    return TableViewData(
      batch: QueryBatch(
        columns: columns,
        rows: rows,
        partial: !complete,
        warnings: rawWarnings.cast<String>(),
      ),
      wasCapped: wasCapped,
    );
  }

  final QueryBatch batch;
  final bool wasCapped;
}
