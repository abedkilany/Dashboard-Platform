// Authored Part A sources only; do not execute until Part B is authorized.
import 'package:dashboard_contracts/dashboard_contracts.dart';
import 'package:dashboard_transformation_engine/src/pipeline/error_aware_transformation_adapter.dart';
import 'package:dashboard_transformation_engine/src/pipeline/structured_transformation_engine.dart';
import 'package:test/test.dart';

void main() {
  test(
    'F033 returns typed sampled counts and redacted issue evidence',
    () async {
      final adapter = ErrorAwareTransformationAdapter(
        engine: StructuredTransformationEngine.withDefaultHandlers(),
      );
      final input = ErrorAwareResultPage(
        maskedBatch: QueryBatch(
          columns: const <QueryColumn>[
            QueryColumn(id: 'amount', name: 'Amount', logicalType: 'integer'),
          ],
          rows: const <List<TypedValue>>[
            <TypedValue>[IntegerValue(4)],
            <TypedValue>[NullValue()],
          ],
          partial: true,
        ),
        issues: const <ResultCellIssue>[
          ResultCellIssue(
            rowIndex: 1,
            columnId: 'amount',
            code: 'conversion.invalid',
          ),
        ],
      );

      final result = await adapter.profileErrorAware(
        input: input,
        columnIds: const <ColumnId>['amount'],
        context: _context(),
      );

      expect(result, isA<EngineSuccess<QualityReportResult>>());
      final report = (result as EngineSuccess<QualityReportResult>).value;
      expect(report.sampled, isTrue);
      expect(report.observedRowCount, 2);
      expect(report.columns.single.errorCount, 1);
      expect(report.errorReasons['conversion_invalid_value'], 1);
      expect(report.issues.single.code, 'conversion_invalid_value');
    },
  );

  test(
    'F033 preserves a complete 256 row D03 page and issue offsets',
    () async {
      final input = ErrorAwareResultPage(
        maskedBatch: QueryBatch(
          partial: false,
          columns: const [
            QueryColumn(
              id: 'amount',
              name: 'Amount',
              logicalType: 'text',
              nullable: true,
            ),
          ],
          rows: List<List<TypedValue>>.generate(
            256,
            (index) => [index == 255 ? const NullValue() : TextValue('$index')],
          ),
        ),
        issues: const [
          ResultCellIssue(
            rowIndex: 255,
            columnId: 'amount',
            code: 'conversion.invalid',
          ),
        ],
      );
      final result =
          await ErrorAwareTransformationAdapter(
            engine: StructuredTransformationEngine.withDefaultHandlers(),
          ).profileErrorAware(
            input: input,
            columnIds: const ['amount'],
            context: _context(),
          );

      expect(result, isA<EngineSuccess<QualityReportResult>>());
      final report = (result as EngineSuccess<QualityReportResult>).value;
      expect(report.sampled, isFalse);
      expect(report.observedRowCount, 256);
      expect(report.issues.single.rowIndex, 255);
    },
  );

  test('quality report rejects counts that exceed observed coverage', () {
    expect(
      () => QualityColumnReport(
        columnId: 'amount',
        rowCount: 1,
        nullCount: 0,
        distinctCount: 2,
        errorCount: 0,
        validCount: 1,
        errorReasons: const <String, int>{},
      ),
      throwsArgumentError,
    );
  });
}

OperationContext _context() => OperationContext(
  correlationId: 'f033-quality-contract',
  cancellation: CancellationToken(),
  deadline: DateTime.now().toUtc().add(const Duration(minutes: 1)),
  budget: const ExecutionBudget(
    maxRows: 1000,
    maxBytes: 16_384,
    timeout: Duration(seconds: 1),
    maxConcurrency: 1,
  ),
);
