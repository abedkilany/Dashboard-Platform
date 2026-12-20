// Authored S08 application-binding cases; do not run during source-only work.
import 'package:dashboard_app/bootstrap/project_transform_workspace.dart';
import 'package:dashboard_contracts/dashboard_contracts.dart';
import 'package:dashboard_query_engine/query_engine.dart';
import 'package:test/test.dart';

void main() {
  test(
    'reopens a saved plan and sends its current identity to R2 replay',
    () async {
      final stored = StoredTransformPipeline(
        projectId: 'project-1',
        pipelineId: 'pipeline-1',
        projectRevision: 8,
        plan: TransformPlan(
          schemaVersion: 2,
          revision: 4,
          declaredInputs: const ['source-1'],
          steps: [
            TransformStep.structured(
              id: 'step-1',
              operator: 'selectColumns',
              structuredArgs: const {},
              inputRefs: const [
                TransformInputRef(
                  kind: TransformInputKind.source,
                  id: 'source-1',
                ),
              ],
            ),
          ],
        ),
      );
      final repository = _SavedPipelineRepository(stored);
      final results = _CapturingResults();
      final replay = ProjectTransformReplay(
        pipelines: repository,
        results: results,
      );
      final context = _context();

      final loaded = await replay.load('pipeline-1', context);
      expect(loaded, isA<EngineSuccess<StoredTransformPipeline>>());
      final derived = await replay
          .replay(
            pipeline: (loaded as EngineSuccess<StoredTransformPipeline>).value,
            declaredInputs: {
              'source-1': [QueryResultRef('opaque-registered-result-001')],
            },
            context: context,
          )
          .first;

      expect(derived, isA<EngineSuccess<QueryResultRef>>());
      expect(repository.loads, 1);
      expect(results.identity?.pipelineId, 'pipeline-1');
      expect(results.identity?.revision, 4);
      expect(results.plan?.steps.single.id, 'step-1');
      expect(
        results.inputs?['source-1']?.single.value,
        'opaque-registered-result-001',
      );
      expect(identical(results.context, context), isTrue);
    },
  );
}

OperationContext _context() => OperationContext(
  correlationId: 's08-transform-replay',
  cancellation: CancellationToken(),
  deadline: DateTime.now().toUtc().add(const Duration(minutes: 1)),
  projectId: 'project-1',
  principalId: 'principal-1',
  sourceScope: const ['source-1'],
  modelRevision: 8,
  budget: ExecutionBudget(
    maxRows: 100,
    maxBytes: 1024 * 1024,
    timeout: const Duration(seconds: 30),
    maxConcurrency: 1,
  ),
);

final class _SavedPipelineRepository
    implements TransformPipelineRepositoryPort {
  _SavedPipelineRepository(this.stored);
  final StoredTransformPipeline stored;
  int loads = 0;

  @override
  Future<EngineResult<StoredTransformPipeline>> loadPipeline(
    String pipelineId,
    OperationContext context,
  ) async {
    loads++;
    return pipelineId == stored.pipelineId
        ? EngineResult.success(stored)
        : const EngineResult.failure(
            EngineFailure(code: 'missing', message: 'missing'),
          );
  }

  @override
  Future<EngineResult<StoredTransformPipeline>> savePipeline(
    String pipelineId,
    TransformPlan plan,
    int? expectedPipelineRevision,
    int expectedProjectRevision,
    OperationContext context,
  ) async => const EngineResult.failure(
    EngineFailure(code: 'unused', message: 'unused'),
  );
}

final class _CapturingResults implements ErrorAwareQueryResultsPort {
  TransformPlanIdentity? identity;
  TransformPlan? plan;
  Map<String, List<QueryResultRef>>? inputs;
  OperationContext? context;

  @override
  Stream<EngineResult<QueryResultRef>> deriveAuthorized(
    TransformPlanIdentity planIdentity,
    TransformPlan plan,
    Map<String, List<QueryResultRef>> declaredInputs,
    OperationContext context,
  ) async* {
    identity = planIdentity;
    this.plan = plan;
    inputs = declaredInputs;
    this.context = context;
    yield EngineResult.success(QueryResultRef('opaque-derived-result-001'));
  }

  @override
  Future<EngineResult<ResultPageLease>> resolveCurrentResultPage(
    QueryResultRef ref,
    OperationContext context,
  ) => throw UnimplementedError();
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
  ) => throw UnimplementedError();
  @override
  Stream<EngineResult<QueryResultRef>> executeWithProvenance(
    AuthorizedPlan plan,
    OperationContext context,
  ) => const Stream.empty();
  @override
  Stream<QueryResultRevocation> watchRevocations(OperationContext context) =>
      const Stream.empty();
}
