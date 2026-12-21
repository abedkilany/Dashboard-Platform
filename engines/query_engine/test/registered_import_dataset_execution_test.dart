import 'package:dashboard_connection_engine/src/modes/query_mode_policy.dart';
import 'package:dashboard_query_engine/src/authorized_derived_result_evaluator.dart';
import 'package:dashboard_query_engine/src/current_transform_pipeline_resolver.dart';
import 'package:dashboard_query_engine/src/registered_import_dataset_execution.dart';
import 'package:dashboard_query_engine/src/registered_query_results.dart';
import 'package:dashboard_security_engine/security_engine.dart';
import 'package:test/test.dart';

void main() {
  test('registers a bounded import leaf with live authority lineage', () async {
    final fixture = _Fixture.create();
    final results = fixture.results();
    final executor = fixture.executor();

    final registered = await executor.execute(
      datasetId: fixture.authority.datasetId,
      context: fixture.context,
      registerPage: results.registerCurrentImportedPage,
    );

    expect(registered, isA<EngineSuccess<QueryResultRef>>());
    final ref = (registered as EngineSuccess<QueryResultRef>).value;
    final resolved = await results.resolveCurrentResultPage(
      ref,
      fixture.context,
    );
    expect(resolved, isA<EngineSuccess<ResultPageLease>>());
    final page = (resolved as EngineSuccess<ResultPageLease>).value;
    expect(page.intent, ResultReadIntent.importData);
    expect(page.queryPlanIdentity, isNull);
    expect(page.parentResults, isEmpty);
    expect(
      page.schemas.single.grants.single.value,
      fixture.authority.grants.single.ref.value,
    );
  });

  test('rejects import reads when current dataset authority changes', () async {
    final fixture = _Fixture.create();
    final results = fixture.results();
    final registered = await fixture.executor().execute(
      datasetId: fixture.authority.datasetId,
      context: fixture.context,
      registerPage: results.registerCurrentImportedPage,
    );
    final ref = (registered as EngineSuccess<QueryResultRef>).value;
    fixture.port.changed = true;

    final resolved = await results.resolveCurrentResultPage(
      ref,
      fixture.context,
    );
    expect(resolved, isA<EngineFailed<ResultPageLease>>());
    expect(
      (resolved as EngineFailed<ResultPageLease>).failure.code,
      'result.current_authority_unavailable',
    );
  });

  test(
    'rejects a caller with a different identity before current resolution',
    () async {
      final fixture = _Fixture.create();
      final results = fixture.results();
      final registered = await fixture.executor().execute(
        datasetId: fixture.authority.datasetId,
        context: fixture.context,
        registerPage: results.registerCurrentImportedPage,
      );
      final ref = (registered as EngineSuccess<QueryResultRef>).value;
      final crossUser = _context(principalId: 'other-user');

      final resolved = await results.resolveCurrentResultPage(ref, crossUser);
      expect(resolved, isA<EngineFailed<ResultPageLease>>());
      expect(fixture.port.reauthorizeCalls, 1);
    },
  );

  test(
    'does not register a dataset whose authority goes stale during reading',
    () async {
      final fixture = _Fixture.create();
      var registrations = 0;
      fixture.port.changeOnReauthorize = true;

      final result = await fixture.executor().execute(
        datasetId: fixture.authority.datasetId,
        context: fixture.context,
        registerPage: (page, authority, context) async {
          registrations++;
          return EngineResult.success(page.ref);
        },
      );

      expect(result, isA<EngineFailed<QueryResultRef>>());
      expect(registrations, 0);
      expect(
        (result as EngineFailed<QueryResultRef>).failure.code,
        'import.authority_changed',
      );
    },
  );

  test('rejects imported datasets beyond the local composite bound', () async {
    final fixture = _Fixture.create(rowCount: 1001);
    var reads = 0;
    final executor = RegisteredImportedDatasetExecution(
      authority: fixture.port,
      readDataset: ({required authority, required rowLimit, required context}) {
        reads++;
        return Future.value(EngineResult.success(_batch()));
      },
    );

    final result = await executor.execute(
      datasetId: fixture.authority.datasetId,
      context: fixture.context,
      registerPage: (page, authority, context) async =>
          EngineResult.success(page.ref),
    );

    expect(result, isA<EngineFailed<QueryResultRef>>());
    expect(reads, 0);
  });

  test(
    'composes registered Import and DirectQuery leaves under current authority',
    () async {
      final fixture = _Fixture.create();
      final compositeResults = fixture.results(
        reauthorize: (page, context) async =>
            const EngineResult<void>.success(null),
      );
      final importedContext = fixture.context;
      final imported = await fixture.executor().execute(
        datasetId: fixture.authority.datasetId,
        context: importedContext,
        registerPage: compositeResults.registerCurrentImportedPage,
      );
      final importedRef = (imported as EngineSuccess<QueryResultRef>).value;
      final direct = _directPage();
      final directContext = _sourceContext('source-direct');
      final directResult = await compositeResults.registerCurrentPage(
        direct,
        directContext,
      );
      final directRef = (directResult as EngineSuccess<QueryResultRef>).value;
      final plan = TransformPlan(
        schemaVersion: 2,
        revision: 1,
        declaredInputs: const <String>['source-direct', 'source-import'],
        steps: const <TransformStep>[],
      );
      final stored = StoredTransformPipeline(
        projectId: 'project-1',
        pipelineId: 'composite-pipeline',
        plan: plan,
        projectRevision: 2,
      );
      final transformation = _CompositeTransformation();
      final importedPage = (await compositeResults.resolveCurrentResultPage(
        importedRef,
        importedContext,
      ) as EngineSuccess<ResultPageLease>).value;
      final directGrant = PermissionGrantSnapshot(
        ref: direct.schemas.single.grants.single,
        session: direct.schemas.single.session,
        generation: direct.schemas.single.generation,
        principalId: direct.principalId,
        roleId: direct.roleId,
        scope: RequiredScope(
          schemaVersion: 1,
          resource: const SecurityResource(kind: 'table', id: 'direct-table'),
          operations: const <String>[ReadPermissionOperations.queryRead],
        ),
        policyRevision: 1,
        grantRevision: 1,
        checkedAt: DateTime.now().toUtc(),
        expiresAt: DateTime.now().toUtc().add(const Duration(seconds: 20)),
      );
      final compositeAuthority = _CompositeAuthorityPort(
        grants: <String, PermissionGrantSnapshot>{
          directGrant.ref.value: directGrant,
          for (final grant in fixture.authority.grants) grant.ref.value: grant,
        },
        privacy: <String, SourcePrivacyStamp>{
          for (final schema in [
            direct.schemas.single,
            importedPage.schemas.single,
          ])
            schema.generation.sourceId!: schema.privacy,
        },
      );
      final evaluator = AuthorizedDerivedResultEvaluator(
        pipelineResolver: RepositoryCurrentTransformPipelineResolver(
          repository: _StoredPipelineRepository(stored),
        ),
        transformation: transformation,
        compositeModePolicy: const QueryModePolicy(),
        permissionAuthorization: compositeAuthority,
        sourcePrivacyPolicy: SourcePrivacyPolicy(compositeAuthority),
        authorizeMaterialization: (schemas, context) async =>
            EngineResult<void>.success(null),
      );

      final derived = await evaluator.deriveAuthorized(
        identity: stored.identity,
        callerPlan: plan,
        declaredInputs: <String, List<ResultPageLease>>{
          'source-direct': <ResultPageLease>[direct],
          'source-import': <ResultPageLease>[importedPage],
        },
        results: compositeResults,
        context: _multiSourceContext(),
      );

      expect(derived, isA<EngineSuccess<DerivedResultDraft>>());
      final successful = derived as EngineSuccess<DerivedResultDraft>;
      expect(transformation.inputIds, <String>['direct-column', 'column-1']);
      expect(
        successful.value.page.requireCleanBatch().rows,
        const <List<TypedValue>>[
          <TypedValue>[TextValue('direct'), TextValue('value-0')],
        ],
      );
      expect(successful.value.parents, <QueryResultRef>[
        directRef,
        importedRef,
      ]);
    },
  );
}

