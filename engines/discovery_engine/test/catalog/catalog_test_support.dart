import 'package:dashboard_contracts/dashboard_contracts.dart';

import '../../lib/src/catalog/catalog_access_guard.dart';
import '../../lib/src/catalog/catalog_discovery_service.dart';
import '../../lib/src/catalog/catalog_preview_service.dart';

final testGeneration = SourceGenerationStamp(
  projectId: 'project-1',
  profileId: 'profile-1',
  incarnationId: '0123456789abcdef0123456789abcdef',
  profileRevision: 3,
  sourceId: 'source-1',
);

OperationContext testContext({
  CancellationToken? cancellation,
  String? principalId = 'principal-1',
  String? roleId,
  int? modelRevision = 1,
}) =>
    OperationContext(
      correlationId: 'request-1',
      projectId: 'project-1',
      principalId: principalId,
      roleId: roleId,
      modelRevision: modelRevision,
      sourceScope: const <String>['source-1'],
      cancellation: cancellation ?? CancellationToken(),
      deadline: DateTime.now().toUtc().add(const Duration(minutes: 1)),
    );

CatalogDiscoveryService buildDiscoveryService({
  required TestConnector connector,
  required TestPermissions permissions,
  TestProfiles profiles = const TestProfiles(),
}) =>
    CatalogDiscoveryService(
      connector: connector,
      access: _access(profiles, permissions),
    );

CatalogPreviewService buildPreviewService({
  required TestPermissions permissions,
  TestConnector? connector,
  AuthorizeCatalogPreview? authorizeCatalogPreview,
  ErrorAwareQueryResultsPort? queryResults,
  TestProfiles profiles = const TestProfiles(),
}) =>
    _buildPreviewService(
      connector: connector,
      access: _access(profiles, permissions),
      authorizeCatalogPreview: authorizeCatalogPreview,
      queryResults: queryResults,
    );

CatalogPreviewService _buildPreviewService({
  required TestConnector? connector,
  required CatalogAccessGuard access,
  required AuthorizeCatalogPreview? authorizeCatalogPreview,
  required ErrorAwareQueryResultsPort? queryResults,
}) {
  final discovery = connector == null
      ? null
      : CatalogDiscoveryService(connector: connector, access: access);
  return CatalogPreviewService(
    resolveCurrentSchema: discovery?.resolveCurrentQuerySchema,
    access: access,
    authorizeCatalogPreview: authorizeCatalogPreview,
    queryResults: queryResults,
  );
}

CatalogAccessGuard _access(TestProfiles profiles, TestPermissions permissions) =>
    CatalogAccessGuard(
      profiles: profiles,
      authorization: permissions,
      readSessionGeneration: (session, context) async => testGeneration,
    );

class TestConnector implements ConnectorPort {
  TestConnector({
    this.schemaOverride,
    this.schemaPages,
    this.databaseNextCursor,
  });
  final SchemaSnapshot? schemaOverride;
  final List<SchemaSnapshot>? schemaPages;
  final String? databaseNextCursor;
  int listCalls = 0;
  int schemaCalls = 0;

  @override
  Future<EngineResult<Page<CatalogDatabase>>> listDatabases(
    SessionRef session,
    PageRequest page,
    OperationContext context,
  ) async {
    listCalls++;
    return EngineResult<Page<CatalogDatabase>>.success(
      Page<CatalogDatabase>(
        items: <CatalogDatabase>[
          CatalogDatabase(
            schemaVersion: 1,
            sourceId: 'source-1',
            id: 'database-1',
            name: 'Warehouse',
          ),
        ],
        nextCursor: databaseNextCursor,
      ),
    );
  }

