import 'package:dashboard_contracts/dashboard_contracts.dart';
import 'package:dashboard_query_engine/src/parameterized_sql_compiler.dart';
import 'package:dashboard_query_engine/src/relational_plan_validator.dart';
import 'package:test/test.dart';

void main() {
  final schema = QuerySchemaSnapshot(
    sourceId: 'src',
    revision: 9,
    tables: const {'t': 'sales'},
    columnTypes: const {'c': 'decimal'},
    columnTables: const {'c': 't'},
    physicalTables: const {'t': 'Sales "Ledger"'},
    physicalColumns: const {'c': 'Net Amount'},
  );
  QueryPlan plan({String operator = 'eq'}) => QueryPlan(
    sourceScopes: const ['src'],
    revision: 9,
    ast: RelationalQueryAst(
      schemaVersion: 1,
      fields: {
        'op': 'filter',
        'input': {'op': 'scan', 'tableId': 't'},
        'predicate': {'op': operator, 'columnId': 'c', 'parameter': 'p'},
      },
    ),
    parameterValues: const [
      QueryParameter(name: 'p', value: DecimalValue('123.45')),
    ],
    projection: const ['c'],
    filters: const [],
    aggregates: const [],
    order: const [],
    limit: 20,
    securityScope: const SecurityScope(principalId: 'user'),
  );

  test(
    'quotes snapshot physical identifiers and binds typed values in order',
    () {
      final validated = const RelationalPlanValidator().validate(
        plan(),
        schema,
      );
      final compiled = const ParameterizedSqlCompiler(SqlDialect.postgresql)
          .compile(validated, schema);
      expect(compiled.sql, contains('"Sales ""Ledger"""'));
      expect(compiled.sql, contains('"Net Amount"'));
      expect(compiled.sql, contains(r'$1'));
      expect(compiled.sql, isNot(contains('123.45')));
      expect(compiled.bindings, [isA<DecimalValue>()]);
    },
  );

  test('uses dialect placeholders and identifier quoting', () {
    final validated = const RelationalPlanValidator().validate(plan(), schema);
    final sqlite = const ParameterizedSqlCompiler(SqlDialect.sqlite)
        .compile(validated, schema);
    final mysql = const ParameterizedSqlCompiler(SqlDialect.mysql)
        .compile(validated, schema);
    expect(sqlite.sql, contains('?'));
    expect(sqlite.sql, contains('"Net Amount"'));
    expect(mysql.sql, contains('`Net Amount`'));
    expect(mysql.sql, contains('`Sales "Ledger"`'));
  });

  test(
    'rejects plans without complete trusted physical identifier resolution',
    () {
      final validated = const RelationalPlanValidator().validate(
        plan(),
        schema,
      );
      final incomplete = QuerySchemaSnapshot(
        sourceId: 'src',
        revision: 9,
        tables: const {'t': 'sales'},
        columnTypes: const {'c': 'decimal'},
        columnTables: const {'c': 't'},
        physicalTables: const {'t': 'Sales'},
      );
      expect(
        () =>
            const ParameterizedSqlCompiler(SqlDialect.sqlite)
                .compile(validated, incomplete),
        throwsFormatException,
      );
    },
  );

  test('rejects unknown operators before SQL generation', () {
    final bad = plan(operator: 'contains');
    expect(
      () => const RelationalPlanValidator().validate(bad, schema),
      throwsFormatException,
    );
  });

  test('keeps SQL-like text entirely in the typed binding list', () {
    final textSchema = QuerySchemaSnapshot(
      sourceId: 'src',
      revision: 9,
      tables: const {'t': 'sales'},
      columnTypes: const {'c': 'text'},
      columnTables: const {'c': 't'},
      physicalTables: const {'t': 'Sales'},
      physicalColumns: const {'c': 'Comment'},
    );
    final query = QueryPlan(
      sourceScopes: const ['src'],
      revision: 9,
      ast: RelationalQueryAst(
        schemaVersion: 1,
        fields: {
          'op': 'filter',
          'input': {'op': 'scan', 'tableId': 't'},
          'predicate': {'op': 'eq', 'columnId': 'c', 'parameter': 'p'},
        },
      ),
      parameterValues: const [
        QueryParameter(name: 'p', value: TextValue("' OR 1=1 --")),
      ],
      projection: const ['c'],
      filters: const [],
      aggregates: const [],
      order: const [],
      limit: 5,
      securityScope: const SecurityScope(principalId: 'u'),
    );
    final validated = const RelationalPlanValidator().validate(
      query,
      textSchema,
    );
    final compiled = const ParameterizedSqlCompiler(SqlDialect.sqlite)
        .compile(validated, textSchema);
    expect(compiled.sql, isNot(contains("' OR 1=1 --")));
    expect(compiled.bindings, [isA<TextValue>()]);
  });

  test('applies AST null ordering in the outermost ordered result', () {
    final query = QueryPlan(
      sourceScopes: const ['src'],
      revision: 9,
      ast: RelationalQueryAst(
        schemaVersion: 1,
        fields: {
          'op': 'sort',
          'input': {'op': 'scan', 'tableId': 't'},
          'keys': [
            {'columnId': 'c', 'ascending': false, 'nullsFirst': true},
          ],
        },
      ),
      parameterValues: const [],
      projection: const ['c'],
      filters: const [],
      aggregates: const [],
      order: const [QuerySort(columnId: 'c', ascending: false)],
      limit: 20,
      securityScope: const SecurityScope(principalId: 'u'),
    );
    final validated = const RelationalPlanValidator().validate(query, schema);
    final compiled = const ParameterizedSqlCompiler(SqlDialect.sqlite)
        .compile(validated, schema);
    expect(compiled.sql, contains('CASE WHEN q'));
    expect(compiled.sql, contains('THEN 0 ELSE 1 END ASC'));
    expect(
      compiled.sql.lastIndexOf('ORDER BY'),
      greaterThan(compiled.sql.lastIndexOf('FROM')),
    );
    expect(compiled.sql, endsWith('LIMIT 20'));
  });

  test('rejects plan order that disagrees with AST sort', () {
    final query = QueryPlan(
      sourceScopes: const ['src'],
      revision: 9,
      ast: RelationalQueryAst(
        schemaVersion: 1,
        fields: {
          'op': 'sort',
          'input': {'op': 'scan', 'tableId': 't'},
          'keys': [
            {'columnId': 'c', 'ascending': true, 'nullsFirst': false},
          ],
        },
      ),
      parameterValues: const [],
      projection: const ['c'],
      filters: const [],
      aggregates: const [],
      order: const [QuerySort(columnId: 'c', ascending: false)],
      limit: 20,
      securityScope: const SecurityScope(principalId: 'u'),
    );
    expect(
      () => const RelationalPlanValidator().validate(query, schema),
      throwsFormatException,
    );
  });
}
