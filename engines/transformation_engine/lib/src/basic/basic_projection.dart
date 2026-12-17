import 'package:dashboard_contracts/dashboard_contracts.dart';

import 'basic_types.dart';
import 'basic_validation.dart';

/// Column projection and stable-ID rename operations.
abstract final class BasicProjection {
  static QueryBatch selectColumns({
    required QueryBatch input,
    required List<ColumnId> columnIds,
    required OperationContext context,
  }) {
    BasicValidation.checkInput(input, context);
    _checkCount(columnIds.length);
    BasicValidation.checkArgumentIds(columnIds);
    final indexes = BasicValidation.columnIndexes(input.columns);
    final seen = <ColumnId>{};
    final selectedIndexes = <int>[];
    final columns = <QueryColumn>[];
    for (final id in columnIds) {
      if (!seen.add(id)) {
        throw BasicOperatorFailure('duplicate_column', columnId: id);
      }
      final index = indexes[id];
      if (index == null) {
        throw BasicOperatorFailure('unknown_column', columnId: id);
      }
      selectedIndexes.add(index);
      columns.add(input.columns[index]);
    }
    if (columns.isEmpty) throw const BasicOperatorFailure('invalid_argument');

    final rows = <List<TypedValue>>[];
    for (var rowIndex = 0; rowIndex < input.rows.length; rowIndex++) {
      if (rowIndex % 64 == 0) BasicValidation.checkActive(context);
      rows.add(<TypedValue>[
        for (final index in selectedIndexes) input.rows[rowIndex][index],
      ]);
    }
    final result = _batch(input, columns, rows);
    BasicValidation.checkInput(result, context);
    return result;
  }

  static QueryBatch renameColumns({
    required QueryBatch input,
    required Map<ColumnId, String> newNames,
    required OperationContext context,
  }) {
    BasicValidation.checkInput(input, context);
    _checkCount(newNames.length);
    BasicValidation.checkArgumentIds(newNames.keys);
    final indexes = BasicValidation.columnIndexes(input.columns);
    for (final entry in newNames.entries) {
      if (!indexes.containsKey(entry.key)) {
        throw BasicOperatorFailure('unknown_column', columnId: entry.key);
      }
      if (entry.value.trim().isEmpty ||
          entry.value.length > 256 ||
          entry.value.codeUnits.any((unit) => unit == 0)) {
        throw BasicOperatorFailure('invalid_argument', columnId: entry.key);
      }
    }
    final columns = <QueryColumn>[];
    final aliases = <String, ColumnId>{};
    for (final column in input.columns) {
      final name = newNames[column.id] ?? column.name;
      final previous = aliases[name];
      if (previous != null) {
        throw BasicOperatorFailure('duplicate_column', columnId: column.id);
      }
      aliases[name] = column.id;
      columns.add(
        QueryColumn(
          id: column.id,
          name: name,
          logicalType: column.logicalType,
          nullable: column.nullable,
        ),
      );
    }
    final result = _batch(input, columns, input.rows);
    BasicValidation.checkInput(result, context);
    return result;
  }

  static void _checkCount(int count) {
    if (count <= 0 || count > BasicValidation.maxArgumentItems) {
      throw const BasicOperatorFailure('invalid_argument');
    }
  }

  static QueryBatch _batch(
    QueryBatch input,
    List<QueryColumn> columns,
    List<List<TypedValue>> rows,
  ) =>
      QueryBatch(
        columns: columns,
        rows: rows,
        continuation: input.continuation,
        partial: input.partial,
        warnings: input.warnings,
      );
}
