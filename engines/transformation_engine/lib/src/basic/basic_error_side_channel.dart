import 'package:dashboard_contracts/dashboard_contracts.dart';

import 'basic_types.dart';
import 'basic_validation.dart';

/// Structural stage-local shape used by the W3 `TransformErrorPage` adapter.
/// This file deliberately does not import W3's private protocol implementation.
typedef BasicErrorIssue = ({int rowIndex, String columnId, String code});
typedef BasicErrorPage = ({QueryBatch batch, List<BasicErrorIssue> issues});

/// Validates, masks, converts and remaps ephemeral cell-error metadata.
abstract final class BasicErrorSideChannel {
  static const int maxIssuesPerPage = 4096;
  static const Set<String> safeCodes = <String>{
    'conversion.invalid',
    'conversion.overflow',
    'operator.domain',
    'operator.error',
  };

  /// Converts safe legacy issues and masks their cells before the batch flows.
  static BasicErrorPage fromBasicIssues(
    QueryBatch batch,
    Iterable<BasicRowIssue> issues, {
    required OperationContext context,
  }) {
    BasicValidation.checkInput(batch, context);
    final sourceIssues = issues
        .take(maxIssuesPerPage + 1)
        .toList(growable: false);
    if (sourceIssues.length > maxIssuesPerPage) {
      throw const BasicOperatorFailure('error_side_channel_limit_exceeded');
    }
    final converted = <BasicErrorIssue>[
      for (final issue in sourceIssues)
        (
          rowIndex: issue.rowIndex,
          columnId: issue.columnId,
          code: issue.toTransformErrorCode(),
        ),
    ];
    return _mask(batch, converted);
  }

  /// Validates an already-masked page and returns an immutable issue list.
  static BasicErrorPage validate(BasicErrorPage page) {
    if (page.issues.length > maxIssuesPerPage) {
      throw const BasicOperatorFailure('error_side_channel_limit_exceeded');
    }
    final columnIndexes = BasicValidation.columnIndexes(page.batch.columns);
    final coordinates = <String>{};
    for (final issue in page.issues) {
      if (issue.rowIndex < 0 ||
          issue.rowIndex >= page.batch.rows.length ||
          !columnIndexes.containsKey(issue.columnId) ||
          !safeCodes.contains(issue.code) ||
          !coordinates.add('${issue.rowIndex}:${issue.columnId}')) {
        throw const BasicOperatorFailure('invalid_error_side_channel');
      }
      final value =
          page.batch.rows[issue.rowIndex][columnIndexes[issue.columnId]!];
      if (value is! NullValue) {
        throw const BasicOperatorFailure('unmasked_error_cell');
      }
    }
    return (
      batch: page.batch,
      issues: List<BasicErrorIssue>.unmodifiable(page.issues),
    );
  }

  /// Classifies schema-invalid cells into the side channel before an operator
  /// can publish a raw success page. Existing issue markers take precedence.
  static BasicErrorPage normalize(
    BasicErrorPage page,
    OperationContext context,
  ) {
    final safePage = validate(page);
    BasicValidation.checkInput(safePage.batch, context);
    final issues = <BasicRowIssue>[...toBasicIssues(safePage)];
    final markedCoordinates = <String>{
      for (final issue in safePage.issues)
        '${issue.rowIndex}:${issue.columnId}',
    };
    for (var rowIndex = 0; rowIndex < safePage.batch.rows.length; rowIndex++) {
      if (rowIndex % 64 == 0) BasicValidation.checkActive(context);
      for (
        var columnIndex = 0;
        columnIndex < safePage.batch.columns.length;
        columnIndex++
      ) {
        final column = safePage.batch.columns[columnIndex];
        final coordinate = '$rowIndex:${column.id}';
        if (markedCoordinates.contains(coordinate)) continue;
        final value = safePage.batch.rows[rowIndex][columnIndex];
        final code = switch (value) {
          NullValue() when !column.nullable => 'non_nullable_null',
          NullValue() => null,
          _
              when !BasicValidation.valueMatchesType(
                value,
                BasicValidation.logicalType(column),
              ) =>
            'type_mismatch',
          _ => null,
        };
        if (code != null) {
          if (issues.length >= maxIssuesPerPage) {
            throw const BasicOperatorFailure(
              'error_side_channel_limit_exceeded',
            );
          }
          markedCoordinates.add(coordinate);
          issues.add(
            BasicRowIssue(rowIndex: rowIndex, columnId: column.id, code: code),
          );
        }
      }
    }
    BasicValidation.checkActive(context);
    return fromBasicIssues(safePage.batch, issues, context: context);
  }

