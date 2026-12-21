import 'package:dashboard_contracts/dashboard_contracts.dart';
import 'package:dashboard_query_engine/src/parameterized_sql_compiler.dart';
import 'package:dashboard_query_engine/src/relational_plan_validator.dart';
import 'package:test/test.dart';

void main() {
  final schema = QuerySchemaSnapshot(
    sourceId: 'source',
    revision: 7,
    modelRevision: 12,
    fingerprint: 'fixture-fingerprint',
    tables: const {'sales': 'Sales', 'regions': 'Regions'},
    columnTypes: const {'amount': 'decimal', 'region': 'text', 'code': 'text'},
    columnTables: const {
      'amount': 'sales',
      'region': 'sales',
      'code': 'regions',
    },
    physicalTableComponents: const {
      'sales': ['catalog', 'sales'],
      'regions': ['catalog', 'regions'],
    },
    physicalColumns: const {
      'amount': 'Amount',
      'region': 'Region',
      'code': 'Code',
    },
    joins: const {
      'sales-region': AuthorizedJoin(
        leftTable: 'sales',
        rightTable: 'regions',
        leftColumn: 'region',
        rightColumn: 'code',
      ),
    },
  );
  const validator = RelationalPlanValidator();
  const scan = <String, Object?>{'op': 'scan', 'tableId': 'sales'};
  const projected = <String, Object?>{
    'op': 'project',
    'input': scan,
    'columns': ['amount'],
  };
  QueryPlan plan(
    Map<String, Object?> ast, {
    List<String> projection = const ['amount'],
    List<QuerySort> order = const [],
  }) => QueryPlan(
    sourceScopes: const ['source'],
    ast: RelationalQueryAst(schemaVersion: 2, fields: ast),
    parameterValues: const [],
    projection: projection,
    filters: const [],
    aggregates: const [],
    order: order,
    limit: 100,
    securityScope: const SecurityScope(principalId: 'fixture-principal'),
    revision: 12,
  );
  test('rejects reintroducing a projected-out column', () {
    expect(
      () => validator.validateV2(
        plan(
          {
            'op': 'project',
            'input': projected,
            'columns': ['region'],
          },
          projection: ['region'],
        ),
        schema,
      ),
      throwsFormatException,
    );
  });
  test('rejects a predicate using a projected-out column', () {
    expect(
      () => validator.validateV2(
        plan({
          'op': 'filter',
          'input': projected,
          'predicate': {'op': 'isNull', 'columnId': 'region'},
        }),
        schema,
      ),
      throwsFormatException,
    );
  });
  test('rejects group and measure columns absent from current outputs', () {
    expect(
      () => validator.validateV2(
        plan(
          {
            'op': 'aggregate',
            'input': projected,
            'groups': ['region'],
            'measures': [
              {'fn': 'countRows', 'alias': 'total'},
            ],
          },
          projection: ['total'],
        ),
        schema,
      ),
      throwsFormatException,
    );
    expect(
      () => validator.validateV2(
        plan(
          {
            'op': 'aggregate',
            'input': projected,
            'groups': const <String>[],
            'measures': [
              {'fn': 'count', 'columnId': 'region', 'alias': 'total'},
            ],
          },
          projection: ['total'],
        ),
        schema,
      ),
      throwsFormatException,
    );
  });
  test('rejects a join whose input removed its trusted relationship key', () {
    expect(
      () => validator.validateV2(
        plan({
          'op': 'join',
          'left': projected,
          'right': {'op': 'scan', 'tableId': 'regions'},
          'relationId': 'sales-region',
          'kind': 'inner',
        }),
        schema,
      ),
      throwsFormatException,
    );
  });
  test('rejects a nonfinal sort rather than lifting it across a limit', () {
    final sorted = <String, Object?>{
      'op': 'sort',
      'input': scan,
      'keys': [
        {'columnId': 'amount', 'ascending': true, 'nullsFirst': false},
      ],
    };
    expect(
      () => validator.validateV2(
        plan(
          {'op': 'limit', 'input': sorted, 'count': 10},
          order: [const QuerySort(columnId: 'amount', ascending: true)],
        ),
        schema,
      ),
      throwsFormatException,
    );
  });
  test('admits an aggregate output alias in a subsequent projection', () {
    final checked = validator.validateV2(
      plan(
        {
          'op': 'project',
          'input': {
            'op': 'aggregate',
            'input': projected,
            'groups': const <String>[],
            'measures': [
              {'fn': 'sum', 'columnId': 'amount', 'alias': 'total'},
            ],
          },
          'columns': ['total'],
        },
        projection: ['total'],
      ),
      schema,
    );
    expect(checked.projection, ['total']);
    final sql = const ParameterizedSqlCompiler(SqlDialect.sqlite)
        .compileV2(checked, schema)
        .sql;
    expect(sql, contains('SUM('));
  });
  test('retains explicit null order for a supported final sort', () {
    final checked = validator.validateV2(
      plan(
        {
          'op': 'sort',
          'input': projected,
          'keys': [
            {'columnId': 'amount', 'ascending': false, 'nullsFirst': true},
          ],
        },
        order: [const QuerySort(columnId: 'amount', ascending: false)],
      ),
      schema,
    );
    final sql = const ParameterizedSqlCompiler(SqlDialect.sqlite)
        .compileV2(checked, schema)
        .sql;
    expect(sql, contains('THEN 0 ELSE 1 END ASC'));
    expect(sql, contains(' DESC'));
  });
}