  @override
  Future<EngineResult<SchemaSnapshot>> schema(
    SessionRef session,
    DatabaseId database,
    PageRequest page,
    OperationContext context,
  ) async {
    schemaCalls++;
    final pages = schemaPages;
    if (pages != null) {
      final previousIndex = page.cursor == null
          ? -1
          : pages.indexWhere((snapshot) => snapshot.nextCursor == page.cursor);
      final pageIndex = page.cursor == null ? 0 : previousIndex + 1;
      if ((page.cursor != null && previousIndex < 0) ||
          pageIndex < 0 ||
          pageIndex >= pages.length) {
        return EngineResult<SchemaSnapshot>.failure(
          const EngineFailure(
            code: 'catalog.cursor.invalid',
            message: 'Fixture cursor is invalid.',
          ),
        );
      }
      return EngineResult<SchemaSnapshot>.success(pages[pageIndex]);
    }
    final override = schemaOverride;
    if (override != null) {
      return EngineResult<SchemaSnapshot>.success(override);
    }
    return EngineResult<SchemaSnapshot>.success(
      SchemaSnapshot(
        sourceId: 'source-1',
        databaseId: database,
        tables: <SchemaTable>[
          SchemaTable(
            id: 'table-1',
            physicalName: 'Orders',
            objectKind: SchemaObjectKind.table,
            columns: const <SchemaColumn>[
              SchemaColumn(
                id: 'column-1',
                physicalName: 'OrderId',
                logicalType: 'integer',
                nullable: false,
              ),
            ],
          ),
        ],
        columns: const <SchemaColumn>[
          SchemaColumn(
            id: 'column-1',
            physicalName: 'OrderId',
            logicalType: 'integer',
            nullable: false,
          ),
        ],
        keys: const <SchemaKey>[],
        revision: 1,
        fingerprint: 'sha256:one',
        schemaVersion: 2,
        visibility: SchemaVisibility.authorizedSubset,
      ),
    );
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class TestProfiles implements ConnectionProfilePort {
  const TestProfiles({this.current = true});
  final bool current;

  @override
  Future<ConnectionProfile?> getById(String id, OperationContext context) async {
    if (!current) return null;
    return ConnectionProfile(
      id: 'profile-1',
      incarnationId: testGeneration.incarnationId,
      projectId: 'project-1',
      name: 'Primary',
      providerId: 'sql_server',
      endpoint: Uri.parse('tcp://localhost:1433'),
      credential: null,
      parameters: const <String, ConnectionParameterValue?>{},
      revision: 3,
    );
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class TestPermissions implements PermissionAuthorizationPort {
  TestPermissions({
    this.granted = false,
    this.changingRevision = false,
    this.changingBetweenPages = false,
    this.changingPolicyBetweenPages = false,
  });
  final bool granted;
  final bool changingRevision;
  final bool changingBetweenPages;
  final bool changingPolicyBetweenPages;
  int _calls = 0;
  final Map<String, (SessionRef, RequiredScope, int, String?, String?, int)>
  _issued = {};

  @override
  Future<EngineResult<PermissionGrantRef>> authorizeRead(
    SessionRef session,
    RequiredScope scope,
    OperationContext context,
  ) async {
    if (!granted) {
      return EngineResult<PermissionGrantRef>.failure(
        const EngineFailure(
          code: 'catalog.authorization.unknown',
          message: 'The fixture has no active grant.',
        ),
      );
    }
    _calls++;
    final version = changingRevision
        ? _calls
        : changingBetweenPages && _calls > 4
        ? 2
        : 1;
    final policyRevision = changingPolicyBetweenPages && _calls > 4 ? 2 : 1;
    final ref = PermissionGrantRef(
      'fixture-grant-reference-${version.toString().padLeft(4, '0')}',
    );
    _issued[ref.value] = (
      session,
      scope,
      version,
      context.principalId,
      context.roleId,
      policyRevision,
    );
    return EngineResult<PermissionGrantRef>.success(ref);
  }

  @override
  Future<EngineResult<PermissionGrantSnapshot>> resolveCurrentGrant(
    PermissionGrantRef grant,
    OperationContext context,
  ) async {
    final issued = _issued[grant.value];
    if (issued == null) {
      return EngineResult<PermissionGrantSnapshot>.failure(
        const EngineFailure(
          code: 'catalog.authorization.unknown',
          message: 'The fixture grant is unregistered.',
        ),
      );
    }
    final now = DateTime.now().toUtc();
    return EngineResult<PermissionGrantSnapshot>.success(
      PermissionGrantSnapshot(
        ref: grant,
        session: issued.$1,
        generation: testGeneration,
        principalId: issued.$4 ?? 'missing-principal',
        roleId: issued.$5,
        scope: issued.$2,
        policyRevision: issued.$6,
        grantRevision: issued.$3,
        checkedAt: now,
        expiresAt: now.add(const Duration(seconds: 10)),
      ),
    );
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class TestDiscovery implements DiscoveryPort {
  TestDiscovery([this.stream = const Stream<EngineResult<QueryBatch>>.empty()]);
  final Stream<EngineResult<QueryBatch>> stream;
  int previewCalls = 0;

  @override
  Stream<EngineResult<QueryBatch>> preview(
    TableId table,
    Projection projection,
    PageRequest page,
    OperationContext context,
  ) {
    previewCalls++;
    return stream;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class TestAuthorizedQueryResults implements ErrorAwareQueryResultsPort {
  TestAuthorizedQueryResults(this.lease);
  final ResultPageLease lease;
  int releases = 0;

  @override
  Stream<EngineResult<QueryResultRef>> executeWithProvenance(
    AuthorizedPlan plan,
    OperationContext context,
  ) =>
      Stream<EngineResult<QueryResultRef>>.value(
        EngineResult<QueryResultRef>.success(lease.ref),
      );

  @override
  Future<EngineResult<QueryResultLease>> resolveCurrentResult(
    QueryResultRef ref,
    OperationContext context,
  ) async =>
      const EngineResult<QueryResultLease>.failure(
        EngineFailure(
          code: 'result.r1_lineage_unrepresentable',
          message: 'R2 page provenance cannot be represented by R1.',
        ),
      );

  @override
  Future<EngineResult<ResultPageLease>> resolveCurrentResultPage(
    QueryResultRef ref,
    OperationContext context,
  ) async => ref.value == lease.ref.value
      ? EngineResult<ResultPageLease>.success(lease)
      : const EngineResult<ResultPageLease>.failure(
          EngineFailure(
            code: 'query.result.unknown',
            message: 'Fixture result ref is not registered.',
          ),
        );

  @override
  Future<EngineResult<QueryResultOwnershipRef>> retainResultOwnership(
    QueryResultRef ref,
    OperationContext context,
  ) async => ref.value == lease.ref.value
      ? EngineResult<QueryResultOwnershipRef>.success(
          QueryResultOwnershipRef('preview-owner-reference-000001'),
        )
      : const EngineResult<QueryResultOwnershipRef>.failure(
          EngineFailure(
            code: 'query.result.unknown',
            message: 'Fixture result ref is not registered.',
          ),
        );

  @override
  Future<EngineResult<void>> releaseResultOwnership(
    QueryResultOwnershipRef ownership,
    OperationContext context,
  ) async {
    releases++;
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
  ) async =>
      ref.value == lease.ref.value
      ? const EngineSuccess<void>(null)
      : const EngineFailed<void>(
          EngineFailure(
            code: 'query.result.unknown',
            message: 'Fixture result ref is not registered.',
          ),
        );

  @override
  Stream<QueryResultRevocation> watchRevocations(OperationContext context) =>
      const Stream<QueryResultRevocation>.empty();

  @override
  Future<EngineResult<void>> releaseResult(
    QueryResultRef ref,
    OperationContext context,
  ) async {
    releases++;
    return const EngineSuccess<void>(null);
  }
}
