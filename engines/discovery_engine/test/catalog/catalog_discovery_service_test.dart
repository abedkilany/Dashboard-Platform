import 'dart:async';

import 'package:dashboard_contracts/dashboard_contracts.dart';
import 'package:test/test.dart';

import '../../lib/src/catalog/catalog_access_guard.dart';
import '../../lib/src/catalog/catalog_discovery_service.dart';
import '../../lib/src/catalog/catalog_preview_service.dart';

void main() {
  group('CatalogDiscoveryService', () {
    test('does not call a provider when permission evidence is missing', () async {
      final connector = _Connector();
      final service = _service(connector: connector, permissions: _Permissions());

      final result = await service.listDatabases(
        profileId: 'profile-1',
        generation: _generation,
        session: const SessionRef('session-1'),
        page: const PageRequest(limit: 20),
        context: _context,
      );

      expect(result, isA<EngineFailed<Page<CatalogDatabase>>>());
      expect(connector.listCalls, 0);
    });

    test('lists only source-scoped databases after current profile and grants',
        () async {
      final connector = _Connector();
      final service = _service(
        connector: connector,
        permissions: _Permissions(granted: true),
      );

      final result = await service.listDatabases(
        profileId: 'profile-1',
        generation: _generation,
        session: const SessionRef('session-1'),
        page: const PageRequest(limit: 20),
        context: _context,
      );

      expect(result, isA<EngineSuccess<Page<CatalogDatabase>>>());
      expect(connector.listCalls, 1);
      expect(
        (result as EngineSuccess<Page<CatalogDatabase>>).value.items,
        hasLength(1),
      );
    });

    test('rejects unknown source generation before provider access', () async {
      final connector = _Connector();
      final service = _service(
        connector: connector,
        profiles: _Profiles(current: false),
        permissions: _Permissions(granted: true),
      );

      final result = await service.listDatabases(
        profileId: 'profile-1',
        generation: _generation,
        session: const SessionRef('session-1'),
        page: const PageRequest(limit: 20),
        context: _context,
      );

      expect(result, isA<EngineFailed<Page<CatalogDatabase>>>());
      expect(connector.listCalls, 0);
    });

    test('rejects a preview page above the bounded row limit', () async {
      final discovery = _Discovery();
      final service = _previewService(
        connector: _Connector(),
        permissions: _Permissions(granted: true),
        discovery: discovery,
      );

      final results = await service
          .preview(
            profileId: 'profile-1',
            generation: _generation,
            session: const SessionRef('session-1'),
            databaseId: 'database-1',
            tableId: 'table-1',
            projection: Projection(
              schemaVersion: 1,
              columns: const <ColumnId>['column-1'],
              schemaFingerprint: 'sha256:one',
            ),
            page: const PageRequest(limit: 101),
            context: _context,
          )
          .toList();

      expect(results, hasLength(1));
      expect(results.single, isA<EngineFailed<QueryBatch>>());
      expect(discovery.previewCalls, 0);
    });

    test('delivers a typed preview page only under the matching schema and grants',
        () async {
      final batch = QueryBatch(
        columns: const <QueryColumn>[
          QueryColumn(
            id: 'column-1',
            name: 'OrderId',
            logicalType: 'integer',
            nullable: false,
          ),
        ],
        rows: const <List<TypedValue>>[<TypedValue>[IntegerValue(42)]],
        partial: true,
      );
      final service = _previewService(
        connector: _Connector(),
        permissions: _Permissions(granted: true),
        discovery: _Discovery(Stream.value(EngineResult<QueryBatch>.success(batch))),
      );

      final results = await service
          .preview(
            profileId: 'profile-1',
            generation: _generation,
            session: const SessionRef('session-1'),
            databaseId: 'database-1',
            tableId: 'table-1',
            projection: Projection(
              schemaVersion: 1,
              columns: const <ColumnId>['column-1'],
              schemaFingerprint: 'sha256:one',
            ),
            page: const PageRequest(limit: 10),
            context: _context,
          )
          .toList();

      expect(results, hasLength(1));
      expect(results.single, isA<EngineSuccess<QueryBatch>>());
      expect((results.single as EngineSuccess<QueryBatch>).value.rows, hasLength(1));
    });

    test('cancels an in-flight preview stream without delivering batches', () async {
      var cancelled = false;
      final controller = StreamController<EngineResult<QueryBatch>>(
        onCancel: () => cancelled = true,
      );
      final token = CancellationToken();
      final discovery = _Discovery(controller.stream);
      final service = _previewService(
        connector: _Connector(),
        permissions: _Permissions(granted: true),
        discovery: discovery,
      );
      final delivered = <EngineResult<QueryBatch>>[];
      final subscription = service
          .preview(
            profileId: 'profile-1',
            generation: _generation,
            session: const SessionRef('session-1'),
            databaseId: 'database-1',
            tableId: 'table-1',
            projection: Projection(
              schemaVersion: 1,
              columns: const <ColumnId>['column-1'],
              schemaFingerprint: 'sha256:one',
            ),
            page: const PageRequest(limit: 10),
            context: _contextWith(token),
          )
          .listen(delivered.add);
      await Future<void>.delayed(Duration.zero);
      token.cancel();
      await subscription.asFuture<void>();

      expect(cancelled, isTrue);
      expect(delivered.whereType<EngineSuccess<QueryBatch>>(), isEmpty);
      await controller.close();
    });
  });
}

