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
    Iterable<BasicRowIssue> inputErrorIssues = const <BasicRowIssue>[],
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
    final externalIssues = _validateInputIssues(
      inputErrorIssues,
      input,
      columnIds.toSet(),
    );
    final qualities = <BasicColumnQuality>[];
    final issues = <BasicRowIssue>[];
    final allErrorReasons = <String, int>{};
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
      final errorReasons = <String, int>{};
      final issueKeys = <String>{};
      final externallyMarkedRows = <int>{
        for (final issue in externalIssues)
          if (issue.columnId == column.id) issue.rowIndex,
      };
      for (var rowIndex = 0; rowIndex < input.rows.length; rowIndex++) {
        if (rowIndex % 64 == 0) BasicValidation.checkActive(context);
        final value = input.rows[rowIndex][columnIndex];
        if (externallyMarkedRows.contains(rowIndex)) {
          continue;
        }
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
            _incrementReason(errorReasons, 'non_nullable_null');
            issueKeys.add('$rowIndex:${column.id}:non_nullable_null');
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
          _incrementReason(errorReasons, 'type_mismatch');
          issueKeys.add('$rowIndex:${column.id}:type_mismatch');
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
      for (final issue in externalIssues) {
        if (issue.columnId != column.id ||
            !issueKeys.add(
              '${issue.rowIndex}:${issue.columnId}:${issue.code}',
            )) {
          continue;
        }
        errorCount++;
        _incrementReason(errorReasons, issue.code);
        issuesTruncated = _recordIssue(
          issues,
          maxIssueRecords,
          issuesTruncated,
          issue,
        );
      }
      for (final entry in errorReasons.entries) {
        allErrorReasons.update(
          entry.key,
          (count) => count + entry.value,
          ifAbsent: () => entry.value,
        );
      }
      qualities.add(
        BasicColumnQuality(
          columnId: column.id,
          rowCount: input.rows.length,
          nullCount: nullCount,
          distinctCount: distinct.length,
          errorCount: errorCount,
          errorReasons: errorReasons,
        ),
      );
    }
    return BasicQualityReport(
      sampled: input.partial || input.continuation != null,
      rowCount: input.rows.length,
      columns: qualities,
      issues: issues,
      errorReasons: allErrorReasons,
      issuesTruncated: issuesTruncated,
    );
  }

  /// Finds error rows without rewriting or silently discarding the input.
  ///
  /// `inputErrorIssues` is an ephemeral typed side channel for errors produced
  /// by an earlier conversion/parser step. It is never encoded into a scalar
  /// value or persisted as table data.
  static BasicErrorDiscoveryReport discoverRowsWithErrors({
    required QueryBatch input,
    required OperationContext context,
    List<ColumnId>? columnIds,
    Iterable<BasicRowIssue> inputErrorIssues = const <BasicRowIssue>[],
    int maxIssueRecords = 512,
    int maxErrorRows = 512,
  }) {
    if (maxIssueRecords < 0 ||
        maxIssueRecords > 512 ||
        maxErrorRows < 0 ||
        maxErrorRows > 512) {
      throw const BasicOperatorFailure('invalid_argument');
    }
    BasicValidation.checkInput(input, context);
    final selectedIds =
        columnIds ?? input.columns.map((column) => column.id).toList();
    if (selectedIds.isEmpty ||
        selectedIds.length > BasicValidation.maxArgumentItems) {
      throw const BasicOperatorFailure('invalid_argument');
    }
    BasicValidation.checkArgumentIds(selectedIds);
    final indexes = BasicValidation.columnIndexes(input.columns);
    final positions = _positions(selectedIds, indexes);
    final externalIssues = _validateInputIssues(
      inputErrorIssues,
      input,
      selectedIds.toSet(),
    );
    final issues = <BasicRowIssue>[];
    final issuesByRow = <int, List<BasicRowIssue>>{};
    final errorReasons = <String, int>{};
    final externallyMarkedCells = <String>{
      for (final issue in externalIssues) '${issue.rowIndex}:${issue.columnId}',
    };
    var issuesTruncated = false;
    final issueKeys = <String>{};

    void record(BasicRowIssue issue) {
      if (!issueKeys.add('${issue.rowIndex}:${issue.columnId}:${issue.code}')) {
        return;
      }
      _incrementReason(errorReasons, issue.code);
      final retainIssue = issues.length < maxIssueRecords;
      issuesTruncated = _recordIssue(
        issues,
        maxIssueRecords,
        issuesTruncated,
        issue,
      );
      final rowIssues = issuesByRow.putIfAbsent(
        issue.rowIndex,
        () => <BasicRowIssue>[],
      );
      if (retainIssue) rowIssues.add(issue);
    }

    for (var rowIndex = 0; rowIndex < input.rows.length; rowIndex++) {
      if (rowIndex % 64 == 0) BasicValidation.checkActive(context);
      for (
        var selectedIndex = 0;
        selectedIndex < positions.length;
        selectedIndex++
      ) {
        final columnIndex = positions[selectedIndex];
        final column = input.columns[columnIndex];
        final value = input.rows[rowIndex][columnIndex];
        if (externallyMarkedCells.contains('$rowIndex:${column.id}')) continue;
        if (value is NullValue && !column.nullable) {
          record(
            BasicRowIssue(
              rowIndex: rowIndex,
              columnId: column.id,
              code: 'non_nullable_null',
            ),
          );
        } else if (value is! NullValue &&
            !BasicValidation.valueMatchesType(
              value,
              BasicValidation.logicalType(column),
            )) {
          record(
            BasicRowIssue(
              rowIndex: rowIndex,
              columnId: column.id,
              code: 'type_mismatch',
            ),
          );
        }
      }
    }
    for (final issue in externalIssues) {
      record(issue);
    }

    final rowIndexes = issuesByRow.keys.toList()..sort();
    final errorRows = <BasicErrorRow>[];
    var errorRowsTruncated = false;
    for (final rowIndex in rowIndexes) {
      if (errorRows.length >= maxErrorRows) {
        errorRowsTruncated = true;
        break;
      }
      errorRows.add(
        BasicErrorRow(
          rowIndex: rowIndex,
          values: input.rows[rowIndex],
          issues: issuesByRow[rowIndex]!,
        ),
      );
    }
    BasicValidation.checkActive(context);
    return BasicErrorDiscoveryReport(
      sampled: input.partial || input.continuation != null,
      sampleRowCount: input.rows.length,
      errorRowCount: rowIndexes.length,
      errorRows: errorRows,
      issues: issues,
      errorReasons: errorReasons,
      errorRowsTruncated: errorRowsTruncated,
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

  static List<BasicRowIssue> _validateInputIssues(
    Iterable<BasicRowIssue> inputIssues,
    QueryBatch input,
    Set<ColumnId> selectedColumns,
  ) {
    final indexes = BasicValidation.columnIndexes(input.columns);
    final output = <BasicRowIssue>[];
    for (final issue in inputIssues) {
      if (issue.rowIndex < 0 ||
          issue.rowIndex >= input.rows.length ||
          !indexes.containsKey(issue.columnId) ||
          !RegExp(r'^[a-z0-9_]{1,64}$').hasMatch(issue.code)) {
        throw const BasicOperatorFailure('invalid_error_side_channel');
      }
      if (selectedColumns.contains(issue.columnId)) output.add(issue);
    }
    return output;
  }

  static void _incrementReason(Map<String, int> reasons, String code) {
    reasons.update(code, (count) => count + 1, ifAbsent: () => 1);
  }
}