final class _Fixture {
  _Fixture(this.authority, this.context, this.port);
  final ImportedDatasetAuthoritySnapshot authority;
  final OperationContext context;
  final _ImportAuthorityPort port;

  static _Fixture create({int rowCount = 1}) {
    final generation = SourceGenerationStamp(
      projectId: 'project-1',
      profileId: 'local-import-profile',
      incarnationId: '0123456789abcdef0123456789abcdef',
      profileRevision: 1,
      sourceId: 'source-import',
    );
    const session = SessionRef('registered-local-import-session');
    final grant = PermissionGrantSnapshot(
      ref: PermissionGrantRef('registered-import-grant-ref-01'),
      session: session,
      generation: generation,
      principalId: 'user-1',
      roleId: 'analyst',
      scope: RequiredScope(
        schemaVersion: 1,
        resource: SecurityResource(kind: 'table', id: 'dataset-1'),
        operations: <String>[ReadPermissionOperations.importRead],
      ),
      policyRevision: 1,
      grantRevision: 1,
      checkedAt: DateTime.now().toUtc(),
      expiresAt: DateTime.now().toUtc().add(const Duration(seconds: 20)),
    );
    final privacy = SourcePrivacyStamp(
      generation: generation,
      label: SourcePrivacyLabel.internal,
      policyRevision: 1,
      labelRevision: 1,
      purposeId: 'dashboard',
      audienceId: 'analyst',
      evidenceId: 'import-privacy-1',
    );
    final schema = SchemaSnapshot(
      schemaVersion: 2,
      sourceId: 'source-import',
      databaseId: 'dataset-1',
      revision: 1,
      fingerprint: 'import-schema-fingerprint-1',
      visibility: SchemaVisibility.complete,
      tables: <SchemaTable>[
        SchemaTable(
          id: 'dataset-1',
          physicalName: 'dataset-1',
          objectKind: SchemaObjectKind.table,
          columns: const <SchemaColumn>[
            SchemaColumn(
              id: 'column-1',
              physicalName: 'Value',
              logicalType: 'text',
              nullable: false,
            ),
          ],
        ),
      ],
      columns: const <SchemaColumn>[],
      keys: const <SchemaKey>[],
    );
    final authority = ImportedDatasetAuthoritySnapshot(
      datasetId: 'dataset-1',
      sourceId: 'source-import',
      datasetRevision: 1,
      rowCount: rowCount,
      principalId: 'user-1',
      roleId: 'analyst',
      modelRevision: 7,
      session: session,
      generation: generation,
      schema: schema,
      grants: <PermissionGrantSnapshot>[grant],
      privacy: privacy,
    );
    final context = _context();
    final port = _ImportAuthorityPort(authority);
    return _Fixture(authority, context, port);
  }

