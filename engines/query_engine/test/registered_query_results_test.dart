import 'dart:async';

import 'package:dashboard_contracts/dashboard_contracts.dart';
import 'package:dashboard_query_engine/src/authorized_derived_result_evaluator.dart';
import 'package:dashboard_query_engine/src/current_transform_pipeline_resolver.dart';
import 'package:dashboard_query_engine/src/registered_quality_reports.dart';
import 'package:dashboard_query_engine/src/registered_query_results.dart';
import 'package:test/test.dart';

void main() {
  test('registers and resolves F033 as a typed report with current source authority', () async {
    final context = _context();
    final results = RegisteredQueryResults(
      reauthorize: (page, context) async => const EngineResult.success(null),
    );
    final input = _page('opaque_quality_input_0001');
    final inputResult = await results.registerCurrentPage(input, context);
    final inputRef = (inputResult as EngineSuccess<QueryResultRef>).value;
    final transformation = _QualityTransformation();
    final reports = RegisteredQualityReports(
      results: results,
      transformation: transformation,
    );
    final reportRef = await reports.profile(
      input: inputRef,
      columnIds: const <ColumnId>['column-1'],
      context: context,
    );
    expect(reportRef, isA<EngineSuccess<QualityReportRef>>());
    final resolved = await reports.resolveCurrent(
      (reportRef as EngineSuccess<QualityReportRef>).value,
      context,
    );
    expect(resolved, isA<EngineSuccess<RegisteredQualityReportLease>>());
    expect(
      (resolved as EngineSuccess<RegisteredQualityReportLease>).value.report,
      same(transformation.report),
    );
    expect(transformation.calls, 1);
    expect(
      await reports.resolveCurrent(
        reportRef.value,
        _context(principal: 'user-2'),
      ),
      isA<EngineFailed<RegisteredQualityReportLease>>(),
    );
    expect(
      await reports.resolveCurrent(reportRef.value, context),
      isA<EngineSuccess<RegisteredQualityReportLease>>(),
    );
    await results.releaseResult(inputRef, context);
    expect(
      await reports.resolveCurrent(reportRef.value, context),
      isA<EngineFailed<RegisteredQualityReportLease>>(),
    );
  });

  test(
    'typed profiling follows a persisted pipeline and rechecks its revision',
    () async {
      final context = _context();
      final results = RegisteredQueryResults(
        reauthorize: (_, _) async => const EngineResult.success(null),
      );
      final input = await results.registerCurrentPage(
        _page('opaque_profile_pipeline_input'),
        context,
      ) as EngineSuccess<QueryResultRef>;
      final prefix = _transformPlan();
      TransformPlan plan(int revision) => TransformPlan(
        schemaVersion: 2,
        revision: revision,
        declaredInputs: prefix.declaredInputs,
        steps: [
          ...prefix.steps,
          TransformStep.structured(
            id: 'profile',
            operator: 'profile',
            structuredArgs: const {},
            inputRefs: [
              TransformInputRef(
                kind: TransformInputKind.step,
                id: prefix.steps.last.id,
              ),
            ],
          ),
        ],
      );
      final repository = _PipelineRepository(
        StoredTransformPipeline(
          projectId: 'project-1',
          pipelineId: 'pipeline-1',
          plan: plan(1),
          projectRevision: 1,
        ),
      );
      var prefixWasEvaluated = false;
      final reports = RegisteredQualityReports(
        results: results,
        transformation: _QualityTransformation(),
        pipelineResolver: RepositoryCurrentTransformPipelineResolver(
          repository: repository,
        ),
        pipelineEvaluator: _PassThroughTransformation(
          onEvaluate: () => prefixWasEvaluated = true,
        ),
      );
      final reference = await reports.profilePipeline(
        identity: _transformIdentity(),
        input: input.value,
        context: context,
      ) as EngineSuccess<QualityReportRef>;
      expect(prefixWasEvaluated, isTrue);
      expect(
        await reports.resolveCurrent(reference.value, context),
        isA<EngineSuccess<RegisteredQualityReportLease>>(),
      );
      repository.pipeline = StoredTransformPipeline(
        projectId: 'project-1',
        pipelineId: 'pipeline-1',
        plan: plan(2),
        projectRevision: 2,
      );
      expect(
        await reports.resolveCurrent(reference.value, context),
        isA<EngineFailed<RegisteredQualityReportLease>>(),
      );
    },
  );

  test(
    'does not publish a quality report when its input authority changes',
    () async {
      var authorized = true;
      final context = _context();
      final results = RegisteredQueryResults(
        reauthorize: (page, context) async => authorized
            ? const EngineResult.success(null)
            : const EngineResult.failure(
                EngineFailure(
                  code: 'test.permission_revoked',
                  message: 'Revoked.',
                ),
              ),
      );
      final inputResult = await results.registerCurrentPage(
        _page('opaque_quality_input_0002'),
        context,
      );
      final inputRef = (inputResult as EngineSuccess<QueryResultRef>).value;
      final reports = RegisteredQualityReports(
        results: results,
        transformation: _QualityTransformation(
          afterProfile: () => authorized = false,
        ),
      );
      expect(
        await reports.profile(
          input: inputRef,
          columnIds: const <ColumnId>['column-1'],
          context: context,
        ),
        isA<EngineFailed<QualityReportRef>>(),
      );
    },
  );

  test(
    'does not register a shape-only result without current authority',
    () async {
      final registry = RegisteredQueryResults();
      final value = _page('opaque_result_reference_001');
      final result = await registry.registerCurrentPage(value, _context());
      expect(result, isA<EngineFailed<QueryResultRef>>());
    },
  );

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
      _page('opaque_result_first_001'),
      context,
    );
    final second = await registry.registerCurrentPage(
      _page('opaque_result_second_001'),
      context,
    );
    expect(second, isA<EngineFailed<QueryResultRef>>());
    expect(
      (second as EngineFailed<QueryResultRef>).failure.code,
      'result.registry_capacity_exceeded',
    );
    expect(registry.retainedBytes, lessThanOrEqualTo(4096));
  });

  test(
    'resolves a registered R2 page and refuses lossy R1 lineage downgrade',
    () async {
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
    },
  );

  test(
    'releasing a result revokes its reference and scopes the event',
    () async {
      final registry = RegisteredQueryResults(
        reauthorize: (page, context) async => const EngineResult.success(null),
      );
      final context = _context();
      final parent = _page('opaque_result_parent_001');
      final registeredParent = await registry.registerCurrentPage(
        parent,
        context,
      );
      final parentRef =
          (registeredParent as EngineSuccess<QueryResultRef>).value;

      final matchingEvents = <QueryResultRevocation>[];
      final foreignEvents = <QueryResultRevocation>[];
      final matching = registry
          .watchRevocations(context)
          .listen(matchingEvents.add);
      final foreign = registry
          .watchRevocations(_context(principal: 'other'))
          .listen(foreignEvents.add);
      await registry.releaseResult(parentRef, context);
      expect(
        await registry.resolveCurrentResultPage(parentRef, context),
        isA<EngineFailed<ResultPageLease>>(),
      );
      expect(
        matchingEvents.map((event) => event.ref.value),
        contains(parentRef.value),
      );
      expect(foreignEvents, isEmpty);
      await matching.cancel();
      await foreign.cancel();
    },
  );

  test('mismatched caller cannot revoke another caller result', () async {
    final registry = RegisteredQueryResults(
      reauthorize: (page, context) async => const EngineResult.success(null),
    );
    final ownerContext = _context();
    final registered = await registry.registerCurrentPage(
      _page('opaque_result_owner_only_001'),
      ownerContext,
    );
    final ref = (registered as EngineSuccess<QueryResultRef>).value;

    final attempted = await registry.resolveCurrentResultPage(
      ref,
      _context(principal: 'other'),
    );
    expect(attempted, isA<EngineFailed<ResultPageLease>>());
    expect(
      await registry.resolveCurrentResultPage(ref, ownerContext),
      isA<EngineSuccess<ResultPageLease>>(),
    );
  });

  test(
    'authority reply cannot revoke a replacement entry with reused ref',
    () async {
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
      final first = await registry.registerCurrentPage(
        _page(ref.value),
        context,
      );
      expect(first, isA<EngineSuccess<QueryResultRef>>());

      final pendingResolution = registry.resolveCurrentResultPage(ref, context);
      await Future<void>.delayed(Duration.zero);
      await registry.releaseResult(ref, context);
      final replacement = await registry.registerCurrentPage(
        _page(ref.value),
        context,
      );
      expect(replacement, isA<EngineSuccess<QueryResultRef>>());

      authorityPending.complete();
      expect(await pendingResolution, isA<EngineFailed<ResultPageLease>>());
      expect(
        await registry.resolveCurrentResultPage(ref, context),
        isA<EngineSuccess<ResultPageLease>>(),
      );
    },
  );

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
      {
        'source': [ref],
      },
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
      _page('opaque_query_result_001'),
      context,
    );
    final ref = (registered as EngineSuccess<QueryResultRef>).value;
    final plan = _transformPlan();

    final mismatched = await registry.deriveAuthorized(
      _transformIdentity(),
      plan,
      {
        'other': [ref],
      },
      context,
    ).first;
    expect(mismatched, isA<EngineFailed<QueryResultRef>>());
    expect(
      (mismatched as EngineFailed<QueryResultRef>).failure.code,
      'result.declared_inputs_mismatch',
    );

    final matching = await registry.deriveAuthorized(
      _transformIdentity(),
      plan,
      {
        'source': [ref],
      },
      context,
    ).first;
    expect(matching, isA<EngineFailed<QueryResultRef>>());
    expect(
      (matching as EngineFailed<QueryResultRef>).failure.code,
      'result.transform_plan_unregistered',
    );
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
    final secondHandle =
        (second as EngineSuccess<QueryResultOwnershipRef>).value;

    expect(
      await registry.releaseResultOwnership(
        firstHandle,
        _context(principal: 'other'),
      ),
      isA<EngineFailed<void>>(),
    );
    expect(
      await registry.releaseResultOwnership(firstHandle, context),
      isA<EngineSuccess<void>>(),
    );
    expect(
      await registry.resolveCurrentResultPage(ref, context),
      isA<EngineSuccess<ResultPageLease>>(),
    );
    expect(
      await registry.releaseResultOwnership(secondHandle, context),
      isA<EngineSuccess<void>>(),
    );
  });

  test(
    'public root registration rejects caller-constructed derived pages',
    () async {
      final registry = RegisteredQueryResults(
        reauthorize: (page, context) async => const EngineResult.success(null),
      );
      final context = _context();
      final rootResult = await registry.registerCurrentPage(
        _page('opaque_query_result_derived_root_001'),
        context,
      );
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
      expect(
        await registry.resolveCurrentResultPage(root, context),
        isA<EngineSuccess<ResultPageLease>>(),
      );
    },
  );

  test('derived result resolves and is revoked with its ancestor', () async {
    final plan = _transformPlan();
    final repository = _PipelineRepository(
      StoredTransformPipeline(
        projectId: 'project-1',
        pipelineId: 'pipeline-1',
        plan: plan,
        projectRevision: 1,
      ),
    );
    final evaluator = AuthorizedDerivedResultEvaluator(
      pipelineResolver: RepositoryCurrentTransformPipelineResolver(
        repository: repository,
      ),
      transformation: _PassThroughTransformation(),
    );
    final registry = RegisteredQueryResults(
      reauthorize: (page, context) async => const EngineResult.success(null),
      derivedEvaluator: evaluator,
    );
    final context = _context();
    final rootResult = await registry.registerCurrentPage(
      _page('opaque_query_ancestor_001'),
      context,
    );
    final parent = (rootResult as EngineSuccess<QueryResultRef>).value;
    final derived = await registry.deriveAuthorized(
      _transformIdentity(),
      plan,
      {
        'source': [parent],
      },
      context,
    ).first;
    expect(derived, isA<EngineSuccess<QueryResultRef>>());
    final child = (derived as EngineSuccess<QueryResultRef>).value;
    final resolved = await registry.resolveCurrentResultPage(child, context);
    expect(resolved, isA<EngineSuccess<ResultPageLease>>());
    expect((resolved as EngineSuccess<ResultPageLease>).value.parentResults, [
      parent,
    ]);
    expect(
      await registry.releaseResult(parent, context),
      isA<EngineSuccess<void>>(),
    );
    expect(
      await registry.resolveCurrentResultPage(child, context),
      isA<EngineFailed<ResultPageLease>>(),
    );
  });

  test(
    'composite derivation revalidates each input under its exact source scope',
    () async {
      final plan = _transformPlan(secondSource: true);
      final repository = _PipelineRepository(
        StoredTransformPipeline(
          projectId: 'project-1',
          pipelineId: 'pipeline-1',
          plan: plan,
          projectRevision: 1,
        ),
      );
      final registry = RegisteredQueryResults(
        reauthorize: (page, context) async {
          final expected = page.schemas
              .map((schema) => schema.generation.sourceId)
              .toSet();
          expect(context.sourceScope.toSet(), expected);
          return const EngineResult.success(null);
        },
        derivedEvaluator: AuthorizedDerivedResultEvaluator(
          pipelineResolver: RepositoryCurrentTransformPipelineResolver(
            repository: repository,
          ),
          transformation: _PassThroughTransformation(combine: true),
        ),
      );
      final leftContext = _context(sourceScope: const ['source-1']);
      final rightContext = _context(sourceScope: const ['source-2']);
      final combined = _context(sourceScope: const ['source-1', 'source-2']);
      final left = await registry.registerCurrentPage(
        _page('opaque_query_composite_left'),
        leftContext,
      ) as EngineSuccess<QueryResultRef>;
      final right = await registry.registerCurrentPage(
        _page('opaque_query_composite_right', sourceId: 'source-2'),
        rightContext,
      ) as EngineSuccess<QueryResultRef>;
      final inputs = {
        'source': [left.value],
        'other': [right.value],
      };

      expect(
        await registry.resolveCurrentResultPage(left.value, combined),
        isA<EngineFailed<ResultPageLease>>(),
      );
      final denied = await registry
          .deriveAuthorized(_transformIdentity(), plan, inputs, leftContext)
          .first;
      expect(denied, isA<EngineFailed<QueryResultRef>>());
      final child =
          await registry
                  .deriveAuthorized(
                    _transformIdentity(),
                    plan,
                    inputs,
                    combined,
                  )
                  .first
              as EngineSuccess<QueryResultRef>;
      final resolved = await registry.resolveCurrentResultPage(
        child.value,
        combined,
      ) as EngineSuccess<ResultPageLease>;
      expect(resolved.value.parentResults, [left.value, right.value]);
      expect(
        resolved.value.page.maskedBatchForErrorAwareProcessing.rows,
        hasLength(2),
      );

      await registry.releaseResult(right.value, rightContext);
      expect(
        await registry.resolveCurrentResultPage(child.value, combined),
        isA<EngineFailed<ResultPageLease>>(),
      );
    },
  );

  test('does not publish derived output after the stored plan changes in evaluation', () async {
    final plan = _transformPlan();
    final repository = _PipelineRepository(
      StoredTransformPipeline(
        projectId: 'project-1',
        pipelineId: 'pipeline-1',
        plan: plan,
        projectRevision: 1,
      ),
    );
    final evaluator = AuthorizedDerivedResultEvaluator(
      pipelineResolver: RepositoryCurrentTransformPipelineResolver(
        repository: repository,
      ),
      transformation: _PassThroughTransformation(
        onEvaluate: () {
          repository.pipeline = StoredTransformPipeline(
            projectId: 'project-1',
            pipelineId: 'pipeline-1',
            plan: _transformPlan(stepId: 'changed-step'),
            projectRevision: 1,
          );
        },
      ),
    );
    final registry = RegisteredQueryResults(
      reauthorize: (page, context) async => const EngineResult.success(null),
      derivedEvaluator: evaluator,
    );
    final context = _context();
    final rootResult = await registry.registerCurrentPage(
      _page('opaque_query_mutation_parent_001'),
      context,
    );
    final parent = (rootResult as EngineSuccess<QueryResultRef>).value;
    final derived = await registry.deriveAuthorized(
      _transformIdentity(),
      plan,
      {
        'source': [parent],
      },
      context,
    ).first;
    expect(derived, isA<EngineFailed<QueryResultRef>>());
    expect(
      (derived as EngineFailed<QueryResultRef>).failure.code,
      'result.transform_plan_changed',
    );
  });
}

