import 'package:dashboard_contracts/dashboard_contracts.dart';
import 'package:dashboard_query_engine/src/registered_query_results.dart';
import 'package:test/test.dart';

void main() {
  test('does not register a shape-only result without current authority', () async {
    final registry = RegisteredQueryResults();
    final value = _page('opaque_result_reference_001');
    final result = await registry.registerCurrentPage(value, _context());
    expect(result, isA<EngineFailed<QueryResultRef>>());
  });

  test('bounds retained result entries and bytes', () async {
    final registry = RegisteredQueryResults(
      maxEntries: 1,
      maxBytes: 4096,
      reauthorize: (page, context) async => const EngineResult.success(null),
    );
    final context = _context();
    await registry.registerCurrentPage(
      _page('opaque_result_first_001'), context);
    final second = await registry.registerCurrentPage(
      _page('opaque_result_second_001'), context);
    expect(second, isA<EngineFailed<QueryResultRef>>());
    expect((second as EngineFailed<QueryResultRef>).failure.code,
        'result.registry_capacity_exceeded');
    expect(registry.retainedBytes, lessThanOrEqualTo(4096));
  });

  test('resolves a registered R2 page and refuses lossy R1 lineage downgrade', () async {
    final registry = RegisteredQueryResults(
      reauthorize: (page, context) async => const EngineResult.success(null),
    );
    final value = _page('opaque_result_reference_001');
    final registered = await registry.registerCurrentPage(value, _context());
    expect(registered, isA<EngineSuccess<QueryResultRef>>());
    final reference = (registered as EngineSuccess<QueryResultRef>).value;
    expect(
      await registry.resolveCurrentResultPage(reference, _context()),
      isA<EngineSuccess<ResultPageLease>>(),
    );
    expect(
      await registry.resolveCurrentResult(reference, _context()),
      isA<EngineFailed<QueryResultLease>>(),
    );
  });

  test('releasing a result revokes its reference and scopes the event', () async {
    final registry = RegisteredQueryResults(
      reauthorize: (page, context) async => const EngineResult.success(null),
    );
    final context = _context();
    final parent = _page('opaque_result_parent_001');
    final registeredParent = await registry.registerCurrentPage(parent, context);
    final parentRef = (registeredParent as EngineSuccess<QueryResultRef>).value;

    final matchingEvents = <QueryResultRevocation>[];
    final foreignEvents = <QueryResultRevocation>[];
    final matching = registry.watchRevocations(context).listen(matchingEvents.add);
    final foreign = registry.watchRevocations(_context(principal: 'other'))
        .listen(foreignEvents.add);
    await registry.releaseResult(parentRef, context);
    expect(await registry.resolveCurrentResultPage(parentRef, context),
        isA<EngineFailed<ResultPageLease>>());
    expect(matchingEvents.map((event) => event.ref.value),
        contains(parentRef.value));
    expect(foreignEvents, isEmpty);
    await matching.cancel();
    await foreign.cancel();
  });

  test('denies preview pages as derived inputs', () async {
    final registry = RegisteredQueryResults(
      reauthorize: (page, context) async => const EngineResult.success(null),
    );
    final context = _context();
    final preview = _page(
      'opaque_preview_result_001',
      intent: ResultReadIntent.preview,
    );
    final registered = await registry.registerCurrentPage(preview, context);
    final ref = (registered as EngineSuccess<QueryResultRef>).value;
    final stream = registry.deriveAuthorized(
      _transformPlan(),
      {'source': [ref]},
      context,
    );
    final result = await stream.first;
    expect(result, isA<EngineFailed<QueryResultRef>>());
  });

  test('requires exact declared transform inputs before returning the plan ID blocker', () async {
    final registry = RegisteredQueryResults(
      reauthorize: (page, context) async => const EngineResult.success(null),
    );
    final context = _context();
    final registered = await registry.registerCurrentPage(
      _page('opaque_query_result_001'), context);
    final ref = (registered as EngineSuccess<QueryResultRef>).value;
    final plan = _transformPlan();

    final mismatched = await registry.deriveAuthorized(
      plan, {'other': [ref]}, context).first;
    expect(mismatched, isA<EngineFailed<QueryResultRef>>());
    expect((mismatched as EngineFailed<QueryResultRef>).failure.code,
        'result.declared_inputs_mismatch');

    final matching = await registry.deriveAuthorized(
      plan, {'source': [ref]}, context).first;
    expect(matching, isA<EngineFailed<QueryResultRef>>());
    expect((matching as EngineFailed<QueryResultRef>).failure.code,
        'result.transform_plan_identity_unavailable');
  });
}

OperationContext _context({String principal = 'user-1'}) => OperationContext(
  correlationId: 'read-request',
  cancellation: CancellationToken(),
  deadline: DateTime.now().toUtc().add(const Duration(minutes: 1)),
  projectId: 'project-1',
  principalId: principal,
  sourceScope: const ['source-1'],
  modelRevision: 7,
);

ResultPageLease _page(
  String reference, {
  ResultReadIntent intent = ResultReadIntent.query,
  List<QueryResultRef> parentResults = const [],
}) {
  final generation = SourceGenerationStamp(
    projectId: 'project-1',
    profileId: 'profile-1',
    incarnationId: 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa',
    profileRevision: 4,
    sourceId: 'source-1',
  );
  final privacy = SourcePrivacyStamp(
    generation: generation,
    label: SourcePrivacyLabel.internal,
    policyRevision: 3,
    labelRevision: 2,
    purposeId: 'dashboard.query',
    audienceId: 'analyst',
    evidenceId: 'privacy-evidence-001',
  );
  return ResultPageLease(
    ref: QueryResultRef(reference),
    requestId: 'request-1',
    projectId: 'project-1',
    principalId: 'user-1',
    roleId: null,
    modelRevision: 7,
    intent: intent,
    schemas: [
      ResultSchemaProvenance(
        session: const SessionRef('opaque_session_reference_001'),
        generation: generation,
        databaseId: 'database-1',
        schemaRevision: 9,
        schemaFingerprint: 'schema-fingerprint-1',
        privacy: privacy,
        grants: [PermissionGrantRef('opaque_grant_reference_001')],
      ),
    ],
    authorizedColumnIds: const {'column-1'},
    parentResults: parentResults,
    page: ErrorAwareResultPage(
      maskedBatch: QueryBatch(
        columns: const [
          QueryColumn(id: 'column-1', name: 'Value', logicalType: 'text'),
        ],
        rows: const [[TextValue('safe')]],
        partial: false,
      ),
      issues: const [],
    ),
    expiresAt: DateTime.now().toUtc().add(const Duration(seconds: 30)),
  );
}

TransformPlan _transformPlan() => TransformPlan(
  schemaVersion: 2,
  revision: 1,
  declaredInputs: const ['source'],
  steps: [
    TransformStep.structured(
      id: 'step-1',
      operator: 'select',
      structuredArgs: const {},
      inputRefs: const [
        TransformInputRef(kind: TransformInputKind.source, id: 'source'),
      ],
    ),
  ],
);
