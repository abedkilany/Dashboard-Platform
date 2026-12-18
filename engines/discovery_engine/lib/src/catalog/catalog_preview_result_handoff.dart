import 'package:dashboard_contracts/dashboard_contracts.dart';

import 'catalog_preview_guard.dart';

/// Revalidates a D03 registered ref at the preview render boundary.
final class CatalogPreviewResultHandoff {
  const CatalogPreviewResultHandoff({
    required CatalogPreviewGuard guard,
    required AuthorizedQueryResultsPort queryResults,
  }) : _guard = guard,
       _queryResults = queryResults;

  final CatalogPreviewGuard _guard;
  final AuthorizedQueryResultsPort _queryResults;

  Future<QueryResultLease?> resolveAndValidate({
    required QueryResultRef ref,
    required SessionRef session,
    required SourceGenerationStamp generation,
    required String profileId,
    required DatabaseId databaseId,
    required TableId tableId,
    required Projection projection,
    required PageRequest page,
    required int schemaRevision,
    required String sourceGrant,
    required String catalogGrant,
    required String previewGrant,
    required OperationContext context,
  }) async {
    try {
      context.checkActive();
      final validation = await _queryResults.revalidateResult(ref, context);
      if (validation is! EngineSuccess<void>) return null;
      final resolution = await _queryResults.resolveCurrentResult(ref, context);
      if (resolution is! EngineSuccess<QueryResultLease>) return null;
      final lease = resolution.value;
      final orderedColumns = lease.batch.columns
          .map((column) => column.id)
          .toList(growable: false);
      final source = lease.sources.length == 1 ? lease.sources.single : null;
      final sameSource = source != null &&
          _guard.sameGeneration(source.generation, generation) &&
          source.schemaRevision == schemaRevision &&
          _guard.sameGeneration(source.privacy.generation, generation);
      final expectedColumns = projection.columns.toSet();
      final maximumRows = context.budget == null
          ? page.limit
          : (page.limit < context.budget!.maxRows
                ? page.limit
                : context.budget!.maxRows);
      final maximumBytes = context.budget == null
          ? 2 * 1024 * 1024
          : (context.budget!.maxBytes < 2 * 1024 * 1024
                ? context.budget!.maxBytes
                : 2 * 1024 * 1024);
      final valid = lease.ref.value == ref.value &&
          lease.projectId == context.projectId &&
          lease.principalId == context.principalId &&
          lease.roleId == context.roleId &&
          lease.modelRevision == context.modelRevision &&
          lease.expiresAt.isAfter(DateTime.now().toUtc()) &&
          sameSource &&
          lease.authorizedColumnIds.length == expectedColumns.length &&
          lease.authorizedColumnIds.containsAll(expectedColumns) &&
          orderedColumns.length == projection.columns.length &&
          _guard.sameOrder(orderedColumns, projection.columns) &&
          lease.batch.rows.length <= maximumRows &&
          lease.measuredBytes <= maximumBytes &&
          _guard.validBatch(lease.batch, projection, maximumRows);
      final currentSchema = valid
          ? await _guard.resolveSelectedTable(
              generation: generation,
              session: session,
              databaseId: databaseId,
              tableId: tableId,
              projection: projection,
              context: context,
            )
          : null;
      if (!valid ||
          currentSchema == null ||
          currentSchema.revision != schemaRevision ||
          currentSchema.fingerprint != projection.schemaFingerprint ||
          !await _guard.currentBindings(
            session: session,
            generation: generation,
            profileId: profileId,
            databaseId: databaseId,
            tableId: tableId,
            sourceGrant: sourceGrant,
            catalogGrant: catalogGrant,
            previewGrant: previewGrant,
            context: context,
          )) {
        return null;
      }
      final finalValidation = await _queryResults.revalidateResult(ref, context);
      if (finalValidation is! EngineSuccess<void>) return null;
      return lease;
    } catch (_) {
      return null;
    }
  }

  Stream<QueryResultRevocation> watchRevocations(
    QueryResultRef ref,
    OperationContext context,
  ) async* {
    await for (final revocation in _queryResults.watchRevocations(context)) {
      if (revocation.ref.value != ref.value) continue;
      if (revocation.reason != QueryResultRevocationReason.released) {
        await _queryResults.releaseResult(ref, context);
      }
      yield revocation;
    }
  }

  Future<EngineResult<void>> release(
    QueryResultRef ref,
    OperationContext context,
  ) =>
      _queryResults.releaseResult(ref, context);
}
