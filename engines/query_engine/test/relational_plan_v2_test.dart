import 'package:dashboard_contracts/dashboard_contracts.dart';
import 'package:dashboard_query_engine/src/parameterized_sql_compiler.dart';
import 'package:dashboard_query_engine/src/relational_plan_validator.dart';
import 'package:test/test.dart';

void main() {
  final schema = QuerySchemaSnapshot(
    sourceId: 'source-a',
    revision: 7,
    modelRevision: 12,
    fingerprint: 'catalog-fingerprint-v2',
    tables: const {'sales': 'Sales', 'regions': 'Regions'},
    columnTypes: const {'amount': 'decimal', 'region': 'text', 'code': 'text'},
    columnTables: const {
      'amount': 'sales',
      'region': 'sales',
      'code': 'regions',
    },
    physicalTables: const {'sales': 'Sales', 'regions': 'Regions'},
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

  QueryPlan plan(
    Map<String, Object?> ast, {
    List<QueryPredicate> filters = const [],
    List<QueryAggregate> aggregates = const [],
    List<QuerySort> order = const [],
    List<String> projection = const ['amount'],
    int limit = 100,
  }) => QueryPlan(
    sourceScopes: const ['source-a'],
    ast: RelationalQueryAst(schemaVersion: 2, fields: ast),
    parameterValues: const [],
    projection: projection,
    filters: filters,
    aggregates: aggregates,
    order: order,
    limit: limit,
    securityScope: const SecurityScope(principalId: 'principal'),
    revision: 12,
  );

  test('accepts v2 AST filters and recursively freezes the checked tree', () {
    final child = <String, Object?>{'op': 'scan', 'tableId': 'sales'};
    final predicate = <String, Object?>{
      'op': 'gt',
      'columnId': 'amount',
      'parameter': 'minimum',
    };
    final root = <String, Object?>{
      'op': 'filter',
      'input': child,
      'predicate': predicate,
    };
    final query = QueryPlan(
      sourceScopes: const ['source-a'],
      ast: RelationalQueryAst(schemaVersion: 2, fields: root),
      parameterValues: const [
        QueryParameter(name: 'minimum', value: DecimalValue('10.25')),
      ],
      projection: const ['amount'],
      filters: const [],
      aggregates: const [],
      order: const [],
      limit: 50,
      securityScope: const SecurityScope(principalId: 'principal'),
      revision: 12,
    );
    final checked = const RelationalPlanValidator().validateV2(query, schema);
    child['tableId'] = 'regions';
    predicate['columnId'] = 'code';
    expect(checked.root['input'], containsPair('tableId', 'sales'));
    expect(
      () => (checked.root['input'] as Map)['tableId'] = 'regions',
      throwsUnsupportedError,
    );
    expect(checked.astSchemaVersion, 2);
  });

  test('rejects redundant v2 outer filters and aggregates instead of dropping them', () {
    final ast = <String, Object?>{'op': 'scan', 'tableId': 'sales'};
    final outerFilter = plan(
      ast,
      filters: [
        QueryPredicate(
          schemaVersion: 1,
          fields: const {'op': 'isNull', 'columnId': 'amount'},
        ),
      ],
    );
    final outerAggregate = plan(
      ast,
      aggregates: [
        QueryAggregate(
          schemaVersion: 1,
          fields: const {'fn': 'countRows', 'alias': 'total'},
        ),
      ],
    );
    expect(
      () => const RelationalPlanValidator().validateV2(outerFilter, schema),
      throwsFormatException,
    );
    expect(
      () => const RelationalPlanValidator().validateV2(outerAggregate, schema),
      throwsFormatException,
    );
  });

  test('does not mistake child limits for the global join output cap', () {
    final ast = <String, Object?>{
      'op': 'project',
      'input': {
        'op': 'join',
        'left': {
          'op': 'limit',
          'input': {'op': 'scan', 'tableId': 'sales'},
          'count': 2,
        },
        'right': {
          'op': 'limit',
          'input': {'op': 'scan', 'tableId': 'regions'},
          'count': 3,
        },
        'relationId': 'sales-region',
        'kind': 'inner',
      },
      'columns': ['amount'],
    };
    final checked = const RelationalPlanValidator().validateV2(
      plan(ast, limit: 100),
      schema,
    );
    final sql = const ParameterizedSqlCompiler(SqlDialect.sqlite)
        .compileV2(checked, schema)
        .sql;
    expect(checked.limit, 100);
    expect(checked.root['input'], isA<Map<String, Object?>>());
    expect(sql, endsWith('LIMIT 100'));
    expect(sql, contains('LIMIT 2'));
    expect(sql, contains('LIMIT 3'));
    expect(sql, contains('"catalog"."sales"'));
  });

  test('keeps explicit null ordering only on the final relational sort', () {
    final scan = <String, Object?>{'op': 'scan', 'tableId': 'sales'};
    final finalSort = plan(
      <String, Object?>{
        'op': 'sort',
        'input': scan,
        'keys': const [
          {'columnId': 'amount', 'ascending': true, 'nullsFirst': false},
        ],
      },
      order: const [QuerySort(columnId: 'amount', ascending: true)],
    );
    final checked = const RelationalPlanValidator().validateV2(
      finalSort,
      schema,
    );
    final sql = const ParameterizedSqlCompiler(SqlDialect.sqlite)
        .compileV2(checked, schema)
        .sql;
    expect(sql, contains('CASE WHEN'));
    expect(sql, contains('ELSE 1 END ASC'));
    expect(sql, endsWith('LIMIT 100'));
  });

  test(
    'rejects child sorts that would be hoisted across relational operators',
    () {
      final childSort = <String, Object?>{
        'op': 'sort',
        'input': {'op': 'scan', 'tableId': 'sales'},
        'keys': const [
          {'columnId': 'amount', 'ascending': true, 'nullsFirst': true},
        ],
      };
      final underFilter = <String, Object?>{
        'op': 'filter',
        'input': childSort,
        'predicate': {'op': 'isNull', 'columnId': 'amount'},
      };
      final underLimit = <String, Object?>{
        'op': 'limit',
        'input': childSort,
        'count': 5,
      };
      expect(
        () => const RelationalPlanValidator().validateV2(
          plan(underFilter),
          schema,
        ),
        throwsFormatException,
      );
      expect(
        () => const RelationalPlanValidator().validateV2(
          plan(underLimit),
          schema,
        ),
        throwsFormatException,
      );
    },
  );

  test('rejects v1 payload at the v2 compiler boundary', () {
    final v1 = QueryPlan(
      sourceScopes: const ['source-a'],
      ast: RelationalQueryAst(
        schemaVersion: 1,
        fields: const {'op': 'scan', 'tableId': 'sales'},
      ),
      parameterValues: const [],
      projection: const ['amount'],
      filters: const [],
      aggregates: const [],
      order: const [],
      limit: 10,
      securityScope: const SecurityScope(principalId: 'principal'),
      revision: 12,
    );
    final checked = const RelationalPlanValidator().validate(v1, schema);
    expect(
      () =>
          const ParameterizedSqlCompiler(SqlDialect.sqlite)
              .compileV2(checked, schema),
      throwsFormatException,
    );
  });
}
