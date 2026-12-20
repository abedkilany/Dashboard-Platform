import 'package:dashboard_contracts/dashboard_contracts.dart';
import 'package:test/test.dart';

import '../../lib/src/catalog/sql_server_catalog_metadata.dart';

void main() {
  group('SQL Server catalog identity', () {
    test('keeps same object names in distinct schemas apart', () {
      final sales = SqlServerCatalogIdentity.object(
        sourceId: 'source-1',
        catalogName: 'warehouse',
        schemaName: 'sales',
        objectName: 'Orders',
      );
      final audit = SqlServerCatalogIdentity.object(
        sourceId: 'source-1',
        catalogName: 'warehouse',
        schemaName: 'audit',
        objectName: 'Orders',
      );

      expect(sales, isNot(audit));
      expect(
        SqlServerCatalogIdentity.column(objectId: sales, name: 'Key'),
        isNot(SqlServerCatalogIdentity.column(objectId: audit, name: 'Key')),
      );
    });

    test('quotes each metadata identifier component safely', () {
      expect(SqlServerIdentifier.quote('Order]Items'), '[Order]]Items]');
      expect(
        SqlServerIdentifier.quoteQualified(<String>['sales', 'Order]Items']),
        '[sales].[Order]]Items]',
      );
      expect(
        SqlServerIdentifier.quote('x]; DROP TABLE t;--'),
        '[x]]; DROP TABLE t;--]',
      );
      expect(() => SqlServerIdentifier.quote(''), throwsArgumentError);
    });

    test('preserves decimal precision and marks unknown types unsupported', () {
      final decimal = SqlServerTypeMapper.map(
        providerType: 'decimal',
        precision: 28,
        scale: 7,
      );
      expect(decimal.logicalType, 'decimal');
      expect(decimal.precision, 28);
      expect(decimal.scale, 7);

      final unknown = SqlServerTypeMapper.map(providerType: 'hierarchyid');
      expect(unknown.supported, isFalse);
      expect(unknown.logicalType, 'unsupported:hierarchyid');
      for (final providerType in ['float', 'real']) {
        final unsupported = SqlServerTypeMapper.map(providerType: providerType);
        expect(unsupported.supported, isFalse);
        expect(unsupported.logicalType, 'unsupported:$providerType');
      }
    });

    test('rejects invalid precision metadata and excessive pages', () {
      expect(
        () => SqlServerTypeMapper.map(
          providerType: 'decimal',
          precision: 5,
          scale: 7,
        ),
        throwsArgumentError,
      );
      expect(
        () => CatalogPageLimits.validate(501, CatalogPageLimits.databases),
        throwsArgumentError,
      );
    });
  });

  test('rejects a projection from a different schema fingerprint', () {
    final schema = SchemaSnapshot(
      sourceId: 'source-1',
      databaseId: 'db-1',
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
    );

    expect(
      projectionMatchesSchema(
        Projection(
          schemaVersion: 1,
          columns: const <ColumnId>['column-1'],
          schemaFingerprint: 'sha256:other',
        ),
        schema,
      ),
      isFalse,
    );
  });

  test('keeps inaccessible distinct from missing or unknown visibility', () {
    final accessible = CatalogDatabase(
      schemaVersion: 1,
      sourceId: 'source-1',
      id: 'db-visible',
      name: 'Visible',
      providerMetadata: const <String, String>{'visibility': 'accessible'},
    );
    final inaccessible = CatalogDatabase(
      schemaVersion: 1,
      sourceId: 'source-1',
      id: 'db-hidden',
      name: 'Hidden',
      providerMetadata: const <String, String>{'visibility': 'inaccessible'},
    );
    final unknown = CatalogDatabase(
      schemaVersion: 1,
      sourceId: 'source-1',
      id: 'db-unknown',
      name: 'Unobserved',
    );

    expect(catalogVisibility(accessible), CatalogVisibility.accessible);
    expect(catalogVisibility(inaccessible), CatalogVisibility.inaccessible);
    expect(catalogVisibility(unknown), CatalogVisibility.unknown);
  });
}
