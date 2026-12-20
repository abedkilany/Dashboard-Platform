import 'package:dashboard_contracts/dashboard_contracts.dart';

import '../format/format_configuration.dart';
import 'matrix_aggregation.dart';
import 'matrix_projection_exception.dart';

/// Grouped bounded matrix with exact presentation totals.
final class MatrixProjection {
  MatrixProjection._({
    required this.rowHeaders,
    required this.columnHeaders,
    required Map<_CellKey, TypedValue> cells,
    required this.rowTotals,
    required this.columnTotals,
    required this.grandTotal,
    required this.aggregation,
  }) : _cells = Map<_CellKey, TypedValue>.unmodifiable(cells);

  factory MatrixProjection.fromBatch({
    required QueryBatch batch,
    required ColumnId rowColumnId,
    required ColumnId columnColumnId,
    required ColumnId valueColumnId,
    required Set<ColumnId> authorizedBindingColumnIds,
    required MatrixAggregation? aggregation,
    required FormatSpec valueFormat,
    ColumnId? currencyCodeColumnId,
  }) {
    if (batch.partial || batch.continuation != null) {
      throw const MatrixProjectionException(
        'Exact matrix totals require a complete bounded result.',
      );
    }
    if (aggregation == null) {
      throw const MatrixProjectionException(
        'Choose an aggregation before rendering matrix totals.',
      );
    }
    if (batch.rows.length > 1000) {
      throw const MatrixProjectionException('Matrix input exceeds 1000 rows.');
    }
    final boundIds = <ColumnId>{rowColumnId, columnColumnId, valueColumnId};
    final format = FormatConfiguration.fromSpec(valueFormat);
    final requiresCurrencyCode =
        aggregation == MatrixAggregation.sum &&
        format.kind == FieldFormatKind.currency;
    if (aggregation == MatrixAggregation.count &&
        format.kind == FieldFormatKind.currency) {
      throw const MatrixProjectionException(
        'Count results cannot use a currency value format.',
      );
    }
    if (requiresCurrencyCode) {
      if (currencyCodeColumnId == null) {
        throw const MatrixProjectionException(
          'Currency totals need a bound currency-code column.',
        );
      }
      boundIds.add(currencyCodeColumnId);
    } else if (currencyCodeColumnId != null) {
      throw const MatrixProjectionException(
        'Currency-code bindings are only valid for currency sum totals.',
      );
    }
    if (boundIds.any((id) => !authorizedBindingColumnIds.contains(id))) {
      throw const MatrixProjectionException(
        'Matrix bindings are outside the caller authorized-column set.',
      );
    }

    final indices = <ColumnId, int>{};
    for (var index = 0; index < batch.columns.length; index++) {
      final id = batch.columns[index].id;
      if (indices.containsKey(id)) {
        throw const MatrixProjectionException(
          'QueryBatch column IDs are not unique.',
        );
      }
      indices[id] = index;
    }
    if (boundIds.any((id) => !indices.containsKey(id))) {
      throw const MatrixProjectionException(
        'A matrix binding is absent from QueryBatch.',
      );
    }
    if (batch.rows.any((row) => row.length != batch.columns.length)) {
      throw const MatrixProjectionException('QueryBatch row width is invalid.');
    }

    final rowIndex = indices[rowColumnId]!;
    final columnIndex = indices[columnColumnId]!;
    final valueIndex = indices[valueColumnId]!;
    final currencyIndex = requiresCurrencyCode
        ? indices[currencyCodeColumnId!]!
        : null;
    if (currencyIndex != null &&
        batch.columns[currencyIndex].logicalType.toLowerCase() != 'text') {
      throw const MatrixProjectionException(
        'Currency-code binding must be a text column.',
      );
    }
    final rowHeaders = <TypedValue>[];
    final columnHeaders = <TypedValue>[];
    final rowKeys = <String, int>{};
    final columnKeys = <String, int>{};
    final grouped = <_CellKey, List<TypedValue>>{};
    final currencyCodes = <String>{};

    for (final row in batch.rows) {
      final rowValue = row[rowIndex];
      final columnValue = row[columnIndex];
      final measure = row[valueIndex];
      final rowSlot = rowKeys.putIfAbsent(_groupKey(rowValue), () {
        rowHeaders.add(rowValue);
        return rowHeaders.length - 1;
      });
      final columnSlot = columnKeys.putIfAbsent(_groupKey(columnValue), () {
        columnHeaders.add(columnValue);
        return columnHeaders.length - 1;
      });
      if (rowHeaders.length > 30 || columnHeaders.length > 30) {
        throw const MatrixProjectionException(
          'Matrix axes are capped at 30 groups each.',
        );
      }
      final key = _CellKey(rowSlot, columnSlot);
      grouped.putIfAbsent(key, () => <TypedValue>[]).add(measure);
      if (currencyIndex != null && measure is! NullValue) {
        final codeValue = row[currencyIndex];
        if (codeValue is! TextValue) {
          throw const MatrixProjectionException(
            'Currency-code binding must contain text.',
          );
        }
        currencyCodes.add(codeValue.value);
      }
    }

    if (currencyCodes.isNotEmpty &&
        (currencyCodes.length != 1 ||
            currencyCodes.single != format.currencyCode)) {
      throw const MatrixProjectionException(
        'Mixed or mismatched currency cannot be totaled.',
      );
    }
    final cells = <_CellKey, TypedValue>{};
    for (final entry in grouped.entries) {
      cells[entry.key] = aggregateMatrixValues(
        entry.value,
        aggregation,
        format.kind,
      );
    }
    final rowTotals = <int, TypedValue>{};
    final columnTotals = <int, TypedValue>{};
    for (var index = 0; index < rowHeaders.length; index++) {
      rowTotals[index] = aggregateMatrixValues(
        <TypedValue>[
          for (final entry in grouped.entries)
            if (entry.key.row == index) ...entry.value,
        ],
        aggregation,
        format.kind,
      );
    }
    for (var index = 0; index < columnHeaders.length; index++) {
      columnTotals[index] = aggregateMatrixValues(
        <TypedValue>[
          for (final entry in grouped.entries)
            if (entry.key.column == index) ...entry.value,
        ],
        aggregation,
        format.kind,
      );
    }
    final allValues = <TypedValue>[
      for (final values in grouped.values) ...values,
    ];
    return MatrixProjection._(
      rowHeaders: List<TypedValue>.unmodifiable(rowHeaders),
      columnHeaders: List<TypedValue>.unmodifiable(columnHeaders),
      cells: cells,
      rowTotals: Map<int, TypedValue>.unmodifiable(rowTotals),
      columnTotals: Map<int, TypedValue>.unmodifiable(columnTotals),
      grandTotal: aggregateMatrixValues(allValues, aggregation, format.kind),
      aggregation: aggregation,
    );
  }

