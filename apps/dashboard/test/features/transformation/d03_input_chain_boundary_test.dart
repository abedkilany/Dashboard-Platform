// Authored D04-facing boundary cases; do not run in this source-only session.
import 'package:dashboard_contracts/dashboard_contracts.dart';
import 'package:dashboard_query_engine/src/authorized_derived_result_evaluator.dart';
import 'package:dashboard_query_engine/src/current_transform_pipeline_resolver.dart';
import 'package:dashboard_query_engine/src/registered_query_derivation.dart';
import 'package:test/test.dart';

void main() {
  group('D04 input chain boundary', () {
    test('passes an ordered complete 256-page chain with issue offsets to D04', () async {
      final chain = _chain(256);
      final fixture = _fixture(chain);
      final result = await fixture.evaluator.deriveAuthorized(
        identity: fixture.stored.identity,
        callerPlan: fixture.stored.plan,
        declaredInputs: {'source-1': chain},
        results: fixture.results,
        context: _context(),
      );

      expect(result, isA<EngineSuccess<DerivedResultDraft>>());
      expect(fixture.transformation.input!.complete, isTrue);
      expect(fixture.transformation.input!.maskedBatchForErrorAwareProcessing.rows,
          hasLength(256));
      expect(
        fixture.transformation.input!.maskedBatchForErrorAwareProcessing.rows.first.single,
        const TextValue('row-0'),
      );
      expect(fixture.transformation.input!.issues.single.rowIndex, 255);
      expect((result as EngineSuccess<DerivedResultDraft>).value.parents,
          chain.map((page) => page.ref).toList());
    });

    test('rejects a 257th declared input page at the D03 derivation boundary', () {
      final refs = List<QueryResultRef>.generate(
        257,
        (index) => QueryResultRef('opaque_result_reference_${index.toString().padLeft(3, '0')}'),
      );
      final stored = _storedPipeline();
      final snapshot = RegisteredQueryDerivation.snapshotInputs(
        identity: stored.identity,
        plan: stored.plan,
        declaredInputs: {'source-1': refs},
      );

      expect(snapshot, isA<EngineFailed<Map<String, List<QueryResultRef>>>>());
      expect(
        (snapshot as EngineFailed<Map<String, List<QueryResultRef>>>).failure.code,
        'result.input_page_shape_unsupported',
      );
    });

    test('rejects reordered pages and broken cursor identity before D04 evaluation', () async {
      final chain = _chain(3);
      final broken = [chain[0], chain[2], chain[1]];
      final fixture = _fixture(broken);
      final result = await fixture.evaluator.deriveAuthorized(
        identity: fixture.stored.identity,
        callerPlan: fixture.stored.plan,
        declaredInputs: {'source-1': broken},
        results: fixture.results,
        context: _context(),
      );

      expect(result, isA<EngineFailed<DerivedResultDraft>>());
      expect((result as EngineFailed<DerivedResultDraft>).failure.code,
          'result.input_page_chain_invalid');
      expect(fixture.transformation.evaluations, 0);
    });

    test('rejects a final page that still has continuation state', () async {
      final complete = _chain(2);
      final incomplete = [complete.first, _page(1, 2, continuation: 'cursor-2')];
      final fixture = _fixture(incomplete);
      final result = await fixture.evaluator.deriveAuthorized(
        identity: fixture.stored.identity,
        callerPlan: fixture.stored.plan,
        declaredInputs: {'source-1': incomplete},
        results: fixture.results,
        context: _context(),
      );

      expect(result, isA<EngineFailed<DerivedResultDraft>>());
      expect((result as EngineFailed<DerivedResultDraft>).failure.code,
          'result.input_page_chain_invalid');
      expect(fixture.transformation.evaluations, 0);
    });

    test('rejects combined rows exceeding the operation budget', () async {
      final chain = _chain(256);
      final fixture = _fixture(chain);
      final result = await fixture.evaluator.deriveAuthorized(
        identity: fixture.stored.identity,
        callerPlan: fixture.stored.plan,
        declaredInputs: {'source-1': chain},
        results: fixture.results,
        context: _context(maxRows: 255),
      );

      expect(result, isA<EngineFailed<DerivedResultDraft>>());
      expect((result as EngineFailed<DerivedResultDraft>).failure.code,
          'result.input_page_chain_invalid');
      expect(fixture.transformation.evaluations, 0);
    });

    test('cancellation prevents D04 evaluation after page resolution', () async {
      final chain = _chain(2);
      final cancellation = CancellationToken();
      final fixture = _fixture(chain, cancelAfterResolve: cancellation);
      final result = await fixture.evaluator.deriveAuthorized(
        identity: fixture.stored.identity,
        callerPlan: fixture.stored.plan,
        declaredInputs: {'source-1': chain},
        results: fixture.results,
        context: _context(cancellation: cancellation),
      );

      expect(result, isA<EngineFailed<DerivedResultDraft>>());
      expect(fixture.transformation.evaluations, 0);
    });
  });
}

