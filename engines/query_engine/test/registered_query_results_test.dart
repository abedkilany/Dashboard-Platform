import 'dart:async';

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

  test('requires a registered query-plan identity for query results', () async {
    final registry = RegisteredQueryResults(
      reauthorize: (page, context) async => const EngineResult.success(null),
    );
    final result = await registry.registerCurrentPage(
      _page('opaque_result_without_plan_001', withPlanIdentity: false),
      _context(),
    );
    expect(result, isA<EngineFailed<QueryResultRef>>());
    expect(
      (result as EngineFailed<QueryResultRef>).failure.code,
      'result.registration_denied',
    );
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

  test('mismatched caller cannot revoke another caller result', () async {
    final registry = RegisteredQueryResults(
      reauthorize: (page, context) async => const EngineResult.success(null),
    );
    final ownerContext = _context();
    final registered = await registry.registerCurrentPage(
      _page('opaque_result_owner_only_001'), ownerContext);
    final ref = (registered as EngineSuccess<QueryResultRef>).value;

    final attempted = await registry.resolveCurrentResultPage(
      ref, _context(principal: 'other'));
    expect(attempted, isA<EngineFailed<ResultPageLease>>());
    expect(await registry.resolveCurrentResultPage(ref, ownerContext),
        isA<EngineSuccess<ResultPageLease>>());
  });

  test('authority reply cannot revoke a replacement entry with reused ref', () async {
    final authorityPending = Completer<void>();
    var authorityCalls = 0;
    final registry = RegisteredQueryResults(
      reauthorize: (page, context) async {
        authorityCalls++;
        if (authorityCalls == 2) await authorityPending.future;
        return const EngineResult.success(null);
      },
    );
    final context = _context();
    final ref = QueryResultRef('opaque_result_reused_after_release_001');
    final first = await registry.registerCurrentPage(_page(ref.value), context);
    expect(first, isA<EngineSuccess<QueryResultRef>>());

    final pendingResolution = registry.resolveCurrentResultPage(ref, context);
    await Future<void>.delayed(Duration.zero);
    await registry.releaseResult(ref, context);
    final replacement = await registry.registerCurrentPage(
      _page(ref.value), context);
    expect(replacement, isA<EngineSuccess<QueryResultRef>>());

    authorityPending.complete();
    expect(await pendingResolution, isA<EngineFailed<ResultPageLease>>());
    expect(await registry.resolveCurrentResultPage(ref, context),
        isA<EngineSuccess<ResultPageLease>>());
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
      _transformIdentity(),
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
      _transformIdentity(), plan, {'other': [ref]}, context).first;
    expect(mismatched, isA<EngineFailed<QueryResultRef>>());
    expect((mismatched as EngineFailed<QueryResultRef>).failure.code,
        'result.declared_inputs_mismatch');

    final matching = await registry.deriveAuthorized(
      _transformIdentity(), plan, {'source': [ref]}, context).first;
    expect(matching, isA<EngineFailed<QueryResultRef>>());
    expect((matching as EngineFailed<QueryResultRef>).failure.code,
        'result.transform_plan_unregistered');
  });

  test('result ownership handles release only their own lease', () async {
    final registry = RegisteredQueryResults(
      reauthorize: (page, context) async => const EngineResult.success(null),
    );
    final context = _context();
    final registered = await registry.registerCurrentPage(
      _page('opaque_query_result_owned_001'),
      context,
    );
    final ref = (registered as EngineSuccess<QueryResultRef>).value;
    final first = await registry.retainResultOwnership(ref, context);
    final second = await registry.retainResultOwnership(ref, context);
    final firstHandle = (first as EngineSuccess<QueryResultOwnershipRef>).value;
    final secondHandle = (second as EngineSuccess<QueryResultOwnershipRef>).value;

    expect(
      await registry.releaseResultOwnership(firstHandle, _context(principal: 'other')),
      isA<EngineFailed<void>>(),
    );
    expect(await registry.releaseResultOwnership(firstHandle, context),
        isA<EngineSuccess<void>>());
    expect(await registry.resolveCurrentResultPage(ref, context),
        isA<EngineSuccess<ResultPageLease>>());
    expect(await registry.releaseResultOwnership(secondHandle, context),
        isA<EngineSuccess<void>>());
  });

  test('public root registration rejects caller-constructed derived pages', () async {
    final registry = RegisteredQueryResults(
      reauthorize: (page, context) async => const EngineResult.success(null),
    );
    final context = _context();
    final rootResult = await registry.registerCurrentPage(
      _page('opaque_query_result_derived_root_001'), context);
    final root = (rootResult as EngineSuccess<QueryResultRef>).value;
    final childResult = await registry.registerCurrentPage(
      _page(
        'opaque_query_result_derived_child_001',
        parentResults: [root],
        transformPlanIdentity: _transformIdentity(),
      ),
      context,
    );
    expect(childResult, isA<EngineFailed<QueryResultRef>>());
    expect(await registry.resolveCurrentResultPage(root, context),
        isA<EngineSuccess<ResultPageLease>>());
  });
}

TransformPlanIdentity _transformIdentity() => TransformPlanIdentity(
  pipelineId: 'pipeline-1',
  revision: 1,
  schemaVersion: 2,
);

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
  TransformPlanIdentity? transformPlanIdentity,
  bool withPlanIdentity = true,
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
    queryPlanIdentity: withPlanIdentity
        ? QueryPlanIdentity(
            planId: 'opaque-query-plan-identity-001',
            revision: 7,
            schemaFingerprint: 'schema-fingerprint-1',
          )
        : null,
    transformPlanIdentity: transformPlanIdentity,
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
