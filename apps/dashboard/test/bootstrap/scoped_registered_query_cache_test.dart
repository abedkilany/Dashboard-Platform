import 'package:dashboard_app/bootstrap/scoped_registered_query_cache.dart';
import 'package:dashboard_cache_engine/cache_engine.dart';
import 'package:dashboard_query_engine/query_engine.dart';
import 'package:test/test.dart';

void main() {
  test(
    'reuses a complete result only for the same plan, page size, and principal',
    () async {
      final authorityState = _CurrentAuthorityState();
      final grants = _GrantPort();
      final scopedCache = ScopedQueryCache(
        authorization: grants,
        resolveCurrentAuthority: (scope, context) async => EngineResult.success(
          CurrentQueryCacheAuthority(
            session: scope.session,
            generation: scope.generation,
            databaseId: scope.databaseId,
            schemaRevision: scope.schemaRevision,
            schemaFingerprint: scope.schemaFingerprint,
            privacy: authorityState.privacy ?? scope.privacy,
          ),
        ),
      );
      final cache = SqlServerRegisteredQueryExecutionCache(scopedCache);
      final owner = _fixture(principal: 'principal-1', grants: grants);
      final otherPrincipal = _fixture(principal: 'principal-2', grants: grants);
      final otherPageSize = _fixture(
        principal: 'principal-1',
        pageLimit: 1,
        grants: grants,
      );
      final context = owner.context;
      final result = QueryBatch(
        columns: const [
          QueryColumn(id: 'column-1', name: 'Id', logicalType: 'integer'),
        ],
        rows: const [
          <TypedValue>[IntegerValue(7)],
        ],
        partial: false,
      );

      await cache.store(
        binding: owner.binding,
        batch: result,
        context: context,
      );
      expect(
        await cache.lookup(binding: owner.binding, context: context),
        same(result),
      );
      expect(
        await cache.lookup(
          binding: otherPrincipal.binding,
          context: otherPrincipal.context,
        ),
        isNull,
      );
      expect(
        await cache.lookup(
          binding: otherPageSize.binding,
          context: otherPageSize.context,
        ),
        isNull,
      );

      authorityState.privacy = _privacy(
        owner.generation,
        evidenceId: 'changed',
      );
      await expectLater(
        cache.lookup(binding: owner.binding, context: context),
        throwsStateError,
      );
    },
  );
}

_Fixture _fixture({
  required String principal,
  required _GrantPort grants,
  int pageLimit = 2,
}) {
  final generation = const SourceGenerationStamp(
    projectId: 'project-1',
    profileId: 'profile-1',
    incarnationId: '0123456789abcdef0123456789abcdef',
    profileRevision: 1,
    sourceId: 'source-1',
  );
  final session = SessionRef('session-$principal');
  final schema = SchemaSnapshot(
    schemaVersion: 2,
    sourceId: 'source-1',
    databaseId: 'database-1',
    tables: [
      SchemaTable(
        id: 'table-1',
        physicalName: 'Orders',
        objectKind: SchemaObjectKind.table,
        columns: const [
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
  final privacy = _privacy(generation);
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
  final now = DateTime.now().toUtc();
  final snapshots = <PermissionGrantSnapshot>[
    for (var index = 0; index < scopes.length; index++)
      PermissionGrantSnapshot(
        ref: PermissionGrantRef('$principal-grant-$index'),
        session: session,
        generation: generation,
        principalId: principal,
        roleId: 'role-1',
        scope: scopes[index],
        policyRevision: 1,
        grantRevision: 1,
        checkedAt: now,
        expiresAt: now.add(const Duration(minutes: 1)),
      ),
  ];
  grants.addAll(snapshots);
  final authority = CurrentQueryAuthority(
    session: session,
    generation: generation,
    schema: schema,
    grants: snapshots,
    privacy: privacy,
  );
  final plan = QueryPlan(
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
    securityScope: SecurityScope(principalId: principal, roleId: 'role-1'),
    revision: 5,
  );
  final binding = RegisteredQueryExecutionBinding(
    plan: plan,
    session: session,
    generation: generation,
    databaseId: 'database-1',
    tableIds: const ['table-1'],
    page: PageRequest(limit: pageLimit),
    authority: authority,
    planIdentity: 'authorized-plan-$principal',
  );
  final context = OperationContext(
    correlationId: 'query-cache-test',
    requestId: 'query-cache-$principal',
    cancellation: CancellationToken(),
    deadline: now.add(const Duration(minutes: 1)),
    projectId: 'project-1',
    principalId: principal,
    roleId: 'role-1',
    sourceScope: const ['source-1'],
    modelRevision: 5,
  );
  return _Fixture(binding: binding, context: context, generation: generation);
}

SourcePrivacyStamp _privacy(
  SourceGenerationStamp generation, {
  String evidenceId = 'privacy-evidence-1',
}) => SourcePrivacyStamp(
  generation: generation,
  label: SourcePrivacyLabel.internal,
  policyRevision: 1,
  labelRevision: 1,
  purposeId: 'dashboard-query',
  audienceId: 'analyst',
  evidenceId: evidenceId,
);

final class _Fixture {
  const _Fixture({
    required this.binding,
    required this.context,
    required this.generation,
  });
  final RegisteredQueryExecutionBinding binding;
  final OperationContext context;
  final SourceGenerationStamp generation;
}

final class _CurrentAuthorityState {
  SourcePrivacyStamp? privacy;
}

final class _GrantPort implements PermissionAuthorizationPort {
  final Map<String, PermissionGrantSnapshot> _grants = {};

  void addAll(Iterable<PermissionGrantSnapshot> grants) {
    for (final grant in grants) {
      _grants[grant.ref.value] = grant;
    }
  }

  @override
  Future<EngineResult<PermissionGrantRef>> authorizeRead(
    SessionRef session,
    RequiredScope scope,
    OperationContext context,
  ) async => const EngineResult.failure(
    EngineFailure(code: 'unused', message: 'Grant issuance is not expected.'),
  );

  @override
  Future<EngineResult<PermissionGrantSnapshot>> resolveCurrentGrant(
    PermissionGrantRef grant,
    OperationContext context,
  ) async {
    final snapshot = _grants[grant.value];
    if (snapshot == null) {
      return const EngineResult.failure(
        EngineFailure(code: 'missing', message: 'Grant is unavailable.'),
      );
    }
    return EngineResult.success(snapshot);
  }
}
