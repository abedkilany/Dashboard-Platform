import 'package:dashboard_contracts/dashboard_contracts.dart';

import 'conditional_rule_exception.dart';
import 'conditional_values.dart';

/// Bound and ordered projection over a D03 QueryBatch for table rendering.
final class TableProjection {
  TableProjection._({
    required this.batch,
    required this.columns,
    required this.columnSlots,
    required this.rowIndices,
    required this.partial,
    required this.wasCapped,
  });

  factory TableProjection.fromBatch({
    required QueryBatch batch,
    required Set<ColumnId> authorizedBindingColumnIds,
    int maximumRows = 1000,
    int maximumColumns = 50,
  }) {
    if (maximumRows < 1 ||
        maximumRows > 1000 ||
        maximumColumns < 1 ||
        maximumColumns > 50) {
      throw const TableProjectionException(
        'Table limits exceed D08 rendering caps.',
      );
    }
    final ids = batch.columns.map((column) => column.id).toList();
    if (ids.toSet().length != ids.length) {
      throw const TableProjectionException(
        'QueryBatch column IDs are not unique.',
      );
    }
    if (authorizedBindingColumnIds.isEmpty ||
        authorizedBindingColumnIds.any((id) => !ids.contains(id))) {
      throw const TableProjectionException(
        'Visible bindings are outside the caller authorized-column set.',
      );
    }
    if (batch.rows.any((row) => row.length != batch.columns.length)) {
      throw const TableProjectionException('QueryBatch row width is invalid.');
    }
    final slots = <int>[];
    for (var index = 0; index < batch.columns.length; index++) {
      if (authorizedBindingColumnIds.contains(batch.columns[index].id)) {
        slots.add(index);
      }
    }
    final visibleSlots = slots.take(maximumColumns).toList(growable: false);
    final rows = batch.rows.length > maximumRows
        ? batch.rows.take(maximumRows).toList(growable: false)
        : batch.rows;
    final capped =
        slots.length > maximumColumns || batch.rows.length > maximumRows;
    return TableProjection._(
      batch: QueryBatch(
        columns: batch.columns,
        rows: rows,
        continuation: batch.continuation,
        partial: batch.partial || capped,
        warnings: batch.warnings,
      ),
      columns: visibleSlots
          .map((slot) => batch.columns[slot])
          .toList(growable: false),
      columnSlots: visibleSlots,
      rowIndices: List<int>.generate(rows.length, (index) => index),
      partial: batch.partial || batch.continuation != null || capped,
      wasCapped: capped,
    );
  }

  final QueryBatch batch;
  final List<QueryColumn> columns;
  final List<int> columnSlots;
  final List<int> rowIndices;
  final bool partial;
  final bool wasCapped;

  int get rowCount => rowIndices.length;
  bool get sortingAvailable => !partial;

  TypedValue cell(int sourceRowIndex, int visibleColumnIndex) =>
      batch.rows[sourceRowIndex][columnSlots[visibleColumnIndex]];

  List<List<TypedValue>> page(int pageIndex, int pageSize) {
    if (pageIndex < 0 || pageSize < 1 || pageSize > 100) {
      throw const TableProjectionException('Invalid table page bounds.');
    }
    final start = pageIndex * pageSize;
    if (start >= rowCount) return const <List<TypedValue>>[];
    final end = start + pageSize > rowCount ? rowCount : start + pageSize;
    return List<List<TypedValue>>.unmodifiable(<List<TypedValue>>[
      for (final rowIndex in rowIndices.sublist(start, end))
        List<TypedValue>.unmodifiable(<TypedValue>[
          for (var column = 0; column < columns.length; column++)
            cell(rowIndex, column),
        ]),
    ]);
  }

  /// Emits only the authorized, bounded table projection for visual rendering.
  VisualData toVisualData() {
    final rows = List<List<TypedValue>>.unmodifiable(
      List<List<TypedValue>>.generate(
        rowCount,
        (row) => List<TypedValue>.unmodifiable(
          List<TypedValue>.generate(
            columns.length,
            (column) => cell(row, column),
          ),
        ),
      ),
    );
    final state = partial
        ? 'partial'
        : rowCount == 0
        ? 'empty'
        : 'ready';
    return VisualData(
      schemaVersion: 1,
      fields: Map<String, Object?>.unmodifiable(<String, Object?>{
        'visualSchema': 1,
        'kind': 'table',
        'state': state,
        'complete': !partial,
        'columns': columns,
        'rows': rows,
        'warnings': batch.warnings,
        'wasCapped': wasCapped,
      }),
    );
  }

  TableProjection sortRowsBy(ColumnId columnId, {required bool ascending}) {
    if (!sortingAvailable) {
      throw const TableProjectionException(
        'Global sort is unavailable for a partial result.',
      );
    }
    final columnIndex = columns.indexWhere((column) => column.id == columnId);
    if (columnIndex < 0) {
      throw const TableProjectionException('Sort column is not authorized.');
    }
    final sourceSlot = columnSlots[columnIndex];
    final sorted = List<int>.of(rowIndices);
    sorted.sort((leftIndex, rightIndex) {
      final left = batch.rows[leftIndex][sourceSlot];
      final right = batch.rows[rightIndex][sourceSlot];
      final compared = _compare(left, right);
      if (compared == 0) return leftIndex.compareTo(rightIndex);
      if (left is NullValue || right is NullValue) return compared;
      return ascending ? compared : -compared;
    });
    return TableProjection._(
      batch: batch,
      columns: columns,
      columnSlots: columnSlots,
      rowIndices: List<int>.unmodifiable(sorted),
      partial: partial,
      wasCapped: wasCapped,
    );
  }
}

int _compare(TypedValue left, TypedValue right) {
  if (left is NullValue || right is NullValue) {
    if (left is NullValue && right is NullValue) return 0;
    return left is NullValue ? 1 : -1;
  }
  try {
    return compareTypedValues(left, right);
  } on ConditionalRuleException catch (error) {
    throw TableProjectionException(error.message);
  }
}

final class TableProjectionException implements Exception {
  const TableProjectionException(this.message);

  final String message;

  @override
  String toString() => 'TableProjectionException: $message';
}
