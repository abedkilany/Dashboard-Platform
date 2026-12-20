import 'package:dashboard_contracts/dashboard_contracts.dart';

import '../basic/basic_error_aware_operators.dart';
import '../basic/basic_error_side_channel.dart';
import '../basic/basic_types.dart';
import '../operator_protocol.dart';
import 'structured_transformation_engine.dart';

/// Bridges the shared R2 error-aware result contract to D04's local execution
/// envelope while preserving masked values and their issue side channel.
final class ErrorAwareTransformationAdapter
    implements ErrorAwareTransformationPort, QualityReportTransformationPort {
  const ErrorAwareTransformationAdapter({required this.engine});

  final StructuredTransformationEngine engine;

  /// Resolves output columns from validated input metadata and the stored plan.
  /// Data-dependent output shapes cannot authorize extra columns through this
  /// boundary because the schema pass receives no data rows or issue records.
  Future<List<QueryColumn>?> resolveOutputColumns(
    TransformPlan plan,
    Map<String, List<QueryColumn>> inputColumns,
    OperationContext context,
  ) async {
    final metadataOnly = <String, ErrorAwareResultPage>{
      for (final entry in inputColumns.entries)
        entry.key: ErrorAwareResultPage(
          maskedBatch: QueryBatch(
            columns: entry.value,
            rows: const [],
            partial: false,
          ),
          issues: const [],
        ),
    };
    List<QueryColumn>? columns;
    await for (final result in evaluateErrorAware(
      plan,
      metadataOnly,
      context,
    )) {
      if (columns != null || result is! EngineSuccess<ErrorAwareResultPage>) {
        return null;
      }
      final output = result.value.maskedBatchForErrorAwareProcessing;
      if (!result.value.complete || output.rows.isNotEmpty) return null;
      columns = output.columns;
    }
    return columns;
  }

  @override
  Future<EngineResult<QualityReportResult>> profileErrorAware({
    required ErrorAwareResultPage input,
    required List<ColumnId> columnIds,
    required OperationContext context,
    int? maxDistinctValues,
    int maxIssueRecords = 512,
  }) async {
    try {
      context.checkActive();
      final report = BasicErrorAwareOperators.profile(
        input: (
          batch: input.maskedBatchForErrorAwareProcessing,
          issues: <BasicErrorIssue>[
            for (final issue in input.issues)
              (
                rowIndex: issue.rowIndex,
                columnId: issue.columnId,
                code: issue.code,
              ),
          ],
        ),
        columnIds: columnIds,
        context: context,
        maxDistinctValues: maxDistinctValues,
        maxIssueRecords: maxIssueRecords,
      );
      context.checkActive();
      return EngineResult<QualityReportResult>.success(_qualityResult(report));
    } on BasicOperatorFailure catch (failure) {
      return _qualityFailure('transform.${failure.code}');
    } on OperationCancelled {
      return _qualityFailure('transform.cancelled');
    } on OperationDeadlineExceeded {
      return _qualityFailure('transform.deadlineExceeded');
    } on Object {
      return _qualityFailure('transform.qualityReportUnavailable');
    }
  }

  @override
  Stream<EngineResult<ErrorAwareResultPage>> evaluateErrorAware(
    TransformPlan plan,
    Map<String, ErrorAwareResultPage> declaredInputs,
    OperationContext context,
  ) async* {
    final pages = <String, TransformErrorPage>{};
    for (final entry in declaredInputs.entries) {
      final input = entry.value;
      pages[entry.key] = TransformErrorPage(
        batch: input.maskedBatchForErrorAwareProcessing,
        issues: <TransformCellIssue>[
          for (final issue in input.issues)
            TransformCellIssue(
              rowIndex: issue.rowIndex,
              columnId: issue.columnId,
              code: issue.code,
            ),
        ],
      );
    }
    await for (final result in engine.evaluateStructuredWithErrors(
      plan,
      pages,
      context,
    )) {
      switch (result) {
        case EngineFailed<TransformErrorPage>(:final failure):
          yield EngineResult<ErrorAwareResultPage>.failure(failure);
        case EngineSuccess<TransformErrorPage>(:final value):
          try {
            yield EngineResult<ErrorAwareResultPage>.success(
              ErrorAwareResultPage(
                maskedBatch: value.batch,
                issues: <ResultCellIssue>[
                  for (final issue in value.issues)
                    ResultCellIssue(
                      rowIndex: issue.rowIndex,
                      columnId: issue.columnId,
                      code: issue.code,
                    ),
                ],
              ),
            );
          } on ArgumentError {
            yield EngineResult<ErrorAwareResultPage>.failure(
              EngineFailure(
                code: 'transform.errorPageInvalid',
                message: 'Transformation could not preserve its error page.',
              ),
            );
          }
      }
    }
  }

  QualityReportResult _qualityResult(BasicQualityReport report) =>
      QualityReportResult(
        sampled: report.sampled,
        observedRowCount: report.rowCount,
        columns: <QualityColumnReport>[
          for (final column in report.columns)
            QualityColumnReport(
              columnId: column.columnId,
              rowCount: column.rowCount,
              nullCount: column.nullCount,
              distinctCount: column.distinctCount,
              errorCount: column.errorCount,
              validCount: column.validCount,
              errorReasons: column.errorReasons,
              minimum: column.minimum,
              maximum: column.maximum,
              average: column.average,
            ),
        ],
        issues: <QualityReportIssue>[
          for (final issue in report.issues)
            QualityReportIssue(
              rowIndex: issue.rowIndex,
              columnId: issue.columnId,
              code: issue.code,
            ),
        ],
        errorReasons: report.errorReasons,
        issuesTruncated: report.issuesTruncated,
      );

  EngineResult<QualityReportResult> _qualityFailure(String code) =>
      EngineResult<QualityReportResult>.failure(
        EngineFailure(
          code: code,
          message: 'Data quality analysis could not be completed.',
        ),
      );
}
