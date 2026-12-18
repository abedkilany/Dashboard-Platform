import 'package:dashboard_contracts/dashboard_contracts.dart';
import 'package:test/test.dart';

import 'catalog_test_support.dart';

void main() {
  group('CatalogDiscoveryService', () {
    test('does not call a provider when permission evidence is missing', () async {
      final connector = TestConnector();
      final service = buildDiscoveryService(
        connector: connector,
        permissions: TestPermissions(),
      );

      final result = await service.listDatabases(
        profileId: 'profile-1',
        generation: testGeneration,
        session: const SessionRef('session-1'),
        page: const PageRequest(limit: 20),
        context: testContext(),
      );

      expect(result, isA<EngineFailed<Page<CatalogDatabase>>>());
      expect(connector.listCalls, 0);
    });

    test('lists a bounded source-scoped page after current profile and grants',
        () async {
      final connector = TestConnector();
      final service = buildDiscoveryService(
        connector: connector,
        permissions: TestPermissions(granted: true),
      );

      final result = await service.listDatabases(
        profileId: 'profile-1',
        generation: testGeneration,
        session: const SessionRef('session-1'),
        page: const PageRequest(limit: 20),
        context: testContext(),
      );

      expect(result, isA<EngineSuccess<Page<CatalogDatabase>>>());
      expect(connector.listCalls, 1);
      expect(
        (result as EngineSuccess<Page<CatalogDatabase>>).value.items,
        hasLength(1),
      );
    });

    test('blocks catalog handoff when permission revision changes during I/O',
        () async {
      final connector = TestConnector();
      final service = buildDiscoveryService(
        connector: connector,
        permissions: TestPermissions(granted: true, changingRevision: true),
      );

      final result = await service.listDatabases(
        profileId: 'profile-1',
        generation: testGeneration,
        session: const SessionRef('session-1'),
        page: const PageRequest(limit: 20),
        context: testContext(),
      );

      expect(result, isA<EngineFailed<Page<CatalogDatabase>>>());
      expect(connector.listCalls, 1);
    });

    test('rejects unknown profile generation before provider access', () async {
      final connector = TestConnector();
      final service = buildDiscoveryService(
        connector: connector,
        profiles: const TestProfiles(current: false),
        permissions: TestPermissions(granted: true),
      );

      final result = await service.listDatabases(
        profileId: 'profile-1',
        generation: testGeneration,
        session: const SessionRef('session-1'),
        page: const PageRequest(limit: 20),
        context: testContext(),
      );

      expect(result, isA<EngineFailed<Page<CatalogDatabase>>>());
      expect(connector.listCalls, 0);
    });

    test('rejects legacy schema metadata when V2 visibility is required',
        () async {
      final connector = TestConnector(
        schemaOverride: SchemaSnapshot(
          sourceId: 'source-1',
          databaseId: 'database-1',
          tables: <SchemaTable>[
            SchemaTable(id: 'table-1', physicalName: 'Orders', columns: const []),
          ],
          columns: const <SchemaColumn>[],
          keys: const <SchemaKey>[],
          revision: 1,
          fingerprint: 'sha256:legacy',
        ),
      );
      final service = buildDiscoveryService(
        connector: connector,
        permissions: TestPermissions(granted: true),
      );

      final result = await service.schema(
        profileId: 'profile-1',
        generation: testGeneration,
        session: const SessionRef('session-1'),
        databaseId: 'database-1',
        page: const PageRequest(limit: 20),
        context: testContext(),
      );

      expect(result, isA<EngineFailed<SchemaSnapshot>>());
      expect(connector.schemaCalls, 1);
    });

    test('accepts same-named objects only when provider IDs distinguish them',
        () async {
      final columns = const <SchemaColumn>[
        SchemaColumn(
          id: 'column-a',
          physicalName: 'OrderId',
          logicalType: 'integer',
          nullable: false,
        ),
        SchemaColumn(
          id: 'column-b',
          physicalName: 'OrderId',
          logicalType: 'integer',
          nullable: false,
        ),
      ];
      final connector = TestConnector(
        schemaOverride: SchemaSnapshot(
          sourceId: 'source-1',
          databaseId: 'database-1',
          tables: <SchemaTable>[
            SchemaTable(
              id: 'table-sales-orders',
              physicalName: 'Orders',
              objectKind: SchemaObjectKind.table,
              columns: <SchemaColumn>[columns.first],
            ),
            SchemaTable(
              id: 'table-audit-orders',
              physicalName: 'Orders',
              objectKind: SchemaObjectKind.view,
              columns: <SchemaColumn>[columns.last],
            ),
          ],
          columns: columns,
          keys: const <SchemaKey>[],
          revision: 1,
          fingerprint: 'sha256:two-schemas',
          schemaVersion: 2,
          visibility: SchemaVisibility.authorizedSubset,
        ),
      );
      final service = buildDiscoveryService(
        connector: connector,
        permissions: TestPermissions(granted: true),
      );

      final result = await service.schema(
        profileId: 'profile-1',
        generation: testGeneration,
        session: const SessionRef('session-1'),
        databaseId: 'database-1',
        page: const PageRequest(limit: 20),
        context: testContext(),
      );

      expect(result, isA<EngineSuccess<SchemaSnapshot>>());
      final schema = (result as EngineSuccess<SchemaSnapshot>).value;
      expect(schema.tables.map((table) => table.id).toSet(), hasLength(2));
      expect(schema.tables.map((table) => table.physicalName),
          everyElement('Orders'));
      expect(schema.tables.first.objectKind, SchemaObjectKind.table);
      expect(schema.tables.last.objectKind, SchemaObjectKind.view);
    });

    test('rejects a provider cursor that repeats the requested cursor', () async {
      final connector = TestConnector(
        schemaOverride: SchemaSnapshot(
          sourceId: 'source-1',
          databaseId: 'database-1',
          tables: const <SchemaTable>[],
          columns: const <SchemaColumn>[],
          keys: const <SchemaKey>[],
          revision: 1,
          fingerprint: 'sha256:one',
          schemaVersion: 2,
          visibility: SchemaVisibility.authorizedSubset,
          nextCursor: 'opaque-cursor-1',
        ),
      );
      final service = buildDiscoveryService(
        connector: connector,
        permissions: TestPermissions(granted: true),
      );

      final result = await service.schema(
        profileId: 'profile-1',
        generation: testGeneration,
        session: const SessionRef('session-1'),
        databaseId: 'database-1',
        page: const PageRequest(limit: 20, cursor: 'opaque-cursor-1'),
        context: testContext(),
      );

      expect(result, isA<EngineFailed<SchemaSnapshot>>());
    });
  });
}