final class _Fixture {
  const _Fixture(this.stored, this.results, this.transformation, this.evaluator);
  final StoredTransformPipeline stored;
  final _Results results;
  final _Transformation transformation;
  final AuthorizedDerivedResultEvaluator evaluator;
}

_Fixture _fixture(
  List<ResultPageLease> pages, {
  CancellationToken? cancelAfterResolve,
}) {
  final stored = _storedPipeline();
  final repository = _Repository(stored);
  final results = _Results(pages, cancelAfterResolve: cancelAfterResolve);
  final transformation = _Transformation();
  return _Fixture(
    stored,
    results,
    transformation,
    AuthorizedDerivedResultEvaluator(
      pipelineResolver: RepositoryCurrentTransformPipelineResolver(repository: repository),
      transformation: transformation,
    ),
  );
}

StoredTransformPipeline _storedPipeline() => StoredTransformPipeline(
  projectId: 'project-1',
  pipelineId: 'pipeline-1',
  projectRevision: 3,
  plan: TransformPlan(
    schemaVersion: 2,
    revision: 1,
    declaredInputs: const ['source-1'],
    steps: [
      TransformStep.structured(
        id: 'step-1',
        operator: 'selectColumns',
        structuredArgs: const {},
        inputRefs: const [
          TransformInputRef(kind: TransformInputKind.source, id: 'source-1'),
        ],
      ),
    ],
  ),
);

List<ResultPageLease> _chain(int count) => List<ResultPageLease>.generate(
  count,
  (index) => _page(
    index,
    count,
    continuation: index == count - 1 ? null : 'cursor-${index + 1}',
  ),
);

ResultPageLease _page(int index, int count, {required String? continuation}) {
  const generation = SourceGenerationStamp(
    projectId: 'project-1', profileId: 'profile-1',
    incarnationId: '0123456789abcdef0123456789abcdef',
    profileRevision: 1, sourceId: 'source-1',
  );
  final privacy = SourcePrivacyStamp(
    generation: generation, label: SourcePrivacyLabel.internal,
    policyRevision: 1, labelRevision: 1, purposeId: 'dashboard',
    audienceId: 'analyst', evidenceId: 'evidence-1',
  );
  final hasIssue = index == count - 1;
  final page = ErrorAwareResultPage(
    maskedBatch: QueryBatch(
      columns: const [QueryColumn(id: 'column-1', name: 'Value', logicalType: 'text')],
      rows: [[hasIssue ? const NullValue() : TextValue('row-$index')]],
      partial: continuation != null,
      continuation: continuation,
    ),
    issues: hasIssue
        ? const [ResultCellIssue(rowIndex: 0, columnId: 'column-1', code: 'conversion.invalid')]
        : const [],
  );
  return ResultPageLease(
    ref: QueryResultRef('opaque_result_reference_${index.toString().padLeft(3, '0')}'),
    requestId: 'request-1', projectId: 'project-1', principalId: 'principal-1',
    roleId: null, modelRevision: 1, intent: ResultReadIntent.query,
    schemas: [ResultSchemaProvenance(
      session: const SessionRef('opaque_session_reference_001'),
      generation: generation, databaseId: 'database-1', schemaRevision: 1,
      schemaFingerprint: 'fingerprint-1', privacy: privacy,
      grants: const [PermissionGrantRef('opaque_grant_reference_001')],
    )],
    authorizedColumnIds: const {'column-1'}, parentResults: const [], page: page,
    expiresAt: DateTime.now().toUtc().add(const Duration(minutes: 1)),
    executionId: 'execution-identifier-001', pageOrdinal: index,
    requestedCursor: index == 0 ? null : 'cursor-$index',
    queryPlanIdentity: QueryPlanIdentity(
      planId: 'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA',
      revision: 1, schemaFingerprint: 'fingerprint-1',
    ),
  );
}

