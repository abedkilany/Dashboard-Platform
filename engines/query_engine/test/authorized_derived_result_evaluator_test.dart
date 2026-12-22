import 'package:dashboard_connection_engine/connection_engine.dart';
import 'package:dashboard_query_engine/src/authorized_derived_result_evaluator.dart';
import 'package:dashboard_query_engine/src/current_transform_pipeline_resolver.dart';
import 'package:dashboard_query_engine/src/registered_query_lineage.dart';
import 'package:dashboard_security_engine/security_engine.dart';
import 'package:test/test.dart';

void main() {
  test('requires exact metadata proof for a generated output column', () async {
    const generated = QueryColumn(
      id: 'generated-1',
      name: 'Generated',
      logicalType: 'text',
    );
    final stored = StoredTransformPipeline(
      projectId: 'project-1',
      pipelineId: 'pipeline-1',
      projectRevision: 3,
      plan: _plan(operator: 'select'),
    );
    final input = _inputLease();
    final transformation = _Transformation()
      ..output = ErrorAwareResultPage(
        maskedBatch: QueryBatch(
          columns: const [generated],
          rows: const [
            [TextValue('value')],
          ],
          partial: false,
        ),
        issues: const [],
      );
    Future<EngineResult<DerivedResultDraft>> derive(
      List<QueryColumn>? expected,
    ) =>
        AuthorizedDerivedResultEvaluator(
          pipelineResolver: RepositoryCurrentTransformPipelineResolver(
            repository: _Repository(stored),
          ),
          transformation: transformation,
          resolveOutputColumns: (_, columns, _) async {
            expect(columns.values.single.single.id, 'column-1');
            return expected;
          },
        ).deriveAuthorized(
          identity: stored.identity,
          callerPlan: stored.plan,
          declaredInputs: {
            'source-1': [input],
          },
          results: _Results()..lease = input,
          context: _context(),
        );

    final denied = await derive(null);
    expect(
      (denied as EngineFailed<DerivedResultDraft>).failure.code,
      'result.output_columns_unavailable',
    );
    final allowed = await derive(const [generated]);
    expect(
      (allowed as EngineSuccess<DerivedResultDraft>).value.authorizedColumnIds,
      {'generated-1'},
    );
  });

  test('same-database lineage keeps both independently issued grants', () {
    final first = _inputLease().schemas.single;
    final otherGrant = PermissionGrantRef(
      'abcdefghijklmnopqrstuvwxyz0123456789',
    );
    ResultSchemaProvenance second(int revision) => ResultSchemaProvenance(
      session: first.session,
      generation: first.generation,
      databaseId: first.databaseId,
      schemaRevision: revision,
      schemaFingerprint: first.schemaFingerprint,
      privacy: first.privacy,
      grants: [otherGrant],
    );
    const registry = RegisteredQueryLineage();
    final merged = registry.mergeSchemaGrants(
      first,
      second(first.schemaRevision),
    );
    expect(merged!.grants.map((grant) => grant.value), [
      first.grants.single.value,
      otherGrant.value,
    ]);
    expect(registry.mergeSchemaGrants(merged, first), same(merged));
    expect(
      registry.mergeSchemaGrants(first, second(first.schemaRevision + 1)),
      isNull,
    );
  });

  test(
    'rejects a caller graph that differs from the repository plan',
    () async {
      final stored = StoredTransformPipeline(
        projectId: 'project-1',
        pipelineId: 'pipeline-1',
        projectRevision: 3,
        plan: _plan(operator: 'select'),
      );
      final results = _Results();
      final evaluator = AuthorizedDerivedResultEvaluator(
        pipelineResolver: RepositoryCurrentTransformPipelineResolver(
          repository: _Repository(stored),
        ),
        transformation: _Transformation(),
      );
      final result = await evaluator.deriveAuthorized(
        identity: stored.identity,
        callerPlan: _plan(operator: 'filter'),
        declaredInputs: const {},
        results: results,
        context: _context(),
      );
      expect(result, isA<EngineFailed<DerivedResultDraft>>());
      expect(results.resolveCalls, 0);
    },
  );

  test(
    'accepts an independently constructed structurally equal plan',
    () async {
      final stored = StoredTransformPipeline(
        projectId: 'project-1',
        pipelineId: 'pipeline-1',
        projectRevision: 3,
        plan: _plan(operator: 'select'),
      );
      final results = _Results();
      final evaluator = AuthorizedDerivedResultEvaluator(
        pipelineResolver: RepositoryCurrentTransformPipelineResolver(
          repository: _Repository(stored),
        ),
        transformation: _Transformation(),
      );
      final result = await evaluator.deriveAuthorized(
        identity: stored.identity,
        callerPlan: _plan(operator: 'select'),
        declaredInputs: const {},
        results: results,
        context: _context(),
      );
      expect(result, isA<EngineFailed<DerivedResultDraft>>());
      expect(
        (result as EngineFailed<DerivedResultDraft>).failure.code,
        'result.declared_inputs_mismatch',
      );
      expect(results.resolveCalls, 0);
    },
  );

  test('rejects a pipeline revision changed during D04 evaluation', () async {
    final stored = StoredTransformPipeline(
      projectId: 'project-1',
      pipelineId: 'pipeline-1',
      projectRevision: 3,
      plan: _plan(operator: 'select'),
    );
    final repository = _Repository(stored);
    final input = _inputLease();
    final results = _Results()..lease = input;
    final transformation = _Transformation()
      ..onEvaluate = () {
        repository.stored = StoredTransformPipeline(
          projectId: 'project-1',
          pipelineId: 'pipeline-1',
          projectRevision: 4,
          plan: _plan(operator: 'select', revision: 2),
        );
      };
    final evaluator = AuthorizedDerivedResultEvaluator(
      pipelineResolver: RepositoryCurrentTransformPipelineResolver(
        repository: repository,
      ),
      transformation: transformation,
    );
    final result = await evaluator.deriveAuthorized(
      identity: stored.identity,
      callerPlan: _plan(operator: 'select'),
      declaredInputs: {
        'source-1': [input],
      },
      results: results,
      context: _context(),
    );
    expect(result, isA<EngineFailed<DerivedResultDraft>>());
    expect(
      (result as EngineFailed<DerivedResultDraft>).failure.code,
      'query.transform_pipeline_stale',
    );
  });

  test(
    'materialization denial stops evaluation of authorized input rows',
    () async {
      final stored = StoredTransformPipeline(
        projectId: 'project-1',
        pipelineId: 'pipeline-1',
        projectRevision: 3,
        plan: _plan(operator: 'select'),
      );
      final input = _inputLease();
      final transformation = _Transformation();
      final evaluator = AuthorizedDerivedResultEvaluator(
        pipelineResolver: RepositoryCurrentTransformPipelineResolver(
          repository: _Repository(stored),
        ),
        transformation: transformation,
        authorizeMaterialization: (_, _) async =>
            const EngineResult<void>.failure(
              EngineFailure(code: 'privacy.denied', message: 'Denied'),
            ),
      );
      final result = await evaluator.deriveAuthorized(
        identity: stored.identity,
        callerPlan: stored.plan,
        declaredInputs: {
          'source-1': [input],
        },
        results: _Results()..lease = input,
        context: _context(),
      );
      expect(
        (result as EngineFailed<DerivedResultDraft>).failure.code,
        'result.derived_materialization_denied',
      );
      expect(transformation.lastInput, isNull);
    },
  );

  test('composite privacy denial prevents every input read', () async {
    final stored = StoredTransformPipeline(
      projectId: 'project-1',
      pipelineId: 'pipeline-1',
      projectRevision: 3,
      plan: TransformPlan(
        schemaVersion: 2,
        revision: 1,
        declaredInputs: const <String>['source-1', 'source-2'],
        steps: const <TransformStep>[],
      ),
    );
    final first = _inputLease();
    final second = _inputLeaseForSecondSource();
    final results = _Results()
      ..lease = first
      ..additionalLeases[second.ref.value] = second;
    final transformation = _Transformation();
    final authority = _compositeAuthority([
      first,
      second,
    ], denyPrivacySource: 'source-2');
    final evaluator = AuthorizedDerivedResultEvaluator(
      pipelineResolver: RepositoryCurrentTransformPipelineResolver(
        repository: _Repository(stored),
      ),
      transformation: transformation,
      compositeModePolicy: const QueryModePolicy(),
      permissionAuthorization: authority.permissions,
      sourcePrivacyPolicy: SourcePrivacyPolicy(authority.privacy),
    );

    final result = await evaluator.deriveAuthorized(
      identity: stored.identity,
      callerPlan: stored.plan,
      declaredInputs: <String, List<ResultPageLease>>{
        'source-1': <ResultPageLease>[first],
        'source-2': <ResultPageLease>[second],
      },
      results: results,
      context: _compositeContext(),
    );

    expect(result, isA<EngineFailed<DerivedResultDraft>>());
    expect(
      (result as EngineFailed<DerivedResultDraft>).failure.code,
      'result.derived_materialization_denied',
    );
    expect(results.resolveCalls, 0);
    expect(transformation.lastInput, isNull);
  });

  test('composite grant denial prevents every input read', () async {
    final stored = StoredTransformPipeline(
      projectId: 'project-1',
      pipelineId: 'pipeline-1',
      projectRevision: 3,
      plan: _compositePlan(),
    );
    final first = _inputLease();
    final second = _inputLeaseForSecondSource();
    final results = _Results()
      ..lease = first
      ..additionalLeases[second.ref.value] = second;
    final authority = _compositeAuthority([
      first,
      second,
    ], denyGrantSource: 'source-2');
    final evaluator = AuthorizedDerivedResultEvaluator(
      pipelineResolver: RepositoryCurrentTransformPipelineResolver(
        repository: _Repository(stored),
      ),
      transformation: _Transformation(),
      compositeModePolicy: const QueryModePolicy(),
      permissionAuthorization: authority.permissions,
      sourcePrivacyPolicy: SourcePrivacyPolicy(authority.privacy),
    );

    final result = await evaluator.deriveAuthorized(
      identity: stored.identity,
      callerPlan: stored.plan,
      declaredInputs: <String, List<ResultPageLease>>{
        'source-1': <ResultPageLease>[first],
        'source-2': <ResultPageLease>[second],
      },
      results: results,
      context: _compositeContext(),
    );

    expect(result, isA<EngineFailed<DerivedResultDraft>>());
    expect(results.resolveCalls, 0);
  });

  test(
    'composes current Import and DirectQuery leaves after privacy approval',
    () async {
      final stored = StoredTransformPipeline(
        projectId: 'project-1',
        pipelineId: 'pipeline-1',
        projectRevision: 3,
        plan: _compositePlan(),
      );
      final imported = _inputLeaseForSecondSource();
      final direct = _inputLease(withCatalogGrants: true);
      final results = _Results()
        ..lease = imported
        ..additionalLeases[direct.ref.value] = direct;
      final transformation = _Transformation();
      final authority = _compositeAuthority([direct, imported]);
      final evaluator = AuthorizedDerivedResultEvaluator(
        pipelineResolver: RepositoryCurrentTransformPipelineResolver(
          repository: _Repository(stored),
        ),
        transformation: transformation,
        compositeModePolicy: const QueryModePolicy(),
        permissionAuthorization: authority.permissions,
        sourcePrivacyPolicy: SourcePrivacyPolicy(authority.privacy),
        authorizeMaterialization: (schemas, context) async =>
            EngineResult<void>.success(null),
      );

      final result = await evaluator.deriveAuthorized(
        identity: stored.identity,
        callerPlan: stored.plan,
        declaredInputs: <String, List<ResultPageLease>>{
          'source-1': <ResultPageLease>[direct],
          'source-2': <ResultPageLease>[imported],
        },
        results: results,
        context: _compositeContext(),
      );

      expect(result, isA<EngineSuccess<DerivedResultDraft>>());
      expect(transformation.lastInputs?.keys, <String>['source-1', 'source-2']);
      expect(
        (result as EngineSuccess<DerivedResultDraft>).value.parents,
        <QueryResultRef>[direct.ref, imported.ref],
      );
    },
  );

  test(
    'combines a complete provider cursor chain before D04 evaluation',
    () async {
      final stored = StoredTransformPipeline(
        projectId: 'project-1',
        pipelineId: 'pipeline-1',
        projectRevision: 3,
        plan: _plan(operator: 'select'),
      );
      final first = _inputLease(partial: true, continuation: 'cursor-page-2');
      final second = _nextInputLease(first);
      final results = _Results()
        ..lease = first
        ..additionalLeases[second.ref.value] = second;
      final transformation = _Transformation();
      final evaluator = AuthorizedDerivedResultEvaluator(
        pipelineResolver: RepositoryCurrentTransformPipelineResolver(
          repository: _Repository(stored),
        ),
        transformation: transformation,
      );

      final result = await evaluator.deriveAuthorized(
        identity: stored.identity,
        callerPlan: _plan(operator: 'select'),
        declaredInputs: {
          'source-1': [first, second],
        },
        results: results,
        context: _context(),
      );

      expect(result, isA<EngineSuccess<DerivedResultDraft>>());
      final combined = transformation.lastInput!;
      expect(combined.maskedBatchForErrorAwareProcessing.rows, hasLength(2));
      expect(combined.complete, isTrue);
      expect(
        (result as EngineSuccess<DerivedResultDraft>).value.parents,
        <QueryResultRef>[first.ref, second.ref],
      );
    },
  );
}

