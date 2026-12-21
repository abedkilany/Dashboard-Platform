import 'package:dashboard_contracts/dashboard_contracts.dart';

/// Immutable matrix view data after an authorized, bounded query is grouped.
final class MatrixViewData {
  MatrixViewData({
    required List<TypedValue> rowHeaders,
    required List<TypedValue> columnHeaders,
    required List<List<TypedValue>> cells,
    required List<TypedValue> rowTotals,
    required List<TypedValue> columnTotals,
    required this.grandTotal,
    required this.aggregation,
    required this.complete,
  }) : rowHeaders = List<TypedValue>.unmodifiable(rowHeaders),
       columnHeaders = List<TypedValue>.unmodifiable(columnHeaders),
       cells = List<List<TypedValue>>.unmodifiable(
         cells.map(List<TypedValue>.unmodifiable),
       ),
       rowTotals = List<TypedValue>.unmodifiable(rowTotals),
       columnTotals = List<TypedValue>.unmodifiable(columnTotals) {
    if (rowHeaders.length > 30 || columnHeaders.length > 30) {
      throw ArgumentError('Matrix axes are capped at 30 groups.');
    }
    if (cells.length != rowHeaders.length ||
        cells.any((row) => row.length != columnHeaders.length) ||
        rowTotals.length != rowHeaders.length ||
        columnTotals.length != columnHeaders.length ||
        aggregation.isEmpty) {
      throw ArgumentError(
        'Matrix totals and cells must match the declared axes.',
      );
    }
  }

  factory MatrixViewData.fromVisualData(VisualData data) {
    const expectedFields = <String>{
      'visualSchema',
      'kind',
      'state',
      'complete',
      'rowHeaders',
      'columnHeaders',
      'cells',
      'rowTotals',
      'columnTotals',
      'grandTotal',
      'aggregation',
    };
    final fields = data.fields;
    if (data.schemaVersion != 1 ||
        fields.keys.toSet().difference(<String>{
          ...expectedFields,
          'issues',
          'sourcePageCount',
        }).isNotEmpty ||
        expectedFields.difference(fields.keys.toSet()).isNotEmpty ||
        fields['visualSchema'] != 1 ||
        fields['kind'] != 'matrix' ||
        fields['complete'] != true ||
        (fields['state'] != 'ready' && fields['state'] != 'empty')) {
      throw const FormatException(
        'Unsupported or incomplete matrix visual data.',
      );
    }
    final issues = fields['issues'] ?? const <Object?>[];
    final sourcePageCount = fields['sourcePageCount'] ?? 1;
    if (issues is! List ||
        issues.isNotEmpty ||
        issues.length > 4096 ||
        sourcePageCount is! int ||
        sourcePageCount < 1 ||
        sourcePageCount > 256) {
      throw const FormatException(
        'Complete matrix cannot include errors or invalid page metadata.',
      );
    }

    final rowHeaders = _typedValues(fields['rowHeaders'], 'rowHeaders');
    final columnHeaders = _typedValues(
      fields['columnHeaders'],
      'columnHeaders',
    );
    final rawCells = fields['cells'];
    if (rawCells is! List) {
      throw const FormatException('Matrix cells must be a list.');
    }
    final cells = <List<TypedValue>>[];
    for (final rawRow in rawCells) {
      cells.add(_typedValues(rawRow, 'cells row'));
    }
    final rowTotals = _typedValues(fields['rowTotals'], 'rowTotals');
    final columnTotals = _typedValues(fields['columnTotals'], 'columnTotals');
    final grandTotal = fields['grandTotal'];
    final aggregation = fields['aggregation'];
    if (grandTotal is! TypedValue ||
        aggregation is! String ||
        !const <String>{
          'sum',
          'count',
          'minimum',
          'maximum',
        }.contains(aggregation)) {
      throw const FormatException('Matrix total or aggregation is invalid.');
    }
    if ((fields['state'] == 'ready' &&
            (rowHeaders.isEmpty || columnHeaders.isEmpty)) ||
        (fields['state'] == 'empty' &&
            rowHeaders.isNotEmpty &&
            columnHeaders.isNotEmpty)) {
      throw const FormatException(
        'Matrix empty/ready state does not match its axes.',
      );
    }
    if (rowHeaders.length > 30 ||
        columnHeaders.length > 30 ||
        cells.length != rowHeaders.length ||
        cells.any((row) => row.length != columnHeaders.length) ||
        rowTotals.length != rowHeaders.length ||
        columnTotals.length != columnHeaders.length) {
      throw const FormatException(
        'Matrix cells and totals do not match the axes.',
      );
    }
    return MatrixViewData(
      rowHeaders: rowHeaders,
      columnHeaders: columnHeaders,
      cells: cells,
      rowTotals: rowTotals,
      columnTotals: columnTotals,
      grandTotal: grandTotal,
      aggregation: aggregation,
      complete: true,
    );
  }

  final List<TypedValue> rowHeaders;
  final List<TypedValue> columnHeaders;
  final List<List<TypedValue>> cells;
  final List<TypedValue> rowTotals;
  final List<TypedValue> columnTotals;
  final TypedValue grandTotal;
  final String aggregation;
  final bool complete;
}

List<TypedValue> _typedValues(Object? raw, String label) {
  if (raw is! List || raw.any((value) => value is! TypedValue)) {
    throw FormatException('Matrix $label must contain typed values.');
  }
  return raw.cast<TypedValue>();
}
