import 'package:dashboard_app/bootstrap/authorized_import_source.dart';
import 'package:dashboard_storage_engine/storage_engine.dart';
import 'package:test/test.dart';

const sourceId = 'local-source';

void main() {
  const dataset = LocalDatasetRef(
    id: 'dataset-1',
    sourceId: sourceId,
    rows: 12,
  );
  const schema = <QueryColumn>[
    QueryColumn(
      id: 'local:dataset-1:Y29kZQ',
      name: 'code',
      logicalType: 'text',
    ),
  ];

  test('registered dataset query uses a scoped projection plan', () async {
    QueryPlan? issued;
    LocalDatasetRef? executed;
    final source = AuthorizedImportSource(
      sourceId: sourceId,
      describe: (_, _) async => schema,
      execute:
          ({
            required dataset,
            required plan,
            required offset,
            required limit,
            required context,
          }) async {
            issued = plan;
            executed = dataset;
            expect(context.projectId, 'project-1');
            expect(context.principalId, 'principal-1');
            expect(context.roleId, 'role-1');
            expect(context.sourceScope, [sourceId]);
            expect(offset, 0);
            expect(limit, 100);
            return EngineResult.success(
              QueryBatch(columns: schema, rows: const [], partial: false),
            );
          },
    );
    expect(source.register(dataset), isTrue);

    final result = await source.queryFirstPage(
      datasetId: dataset.id,
      context: _context(sourceScope: const ['sql-source', sourceId]),
    );

    expect(result, isA<EngineSuccess<QueryBatch>>());
    expect(executed, same(dataset));
    expect(issued?.ast.schemaVersion, 2);
    expect(issued?.ast.fields, {'op': 'scan', 'tableId': dataset.id});
    expect(issued?.sourceScopes, [sourceId]);
    expect(issued?.projection, ['local:dataset-1:Y29kZQ']);
    expect(issued?.securityScope.principalId, 'principal-1');
    expect(issued?.securityScope.roleId, 'role-1');
  });

  test(
    'unregistered and wrong-scope datasets fail before query execution',
    () async {
      var described = false;
      final source = AuthorizedImportSource(
        sourceId: sourceId,
        describe: (_, _) async {
          described = true;
          return schema;
        },
        execute: ({
          required dataset,
          required plan,
          required offset,
          required limit,
          required context,
        }) async => throw StateError('query must not execute'),
      );

      expect(
        source.register(
          const LocalDatasetRef(
            id: 'foreign',
            sourceId: 'other-source',
            rows: 1,
          ),
        ),
        isFalse,
      );
      final unregistered = await source.queryFirstPage(
        datasetId: dataset.id,
        context: _context(),
      );
      source.register(dataset);
      final wrongScope = await source.queryFirstPage(
        datasetId: dataset.id,
        context: _context(sourceScope: const ['other-source']),
      );

      expect(unregistered, isA<EngineFailed<QueryBatch>>());
      expect(wrongScope, isA<EngineFailed<QueryBatch>>());
      expect(described, isFalse);
    },
  );

  test('current authorization failures are returned as unavailable', () async {
    final source = AuthorizedImportSource(
      sourceId: sourceId,
      describe: (_, _) async =>
          throw const LocalDatasetException('authorization_denied'),
      execute: ({
        required dataset,
        required plan,
        required offset,
        required limit,
        required context,
      }) async => throw StateError('query must not execute'),
    )..register(dataset);

    final result = await source.queryFirstPage(
      datasetId: dataset.id,
      context: _context(),
    );
    expect(result, isA<EngineFailed<QueryBatch>>());
    expect(
      (result as EngineFailed<QueryBatch>).failure.code,
      'query.imported_source_unavailable',
    );
  });
}

OperationContext _context({List<String> sourceScope = const [sourceId]}) =>
    OperationContext(
      correlationId: 's09-import-query',
      cancellation: CancellationToken(),
      deadline: DateTime.now().toUtc().add(const Duration(minutes: 1)),
      projectId: 'project-1',
      principalId: 'principal-1',
      roleId: 'role-1',
      modelRevision: 7,
      sourceScope: sourceScope,
    );
