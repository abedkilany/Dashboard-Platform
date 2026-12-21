import 'dart:async';

import 'package:dashboard_contracts/dashboard_contracts.dart';

VisualSpec visualRegistryTableSpec({int revision = 1}) => VisualSpec(
  id: 'visual-1',
  type: 'table',
  bindings: const <VisualBinding>[
    VisualBinding(role: 'column', columnId: 'label'),
  ],
  format: FormatSpec(schemaVersion: 1, fields: const <String, Object?>{}),
  style: VisualStyle(schemaVersion: 1, fields: const <String, Object?>{}),
  interaction: VisualInteraction(
    schemaVersion: 1,
    fields: const <String, Object?>{'selectionEnabled': false},
  ),
  revision: revision,
);

ResultPageLease visualRegistryLease(
  QueryResultRef ref, {
  QueryBatch? batch,
  List<ResultCellIssue> issues = const <ResultCellIssue>[],
  List<QueryResultRef> parents = const <QueryResultRef>[],
  bool omitQueryPlanIdentity = false,
  TransformPlanIdentity? transformPlanIdentity,
  String principalId = 'principal-1',
  String? executionId,
  int pageOrdinal = 0,
  String? requestedCursor,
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
    purposeId: 'purpose-1',
    audienceId: 'audience-1',
    evidenceId: 'evidence-1',
  );
  return ResultPageLease(
    ref: ref,
    requestId: 'request-1',
    projectId: 'project-1',
    principalId: principalId,
    roleId: null,
    modelRevision: 4,
    intent: ResultReadIntent.query,
    schemas: <ResultSchemaProvenance>[
      ResultSchemaProvenance(
        session: const SessionRef('session-1'),
        generation: generation,
        databaseId: 'database-1',
        schemaRevision: 1,
        schemaFingerprint: 'schema-1',
        privacy: privacy,
        grants: <PermissionGrantRef>[PermissionGrantRef('0123456789abcdef')],
      ),
    ],
    authorizedColumnIds: const <ColumnId>{'label'},
    parentResults: parents,
    queryPlanIdentity: omitQueryPlanIdentity
        ? null
        : QueryPlanIdentity(
            planId: 'query_plan_visual_fixture_001',
            revision: 1,
            schemaFingerprint: 'schema-fingerprint-1',
          ),
    transformPlanIdentity: transformPlanIdentity,
    executionId: executionId,
    pageOrdinal: pageOrdinal,
    requestedCursor: requestedCursor,
    page: ErrorAwareResultPage(
      maskedBatch:
          batch ??
          QueryBatch(
            columns: const <QueryColumn>[
              QueryColumn(id: 'label', name: 'Label', logicalType: 'text'),
            ],
            rows: const <List<TypedValue>>[
              <TypedValue>[TextValue('North')],
            ],
            partial: false,
          ),
      issues: issues,
    ),
    expiresAt: DateTime.now().toUtc().add(const Duration(seconds: 10)),
  );
}

TransformPlanIdentity createTransformIdentity() => TransformPlanIdentity(
  pipelineId: 'pipeline-visual-fixture-001',
  revision: 2,
  schemaVersion: 2,
);

final class FakeVisualRegistryResultsPort
    implements ErrorAwareQueryResultsPort {
  FakeVisualRegistryResultsPort(this.pages);
  final Map<String, ResultPageLease> pages;
  final Set<String> revoked = <String>{};
  final Set<String> ownerships = <String>{};
  int releasedOwnershipCount = 0;
  final StreamController<QueryResultRevocation> _revocations =
      StreamController<QueryResultRevocation>.broadcast();
  int resolveCalls = 0;

  void revoke(QueryResultRef ref) {
    revoked.add(ref.value);
    _revocations.add(
      QueryResultRevocation(
        ref: ref,
        reason: QueryResultRevocationReason.grantChanged,
      ),
    );
  }

  Future<void> close() => _revocations.close();

  @override
  Stream<EngineResult<QueryResultRef>> executeWithProvenance(
    AuthorizedPlan plan,
    OperationContext context,
  ) => const Stream<EngineResult<QueryResultRef>>.empty();

  @override
  Future<EngineResult<QueryResultLease>> resolveCurrentResult(
    QueryResultRef ref,
    OperationContext context,
  ) async => const EngineResult<QueryResultLease>.failure(
    EngineFailure(code: 'legacy_denied', message: 'R1 resolution is disabled.'),
  );

  @override
  Future<EngineResult<ResultPageLease>> resolveCurrentResultPage(
    QueryResultRef ref,
    OperationContext context,
  ) async {
    resolveCalls++;
    final page = pages[ref.value];
    return page == null
        ? const EngineResult<ResultPageLease>.failure(
            EngineFailure(code: 'unregistered', message: 'Unknown result ref.'),
          )
        : EngineResult<ResultPageLease>.success(page);
  }

  @override
  Future<EngineResult<QueryResultOwnershipRef>> retainResultOwnership(
    QueryResultRef ref,
    OperationContext context,
  ) async {
    if (!pages.containsKey(ref.value) || revoked.contains(ref.value)) {
      return const EngineResult<QueryResultOwnershipRef>.failure(
        EngineFailure(code: 'revoked', message: 'Result is revoked.'),
      );
    }
    final ownership = QueryResultOwnershipRef(
      'owner-${ownerships.length.toString().padLeft(16, '0')}',
    );
    ownerships.add(ownership.value);
    return EngineResult<QueryResultOwnershipRef>.success(ownership);
  }

  @override
  Future<EngineResult<void>> releaseResultOwnership(
    QueryResultOwnershipRef ownership,
    OperationContext context,
  ) async {
    if (ownerships.remove(ownership.value)) releasedOwnershipCount++;
    return const EngineResult<void>.success(null);
  }

  @override
  Stream<EngineResult<QueryResultRef>> deriveAuthorized(
    TransformPlanIdentity planIdentity,
    TransformPlan plan,
    Map<String, List<QueryResultRef>> declaredInputs,
    OperationContext context,
  ) => const Stream<EngineResult<QueryResultRef>>.empty();

  @override
  Future<EngineResult<void>> revalidateResult(
    QueryResultRef ref,
    OperationContext context,
  ) async => pages.containsKey(ref.value) && !revoked.contains(ref.value)
      ? const EngineResult<void>.success(null)
      : const EngineResult<void>.failure(
          EngineFailure(code: 'revoked', message: 'Result is revoked.'),
        );

  @override
  Stream<QueryResultRevocation> watchRevocations(OperationContext context) =>
      _revocations.stream;

  @override
  Future<EngineResult<void>> releaseResult(
    QueryResultRef ref,
    OperationContext context,
  ) async => const EngineResult<void>.success(null);
}
