import 'package:dashboard_contracts/dashboard_contracts.dart';

final class TableViewData {
  TableViewData({
    required this.batch,
    required this.wasCapped,
    required this.sourcePageCount,
    required List<TableCellIssue> issues,
  }) : issues = List<TableCellIssue>.unmodifiable(issues);

  factory TableViewData.fromVisualData(VisualData data) {
    const requiredFields = <String>{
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
        keys.difference(<String>{
          ...requiredFields,
          'issues',
          'sourcePageCount',
        }).isNotEmpty ||
        requiredFields.difference(keys).isNotEmpty ||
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
    final sourcePageCount = fields['sourcePageCount'] ?? 1;
    final rawIssues = fields['issues'] ?? const <Object?>[];
    if (rawColumns is! List ||
        rawColumns.isEmpty ||
        rawColumns.length > 50 ||
        rawColumns.any((column) => column is! QueryColumn) ||
        rawRows is! List ||
        rawRows.length > 1000 ||
        rawWarnings is! List ||
        rawWarnings.any((warning) => warning is! String) ||
        wasCapped is! bool ||
        (wasCapped && complete) ||
        sourcePageCount is! int ||
        sourcePageCount < 1 ||
        sourcePageCount > 256 ||
        rawIssues is! List ||
        rawIssues.length > 4096) {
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
    final issues = <TableCellIssue>[];
    final issueKeys = <(int, String)>{};
    for (final rawIssue in rawIssues) {
      if (rawIssue is! Map ||
          rawIssue.keys.any((key) => key is! String) ||
          rawIssue.keys.toSet().difference(const <String>{
            'rowIndex',
            'columnId',
            'code',
          }).isNotEmpty ||
          !const <String>{
            'rowIndex',
            'columnId',
            'code',
          }.every(rawIssue.containsKey)) {
        throw const FormatException('Table cell issue shape is invalid.');
      }
      final rowIndex = rawIssue['rowIndex'];
      final columnId = rawIssue['columnId'];
      final code = rawIssue['code'];
      if (rowIndex is! int ||
          rowIndex < 0 ||
          rowIndex >= rows.length ||
          columnId is! String ||
          !columns.any((column) => column.id == columnId) ||
          code is! String ||
          !const <String>{
            'conversion.invalid',
            'conversion.overflow',
            'operator.domain',
            'operator.error',
          }.contains(code) ||
          !issueKeys.add((rowIndex, columnId))) {
        throw const FormatException('Table cell issue is invalid.');
      }
      final columnIndex = columns.indexWhere((column) => column.id == columnId);
      if (rows[rowIndex][columnIndex] is! NullValue) {
        throw const FormatException('Errored table cells must be masked.');
      }
      issues.add(
        TableCellIssue(rowIndex: rowIndex, columnId: columnId, code: code),
      );
    }
    return TableViewData(
      batch: QueryBatch(
        columns: columns,
        rows: rows,
        partial: !complete,
        warnings: rawWarnings.cast<String>(),
      ),
      wasCapped: wasCapped,
      sourcePageCount: sourcePageCount,
      issues: issues,
    );
  }

  final QueryBatch batch;
  final bool wasCapped;
  final int sourcePageCount;
  final List<TableCellIssue> issues;
}

final class TableCellIssue {
  const TableCellIssue({
    required this.rowIndex,
    required this.columnId,
    required this.code,
  });

  final int rowIndex;
  final String columnId;
  final String code;
}
