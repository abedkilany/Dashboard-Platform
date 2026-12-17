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

OperationContext testContext({CancellationToken? cancellation}) =>
    OperationContext(
      correlationId: 'request-1',
      projectId: 'project-1',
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
  required TestConnector connector,
  required TestPermissions permissions,
  required TestDiscovery discovery,
  TestProfiles profiles = const TestProfiles(),
}) =>
    CatalogPreviewService(
      connector: connector,
      discovery: discovery,
      access: _access(profiles, permissions),
    );

CatalogAccessGuard _access(TestProfiles profiles, TestPermissions permissions) =>
    CatalogAccessGuard(
      profiles: profiles,
      permissions: permissions,
      readSessionGeneration: (session, context) async => testGeneration,
    );

class TestConnector implements ConnectorPort {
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
    return EngineResult<SchemaSnapshot>.success(
      SchemaSnapshot(
        sourceId: 'source-1',
        databaseId: database,
        tables: <SchemaTable>[
          SchemaTable(
            id: 'table-1',
            physicalName: 'Orders',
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

class TestPermissions implements PermissionPort {
  TestPermissions({this.granted = false, this.changingRevision = false});
  final bool granted;
  final bool changingRevision;
  int _calls = 0;

  @override
  Future<EngineResult<PermissionReport>> evaluate(
    SessionRef session,
    RequiredScope required,
    OperationContext context,
  ) async {
    final operation = required.operations.single;
    final state = granted ? PermissionState.granted : PermissionState.unknown;
    final item = PermissionItem(operation: operation, state: state);
    return EngineResult<PermissionReport>.success(
      PermissionReport(
        scope: required,
        required: <PermissionItem>[item],
        observed: <PermissionItem>[item],
        unknown: granted ? const <PermissionItem>[] : <PermissionItem>[item],
        excess: const <PermissionItem>[],
        evidence: granted
            ? <PermissionEvidence>[
                PermissionEvidence(
                  kind: 'catalog-fixture',
                  reference: 'fixture-1',
                  observedAt: DateTime.now().toUtc(),
                ),
              ]
            : const <PermissionEvidence>[],
        checkedAt: DateTime.now().toUtc(),
        revision: changingRevision ? ++_calls : 1,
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
