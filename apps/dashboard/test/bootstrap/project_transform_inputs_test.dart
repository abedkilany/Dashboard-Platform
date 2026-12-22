import 'package:dashboard_app/bootstrap/project_transform_inputs.dart';
import 'package:dashboard_query_engine/query_engine.dart';
import 'package:test/test.dart';

void main() {
  test('project selection keeps distinct import and live scopes for M', () async {
    final results = _Results();
    final permissions = _Permissions();
    final inputs = ProjectTransformInputs(
      results: results, permissions: permissions,
    );
    final direct = _page('live', ResultReadIntent.query);
    final imported = _page('import', ResultReadIntent.importData);
    for (final page in [direct, imported]) {
      results.pages[page.ref.value] = page;
      permissions.register(page);
      final source = page.schemas.single.generation.sourceId!;
      expect(
        await inputs.adopt('table-$source', page.ref, _context([source])),
        isTrue,
      );
    }
    final pipeline = StoredTransformPipeline(
      projectId: 'project-1',
      pipelineId: 'pipeline-1',
      projectRevision: 1,
      plan: TransformPlan(
        schemaVersion: 2, revision: 1,
        declaredInputs: const ['table-live', 'table-import'],
        steps: const [],
      ),
    );
    expect(inputs.aliases.values.toSet(), {'table-live', 'table-import'});
    expect(await inputs.compiler(_context(['live', 'import'])), isNotNull);
    expect(() => inputs.operationFor(pipeline, _context(['live'])),
        throwsStateError);
    final operation = inputs.operationFor(
      pipeline, _context(['live', 'import', 'unselected']),
    );
    expect(operation.sourceScope.toSet(), {'live', 'import'});
    final selected = await inputs.resolve(pipeline, operation);
    expect(selected!['table-live']!.single.value, direct.ref.value);
    expect(selected['table-import']!.single.value, imported.ref.value);
    expect(results.released, isEmpty);
    await inputs.close();
    expect(results.released.toSet(), {direct.ref.value, imported.ref.value});
  });

  test('wrong table or partial page cannot transfer result ownership', () async {
    final results = _Results();
    final permissions = _Permissions();
    final inputs = ProjectTransformInputs(
      results: results, permissions: permissions,
    );
    final page = _page('live', ResultReadIntent.query);
    results.pages[page.ref.value] = page;
    permissions.register(page);
    expect(await inputs.adopt('not-the-table', page.ref, _context(['live'])),
        isFalse);
    final partial = _page('partial', ResultReadIntent.query, partial: true);
    results.pages[partial.ref.value] = partial;
    permissions.register(partial);
    expect(await inputs.adopt('table-partial', partial.ref, _context(['partial'])),
        isFalse);
    expect(inputs.aliases, isEmpty);
  });
}

OperationContext _context(List<String> sources) => OperationContext(
  correlationId: 'selection-test',
  cancellation: CancellationToken(),
  deadline: DateTime.now().toUtc().add(const Duration(minutes: 1)),
  projectId: 'project-1',
  principalId: 'principal-1',
  roleId: 'analyst',
  sourceScope: sources,
  modelRevision: 1,
);

ResultPageLease _page(
  String source, ResultReadIntent intent, {bool partial = false}
) {
  final generation = SourceGenerationStamp(
    projectId: 'project-1',
    profileId: 'profile-$source',
    incarnationId: '0123456789abcdef0123456789abcdef',
    profileRevision: 1,
    sourceId: source,
  );
  return ResultPageLease(
    ref: QueryResultRef('opaque_result_reference_$source'),
    requestId: 'request-$source',
    projectId: 'project-1',
    principalId: 'principal-1',
    roleId: 'analyst',
    modelRevision: 1,
    intent: intent,
    schemas: [
      ResultSchemaProvenance(
        session: SessionRef('session-$source'),
        generation: generation,
        databaseId: 'db-$source',
        schemaRevision: 1,
        schemaFingerprint: 'fingerprint-$source',
        privacy: SourcePrivacyStamp(
          generation: generation,
          label: SourcePrivacyLabel.internal,
          policyRevision: 1,
          labelRevision: 1,
          purposeId: 'dashboard',
          audienceId: 'analyst',
          evidenceId: 'evidence-$source',
        ),
        grants: [PermissionGrantRef('grant-$source')],
      ),
    ],
    authorizedColumnIds: const {'column-1'},
    parentResults: const [],
    page: ErrorAwareResultPage(
      maskedBatch: QueryBatch(
        columns: const [
          QueryColumn(id: 'column-1', name: 'Id', logicalType: 'integer'),
        ],
        rows: const [[IntegerValue(1)]],
        partial: partial,
      ),
      issues: const [],
    ),
    expiresAt: DateTime.now().toUtc().add(const Duration(minutes: 1)),
  );
}

final class _Results implements ErrorAwareQueryResultsPort {
  final pages = <String, ResultPageLease>{};
  final released = <String>[];

  @override
  Future<EngineResult<ResultPageLease>> resolveCurrentResultPage(
    QueryResultRef ref, OperationContext context,
  ) async => EngineResult.success(pages[ref.value]!);

  @override
  Future<EngineResult<void>> revalidateResult(
    QueryResultRef ref, OperationContext context,
  ) async => const EngineResult.success(null);

  @override
  Future<EngineResult<void>> releaseResult(
    QueryResultRef ref, OperationContext context,
  ) async {
    released.add(ref.value);
    return const EngineResult.success(null);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

final class _Permissions implements PermissionAuthorizationPort {
  final grants = <String, PermissionGrantSnapshot>{};
  void register(ResultPageLease page) {
    final schema = page.schemas.single;
    final ref = schema.grants.single;
    grants[ref.value] = PermissionGrantSnapshot(
      ref: ref,
      session: schema.session,
      generation: schema.generation,
      principalId: page.principalId,
      roleId: page.roleId,
      scope: RequiredScope(
        schemaVersion: 1,
        resource: SecurityResource(
          kind: ReadPermissionOperations.tableResource,
          id: 'table-${schema.generation.sourceId}',
        ),
        operations: [
          page.intent == ResultReadIntent.importData
              ? ReadPermissionOperations.importRead
              : ReadPermissionOperations.queryRead,
        ],
      ),
      policyRevision: 1,
      grantRevision: 1,
      checkedAt: DateTime.now().toUtc(),
      expiresAt: page.expiresAt,
    );
  }

  @override
  Future<EngineResult<PermissionGrantSnapshot>> resolveCurrentGrant(
    PermissionGrantRef ref, OperationContext context,
  ) async => EngineResult.success(grants[ref.value]!);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