TransformPlan _plan({required String operator, int revision = 1}) =>
    TransformPlan(
      schemaVersion: 2,
      revision: revision,
      declaredInputs: const ['source-1'],
      steps: [
        TransformStep.structured(
          id: 'step-1',
          operator: operator,
          structuredArgs: const {},
          inputRefs: const [
            TransformInputRef(kind: TransformInputKind.source, id: 'source-1'),
          ],
        ),
      ],
    );

TransformPlan _compositePlan() => TransformPlan(
  schemaVersion: 2,
  revision: 1,
  declaredInputs: const <String>['source-1', 'source-2'],
  steps: const <TransformStep>[],
);

OperationContext _context() => OperationContext(
  correlationId: 'derive',
  cancellation: CancellationToken(),
  deadline: DateTime.now().toUtc().add(const Duration(minutes: 1)),
  projectId: 'project-1',
  principalId: 'principal-1',
  sourceScope: const ['source-1'],
  modelRevision: 1,
);

OperationContext _compositeContext() => OperationContext(
  correlationId: 'derive-composite',
  cancellation: CancellationToken(),
  deadline: DateTime.now().toUtc().add(const Duration(minutes: 1)),
  projectId: 'project-1',
  principalId: 'principal-1',
  sourceScope: const <String>['source-1', 'source-2'],
  modelRevision: 1,
);

