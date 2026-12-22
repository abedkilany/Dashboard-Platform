import 'package:dashboard_contracts/dashboard_contracts.dart';

import 'catalog_preview_guard.dart';

/// Revalidates a D03 registered ref at the preview render boundary.
final class CatalogPreviewResultHandoff {
  CatalogPreviewResultHandoff({
    required CatalogPreviewGuard guard,
    required ErrorAwareQueryResultsPort queryResults,
  }) : _guard = guard,
       _queryResults = queryResults;

  final CatalogPreviewGuard _guard;
  final ErrorAwareQueryResultsPort _queryResults;
  final Map<String, List<QueryResultOwnershipRef>> _ownerships =
      <String, List<QueryResultOwnershipRef>>{};

  Future<ResultPageLease?> resolveAndValidate({
    required QueryResultRef ref,
    required SessionRef session,
    required SourceGenerationStamp generation,
    required String profileId,
    required DatabaseId databaseId,
    required TableId tableId,
    required Projection projection,
    required PageRequest page,
    required String? requestedCursor,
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
      final resolution = await _queryResults.resolveCurrentResultPage(
        ref,
        context,
      );
      if (resolution is! EngineSuccess<ResultPageLease>) return null;
      final lease = resolution.value;
      final batch = lease.page.maskedBatchForErrorAwareProcessing;
      final orderedColumns = batch.columns
          .map((column) => column.id)
          .toList(growable: false);
      final source = lease.schemas.length == 1 ? lease.schemas.single : null;
      final sameSource =
          source != null &&
          source.session.value == session.value &&
          source.databaseId == databaseId &&
          _guard.sameGeneration(source.generation, generation) &&
          source.schemaRevision == schemaRevision &&
          source.schemaFingerprint == projection.schemaFingerprint &&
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
      final valid =
          lease.ref.value == ref.value &&
          lease.intent == ResultReadIntent.preview &&
          lease.queryPlanIdentity != null &&
          lease.queryPlanIdentity!.schemaFingerprint ==
              projection.schemaFingerprint &&
          lease.requestId == context.requestId &&
          lease.requestedCursor == requestedCursor &&
          lease.projectId == context.projectId &&
          lease.principalId == context.principalId &&
          lease.roleId == context.roleId &&
          lease.modelRevision == context.modelRevision &&
          lease.page.issues.isEmpty &&
          lease.parentResults.isEmpty &&
          lease.expiresAt.isAfter(DateTime.now().toUtc()) &&
          !lease.expiresAt.isAfter(context.deadlineUtc) &&
          sameSource &&
          lease.authorizedColumnIds.length == expectedColumns.length &&
          lease.authorizedColumnIds.containsAll(expectedColumns) &&
          orderedColumns.length == projection.columns.length &&
          _guard.sameOrder(orderedColumns, projection.columns) &&
          batch.rows.length <= maximumRows &&
          lease.page.measuredBytes <= maximumBytes &&
          _guard.validBatch(batch, projection, maximumRows);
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
      final finalValidation = await _queryResults.revalidateResult(
        ref,
        context,
      );
      if (finalValidation is! EngineSuccess<void>) return null;
      if (!_ownerships.containsKey(ref.value)) {
        final retained = await _queryResults.retainResultOwnership(
          ref,
          context,
        );
        if (retained is! EngineSuccess<QueryResultOwnershipRef>) return null;
        _ownerships[ref.value] = <QueryResultOwnershipRef>[retained.value];
      }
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
      yield revocation;
    }
  }

  Future<EngineResult<void>> release(
    QueryResultRef ref,
    OperationContext context,
  ) async {
    final ownerships = _ownerships.remove(ref.value);
    if (ownerships == null) return const EngineResult<void>.success(null);
    EngineResult<void> result = const EngineResult<void>.success(null);
    for (final ownership in ownerships) {
      final released = await _queryResults.releaseResultOwnership(
        ownership,
        context,
      );
      if (released is EngineFailed<void>) result = released;
    }
    return result;
  }
}
