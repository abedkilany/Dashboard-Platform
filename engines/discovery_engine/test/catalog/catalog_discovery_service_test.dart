import 'package:dashboard_contracts/dashboard_contracts.dart';
import 'package:test/test.dart';

import 'catalog_test_support.dart';

void main() {
  group('CatalogDiscoveryService', () {
    test(
      'does not call a provider when permission evidence is missing',
      () async {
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
      },
    );

    test(
      'lists a bounded source-scoped page after current profile and grants',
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
      },
    );

    test(
      'blocks catalog handoff when permission revision changes during I/O',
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
      },
    );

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

    test(
      'rejects legacy schema metadata when V2 visibility is required',
      () async {
        final connector = TestConnector(
          schemaOverride: SchemaSnapshot(
            sourceId: 'source-1',
            databaseId: 'database-1',
            tables: <SchemaTable>[
              SchemaTable(
                id: 'table-1',
                physicalName: 'Orders',
                columns: const [],
              ),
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
      },
    );

    test(
      'accepts same-named objects only when provider IDs distinguish them',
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
        expect(
          schema.tables.map((table) => table.physicalName),
          everyElement('Orders'),
        );
        expect(schema.tables.first.objectKind, SchemaObjectKind.table);
        expect(schema.tables.last.objectKind, SchemaObjectKind.view);
      },
    );

    test(
      'rejects a provider cursor that repeats the requested cursor',
      () async {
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
      },
    );

    test(
      'resolves requested tables across pages with one stable fingerprint',
      () async {
        final connector = TestConnector(
          schemaPages: <SchemaSnapshot>[
            _schemaPage(
              tableId: 'table-sales',
              columnId: 'column-sales',
              fingerprint: 'sha256:whole-catalog',
              nextCursor: 'registered-cursor-page-2',
            ),
            _schemaPage(
              tableId: 'table-audit',
              columnId: 'column-audit',
              fingerprint: 'sha256:whole-catalog',
            ),
          ],
        );
        final service = buildDiscoveryService(
          connector: connector,
          permissions: TestPermissions(granted: true),
        );

        final result = await service.resolveCurrentQuerySchema(
          const SessionRef('session-1'),
          testGeneration,
          'database-1',
          const <TableId>['table-sales', 'table-audit'],
          testContext(),
        );

        expect(result, isA<EngineSuccess<SchemaSnapshot>>());
        final snapshot = (result as EngineSuccess<SchemaSnapshot>).value;
        expect(snapshot.tables.map((table) => table.id), <TableId>[
          'table-sales',
          'table-audit',
        ]);
        expect(snapshot.visibility, SchemaVisibility.authorizedSubset);
        expect(snapshot.nextCursor, isNull);
        expect(connector.schemaCalls, 2);
      },
    );

    test('rejects a changed fingerprint across catalog pages', () async {
      final connector = TestConnector(
        schemaPages: <SchemaSnapshot>[
          _schemaPage(
            tableId: 'table-sales',
            columnId: 'column-sales',
            fingerprint: 'sha256:first',
            nextCursor: 'registered-cursor-page-2',
          ),
          _schemaPage(
            tableId: 'table-audit',
            columnId: 'column-audit',
            fingerprint: 'sha256:changed',
          ),
        ],
      );
      final service = buildDiscoveryService(
        connector: connector,
        permissions: TestPermissions(granted: true),
      );

      final result = await service.resolveCurrentQuerySchema(
        const SessionRef('session-1'),
        testGeneration,
        'database-1',
        const <TableId>['table-sales', 'table-audit'],
        testContext(),
      );

      expect(result, isA<EngineFailed<SchemaSnapshot>>());
      expect(connector.schemaCalls, 2);
    });

    test(
      'wraps provider cursors and binds them to exact read grant revisions',
      () async {
        final connector = TestConnector(
          schemaPages: <SchemaSnapshot>[
            _schemaPage(
              tableId: 'table-sales',
              columnId: 'column-sales',
              fingerprint: 'sha256:whole-catalog',
              nextCursor: 'provider-cursor-page-2',
            ),
            _schemaPage(
              tableId: 'table-audit',
              columnId: 'column-audit',
              fingerprint: 'sha256:whole-catalog',
            ),
          ],
        );
        final service = buildDiscoveryService(
          connector: connector,
          permissions: TestPermissions(granted: true),
        );

        final first = await service.schema(
          profileId: 'profile-1',
          generation: testGeneration,
          session: const SessionRef('session-1'),
          databaseId: 'database-1',
          page: const PageRequest(limit: 20),
          context: testContext(),
        );

        expect(first, isA<EngineSuccess<SchemaSnapshot>>());
        final cursor =
            (first as EngineSuccess<SchemaSnapshot>).value.nextCursor!;
        expect(cursor, isNot('provider-cursor-page-2'));
        final second = await service.schema(
          profileId: 'profile-1',
          generation: testGeneration,
          session: const SessionRef('session-1'),
          databaseId: 'database-1',
          page: PageRequest(limit: 20, cursor: cursor),
          context: testContext(),
        );

        expect(second, isA<EngineSuccess<SchemaSnapshot>>());
        expect(connector.schemaCalls, 2);
      },
    );

    test('rejects a catalog cursor when grants change between pages', () async {
      final connector = TestConnector(
        schemaPages: <SchemaSnapshot>[
          _schemaPage(
            tableId: 'table-sales',
            columnId: 'column-sales',
            fingerprint: 'sha256:whole-catalog',
            nextCursor: 'provider-cursor-page-2',
          ),
          _schemaPage(
            tableId: 'table-audit',
            columnId: 'column-audit',
            fingerprint: 'sha256:whole-catalog',
          ),
        ],
      );
      final service = buildDiscoveryService(
        connector: connector,
        permissions: TestPermissions(granted: true, changingBetweenPages: true),
      );
      final first = await service.schema(
        profileId: 'profile-1',
        generation: testGeneration,
        session: const SessionRef('session-1'),
        databaseId: 'database-1',
        page: const PageRequest(limit: 20),
        context: testContext(),
      );
      final cursor = (first as EngineSuccess<SchemaSnapshot>).value.nextCursor!;

      final second = await service.schema(
        profileId: 'profile-1',
        generation: testGeneration,
        session: const SessionRef('session-1'),
        databaseId: 'database-1',
        page: PageRequest(limit: 20, cursor: cursor),
        context: testContext(),
      );

      expect(second, isA<EngineFailed<SchemaSnapshot>>());
      expect(connector.schemaCalls, 1);
    });

    test('rejects a catalog cursor when policy revision changes', () async {
      final connector = TestConnector(schemaPages: _twoSchemaPages());
      final service = buildDiscoveryService(
        connector: connector,
        permissions: TestPermissions(
          granted: true,
          changingPolicyBetweenPages: true,
        ),
      );
      final first = await service.schema(
        profileId: 'profile-1',
        generation: testGeneration,
        session: const SessionRef('session-1'),
        databaseId: 'database-1',
        page: const PageRequest(limit: 20),
        context: testContext(),
      );
      final cursor = (first as EngineSuccess<SchemaSnapshot>).value.nextCursor!;

      final second = await service.schema(
        profileId: 'profile-1',
        generation: testGeneration,
        session: const SessionRef('session-1'),
        databaseId: 'database-1',
        page: PageRequest(limit: 20, cursor: cursor),
        context: testContext(),
      );

      expect(second, isA<EngineFailed<SchemaSnapshot>>());
      expect(connector.schemaCalls, 1);
    });

    test('rejects a catalog cursor when schema revision changes', () async {
      final connector = TestConnector(
        schemaPages: <SchemaSnapshot>[
          _schemaPage(
            tableId: 'table-sales',
            columnId: 'column-sales',
            fingerprint: 'sha256:whole-catalog',
            revision: 4,
            nextCursor: 'provider-cursor-page-2',
          ),
          _schemaPage(
            tableId: 'table-audit',
            columnId: 'column-audit',
            fingerprint: 'sha256:whole-catalog',
            revision: 5,
          ),
        ],
      );
      final service = buildDiscoveryService(
        connector: connector,
        permissions: TestPermissions(granted: true),
      );
      final first = await service.schema(
        profileId: 'profile-1',
        generation: testGeneration,
        session: const SessionRef('session-1'),
        databaseId: 'database-1',
        page: const PageRequest(limit: 20),
        context: testContext(),
      );
      final cursor = (first as EngineSuccess<SchemaSnapshot>).value.nextCursor!;

      final second = await service.schema(
        profileId: 'profile-1',
        generation: testGeneration,
        session: const SessionRef('session-1'),
        databaseId: 'database-1',
        page: PageRequest(limit: 20, cursor: cursor),
        context: testContext(),
      );

      expect(second, isA<EngineFailed<SchemaSnapshot>>());
      expect(connector.schemaCalls, 2);
    });

    test('rejects a child session borrowing a parent session cursor', () async {
      final connector = TestConnector(schemaPages: _twoSchemaPages());
      final service = buildDiscoveryService(
        connector: connector,
        permissions: TestPermissions(granted: true),
      );
      final first = await service.schema(
        profileId: 'profile-1',
        generation: testGeneration,
        session: const SessionRef('parent-session'),
        databaseId: 'database-1',
        page: const PageRequest(limit: 20),
        context: testContext(),
      );
      final cursor = (first as EngineSuccess<SchemaSnapshot>).value.nextCursor!;

      final second = await service.schema(
        profileId: 'profile-1',
        generation: testGeneration,
        session: const SessionRef('child-session'),
        databaseId: 'database-1',
        page: PageRequest(limit: 20, cursor: cursor),
        context: testContext(),
      );

      expect(second, isA<EngineFailed<SchemaSnapshot>>());
      expect(connector.schemaCalls, 1);
    });

    test('rejects a cursor reused by another principal', () async {
      final connector = TestConnector(schemaPages: _twoSchemaPages());
      final service = buildDiscoveryService(
        connector: connector,
        permissions: TestPermissions(granted: true),
      );
      final first = await service.schema(
        profileId: 'profile-1',
        generation: testGeneration,
        session: const SessionRef('session-1'),
        databaseId: 'database-1',
        page: const PageRequest(limit: 20),
        context: testContext(principalId: 'principal-parent'),
      );
      final cursor = (first as EngineSuccess<SchemaSnapshot>).value.nextCursor!;

      final second = await service.schema(
        profileId: 'profile-1',
        generation: testGeneration,
        session: const SessionRef('session-1'),
        databaseId: 'database-1',
        page: PageRequest(limit: 20, cursor: cursor),
        context: testContext(principalId: 'principal-child'),
      );

      expect(second, isA<EngineFailed<SchemaSnapshot>>());
      expect(connector.schemaCalls, 1);
    });

    test('treats null role as exact no-role cursor scope', () async {
      final connector = TestConnector(schemaPages: _twoSchemaPages());
      final service = buildDiscoveryService(
        connector: connector,
        permissions: TestPermissions(granted: true),
      );
      final first = await service.schema(
        profileId: 'profile-1',
        generation: testGeneration,
        session: const SessionRef('session-1'),
        databaseId: 'database-1',
        page: const PageRequest(limit: 20),
        context: testContext(roleId: null),
      );
      final cursor = (first as EngineSuccess<SchemaSnapshot>).value.nextCursor!;

      final second = await service.schema(
        profileId: 'profile-1',
        generation: testGeneration,
        session: const SessionRef('session-1'),
        databaseId: 'database-1',
        page: PageRequest(limit: 20, cursor: cursor),
        context: testContext(roleId: 'role-1'),
      );

      expect(second, isA<EngineFailed<SchemaSnapshot>>());
      expect(connector.schemaCalls, 1);
    });

    test('rejects a cursor when the requested page limit changes', () async {
      final connector = TestConnector(schemaPages: _twoSchemaPages());
      final service = buildDiscoveryService(
        connector: connector,
        permissions: TestPermissions(granted: true),
      );
      final first = await service.schema(
        profileId: 'profile-1',
        generation: testGeneration,
        session: const SessionRef('session-1'),
        databaseId: 'database-1',
        page: const PageRequest(limit: 20),
        context: testContext(),
      );
      final cursor = (first as EngineSuccess<SchemaSnapshot>).value.nextCursor!;

      final second = await service.schema(
        profileId: 'profile-1',
        generation: testGeneration,
        session: const SessionRef('session-1'),
        databaseId: 'database-1',
        page: PageRequest(limit: 19, cursor: cursor),
        context: testContext(),
      );

      expect(second, isA<EngineFailed<SchemaSnapshot>>());
      expect(connector.schemaCalls, 1);
    });

    test(
      'rejects a missing principal before catalog provider access',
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
          context: testContext(principalId: null),
        );

        expect(result, isA<EngineFailed<Page<CatalogDatabase>>>());
        expect(connector.listCalls, 0);
      },
    );

    test('rejects cross-operation cursor reuse', () async {
      final connector = TestConnector(
        databaseNextCursor: 'provider-database-cursor',
        schemaPages: _twoSchemaPages(),
      );
      final service = buildDiscoveryService(
        connector: connector,
        permissions: TestPermissions(granted: true),
      );
      final first = await service.listDatabases(
        profileId: 'profile-1',
        generation: testGeneration,
        session: const SessionRef('session-1'),
        page: const PageRequest(limit: 20),
        context: testContext(),
      );
      final cursor =
          (first as EngineSuccess<Page<CatalogDatabase>>).value.nextCursor!;

      final second = await service.schema(
        profileId: 'profile-1',
        generation: testGeneration,
        session: const SessionRef('session-1'),
        databaseId: 'database-1',
        page: PageRequest(limit: 20, cursor: cursor),
        context: testContext(),
      );

      expect(second, isA<EngineFailed<SchemaSnapshot>>());
      expect(connector.schemaCalls, 0);
    });
  });
}

