import 'package:dashboard_contracts/dashboard_contracts.dart';
import 'package:test/test.dart';

void main() {
  test('all 21 engine port APIs are public contracts', () {
    const ports = <Type>{
      ConnectionPort,
      DiscoveryPort,
      PermissionPort,
      SecurityPort,
      QueryPort,
      CachePort,
      DiagnosticsPort,
      TransformationPort,
      RelationshipPort,
      VisualizationPort,
      KpiPort,
      CalculationPort,
      DashboardPort,
      FilterPort,
      ProjectLifecyclePort,
      RefreshPort,
      PerformancePort,
      MappingPort,
      ExportPort,
      LocalizationPort,
      UpdatePort,
    };
    expect(ports, hasLength(21));
  });

  test('query batches use typed columns and tagged values', () {
    final batch = QueryBatch(
      columns: const [
        QueryColumn(id: 'amount', name: 'Amount', logicalType: 'decimal'),
      ],
      rows: const [
        <TypedValue>[DecimalValue('12.50')],
        <TypedValue>[NullValue()],
      ],
      partial: false,
    );
    expect(batch.columns.single.id, 'amount');
    expect(batch.rows.first.single, isA<DecimalValue>());
    expect(batch.rows.last.single, isA<NullValue>());
  });

  test('secret material is redacted and disposed by its owner', () {
    final input = 'fixture-secret'.codeUnits;
    final secret = SecretMaterial(input);
    final boundaryCopy = secret.exposeForVault();
    secret.dispose();
    expect(secret.isDisposed, isTrue);
    expect(secret.toString(), 'SecretMaterial([REDACTED])');
    expect(secret.exposeForVault, throwsStateError);
    expect(String.fromCharCodes(input), 'fixture-secret');
    boundaryCopy.fillRange(0, boundaryCopy.length, 0);
  });

  test('schema and permission DTOs keep their documented fields typed', () {
    final column = const SchemaColumn(
      id: 'customer_id',
      physicalName: 'CustomerId',
      logicalType: 'integer',
      nullable: false,
    );
    final snapshot = SchemaSnapshot(
      sourceId: 'source-1',
      databaseId: 'database-1',
      tables: [
        SchemaTable(
          id: 'customers',
          physicalName: 'Customers',
          columns: [column],
        ),
      ],
      columns: [column],
      keys: [
        SchemaKey(
          id: 'customers_pk',
          tableId: 'customers',
          columns: ['customer_id'],
          isPrimary: true,
        ),
      ],
      revision: 3,
      fingerprint: 'fixture-fingerprint',
    );
    expect(snapshot.tables.single.columns.single.nullable, isFalse);

    final report = PermissionReport(
      scope: RequiredScope(
        schemaVersion: 1,
        resource: const SecurityResource(kind: 'database', id: 'db1'),
        operations: const ['select'],
      ),
      required: const [
        PermissionItem(operation: 'select', state: PermissionState.granted),
      ],
      observed: const [
        PermissionItem(operation: 'select', state: PermissionState.granted),
      ],
      unknown: const [],
      excess: const [],
      evidence: [
        PermissionEvidence(
          kind: 'metadata',
          reference: 'redacted-ref',
          observedAt: DateTime.utc(2026),
        ),
      ],
      checkedAt: DateTime.utc(2026),
      revision: 1,
    );
    expect(report.required.single.state, PermissionState.granted);
  });
}
