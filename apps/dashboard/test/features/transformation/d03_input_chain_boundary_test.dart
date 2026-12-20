// Authored D04-facing boundary cases; do not run in this source-only session.
import 'package:dashboard_query_engine/query_engine.dart';
import 'package:test/test.dart';

import 'd03_input_chain_test_support.dart';

void main() {
  group('D04 input chain boundary', () {
    test(
      'passes an ordered complete 256-page chain with issue offsets to D04',
      () async {
        final chain = makeD03InputChain(256);
        final fixture = makeD03InputChainFixture(chain);
        final result = await fixture.evaluator.deriveAuthorized(
          identity: fixture.stored.identity,
          callerPlan: fixture.stored.plan,
          declaredInputs: {'source-1': chain},
          results: fixture.results,
          context: makeD03InputContext(),
        );

        expect(result, isA<EngineSuccess<DerivedResultDraft>>());
        expect(fixture.transformation.input!.complete, isTrue);
        expect(
          fixture.transformation.input!.maskedBatchForErrorAwareProcessing.rows,
          hasLength(256),
        );
        expect(
          fixture
              .transformation
              .input!
              .maskedBatchForErrorAwareProcessing
              .rows
              .first
              .single,
          const TextValue('row-0'),
        );
        expect(fixture.transformation.input!.issues.single.rowIndex, 255);
        expect(
          (result as EngineSuccess<DerivedResultDraft>).value.parents,
          chain.map((page) => page.ref).toList(),
        );
      },
    );

    test(
      'rejects a 257th declared input page before resolving any page',
      () async {
        final chain = makeD03InputChain(257);
        final fixture = makeD03InputChainFixture(chain);
        final result = await fixture.evaluator.deriveAuthorized(
          identity: fixture.stored.identity,
          callerPlan: fixture.stored.plan,
          declaredInputs: {'source-1': chain},
          results: fixture.results,
          context: makeD03InputContext(),
        );

        expect(result, isA<EngineFailed<DerivedResultDraft>>());
        expect(
          (result as EngineFailed<DerivedResultDraft>).failure.code,
          'result.input_page_shape_unsupported',
        );
        expect(fixture.results.resolveCalls, 0);
      },
    );

    test('rejects reordered pages and broken cursor identity before D04 evaluation', () async {
      final chain = makeD03InputChain(3);
      final broken = [chain[0], chain[2], chain[1]];
      final fixture = makeD03InputChainFixture(broken);
      final result = await fixture.evaluator.deriveAuthorized(
        identity: fixture.stored.identity,
        callerPlan: fixture.stored.plan,
        declaredInputs: {'source-1': broken},
        results: fixture.results,
        context: makeD03InputContext(),
      );

      expect(result, isA<EngineFailed<DerivedResultDraft>>());
      expect(
        (result as EngineFailed<DerivedResultDraft>).failure.code,
        'result.input_page_chain_invalid',
      );
      expect(fixture.transformation.evaluations, 0);
    });

    test('rejects a final page that still has continuation state', () async {
      final complete = makeD03InputChain(2);
      final incomplete = [
        complete.first,
        makeD03InputPage(1, 2, continuation: 'cursor-2'),
      ];
      final fixture = makeD03InputChainFixture(incomplete);
      final result = await fixture.evaluator.deriveAuthorized(
        identity: fixture.stored.identity,
        callerPlan: fixture.stored.plan,
        declaredInputs: {'source-1': incomplete},
        results: fixture.results,
        context: makeD03InputContext(),
      );

      expect(result, isA<EngineFailed<DerivedResultDraft>>());
      expect(
        (result as EngineFailed<DerivedResultDraft>).failure.code,
        'result.input_page_chain_invalid',
      );
      expect(fixture.transformation.evaluations, 0);
    });

    test('rejects combined rows exceeding the operation budget', () async {
      final chain = makeD03InputChain(256);
      final fixture = makeD03InputChainFixture(chain);
      final result = await fixture.evaluator.deriveAuthorized(
        identity: fixture.stored.identity,
        callerPlan: fixture.stored.plan,
        declaredInputs: {'source-1': chain},
        results: fixture.results,
        context: makeD03InputContext(maxRows: 255),
      );

      expect(result, isA<EngineFailed<DerivedResultDraft>>());
      expect(
        (result as EngineFailed<DerivedResultDraft>).failure.code,
        'result.input_page_chain_invalid',
      );
      expect(fixture.transformation.evaluations, 0);
    });

    test(
      'cancellation prevents D04 evaluation after page resolution',
      () async {
        final chain = makeD03InputChain(2);
        final cancellation = CancellationToken();
        final fixture = makeD03InputChainFixture(
          chain,
          cancelAfterResolve: cancellation,
        );
        final result = await fixture.evaluator.deriveAuthorized(
          identity: fixture.stored.identity,
          callerPlan: fixture.stored.plan,
          declaredInputs: {'source-1': chain},
          results: fixture.results,
          context: makeD03InputContext(cancellation: cancellation),
        );

        expect(result, isA<EngineFailed<DerivedResultDraft>>());
        expect(fixture.transformation.evaluations, 0);
      },
    );
  });
}
