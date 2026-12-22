import 'dart:async';

import 'package:dashboard_connection_engine/src/modes/query_mode_policy.dart';
import 'package:dashboard_query_engine/src/authorized_derived_result_evaluator.dart';
import 'package:dashboard_query_engine/src/current_transform_pipeline_resolver.dart';
import 'package:dashboard_query_engine/src/registered_query_derivation.dart';
import 'package:dashboard_query_engine/src/registered_query_lineage.dart';
import 'package:dashboard_query_engine/src/registered_query_results.dart';
import 'package:dashboard_security_engine/security_engine.dart';
import 'package:test/test.dart';

void main() {
  test('snapshots ordered page chains for a declared input', () {
    final result = RegisteredQueryDerivation.snapshotInputs(
      identity: TransformPlanIdentity(
        pipelineId: 'pipeline-1',
        revision: 2,
        schemaVersion: 2,
      ),
      plan: _plan(),
      declaredInputs: <String, List<QueryResultRef>>{
        'source-1': <QueryResultRef>[
          QueryResultRef('opaque_result_reference_page_001'),
          QueryResultRef('opaque_result_reference_page_002'),
        ],
      },
    );

    expect(result, isA<EngineSuccess<Map<String, List<QueryResultRef>>>>());
    final inputs =
        (result as EngineSuccess<Map<String, List<QueryResultRef>>>).value;
    expect(inputs['source-1']!.map((ref) => ref.value), <String>[
      'opaque_result_reference_page_001',
      'opaque_result_reference_page_002',
    ]);
  });

  test('privacy denial happens before resolving any input page', () async {
    final fixture = await _PreflightFixture.create(
      denyPrivacySource: 'source-2',
    );
    final resolves = <String>[];
    final derivation = fixture.derivation((ref, context) {
      resolves.add(ref.value);
      return fixture.results.resolveCurrentResultPage(ref, context);
    });
    final result = await derivation.derive(
      identity: fixture.stored.identity,
      plan: fixture.stored.plan,
      declaredInputs: fixture.refs,
      results: fixture.results,
      context: fixture.context,
    );

    expect(result, isA<EngineFailed<QueryResultRef>>());
    expect(resolves, isEmpty);
  });

  test('grant denial happens before resolving any input page', () async {
    final fixture = await _PreflightFixture.create(denyGrantSource: 'source-2');
    final resolves = <String>[];
    final derivation = fixture.derivation((ref, context) {
      resolves.add(ref.value);
      return fixture.results.resolveCurrentResultPage(ref, context);
    });
    final result = await derivation.derive(
      identity: fixture.stored.identity,
      plan: fixture.stored.plan,
      declaredInputs: fixture.refs,
      results: fixture.results,
      context: fixture.context,
    );

    expect(result, isA<EngineFailed<QueryResultRef>>());
    expect(resolves, isEmpty);
  });
}

TransformPlan _plan() => TransformPlan(
  schemaVersion: 2,
  revision: 2,
  declaredInputs: const <String>['source-1'],
  steps: <TransformStep>[
    TransformStep.structured(
      id: 'step-1',
      operator: 'selectColumns',
      structuredArgs: const <String, TransformArgument>{},
      inputRefs: const <TransformInputRef>[
        TransformInputRef(kind: TransformInputKind.source, id: 'source-1'),
      ],
    ),
  ],
);

final class _PreflightFixture {
  _PreflightFixture({
    required this.stored,
    required this.results,
    required this.context,
    required this.refs,
    required this.authority,
  });

  final StoredTransformPipeline stored;
  final RegisteredQueryResults results;
  final OperationContext context;
  final Map<String, List<QueryResultRef>> refs;
  final _PreflightAuthority authority;

