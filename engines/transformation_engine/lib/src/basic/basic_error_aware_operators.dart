import 'package:dashboard_contracts/dashboard_contracts.dart';

import 'basic_distinct_quality.dart';
import 'basic_error_side_channel.dart';
import 'basic_filter_sort.dart';
import 'basic_null_conversion.dart';
import 'basic_projection.dart';
import 'basic_type_conversion.dart';
import 'basic_types.dart';
import 'basic_validation.dart';

/// Error-aware adapters for the W3 structured transformation dispatcher.
///
/// Each method accepts and returns the structural record shape of B05 without
/// importing W3's stage-local protocol. Clean-batch entry points remain
/// available for compatibility; error-bearing callers must use these methods.
abstract final class BasicErrorAwareOperators {
  static BasicErrorPage selectColumns({
    required BasicErrorPage input,
    required List<ColumnId> columnIds,
    required OperationContext context,
  }) {
    final page = BasicErrorSideChannel.normalize(input, context);
    final output = BasicProjection.selectColumns(
      input: page.batch,
      columnIds: columnIds,
      context: context,
    );
    return BasicErrorSideChannel.remapColumns(page, output, columnIds);
  }

  static BasicErrorPage renameColumns({
    required BasicErrorPage input,
    required Map<ColumnId, String> newNames,
    required OperationContext context,
  }) {
    final page = BasicErrorSideChannel.normalize(input, context);
    final output = BasicProjection.renameColumns(
      input: page.batch,
      newNames: newNames,
      context: context,
    );
    return BasicErrorSideChannel.remapColumns(
      page,
      output,
      output.columns.map((column) => column.id).toList(),
    );
  }

  static BasicErrorPage filterRows({
    required BasicErrorPage input,
    required BasicPredicate predicate,
    required OperationContext context,
  }) {
    final page = BasicErrorSideChannel.normalize(input, context);
    final predicateColumns = <ColumnId>{};
    _collectPredicateColumns(predicate, predicateColumns);
    if (page.issues.any((issue) => predicateColumns.contains(issue.columnId))) {
      throw const BasicOperatorFailure('error_cell_predicate_unsupported');
    }
    final output = BasicFilterSort.filterRowsByPredicate(
      input: page.batch,
      predicate: predicate,
      context: context,
    );
    final rowMap = _stableSubsequenceMap(page.batch.rows, output.rows);
    return BasicErrorSideChannel.remapRows(page, output, rowMap);
  }

  static BasicErrorPage sortRows({
    required BasicErrorPage input,
    required List<BasicSortKey> keys,
    required OperationContext context,
  }) {
    final page = BasicErrorSideChannel.normalize(input, context);
    final sortColumns = keys.map((key) => key.columnId).toSet();
    if (page.issues.any((issue) => sortColumns.contains(issue.columnId))) {
      throw const BasicOperatorFailure('error_cell_sort_unsupported');
    }
    final output = BasicFilterSort.sortRows(
      input: page.batch,
      keys: keys,
      context: context,
    );
    final rowMap = _stablePermutationMap(page.batch.rows, output.rows);
    return BasicErrorSideChannel.remapRows(page, output, rowMap);
  }

  static BasicErrorPage replaceNulls({
    required BasicErrorPage input,
    required List<ColumnId> columnIds,
    required TypedValue replacement,
    required OperationContext context,
  }) {
    final page = BasicErrorSideChannel.normalize(input, context);
    final targets = columnIds.toSet();
    if (page.issues.any((issue) => targets.contains(issue.columnId))) {
      throw const BasicOperatorFailure('error_cell_null_operation_unsupported');
    }
    final output = BasicNullConversion.replaceNulls(
      input: page.batch,
      columnIds: columnIds,
      replacement: replacement,
      context: context,
    );
    return BasicErrorSideChannel.remapColumns(
      page,
      output,
      output.columns.map((column) => column.id).toList(),
    );
  }

  static BasicErrorPage removeRowsWithNulls({
    required BasicErrorPage input,
    required List<ColumnId> columnIds,
    required OperationContext context,
  }) {
    final page = BasicErrorSideChannel.normalize(input, context);
    if (page.issues.isNotEmpty) {
      throw const BasicOperatorFailure('error_cell_null_operation_unsupported');
    }
    return (
      batch: BasicNullConversion.removeRowsWithNulls(
        input: page.batch,
        columnIds: columnIds,
        context: context,
      ),
      issues: const <BasicErrorIssue>[],
    );
  }

  static BasicErrorPage convertTypes({
    required BasicErrorPage input,
    required List<BasicColumnConversion> conversions,
    required OperationContext context,
  }) => BasicTypeConversion.convertWithIssues(
    input: input,
    conversions: conversions,
    context: context,
  );

