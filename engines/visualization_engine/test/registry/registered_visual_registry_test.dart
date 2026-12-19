import 'dart:async';

import 'package:dashboard_contracts/dashboard_contracts.dart';
import 'package:dashboard_visualization_engine/src/registry/registered_visual_registry.dart';
import 'package:test/test.dart';

void main() {
  late VisualSpec spec;
  late OperationContext context;
  late QueryResultRef resultRef;
  late _FakeResultsPort results;
  late Map<String, VisualSpec> currentSpecs;
  late RegisteredVisualRegistry registry;

  setUp(() {
    spec = _tableSpec();
    context = OperationContext(
      correlationId: 'request-1',
      cancellation: CancellationToken(),
      deadline: DateTime.now().toUtc().add(const Duration(seconds: 15)),
      projectId: 'project-1',
      principalId: 'principal-1',
      sourceScope: const <String>['source-1'],
      modelRevision: 4,
    );
    resultRef = QueryResultRef('0123456789abcdef0123456789abcdef');
    results = _FakeResultsPort(<String, ResultPageLease>{});
    currentSpecs = <String, VisualSpec>{spec.id: spec};
    registry = RegisteredVisualRegistry(
      resultsPort: results,
      currentSpecResolver: (id, _) async => currentSpecs[id],
    );
  });

  tearDown(() => results.close());

  test('rejects forged references and a stale visual revision', () async {
    final forged = await registry.prepareRegistered(
      spec,
      Stream<QueryResultRef>.value(resultRef),
      context,
    );
    expect(forged, isA<EngineFailed<RegisteredVisualRef>>());

    final next = _tableSpec(revision: 2);
    currentSpecs[next.id] = next;
    final stale = await registry.prepareRegistered(
      spec,
      Stream<QueryResultRef>.value(resultRef),
      context,
    );
    expect(stale, isA<EngineFailed<RegisteredVisualRef>>());
    expect(results.resolveCalls, 0);
  });

  test('table registration preserves only the safe masked issue record', () async {
    results.pages[resultRef.value] = _lease(
      resultRef,
      batch: QueryBatch(
        columns: const <QueryColumn>[QueryColumn(id: 'label', name: 'Label', logicalType: 'text')],
        rows: const <List<TypedValue>>[<TypedValue>[NullValue()]],
        partial: false,
      ),
      issues: const <ResultCellIssue>[
        ResultCellIssue(rowIndex: 0, columnId: 'label', code: 'conversion.invalid'),
      ],
    );

    final registered = await registry.prepareRegistered(
      spec,
      Stream<QueryResultRef>.value(resultRef),
      context,
    );
    expect(registered, isA<EngineSuccess<RegisteredVisualRef>>());
    final ref = (registered as EngineSuccess<RegisteredVisualRef>).value;
    final resolved = await registry.resolveCurrentVisual(ref, context);
    expect(resolved, isA<EngineSuccess<RegisteredVisualLease>>());
    final data = (resolved as EngineSuccess<RegisteredVisualLease>).value.data;
    expect(data.fields['kind'], 'table');
    expect(data.fields['issues'], hasLength(1));
    final issue = (data.fields['issues']! as List).single as Map;
    expect(issue['code'], 'conversion.invalid');
    expect(issue.containsKey('providerMessage'), isFalse);
  });

  test('immediately invalidates visuals on an input result revocation', () async {
    results.pages[resultRef.value] = _lease(resultRef);
    final registered = await registry.prepareRegistered(
      spec,
      Stream<QueryResultRef>.value(resultRef),
      context,
    );
    final ref = (registered as EngineSuccess<RegisteredVisualRef>).value;
    results.revoke(resultRef);
    final resolved = await registry.resolveCurrentVisual(ref, context);
    expect(resolved, isA<EngineFailed<RegisteredVisualLease>>());
    expect(results.releasedOwnershipCount, 1);
  });

  test('releasing a visual releases its consumer ownership only', () async {
    results.pages[resultRef.value] = _lease(resultRef);
    final registered = await registry.prepareRegistered(
      spec,
      Stream<QueryResultRef>.value(resultRef),
      context,
    );
    final ref = (registered as EngineSuccess<RegisteredVisualRef>).value;

    final released = await registry.releaseVisual(ref, context);

    expect(released, isA<EngineSuccess<void>>());
    expect(results.releasedOwnershipCount, 1);
    expect(results.revoked, isEmpty);
  });

  test('table projection binds and combines the full page chain', () async {
    final nextRef = QueryResultRef('result-page-2-opaque-reference-001');
    results.pages[resultRef.value] = _lease(
      resultRef,
      batch: QueryBatch(
        columns: const <QueryColumn>[
          QueryColumn(id: 'label', name: 'Label', logicalType: 'text'),
        ],
        rows: const <List<TypedValue>>[<TypedValue>[TextValue('North')]],
        continuation: 'opaque-next-page-cursor-001',
        partial: true,
      ),
      executionId: 'execution-identity-00000001',
    );
    results.pages[nextRef.value] = _lease(
      nextRef,
      batch: QueryBatch(
        columns: const <QueryColumn>[
          QueryColumn(id: 'label', name: 'Label', logicalType: 'text'),
        ],
        rows: const <List<TypedValue>>[<TypedValue>[TextValue('South')]],
        partial: false,
      ),
      executionId: 'execution-identity-00000001',
      pageOrdinal: 1,
      requestedCursor: 'opaque-next-page-cursor-001',
    );

    final registered = await registry.prepareRegistered(
      spec,
      Stream<QueryResultRef>.fromIterable(<QueryResultRef>[resultRef, nextRef]),
      context,
    );

    expect(registered, isA<EngineSuccess<RegisteredVisualRef>>());
    final ref = (registered as EngineSuccess<RegisteredVisualRef>).value;
    final visual = await registry.resolveCurrentVisual(ref, context);
    final lease = (visual as EngineSuccess<RegisteredVisualLease>).value;
    expect(lease.results, <QueryResultRef>[resultRef, nextRef]);
    expect(lease.data.fields['sourcePageCount'], 2);
    expect(lease.data.fields['state'], 'ready');
    await registry.releaseVisual(ref, context);
    expect(results.releasedOwnershipCount, 2);
  });

  test('registers table, matrix, and chart projectors by default', () {
    expect(
      RegisteredVisualRegistry.defaultPageProjectors.keys.toSet(),
      <String>{'table', 'matrix'},
    );
    expect(
      RegisteredVisualRegistry.defaultProjectors.keys.toSet(),
      containsAll(<String>{'column', 'line', 'combo', 'map'}),
    );
  });

  test('registers derived results through their current transform lineage', () async {
    final parent = QueryResultRef('parent-result-reference-00000001');
    results.pages[parent.value] = _lease(parent);
    results.pages[resultRef.value] = _lease(
      resultRef,
      parents: <QueryResultRef>[parent],
      omitQueryPlanIdentity: true,
      transformPlanIdentity: _transformIdentity(),
    );

    final registered = await registry.prepareRegistered(
      spec,
      Stream<QueryResultRef>.value(resultRef),
      context,
    );

    expect(registered, isA<EngineSuccess<RegisteredVisualRef>>());
    expect(results.resolveCalls, 2);
    final visual = (registered as EngineSuccess<RegisteredVisualRef>).value;
    final lease = await registry.resolveCurrentVisual(visual, context);
    expect(lease, isA<EngineSuccess<RegisteredVisualLease>>());
    expect(
      (lease as EngineSuccess<RegisteredVisualLease>).value.results,
      <QueryResultRef>[resultRef],
    );
  });

  test('binds derived continuation pages to one transform and parent chain', () async {
    final parent = QueryResultRef('parent-result-reference-00000006');
    final nextRef = QueryResultRef('derived-result-page-000000000000002');
    final transform = _transformIdentity();
    results.pages[parent.value] = _lease(parent);
    results.pages[resultRef.value] = _lease(
      resultRef,
      batch: QueryBatch(
        columns: const <QueryColumn>[
          QueryColumn(id: 'label', name: 'Label', logicalType: 'text'),
        ],
        rows: const <List<TypedValue>>[<TypedValue>[TextValue('North')]],
        continuation: 'derived-next-page-cursor-0001',
        partial: true,
      ),
      parents: <QueryResultRef>[parent],
      omitQueryPlanIdentity: true,
      transformPlanIdentity: transform,
      executionId: 'derived-execution-00000001',
    );
    results.pages[nextRef.value] = _lease(
      nextRef,
      batch: QueryBatch(
        columns: const <QueryColumn>[
          QueryColumn(id: 'label', name: 'Label', logicalType: 'text'),
        ],
        rows: const <List<TypedValue>>[<TypedValue>[TextValue('South')]],
        partial: false,
      ),
      parents: <QueryResultRef>[parent],
      omitQueryPlanIdentity: true,
      transformPlanIdentity: transform,
      executionId: 'derived-execution-00000001',
      pageOrdinal: 1,
      requestedCursor: 'derived-next-page-cursor-0001',
    );

    final registered = await registry.prepareRegistered(
      spec,
      Stream<QueryResultRef>.fromIterable(<QueryResultRef>[resultRef, nextRef]),
      context,
    );

    expect(registered, isA<EngineSuccess<RegisteredVisualRef>>());
    final visual = (registered as EngineSuccess<RegisteredVisualRef>).value;
    final resolved = await registry.resolveCurrentVisual(visual, context);
    final lease = (resolved as EngineSuccess<RegisteredVisualLease>).value;
    expect(lease.data.fields['sourcePageCount'], 2);
    expect(lease.data.fields['state'], 'ready');

    await registry.releaseVisual(visual, context);
    results.pages[nextRef.value] = _lease(
      nextRef,
      batch: QueryBatch(
        columns: const <QueryColumn>[
          QueryColumn(id: 'label', name: 'Label', logicalType: 'text'),
        ],
        rows: const <List<TypedValue>>[<TypedValue>[TextValue('South')]],
        partial: false,
      ),
      parents: <QueryResultRef>[parent],
      omitQueryPlanIdentity: true,
      transformPlanIdentity: TransformPlanIdentity(
        pipelineId: 'pipeline-visual-fixture-001',
        revision: 3,
        schemaVersion: 2,
      ),
      executionId: 'derived-execution-00000001',
      pageOrdinal: 1,
      requestedCursor: 'derived-next-page-cursor-0001',
    );
    expect(
      await registry.prepareRegistered(
        spec,
        Stream<QueryResultRef>.fromIterable(<QueryResultRef>[resultRef, nextRef]),
        context,
      ),
      isA<EngineFailed<RegisteredVisualRef>>(),
    );
  });

  test('derived parent revocation hides the visual and releases ownership', () async {
    final parent = QueryResultRef('parent-result-reference-00000002');
    results.pages[parent.value] = _lease(parent);
    results.pages[resultRef.value] = _lease(
      resultRef,
      parents: <QueryResultRef>[parent],
      omitQueryPlanIdentity: true,
      transformPlanIdentity: _transformIdentity(),
    );
    final registered = await registry.prepareRegistered(
      spec,
      Stream<QueryResultRef>.value(resultRef),
      context,
    );
    final ref = (registered as EngineSuccess<RegisteredVisualRef>).value;

    results.revoke(parent);

    expect(
      await registry.resolveCurrentVisual(ref, context),
      isA<EngineFailed<RegisteredVisualLease>>(),
    );
    expect(results.releasedOwnershipCount, 1);
  });

  test('rejects missing, ambiguous, or incomplete result identities', () async {
    results.pages[resultRef.value] = _lease(
      resultRef,
      omitQueryPlanIdentity: true,
    );
    expect(
      await registry.prepareRegistered(
        spec,
        Stream<QueryResultRef>.value(resultRef),
        context,
      ),
      isA<EngineFailed<RegisteredVisualRef>>(),
    );

    final parent = QueryResultRef('parent-result-reference-00000003');
    results.pages[parent.value] = _lease(parent);
    results.pages[resultRef.value] = _lease(
      resultRef,
      parents: <QueryResultRef>[parent],
      transformPlanIdentity: _transformIdentity(),
    );
    expect(
      await registry.prepareRegistered(
        spec,
        Stream<QueryResultRef>.value(resultRef),
        context,
      ),
      isA<EngineFailed<RegisteredVisualRef>>(),
    );

    results.pages[resultRef.value] = _lease(
      resultRef,
      parents: <QueryResultRef>[parent],
      omitQueryPlanIdentity: true,
    );
    expect(
      await registry.prepareRegistered(
        spec,
        Stream<QueryResultRef>.value(resultRef),
        context,
      ),
      isA<EngineFailed<RegisteredVisualRef>>(),
    );
  });

  test('rejects cyclic derived-result parent references', () async {
    final parent = QueryResultRef('parent-result-reference-00000004');
    final transform = _transformIdentity();
    results.pages[resultRef.value] = _lease(
      resultRef,
      parents: <QueryResultRef>[parent],
      omitQueryPlanIdentity: true,
      transformPlanIdentity: transform,
    );
    results.pages[parent.value] = _lease(
      parent,
      parents: <QueryResultRef>[resultRef],
      omitQueryPlanIdentity: true,
      transformPlanIdentity: transform,
    );

    expect(
      await registry.prepareRegistered(
        spec,
        Stream<QueryResultRef>.value(resultRef),
        context,
      ),
      isA<EngineFailed<RegisteredVisualRef>>(),
    );
  });

  test('rejects a parent result owned by another principal', () async {
    final parent = QueryResultRef('parent-result-reference-00000005');
    results.pages[parent.value] = _lease(
      parent,
      principalId: 'principal-2',
    );
    results.pages[resultRef.value] = _lease(
      resultRef,
      parents: <QueryResultRef>[parent],
      omitQueryPlanIdentity: true,
      transformPlanIdentity: _transformIdentity(),
    );

    expect(
      await registry.prepareRegistered(
        spec,
        Stream<QueryResultRef>.value(resultRef),
        context,
      ),
      isA<EngineFailed<RegisteredVisualRef>>(),
    );
  });
}

VisualSpec _tableSpec({int revision = 1}) => VisualSpec(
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

ResultPageLease _lease(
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
      maskedBatch: batch ??
          QueryBatch(
            columns: const <QueryColumn>[
              QueryColumn(id: 'label', name: 'Label', logicalType: 'text'),
            ],
            rows: const <List<TypedValue>>[<TypedValue>[TextValue('North')]],
            partial: false,
          ),
      issues: issues,
    ),
    expiresAt: DateTime.now().toUtc().add(const Duration(seconds: 10)),
  );
}

TransformPlanIdentity _transformIdentity() => TransformPlanIdentity(
  pipelineId: 'pipeline-visual-fixture-001',
  revision: 2,
  schemaVersion: 2,
);

final class _FakeResultsPort implements ErrorAwareQueryResultsPort {
  _FakeResultsPort(this.pages);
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