CatalogDiscoveryService _service({
  required _Connector connector,
  required _Permissions permissions,
  _Profiles profiles = const _Profiles(),
}) =>
    CatalogDiscoveryService(
      connector: connector,
      access: CatalogAccessGuard(
        profiles: profiles,
        permissions: permissions,
        readSessionGeneration: (session, context) async => _generation,
      ),
    );

CatalogPreviewService _previewService({
  required _Connector connector,
  required _Permissions permissions,
  _Profiles profiles = const _Profiles(),
  required _Discovery discovery,
}) =>
    CatalogPreviewService(
      connector: connector,
      discovery: discovery,
      access: CatalogAccessGuard(
        profiles: profiles,
        permissions: permissions,
        readSessionGeneration: (session, context) async => _generation,
      ),
    );

final _generation = SourceGenerationStamp(
  projectId: 'project-1',
  profileId: 'profile-1',
  incarnationId: '0123456789abcdef0123456789abcdef',
  profileRevision: 3,
  sourceId: 'source-1',
);

final _context = OperationContext(
  correlationId: 'request-1',
  projectId: 'project-1',
  sourceScope: const <String>['source-1'],
  cancellation: CancellationToken(),
  deadline: DateTime.now().toUtc().add(const Duration(minutes: 1)),
);

OperationContext _contextWith(CancellationToken token) => OperationContext(
  correlationId: 'request-1',
  projectId: 'project-1',
  sourceScope: const <String>['source-1'],
  cancellation: token,
  deadline: DateTime.now().toUtc().add(const Duration(minutes: 1)),
);

class _Connector implements ConnectorPort {
  int listCalls = 0;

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
  ) async => EngineResult<SchemaSnapshot>.success(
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

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Profiles implements ConnectionProfilePort {
  const _Profiles({this.current = true});
  final bool current;

  @override
  Future<ConnectionProfile?> getById(String id, OperationContext context) async {
    if (!current) return null;
    return ConnectionProfile(
      id: 'profile-1',
      incarnationId: _generation.incarnationId,
      projectId: 'project-1',
      name: 'Primary',
      providerId: 'sqlserver',
      endpoint: Uri.parse('tcp://localhost:1433'),
      credential: null,
      parameters: const <String, ConnectionParameterValue?>{},
      revision: 3,
    );
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Permissions implements PermissionPort {
  _Permissions({this.granted = false});
  final bool granted;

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
        revision: 1,
      ),
    );
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Discovery implements DiscoveryPort {
  _Discovery([this.stream = const Stream<EngineResult<QueryBatch>>.empty()]);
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
