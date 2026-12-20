import 'package:dashboard_contracts/dashboard_contracts.dart';
import 'package:material_ui/material_ui.dart';

import 'visual_cell_style.dart';
import 'visual_table_data.dart';
import 'visual_table_sort.dart';

typedef TableCellFormatter = String Function(
  Object value,
  FormatSpec format,
  LocaleTag locale,
);

final class VisualTableDataSource extends DataTableSource {
  VisualTableDataSource._({
    required this.columns,
    required this.columnSlots,
    required this.rows,
    required this.formats,
    required this.locale,
    required this.formatValue,
    required this.resolveConditionalStyle,
    required this.onSelectionChanged,
    required this.approximate,
    required this.wasCapped,
    required this.cellIssues,
    required this.failure,
  });

  factory VisualTableDataSource.fromBatch(
    QueryBatch batch,
    Set<ColumnId> allowedColumnIds,
    Map<ColumnId, FormatSpec> formats,
    LocaleTag locale,
    TableCellFormatter formatValue,
    VisualCellStyleResolver resolveConditionalStyle,
    void Function(int resultRowIndex, bool selected)? onSelectionChanged, {
    bool wasCapped = false,
    List<TableCellIssue> cellIssues = const <TableCellIssue>[],
  }) {
    final ids = batch.columns.map((column) => column.id).toList();
    if (ids.toSet().length != ids.length) {
      return VisualTableDataSource._failed(
        'QueryBatch contains duplicate column identifiers.',
      );
    }
    if (allowedColumnIds.isEmpty ||
        allowedColumnIds.any((id) => !ids.contains(id))) {
      return VisualTableDataSource._failed(
        'Visible columns do not match authorized result bindings.',
      );
    }
    if (batch.rows.any((row) => row.length != batch.columns.length)) {
      return VisualTableDataSource._failed(
        'QueryBatch row width does not match its typed columns.',
      );
    }
    const maxRows = 1000;
    const maxColumns = 50;
    final visibleSlots = <int>[];
    for (var index = 0; index < batch.columns.length; index++) {
      if (allowedColumnIds.contains(batch.columns[index].id)) {
        visibleSlots.add(index);
      }
    }
    final visible = visibleSlots.take(maxColumns).toList();
    final capped =
        wasCapped ||
        batch.rows.length > maxRows ||
        visibleSlots.length > maxColumns;
    final rows = batch.rows.take(maxRows).toList(growable: false);
    if (cellIssues.length > 4096) {
      return VisualTableDataSource._failed('Cell issue limit exceeded.');
    }
    final issueMap = <(int, ColumnId), String>{};
    for (final issue in cellIssues) {
      if (issue.rowIndex < 0 ||
          issue.rowIndex >= rows.length ||
          !visible.any((slot) => batch.columns[slot].id == issue.columnId) ||
          !const <String>{
            'conversion.invalid',
            'conversion.overflow',
            'operator.domain',
            'operator.error',
          }.contains(issue.code) ||
          issueMap.containsKey((issue.rowIndex, issue.columnId))) {
        return VisualTableDataSource._failed('Cell issue is invalid.');
      }
      final slot = batch.columns.indexWhere(
        (column) => column.id == issue.columnId,
      );
      if (rows[issue.rowIndex][slot] is! NullValue) {
        return VisualTableDataSource._failed(
          'Errored cells must remain masked.',
        );
      }
      issueMap[(issue.rowIndex, issue.columnId)] = issue.code;
    }
    return VisualTableDataSource._(
      columns: visible
          .map((index) => batch.columns[index])
          .toList(growable: false),
      columnSlots: visible,
      rows: rows,
      formats: formats,
      locale: locale,
      formatValue: formatValue,
      resolveConditionalStyle: resolveConditionalStyle,
      onSelectionChanged: onSelectionChanged,
      approximate: batch.partial || batch.continuation != null || capped,
      wasCapped: capped,
      cellIssues: Map<(int, ColumnId), String>.unmodifiable(issueMap),
      failure: null,
    );
  }

  factory VisualTableDataSource._failed(String message) =>
      VisualTableDataSource._(
        columns: const <QueryColumn>[],
        columnSlots: const <int>[],
        rows: const <List<TypedValue>>[],
        formats: const <ColumnId, FormatSpec>{},
        locale: const LocaleTag('en-US'),
        formatValue: (_, _, _) => '',
        resolveConditionalStyle: (_, _) => null,
        onSelectionChanged: null,
        approximate: false,
        wasCapped: false,
        cellIssues: const <(int, ColumnId), String>{},
        failure: message,
      );

