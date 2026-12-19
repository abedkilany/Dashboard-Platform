import 'package:dashboard_contracts/dashboard_contracts.dart';
import 'package:dashboard_transformation_engine/src/pipeline/error_aware_transformation_adapter.dart';
import 'package:dashboard_transformation_engine/src/pipeline/structured_transformation_engine.dart';
import 'package:test/test.dart';

import 'support.dart';

void main() {
  test('F033 returns a typed report with explicit full and sampled scope', () async {
    final operation = ErrorAwareTransformationAdapter(
      engine: StructuredTransformationEngine.withDefaultHandlers(),
    );

    final full = await operation.profileErrorAware(
      input: ErrorAwareResultPage(
        maskedBatch: QueryBatch(
          columns: const <QueryColumn>[
            QueryColumn(id: 'n', name: 'N', logicalType: 'integer'),
          ],
          rows: const <List<TypedValue>>[
            <TypedValue>[IntegerValue(0)],
            <TypedValue>[NullValue()],
          ],
        ),
        issues: const <ResultCellIssue>[],
      ),
      columnIds: const <String>['n'],
      context: context(),
    );
    expect(full, isA<EngineSuccess<QualityReportResult>>());
    final fullReport = (full as EngineSuccess<QualityReportResult>).value;
    expect(fullReport.sampled, isFalse);
    expect(fullReport.observedRowCount, 2);
    expect(fullReport.columns.single.nullCount, 1);
    expect(fullReport.columns.single.distinctCount, 1);

    final sample = await operation.profileErrorAware(
      input: ErrorAwareResultPage(
        maskedBatch: QueryBatch(
          columns: const <QueryColumn>[
            QueryColumn(id: 'n', name: 'N', logicalType: 'integer'),
          ],
          rows: const <List<TypedValue>>[
            <TypedValue>[IntegerValue(2)],
          ],
          continuation: 'more-pages',
        ),
        issues: const <ResultCellIssue>[],
      ),
      columnIds: const <String>['n'],
      context: context(),
    );
    expect(sample, isA<EngineSuccess<QualityReportResult>>());
    expect((sample as EngineSuccess<QualityReportResult>).value.sampled, isTrue);
  });

  test('F033 returns a typed failure for a missing profile column', () async {
    final operation = ErrorAwareTransformationAdapter(
      engine: StructuredTransformationEngine.withDefaultHandlers(),
    );
    final result = await operation.profileErrorAware(
      input: ErrorAwareResultPage(
        maskedBatch: QueryBatch(
          columns: const <QueryColumn>[
            QueryColumn(id: 'n', name: 'N', logicalType: 'integer'),
          ],
          rows: const <List<TypedValue>>[
            <TypedValue>[IntegerValue(1)],
          ],
        ),
        issues: const <ResultCellIssue>[],
      ),
      columnIds: const <String>['missing'],
      context: context(),
    );

    expect(result, isA<EngineFailed<QualityReportResult>>());
    expect(
      (result as EngineFailed<QualityReportResult>).failure.code,
      'transform.unknown_column',
    );
  });
}
