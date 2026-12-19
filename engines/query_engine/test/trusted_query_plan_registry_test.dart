import 'package:dashboard_contracts/dashboard_contracts.dart';
import 'package:dashboard_query_engine/src/trusted_query_plan_registry.dart';
import 'package:test/test.dart';

void main() {
  test('plan issuer fails closed without current authority', () async {
    final registry = TrustedQueryPlanRegistry();
    final result = await registry.issue(_plan(), _context());
    expect(result, isA<EngineFailed<AuthorizedPlan>>());
  });

  test('issues only an opaque registered authorization reference', () async {
    final registry = TrustedQueryPlanRegistry(
      authorize: (plan, context) async => EngineResult.success(plan),
    );
    final issued = await registry.issue(_plan(), _context());
    expect(issued, isA<EngineSuccess<AuthorizedPlan>>());
    final authorized = (issued as EngineSuccess<AuthorizedPlan>).value;
    expect(authorized.schemaVersion, 2);
    expect(authorized.fields.keys, ['authorizationRef']);
    expect(authorized.fields['authorizationRef'], isA<String>());
    expect(await registry.resolveCurrent(authorized, _context()),
        isA<EngineSuccess<QueryPlan>>());
  });

  test('shape-only and caller-invented refs are rejected', () async {
    final registry = TrustedQueryPlanRegistry(
      authorize: (plan, context) async => EngineResult.success(plan),
    );
    final forged = AuthorizedPlan(
      schemaVersion: 2,
      fields: {'authorizationRef': 'A' * 43},
    );
    expect(await registry.resolveCurrent(forged, _context()),
        isA<EngineFailed<QueryPlan>>());
    expect(await registry.resolveCurrent(
      AuthorizedPlan(schemaVersion: 2, fields: {'authorizationRef': 'a' * 43, 'extra': 1}),
      _context(),
    ), isA<EngineFailed<QueryPlan>>());
  });

  test('rechecks the complete canonical plan identity', () async {
    var calls = 0;
    final registry = TrustedQueryPlanRegistry(
      authorize: (plan, context) async {
        calls++;
        return EngineResult.success(calls == 1 ? plan : _plan(astValue: 'changed'));
      },
    );
    final issued = await registry.issue(_plan(), _context());
    final authorized = (issued as EngineSuccess<AuthorizedPlan>).value;
    expect(await registry.resolveCurrent(authorized, _context()),
        isA<EngineFailed<QueryPlan>>());
  });

  test('revoke requires matching context and invalidates the issued ref', () async {
    final registry = TrustedQueryPlanRegistry(
      authorize: (plan, context) async => EngineResult.success(plan),
    );
    final authorized = (await registry.issue(_plan(), _context())
        as EngineSuccess<AuthorizedPlan>).value;
    expect(await registry.revoke(authorized, _context(principal: 'other')),
        isA<EngineFailed<void>>());
    expect(await registry.resolveCurrent(authorized, _context()),
        isA<EngineSuccess<QueryPlan>>());
    expect(await registry.revoke(authorized, _context()), isA<EngineSuccess<void>>());
    expect(await registry.resolveCurrent(authorized, _context()),
        isA<EngineFailed<QueryPlan>>());
  });
}

OperationContext _context({String principal = 'principal-1'}) => OperationContext(
  correlationId: 'query-plan-test',
  cancellation: CancellationToken(),
  deadline: DateTime.now().toUtc().add(const Duration(minutes: 1)),
  projectId: 'project-1',
  principalId: principal,
  sourceScope: const ['source-1'],
  modelRevision: 3,
);

QueryPlan _plan({Object? astValue = 'table-1'}) => QueryPlan(
  sourceScopes: const ['source-1'],
  ast: RelationalQueryAst(schemaVersion: 2, fields: {'table': astValue}),
  parameterValues: const [],
  projection: const ['column-1'],
  filters: const [],
  aggregates: const [],
  order: const [],
  limit: 100,
  securityScope: const SecurityScope(principalId: 'principal-1'),
  revision: 3,
);