  final List<QueryColumn> columns;
  final List<int> columnSlots;
  final List<List<TypedValue>> rows;
  final Map<ColumnId, FormatSpec> formats;
  final LocaleTag locale;
  final TableCellFormatter formatValue;
  final VisualCellStyleResolver resolveConditionalStyle;
  final void Function(int resultRowIndex, bool selected)? onSelectionChanged;
  final bool approximate;
  final bool wasCapped;
  final Map<(int, ColumnId), String> cellIssues;
  final String? failure;
  final Set<int> _selected = <int>{};
  List<int> _order = <int>[];

  bool get isRowCountApproximate => approximate;

  @override
  int get rowCount => rows.length;

  @override
  int get selectedRowCount => _selected.length;

  void sortBy(int columnIndex, bool ascending) {
    final sourceSlot = columnSlots[columnIndex];
    final indexedRows = List<int>.generate(rows.length, (index) => index);
    indexedRows.sort((leftIndex, rightIndex) {
      final left = rows[leftIndex][sourceSlot];
      final right = rows[rightIndex][sourceSlot];
      final compared = compareVisualValues(left, right);
      if (compared == 0) return leftIndex.compareTo(rightIndex);
      if (left is NullValue || right is NullValue) return compared;
      return ascending ? compared : -compared;
    });
    _order = indexedRows;
    notifyListeners();
  }

  @override
  DataRow? getRow(int index) {
    if (index < 0 || index >= rowCount) return null;
    final sourceIndex = _order.isEmpty ? index : _order[index];
    final row = rows[sourceIndex];
    return DataRow.byIndex(
      index: sourceIndex,
      selected: _selected.contains(sourceIndex),
      onSelectChanged: onSelectionChanged == null
          ? null
          : (selected) {
              if (selected == null) return;
              if (selected) {
                _selected.add(sourceIndex);
              } else {
                _selected.remove(sourceIndex);
              }
              onSelectionChanged!(sourceIndex, selected);
              notifyListeners();
            },
      cells: <DataCell>[
        for (var index = 0; index < columns.length; index++)
          _cell(sourceIndex, row[columnSlots[index]], columns[index]),
      ],
    );
  }

  DataCell _cell(int rowIndex, TypedValue value, QueryColumn column) {
    final issue = cellIssues[(rowIndex, column.id)];
    // Error-masked cells are not genuine null values. Do not let a null rule
    // visually turn an operator/conversion failure into a normal data state.
    final style = issue == null
        ? resolveConditionalStyle(column.id, value)
        : null;
    final foreground = _parseHexColor(style?.textColor);
    final background = _parseHexColor(style?.fillColor);
    final child = issue == null
        ? Text(
            _format(value, column.id),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(color: foreground),
          )
        : Tooltip(
            message: 'Value not computed: $issue',
            child: Semantics(
              label: 'Value not computed: $issue',
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  const Icon(Icons.error_outline, size: 16),
                  const SizedBox(width: 4),
                  Text('Unavailable', style: TextStyle(color: foreground)),
                ],
              ),
            ),
          );
    return DataCell(
      Container(
        alignment: _isNumericType(column.logicalType)
            ? Alignment.centerRight
            : Alignment.centerLeft,
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
        decoration: BoxDecoration(color: background),
        child: child,
      ),
    );
  }

  String _format(TypedValue value, ColumnId id) {
    final format =
        formats[id] ??
        FormatSpec(
          schemaVersion: 1,
          fields: const <String, Object?>{'kind': 'general'},
        );
    try {
      return formatValue(value, format, locale);
    } on Exception {
      return 'Invalid cell format';
    }
  }

  @override
  void dispose() {
    super.dispose();
  }
}

Color? _parseHexColor(String? value) {
  if (value == null || !RegExp(r'^#[0-9a-fA-F]{6}$').hasMatch(value)) {
    return null;
  }
  return Color(int.parse('ff' + value.substring(1), radix: 16));
}

bool _isNumericType(String logicalType) {
  final type = logicalType.toLowerCase();
  return type.contains('int') ||
      type.contains('decimal') ||
      type.contains('number') ||
      type.contains('currency') ||
      type.contains('float');
}
