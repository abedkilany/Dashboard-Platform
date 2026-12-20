import 'package:dashboard_contracts/dashboard_contracts.dart';
import 'package:dashboard_transformation_engine/transformation_engine.dart';
import 'package:test/test.dart';

import 'm_profile_evaluator_test_support.dart';

void main() {
  group('M Profile over reviewed transforms', () {
    test(
      'profiles every current column when optionalColumns are omitted or null',
      () async {
        for (final source in [
          'let Stats = Table.Profile(Source) in Stats',
          'let Stats = Table.Profile(Source, null) in Stats',
          'let Stats = Table.Profile(Source, {}) in Stats',
          'let Stats = Table.Profile(Source, null, null) in Stats',
        ]) {
          final parsed = MParser().parse(source);
          final port = RecordingQualityPort(profileQualityResult());
          final result = await profileEvaluator().evaluateProfile(
            query: parsed.query!,
            authorizedInput: profileErrorPage(),
            qualityReportPort: port,
            context: profileContext(),
          );

          expect(parsed.isSuccess, isTrue, reason: source);
          expect(result.isQualityReportSuccess, isTrue, reason: source);
          expect(port.columnIds, ['amount-id', 'name-id'], reason: source);
        }
      },
    );

    test(
      'profiles the exact preceding resolver page and preserves issues/scope',
      () async {
        const source = '''
        let Filtered = Table.SelectRows(Source, each [amount] > 1),
            Stats = Table.Profile(Filtered, null, {"amount"})
        in Stats
      ''';
        final parsed = MParser().parse(source);
        var resolverCalls = 0;
        final filteredBatch = QueryBatch(
          columns: const [
            QueryColumn(
              id: 'amount-id',
              name: 'amount',
              logicalType: 'integer',
              nullable: true,
            ),
          ],
          rows: const [
            [NullValue()],
          ],
          partial: true,
          continuation: 'page-next',
          warnings: const ['filter.warning'],
        );
        final evaluator = profileEvaluator(
          resolver: (call, context) {
            resolverCalls++;
            expect(call.function, 'SelectRows');
            return EngineResult<TransformErrorPageRecord>.success((
              batch: filteredBatch,
              issues: const [
                (
                  rowIndex: 0,
                  columnId: 'amount-id',
                  code: 'conversion.invalid',
                ),
              ],
            ));
          },
        );
        final port = RecordingQualityPort(profileQualityResult());
        final result = await evaluator.evaluateProfile(
          query: parsed.query!,
          authorizedInput: profileErrorPage(),
          qualityReportPort: port,
          context: profileContext(),
        );

        expect(result.isQualityReportSuccess, isTrue);
        expect(resolverCalls, 1);
        final resolved = port.input!.maskedBatchForErrorAwareProcessing;
        expect(resolved.rows, filteredBatch.rows);
        expect(resolved.partial, isTrue);
        expect(resolved.continuation, 'page-next');
        expect(resolved.warnings, ['filter.warning']);
        expect(port.input!.issues, hasLength(1));
        expect(port.input!.issues.single.code, 'conversion.invalid');
        expect(port.input!.issues.single.rowIndex, 0);
        expect(port.input!.issues.single.columnId, 'amount-id');
        expect(port.input!.maskedBatchForErrorAwareProcessing.partial, isTrue);
        expect(
          port.input!.maskedBatchForErrorAwareProcessing.continuation,
          'page-next',
        );
        expect(port.columnIds, ['amount-id']);
      },
    );

    test('does not profile when a preceding reviewed resolver fails', () async {
      const source = '''
        let Filtered = Table.SelectRows(Source, each [amount] > 1),
            Stats = Table.Profile(Filtered)
        in Stats
      ''';
      final parsed = MParser().parse(source);
      final port = RecordingQualityPort(profileQualityResult());
      final result =
          await profileEvaluator(
            resolver: (call, context) =>
                EngineResult<TransformErrorPageRecord>.failure(
                  const EngineFailure(
                    code: 'fixture.filterFailed',
                    message: 'Controlled filter failure.',
                  ),
                ),
          ).evaluateProfile(
            query: parsed.query!,
            authorizedInput: profileErrorPage(),
            qualityReportPort: port,
            context: profileContext(),
          );

      expect(result.isSuccess, isFalse);
      expect(result.diagnostic!.code, 'fixture.filterFailed');
      expect(
        result.diagnostic!.span.startOffset,
        source.indexOf('Table.SelectRows'),
      );
      expect(port.calls, 0);
    });
  });
}
