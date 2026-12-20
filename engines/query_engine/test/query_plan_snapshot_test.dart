import 'package:dashboard_contracts/dashboard_contracts.dart';
import 'package:dashboard_query_engine/src/query_plan_snapshot.dart';
import 'package:test/test.dart';

void main() {
  test('freeze recursively detaches nested query AST maps and lists', () {
    final nested = <String, Object?>{
      'op': 'project',
      'input': <String, Object?>{'op': 'scan', 'tableId': 'table-1'},
      'columns': <String>['column-1'],
    };
    final original = _plan(nested);
    final frozen = const QueryPlanSnapshot().freeze(original);
    nested['columns'] = <String>['column-forged'];
    expect(
      const QueryPlanSnapshot().same(
        frozen,
        _plan({
          'op': 'project',
          'input': {'op': 'scan', 'tableId': 'table-1'},
          'columns': ['column-1'],
        }),
      ),
      isTrue,
    );
  });
}

QueryPlan _plan(Map<String, Object?> ast) => QueryPlan(
  sourceScopes: const ['source-1'],
  ast: RelationalQueryAst(schemaVersion: 2, fields: ast),
  parameterValues: const [],
  projection: const ['column-1'],
  filters: const [],
  aggregates: const [],
  order: const [],
  limit: 10,
  securityScope: const SecurityScope(principalId: 'principal-1'),
  revision: 1,
);