List<SchemaSnapshot> _twoSchemaPages() => <SchemaSnapshot>[
  _schemaPage(
    tableId: 'table-sales',
    columnId: 'column-sales',
    fingerprint: 'sha256:whole-catalog',
    nextCursor: 'provider-cursor-page-2',
  ),
  _schemaPage(
    tableId: 'table-audit',
    columnId: 'column-audit',
    fingerprint: 'sha256:whole-catalog',
  ),
];

SchemaSnapshot _schemaPage({
  required TableId tableId,
  required ColumnId columnId,
  required String fingerprint,
  int revision = 1,
  String? nextCursor,
}) {
  final column = SchemaColumn(
    id: columnId,
    physicalName: 'Key',
    logicalType: 'integer',
    nullable: false,
  );
  return SchemaSnapshot(
    sourceId: 'source-1',
    databaseId: 'database-1',
    tables: <SchemaTable>[
      SchemaTable(
        id: tableId,
        physicalName: 'SameName',
        objectKind: SchemaObjectKind.table,
        columns: <SchemaColumn>[column],
      ),
    ],
    columns: <SchemaColumn>[column],
    keys: const <SchemaKey>[],
    revision: revision,
    fingerprint: fingerprint,
    schemaVersion: 2,
    visibility: SchemaVisibility.authorizedSubset,
    nextCursor: nextCursor,
  );
}
