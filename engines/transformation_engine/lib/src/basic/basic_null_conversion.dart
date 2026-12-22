import 'package:dashboard_contracts/dashboard_contracts.dart';

import 'basic_types.dart';
import 'basic_validation.dart';

/// Explicit null replacement/removal; zero and empty text remain ordinary values.
abstract final class BasicNullConversion {
  static QueryBatch replaceNulls({
    required QueryBatch input,
    required List<ColumnId> columnIds,
    required TypedValue replacement,
    required OperationContext context,
  }) {
    BasicValidation.checkInput(input, context);
    if (replacement is NullValue ||
        columnIds.isEmpty ||
        columnIds.length > BasicValidation.maxArgumentItems) {
      throw const BasicOperatorFailure('invalid_argument');
    }
    final positions = _selectedPositions(
      columnIds,
      BasicValidation.columnIndexes(input.columns),
    );
    for (final columnIndex in positions) {
      if (!BasicValidation.valueMatchesType(
        replacement,
        BasicValidation.logicalType(input.columns[columnIndex]),
      )) {
        throw BasicOperatorFailure(
          'type_mismatch',
          columnId: input.columns[columnIndex].id,
        );
      }
    }
    final rows = <List<TypedValue>>[];
    for (var rowIndex = 0; rowIndex < input.rows.length; rowIndex++) {
      if (rowIndex % 64 == 0) BasicValidation.checkActive(context);
      final row = List<TypedValue>.of(input.rows[rowIndex]);
      for (final columnIndex in positions) {
        if (row[columnIndex] is NullValue) row[columnIndex] = replacement;
      }
      rows.add(row);
    }
    final result = _batch(input, rows);
    BasicValidation.checkInput(result, context);
    return result;
  }

  static QueryBatch removeRowsWithNulls({
    required QueryBatch input,
    required List<ColumnId> columnIds,
    required OperationContext context,
  }) {
    BasicValidation.checkInput(input, context);
    if (columnIds.isEmpty ||
        columnIds.length > BasicValidation.maxArgumentItems) {
      throw const BasicOperatorFailure('invalid_argument');
    }
    final positions = _selectedPositions(
      columnIds,
      BasicValidation.columnIndexes(input.columns),
    );
    final rows = <List<TypedValue>>[];
    for (var rowIndex = 0; rowIndex < input.rows.length; rowIndex++) {
      if (rowIndex % 64 == 0) BasicValidation.checkActive(context);
      final row = input.rows[rowIndex];
      if (!positions.any((position) => row[position] is NullValue)) {
        rows.add(row);
      }
    }
    return _batch(input, rows);
  }

  static List<int> _selectedPositions(
    List<ColumnId> columnIds,
    Map<ColumnId, int> indexes,
  ) {
    BasicValidation.checkArgumentIds(columnIds);
    final seen = <ColumnId>{};
    final positions = <int>[];
    for (final id in columnIds) {
      if (!seen.add(id)) {
        throw BasicOperatorFailure('duplicate_column', columnId: id);
      }
      final index = indexes[id];
      if (index == null) {
        throw BasicOperatorFailure('unknown_column', columnId: id);
      }
      positions.add(index);
    }
    return positions;
  }

  static QueryBatch _batch(QueryBatch input, List<List<TypedValue>> rows) =>
      QueryBatch(
        columns: input.columns,
        rows: rows,
        continuation: input.continuation,
        partial: input.partial,
        warnings: input.warnings,
      );
}