final class _Repository implements TransformPipelineRepositoryPort {
  _Repository(this.stored);
  StoredTransformPipeline stored;
  @override
  Future<EngineResult<StoredTransformPipeline>> loadPipeline(
    String id,
    OperationContext context,
  ) async => EngineResult.success(stored);
  @override
  Future<EngineResult<StoredTransformPipeline>> savePipeline(
    String id,
    TransformPlan plan,
    int? expectedPipelineRevision,
    int expectedProjectRevision,
    OperationContext context,
  ) async => EngineResult.success(stored);
}

final class _Results implements ErrorAwareQueryResultsPort {
  int resolveCalls = 0;
  late ResultPageLease lease;
  final Map<String, ResultPageLease> additionalLeases = {};
  @override
  Future<EngineResult<ResultPageLease>> resolveCurrentResultPage(
    QueryResultRef ref,
    OperationContext context,
  ) async {
    resolveCalls++;
    final value = ref.value == lease.ref.value
        ? lease
        : additionalLeases[ref.value];
    return value == null
        ? const EngineResult.failure(
            EngineFailure(code: 'missing', message: 'missing'),
          )
        : EngineResult.success(value);
  }

  @override
  Future<EngineResult<void>> revalidateResult(
    QueryResultRef ref,
    OperationContext context,
  ) async => const EngineResult.success(null);
  @override
  Future<EngineResult<QueryResultOwnershipRef>> retainResultOwnership(
    QueryResultRef ref,
    OperationContext context,
  ) async => const EngineResult.failure(
    EngineFailure(code: 'unused', message: 'unused'),
  );
  @override
  Future<EngineResult<void>> releaseResultOwnership(
    QueryResultOwnershipRef ownership,
    OperationContext context,
  ) async => const EngineResult.success(null);
  @override
  Stream<EngineResult<QueryResultRef>> deriveAuthorized(
    TransformPlanIdentity identity,
    TransformPlan plan,
    Map<String, List<QueryResultRef>> declaredInputs,
    OperationContext context,
  ) async* {}
  @override
  Stream<EngineResult<QueryResultRef>> executeWithProvenance(
    AuthorizedPlan plan,
    OperationContext context,
  ) async* {}
  @override
  Future<EngineResult<QueryResultLease>> resolveCurrentResult(
    QueryResultRef ref,
    OperationContext context,
  ) async => const EngineResult.failure(
    EngineFailure(code: 'unused', message: 'unused'),
  );
  @override
  Future<EngineResult<void>> releaseResult(
    QueryResultRef ref,
    OperationContext context,
  ) async => const EngineResult.success(null);
  @override
  Stream<QueryResultRevocation> watchRevocations(
    OperationContext context,
  ) async* {}
}

