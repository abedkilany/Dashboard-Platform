import 'dart:async';

import 'package:dashboard_contracts/dashboard_contracts.dart';

import 'catalog_access_guard.dart';

/// Executes only the existing typed preview port and rechecks each handoff.
/// D03's authorized query binding and W3's operation names remain integration
/// prerequisites; this class does not construct SQL or query grammar.
final class CatalogPreviewService {
  const CatalogPreviewService({
    required ConnectorPort connector,
    required DiscoveryPort discovery,
    required CatalogAccessGuard access,
  }) : _connector = connector,
       _discovery = discovery,
       _access = access;

  final ConnectorPort _connector;
  final DiscoveryPort _discovery;
  final CatalogAccessGuard _access;
  static const _maximumPreviewBytes = 1_048_576;

  Stream<EngineResult<QueryBatch>> preview({
    required String profileId,
    required SourceGenerationStamp generation,
    required SessionRef session,
    required DatabaseId databaseId,
    required TableId tableId,
    required Projection projection,
    required PageRequest page,
    required OperationContext context,
  }) async* {
    final invalid = _access.validateRequest<QueryBatch>(
      profileId, generation, page.limit, page.cursor, context,
    );
    if (invalid != null) {
      yield invalid;
      return;
    }
    if (!await _access.currentGenerationMatches(
      profileId, generation, session, context,
    )) {
      yield _access.rejected<QueryBatch>('preview.source.stale');
      return;
    }
    if (databaseId.isEmpty ||
        tableId.isEmpty ||
        projection.columns.isEmpty ||
        projection.columns.length > 256 ||
        projection.columns.toSet().length != projection.columns.length ||
        projection.schemaFingerprint.isEmpty ||
        page.limit > CatalogAccessGuard.maxPreviewRows) {
      yield _access.rejected<QueryBatch>('preview.request.invalid');
      return;
    }
    final databaseResource = SecurityResource(kind: 'database', id: databaseId);
    final catalogBefore = await _access.authorizedRevision(
      session, databaseResource, 'catalog.read', context,
    );
    if (catalogBefore == null) {
      yield _access.rejected<QueryBatch>('preview.catalog.authorization.unknown');
      return;
    }
    if (!await _access.currentGenerationMatches(
      profileId, generation, session, context,
    )) {
      yield _access.rejected<QueryBatch>('preview.source.stale');
      return;
    }
    final initialSchema = await _connector.schema(
      session,
      databaseId,
      const PageRequest(limit: CatalogAccessGuard.maxCatalogPageSize),
      context,
    );
    if (initialSchema is! EngineSuccess<SchemaSnapshot> ||
        !_access.projectionMatchesSchema(
          initialSchema.value,
          generation.sourceId!,
          databaseId,
          tableId,
          projection,
        )) {
      yield _access.rejected<QueryBatch>('preview.schema.stale');
      return;
    }
    final currentAfterSchema = await _access.currentGenerationMatches(
      profileId, generation, session, context,
    );
    final catalogAfter = await _access.authorizedRevision(
      session, databaseResource, 'catalog.read', context,
    );
    if (!currentAfterSchema || catalogAfter != catalogBefore) {
      yield _access.rejected<QueryBatch>('preview.schema.stale');
      return;
    }
    final resource = SecurityResource(kind: 'table', id: tableId);
    final previewBefore = await _access.authorizedRevision(
      session, resource, 'preview.read', context,
    );
    if (previewBefore == null) {
      yield _access.rejected<QueryBatch>('preview.authorization.unknown');
      return;
    }
    if (!await _access.currentGenerationMatches(
      profileId, generation, session, context,
    )) {
      yield _access.rejected<QueryBatch>('preview.source.stale');
      return;
    }
    final iterator = StreamIterator<EngineResult<QueryBatch>>(
      _discovery.preview(tableId, projection, page, context),
    );
    var deliveredRows = 0;
    var deliveredBytes = 0;
    void cancel() => unawaited(iterator.cancel());
    context.cancellation.addListener(cancel);
    try {
      while (await iterator.moveNext()) {
        context.checkActive();
        if (!await _access.currentGenerationMatches(
          profileId, generation, session, context,
        )) {
          yield _access.rejected<QueryBatch>('preview.source.stale');
          return;
        }
        final schemaResult = await _connector.schema(
          session,
          databaseId,
          const PageRequest(limit: CatalogAccessGuard.maxCatalogPageSize),
          context,
        );
        final schemaCurrent = schemaResult is EngineSuccess<SchemaSnapshot> &&
            _access.projectionMatchesSchema(
              schemaResult.value,
              generation.sourceId!,
              databaseId,
              tableId,
              projection,
            );
        final catalogRevision = await _access.authorizedRevision(
          session, databaseResource, 'catalog.read', context,
        );
        final previewRevision = await _access.authorizedRevision(
          session, resource, 'preview.read', context,
        );
        final currentAfterIo = await _access.currentGenerationMatches(
          profileId, generation, session, context,
        );
        if (!currentAfterIo ||
            !schemaCurrent ||
            catalogRevision != catalogBefore ||
            previewRevision != previewBefore) {
          yield _access.rejected<QueryBatch>('preview.source.stale');
          return;
        }
        final result = iterator.current;
        if (result is EngineFailed<QueryBatch>) {
          yield _access.rejected<QueryBatch>('preview.provider.failed');
          return;
        }
        final batch = (result as EngineSuccess<QueryBatch>).value;
        final batchBytes = _access.estimatedBytes(batch);
        final maximumBytes = context.budget?.maxBytes ?? _maximumPreviewBytes;
        if (!_access.validBatch(batch, projection, page.limit) ||
            batch.rows.length > page.limit - deliveredRows ||
            batchBytes > maximumBytes - deliveredBytes) {
          yield _access.rejected<QueryBatch>('preview.response.invalid');
          return;
        }
        deliveredRows += batch.rows.length;
        deliveredBytes += batchBytes;
        yield EngineResult<QueryBatch>.success(batch);
      }
    } on OperationCancelled {
      yield _access.rejected<QueryBatch>('operation.cancelled');
    } on OperationDeadlineExceeded {
      yield _access.rejected<QueryBatch>('operation.deadline');
    } catch (_) {
      yield _access.rejected<QueryBatch>('preview.provider.failed');
    } finally {
      context.cancellation.removeListener(cancel);
      await iterator.cancel();
    }
  }
}
