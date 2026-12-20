import 'package:dashboard_contracts/dashboard_contracts.dart';

import 'advanced_budget_support.dart';

typedef AdvancedCellIssue = ({int rowIndex, String columnId, String code});
typedef AdvancedErrorPage = ({
  QueryBatch batch,
  List<AdvancedCellIssue> issues,
});

abstract final class AdvancedErrorPageSupport {
  static const int maxIssuesPerPage = 4096;
  static const Set<String> _issueCodes = <String>{
    'conversion.invalid',
    'conversion.overflow',
    'operator.domain',
    'operator.error',
  };

  static String? invalidReason(
    AdvancedErrorPage page,
    OperationContext context,
  ) {
    final batch = page.batch;
    if (page.issues.length > maxIssuesPerPage)
      return 'transform.error_issue_limit';
    if (batch.rows.length >
            AdvancedBudgetSupport.effectiveMaxRows(context, null) ||
        AdvancedBudgetSupport.estimateBytes(batch) >
            AdvancedBudgetSupport.effectiveMaxBytes(context)) {
      return 'transform.error_page_budget';
    }
    final columnIndexes = <String, int>{
      for (var index = 0; index < batch.columns.length; index++)
        batch.columns[index].id: index,
    };
    if (columnIndexes.length != batch.columns.length) {
      return 'transform.error_page_schema';
    }
    for (final row in batch.rows) {
      if (row.length != batch.columns.length)
        return 'transform.error_page_schema';
    }
    final coordinates = <(int, String)>{};
    for (final issue in page.issues) {
      final columnIndex = columnIndexes[issue.columnId];
      if (issue.rowIndex < 0 ||
          issue.rowIndex >= batch.rows.length ||
          columnIndex == null ||
          !_issueCodes.contains(issue.code) ||
          !coordinates.add((issue.rowIndex, issue.columnId))) {
        return 'transform.error_page_invalid_issue';
      }
      if (batch.rows[issue.rowIndex][columnIndex] is! NullValue) {
        return 'transform.error_page_unmasked_cell';
      }
    }
    return null;
  }

  static EngineResult<AdvancedErrorPage> failure(String code) =>
      EngineResult<AdvancedErrorPage>.failure(
        EngineFailure(code: code, message: _safeMessage(code)),
      );

  static EngineResult<AdvancedErrorPage> fromResult(
    EngineResult<QueryBatch> result, {
    List<AdvancedCellIssue> issues = const <AdvancedCellIssue>[],
  }) => switch (result) {
    EngineSuccess<QueryBatch>(:final value) =>
      EngineResult<AdvancedErrorPage>.success((
        batch: _immutable(value),
        issues: List.unmodifiable(issues),
      )),
    EngineFailed<QueryBatch>(:final failure) =>
      EngineResult<AdvancedErrorPage>.failure(failure),
  };

  static QueryBatch widenIssueColumns(
    AdvancedErrorPage page, {
    Set<String>? issueColumns,
  }) {
    final columns =
        issueColumns ?? page.issues.map((issue) => issue.columnId).toSet();
    return QueryBatch(
      columns: <QueryColumn>[
        for (final column in page.batch.columns)
          QueryColumn(
            id: column.id,
            name: column.name,
            logicalType: column.logicalType,
            nullable: column.nullable || columns.contains(column.id),
          ),
      ],
      rows: page.batch.rows,
      continuation: page.batch.continuation,
      partial: page.batch.partial,
      warnings: page.batch.warnings,
    );
  }

  static List<AdvancedCellIssue>? retainIssuesInOutput(
    List<AdvancedCellIssue> issues,
    QueryBatch output,
  ) {
    final outputColumns = output.columns.map((column) => column.id).toSet();
    final retained = <AdvancedCellIssue>[
      for (final issue in issues)
        if (outputColumns.contains(issue.columnId)) issue,
    ];
    if (retained.length > maxIssuesPerPage) return null;
    return List<AdvancedCellIssue>.unmodifiable(retained);
  }

  static AdvancedErrorPage maskIssues(
    QueryBatch batch,
    List<AdvancedCellIssue> issues,
  ) {
    final columns = <String, int>{
      for (var index = 0; index < batch.columns.length; index++)
        batch.columns[index].id: index,
    };
    final rows = <List<TypedValue>>[
      for (final row in batch.rows) List<TypedValue>.of(row),
    ];
    for (final issue in issues) {
      final columnIndex = columns[issue.columnId];
      if (issue.rowIndex < 0 ||
          issue.rowIndex >= rows.length ||
          columnIndex == null) {
        throw const AdvancedErrorPageProblem('transform.error_issue_mapping');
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
      issues: List<AdvancedCellIssue>.unmodifiable(issues),
    );
  }

  static AdvancedErrorPage normalize(
    QueryBatch batch,
    List<AdvancedCellIssue> issues,
  ) {
    if (issues.length > maxIssuesPerPage) {
      throw const AdvancedErrorPageProblem('transform.error_issue_limit');
    }
    final result = maskIssues(batch, issues);
    final duplicate = <(int, String)>{};
    for (final issue in result.issues) {
      if (!duplicate.add((issue.rowIndex, issue.columnId))) {
        throw const AdvancedErrorPageProblem('transform.error_issue_mapping');
      }
    }
    return result;
  }

  static QueryBatch _immutable(QueryBatch batch) => QueryBatch(
    columns: batch.columns,
    rows: batch.rows,
    continuation: batch.continuation,
    partial: batch.partial,
    warnings: batch.warnings,
  );

  static String _safeMessage(String code) => switch (code) {
    'transform.error_issue_limit' => 'Transformation issue limit exceeded.',
    'transform.error_page_budget' =>
      'Transformation error page exceeds its budget.',
    'transform.error_page_schema' =>
      'Transformation error page schema is invalid.',
    'transform.error_page_invalid_issue' =>
      'Transformation error issue is invalid.',
    'transform.error_page_unmasked_cell' =>
      'Transformation error cell is not masked.',
    'transform.error_issue_mapping' =>
      'Transformation error could not be mapped safely.',
    'transform.error_side_channel_required' =>
      'Transformation requires an error-aware operator path.',
    'transform.operator_invalid_args' =>
      'Transformation arguments are invalid.',
    'transform.operator_unsupported' =>
      'Transformation operator is unsupported.',
    _ => 'Transformation could not preserve its error details.',
  };
}

final class AdvancedErrorPageProblem implements Exception {
  const AdvancedErrorPageProblem(this.code);
  final String code;
}