final class _Transformation implements ErrorAwareTransformationPort {
  void Function()? onEvaluate;
  ErrorAwareResultPage? lastInput;
  Map<String, ErrorAwareResultPage>? lastInputs;
  ErrorAwareResultPage? output;
  @override
  Stream<EngineResult<ErrorAwareResultPage>> evaluateErrorAware(
    TransformPlan plan,
    Map<String, ErrorAwareResultPage> declaredInputs,
    OperationContext context,
  ) async* {
    onEvaluate?.call();
    lastInputs = declaredInputs;
    lastInput = declaredInputs.values.first;
    yield EngineResult.success(output ?? lastInput!);
  }
}

ResultPageLease _inputLease({
  bool partial = false,
  String? continuation,
  bool withCatalogGrants = false,
}) {
  const generation = SourceGenerationStamp(
    projectId: 'project-1',
    profileId: 'profile-1',
    incarnationId: '0123456789abcdef0123456789abcdef',
    profileRevision: 1,
    sourceId: 'source-1',
  );
  final privacy = SourcePrivacyStamp(
    generation: generation,
    label: SourcePrivacyLabel.internal,
    policyRevision: 1,
    labelRevision: 1,
    purposeId: 'dashboard',
    audienceId: 'analyst',
    evidenceId: 'evidence-1',
  );
  final page = ErrorAwareResultPage(
    maskedBatch: QueryBatch(
      columns: const [
        QueryColumn(id: 'column-1', name: 'Value', logicalType: 'text'),
      ],
      rows: const [
        [TextValue('ok')],
      ],
      partial: partial,
      continuation: continuation,
    ),
    issues: const [],
  );
  return ResultPageLease(
    ref: QueryResultRef('opaque_result_reference_001'),
    requestId: 'request-1',
    projectId: 'project-1',
    principalId: 'principal-1',
    roleId: null,
    modelRevision: 1,
    intent: ResultReadIntent.query,
    schemas: [
      ResultSchemaProvenance(
        session: const SessionRef('opaque_session_reference_001'),
        generation: generation,
        databaseId: 'database-1',
        schemaRevision: 1,
        schemaFingerprint: 'fingerprint-1',
        privacy: privacy,
        grants: [
          if (withCatalogGrants) ...[
            PermissionGrantRef('opaque_source_catalog_001'),
            PermissionGrantRef('opaque_database_catalog_001'),
          ],
          PermissionGrantRef('opaque_grant_reference_001'),
        ],
      ),
    ],
    authorizedColumnIds: const {'column-1'},
    parentResults: const [],
    page: page,
    expiresAt: DateTime.now().toUtc().add(const Duration(minutes: 1)),
    executionId: 'execution-identifier-001',
    queryPlanIdentity: QueryPlanIdentity(
      planId: 'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA',
      revision: 1,
      schemaFingerprint: 'fingerprint-1',
    ),
  );
}

