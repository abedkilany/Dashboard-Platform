import 'package:dashboard_contracts/dashboard_contracts.dart';
import 'package:dashboard_query_engine/src/relational_plan_validator.dart';
import 'package:test/test.dart';

void main() {
  final schema = QuerySchemaSnapshot(
    sourceId: 'src',
    revision: 4,
    tables: const {'t1': 'Sales', 't2': 'Regions'},
    columnTypes: const {
      'c1': 'decimal',
      'c2': 'text',
      'c3': 'integer',
      'c4': 'text',
    },
    columnTables: const {'c1': 't1', 'c2': 't1', 'c3': 't2', 'c4': 't2'},
    joins: const {
      'r1': AuthorizedJoin(
        leftTable: 't1',
        rightTable: 't2',
        leftColumn: 'c2',
        rightColumn: 'c4',
      ),
    },
  );
  QueryPlan plan({
    required Map<String, Object?> ast,
    List<QueryParameter> parameters = const [],
    List<String> projection = const ['c1'],
  }) => QueryPlan(
    sourceScopes: const ['src'],
    ast: RelationalQueryAst(schemaVersion: 1, fields: ast),
    parameterValues: parameters,
    projection: projection,
    filters: const [],
    aggregates: const [],
    order: const [],
    limit: 100,
    securityScope: const SecurityScope(principalId: 'user'),
    revision: 4,
  );

  test('accepts snapshot resolved scan and typed parameter predicate', () {
    final query = plan(
      ast: {
        'op': 'filter',
        'input': {'op': 'scan', 'tableId': 't1'},
        'predicate': {'op': 'gt', 'columnId': 'c1', 'parameter': 'min'},
      },
      parameters: const [
        QueryParameter(name: 'min', value: DecimalValue('1.25')),
      ],
    );
    expect(
      const RelationalPlanValidator().validate(query, schema).sourceId,
      'src',
    );
  });

  test(
    'rejects unknown grammar, unknown identifiers, and raw SQL-shaped nodes',
    () {
      final validator = const RelationalPlanValidator();
      expect(
        () => validator.validate(
          plan(ast: {'op': 'scan', 'tableId': 't1', 'sql': 'SELECT 1'}),
          schema,
        ),
        throwsFormatException,
      );
      expect(
        () => validator.validate(
          plan(ast: {'op': 'scan', 'tableId': 'missing'}),
          schema,
        ),
        throwsFormatException,
      );
      expect(
        () => validator.validate(
          plan(ast: {'op': 'sql', 'text': 'SELECT 1'}),
          schema,
        ),
        throwsFormatException,
      );
    },
  );

  test('rejects wrong parameter types and null comparison', () {
    final validator = const RelationalPlanValidator();
    final badType = plan(
      ast: {
        'op': 'filter',
        'input': {'op': 'scan', 'tableId': 't1'},
        'predicate': {'op': 'gt', 'columnId': 'c1', 'parameter': 'p'},
      },
      parameters: const [QueryParameter(name: 'p', value: TextValue('1'))],
    );
    expect(() => validator.validate(badType, schema), throwsFormatException);
    final nullCompare = plan(
      ast: {
        'op': 'filter',
        'input': {'op': 'scan', 'tableId': 't1'},
        'predicate': {'op': 'eq', 'columnId': 'c1', 'parameter': 'p'},
      },
      parameters: const [QueryParameter(name: 'p', value: NullValue())],
    );
    expect(
      () => validator.validate(nullCompare, schema),
      throwsFormatException,
    );
  });

  test('rejects decimal text outside canonical decimal grammar', () {
    final query = plan(
      ast: {'op': 'scan', 'tableId': 't1'},
      parameters: const [QueryParameter(name: 'p', value: DecimalValue('1e9'))],
    );
    expect(
      () => const RelationalPlanValidator().validate(query, schema),
      throwsFormatException,
    );
  });

  test('rejects excessive nesting and mismatched source revision', () {
    Map<String, Object?> node = {'op': 'scan', 'tableId': 't1'};
    for (var i = 0; i < 34; i++) {
      node = {'op': 'limit', 'input': node, 'count': 20};
    }
    expect(
      () => const RelationalPlanValidator().validate(plan(ast: node), schema),
      throwsFormatException,
    );
    final wrongRevision = QuerySchemaSnapshot(
      sourceId: 'src',
      revision: 5,
      tables: const {'t1': 'Sales'},
      columnTypes: const {'c1': 'decimal'},
      columnTables: const {'c1': 't1'},
    );
    expect(
      () => const RelationalPlanValidator().validate(
        plan(ast: {'op': 'scan', 'tableId': 't1'}),
        wrongRevision,
      ),
      throwsFormatException,
    );
  });

  test('rejects columns owned by an unscanned table and admits authorized joins only', () {
    final validator = const RelationalPlanValidator();
    final foreignColumn = plan(
      ast: {
        'op': 'project',
        'input': {'op': 'scan', 'tableId': 't1'},
        'columns': ['c3'],
      },
    );
    expect(
      () => validator.validate(foreignColumn, schema),
      throwsFormatException,
    );
    final joined = plan(
      ast: {
        'op': 'project',
        'input': {
          'op': 'join',
          'left': {'op': 'scan', 'tableId': 't1'},
          'right': {'op': 'scan', 'tableId': 't2'},
          'relationId': 'r1',
          'kind': 'inner',
        },
        'columns': ['c1', 'c3'],
      },
      projection: const ['c1', 'c3'],
    );
    expect(validator.validate(joined, schema).projection, ['c1', 'c3']);
    final unknownRelation = plan(
      ast: {
        'op': 'join',
        'left': {'op': 'scan', 'tableId': 't1'},
        'right': {'op': 'scan', 'tableId': 't2'},
        'relationId': 'r2',
        'kind': 'inner',
      },
    );
    expect(
      () => validator.validate(unknownRelation, schema),
      throwsFormatException,
    );
  });

  test('in uses a nonempty bounded unique list of typed parameter names', () {
    final valid = plan(
      ast: {
        'op': 'filter',
        'input': {'op': 'scan', 'tableId': 't1'},
        'predicate': {
          'op': 'in',
          'columnId': 'c1',
          'parameters': ['a', 'b'],
        },
      },
      parameters: const [
        QueryParameter(name: 'a', value: DecimalValue('1')),
        QueryParameter(name: 'b', value: IntegerValue(2)),
      ],
    );
    expect(
      const RelationalPlanValidator().validate(valid, schema).sourceId,
      'src',
    );
    final duplicate = plan(
      ast: {
        'op': 'filter',
        'input': {'op': 'scan', 'tableId': 't1'},
        'predicate': {
          'op': 'in',
          'columnId': 'c1',
          'parameters': ['a', 'a'],
        },
      },
      parameters: const [QueryParameter(name: 'a', value: DecimalValue('1'))],
    );
    expect(
      () => const RelationalPlanValidator().validate(duplicate, schema),
      throwsFormatException,
    );
  });

  test('rejects aggregate alias colliding with group column', () {
    final query = plan(
      ast: {
        'op': 'aggregate',
        'input': {'op': 'scan', 'tableId': 't1'},
        'groups': ['c1'],
        'measures': [
          {'fn': 'sum', 'columnId': 'c1', 'alias': 'c1'},
        ],
      },
      projection: const ['c1'],
    );
    expect(
      () => const RelationalPlanValidator().validate(query, schema),
      throwsFormatException,
    );
  });
}