  RegisteredQueryResults results({ReauthorizeResultPage? reauthorize}) =>
      RegisteredQueryResults(
        reauthorize: reauthorize,
        importedDatasetAuthority: port,
      );

  RegisteredImportedDatasetExecution executor() =>
      RegisteredImportedDatasetExecution(
        authority: port,
        readDataset: ({
          required authority,
          required rowLimit,
          required context,
        }) async => EngineResult.success(_batch(rowCount: authority.rowCount)),
      );
}

final class _StoredPipelineRepository
    implements TransformPipelineRepositoryPort {
  const _StoredPipelineRepository(this.stored);
  final StoredTransformPipeline stored;

  @override
  Future<EngineResult<StoredTransformPipeline>> loadPipeline(
    String pipelineId,
    OperationContext context,
  ) async => EngineResult.success(stored);

  @override
  Future<EngineResult<StoredTransformPipeline>> savePipeline(
    String pipelineId,
    TransformPlan plan,
    int? expectedPipelineRevision,
    int expectedProjectRevision,
    OperationContext context,
  ) async => EngineResult.success(stored);
}

final class _CompositeTransformation implements ErrorAwareTransformationPort {
  List<String> inputIds = const <String>[];

  @override
  Stream<EngineResult<ErrorAwareResultPage>> evaluateErrorAware(
    TransformPlan plan,
    Map<String, ErrorAwareResultPage> declaredInputs,
    OperationContext context,
  ) async* {
    final direct = declaredInputs['source-direct']!;
    final imported = declaredInputs['source-import']!;
    final directBatch = direct.requireCleanBatch();
    final importedBatch = imported.requireCleanBatch();
    inputIds = <String>[
      directBatch.columns.single.id,
      importedBatch.columns.single.id,
    ];
    final columns = <QueryColumn>[
      ...directBatch.columns,
      ...importedBatch.columns,
    ];
    final rows = <List<TypedValue>>[
      for (var index = 0; index < directBatch.rows.length; index++)
        <TypedValue>[...directBatch.rows[index], ...importedBatch.rows[index]],
    ];
    yield EngineResult.success(
      ErrorAwareResultPage(
        maskedBatch: QueryBatch(columns: columns, rows: rows, partial: false),
        issues: const <ResultCellIssue>[],
      ),
    );
  }
}