  static Future<_PreflightFixture> create({
    String? denyPrivacySource,
    String? denyGrantSource,
  }) async {
    final context = OperationContext(
      correlationId: 'pre-read',
      cancellation: CancellationToken(),
      deadline: DateTime.now().toUtc().add(const Duration(minutes: 1)),
      projectId: 'project-1',
      principalId: 'principal-1',
      roleId: 'role-1',
      sourceScope: const ['source-1', 'source-2'],
      modelRevision: 1,
    );
    final first = _preflightPage('source-1', 1);
    final second = _preflightPage('source-2', 2);
    final results = RegisteredQueryResults(
      reauthorize: (page, context) async =>
          const EngineResult<void>.success(null),
    );
    await results.registerCurrentPage(first, _sourceContext('source-1'));
    await results.registerCurrentPage(second, _sourceContext('source-2'));
    final plan = TransformPlan(
      schemaVersion: 2,
      revision: 1,
      declaredInputs: const ['source-1', 'source-2'],
      steps: const [],
    );
    final stored = StoredTransformPipeline(
      projectId: 'project-1',
      pipelineId: 'preflight-pipeline',
      projectRevision: 1,
      plan: plan,
    );
    final authority = _PreflightAuthority(
      [first, second],
      denyPrivacySource: denyPrivacySource,
      denyGrantSource: denyGrantSource,
    );
    return _PreflightFixture(
      stored: stored,
      results: results,
      context: context,
      refs: <String, List<QueryResultRef>>{
        'source-1': <QueryResultRef>[first.ref],
        'source-2': <QueryResultRef>[second.ref],
      },
      authority: authority,
    );
  }

  RegisteredQueryDerivation derivation(ResolveLineageResult resolveInput) {
    final evaluator = AuthorizedDerivedResultEvaluator(
      pipelineResolver: RepositoryCurrentTransformPipelineResolver(
        repository: _PreflightPipelineRepository(stored),
      ),
      transformation: _PreflightTransformation(),
      compositeModePolicy: const QueryModePolicy(),
      permissionAuthorization: authority,
      sourcePrivacyPolicy: SourcePrivacyPolicy(authority),
    );
    return RegisteredQueryDerivation(
      evaluator: evaluator,
      registerPage: (page, context) async => EngineResult.success(page.ref),
      resolveExpiry: (parents, context) =>
          DateTime.now().toUtc().add(const Duration(seconds: 20)),
      resolveInput: resolveInput,
    );
  }
}

ResultPageLease _preflightPage(String sourceId, int ordinal) {
  final generation = SourceGenerationStamp(
    projectId: 'project-1',
    profileId: 'profile-$ordinal',
    incarnationId: ordinal == 1
        ? '0123456789abcdef0123456789abcdef'
        : 'fedcba9876543210fedcba9876543210',
    profileRevision: 1,
    sourceId: sourceId,
  );
  final stamp = SourcePrivacyStamp(
    generation: generation,
    label: SourcePrivacyLabel.internal,
    policyRevision: 1,
    labelRevision: 1,
    purposeId: 'dashboard',
    audienceId: 'analyst',
    evidenceId: 'privacy-$sourceId',
  );
  final grantRef = PermissionGrantRef(
    'preflight_grant_reference_0000000$ordinal',
  );
  final now = DateTime.now().toUtc();
  return ResultPageLease(
    ref: QueryResultRef('preflight_result_reference_0000000$ordinal'),
    requestId: 'request-$ordinal',
    projectId: 'project-1',
    principalId: 'principal-1',
    roleId: 'role-1',
    modelRevision: 1,
    intent: ResultReadIntent.query,
    schemas: <ResultSchemaProvenance>[
      ResultSchemaProvenance(
        session: SessionRef('preflight_session_reference_000$ordinal'),
        generation: generation,
        databaseId: 'database-$ordinal',
        schemaRevision: 1,
        schemaFingerprint: 'fingerprint-$ordinal',
        privacy: stamp,
        grants: <PermissionGrantRef>[grantRef],
      ),
    ],
    authorizedColumnIds: <String>{'column-$ordinal'},
    parentResults: const <QueryResultRef>[],
    page: ErrorAwareResultPage(
      maskedBatch: QueryBatch(
        columns: <QueryColumn>[
          QueryColumn(
            id: 'column-$ordinal',
            name: 'Column $ordinal',
            logicalType: 'integer',
          ),
        ],
        rows: <List<TypedValue>>[
          <TypedValue>[IntegerValue(ordinal)],
        ],
        partial: false,
      ),
      issues: const <ResultCellIssue>[],
    ),
    expiresAt: now.add(const Duration(seconds: 30)),
    queryPlanIdentity: QueryPlanIdentity(
      planId: 'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA',
      revision: 1,
      schemaFingerprint: 'fingerprint-$ordinal',
    ),
  );
}

