import 'package:dashboard_contracts/dashboard_contracts.dart';

import 'catalog_access_guard.dart';

/// Production preview remains fail-closed until D03 publishes the approved
/// bound preview-plan handoff to its authorized query-result registry.
///
/// The legacy DiscoveryPort.preview(table, projection, ...) path accepts a
/// caller-selected table and returns raw batches; it cannot prove the exact
/// query.read/preview.read scope or resolve a current D03 QueryResultRef. Do
/// not re-enable it or substitute a caller-created authorization DTO.
final class CatalogPreviewService {
  const CatalogPreviewService({required CatalogAccessGuard access})
    : _access = access;

  final CatalogAccessGuard _access;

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
      profileId,
      generation,
      page.limit,
      page.cursor,
      context,
    );
    if (invalid != null) {
      yield invalid;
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

    yield _access.rejected<QueryBatch>('preview.authority.unavailable');
  }
}