  static BasicErrorPage distinctRows({
    required BasicErrorPage input,
    required List<ColumnId> keyColumnIds,
    required OperationContext context,
  }) {
    final page = BasicErrorSideChannel.normalize(input, context);
    if (page.issues.any((issue) => keyColumnIds.contains(issue.columnId))) {
      throw const BasicOperatorFailure('error_cell_distinct_key_unsupported');
    }
    if (page.issues.isNotEmpty) {
      throw const BasicOperatorFailure('error_cell_distinct_unsupported');
    }
    final output = BasicDistinctQuality.distinctRows(
      input: page.batch,
      keyColumnIds: keyColumnIds,
      context: context,
    );
    return (batch: output, issues: const <BasicErrorIssue>[]);
  }

  static BasicErrorPage selectRowsWithErrors({
    required BasicErrorPage input,
    required OperationContext context,
    List<ColumnId>? columnIds,
  }) {
    final page = BasicErrorSideChannel.normalize(input, context);
    final report = BasicDistinctQuality.discoverRowsWithErrors(
      input: page.batch,
      inputErrorIssues: BasicErrorSideChannel.toBasicIssues(page),
      columnIds: columnIds,
      context: context,
    );
    final outputRows = report.errorRows;
    final outputRowIndexes = <int, int>{
      for (var index = 0; index < outputRows.length; index++)
        outputRows[index].rowIndex: index,
    };
    final output = QueryBatch(
      columns: page.batch.columns,
      rows: <List<TypedValue>>[for (final row in outputRows) row.values],
      continuation: page.batch.continuation,
      partial: page.batch.partial,
      warnings: page.batch.warnings,
    );
    return BasicErrorSideChannel.validate((
      batch: output,
      issues: <BasicErrorIssue>[
        for (final issue in report.issues)
          (
            rowIndex: outputRowIndexes[issue.rowIndex]!,
            columnId: issue.columnId,
            code: issue.toTransformErrorCode(),
          ),
      ],
    ));
  }

  static BasicQualityReport profile({
    required BasicErrorPage input,
    required List<ColumnId> columnIds,
    required OperationContext context,
    int? maxDistinctValues,
    int maxIssueRecords = 512,
  }) {
    final page = BasicErrorSideChannel.normalize(input, context);
    return BasicDistinctQuality.analyzeQuality(
      input: page.batch,
      inputErrorIssues: BasicErrorSideChannel.toBasicIssues(page),
      columnIds: columnIds,
      context: context,
      maxDistinctValues: maxDistinctValues,
      maxIssueRecords: maxIssueRecords,
    );
  }

  static void _collectPredicateColumns(
    BasicPredicate predicate,
    Set<ColumnId> columns,
  ) {
    switch (predicate) {
      case BasicPredicateLeaf(:final columnId):
        columns.add(columnId);
      case BasicPredicateAnd(:final arguments):
        for (final child in arguments) {
          _collectPredicateColumns(child, columns);
        }
      case BasicPredicateOr(:final arguments):
        for (final child in arguments) {
          _collectPredicateColumns(child, columns);
        }
      case BasicPredicateNot(:final argument):
        _collectPredicateColumns(argument, columns);
    }
  }

  static List<int> _stableSubsequenceMap(
    List<List<TypedValue>> input,
    List<List<TypedValue>> output,
  ) {
    final mapping = <int>[];
    var nextInputRow = 0;
    for (final outputRow in output) {
      while (nextInputRow < input.length &&
          !_sameRow(input[nextInputRow], outputRow)) {
        nextInputRow++;
      }
      if (nextInputRow >= input.length) {
        throw const BasicOperatorFailure('invalid_error_remap');
      }
      mapping.add(nextInputRow++);
    }
    return mapping;
  }

  static List<int> _stablePermutationMap(
    List<List<TypedValue>> input,
    List<List<TypedValue>> output,
  ) {
    if (input.length != output.length) {
      throw const BasicOperatorFailure('invalid_error_remap');
    }
    final byRow = <String, List<int>>{};
    for (var index = 0; index < input.length; index++) {
      final key = _rowIdentity(input[index]);
      (byRow[key] ??= <int>[]).add(index);
    }
    final mapping = <int>[];
    for (final row in output) {
      final candidates = byRow[_rowIdentity(row)];
      if (candidates == null || candidates.isEmpty) {
        throw const BasicOperatorFailure('invalid_error_remap');
      }
      mapping.add(candidates.removeAt(0));
    }
    return mapping;
  }

  static bool _sameRow(List<TypedValue> left, List<TypedValue> right) {
    if (left.length != right.length) return false;
    for (var index = 0; index < left.length; index++) {
      if (!BasicValidation.equals(left[index], right[index])) return false;
    }
    return true;
  }

  static String _rowIdentity(List<TypedValue> row) => row
      .map(BasicValidation.identity)
      .map((value) => '${value.length}:$value')
      .join();
}
