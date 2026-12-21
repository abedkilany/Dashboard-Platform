import 'package:dashboard_contracts/dashboard_contracts.dart';
import 'package:dashboard_query_engine/src/current_query_authority_resolver.dart';
import 'package:dashboard_query_engine/src/provider_execute_frame_binder.dart';
import 'package:dashboard_query_engine/src/registered_catalog_preview.dart';
import 'package:dashboard_query_engine/src/registered_catalog_preview_execution.dart';
import 'package:test/test.dart';

void main() {
  test(
    'fetches one bounded page and forwards an opaque cursor on Next',
    () async {
      final fixture = await _Fixture.create();
      final requests = <PageRequest>[];
      fixture.execute = (page, context) {
        requests.add(page);
        return Stream.value(
          EngineResult<QueryBatch>.success(
            page.cursor == null
                ? _batch(rows: 2, cursor: 'provider cursor/page-two')
                : _batch(rows: 1),
          ),
        );
      };

      final first = (await fixture.run(fixture.firstPlan))!;
      expect(requests, hasLength(1));
      expect(requests.single.limit, 2);
      expect(requests.single.cursor, isNull);
      expect(first.pageOrdinal, 0);
      final cursor = first.page.maskedBatchForErrorAwareProcessing.continuation;
      expect(cursor, matches(RegExp(r'^[A-Za-z0-9_-]{43}$')));
      expect(cursor, isNot('provider cursor/page-two'));

      final next =
          (await fixture.issue(cursor!)) as EngineSuccess<AuthorizedPlan>;
      final second = (await fixture.run(next.value))!;
      expect(requests, hasLength(2));
      expect(requests.last.cursor, 'provider cursor/page-two');
      expect(second.requestedCursor, cursor);
      expect(second.executionId, first.executionId);
      expect(second.pageOrdinal, 1);
      expect(
        second.page.maskedBatchForErrorAwareProcessing.continuation,
        isNull,
      );
    },
  );

  test('continuation is single use and scope bound', () async {
    final fixture = await _Fixture.create();
    fixture.execute = (page, context) => Stream.value(
      EngineResult<QueryBatch>.success(
        _batch(rows: 2, cursor: 'provider-next'),
      ),
    );
    final first = (await fixture.run(fixture.firstPlan))!;
    final cursor = first.page.maskedBatchForErrorAwareProcessing.continuation!;
    final crossScope = await fixture.previews.issueCatalogPreview(
      canonicalPlan: fixture.query,
      session: fixture.session,
      generation: fixture.generation,
      databaseId: 'database-1',
      tableId: 'table-1',
      projection: const ['column-1'],
      page: PageRequest(limit: 2, cursor: cursor),
      authority: fixture.authority,
      context: fixture.withProject('other-project'),
    );
    expect(crossScope, isA<EngineFailed<AuthorizedPlan>>());
    final next = await fixture.issue(cursor);
    final replay = await fixture.issue(cursor);
    expect(next, isA<EngineSuccess<AuthorizedPlan>>());
    expect(replay, isA<EngineFailed<AuthorizedPlan>>());
  });

  test('stops on cancellation before requesting provider data', () async {
    final fixture = await _Fixture.create();
    final cancellation = CancellationToken()..cancel();
    final context = fixture.withCancellation(cancellation);
    var calls = 0;
    fixture.execute = (page, context) {
      calls++;
      return Stream.value(EngineResult<QueryBatch>.success(_batch(rows: 1)));
    };

    final result = await fixture.run(fixture.firstPlan, context: context);
    expect(calls, 0);
    expect(result, isNull);
  });

  test('discards a provider page cancelled while it is in flight', () async {
    final fixture = await _Fixture.create();
    var calls = 0;
    fixture.execute = (page, context) {
      calls++;
      context.cancellation.cancel();
      return Stream.value(EngineResult<QueryBatch>.success(_batch(rows: 2)));
    };

    final result = await fixture.run(fixture.firstPlan);
    expect(calls, 1);
    expect(result, isNull);
  });

  test('discards a page when privacy changes during provider I/O', () async {
    final fixture = await _Fixture.create();
    fixture.execute = (page, context) {
      fixture.privacyChanged = true;
      return Stream.value(EngineResult<QueryBatch>.success(_batch(rows: 1)));
    };

    expect(await fixture.run(fixture.firstPlan), isNull);
  });

  test(
    'discards a page when its permission is revoked during provider I/O',
    () async {
      final fixture = await _Fixture.create();
      fixture.execute = (page, context) {
        fixture.authorization.revoked = true;
        return Stream.value(EngineResult<QueryBatch>.success(_batch(rows: 1)));
      };

      expect(await fixture.run(fixture.firstPlan), isNull);
    },
  );

  test(
    'rolls back the page and cursor when result registration fails',
    () async {
      final fixture = await _Fixture.create();
      fixture.execute = (page, context) => Stream.value(
        EngineResult<QueryBatch>.success(
          _batch(rows: 2, cursor: 'provider-next'),
        ),
      );
      ResultPageLease? attemptedPage;
      final revoked = <QueryResultRef>[];
      final binder = ProviderExecuteFrameBinder(
        resolveBinding: fixture.previews.resolveProviderBinding,
      );
      final execution = RegisteredCatalogPreviewExecution(
        previews: fixture.previews,
        resolveFrame: binder.resolveFrame,
        executeProviderPage: (session, plan, page, context) =>
            fixture.execute(page, context),
      );

      final output = await execution.execute(
        fixture.firstPlan,
        fixture.context,
        (page, context) async {
          attemptedPage = page;
          return const EngineResult<QueryResultRef>.failure(
            EngineFailure(
              code: 'test.registration_failed',
              message: 'Injected registration failure.',
            ),
          );
        },
        revokePreviewPage: (ref, context) async => revoked.add(ref),
      ).toList();

      expect(output, hasLength(1));
      expect(output.single, isA<EngineFailed<QueryResultRef>>());
      expect(attemptedPage, isNotNull);
      expect(revoked, <QueryResultRef>[attemptedPage!.ref]);
      final cursor =
          attemptedPage!.page.maskedBatchForErrorAwareProcessing.continuation!;
      expect(await fixture.issue(cursor), isA<EngineFailed<AuthorizedPlan>>());
    },
  );

  test(
    'invalidated session rejects a previously issued preview plan',
    () async {
      final fixture = await _Fixture.create();
      fixture.execute = (page, context) => Stream.value(
        EngineResult<QueryBatch>.success(
          _batch(rows: 2, cursor: 'provider-next'),
        ),
      );
      final first = (await fixture.run(fixture.firstPlan))!;
      final cursor =
          first.page.maskedBatchForErrorAwareProcessing.continuation!;
      fixture.previews.invalidateSession(fixture.session, fixture.generation);
      var providerCalls = 0;
      fixture.execute = (page, context) {
        providerCalls++;
        return Stream.value(EngineResult<QueryBatch>.success(_batch(rows: 1)));
      };

      expect(await fixture.run(fixture.firstPlan), isNull);
      expect(providerCalls, 0);
      expect(await fixture.issue(cursor), isA<EngineFailed<AuthorizedPlan>>());
    },
  );

  test(
    'revokes a registered page if authority changes during registration',
    () async {
      final fixture = await _Fixture.create();
      final revoked = <QueryResultRef>[];
      final binder = ProviderExecuteFrameBinder(
        resolveBinding: fixture.previews.resolveProviderBinding,
      );
      final execution = RegisteredCatalogPreviewExecution(
        previews: fixture.previews,
        resolveFrame: binder.resolveFrame,
        executeProviderPage: (session, plan, page, context) =>
            fixture.execute(page, context),
      );

      final output = await execution.execute(
        fixture.firstPlan,
        fixture.context,
        (page, context) async {
          fixture.authorization.revoked = true;
          return EngineResult.success(page.ref);
        },
        revokePreviewPage: (ref, context) async => revoked.add(ref),
      ).toList();

      expect(output, hasLength(1));
      expect(output.single, isA<EngineFailed<QueryResultRef>>());
      expect(revoked, hasLength(1));
    },
  );

  test('stops waiting when the bounded provider deadline expires', () async {
    final fixture = await _Fixture.create();
    var calls = 0;
    fixture.execute = (page, context) {
      calls++;
      return Stream<EngineResult<QueryBatch>>.periodic(
        const Duration(seconds: 2),
        (_) => EngineResult<QueryBatch>.success(_batch(rows: 1)),
      );
    };
    final context = fixture.withBudget(
      const ExecutionBudget(
        maxRows: 2,
        maxBytes: 4096,
        timeout: Duration(milliseconds: 500),
        maxConcurrency: 1,
      ),
    );

    final result = await fixture.run(fixture.firstPlan, context: context);
    expect(calls, 1);
    expect(result, isNull);
  });

  test('rejects provider pages beyond row and byte budgets', () async {
    final fixture = await _Fixture.create();
    fixture.execute = (page, context) =>
        Stream.value(EngineResult<QueryBatch>.success(_batch(rows: 3)));
    expect(await fixture.run(fixture.firstPlan), isNull);

    fixture.execute = (page, context) =>
        Stream.value(EngineResult<QueryBatch>.success(_batch(rows: 1)));
    expect(await fixture.run(fixture.firstPlan, maxPageBytes: 1), isNull);
  });
}

