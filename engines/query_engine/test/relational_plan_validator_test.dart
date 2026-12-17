import 'package:dashboard_contracts/dashboard_contracts.dart';
import 'package:dashboard_query_engine/src/relational_plan_validator.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final schema = QuerySchemaSnapshot(sourceId: 'src', revision: 4,
    tables: const {'t1': 'Sales'}, columns: const {'c1': 'decimal', 'c2': 'text'});
  QueryPlan plan({required Map<String, Object?> ast,
    List<QueryParameter> parameters = const []}) => QueryPlan(
      sourceScopes: const ['src'],
      ast: RelationalQueryAst(schemaVersion: 1, fields: ast),
      parameterValues: parameters, projection: const ['c1'], filters: const [],
      aggregates: const [], order: const [], limit: 100,
      securityScope: const SecurityScope(principalId: 'user'), revision: 4);

  test('accepts snapshot resolved scan and typed parameter predicate', () {
    final query = plan(ast: {'op': 'filter', 'input': {'op': 'scan', 'tableId': 't1'},
      'predicate': {'op': 'gt', 'columnId': 'c1', 'parameter': 'min'}},
      parameters: const [QueryParameter(name: 'min', value: DecimalValue('1.25'))]);
    expect(const RelationalPlanValidator().validate(query, schema).sourceId, 'src');
  });

  test('rejects unknown grammar, unknown identifiers, and raw SQL-shaped nodes', () {
    final validator = const RelationalPlanValidator();
    expect(() => validator.validate(plan(ast: {'op': 'scan', 'tableId': 't1', 'sql': 'SELECT 1'}), schema), throwsFormatException);
    expect(() => validator.validate(plan(ast: {'op': 'scan', 'tableId': 'missing'}), schema), throwsFormatException);
    expect(() => validator.validate(plan(ast: {'op': 'sql', 'text': 'SELECT 1'}), schema), throwsFormatException);
  });

  test('rejects wrong parameter types and null comparison', () {
    final validator = const RelationalPlanValidator();
    final badType = plan(ast: {'op': 'filter', 'input': {'op': 'scan', 'tableId': 't1'},
      'predicate': {'op': 'gt', 'columnId': 'c1', 'parameter': 'p'}},
      parameters: const [QueryParameter(name: 'p', value: TextValue('1'))]);
    expect(() => validator.validate(badType, schema), throwsFormatException);
    final nullCompare = plan(ast: {'op': 'filter', 'input': {'op': 'scan', 'tableId': 't1'},
      'predicate': {'op': 'eq', 'columnId': 'c1', 'parameter': 'p'}},
      parameters: const [QueryParameter(name: 'p', value: NullValue())]);
    expect(() => validator.validate(nullCompare, schema), throwsFormatException);
  });

  test('rejects decimal text outside canonical decimal grammar', () {
    final query = plan(ast: {'op': 'scan', 'tableId': 't1'},
      parameters: const [QueryParameter(name: 'p', value: DecimalValue('1e9'))]);
    expect(() => const RelationalPlanValidator().validate(query, schema), throwsFormatException);
  });

  test('rejects excessive nesting and mismatched source revision', () {
    Map<String, Object?> node = {'op': 'scan', 'tableId': 't1'};
    for (var i = 0; i < 34; i++) { node = {'op': 'limit', 'input': node, 'count': 20}; }
    expect(() => const RelationalPlanValidator().validate(plan(ast: node), schema), throwsFormatException);
    final wrongRevision = QuerySchemaSnapshot(sourceId: 'src', revision: 5,
      tables: const {'t1': 'Sales'}, columns: const {'c1': 'decimal'});
    expect(() => const RelationalPlanValidator().validate(plan(ast: {'op': 'scan', 'tableId': 't1'}), wrongRevision), throwsFormatException);
  });
}