OperationContext _sourceContext(String sourceId) => OperationContext(
  correlationId: 'pre-read-register',
  cancellation: CancellationToken(),
  deadline: DateTime.now().toUtc().add(const Duration(minutes: 1)),
  projectId: 'project-1',
  principalId: 'principal-1',
  roleId: 'role-1',
  sourceScope: <String>[sourceId],
  modelRevision: 1,
);

final class _PreflightAuthority
    implements PermissionAuthorizationPort, SourcePrivacyAuthority {
  _PreflightAuthority(
    List<ResultPageLease> pages, {
    this.denyPrivacySource,
    this.denyGrantSource,
  }) {
    for (final page in pages) {
      final schema = page.schemas.single;
      privacy[schema.generation.sourceId!] = schema.privacy;
      final now = DateTime.now().toUtc();
      grants[schema.grants.single.value] = PermissionGrantSnapshot(
        ref: schema.grants.single,
        session: schema.session,
        generation: schema.generation,
        principalId: page.principalId,
        roleId: page.roleId,
        scope: RequiredScope(
          schemaVersion: 1,
          resource: SecurityResource(
            kind: ReadPermissionOperations.tableResource,
            id: 'table-${schema.generation.sourceId}',
          ),
          operations: const [ReadPermissionOperations.queryRead],
        ),
        policyRevision: 1,
        grantRevision: 1,
        checkedAt: now,
        expiresAt: now.add(const Duration(seconds: 20)),
      );
    }
  }

  final Map<String, PermissionGrantSnapshot> grants = {};
  final Map<String, SourcePrivacyStamp> privacy = {};
  final String? denyPrivacySource;
  final String? denyGrantSource;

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
    if (snapshot == null || snapshot.generation.sourceId == denyGrantSource) {
      return const EngineResult.failure(
        EngineFailure(code: 'grant.denied', message: 'Denied'),
      );
    }
    return EngineResult.success(snapshot);
  }

  @override
  Future<SourcePrivacyStamp?> resolveCurrent(
    SourceGenerationStamp generation,
    OperationContext context,
  ) async => privacy[generation.sourceId];

  @override
  Future<SourcePrivacyAuthorization> authorizeMaterialization(
    SourcePrivacyStamp stamp,
    OperationContext context,
  ) async => SourcePrivacyAuthorization(
    state: stamp.generation.sourceId == denyPrivacySource
        ? SourcePrivacyAuthorizationState.denied
        : SourcePrivacyAuthorizationState.granted,
    evidenceId: stamp.evidenceId,
    policyRevision: stamp.policyRevision,
  );
}

final class _PreflightPipelineRepository
    implements TransformPipelineRepositoryPort {
  const _PreflightPipelineRepository(this.stored);
  final StoredTransformPipeline stored;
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

final class _PreflightTransformation implements ErrorAwareTransformationPort {
  @override
  Stream<EngineResult<ErrorAwareResultPage>> evaluateErrorAware(
    TransformPlan plan,
    Map<String, ErrorAwareResultPage> declaredInputs,
    OperationContext context,
  ) async* {
    yield const EngineResult.failure(
      EngineFailure(code: 'unexpected', message: 'Unexpected evaluation.'),
    );
  }
}