ResultPageLease _directPage() {
  const generation = SourceGenerationStamp(
    projectId: 'project-1',
    profileId: 'direct-profile',
    incarnationId: 'fedcba9876543210fedcba9876543210',
    profileRevision: 1,
    sourceId: 'source-direct',
  );
  final privacy = SourcePrivacyStamp(
    generation: generation,
    label: SourcePrivacyLabel.internal,
    policyRevision: 1,
    labelRevision: 1,
    purposeId: 'dashboard',
    audienceId: 'analyst',
    evidenceId: 'direct-privacy-1',
  );
  final expiry = DateTime.now().toUtc().add(const Duration(seconds: 20));
  return ResultPageLease(
    ref: QueryResultRef('direct-result-reference-001'),
    requestId: 'direct-request',
    projectId: 'project-1',
    principalId: 'user-1',
    roleId: 'analyst',
    modelRevision: 7,
    intent: ResultReadIntent.query,
    schemas: <ResultSchemaProvenance>[
      ResultSchemaProvenance(
        session: const SessionRef('direct-result-session'),
        generation: generation,
        databaseId: 'direct-database',
        schemaRevision: 1,
        schemaFingerprint: 'direct-schema-1',
        privacy: privacy,
        grants: <PermissionGrantRef>[
          PermissionGrantRef('direct-result-grant-reference-001'),
        ],
      ),
    ],
    authorizedColumnIds: const <String>{'direct-column'},
    parentResults: const <QueryResultRef>[],
    page: ErrorAwareResultPage(
      maskedBatch: QueryBatch(
        columns: const <QueryColumn>[
          QueryColumn(
            id: 'direct-column',
            name: 'Direct',
            logicalType: 'text',
            nullable: false,
          ),
        ],
        rows: const <List<TypedValue>>[
          <TypedValue>[TextValue('direct')],
        ],
        partial: false,
      ),
      issues: const <ResultCellIssue>[],
    ),
    expiresAt: expiry,
    queryPlanIdentity: QueryPlanIdentity(
      planId: 'direct-query-plan-reference-001',
      revision: 1,
      schemaFingerprint: 'direct-schema-1',
    ),
  );
}

OperationContext _sourceContext(String sourceId) => OperationContext(
  correlationId: 'import-query',
  requestId: 'source-request-$sourceId',
  cancellation: CancellationToken(),
  deadline: DateTime.now().toUtc().add(const Duration(minutes: 1)),
  projectId: 'project-1',
  principalId: 'user-1',
  roleId: 'analyst',
  sourceScope: <String>[sourceId],
  budget: const ExecutionBudget(
    maxRows: 1000,
    maxBytes: 1024 * 1024,
    timeout: Duration(seconds: 20),
    maxConcurrency: 1,
  ),
  modelRevision: 7,
);

OperationContext _multiSourceContext() => OperationContext(
  correlationId: 'import-query',
  requestId: 'composite-request',
  cancellation: CancellationToken(),
  deadline: DateTime.now().toUtc().add(const Duration(minutes: 1)),
  projectId: 'project-1',
  principalId: 'user-1',
  roleId: 'analyst',
  sourceScope: const <String>['source-direct', 'source-import'],
  budget: const ExecutionBudget(
    maxRows: 1000,
    maxBytes: 1024 * 1024,
    timeout: Duration(seconds: 20),
    maxConcurrency: 1,
  ),
  modelRevision: 7,
);

final class _ImportAuthorityPort implements ImportedDatasetAuthorityPort {
  _ImportAuthorityPort(this.snapshot);
  final ImportedDatasetAuthoritySnapshot snapshot;
  bool changed = false;
  bool changeOnReauthorize = false;
  int reauthorizeCalls = 0;

  @override
  Future<EngineResult<ImportedDatasetAuthoritySnapshot>> resolveCurrent({
    required String datasetId,
    required OperationContext context,
  }) async => datasetId == snapshot.datasetId && !_wrongOwner(context)
      ? EngineResult.success(snapshot)
      : const EngineResult.failure(
          EngineFailure(code: 'authority.denied', message: 'Denied'),
        );