TransformPlanIdentity _transformIdentity() => TransformPlanIdentity(
  pipelineId: 'pipeline-1',
  revision: 1,
  schemaVersion: 2,
);

OperationContext _context({
  String principal = 'user-1',
  List<String> sourceScope = const ['source-1'],
}) => OperationContext(
  correlationId: 'read-request',
  cancellation: CancellationToken(),
  deadline: DateTime.now().toUtc().add(const Duration(minutes: 1)),
  projectId: 'project-1',
  principalId: principal,
  sourceScope: sourceScope,
  modelRevision: 7,
);

ResultPageLease _page(
  String reference, {
  ResultReadIntent intent = ResultReadIntent.query,
  List<QueryResultRef> parentResults = const [],
  TransformPlanIdentity? transformPlanIdentity,
  bool withPlanIdentity = true,
  String sourceId = 'source-1',
}) {
  final generation = SourceGenerationStamp(
    projectId: 'project-1',
    profileId: 'profile-1',
    incarnationId: 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa',
    profileRevision: 4,
    sourceId: sourceId,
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
        rows: const [
          [TextValue('safe')],
        ],
        partial: false,
      ),
      issues: const [],
    ),
    expiresAt: DateTime.now().toUtc().add(const Duration(seconds: 30)),
  );
}

