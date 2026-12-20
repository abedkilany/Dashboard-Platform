import 'package:dashboard_contracts/dashboard_contracts.dart';
import 'package:material_ui/material_ui.dart';

import '../registry/authorized_visual_view.dart';
import '../registry/registered_authorized_visual_view.dart';
import 'visual_cell_style.dart';
import 'visual_state_panel.dart';
import 'visual_table_data.dart';
import 'visual_table_source.dart';

typedef TableCellFormatter = String Function(
  Object value,
  FormatSpec format,
  LocaleTag locale,
);

/// Accessible bounded page renderer gated by current result authorization.
final class VisualTable extends StatelessWidget {
  const VisualTable({
    required this.data,
    required this.resultsPort,
    required this.context,
    required this.formats,
    required this.locale,
    required this.formatValue,
    required this.resolveConditionalStyle,
    this.onRowSelectionChanged,
    this.pageSize = 50,
    super.key,
  });

  final AuthorizedVisualData data;
  final AuthorizedQueryResultsPort resultsPort;
  final OperationContext context;
  final Map<ColumnId, FormatSpec> formats;
  final LocaleTag locale;
  final TableCellFormatter formatValue;
  final VisualCellStyleResolver resolveConditionalStyle;
  final void Function(int resultRowIndex, bool selected)? onRowSelectionChanged;
  final int pageSize;

  @override
  Widget build(BuildContext context) => AuthorizedVisualView(
    data: data,
    resultsPort: resultsPort,
    context: this.context,
    builder: (_, visualData) => _buildTable(
      visualData,
      formats,
      locale,
      formatValue,
      resolveConditionalStyle,
      onRowSelectionChanged,
      pageSize,
    ),
  );
}

final class RegisteredVisualTable extends StatelessWidget {
  const RegisteredVisualTable({
    required this.results,
    required this.visuals,
    required this.operation,
    required this.reference,
    required this.formats,
    required this.locale,
    required this.formatValue,
    required this.resolveConditionalStyle,
    super.key,
  });
  final ErrorAwareQueryResultsPort results;
  final RegisteredVisualizationPort visuals;
  final OperationContext operation;
  final RegisteredVisualRef reference;
  final Map<ColumnId, FormatSpec> formats;
  final LocaleTag locale;
  final TableCellFormatter formatValue;
  final VisualCellStyleResolver resolveConditionalStyle;

  @override
  Widget build(BuildContext context) => RegisteredAuthorizedVisualView(
    resultsPort: results,
    visualPort: visuals,
    context: operation,
    visual: reference,
    builder: (_, lease, _) => _buildTable(
      lease.data,
      formats,
      locale,
      formatValue,
      resolveConditionalStyle,
      null,
      50,
    ),
  );
}

Widget _buildTable(
  VisualData visualData,
  Map<ColumnId, FormatSpec> formats,
  LocaleTag locale,
  TableCellFormatter formatValue,
  VisualCellStyleResolver resolveConditionalStyle,
  void Function(int, bool)? onRowSelectionChanged,
  int pageSize,
) {
  try {
    final table = TableViewData.fromVisualData(visualData);
    return _VisualTableContent(
      batch: table.batch,
      wasCapped: table.wasCapped,
      sourcePageCount: table.sourcePageCount,
      cellIssues: table.issues,
      formats: formats,
      locale: locale,
      formatValue: formatValue,
      resolveConditionalStyle: resolveConditionalStyle,
      onRowSelectionChanged: onRowSelectionChanged,
      pageSize: pageSize,
    );
  } on FormatException {
    return const VisualStatePanel(
      state: VisualLoadState.error,
      message: 'Table data is invalid or incomplete.',
      child: SizedBox.shrink(),
    );
  }
}

final class _VisualTableContent extends StatefulWidget {
  const _VisualTableContent({
    required this.batch,
    required this.wasCapped,
    required this.sourcePageCount,
    required this.cellIssues,
    required this.formats,
    required this.locale,
    required this.formatValue,
    required this.resolveConditionalStyle,
    required this.onRowSelectionChanged,
    required this.pageSize,
  });

  final QueryBatch batch;
  final bool wasCapped;
  final int sourcePageCount;
  final List<TableCellIssue> cellIssues;
  final Map<ColumnId, FormatSpec> formats;
  final LocaleTag locale;
  final TableCellFormatter formatValue;
  final VisualCellStyleResolver resolveConditionalStyle;
  final void Function(int resultRowIndex, bool selected)? onRowSelectionChanged;
  final int pageSize;

  @override
  State<_VisualTableContent> createState() => _VisualTableState();
}

final class _VisualTableState extends State<_VisualTableContent> {
  late VisualTableDataSource _source;
  int? _sortColumnIndex;
  bool _ascending = true;
  String? _sortError;

  @override
  void initState() {
    super.initState();
    _source = VisualTableDataSource.fromBatch(
      widget.batch,
      _columnIds(widget.batch),
      widget.formats,
      widget.locale,
      widget.formatValue,
      widget.resolveConditionalStyle,
      widget.onRowSelectionChanged,
      wasCapped: widget.wasCapped,
      cellIssues: widget.cellIssues,
    );
  }

  @override
  void didUpdateWidget(covariant _VisualTableContent oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.batch != widget.batch ||
        oldWidget.wasCapped != widget.wasCapped ||
        oldWidget.sourcePageCount != widget.sourcePageCount ||
        oldWidget.cellIssues != widget.cellIssues ||
        oldWidget.formats != widget.formats ||
        oldWidget.locale != widget.locale ||
        oldWidget.onRowSelectionChanged != widget.onRowSelectionChanged ||
        oldWidget.resolveConditionalStyle != widget.resolveConditionalStyle ||
        oldWidget.pageSize != widget.pageSize) {
      _source.dispose();
      _source = VisualTableDataSource.fromBatch(
        widget.batch,
        _columnIds(widget.batch),
        widget.formats,
        widget.locale,
        widget.formatValue,
        widget.resolveConditionalStyle,
        widget.onRowSelectionChanged,
        wasCapped: widget.wasCapped,
        cellIssues: widget.cellIssues,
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
        if (widget.sourcePageCount > 1)
          Semantics(
            label:
                'Combined ${widget.sourcePageCount} authorized result pages.',
            child: _TableNotice(
              text:
                  'Combined ${widget.sourcePageCount} authorized result pages.',
            ),
          ),
        if (widget.cellIssues.isNotEmpty)
          Semantics(
            liveRegion: true,
            label:
                '${widget.cellIssues.length} cell values could not be computed and are marked unavailable.',
            child: _TableNotice(
              text:
                  '${widget.cellIssues.length} cell values could not be computed and are marked unavailable.',
            ),
          ),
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

Set<ColumnId> _columnIds(QueryBatch batch) =>
    batch.columns.map((column) => column.id).toSet();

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