  @override
  Future<EngineResult<ImportedDatasetAuthoritySnapshot>> reauthorize({
    required ImportedDatasetAuthoritySnapshot expected,
    required OperationContext context,
  }) async {
    reauthorizeCalls++;
    if (changed || _wrongOwner(context)) {
      return const EngineResult.failure(
        EngineFailure(code: 'authority.changed', message: 'Changed'),
      );
    }
    if (changeOnReauthorize) {
      final current = _copyWithRevision(snapshot, 2);
      return EngineResult.success(current);
    }
    return EngineResult.success(snapshot);
  }

  bool _wrongOwner(OperationContext context) =>
      context.projectId != snapshot.generation.projectId ||
      context.principalId != snapshot.principalId ||
      context.roleId != snapshot.roleId ||
      context.modelRevision != snapshot.modelRevision ||
      context.sourceScope.length != 1 ||
      context.sourceScope.single != snapshot.sourceId;
}

final class _CompositeAuthorityPort
    implements PermissionAuthorizationPort, SourcePrivacyAuthority {
  _CompositeAuthorityPort({required this.grants, required this.privacy});
  final Map<String, PermissionGrantSnapshot> grants;
  final Map<String, SourcePrivacyStamp> privacy;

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
    final current = grants[grant.value];
    return current == null
        ? const EngineResult.failure(
            EngineFailure(code: 'grant.denied', message: 'Denied'),
          )
        : EngineResult.success(current);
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
    state: SourcePrivacyAuthorizationState.granted,
    evidenceId: stamp.evidenceId,
    policyRevision: stamp.policyRevision,
  );
}

ImportedDatasetAuthoritySnapshot _copyWithRevision(
  ImportedDatasetAuthoritySnapshot value,
  int revision,
) {
  final schema = SchemaSnapshot(
    schemaVersion: value.schema.schemaVersion,
    sourceId: value.sourceId,
    databaseId: value.datasetId,
    revision: revision,
    fingerprint: 'import-schema-fingerprint-$revision',
    visibility: value.schema.visibility,
    tables: value.schema.tables,
    columns: value.schema.columns,
    keys: value.schema.keys,
  );
  final oldGrant = value.grants.single;
  final grant = PermissionGrantSnapshot(
    ref: PermissionGrantRef('registered-import-grant-ref-02'),
    session: value.session,
    generation: value.generation,
    principalId: value.principalId,
    roleId: value.roleId,
    scope: oldGrant.scope,
    policyRevision: oldGrant.policyRevision + 1,
    grantRevision: oldGrant.grantRevision + 1,
    checkedAt: DateTime.now().toUtc(),
    expiresAt: DateTime.now().toUtc().add(const Duration(seconds: 20)),
  );
  return ImportedDatasetAuthoritySnapshot(
    datasetId: value.datasetId,
    sourceId: value.sourceId,
    datasetRevision: revision,
    rowCount: value.rowCount,
    principalId: value.principalId,
    roleId: value.roleId,
    modelRevision: value.modelRevision,
    session: value.session,
    generation: value.generation,
    schema: schema,
    grants: <PermissionGrantSnapshot>[grant],
    privacy: value.privacy,
  );
}

QueryBatch _batch({int rowCount = 1}) => QueryBatch(
  columns: const <QueryColumn>[
    QueryColumn(
      id: 'column-1',
      name: 'Value',
      logicalType: 'text',
      nullable: false,
    ),
  ],
  rows: <List<TypedValue>>[
    for (var index = 0; index < rowCount; index++)
      <TypedValue>[TextValue('value-$index')],
  ],
  partial: false,
);

OperationContext _context({String principalId = 'user-1'}) => OperationContext(
  correlationId: 'import-query',
  requestId: 'import-request',
  cancellation: CancellationToken(),
  deadline: DateTime.now().toUtc().add(const Duration(minutes: 1)),
  projectId: 'project-1',
  principalId: principalId,
  roleId: 'analyst',
  sourceScope: const <String>['source-import'],
  budget: const ExecutionBudget(
    maxRows: 1000,
    maxBytes: 1024 * 1024,
    timeout: Duration(seconds: 20),
    maxConcurrency: 1,
  ),
  modelRevision: 7,
);
