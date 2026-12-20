import 'package:dashboard_transformation_engine/transformation_engine.dart';
import 'package:test/test.dart';

import 'm_profile_evaluator_test_support.dart';

void main() {
  group('M typed Table.Profile evaluation', () {
    test(
      'returns the port QualityReportResult for bounded columns in M order',
      () async {
        final parsed = MParser().parse(
          'let Input = Source, Stats = Table.Profile(Input, null, {"name", "amount"}) in Stats',
        );
        final input = profileErrorPage();
        final port = RecordingQualityPort(profileQualityResult());
        final result = await profileEvaluator().evaluateProfile(
          query: parsed.query!,
          authorizedInput: input,
          qualityReportPort: port,
          context: profileContext(),
        );

        expect(parsed.isSuccess, isTrue);
        expect(result.isSuccess, isTrue);
        expect(result.isQualityReportSuccess, isTrue);
        expect(result.qualityReport, same(port.value));
        expect(port.calls, 1);
        expect(identical(port.input, input), isFalse);
        expect(
          port.input!.maskedBatchForErrorAwareProcessing.rows,
          input.maskedBatchForErrorAwareProcessing.rows,
        );
        expect(port.columnIds, ['name-id', 'amount-id']);
      },
    );

    test(
      'rejects additional aggregates before invoking the typed port',
      () async {
        const source =
            'let Stats = Table.Profile(Source, {"sum"}, {"amount"}) in Stats';
        final parsed = MParser().parse(source);
        final port = RecordingQualityPort(profileQualityResult());
        final result = await profileEvaluator().evaluateProfile(
          query: parsed.query!,
          authorizedInput: profileErrorPage(),
          qualityReportPort: port,
          context: profileContext(),
        );

        expect(parsed.isSuccess, isTrue);
        expect(result.isSuccess, isFalse);
        expect(
          result.diagnostic!.code,
          'runtime.profileAdditionalAggregatesUnsupported',
        );
        expect(result.diagnostic!.span.startOffset, source.indexOf('{"sum"}'));
        expect(port.calls, 0);
      },
    );

    test(
      'requires bounded unique known columns and a terminal profile call',
      () async {
        for (final source in [
          'let Stats = Table.Profile(Source, null, {}) in Stats',
          'let Stats = Table.Profile(Source, null, {1}) in Stats',
          'let Stats = Table.Profile(Source, null, "amount") in Stats',
          'let Stats = Table.Profile(Source, null, {"missing"}) in Stats',
          'let Stats = Table.Profile(Source, null, {"amount", "amount"}) in Stats',
          'let Stats = Table.Profile(Source, null, null, null) in Stats',
          'let Stats = Table.Profile(Source, null, {"amount"}), Next = Source in Stats',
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
          expect(result.isSuccess, isFalse, reason: source);
          expect(result.diagnostic!.span.startOffset, greaterThan(0));
          expect(port.calls, 0, reason: source);
        }
      },
    );

    test('keeps port failure typed and source-located', () async {
      const source =
          'let Stats = Table.Profile(Source, null, {"amount"}) in Stats';
      final parsed = MParser().parse(source);
      final port = RecordingQualityPort.failure(
        const EngineFailure(
          code: 'transform.budgetExceeded',
          message: 'The budget was exceeded.',
        ),
      );
      final result = await profileEvaluator().evaluateProfile(
        query: parsed.query!,
        authorizedInput: profileErrorPage(),
        qualityReportPort: port,
        context: profileContext(),
      );

      expect(result.isSuccess, isFalse);
      expect(result.diagnostic!.code, 'transform.budgetExceeded');
      expect(
        result.diagnostic!.span.startOffset,
        source.indexOf('Table.Profile'),
      );
      expect(port.calls, 1);
    });

    test('checks cancellation before invoking preceding resolvers', () async {
      final parsed = MParser().parse('''
        let Filtered = Table.SelectRows(Source, each [amount] > 1),
            Stats = Table.Profile(Filtered)
        in Stats
      ''');
      var resolverCalls = 0;
      final port = RecordingQualityPort(profileQualityResult());
      final result =
          await profileEvaluator(
            resolver: (call, context) {
              resolverCalls++;
              throw StateError('Cancelled profile must not resolve calls.');
            },
          ).evaluateProfile(
            query: parsed.query!,
            authorizedInput: profileErrorPage(),
            qualityReportPort: port,
            context: profileContext(
              cancellation: CancellationToken()..cancel(),
            ),
          );

      expect(parsed.isSuccess, isTrue);
      expect(result.diagnostic!.code, 'runtime.cancelled');
      expect(resolverCalls, 0);
      expect(port.calls, 0);
    });

    test('counts terminal Profile toward the 256 operator-call limit', () async {
      final preceding = List.generate(
        256,
        (index) =>
            'T$index = Table.Distinct(${index == 0 ? 'Source' : 'T${index - 1}'})',
      );
      final parsed = MParser().parse(
        'let ${[...preceding, 'Stats = Table.Profile(T255)'].join(', ')} in Stats',
      );
      var resolverCalls = 0;
      final port = RecordingQualityPort(profileQualityResult());
      final result =
          await profileEvaluator(
            resolver: (call, context) {
              resolverCalls++;
              return EngineResult<TransformErrorPageRecord>.success((
                batch: profileErrorPage().maskedBatchForErrorAwareProcessing,
                issues: const [],
              ));
            },
          ).evaluateProfile(
            query: parsed.query!,
            authorizedInput: profileErrorPage(),
            qualityReportPort: port,
            context: profileContext(),
          );

      expect(parsed.isSuccess, isTrue);
      expect(result.diagnostic!.code, 'runtime.operatorLimit');
      expect(resolverCalls, 0);
      expect(port.calls, 0);
    });
  });
}