TransformPlan _transformPlan({
  String stepId = 'step-1',
  bool secondSource = false,
}) => TransformPlan(
  schemaVersion: 2,
  revision: 1,
  declaredInputs: ['source', if (secondSource) 'other'],
  steps: [
    TransformStep.structured(
      id: stepId,
      operator: 'select',
      structuredArgs: const {},
      inputRefs: const [
        TransformInputRef(kind: TransformInputKind.source, id: 'source'),
      ],
    ),
  ],
);

final class _QualityTransformation implements QualityReportTransformationPort {
  _QualityTransformation({this.afterProfile});
  final void Function()? afterProfile;
  final QualityReportResult report = QualityReportResult(
    sampled: false,
    observedRowCount: 1,
    columns: <QualityColumnReport>[
      QualityColumnReport(
        columnId: 'column-1',
        rowCount: 1,
        nullCount: 0,
        distinctCount: 1,
        errorCount: 0,
        validCount: 1,
        errorReasons: const <String, int>{},
        minimum: const IntegerValue(1),
        maximum: const IntegerValue(1),
        average: const DecimalValue('1'),
      ),
    ],
    issues: const <QualityReportIssue>[],
    errorReasons: const <String, int>{},
    issuesTruncated: false,
  );
  int calls = 0;

  @override
  Future<EngineResult<QualityReportResult>> profileErrorAware({
    required ErrorAwareResultPage input,
    required List<ColumnId> columnIds,
    required OperationContext context,
    int? maxDistinctValues,
    int maxIssueRecords = 512,
  }) async {
    calls++;
    afterProfile?.call();
    return EngineResult<QualityReportResult>.success(report);
  }
}