ResultPageLease _nextInputLease(ResultPageLease first) {
  final previous = first.page.maskedBatchForErrorAwareProcessing;
  final page = ErrorAwareResultPage(
    maskedBatch: QueryBatch(
      partial: false,
      columns: previous.columns,
      rows: const [
        [TextValue('next')],
      ],
    ),
    issues: const [],
  );
  return ResultPageLease(
    ref: QueryResultRef('opaque_result_reference_002'),
    requestId: first.requestId,
    projectId: first.projectId,
    principalId: first.principalId,
    roleId: first.roleId,
    modelRevision: first.modelRevision,
    intent: first.intent,
    schemas: first.schemas,
    authorizedColumnIds: first.authorizedColumnIds,
    parentResults: const [],
    page: page,
    expiresAt: first.expiresAt,
    executionId: first.executionId,
    pageOrdinal: 1,
    requestedCursor: previous.continuation,
    queryPlanIdentity: first.queryPlanIdentity,
  );
}

ResultPageLease _inputLeaseForSecondSource() {
  const generation = SourceGenerationStamp(
    projectId: 'project-1',
    profileId: 'profile-2',
    incarnationId: 'fedcba9876543210fedcba9876543210',
    profileRevision: 1,
    sourceId: 'source-2',
  );
  final privacy = SourcePrivacyStamp(
    generation: generation,
    label: SourcePrivacyLabel.internal,
    policyRevision: 1,
    labelRevision: 1,
    purposeId: 'dashboard',
    audienceId: 'analyst',
    evidenceId: 'evidence-2',
  );
  return ResultPageLease(
    ref: QueryResultRef('opaque_result_reference_002'),
    requestId: 'request-2',
    projectId: 'project-1',
    principalId: 'principal-1',
    roleId: null,
    modelRevision: 1,
    intent: ResultReadIntent.importData,
    schemas: <ResultSchemaProvenance>[
      ResultSchemaProvenance(
        session: const SessionRef('opaque_session_reference_002'),
        generation: generation,
        databaseId: 'database-2',
        schemaRevision: 1,
        schemaFingerprint: 'fingerprint-2',
        privacy: privacy,
        grants: <PermissionGrantRef>[
          PermissionGrantRef('opaque_grant_reference_002'),
        ],
      ),
    ],
    authorizedColumnIds: const <String>{'column-1'},
    parentResults: const <QueryResultRef>[],
    page: ErrorAwareResultPage(
      maskedBatch: QueryBatch(
        columns: const <QueryColumn>[
          QueryColumn(id: 'column-1', name: 'Value', logicalType: 'text'),
        ],
        rows: const <List<TypedValue>>[
          <TypedValue>[TextValue('ok')],
        ],
        partial: false,
      ),
      issues: const <ResultCellIssue>[],
    ),
    expiresAt: DateTime.now().toUtc().add(const Duration(minutes: 1)),
    executionId: 'execution-identifier-002',
  );
}

