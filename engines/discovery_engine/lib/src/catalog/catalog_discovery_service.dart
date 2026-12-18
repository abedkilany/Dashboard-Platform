import 'package:dashboard_contracts/dashboard_contracts.dart';

import 'catalog_access_guard.dart';

/// Bounds database and schema pages before handing them to a consumer.
/// Permission operation names remain W2 proposals pending architect/W3 freeze.
final class CatalogDiscoveryService {
  const CatalogDiscoveryService({
    required ConnectorPort connector,
    required CatalogAccessGuard access,
  }) : _connector = connector,
       _access = access;

  final ConnectorPort _connector;
  final CatalogAccessGuard _access;

  Future<EngineResult<Page<CatalogDatabase>>> listDatabases({
    required String profileId,
    required SourceGenerationStamp generation,
    required SessionRef session,
    required PageRequest page,
    required OperationContext context,
  }) async {
    final invalid = _access.validateRequest<Page<CatalogDatabase>>(
      profileId, generation, page.limit, page.cursor, context,
    );
    if (invalid != null) return invalid;
    if (!await _access.currentGenerationMatches(
      profileId, generation, session, context,
    )) {
      return _access.rejected<Page<CatalogDatabase>>('catalog.source.stale');
    }
    final resource = SecurityResource(kind: 'source', id: generation.sourceId!);
    final before = await _access.authorizedRevision(
      session, generation, resource, 'catalog.read', context,
    );
    if (before == null) {
      return _access.rejected<Page<CatalogDatabase>>(
        'catalog.authorization.unknown',
      );
    }
    if (!await _access.currentGenerationMatches(
      profileId, generation, session, context,
    )) {
      return _access.rejected<Page<CatalogDatabase>>('catalog.source.stale');
    }
    try {
      final result = await _connector.listDatabases(session, page, context);
      if (result is EngineFailed<Page<CatalogDatabase>>) {
        return _access.rejected<Page<CatalogDatabase>>('catalog.provider.failed');
      }
      final current = await _access.currentGenerationMatches(
        profileId, generation, session, context,
      );
      final after = await _access.authorizedRevision(
        session, generation, resource, 'catalog.read', context,
      );
      if (!current || after != before) {
        return _access.rejected<Page<CatalogDatabase>>('catalog.source.stale');
      }
      final value = (result as EngineSuccess<Page<CatalogDatabase>>).value;
      if (value.items.length > page.limit ||
          (value.nextCursor != null &&
              (value.nextCursor!.isEmpty ||
                  value.nextCursor!.length > 2048 ||
                  value.nextCursor!.contains('\u0000') ||
                  value.nextCursor == page.cursor)) ||
          value.items.any((item) => item.sourceId != generation.sourceId) ||
          value.items.map((item) => item.id).toSet().length != value.items.length) {
        return _access.rejected<Page<CatalogDatabase>>('catalog.response.invalid');
      }
      return EngineResult<Page<CatalogDatabase>>.success(value);
    } on OperationCancelled {
      return _access.rejected<Page<CatalogDatabase>>('operation.cancelled');
    } on OperationDeadlineExceeded {
      return _access.rejected<Page<CatalogDatabase>>('operation.deadline');
    } catch (_) {
      return _access.rejected<Page<CatalogDatabase>>('catalog.provider.failed');
    }
  }

  Future<EngineResult<SchemaSnapshot>> schema({
    required String profileId,
    required SourceGenerationStamp generation,
    required SessionRef session,
    required DatabaseId databaseId,
    required PageRequest page,
    required OperationContext context,
  }) async {
    final invalid = _access.validateRequest<SchemaSnapshot>(
      profileId, generation, page.limit, page.cursor, context,
    );
    if (invalid != null) return invalid;
    if (databaseId.isEmpty) {
      return _access.rejected<SchemaSnapshot>('catalog.request.invalid');
    }
    if (!await _access.currentGenerationMatches(
      profileId, generation, session, context,
    )) {
      return _access.rejected<SchemaSnapshot>('catalog.source.stale');
    }
    final resource = SecurityResource(kind: 'database', id: databaseId);
    final before = await _access.authorizedRevision(
      session, generation, resource, 'catalog.read', context,
    );
    if (before == null) {
      return _access.rejected<SchemaSnapshot>('catalog.authorization.unknown');
    }
    if (!await _access.currentGenerationMatches(
      profileId, generation, session, context,
    )) {
      return _access.rejected<SchemaSnapshot>('catalog.source.stale');
    }
    try {
      final result = await _connector.schema(session, databaseId, page, context);
      if (result is EngineFailed<SchemaSnapshot>) {
        return _access.rejected<SchemaSnapshot>('catalog.provider.failed');
      }
      final current = await _access.currentGenerationMatches(
        profileId, generation, session, context,
      );
      final after = await _access.authorizedRevision(
        session, generation, resource, 'catalog.read', context,
      );
      if (!current || after != before) {
        return _access.rejected<SchemaSnapshot>('catalog.source.stale');
      }
      final value = (result as EngineSuccess<SchemaSnapshot>).value;
      if (!_access.validSchema(
        value, generation.sourceId!, databaseId, page.limit,
      ) ||
          (value.nextCursor != null && value.nextCursor == page.cursor)) {
        return _access.rejected<SchemaSnapshot>('catalog.response.invalid');
      }
      return EngineResult<SchemaSnapshot>.success(value);
    } on OperationCancelled {
      return _access.rejected<SchemaSnapshot>('operation.cancelled');
    } on OperationDeadlineExceeded {
      return _access.rejected<SchemaSnapshot>('operation.deadline');
    } catch (_) {
      return _access.rejected<SchemaSnapshot>('catalog.provider.failed');
    }
  }
}
