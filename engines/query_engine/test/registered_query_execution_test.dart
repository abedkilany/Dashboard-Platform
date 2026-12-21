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

  test('stores a complete single-page query in the cache', () async {
    final fixture = await _Fixture.create();
    final cache = _QueryExecutionCache();
    final output = await fixture
        .execution(cache: cache)
        .execute(
          fixture.authorized,
          fixture.context,
          (page, context) async => EngineResult.success(page.ref),
        )
        .toList();

    expect(output, hasLength(1));
    expect(output.single, isA<EngineSuccess<QueryResultRef>>());
    expect(cache.lookupCalls, 1);
    expect(cache.storeCalls, 1);
    expect(cache.stored?.partial, isFalse);
    expect(cache.stored?.continuation, isNull);
  });

  test('serves a complete cache hit without calling the provider', () async {
    final fixture = await _Fixture.create();
    fixture.providerFailure = true;
    final cache = _QueryExecutionCache(hit: _cachedQueryBatch());
    ResultPageLease? registeredPage;
    final output = await fixture.execution(cache: cache).execute(
      fixture.authorized,
      fixture.context,
      (page, context) async {
        registeredPage = page;
        return EngineResult.success(page.ref);
      },
    ).toList();

    expect(output, hasLength(1));
    expect(output.single, isA<EngineSuccess<QueryResultRef>>());
    expect(fixture.providerRequestIds, isEmpty);
    expect(cache.lookupCalls, 1);
    expect(cache.storeCalls, 0);
    expect(registeredPage?.pageOrdinal, 0);
    expect(
      registeredPage?.page.requireCleanBatch().rows,
      const <List<TypedValue>>[
        <TypedValue>[IntegerValue(7)],
      ],
    );
  });

  test(
    'keeps the cache-hit lease published after a first-page consumer stops',
    () async {
      final fixture = await _Fixture.create();
      final cache = _QueryExecutionCache(hit: _cachedQueryBatch());
      final results = fixture.results(cache: cache);
      final issued = await results
          .executeWithProvenance(fixture.authorized, fixture.context)
          .first;
      expect(issued, isA<EngineSuccess<QueryResultRef>>());
      final ref = (issued as EngineSuccess<QueryResultRef>).value;
      expect(
        await results.resolveCurrentResultPage(ref, fixture.context),
        isA<EngineSuccess<ResultPageLease>>(),
      );
      expect(fixture.providerRequestIds, isEmpty);
    },
  );

  test(
    'revokes undisclosed page leases when a multi-page consumer stops',
    () async {
      final fixture = await _Fixture.create();
      fixture.multiplePages = true;
      final results = fixture.results();
      final issued = await results
          .executeWithProvenance(fixture.authorized, fixture.context)
          .first;
      expect(issued, isA<EngineSuccess<QueryResultRef>>());
      final ref = (issued as EngineSuccess<QueryResultRef>).value;
      final first = await results.resolveCurrentResultPage(
        ref,
        fixture.context,
      );
      expect(first, isA<EngineSuccess<ResultPageLease>>());
      expect(
        results.retainedBytes,
        (first as EngineSuccess<ResultPageLease>).value.page.measuredBytes,
      );
    },
  );

  test('does not store a partial multi-page provider result', () async {
    final fixture = await _Fixture.create();
    fixture.multiplePages = true;
    final cache = _QueryExecutionCache();
    final output = await fixture
        .execution(cache: cache)
        .execute(
          fixture.authorized,
          fixture.context,
          (page, context) async => EngineResult.success(page.ref),
        )
        .toList();

    expect(output, hasLength(2));
    expect(cache.lookupCalls, 1);
    expect(cache.storeCalls, 0);
  });

  test('rejects a cache hit if authority changes during lookup', () async {
    final fixture = await _Fixture.create();
    final cache = _QueryExecutionCache(
      hit: _cachedQueryBatch(),
      onLookup: () => fixture.authorization.revoked = true,
    );
    var registrations = 0;
    final output = await fixture.execution(cache: cache).execute(
      fixture.authorized,
      fixture.context,
      (page, context) async {
        registrations++;
        return EngineResult.success(page.ref);
      },
    ).toList();

    expect(output, hasLength(1));
    expect(output.single, isA<EngineFailed<QueryResultRef>>());
    expect(registrations, 0);
    expect(fixture.providerRequestIds, isEmpty);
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
    'rejects changed privacy authority before result registration',
    () async {
      final fixture = await _Fixture.create();
      fixture.changePrivacyDuringProviderCall = true;
      var registrationCalls = 0;

      final results = await fixture.execution().execute(
        fixture.authorized,
        fixture.context,
        (page, context) async {
          registrationCalls++;
          return EngineResult.success(page.ref);
        },
      ).toList();

      expect(results, hasLength(1));
      expect(results.single, isA<EngineFailed<QueryResultRef>>());
      expect(registrationCalls, 0);
      expect(
        (results.single as EngineFailed<QueryResultRef>).failure.code,
        'query.current_authority_changed',
      );
    },
  );

  test('rejects revoked permission before result registration', () async {
    final fixture = await _Fixture.create();
    fixture.revokePermissionDuringProviderCall = true;
    var registrationCalls = 0;
    final result = await fixture.execution().execute(
      fixture.authorized,
      fixture.context,
      (page, context) async {
        registrationCalls++;
        return EngineResult.success(page.ref);
      },
    ).toList();
    expect(result, hasLength(1));
    expect(result.single, isA<EngineFailed<QueryResultRef>>());
    expect(registrationCalls, 0);
    expect(
      (result.single as EngineFailed<QueryResultRef>).failure.code,
      'query.current_authority_changed',
    );
  });

  test('provider failure leaves no registered result pages', () async {
    final fixture = await _Fixture.create();
    fixture.providerFailure = true;
    var registrationCalls = 0;

    final results = await fixture.execution().execute(
      fixture.authorized,
      fixture.context,
      (page, context) async {
        registrationCalls++;
        return EngineResult.success(page.ref);
      },
    ).toList();

    expect(results, hasLength(1));
    expect(results.single, isA<EngineFailed<QueryResultRef>>());
    expect(registrationCalls, 0);
  });

  test(
    'cancellation during provider I/O leaves no registered result pages',
    () async {
      final fixture = await _Fixture.create();
      fixture.cancelDuringProviderCall = true;
      var registrationCalls = 0;

      final results = await fixture.execution().execute(
        fixture.authorized,
        fixture.context,
        (page, context) async {
          registrationCalls++;
          return EngineResult.success(page.ref);
        },
      ).toList();

      expect(results, hasLength(1));
      expect(results.single, isA<EngineFailed<QueryResultRef>>());
      expect(registrationCalls, 0);
    },
  );

  test(
    'expired execution deadline leaves no registered result pages',
    () async {
      final fixture = await _Fixture.create();
      final expiredContext = OperationContext(
        correlationId: fixture.context.correlationId,
        requestId: fixture.context.requestId,
        cancellation: fixture.context.cancellation,
        deadline: DateTime.now().toUtc().subtract(const Duration(seconds: 1)),
        projectId: fixture.context.projectId,
        principalId: fixture.context.principalId,
        roleId: fixture.context.roleId,
        sourceScope: fixture.context.sourceScope,
        budget: fixture.context.budget,
        modelRevision: fixture.context.modelRevision,
      );
      var registrationCalls = 0;

      final results = await fixture.execution().execute(
        fixture.authorized,
        expiredContext,
        (page, context) async {
          registrationCalls++;
          return EngineResult.success(page.ref);
        },
      ).toList();

      expect(results, hasLength(1));
      expect(results.single, isA<EngineFailed<QueryResultRef>>());
      expect(fixture.providerRequestIds, isEmpty);
      expect(registrationCalls, 0);
    },
  );

  test(
    'mid-registration failure revokes earlier pages before publication',
    () async {
      final fixture = await _Fixture.create();
      fixture.multiplePages = true;
      final registered = <QueryResultRef>[];
      final revoked = <QueryResultRef>[];
      var registrationCalls = 0;

      final results = await fixture
          .execution()
          .execute(
            fixture.authorized,
            fixture.context,
            (page, context) async {
              registrationCalls++;
              if (registrationCalls == 2) {
                return const EngineResult<QueryResultRef>.failure(
                  EngineFailure(
                    code: 'test.registration_failed',
                    message: 'Injected registration failure.',
                  ),
                );
              }
              registered.add(page.ref);
              return EngineResult.success(page.ref);
            },
            revokePage: (ref, context) async {
              revoked.add(ref);
            },
          )
          .toList();

      expect(results, hasLength(1));
      expect(results.single, isA<EngineFailed<QueryResultRef>>());
      expect(registrationCalls, 2);
      expect(registered, hasLength(1));
      expect(revoked, registered);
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
  bool revokePermissionDuringProviderCall = false;
  bool providerFailure = false;
  bool cancelDuringProviderCall = false;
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

  RegisteredQueryExecution execution({RegisteredQueryExecutionCache? cache}) {
    final binder = ProviderExecuteFrameBinder(
      resolveBinding: (plan, context) => planRegistry.resolveExecutionBinding(
        authorized: plan,
        authorityResolver: authorityResolver,
        context: context,
      ),
    );
    return RegisteredQueryExecution(
      planRegistry: planRegistry,
      authorityResolver: authorityResolver,
      resolveFrame: binder.resolveFrame,
      executeProviderPage: (session, plan, page, context) async* {
        providerRequestIds.add(context.requestId);
        providerTimeouts.add(context.budget!.timeout.inMilliseconds);
        if (providerFailure) {
          yield const EngineResult<QueryBatch>.failure(
            EngineFailure(
              code: 'test.provider_failed',
              message: 'Injected provider failure.',
            ),
          );
          return;
        }
        if (cancelDuringProviderCall) {
          context.cancellation.cancel();
          yield EngineResult.success(
            QueryBatch(
              columns: const [
                QueryColumn(id: 'column-1', name: 'Id', logicalType: 'integer'),
              ],
              rows: const [
                <TypedValue>[IntegerValue(1)],
              ],
              partial: false,
            ),
          );
          return;
        }
        if (revokePermissionDuringProviderCall) {
          authorization.revoked = true;
        }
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
      cache: cache,
    );
  }

  RegisteredQueryResults results({RegisteredQueryExecutionCache? cache}) =>
      RegisteredQueryResults(execution: execution(cache: cache));
}

QueryBatch _cachedQueryBatch() => QueryBatch(
  columns: const [
    QueryColumn(id: 'column-1', name: 'Id', logicalType: 'integer'),
  ],
  rows: const [
    <TypedValue>[IntegerValue(7)],
  ],
  partial: false,
);

final class _QueryExecutionCache implements RegisteredQueryExecutionCache {
  _QueryExecutionCache({this.hit, this.onLookup});

  final QueryBatch? hit;
  final void Function()? onLookup;
  int lookupCalls = 0;
  int storeCalls = 0;
  QueryBatch? stored;

  @override
  Future<QueryBatch?> lookup({
    required RegisteredQueryExecutionBinding binding,
    required OperationContext context,
  }) async {
    lookupCalls++;
    onLookup?.call();
    return hit;
  }

  @override
  Future<void> store({
    required RegisteredQueryExecutionBinding binding,
    required QueryBatch batch,
    required OperationContext context,
  }) async {
    storeCalls++;
    stored = batch;
  }
}

final class _Authorization implements PermissionAuthorizationPort {
  int _next = 0;
  bool revoked = false;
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
    if (revoked) {
      return const EngineResult<PermissionGrantSnapshot>.failure(
        EngineFailure(
          code: 'test.grant_revoked',
          message: 'Injected grant revocation.',
        ),
      );
    }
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
