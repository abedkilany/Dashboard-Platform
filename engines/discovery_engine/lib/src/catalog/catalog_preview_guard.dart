import 'package:dashboard_contracts/dashboard_contracts.dart';

import 'catalog_access_guard.dart';
import 'catalog_discovery_service.dart';

/// Validates requested preview scope and binds it to a current catalog grant.
final class CatalogPreviewGuard {
  const CatalogPreviewGuard({
    required CatalogAccessGuard access,
    required ResolveCurrentCatalogSchema? resolveCurrentSchema,
  }) : _access = access,
       _resolveCurrentSchema = resolveCurrentSchema;

  final CatalogAccessGuard _access;
  final ResolveCurrentCatalogSchema? _resolveCurrentSchema;

  EngineResult<T>? validateRequest<T>({
    required String profileId,
    required SourceGenerationStamp generation,
    required DatabaseId databaseId,
    required TableId tableId,
    required Projection projection,
    required PageRequest page,
    required OperationContext context,
  }) {
    final invalid = _access.validateRequest<T>(
      profileId,
      generation,
      page.limit,
      page.cursor,
      context,
    );
    if (invalid != null) return invalid;
    if (databaseId.isEmpty ||
        tableId.isEmpty ||
        projection.schemaVersion != 2 ||
        projection.columns.isEmpty ||
        projection.columns.length > 256 ||
        projection.columns.toSet().length != projection.columns.length ||
        projection.schemaFingerprint.isEmpty ||
        page.limit > CatalogAccessGuard.maxPreviewRows ||
        context.modelRevision == null ||
        context.principalId == null ||
        context.principalId!.isEmpty) {
      return _access.rejected<T>('preview.request.invalid');
    }
    return null;
  }

  Future<SchemaSnapshot?> resolveSelectedTable({
    required SourceGenerationStamp generation,
    required SessionRef session,
    required DatabaseId databaseId,
    required TableId tableId,
    required Projection projection,
    required OperationContext context,
  }) async {
    final resolve = _resolveCurrentSchema;
    if (resolve == null) return null;
    context.checkActive();
    final response = await resolve(
      session,
      generation,
      databaseId,
      <TableId>[tableId],
      context,
    );
    if (response is! EngineSuccess<SchemaSnapshot>) return null;
    final schema = response.value;
    if (generation.sourceId == null ||
        !_access.validSchema(schema, generation.sourceId!, databaseId, 1)) {
      return null;
    }
    final matching = schema.tables.where((table) => table.id == tableId);
    if (matching.length != 1 ||
        matching.single.objectKind == SchemaObjectKind.unknown ||
        !_access.projectionMatchesSchema(
          schema,
          generation.sourceId!,
          databaseId,
          tableId,
          projection,
        )) {
      return null;
    }
    return schema;
  }

  Future<String?> grantRevision(
    SessionRef session,
    SourceGenerationStamp generation,
    SecurityResource resource,
    String operation,
    OperationContext context,
  ) =>
      _access.authorizedRevision(
        session,
        generation,
        resource,
        operation,
        context,
      );

  Future<(String, String, String)?> readPreviewGrants({
    required SessionRef session,
    required SourceGenerationStamp generation,
    required DatabaseId databaseId,
    required TableId tableId,
    required OperationContext context,
  }) async {
    if (generation.sourceId == null || generation.sourceId!.isEmpty) {
      return null;
    }
    final source = await grantRevision(
      session,
      generation,
      SecurityResource(kind: 'source', id: generation.sourceId!),
      'catalog.read',
      context,
    );
    final database = await grantRevision(
      session,
      generation,
      SecurityResource(kind: 'database', id: databaseId),
      'catalog.read',
      context,
    );
    final table = await grantRevision(
      session,
      generation,
      SecurityResource(kind: 'table', id: tableId),
      'preview.read',
      context,
    );
    if (source == null || database == null || table == null) return null;
    return (source, database, table);
  }

  Future<bool> currentBindings({
    required SessionRef session,
    required SourceGenerationStamp generation,
    required String profileId,
    required DatabaseId databaseId,
    required TableId tableId,
    required String sourceGrant,
    required String catalogGrant,
    required String previewGrant,
    required OperationContext context,
  }) async {
    if (!await _access.currentGenerationMatches(
      profileId,
      generation,
      session,
      context,
    )) {
      return false;
    }
    final current = await readPreviewGrants(
      session: session,
      generation: generation,
      databaseId: databaseId,
      tableId: tableId,
      context: context,
    );
    return current != null &&
        current.$1 == sourceGrant &&
        current.$2 == catalogGrant &&
        current.$3 == previewGrant;
  }

  bool validBatch(QueryBatch batch, Projection projection, int limit) =>
      _access.validBatch(batch, projection, limit);

  bool sameGeneration(
    SourceGenerationStamp left,
    SourceGenerationStamp right,
  ) =>
      left.projectId == right.projectId &&
      left.profileId == right.profileId &&
      left.incarnationId == right.incarnationId &&
      left.profileRevision == right.profileRevision &&
      left.sourceId == right.sourceId;

  bool sameOrder(List<String> left, List<String> right) {
    if (left.length != right.length) return false;
    for (var index = 0; index < left.length; index++) {
      if (left[index] != right[index]) return false;
    }
    return true;
  }
}
