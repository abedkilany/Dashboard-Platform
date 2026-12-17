import 'dart:convert';

import 'package:dashboard_contracts/dashboard_contracts.dart';

import 'basic_types.dart';
import 'basic_validation.dart';

/// Stable-key distinct and bounded data quality analysis.
abstract final class BasicDistinctQuality {
  static QueryBatch distinctRows({
    required QueryBatch input,
    required List<ColumnId> keyColumnIds,
    required OperationContext context,
  }) {
    if (keyColumnIds.isEmpty ||
        keyColumnIds.length > BasicValidation.maxArgumentItems) {
      throw const BasicOperatorFailure('invalid_argument');
    }
    BasicValidation.checkArgumentIds(keyColumnIds);
    BasicValidation.checkInput(input, context);
    final indexes = BasicValidation.columnIndexes(input.columns);
    final positions = _positions(keyColumnIds, indexes);
    final seen = <String>{};
    final output = <List<TypedValue>>[];
    for (var rowIndex = 0; rowIndex < input.rows.length; rowIndex++) {
      if (rowIndex % 64 == 0) BasicValidation.checkActive(context);
      for (var keyIndex = 0; keyIndex < positions.length; keyIndex++) {
        final value = input.rows[rowIndex][positions[keyIndex]];
        if (value is! NullValue &&
            !BasicValidation.valueMatchesType(
              value,
              BasicValidation.logicalType(input.columns[positions[keyIndex]]),
            )) {
          throw BasicOperatorFailure(
            'type_mismatch',
            rowIndex: rowIndex,
            columnId: keyColumnIds[keyIndex],
          );
        }
      }
      final key = jsonEncode(<String>[
        for (final position in positions)
          BasicValidation.identity(input.rows[rowIndex][position]),
      ]);
      if (seen.add(key)) output.add(input.rows[rowIndex]);
    }
    return QueryBatch(
      columns: input.columns,
      rows: output,
      continuation: input.continuation,
      partial: input.partial,
      warnings: input.warnings,
    );
  }

  static BasicQualityReport analyzeQuality({
    required QueryBatch input,
    required List<ColumnId> columnIds,
    required OperationContext context,
    int? maxDistinctValues,
    int maxIssueRecords = 512,
  }) {
    if (columnIds.isEmpty ||
        columnIds.length > BasicValidation.maxArgumentItems ||
        maxIssueRecords < 0 ||
        maxIssueRecords > 512) {
      throw const BasicOperatorFailure('invalid_argument');
    }
    BasicValidation.checkArgumentIds(columnIds);
    final budget = BasicValidation.checkInput(input, context);
    final distinctLimit = maxDistinctValues ?? budget.maxRows;
    if (distinctLimit <= 0 || distinctLimit > budget.maxRows) {
      throw const BasicOperatorFailure('invalid_argument');
    }
    final indexes = BasicValidation.columnIndexes(input.columns);
    final positions = _positions(columnIds, indexes);
    final qualities = <BasicColumnQuality>[];
    final issues = <BasicRowIssue>[];
    var issuesTruncated = false;

    for (
      var selectionIndex = 0;
      selectionIndex < positions.length;
      selectionIndex++
    ) {
      final columnIndex = positions[selectionIndex];
      final column = input.columns[columnIndex];
      final distinct = <String>{};
      var nullCount = 0;
      var errorCount = 0;
      for (var rowIndex = 0; rowIndex < input.rows.length; rowIndex++) {
        if (rowIndex % 64 == 0) BasicValidation.checkActive(context);
        final value = input.rows[rowIndex][columnIndex];
        if (value is NullValue) {
          nullCount++;
          if (!column.nullable) {
            errorCount++;
            issuesTruncated = _recordIssue(
              issues,
              maxIssueRecords,
              issuesTruncated,
              BasicRowIssue(
                rowIndex: rowIndex,
                columnId: column.id,
                code: 'non_nullable_null',
              ),
            );
          }
          continue;
        }
        if (!BasicValidation.valueMatchesType(
          value,
          BasicValidation.logicalType(column),
        )) {
          errorCount++;
          issuesTruncated = _recordIssue(
            issues,
            maxIssueRecords,
            issuesTruncated,
            BasicRowIssue(
              rowIndex: rowIndex,
              columnId: column.id,
              code: 'type_mismatch',
            ),
          );
          continue;
        }
        distinct.add(BasicValidation.identity(value));
        if (distinct.length > distinctLimit) {
          throw BasicOperatorFailure(
            'distinct_limit_exceeded',
            columnId: column.id,
          );
        }
      }
      qualities.add(
        BasicColumnQuality(
          columnId: column.id,
          rowCount: input.rows.length,
          nullCount: nullCount,
          distinctCount: distinct.length,
          errorCount: errorCount,
        ),
      );
    }
    return BasicQualityReport(
      sampled: input.partial,
      rowCount: input.rows.length,
      columns: qualities,
      issues: issues,
      issuesTruncated: issuesTruncated,
    );
  }

  static List<int> _positions(List<ColumnId> ids, Map<ColumnId, int> indexes) {
    final seen = <ColumnId>{};
    final positions = <int>[];
    for (final id in ids) {
      if (!seen.add(id)) {
        throw BasicOperatorFailure('duplicate_column', columnId: id);
      }
      final index = indexes[id];
      if (index == null)
        throw BasicOperatorFailure('unknown_column', columnId: id);
      positions.add(index);
    }
    return positions;
  }

  static bool _recordIssue(
    List<BasicRowIssue> issues,
    int maxIssueRecords,
    bool alreadyTruncated,
    BasicRowIssue issue,
  ) {
    if (issues.length < maxIssueRecords) {
      issues.add(issue);
      return alreadyTruncated;
    }
    return true;
  }
}
