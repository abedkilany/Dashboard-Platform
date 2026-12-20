import 'package:dashboard_query_engine/query_engine.dart';
import 'package:test/test.dart';

void main() {
  OperationContext context({int revision = 4}) => OperationContext(
    correlationId: 'request',
    cancellation: CancellationToken(),
    deadline: DateTime.now().toUtc().add(const Duration(minutes: 5)),
    projectId: 'project',
    principalId: 'alice',
    roleId: 'analyst',
    sourceScope: const ['source'],
    modelRevision: revision,
  );
  QueryPlan plan({
    String table = 'table',
    List<String> columns = const ['column'],
    int limit = 50,
  }) => QueryPlan(
    sourceScopes: const ['source'],
    ast: RelationalQueryAst(
      schemaVersion: 2,
      fields: {
        'op': 'project',
        'input': <String, Object?>{'op': 'scan', 'tableId': table},
        'columns': columns,
      },
    ),
    parameterValues: const [],
    projection: columns,
    filters: const [],
    aggregates: const [],
    order: const [],
    limit: limit,
    securityScope: const SecurityScope(principalId: 'alice', roleId: 'analyst'),
    revision: 4,
  );

  test('checks the current project model and bounded query shape', () async {
    final storage = _ProjectStorage();
    final authorizer = ProjectQueryPlanAuthorizer(storage);
    expect(
      await authorizer.authorize(plan(), context()),
      isA<EngineSuccess<QueryPlan>>(),
    );
    expect(
      await authorizer.authorize(plan(), context(revision: 5)),
      isA<EngineFailed<QueryPlan>>(),
    );
    expect(
      await authorizer.authorize(plan(limit: 1001), context()),
      isA<EngineFailed<QueryPlan>>(),
    );
    expect(
      await authorizer.authorize(
        plan(columns: ['column', 'column']),
        context(),
      ),
      isA<EngineFailed<QueryPlan>>(),
    );
    storage.modelRevision = 5;
    expect(
      await authorizer.authorize(plan(), context()),
      isA<EngineFailed<QueryPlan>>(),
    );
  });
}

final class _ProjectStorage implements StoragePort {
  int modelRevision = 4;
  @override
  Future<ProjectDocument?> readProject(
    String id,
    OperationContext context,
  ) async => ProjectDocument(
    id: id,
    name: 'project',
    schemaVersion: 1,
    revision: 0,
    modelRevision: modelRevision,
    updatedAt: DateTime.utc(2025),
    data: const {},
  );
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
