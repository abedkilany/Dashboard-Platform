import 'package:dashboard_transformation_engine/transformation_engine.dart';

MQueryEvaluator profileEvaluator({MTableOperatorResolver? resolver}) =>
    MQueryEvaluator(
      validateInput: (input, context) =>
          EngineResult<QueryBatch>.success(input),
      resolveTableCall:
          resolver ??
          (call, context) {
            throw StateError('Unexpected M table resolver call.');
          },
    );

ErrorAwareResultPage profileErrorPage() => ErrorAwareResultPage(
  maskedBatch: QueryBatch(
    columns: const [
      QueryColumn(
        id: 'amount-id',
        name: 'amount',
        logicalType: 'integer',
        nullable: true,
      ),
      QueryColumn(
        id: 'name-id',
        name: 'name',
        logicalType: 'text',
        nullable: true,
      ),
    ],
    rows: const [
      [IntegerValue(4), NullValue()],
    ],
    partial: false,
  ),
  issues: const [],
);

QualityReportResult profileQualityResult() => QualityReportResult(
  sampled: false,
  observedRowCount: 1,
  columns: [
    QualityColumnReport(
      columnId: 'name-id',
      rowCount: 1,
      nullCount: 1,
      distinctCount: 1,
      errorCount: 0,
      validCount: 0,
      errorReasons: const {},
    ),
    QualityColumnReport(
      columnId: 'amount-id',
      rowCount: 1,
      nullCount: 0,
      distinctCount: 1,
      errorCount: 0,
      validCount: 1,
      errorReasons: const {},
    ),
  ],
  issues: const [],
  errorReasons: const {},
  issuesTruncated: false,
);

OperationContext profileContext({CancellationToken? cancellation}) =>
    OperationContext(
      correlationId: 'm-profile-test',
      cancellation: cancellation ?? CancellationToken(),
      deadline: DateTime.utc(2030),
      budget: const ExecutionBudget(
        maxRows: 100,
        maxBytes: 4096,
        timeout: Duration(seconds: 10),
        maxConcurrency: 1,
      ),
    );

final class RecordingQualityPort implements QualityReportTransformationPort {
  RecordingQualityPort(this.value)
    : result = EngineResult<QualityReportResult>.success(value);

  RecordingQualityPort.failure(EngineFailure failure)
    : value = profileQualityResult(),
      result = EngineResult<QualityReportResult>.failure(failure);

  final QualityReportResult value;
  final EngineResult<QualityReportResult> result;
  int calls = 0;
  ErrorAwareResultPage? input;
  List<ColumnId> columnIds = const [];

  @override
  Future<EngineResult<QualityReportResult>> profileErrorAware({
    required ErrorAwareResultPage input,
    required List<ColumnId> columnIds,
    required OperationContext context,
    int? maxDistinctValues,
    int maxIssueRecords = 512,
  }) async {
    calls++;
    this.input = input;
    this.columnIds = List.unmodifiable(columnIds);
    return result;
  }
}