_CompositeAuthority _compositeAuthority(
  List<ResultPageLease> pages, {
  String? denyGrantSource,
  String? denyPrivacySource,
}) {
  final grants = <String, PermissionGrantSnapshot>{};
  final privacy = <String, SourcePrivacyStamp>{};
  for (final page in pages) {
    for (final schema in page.schemas) {
      final source = schema.generation.sourceId!;
      privacy[source] = schema.privacy;
      final operation = page.intent == ResultReadIntent.importData
          ? ReadPermissionOperations.importRead
          : ReadPermissionOperations.queryRead;
      for (final ref in schema.grants) {
        final kind = ref.value.contains('source_catalog')
            ? ReadPermissionOperations.sourceResource
            : ref.value.contains('database_catalog')
                ? ReadPermissionOperations.databaseResource
                : ReadPermissionOperations.tableResource;
        final id = kind == ReadPermissionOperations.sourceResource
            ? source
            : kind == ReadPermissionOperations.databaseResource
                ? schema.databaseId
                : 'table-$source';
        grants[ref.value] = PermissionGrantSnapshot(
          ref: ref,
          session: schema.session,
          generation: schema.generation,
          principalId: page.principalId,
          roleId: page.roleId,
          scope: RequiredScope(
            schemaVersion: 1,
            resource: SecurityResource(
              kind: kind,
              id: id,
            ),
            operations: <String>[
              kind == ReadPermissionOperations.tableResource
                  ? operation
                  : ReadPermissionOperations.catalogRead,
            ],
          ),
          policyRevision: 1,
          grantRevision: 1,
          checkedAt: DateTime.now().toUtc(),
          expiresAt: DateTime.now().toUtc().add(const Duration(seconds: 20)),
        );
      }
    }
  }
  return _CompositeAuthority(
    permissions: _CompositePermissions(grants, denyGrantSource),
    privacy: _CompositePrivacy(privacy, denyPrivacySource),
  );
}

