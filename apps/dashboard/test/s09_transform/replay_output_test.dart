// Authored S09 F034 output-resolution case; do not run during source-only work.
import 'package:dashboard_app/bootstrap/project_transform_workspace.dart';
import 'package:dashboard_contracts/dashboard_contracts.dart';
import 'package:dashboard_query_engine/query_engine.dart';
import 'package:test/test.dart';

import '../features/transformation/d03_input_chain_test_support.dart';

void main() {
  test(
    'replay output is resolved again through the authorized page port',
    () async {
      final stored = makeD03StoredPipeline();
      final page = makeD03InputPage(0, 1, continuation: null);
      final results = _AuthorizedPageResults(page);
      final replay = ProjectTransformReplay(
        pipelines: D03InputChainRepository(stored),
        results: results,
      );
      final context = makeD03InputContext();

      final result = await replay
          .replay(
            pipeline: stored,
            declaredInputs: {
              'source-1': [page.ref],
            },
            context: context,
          )
          .first;
      expect(result, isA<EngineSuccess<QueryResultRef>>());

      final output = await replay.resolveOutput(page.ref, context);
      expect(output, isA<EngineSuccess<ResultPageLease>>());
      final lease = (output as EngineSuccess<ResultPageLease>).value;
      expect(lease.ref.value, page.ref.value);
      expect(lease.page.hasErrors, isTrue);
      expect(
        lease.page.maskedBatchForErrorAwareProcessing.rows.single.single,
        const NullValue(),
      );
      expect(results.resolutions, 1);
      final unavailable = await replay.resolveOutput(
        QueryResultRef('opaque-result-that-is-not-registered'),
        context,
      );
      expect(unavailable, isA<EngineFailed<ResultPageLease>>());
      expect(results.resolutions, 2);
    },
  );
}

final class _AuthorizedPageResults implements ErrorAwareQueryResultsPort {
  _AuthorizedPageResults(this.page);
  final ResultPageLease page;
  int resolutions = 0;

  @override
  Future<EngineResult<ResultPageLease>> resolveCurrentResultPage(
    QueryResultRef ref,
    OperationContext context,
  ) async {
    resolutions++;
    return ref.value == page.ref.value
        ? EngineResult.success(page)
        : const EngineResult.failure(
            EngineFailure(code: 'missing', message: 'missing'),
          );
  }

  @override
  Stream<EngineResult<QueryResultRef>> deriveAuthorized(
    TransformPlanIdentity planIdentity,
    TransformPlan plan,
    Map<String, List<QueryResultRef>> declaredInputs,
    OperationContext context,
  ) async* {
    yield EngineResult.success(page.ref);
  }

  @override
  Future<EngineResult<QueryResultLease>> resolveCurrentResult(
    QueryResultRef ref,
    OperationContext context,
  ) => throw UnimplementedError();
  @override
  Future<EngineResult<void>> revalidateResult(
    QueryResultRef ref,
    OperationContext context,
  ) => throw UnimplementedError();
  @override
  Future<EngineResult<QueryResultOwnershipRef>> retainResultOwnership(
    QueryResultRef ref,
    OperationContext context,
  ) => throw UnimplementedError();
  @override
  Future<EngineResult<void>> releaseResultOwnership(
    QueryResultOwnershipRef ownership,
    OperationContext context,
  ) => throw UnimplementedError();
  @override
  Future<EngineResult<void>> releaseResult(
    QueryResultRef ref,
    OperationContext context,
  ) async => const EngineResult.success(null);
  @override
  Stream<EngineResult<QueryResultRef>> executeWithProvenance(
    AuthorizedPlan plan,
    OperationContext context,
  ) => const Stream.empty();
  @override
  Stream<QueryResultRevocation> watchRevocations(OperationContext context) =>
      const Stream.empty();
}
