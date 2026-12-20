import 'package:dashboard_contracts/dashboard_contracts.dart';

import 'current_query_authority_resolver.dart';
import 'query_plan_snapshot.dart';
import 'trusted_query_plan_registry.dart';

/// Rechecks project model identity before issuing and resolving bounded plans.
/// Provider execution additionally requires a bound, current schema and grants.
final class ProjectQueryPlanAuthorizer {
  const ProjectQueryPlanAuthorizer(this.storage);
  final StoragePort storage;

  Future<EngineResult<QueryPlan>> authorize(
    QueryPlan plan,
    OperationContext context,
  ) async {
    try {
      context.checkActive();
      final project = context.projectId;
      final principal = context.principalId;
      final revision = context.modelRevision;
      if (project == null ||
          project.isEmpty ||
          principal == null ||
          principal.isEmpty ||
          revision == null ||
          revision < 0 ||
          plan.revision != revision ||
          plan.securityScope.principalId != principal ||
          plan.securityScope.roleId != context.roleId ||
          context.sourceScope.length != 1 ||
          plan.sourceScopes.length != 1 ||
          plan.sourceScopes.single != context.sourceScope.single ||
          plan.ast.schemaVersion != 2 ||
          plan.limit < 1 ||
          plan.limit > 1000 ||
          (context.budget != null && plan.limit > context.budget!.maxRows) ||
          plan.projection.isEmpty ||
          plan.projection.length > 256 ||
          plan.projection.toSet().length != plan.projection.length ||
          plan.projection.any(
            (id) => id.isEmpty || id.length > 4096 || id.contains('\u0000'),
          ) ||
          plan.parameterValues.isNotEmpty ||
          plan.filters.isNotEmpty ||
          plan.aggregates.isNotEmpty ||
          plan.order.isNotEmpty) {
        return _denied();
      }
      final input = plan.ast.fields['input'];
      if (input is! Map<String, Object?> ||
          input['tableId'] is! String ||
          (input['tableId'] as String).isEmpty ||
          !const QueryPlanBindingChecks().singleTableScanProject(
            plan,
            input['tableId'] as String,
          ) ||
          (plan.ast.fields['columns'] as List).length !=
              plan.projection.length) {
        return _denied();
      }
      final current = await storage.readProject(project, context);
      context.checkActive();
      if (current == null ||
          current.id != project ||
          current.schemaVersion != 1 ||
          current.modelRevision != revision)
        return _denied();
      return EngineResult<QueryPlan>.success(
        const QueryPlanSnapshot().freeze(plan),
      );
    } on OperationCancelled {
      rethrow;
    } on OperationDeadlineExceeded {
      rethrow;
    } on Object {
      return _denied();
    }
  }

  EngineResult<QueryPlan> _denied() => const EngineResult.failure(
    EngineFailure(
      code: 'query.project_plan_denied',
      message: 'Current project query authority is unavailable.',
    ),
  );
}

/// Creates the only supported W02 query shape from typed selections. The
/// registry binds it to current provider grants, schema, privacy and session.
final class SingleTableQueryAuthorizer {
  const SingleTableQueryAuthorizer({
    required this.registry,
    required this.authorityResolver,
  });
  final TrustedQueryPlanRegistry registry;
  final CurrentQueryAuthorityResolver authorityResolver;

  Future<EngineResult<AuthorizedPlan>> issue({
    required SessionRef session,
    required SourceGenerationStamp generation,
    required DatabaseId databaseId,
    required TableId tableId,
    required Projection projection,
    required int rowLimit,
    required PageRequest page,
    required OperationContext context,
  }) async {
    try {
      context.checkActive();
      final source = generation.sourceId;
      final principal = context.principalId;
      final revision = context.modelRevision;
      if (source == null ||
          source.isEmpty ||
          generation.projectId != context.projectId ||
          principal == null ||
          principal.isEmpty ||
          revision == null ||
          revision < 0 ||
          context.sourceScope.length != 1 ||
          context.sourceScope.single != source ||
          projection.schemaVersion != 2 ||
          projection.columns.isEmpty ||
          projection.columns.length > 256 ||
          projection.columns.toSet().length != projection.columns.length ||
          rowLimit < 1 ||
          rowLimit > 1000 ||
          page.limit < 1 ||
          page.limit > rowLimit ||
          page.cursor != null)
        return _denied();
      final scopes = <RequiredScope>[
        RequiredScope(
          schemaVersion: 1,
          resource: SecurityResource(
            kind: ReadPermissionOperations.sourceResource,
            id: source,
          ),
          operations: const [ReadPermissionOperations.catalogRead],
        ),
        RequiredScope(
          schemaVersion: 1,
          resource: SecurityResource(
            kind: ReadPermissionOperations.databaseResource,
            id: databaseId,
          ),
          operations: const [ReadPermissionOperations.catalogRead],
        ),
        RequiredScope(
          schemaVersion: 1,
          resource: SecurityResource(
            kind: ReadPermissionOperations.tableResource,
            id: tableId,
          ),
          operations: const [ReadPermissionOperations.queryRead],
        ),
      ];
      final authority = await authorityResolver.authorizeAndResolve(
        session: session,
        generation: generation,
        databaseId: databaseId,
        tableIds: [tableId],
        scopes: scopes,
        context: context,
      );
      context.checkActive();
      if (authority is! EngineSuccess<CurrentQueryAuthority>) return _denied();
      final schema = authority.value.schema;
      if (schema.fingerprint != projection.schemaFingerprint ||
          schema.tables.length != 1 ||
          schema.tables.single.id != tableId ||
          schema.tables.single.objectKind != SchemaObjectKind.table ||
          projection.columns.any(
            (id) => !schema.tables.single.columns.any((c) => c.id == id),
          )) {
        return _denied();
      }
      final plan = QueryPlan(
        sourceScopes: [source],
        ast: RelationalQueryAst(
          schemaVersion: 2,
          fields: {
            'op': 'project',
            'input': <String, Object?>{'op': 'scan', 'tableId': tableId},
            'columns': List<String>.unmodifiable(projection.columns),
          },
        ),
        parameterValues: const [],
        projection: projection.columns,
        filters: const [],
        aggregates: const [],
        order: const [],
        limit: rowLimit,
        securityScope: SecurityScope(
          principalId: principal,
          roleId: context.roleId,
        ),
        revision: revision,
      );
      return await registry.issueBound(
        proposed: plan,
        session: session,
        generation: generation,
        databaseId: databaseId,
        tableIds: [tableId],
        page: page,
        authority: authority.value,
        authorityResolver: authorityResolver,
        context: context,
      );
    } on OperationCancelled {
      rethrow;
    } on OperationDeadlineExceeded {
      rethrow;
    } on Object {
      return _denied();
    }
  }

  EngineResult<AuthorizedPlan> _denied() => const EngineResult.failure(
    EngineFailure(
      code: 'query.single_table_denied',
      message: 'Current query authority is unavailable.',
    ),
  );
}
