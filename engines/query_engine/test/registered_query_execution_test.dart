import 'package:dashboard_contracts/dashboard_contracts.dart';
import 'package:dashboard_query_engine/src/current_query_authority_resolver.dart';
import 'package:dashboard_query_engine/src/provider_execute_frame_binder.dart';
import 'package:dashboard_query_engine/src/registered_query_execution.dart';
import 'package:dashboard_query_engine/src/registered_query_results.dart';
import 'package:dashboard_query_engine/src/trusted_query_plan_registry.dart';
import 'package:test/test.dart';

void main() {
  test('executes one bound page and publishes an R2 reference', () async {
    final fixture = await _Fixture.create();
    final results = fixture.results();
    final issued = await results
        .executeWithProvenance(fixture.authorized, fixture.context)
        .first;
    expect(issued, isA<EngineSuccess<QueryResultRef>>());
    final ref = (issued as EngineSuccess<QueryResultRef>).value;
    final page = await results.resolveCurrentResultPage(ref, fixture.context);
    expect(page, isA<EngineSuccess<ResultPageLease>>());
    expect(
      (page as EngineSuccess<ResultPageLease>).value.page
          .requireCleanBatch()
          .rows,
      hasLength(1),
    );
  });

  test('follows provider cursors into one ordered page lease chain', () async {
    final fixture = await _Fixture.create();
    fixture.multiplePages = true;
    final results = fixture.results();
    final issued = await results
        .executeWithProvenance(fixture.authorized, fixture.context)
        .toList();
    expect(issued, hasLength(2));
    expect(issued, everyElement(isA<EngineSuccess<QueryResultRef>>()));
    final refs = issued
        .cast<EngineSuccess<QueryResultRef>>()
        .map((item) => item.value)
        .toList();
    final pages = <ResultPageLease>[];
    for (final ref in refs) {
      final resolved = await results.resolveCurrentResultPage(
        ref,
        fixture.context,
      );
      expect(resolved, isA<EngineSuccess<ResultPageLease>>());
      pages.add((resolved as EngineSuccess<ResultPageLease>).value);
    }
    expect(pages[0].pageOrdinal, 0);
    expect(pages[1].pageOrdinal, 1);
    expect(pages[0].executionId, pages[1].executionId);
    expect(
      pages[0].page.maskedBatchForErrorAwareProcessing.continuation,
      pages[1].requestedCursor,
    );
    expect(fixture.providerRequestIds.toSet(), hasLength(2));
    expect(fixture.providerTimeouts.toSet(), hasLength(1));
    expect(pages.map((page) => page.requestId).toSet(), <String>{
      fixture.context.requestId,
    });
  });

  test(
    'rejects authority changed while the provider page is in flight',
    () async {
      final fixture = await _Fixture.create();
      fixture.changePrivacyDuringProviderCall = true;
      final result = await fixture
          .results()
          .executeWithProvenance(fixture.authorized, fixture.context)
          .first;
      expect(result, isA<EngineFailed<QueryResultRef>>());
      expect(
        (result as EngineFailed<QueryResultRef>).failure.code,
        'query.current_authority_changed',
      );
    },
  );

  test(
    'session invalidation revokes result leases and their plan binding',
    () async {
      final fixture = await _Fixture.create();
      final results = fixture.results();
      final issuedResult = await results
          .executeWithProvenance(fixture.authorized, fixture.context)
          .first;
      expect(issuedResult, isA<EngineSuccess<QueryResultRef>>());
      final issued = issuedResult as EngineSuccess<QueryResultRef>;
      fixture.planRegistry.invalidateSession(
        fixture.session,
        fixture.generation,
      );
      final invalidated = results.invalidateSession(
        session: fixture.session,
        generation: fixture.generation,
        context: fixture.context,
      );
      expect(invalidated, 1);
      final resolved = await results.resolveCurrentResultPage(
        issued.value,
        fixture.context,
      );
      expect(resolved, isA<EngineFailed<ResultPageLease>>());
    },
  );
}

