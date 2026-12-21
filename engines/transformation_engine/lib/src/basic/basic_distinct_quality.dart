import 'dart:convert';

import 'package:dashboard_contracts/dashboard_contracts.dart';

import 'basic_error_side_channel.dart';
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
      var validCount = 0;
      final numeric = <TypedValue>[];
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
        validCount++;
        if (value is IntegerValue || value is DecimalValue) numeric.add(value);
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
      final extrema = _numericExtrema(numeric);
      qualities.add(
        BasicColumnQuality(
          columnId: column.id,
          rowCount: input.rows.length,
          nullCount: nullCount,
          distinctCount: distinct.length,
          errorCount: errorCount,
          validCount: validCount,
          errorReasons: errorReasons,
          minimum: extrema.$1,
          maximum: extrema.$2,
          average: _numericAverage(numeric),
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

  static (TypedValue?, TypedValue?) _numericExtrema(List<TypedValue> values) {
    if (values.isEmpty) return (null, null);
    var minimum = values.first;
    var maximum = values.first;
    for (final value in values.skip(1)) {
      if (_compareNumeric(value, minimum) < 0) minimum = value;
      if (_compareNumeric(value, maximum) > 0) maximum = value;
    }
    return (minimum, maximum);
  }

  static int _compareNumeric(TypedValue left, TypedValue right) {
    final a = _decimalParts(left);
    final b = _decimalParts(right);
    final scale = a.$2 > b.$2 ? a.$2 : b.$2;
    final x = a.$1 * BigInt.from(10).pow(scale - a.$2);
    final y = b.$1 * BigInt.from(10).pow(scale - b.$2);
    return x.compareTo(y);
  }

  /// Mean is computed exactly, then rounded to 18 fractional places using
  /// round-half-even. This fixed policy is stable across platforms.
  static DecimalValue? _numericAverage(List<TypedValue> values) {
    if (values.isEmpty) return null;
    final parts = values.map(_decimalParts).toList(growable: false);
    final scale = parts.fold<int>(0, (s, p) => p.$2 > s ? p.$2 : s);
    final sum = parts.fold<BigInt>(
      BigInt.zero,
      (total, part) => total + part.$1 * BigInt.from(10).pow(scale - part.$2),
    );
    const outputScale = 18;
    final numerator = sum * BigInt.from(10).pow(outputScale);
    final denominator = BigInt.from(values.length) * BigInt.from(10).pow(scale);
    var quotient = numerator ~/ denominator;
    final remainder = numerator.remainder(denominator).abs();
    final comparison = (remainder * BigInt.from(2)).compareTo(denominator);
    if (comparison > 0 || (comparison == 0 && quotient.abs().isOdd)) {
      quotient += sum.isNegative ? -BigInt.one : BigInt.one;
    }
    final negative = quotient.isNegative;
    final digits = quotient.abs().toString().padLeft(outputScale + 1, '0');
    final whole = digits.substring(0, digits.length - outputScale);
    final fraction = digits
        .substring(digits.length - outputScale)
        .replaceFirst(RegExp(r'0+$'), '');
    final text =
        '${negative ? '-' : ''}$whole${fraction.isEmpty ? '' : '.$fraction'}';
    return DecimalValue(text);
  }

  static (BigInt, int) _decimalParts(TypedValue value) {
    if (value is IntegerValue) return (BigInt.from(value.value), 0);
    final raw = (value as DecimalValue).value;
    final match = RegExp(r'^(-?)(\d+)(?:\.(\d+))?$').firstMatch(raw);
    if (match == null) throw const BasicOperatorFailure('invalid_decimal');
    final fraction = match.group(3) ?? '';
    final digits = '${match.group(2)}$fraction';
    final signed = BigInt.parse('${match.group(1)}$digits');
    return (signed, fraction.length);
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
    int maxIssueRecords = BasicErrorSideChannel.maxIssuesPerPage,
    int maxErrorRows = BasicErrorSideChannel.maxIssuesPerPage,
  }) {
    if (maxIssueRecords < 0 ||
        maxIssueRecords > BasicErrorSideChannel.maxIssuesPerPage ||
        maxErrorRows < 0 ||
        maxErrorRows > BasicErrorSideChannel.maxIssuesPerPage) {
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
    _positions(selectedIds, indexes);
    final externalIssues = _validateInputIssues(
      inputErrorIssues,
      input,
      input.columns.map((column) => column.id).toSet(),
    );
    final issuesByRow = <int, List<BasicRowIssue>>{};
    final externallyMarkedCells = <String>{
      for (final issue in externalIssues) '${issue.rowIndex}:${issue.columnId}',
    };
    final issueKeys = <String>{};

    void record(BasicRowIssue issue) {
      if (!issueKeys.add('${issue.rowIndex}:${issue.columnId}:${issue.code}')) {
        return;
      }
      if (issueKeys.length > maxIssueRecords) {
        throw const BasicOperatorFailure('error_side_channel_limit_exceeded');
      }
      final rowIssues = issuesByRow.putIfAbsent(
        issue.rowIndex,
        () => <BasicRowIssue>[],
      );
      rowIssues.add(issue);
    }

    for (var rowIndex = 0; rowIndex < input.rows.length; rowIndex++) {
      if (rowIndex % 64 == 0) BasicValidation.checkActive(context);
      for (
        var columnIndex = 0;
        columnIndex < input.columns.length;
        columnIndex++
      ) {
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

    final selectedColumns = selectedIds.toSet();
    final rowIndexes =
        issuesByRow.entries
            .where(
              (entry) => entry.value.any(
                (issue) => selectedColumns.contains(issue.columnId),
              ),
            )
            .map((entry) => entry.key)
            .toList()
          ..sort();
    if (rowIndexes.length > maxErrorRows) {
      throw const BasicOperatorFailure('error_row_limit_exceeded');
    }
    final issues = <BasicRowIssue>[
      for (final rowIndex in rowIndexes) ...issuesByRow[rowIndex]!,
    ];
    if (issues.length > maxIssueRecords) {
      throw const BasicOperatorFailure('error_side_channel_limit_exceeded');
    }
    final errorReasons = <String, int>{};
    for (final issue in issues) {
      _incrementReason(errorReasons, issue.code);
    }
    final errorRows = <BasicErrorRow>[];
    for (final rowIndex in rowIndexes) {
      final rowValues = List<TypedValue>.of(input.rows[rowIndex]);
      final rowIssues = issuesByRow[rowIndex]!;
      for (final issue in rowIssues) {
        rowValues[indexes[issue.columnId]!] = const NullValue();
      }
      errorRows.add(
        BasicErrorRow(rowIndex: rowIndex, values: rowValues, issues: rowIssues),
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
    final boundedIssues = inputIssues
        .take(BasicErrorSideChannel.maxIssuesPerPage + 1)
        .toList(growable: false);
    if (boundedIssues.length > BasicErrorSideChannel.maxIssuesPerPage) {
      throw const BasicOperatorFailure('error_side_channel_limit_exceeded');
    }
    final coordinates = <String>{};
    for (final issue in boundedIssues) {
      if (issue.rowIndex < 0 ||
          issue.rowIndex >= input.rows.length ||
          !indexes.containsKey(issue.columnId) ||
          !RegExp(r'^[a-z0-9_]{1,64}$').hasMatch(issue.code) ||
          !coordinates.add('${issue.rowIndex}:${issue.columnId}')) {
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