  final List<TypedValue> rowHeaders;
  final List<TypedValue> columnHeaders;
  final Map<_CellKey, TypedValue> _cells;
  final Map<int, TypedValue> rowTotals;
  final Map<int, TypedValue> columnTotals;
  final TypedValue grandTotal;
  final MatrixAggregation aggregation;

  TypedValue cellAt(int row, int column) =>
      _cells[_CellKey(row, column)] ?? const NullValue();

  /// Emits the bounded, complete visual DTO consumed by authorized rendering.
  /// A partial/continued QueryBatch cannot reach this projection.
  VisualData toVisualData() {
    final cells = List<List<TypedValue>>.unmodifiable(
      List<List<TypedValue>>.generate(
        rowHeaders.length,
        (row) => List<TypedValue>.unmodifiable(
          List<TypedValue>.generate(columnHeaders.length, (column) {
            return cellAt(row, column);
          }),
        ),
      ),
    );
    final rowTotals = List<TypedValue>.unmodifiable(
      List<TypedValue>.generate(
        rowHeaders.length,
        (index) => this.rowTotals[index]!,
      ),
    );
    final columnTotals = List<TypedValue>.unmodifiable(
      List<TypedValue>.generate(
        columnHeaders.length,
        (index) => this.columnTotals[index]!,
      ),
    );
    final state = rowHeaders.isEmpty || columnHeaders.isEmpty
        ? 'empty'
        : 'ready';
    return VisualData(
      schemaVersion: 1,
      fields: Map<String, Object?>.unmodifiable(<String, Object?>{
        'visualSchema': 1,
        'kind': 'matrix',
        'state': state,
        'complete': true,
        'rowHeaders': rowHeaders,
        'columnHeaders': columnHeaders,
        'cells': cells,
        'rowTotals': rowTotals,
        'columnTotals': columnTotals,
        'grandTotal': grandTotal,
        'aggregation': aggregation.name,
      }),
    );
  }
}

final class _CellKey {
  const _CellKey(this.row, this.column);
  final int row;
  final int column;

  @override
  bool operator ==(Object other) =>
      other is _CellKey && other.row == row && other.column == column;

  @override
  int get hashCode => Object.hash(row, column);
}

String _groupKey(TypedValue value) => switch (value) {
  NullValue() => 'null',
  BooleanValue(:final value) => 'bool:$value',
  IntegerValue(:final value) => 'int:$value',
  DecimalValue(:final value) => 'decimal:$value',
  TextValue(:final value) => 'text:$value',
  DateTimeValue(:final value) => 'date:' + value.toIso8601String(),
  DateOnlyValue(:final value) => 'date-only:' + value,
  TimeOnlyValue(:final value) => 'time-only:' + value,
  BinaryValue() => throw const MatrixProjectionException(
    'Binary values cannot be matrix grouping keys.',
  ),
};