OperationContext _context({int maxRows = 1000, CancellationToken? cancellation}) => OperationContext(
  correlationId: 'd04-input-chain-boundary',
  cancellation: cancellation ?? CancellationToken(),
  deadline: DateTime.now().toUtc().add(const Duration(minutes: 1)),
  projectId: 'project-1', principalId: 'principal-1',
  sourceScope: const ['source-1'], modelRevision: 1,
  budget: ExecutionBudget(
    maxRows: maxRows, maxBytes: 2 * 1024 * 1024,
    timeout: const Duration(seconds: 30), maxConcurrency: 1,
  ),
);

final class _Repository implements TransformPipelineRepositoryPort {
  const _Repository(this.stored);
  final StoredTransformPipeline stored;
  @override
  Future<EngineResult<StoredTransformPipeline>> loadPipeline(String id, OperationContext context) async =>
      EngineResult<StoredTransformPipeline>.success(stored);
  @override
  Future<EngineResult<StoredTransformPipeline>> savePipeline(String id, TransformPlan plan,
      int? expectedPipelineRevision, int expectedProjectRevision, OperationContext context) async =>
      EngineResult<StoredTransformPipeline>.failure(const EngineFailure(code: 'unused', message: 'unused'));
}

final class _Results implements ErrorAwareQueryResultsPort {
  _Results(List<ResultPageLease> pages, {this.cancelAfterResolve})
      : _pages = {for (final page in pages) page.ref.value: page};
  final Map<String, ResultPageLease> _pages;
  final CancellationToken? cancelAfterResolve;
  @override
  Future<EngineResult<ResultPageLease>> resolveCurrentResultPage(QueryResultRef ref, OperationContext context) async {
    final page = _pages[ref.value];
    cancelAfterResolve?.cancel();
    return page == null
        ? const EngineResult<ResultPageLease>.failure(EngineFailure(code: 'missing', message: 'missing'))
        : EngineResult<ResultPageLease>.success(page);
  }
  @override
  Future<EngineResult<void>> revalidateResult(QueryResultRef ref, OperationContext context) async =>
      const EngineResult<void>.success(null);
  @override
  Future<EngineResult<QueryResultLease>> resolveCurrentResult(QueryResultRef ref, OperationContext context) async =>
      const EngineResult<QueryResultLease>.failure(EngineFailure(code: 'unused', message: 'unused'));
  @override
  Future<EngineResult<QueryResultOwnershipRef>> retainResultOwnership(QueryResultRef ref, OperationContext context) async =>
      const EngineResult<QueryResultOwnershipRef>.failure(EngineFailure(code: 'unused', message: 'unused'));
  @override
  Future<EngineResult<void>> releaseResultOwnership(QueryResultOwnershipRef ownership, OperationContext context) async =>
      const EngineResult<void>.success(null);
  @override
  Future<EngineResult<void>> releaseResult(QueryResultRef ref, OperationContext context) async =>
      const EngineResult<void>.success(null);
  @override
  Stream<EngineResult<QueryResultRef>> deriveAuthorized(TransformPlanIdentity identity, TransformPlan plan,
      Map<String, List<QueryResultRef>> declaredInputs, OperationContext context) async* {}
  @override
  Stream<EngineResult<QueryResultRef>> executeWithProvenance(AuthorizedPlan plan, OperationContext context) async* {}
  @override
  Stream<QueryResultRevocation> watchRevocations(OperationContext context) async* {}
}

final class _Transformation implements ErrorAwareTransformationPort {
  ErrorAwareResultPage? input;
  int evaluations = 0;
  @override
  Stream<EngineResult<ErrorAwareResultPage>> evaluateErrorAware(TransformPlan plan,
      Map<String, ErrorAwareResultPage> declaredInputs, OperationContext context) async* {
    evaluations++;
    input = declaredInputs.values.single;
    yield EngineResult<ErrorAwareResultPage>.success(input!);
  }
}
