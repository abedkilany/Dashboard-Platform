import 'package:dashboard_contracts/dashboard_contracts.dart';
import 'package:dashboard_transformation_engine/transformation_engine.dart';
import 'package:dashboard_transformation_engine/src/operator_protocol.dart';
import 'package:test/test.dart';

void main() {
  group('M typed Table.Profile evaluation', () {
    test('returns the port QualityReportResult for bounded columns in M order', () async {
      final parsed = MParser().parse(
        'let Input = Source, Stats = Table.Profile(Input, null, {"name", "amount"}) in Stats',
      );
      final input = _errorPage();
      final port = _RecordingQualityPort(_qualityResult());
      final result = await _evaluator().evaluateProfile(
        query: parsed.query!,
        authorizedInput: input,
        qualityReportPort: port,
        context: _context(),
      );

      expect(parsed.isSuccess, isTrue);
      expect(result.isSuccess, isTrue);
      expect(result.isQualityReportSuccess, isTrue);
      expect(result.qualityReport, same(port.value));
      expect(port.calls, 1);
      expect(identical(port.input, input), isTrue);
      expect(port.columnIds, ['name-id', 'amount-id']);
    });

    test('rejects additional aggregates before invoking the typed port', () async {
      const source =
          'let Stats = Table.Profile(Source, {"sum"}, {"amount"}) in Stats';
      final parsed = MParser().parse(source);
      final port = _RecordingQualityPort(_qualityResult());
      final result = await _evaluator().evaluateProfile(
        query: parsed.query!,
        authorizedInput: _errorPage(),
        qualityReportPort: port,
        context: _context(),
      );

      expect(parsed.isSuccess, isTrue);
      expect(result.isSuccess, isFalse);
      expect(result.diagnostic!.code,
          'runtime.profileAdditionalAggregatesUnsupported');
      expect(result.diagnostic!.span.startOffset,
          source.indexOf('{"sum"}'));
      expect(port.calls, 0);
    });

    test('requires bounded unique known columns and a terminal profile call', () async {
      for (final source in [
        'let Stats = Table.Profile(Source) in Stats',
        'let Stats = Table.Profile(Source, null, {}) in Stats',
        'let Stats = Table.Profile(Source, null, {"missing"}) in Stats',
        'let Stats = Table.Profile(Source, null, {"amount", "amount"}) in Stats',
        'let Stats = Table.Profile(Source, null, {"amount"}), Next = Source in Stats',
      ]) {
        final parsed = MParser().parse(source);
        final port = _RecordingQualityPort(_qualityResult());
        final result = await _evaluator().evaluateProfile(
          query: parsed.query!,
          authorizedInput: _errorPage(),
          qualityReportPort: port,
          context: _context(),
        );

        expect(parsed.isSuccess, isTrue, reason: source);
        expect(result.isSuccess, isFalse, reason: source);
        expect(result.diagnostic!.span.startOffset, greaterThan(0));
        expect(port.calls, 0, reason: source);
      }
    });

    test('keeps port failure typed and source-located', () async {
      const source =
          'let Stats = Table.Profile(Source, null, {"amount"}) in Stats';
      final parsed = MParser().parse(source);
      final port = _RecordingQualityPort.failure(
        const EngineFailure(
          code: 'transform.budgetExceeded',
          message: 'The budget was exceeded.',
        ),
      );
      final result = await _evaluator().evaluateProfile(
        query: parsed.query!,
        authorizedInput: _errorPage(),
        qualityReportPort: port,
        context: _context(),
      );

      expect(result.isSuccess, isFalse);
      expect(result.diagnostic!.code, 'transform.budgetExceeded');
      expect(result.diagnostic!.span.startOffset,
          source.indexOf('Table.Profile'));
      expect(port.calls, 1);
    });
  });
}

MQueryEvaluator _evaluator() => MQueryEvaluator(
  validateInput: (input, context) => EngineResult<QueryBatch>.success(input),
  resolveTableCall: (call, context) {
    throw StateError('The typed Profile path must not resolve QueryBatch calls.');
  },
);

ErrorAwareResultPage _errorPage() => ErrorAwareResultPage(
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
  ),
  issues: const [],
);

QualityReportResult _qualityResult() => QualityReportResult(
  sampled: false,
  observedRowCount: 1,
  columns: [
    QualityColumnReport(
      columnId: 'name-id',
      rowCount: 1,
      nullCount: 1,
      distinctCount: 1,
      errorCount: 0,
      errorReasons: const {},
    ),
    QualityColumnReport(
      columnId: 'amount-id',
      rowCount: 1,
      nullCount: 0,
      distinctCount: 1,
      errorCount: 0,
      errorReasons: const {},
    ),
  ],
  issues: const [],
  errorReasons: const {},
  issuesTruncated: false,
);

OperationContext _context() => OperationContext(
  correlationId: 'm-profile-test',
  cancellation: CancellationToken(),
  deadline: DateTime.utc(2030),
  budget: const ExecutionBudget(
    maxRows: 100,
    maxBytes: 4096,
    timeout: Duration(seconds: 10),
    maxConcurrency: 1,
  ),
);

final class _RecordingQualityPort implements QualityReportTransformationPort {
  _RecordingQualityPort(this.value)
    : result = EngineResult<QualityReportResult>.success(value);

  _RecordingQualityPort.failure(EngineFailure failure)
    : value = _qualityResult(),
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
