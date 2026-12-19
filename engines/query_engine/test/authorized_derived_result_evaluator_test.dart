import 'package:dashboard_contracts/dashboard_contracts.dart';
import 'package:dashboard_query_engine/src/authorized_derived_result_evaluator.dart';
import 'package:dashboard_query_engine/src/current_transform_pipeline_resolver.dart';
import 'package:test/test.dart';

void main() {
  test('rejects a caller graph that differs from the repository plan', () async {
    final stored = StoredTransformPipeline(
      projectId: 'project-1', pipelineId: 'pipeline-1', projectRevision: 3,
      plan: _plan(operator: 'select'),
    );
    final results = _Results();
    final evaluator = AuthorizedDerivedResultEvaluator(
      pipelineResolver: RepositoryCurrentTransformPipelineResolver(
        repository: _Repository(stored),
      ),
      results: results,
      transformation: _Transformation(),
    );
    final result = await evaluator.deriveAuthorized(
      identity: stored.identity,
      callerPlan: _plan(operator: 'filter'),
      declaredInputs: const {},
      context: _context(),
    );
    expect(result, isA<EngineFailed<DerivedResultDraft>>());
    expect(results.resolveCalls, 0);
  });

  test('accepts an independently constructed structurally equal plan', () async {
    final stored = StoredTransformPipeline(
      projectId: 'project-1', pipelineId: 'pipeline-1', projectRevision: 3,
      plan: _plan(operator: 'select'),
    );
    final results = _Results();
    final evaluator = AuthorizedDerivedResultEvaluator(
      pipelineResolver: RepositoryCurrentTransformPipelineResolver(
        repository: _Repository(stored),
      ),
      results: results,
      transformation: _Transformation(),
    );
    final result = await evaluator.deriveAuthorized(
      identity: stored.identity,
      callerPlan: _plan(operator: 'select'),
      declaredInputs: const {},
      context: _context(),
    );
    expect(result, isA<EngineFailed<DerivedResultDraft>>());
    expect((result as EngineFailed<DerivedResultDraft>).failure.code,
        'result.declared_inputs_mismatch');
    expect(results.resolveCalls, 0);
  });
}

TransformPlan _plan({required String operator}) => TransformPlan(
  schemaVersion: 2, revision: 1, declaredInputs: const ['source-1'],
  steps: [TransformStep.structured(
    id: 'step-1', operator: operator, structuredArgs: const {},
    inputRefs: const [TransformInputRef(kind: TransformInputKind.source, id: 'source-1')],
  )],
);

OperationContext _context() => OperationContext(
  correlationId: 'derive', cancellation: CancellationToken(),
  deadline: DateTime.now().toUtc().add(const Duration(minutes: 1)),
  projectId: 'project-1', principalId: 'principal-1', sourceScope: const ['source-1'],
  modelRevision: 1,
);

final class _Repository implements TransformPipelineRepositoryPort {
  _Repository(this.stored);
  final StoredTransformPipeline stored;
  @override
  Future<EngineResult<StoredTransformPipeline>> loadPipeline(String id, OperationContext context) async => EngineResult.success(stored);
  @override
  Future<EngineResult<StoredTransformPipeline>> savePipeline(String id, TransformPlan plan, int? expectedPipelineRevision, int expectedProjectRevision, OperationContext context) async => EngineResult.success(stored);
}

final class _Results implements ErrorAwareQueryResultsPort {
  int resolveCalls = 0;
  @override
  Future<EngineResult<ResultPageLease>> resolveCurrentResultPage(QueryResultRef ref, OperationContext context) async {
    resolveCalls++;
    return const EngineResult.failure(EngineFailure(code: 'unused', message: 'unused'));
  }
  @override
  Future<EngineResult<void>> revalidateResult(QueryResultRef ref, OperationContext context) async => const EngineResult.success(null);
  @override
  Future<EngineResult<QueryResultOwnershipRef>> retainResultOwnership(QueryResultRef ref, OperationContext context) async => const EngineResult.failure(EngineFailure(code: 'unused', message: 'unused'));
  @override
  Future<EngineResult<void>> releaseResultOwnership(QueryResultOwnershipRef ownership, OperationContext context) async => const EngineResult.success(null);
  @override
  Stream<EngineResult<QueryResultRef>> deriveAuthorized(TransformPlanIdentity identity, TransformPlan plan, Map<String, List<QueryResultRef>> declaredInputs, OperationContext context) async* {}
  @override
  Stream<EngineResult<QueryResultRef>> executeWithProvenance(AuthorizedPlan plan, OperationContext context) async* {}
  @override
  Future<EngineResult<QueryResultLease>> resolveCurrentResult(QueryResultRef ref, OperationContext context) async => const EngineResult.failure(EngineFailure(code: 'unused', message: 'unused'));
  @override
  Future<EngineResult<void>> releaseResult(QueryResultRef ref, OperationContext context) async => const EngineResult.success(null);
  @override
  Stream<QueryResultRevocation> watchRevocations(OperationContext context) async* {}
}

final class _Transformation implements ErrorAwareTransformationPort {
  @override
  Stream<EngineResult<ErrorAwareResultPage>> evaluateErrorAware(TransformPlan plan, Map<String, ErrorAwareResultPage> declaredInputs, OperationContext context) async* {}
}