final class _Fixture {
  _Fixture._(this.context);

  static Future<_Fixture> create() async {
    final fixture = _Fixture._(
      OperationContext(
        correlationId: 'query-parent-request',
        requestId: 'query-parent-request',
        cancellation: CancellationToken(),
        deadline: DateTime.now().toUtc().add(const Duration(minutes: 1)),
        projectId: 'project-1',
        principalId: 'principal-1',
        roleId: 'role-1',
        sourceScope: const ['source-1'],
        modelRevision: 8,
        budget: const ExecutionBudget(
          maxRows: 25,
          maxBytes: 256 * 1024,
          timeout: Duration(seconds: 30),
          maxConcurrency: 1,
        ),
      ),
    );
    final initial = await fixture.authorityResolver.authorizeAndResolve(
      session: fixture.session,
      generation: fixture.generation,
      databaseId: fixture.databaseId,
      tableIds: const ['table-1'],
      scopes: fixture.scopes,
      context: fixture.context,
    );
    final authority = (initial as EngineSuccess<CurrentQueryAuthority>).value;
    fixture.authorized = (await fixture.planRegistry.issueBound(
      proposed: fixture.plan,
      session: fixture.session,
      generation: fixture.generation,
      databaseId: fixture.databaseId,
      tableIds: const ['table-1'],
      page: const PageRequest(limit: 2),
      authority: authority,
      authorityResolver: fixture.authorityResolver,
      context: fixture.context,
    ) as EngineSuccess<AuthorizedPlan>).value;
    return fixture;
  }

  final OperationContext context;
  final session = const SessionRef('session-1');
  final generation = const SourceGenerationStamp(
    projectId: 'project-1',
    profileId: 'profile-1',
    incarnationId: '0123456789abcdef0123456789abcdef',
    profileRevision: 1,
    sourceId: 'source-1',
  );
  final databaseId = 'database-1';
  final schema = SchemaSnapshot(
    schemaVersion: 2,
    sourceId: 'source-1',
    databaseId: 'database-1',
    tables: [
      SchemaTable(
        id: 'table-1',
        physicalName: 'Orders',
        objectKind: SchemaObjectKind.table,
        columns: [
          SchemaColumn(
            id: 'column-1',
            physicalName: 'Id',
            logicalType: 'integer',
            nullable: false,
          ),
        ],
      ),
    ],
    columns: const [],
    keys: const [],
    revision: 4,
    fingerprint: 'schema-fingerprint-4',
    visibility: SchemaVisibility.authorizedSubset,
  );
  final plan = QueryPlan(
    sourceScopes: const ['source-1'],
    ast: RelationalQueryAst(
      schemaVersion: 2,
      fields: const {
        'op': 'project',
        'columns': ['column-1'],
        'input': {'op': 'scan', 'tableId': 'table-1'},
      },
    ),
    parameterValues: const [],
    projection: const ['column-1'],
    filters: const [],
    aggregates: const [],
    order: const [],
    limit: 4,
    securityScope: const SecurityScope(
      principalId: 'principal-1',
      roleId: 'role-1',
    ),
    revision: 8,
  );
  final scopes = <RequiredScope>[
    RequiredScope(
      schemaVersion: 1,
      resource: SecurityResource(kind: 'source', id: 'source-1'),
      operations: ['catalog.read'],
    ),
    RequiredScope(
      schemaVersion: 1,
      resource: SecurityResource(kind: 'database', id: 'database-1'),
      operations: ['catalog.read'],
    ),
    RequiredScope(
      schemaVersion: 1,
      resource: SecurityResource(kind: 'table', id: 'table-1'),
      operations: ['query.read'],
    ),
  ];
  final _Authorization authorization = _Authorization();
  bool changePrivacyDuringProviderCall = false;
  bool multiplePages = false;
  bool privacyChanged = false;
  final providerRequestIds = <String>[];
  final providerTimeouts = <int>[];
  late AuthorizedPlan authorized;