QueryBatch _batch({required int rows, String? cursor}) => QueryBatch(
  columns: const [
    QueryColumn(id: 'column-1', name: 'Id', logicalType: 'integer'),
  ],
  rows: List<List<TypedValue>>.generate(
    rows,
    (index) => <TypedValue>[IntegerValue(index + 1)],
  ),
  continuation: cursor,
  partial: cursor != null,
);

final class _Fixture {
  _Fixture({
    required this.context,
    required this.generation,
    required this.session,
    required this.schema,
    required this.privacy,
    required this.grants,
    required this.authority,
    required this.previews,
    required this.query,
    required this.firstPlan,
    required this.authorization,
    required this.authorityState,
  });

  final OperationContext context;
  final SourceGenerationStamp generation;
  final SessionRef session;
  final SchemaSnapshot schema;
  final SourcePrivacyStamp privacy;
  final List<PermissionGrantSnapshot> grants;
  final CurrentQueryAuthority authority;
  final RegisteredCatalogPreviews previews;
  final QueryPlan query;
  final AuthorizedPlan firstPlan;
  Stream<EngineResult<QueryBatch>> Function(PageRequest, OperationContext)
  execute = (page, context) =>
      Stream.value(EngineResult<QueryBatch>.success(_batch(rows: 1)));
  final _Authorization authorization;
  final _PreviewAuthorityState authorityState;
  bool get privacyChanged => authorityState.privacyChanged;
  set privacyChanged(bool value) => authorityState.privacyChanged = value;

