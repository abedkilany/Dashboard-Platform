import 'package:dashboard_contracts/dashboard_contracts.dart';

import 'current_query_authority_resolver.dart';

/// Registry callback which must retain the preview intent and the supplied
/// session, generation, database, ordered projection, page and authority.
/// It is intentionally distinct from the general query-plan issuer.
typedef IssueCatalogPreview = Future<EngineResult<AuthorizedPlan>> Function({
  required QueryPlan canonicalPlan,
  required SessionRef session,
  required SourceGenerationStamp generation,
  required DatabaseId databaseId,
  required TableId tableId,
  required List<String> projection,
  required PageRequest page,
  required CurrentQueryAuthority authority,
  required OperationContext context,
});

typedef AuthorizeCatalogPreview =
    Future<EngineResult<AuthorizedPlan>> Function({
      required SessionRef session,
      required SourceGenerationStamp generation,
      required DatabaseId databaseId,
      required TableId tableId,
      required Projection projection,
      required PageRequest page,
      required OperationContext context,
    });

/// B02's fail-closed catalog preview binder. It resolves source/database/table
/// catalog and preview grants independently, validates an exact complete schema
/// subset, and delegates only a canonical preview plan plus provenance to the
/// preview registry callback. It never issues a general query/import plan.
final class CatalogPreviewPlanAuthorizer {
  const CatalogPreviewPlanAuthorizer({
    required this.authorityResolver,
    required this.issuePreview,
  });

  final CurrentQueryAuthorityResolver authorityResolver;
  final IssueCatalogPreview issuePreview;

  AuthorizeCatalogPreview get authorizeCatalogPreview => _authorize;

  Future<EngineResult<AuthorizedPlan>> _authorize({
    required SessionRef session,
    required SourceGenerationStamp generation,
    required DatabaseId databaseId,
    required TableId tableId,
    required Projection projection,
    required PageRequest page,
    required OperationContext context,
  }) async {
    try {
      context.checkActive();
      final sourceId = generation.sourceId;
      final principalId = context.principalId;
      final pageLimit = page.limit;
      if (sourceId == null ||
          sourceId.isEmpty ||
          generation.projectId != context.projectId ||
          context.sourceScope.length != 1 ||
          context.sourceScope.single != sourceId ||
          principalId == null ||
          principalId.isEmpty ||
          context.modelRevision == null ||
          context.modelRevision! < 0 ||
          pageLimit < 1 ||
          pageLimit > 1000 ||
          page.cursor != null ||
          projection.schemaVersion != 2 ||
          projection.columns.isEmpty ||
          projection.columns.length > 256 ||
          projection.columns.toSet().length != projection.columns.length) {
        return _denied('preview.request_invalid');
      }

      final scopes = <RequiredScope>[
        RequiredScope(
          schemaVersion: 1,
          resource: SecurityResource(kind: 'source', id: sourceId),
          operations: const <String>[ReadPermissionOperations.catalogRead],
        ),
        RequiredScope(
          schemaVersion: 1,
          resource: SecurityResource(kind: 'database', id: databaseId),
          operations: const <String>[ReadPermissionOperations.catalogRead],
        ),
        RequiredScope(
          schemaVersion: 1,
          resource: SecurityResource(kind: 'table', id: tableId),
          operations: const <String>[ReadPermissionOperations.previewRead],
        ),
      ];
      context.checkActive();
      final resolved = await authorityResolver.authorizeAndResolve(
        session: session,
        generation: generation,
        databaseId: databaseId,
        tableIds: <String>[tableId],
        scopes: scopes,
        context: context,
      );
      context.checkActive();
      if (resolved is! EngineSuccess<CurrentQueryAuthority>) {
        return _denied('preview.authority_unavailable');
      }
      final authority = resolved.value;
      final schema = authority.schema;
      if (authority.session.value != session.value ||
          authority.generation != generation ||
          schema.sourceId != sourceId ||
          schema.databaseId != databaseId ||
          schema.schemaVersion != 2 ||
          schema.fingerprint != projection.schemaFingerprint ||
          schema.visibility == SchemaVisibility.unknown ||
          schema.nextCursor != null ||
          schema.tables.length != 1 ||
          schema.tables.single.id != tableId ||
          schema.tables.single.objectKind != SchemaObjectKind.table) {
        return _denied('preview.schema_unavailable');
      }
      final table = schema.tables.single;
      final tableColumns = <String, SchemaColumn>{
        for (final column in table.columns) column.id: column,
      };
      if (tableColumns.length != table.columns.length ||
          projection.columns.any((id) => !tableColumns.containsKey(id))) {
        return _denied('preview.projection_invalid');
      }
      final budget = context.budget;
      if (budget != null &&
          (budget.maxRows < 1 || pageLimit > budget.maxRows)) {
        return _denied('preview.budget_exceeded');
      }

      final canonicalPlan = QueryPlan(
        sourceScopes: <String>[sourceId],
        ast: RelationalQueryAst(
          schemaVersion: 2,
          fields: <String, Object?>{
            'op': 'project',
            'input': <String, Object?>{'op': 'scan', 'tableId': tableId},
            'columns': List<String>.unmodifiable(projection.columns),
          },
        ),
        parameterValues: const <QueryParameter>[],
        projection: projection.columns,
        filters: const <QueryPredicate>[],
        aggregates: const <QueryAggregate>[],
        order: const <QuerySort>[],
        limit: pageLimit,
        securityScope: SecurityScope(
          principalId: principalId,
          roleId: context.roleId,
        ),
        revision: context.modelRevision!,
      );
      context.checkActive();
      final issued = await issuePreview(
        canonicalPlan: canonicalPlan,
        session: session,
        generation: generation,
        databaseId: databaseId,
        tableId: tableId,
        projection: List<String>.unmodifiable(projection.columns),
        page: page,
        authority: authority,
        context: context,
      );
      context.checkActive();
      return issued;
    } on Object {
      return _denied('preview.authority_unavailable');
    }
  }

  EngineResult<AuthorizedPlan> _denied(String code) =>
      EngineResult<AuthorizedPlan>.failure(
        EngineFailure(
          code: code,
          message: 'Catalog preview authorization is unavailable.',
        ),
      );
}