  final TrustedQueryPlanRegistry planRegistry = TrustedQueryPlanRegistry(
    authorize: (plan, context) async => EngineResult.success(plan),
  );

  CurrentQueryAuthorityResolver get authorityResolver =>
      CurrentQueryAuthorityResolver(
        resolveGeneration: (session, context) async =>
            EngineResult.success(generation),
        resolveSchema: (
          session,
          generation,
          databaseId,
          tableIds,
          context,
        ) async => EngineResult.success(schema),
        authorization: authorization,
        resolvePrivacy: (generation, context) async => EngineResult.success(
          SourcePrivacyStamp(
            generation: generation,
            label: SourcePrivacyLabel.internal,
            policyRevision: 1,
            labelRevision: 1,
            purposeId: 'query',
            audienceId: 'analyst',
            evidenceId: privacyChanged ? 'changed' : 'stable',
          ),
        ),
      );

  RegisteredQueryResults results() {
    final binder = ProviderExecuteFrameBinder(
      resolveBinding: (plan, context) => planRegistry.resolveExecutionBinding(
        authorized: plan,
        authorityResolver: authorityResolver,
        context: context,
      ),
    );
    final execution = RegisteredQueryExecution(
      planRegistry: planRegistry,
      authorityResolver: authorityResolver,
      resolveFrame: binder.resolveFrame,
      executeProviderPage: (session, plan, page, context) async* {
        providerRequestIds.add(context.requestId);
        providerTimeouts.add(context.budget!.timeout.inMilliseconds);
        if (changePrivacyDuringProviderCall) {
          // The current privacy resolver changes after frame creation.
          privacyChanged = true;
        }
        yield EngineResult.success(
          QueryBatch(
            columns: [
              QueryColumn(id: 'column-1', name: 'Id', logicalType: 'integer'),
            ],
            rows: [
              [IntegerValue(page.cursor == null ? 1 : 2)],
            ],
            continuation: multiplePages && page.cursor == null
                ? 'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA'
                : null,
            partial: multiplePages && page.cursor == null,
            warnings: const <String>[],
          ),
        );
      },
    );
    return RegisteredQueryResults(execution: execution);
  }
}

final class _Authorization implements PermissionAuthorizationPort {
  int _next = 0;
  final Map<String, RequiredScope> _scopes = {};
  final Map<String, PermissionGrantSnapshot> _snapshots = {};

  @override
  Future<EngineResult<PermissionGrantRef>> authorizeRead(
    SessionRef session,
    RequiredScope scope,
    OperationContext context,
  ) async {
    final ref = PermissionGrantRef('query-grant-reference-${_next++}');
    _scopes[ref.value] = scope;
    return EngineResult.success(ref);
  }

  @override
  Future<EngineResult<PermissionGrantSnapshot>> resolveCurrentGrant(
    PermissionGrantRef grant,
    OperationContext context,
  ) async {
    final existing = _snapshots[grant.value];
    if (existing != null) return EngineResult.success(existing);
    final scope = _scopes[grant.value];
    if (scope == null)
      return EngineResult.failure(
        const EngineFailure(
          code: 'test.grant_missing',
          message: 'Test grant missing.',
        ),
      );
    final now = DateTime.now().toUtc();
    final value = PermissionGrantSnapshot(
      ref: grant,
      session: const SessionRef('session-1'),
      generation: const SourceGenerationStamp(
        projectId: 'project-1',
        profileId: 'profile-1',
        incarnationId: '0123456789abcdef0123456789abcdef',
        profileRevision: 1,
        sourceId: 'source-1',
      ),
      principalId: 'principal-1',
      roleId: 'role-1',
      scope: scope,
      policyRevision: 1,
      grantRevision: 1,
      checkedAt: now,
      expiresAt: now.add(const Duration(seconds: 25)),
    );
    _snapshots[grant.value] = value;
    return EngineResult.success(value);
  }
}