final class _CompositeAuthority {
  const _CompositeAuthority({required this.permissions, required this.privacy});
  final _CompositePermissions permissions;
  final _CompositePrivacy privacy;
}

final class _CompositePermissions implements PermissionAuthorizationPort {
  _CompositePermissions(this.grants, this.denySource);
  final Map<String, PermissionGrantSnapshot> grants;
  final String? denySource;

  @override
  Future<EngineResult<PermissionGrantRef>> authorizeRead(
    SessionRef session,
    RequiredScope scope,
    OperationContext context,
  ) async => const EngineResult.failure(
    EngineFailure(code: 'unused', message: 'unused'),
  );

  @override
  Future<EngineResult<PermissionGrantSnapshot>> resolveCurrentGrant(
    PermissionGrantRef grant,
    OperationContext context,
  ) async {
    final snapshot = grants[grant.value];
    if (snapshot == null || snapshot.generation.sourceId == denySource) {
      return const EngineResult.failure(
        EngineFailure(code: 'grant.denied', message: 'Denied.'),
      );
    }
    return EngineResult.success(snapshot);
  }
}

final class _CompositePrivacy implements SourcePrivacyAuthority {
  const _CompositePrivacy(this.stamps, this.denySource);
  final Map<String, SourcePrivacyStamp> stamps;
  final String? denySource;

  @override
  Future<SourcePrivacyStamp?> resolveCurrent(
    SourceGenerationStamp generation,
    OperationContext context,
  ) async => stamps[generation.sourceId];

  @override
  Future<SourcePrivacyAuthorization> authorizeMaterialization(
    SourcePrivacyStamp stamp,
    OperationContext context,
  ) async => SourcePrivacyAuthorization(
    state: stamp.generation.sourceId == denySource
        ? SourcePrivacyAuthorizationState.denied
        : SourcePrivacyAuthorizationState.granted,
    evidenceId: stamp.evidenceId,
    policyRevision: stamp.policyRevision,
  );
}