final class _PipelineRepository implements TransformPipelineRepositoryPort {
  _PipelineRepository(this.pipeline);
  StoredTransformPipeline pipeline;

  @override
  Future<EngineResult<StoredTransformPipeline>> loadPipeline(
    String pipelineId,
    OperationContext context,
  ) async => pipelineId == pipeline.pipelineId
      ? EngineResult.success(pipeline)
      : EngineResult.failure(
          const EngineFailure(
            code: 'test.pipeline_missing',
            message: 'Test pipeline missing.',
          ),
        );

  @override
  Future<EngineResult<StoredTransformPipeline>> savePipeline(
    String pipelineId,
    TransformPlan plan,
    int? expectedPipelineRevision,
    int expectedProjectRevision,
    OperationContext context,
  ) async => const EngineResult.failure(
    EngineFailure(
      code: 'test.pipeline_read_only',
      message: 'Test repository is read only.',
    ),
  );
}

final class _PassThroughTransformation implements ErrorAwareTransformationPort {
  _PassThroughTransformation({this.onEvaluate, this.combine = false});
  final void Function()? onEvaluate;
  final bool combine;

  @override
  Stream<EngineResult<ErrorAwareResultPage>> evaluateErrorAware(
    TransformPlan plan,
    Map<String, ErrorAwareResultPage> declaredInputs,
    OperationContext context,
  ) {
    onEvaluate?.call();
    if (!combine)
      return Stream.value(EngineResult.success(declaredInputs.values.single));
    final batches = declaredInputs.values.map(
      (page) => page.maskedBatchForErrorAwareProcessing,
    );
    return Stream.value(
      EngineResult.success(
        ErrorAwareResultPage(
          maskedBatch: QueryBatch(
            columns: batches.first.columns,
            rows: batches.expand((batch) => batch.rows).toList(),
            partial: false,
          ),
          issues: const [],
        ),
      ),
    );
  }
}
