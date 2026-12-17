import 'package:dashboard_contracts/dashboard_contracts.dart';
import 'package:flutter/material.dart';

import 'visual_state_panel.dart';
import 'visual_table_source.dart';

typedef TableCellFormatter = String Function(
  Object value,
  FormatSpec format,
  LocaleTag locale,
);

/// Accessible bounded page renderer for a D01-authorized QueryBatch.
final class VisualTable extends StatefulWidget {
  const VisualTable({
    required this.batch,
    required this.allowedColumnIds,
    required this.formats,
    required this.locale,
    required this.formatValue,
    required this.resolveConditionalStyle,
    this.onRowSelectionChanged,
    this.pageSize = 50,
    super.key,
  });

  final QueryBatch batch;
  final Set<ColumnId> allowedColumnIds;
  final Map<ColumnId, FormatSpec> formats;
  final LocaleTag locale;
  final TableCellFormatter formatValue;
  final VisualCellStyleResolver resolveConditionalStyle;
  final void Function(int resultRowIndex, bool selected)? onRowSelectionChanged;
  final int pageSize;

  @override
  State<VisualTable> createState() => _VisualTableState();
}

final class _VisualTableState extends State<VisualTable> {
  late VisualTableDataSource _source;
  int? _sortColumnIndex;
  bool _ascending = true;
  String? _sortError;

  @override
  void initState() {
    super.initState();
    _source = VisualTableDataSource.fromBatch(
      widget.batch,
      widget.allowedColumnIds,
      widget.formats,
      widget.locale,
      widget.formatValue,
      widget.resolveConditionalStyle,
      widget.onRowSelectionChanged,
    );
  }

  @override
  void didUpdateWidget(covariant VisualTable oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.batch != widget.batch ||
        oldWidget.allowedColumnIds != widget.allowedColumnIds ||
        oldWidget.formats != widget.formats ||
        oldWidget.locale != widget.locale ||
        oldWidget.resolveConditionalStyle != widget.resolveConditionalStyle ||
        oldWidget.pageSize != widget.pageSize) {
      _source.dispose();
      _source = VisualTableDataSource.fromBatch(
        widget.batch,
        widget.allowedColumnIds,
        widget.formats,
        widget.locale,
        widget.formatValue,
        widget.resolveConditionalStyle,
        widget.onRowSelectionChanged,
      );
      _sortColumnIndex = null;
      _sortError = null;
    }
  }

  @override
  void dispose() {
    _source.dispose();
    super.dispose();
  }

  void _sort(int columnIndex, bool ascending) {
    try {
      _source.sortBy(columnIndex, ascending);
      setState(() {
        _sortColumnIndex = columnIndex;
        _ascending = ascending;
        _sortError = null;
      });
    } on FormatException catch (error) {
      setState(() => _sortError = error.message);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_source.failure != null) {
      return VisualStatePanel(
        state: VisualLoadState.error,
        message: _source.failure,
        child: const SizedBox.shrink(),
      );
    }
    if (_source.rowCount == 0) {
      return const VisualStatePanel(
        state: VisualLoadState.empty,
        child: SizedBox.shrink(),
      );
    }
    final complete = !_source.isRowCountApproximate;
    final columns = <DataColumn>[
      for (var index = 0; index < _source.columns.length; index++)
        DataColumn(
          label: Text(_source.columns[index].name),
          numeric: _isNumericType(_source.columns[index].logicalType),
          onSort: complete ? _sort : null,
          tooltip: _source.columns[index].logicalType,
        ),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        if (_source.isRowCountApproximate)
          Semantics(
            liveRegion: true,
            label: 'Showing a bounded partial result; sorting is disabled.',
            child: _TableNotice(
              text: 'Showing a bounded partial result. Global sort and totals are unavailable.',
            ),
          ),
        if (_source.wasCapped)
          const _TableNotice(text: 'Display capped at the first 1000 rows.'),
        if (_sortError != null) _TableNotice(text: _sortError!),
        for (final warning in widget.batch.warnings)
          _TableNotice(text: warning),
        PaginatedDataTable(
          header: Text('Table · ' + _source.rowCount.toString() + ' loaded'),
          columns: columns,
          source: _source,
          rowsPerPage: widget.pageSize.clamp(1, 100).toInt(),
          showCheckboxColumn: widget.onRowSelectionChanged != null,
          sortColumnIndex: _sortColumnIndex,
          sortAscending: _ascending,
          columnSpacing: 24,
          horizontalMargin: 12,
          dataRowMinHeight: 44,
          dataRowMaxHeight: 72,
        ),
      ],
    );
  }
}

bool _isNumericType(String logicalType) {
  final type = logicalType.toLowerCase();
  return type.contains('int') ||
      type.contains('decimal') ||
      type.contains('number') ||
      type.contains('currency') ||
      type.contains('float');
}

final class _TableNotice extends StatelessWidget {
  const _TableNotice({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
    child: Semantics(
      liveRegion: true,
      child: Text(text, style: Theme.of(context).textTheme.bodySmall),
    ),
  );
}