  static Future<_Fixture> create() async {
    final now = DateTime.now().toUtc();
    final generation = SourceGenerationStamp(
      projectId: 'project-1',
      profileId: 'profile-1',
      incarnationId: '0123456789abcdef0123456789abcdef',
      profileRevision: 1,
      sourceId: 'source-1',
    );
    const session = SessionRef('session-1');
    final context = OperationContext(
      correlationId: 'preview-pages',
      requestId: 'preview-request',
      cancellation: CancellationToken(),
      deadline: now.add(const Duration(minutes: 1)),
      projectId: 'project-1',
      principalId: 'principal-1',
      roleId: 'role-1',
      sourceScope: const ['source-1'],
      modelRevision: 7,
      budget: const ExecutionBudget(
        maxRows: 2,
        maxBytes: 4096,
        timeout: Duration(seconds: 5),
        maxConcurrency: 1,
      ),
    );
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
      revision: 3,
      fingerprint: 'schema-fingerprint',
      visibility: SchemaVisibility.authorizedSubset,
    );
    final privacy = SourcePrivacyStamp(
      generation: generation,
      label: SourcePrivacyLabel.internal,
      policyRevision: 1,
      labelRevision: 1,
      purposeId: 'dashboard-preview',
      audienceId: 'analyst',
      evidenceId: 'privacy-evidence',
    );
    final scopes = <RequiredScope>[
      RequiredScope(
        schemaVersion: 1,
        resource: const SecurityResource(kind: 'source', id: 'source-1'),
        operations: const ['catalog.read'],
      ),
      RequiredScope(
        schemaVersion: 1,
        resource: const SecurityResource(kind: 'database', id: 'database-1'),
        operations: const ['catalog.read'],
      ),
      RequiredScope(
        schemaVersion: 1,
        resource: const SecurityResource(kind: 'table', id: 'table-1'),
        operations: const ['preview.read'],
      ),
    ];
    final grants = <PermissionGrantSnapshot>[
      for (var index = 0; index < scopes.length; index++)
        PermissionGrantSnapshot(
          ref: PermissionGrantRef('grant-preview-$index'),
          session: session,
          generation: generation,
          principalId: 'principal-1',
          roleId: 'role-1',
          scope: scopes[index],
          policyRevision: 1,
          grantRevision: 1,
          checkedAt: now,
          expiresAt: now.add(const Duration(minutes: 2)),
        ),
    ];
    final authority = CurrentQueryAuthority(
      session: session,
      generation: generation,
      schema: schema,
      grants: grants,
      privacy: privacy,
    );
    final authorization = _Authorization(grants);
    final authorityState = _PreviewAuthorityState();
    final query = QueryPlan(
      sourceScopes: const ['source-1'],
      ast: RelationalQueryAst(
        schemaVersion: 2,
        fields: const {
          'op': 'project',
          'input': {'op': 'scan', 'tableId': 'table-1'},
          'columns': ['column-1'],
        },
      ),
      parameterValues: const [],
      projection: const ['column-1'],
      filters: const [],
      aggregates: const [],
      order: const [],
      limit: 2,
      securityScope: const SecurityScope(
        principalId: 'principal-1',
        roleId: 'role-1',
      ),
      revision: 7,
    );
    final resolver = CurrentQueryAuthorityResolver(
      resolveGeneration: (session, context) async =>
          EngineResult.success(generation),
      resolveSchema: (session, generation, database, tables, context) async =>
          EngineResult.success(schema),
      authorization: authorization,
      resolvePrivacy: (generation, context) async => EngineResult.success(
        SourcePrivacyStamp(
          generation: generation,
          label: SourcePrivacyLabel.internal,
          policyRevision: 1,
          labelRevision: 1,
          purposeId: 'dashboard-preview',
          audienceId: 'analyst',
          evidenceId: authorityState.privacyChanged
              ? 'privacy-changed'
              : privacy.evidenceId,
        ),
      ),
    );
    final previews = RegisteredCatalogPreviews(authorityResolver: resolver);
    final issued = await previews.issueCatalogPreview(
      canonicalPlan: query,
      session: session,
      generation: generation,
      databaseId: 'database-1',
      tableId: 'table-1',
      projection: const ['column-1'],
      page: const PageRequest(limit: 2),
      authority: authority,
      context: context,
    );
    return _Fixture(
      context: context,
      generation: generation,
      session: session,
      schema: schema,
      privacy: privacy,
      grants: grants,
      authority: authority,
      previews: previews,
      query: query,
      firstPlan: (issued as EngineSuccess<AuthorizedPlan>).value,
      authorization: authorization,
      authorityState: authorityState,
    );
  }

  Future<EngineResult<AuthorizedPlan>> issue(String cursor) async {
    final issued = await previews.issueCatalogPreview(
      canonicalPlan: query,
      session: session,
      generation: generation,
      databaseId: 'database-1',
      tableId: 'table-1',
      projection: const ['column-1'],
      page: PageRequest(limit: 2, cursor: cursor),
      authority: authority,
      context: context,
    );
    return issued;
  }

  OperationContext withProject(String projectId) => OperationContext(
    correlationId: context.correlationId,
    requestId: context.requestId,
    cancellation: context.cancellation,
    deadline: context.deadlineUtc,
    projectId: projectId,
    principalId: context.principalId,
    roleId: context.roleId,
    sourceScope: context.sourceScope,
    budget: context.budget,
    modelRevision: context.modelRevision,
  );

  OperationContext withCancellation(CancellationToken cancellation) =>
      OperationContext(
        correlationId: context.correlationId,
        requestId: context.requestId,
        cancellation: cancellation,
        deadline: context.deadlineUtc,
        projectId: context.projectId,
        principalId: context.principalId,
        roleId: context.roleId,
        sourceScope: context.sourceScope,
        budget: context.budget,
        modelRevision: context.modelRevision,
      );

  OperationContext withBudget(ExecutionBudget budget) => OperationContext(
    correlationId: context.correlationId,
    requestId: context.requestId,
    cancellation: context.cancellation,
    deadline: context.deadlineUtc,
    projectId: context.projectId,
    principalId: context.principalId,
    roleId: context.roleId,
    sourceScope: context.sourceScope,
    budget: budget,
    modelRevision: context.modelRevision,
  );

  Future<ResultPageLease?> run(
    AuthorizedPlan plan, {
    OperationContext? context,
    int maxPageBytes = 1024 * 1024,
  }) async {
    final binder = ProviderExecuteFrameBinder(
      resolveBinding: previews.resolveProviderBinding,
    );
    final execution = RegisteredCatalogPreviewExecution(
      previews: previews,
      resolveFrame: binder.resolveFrame,
      executeProviderPage: (session, plan, page, context) =>
          execute(page, context),
      maxPageBytes: maxPageBytes,
    );
    ResultPageLease? lease;
    final output = await execution.execute(plan, context ?? this.context, (
      page,
      context,
    ) async {
      lease = page;
      return EngineResult.success(page.ref);
    }).toList();
    return output.single is EngineSuccess<QueryResultRef> ? lease : null;
  }
}

final class _PreviewAuthorityState {
  bool privacyChanged = false;
}

final class _Authorization implements PermissionAuthorizationPort {
  _Authorization(this.grants);
  final List<PermissionGrantSnapshot> grants;
  bool revoked = false;
  @override
  Future<EngineResult<PermissionGrantRef>> authorizeRead(
    SessionRef session,
    RequiredScope scope,
    OperationContext context,
  ) async => const EngineResult.failure(
    EngineFailure(
      code: 'test.unexpected',
      message: 'Unexpected grant request.',
    ),
  );
  @override
  Future<EngineResult<PermissionGrantSnapshot>> resolveCurrentGrant(
    PermissionGrantRef grant,
    OperationContext context,
  ) async {
    if (revoked) {
      return const EngineResult<PermissionGrantSnapshot>.failure(
        EngineFailure(
          code: 'test.revoked',
          message: 'Injected grant revocation.',
        ),
      );
    }
    for (final item in grants) {
      if (item.ref.value == grant.value) return EngineResult.success(item);
    }
    return const EngineResult.failure(
      EngineFailure(code: 'test.missing', message: 'Grant unavailable.'),
    );
  }
}