  /// Converts the W3 structural issue tuples back to W1's safe issue type.
  static List<BasicRowIssue> toBasicIssues(BasicErrorPage page) {
    final safePage = validate(page);
    return List<BasicRowIssue>.unmodifiable(<BasicRowIssue>[
      for (final issue in safePage.issues)
        BasicRowIssue(
          rowIndex: issue.rowIndex,
          columnId: issue.columnId,
          code: switch (issue.code) {
            'conversion.invalid' => 'conversion_invalid_value',
            'conversion.overflow' => 'conversion_precision_overflow',
            'operator.domain' => 'operator_domain',
            _ => 'operator_error',
          },
        ),
    ]);
  }

  /// Applies the exact output-to-input row mapping from filter/sort operators.
  static BasicErrorPage remapRows(
    BasicErrorPage input,
    QueryBatch output,
    List<int> outputToInputRows,
  ) {
    final safeInput = validate(input);
    if (output.rows.length != outputToInputRows.length) {
      throw const BasicOperatorFailure('invalid_error_remap');
    }
    final seen = <int>{};
    for (final rowIndex in outputToInputRows) {
      if (rowIndex < 0 ||
          rowIndex >= safeInput.batch.rows.length ||
          !seen.add(rowIndex)) {
        throw const BasicOperatorFailure('invalid_error_remap');
      }
    }
    final rowIndexes = <int, int>{
      for (
        var outputIndex = 0;
        outputIndex < outputToInputRows.length;
        outputIndex++
      )
        outputToInputRows[outputIndex]: outputIndex,
    };
    return _mask(output, <BasicErrorIssue>[
      for (final issue in safeInput.issues)
        if (rowIndexes.containsKey(issue.rowIndex))
          (
            rowIndex: rowIndexes[issue.rowIndex]!,
            columnId: issue.columnId,
            code: issue.code,
          ),
    ]);
  }

  /// Carries issues through stable-ID projection/rename and drops only errors
  /// in columns explicitly removed by the projection.
  static BasicErrorPage remapColumns(
    BasicErrorPage input,
    QueryBatch output,
    List<ColumnId> outputColumnIds,
  ) {
    final safeInput = validate(input);
    if (output.rows.length != safeInput.batch.rows.length ||
        output.columns.map((column) => column.id).join('\u0000') !=
            outputColumnIds.join('\u0000')) {
      throw const BasicOperatorFailure('invalid_error_remap');
    }
    final selected = outputColumnIds.toSet();
    return _mask(
      output,
      safeInput.issues.where((issue) => selected.contains(issue.columnId)),
    );
  }

  /// Builds a page, replacing each issue-bearing cell with a null placeholder.
  static BasicErrorPage _mask(
    QueryBatch batch,
    Iterable<BasicErrorIssue> issues,
  ) {
    final bounded = issues.take(maxIssuesPerPage + 1).toList(growable: false);
    if (bounded.length > maxIssuesPerPage) {
      throw const BasicOperatorFailure('error_side_channel_limit_exceeded');
    }
    final safeIssues = List<BasicErrorIssue>.unmodifiable(bounded);
    final columnIndexes = BasicValidation.columnIndexes(batch.columns);
    final coordinates = <String>{};
    final rows = <List<TypedValue>>[
      for (final row in batch.rows) List<TypedValue>.of(row),
    ];
    for (final issue in safeIssues) {
      final columnIndex = columnIndexes[issue.columnId];
      if (issue.rowIndex < 0 ||
          issue.rowIndex >= rows.length ||
          columnIndex == null ||
          !safeCodes.contains(issue.code) ||
          !coordinates.add('${issue.rowIndex}:${issue.columnId}')) {
        throw const BasicOperatorFailure('invalid_error_side_channel');
      }
      rows[issue.rowIndex][columnIndex] = const NullValue();
    }
    return (
      batch: QueryBatch(
        columns: batch.columns,
        rows: rows,
        continuation: batch.continuation,
        partial: batch.partial,
        warnings: batch.warnings,
      ),
      issues: safeIssues,
    );
  }
}

extension BasicRowIssueTransformCode on BasicRowIssue {
  /// Maps W1-local diagnostics to the B05 closed, value-free code set.
  String toTransformErrorCode() => switch (code) {
    'conversion_invalid_value' || 'conversion.invalid' => 'conversion.invalid',
    'conversion_precision_overflow' ||
    'conversion.overflow' => 'conversion.overflow',
    'type_mismatch' => 'conversion.invalid',
    'non_nullable_null' ||
    'operator.domain' ||
    'operator_domain' => 'operator.domain',
    'operator.error' || 'operator_error' => 'operator.error',
    _ => 'operator.error',
  };
}
