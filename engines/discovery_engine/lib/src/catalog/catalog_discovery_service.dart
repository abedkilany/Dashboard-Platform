import 'package:dashboard_contracts/dashboard_contracts.dart';

import 'catalog_access_guard.dart';
import 'catalog_current_schema_resolver.dart';
import 'catalog_cursor_registry.dart';

/// Structurally compatible D02 catalog binding for the D03 query-schema seam.
typedef ResolveCurrentCatalogSchema =
    Future<EngineResult<SchemaSnapshot>> Function(
      SessionRef session,
      SourceGenerationStamp generation,
      DatabaseId databaseId,
      List<TableId> tableIds,
      OperationContext context,
    );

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
  static final CatalogCursorRegistry _cursors = CatalogCursorRegistry();

  Future<EngineResult<Page<CatalogDatabase>>> listDatabases({
    required String profileId,
    required SourceGenerationStamp generation,
    required SessionRef session,
    required PageRequest page,
    required OperationContext context,
  }) async {
    final invalid = _access.validateRequest<Page<CatalogDatabase>>(
      profileId,
      generation,
      page.limit,
      page.cursor,
      context,
      maximumPageSize: CatalogAccessGuard.maxCatalogPageSize,
    );
    if (invalid != null) return invalid;
    if (!await _access.currentGenerationMatches(
      profileId,
      generation,
      session,
      context,
    )) {
      return _access.rejected<Page<CatalogDatabase>>('catalog.source.stale');
    }
    final resource = SecurityResource(kind: 'source', id: generation.sourceId!);
    final before = await _access.authorizedRevision(
      session,
      generation,
      resource,
      'catalog.read',
      context,
    );
    if (before == null) {
      return _access.rejected<Page<CatalogDatabase>>(
        'catalog.authorization.unknown',
      );
    }
    if (!await _access.currentGenerationMatches(
      profileId,
      generation,
      session,
      context,
    )) {
      return _access.rejected<Page<CatalogDatabase>>('catalog.source.stale');
    }
    final cursorBinding = CatalogCursorBinding(
      session: session,
      projectId: generation.projectId,
      principalId: context.principalId ?? '',
      roleId: context.roleId,
      generation: generation,
      resources: <SecurityResource>[resource],
      operation: 'listDatabases',
      purpose: 'catalog.read',
      pageLimit: page.limit,
      grantRevisions: <String>[before],
    );
    final cursor = _cursors.resolve(page.cursor, binding: cursorBinding);
    if (page.cursor != null && cursor == null) {
      return _access.rejected<Page<CatalogDatabase>>('catalog.cursor.stale');
    }
    try {
      final result = await _connector.listDatabases(
        session,
        PageRequest(limit: page.limit, cursor: cursor?.providerCursor),
        context,
      );
      if (result is EngineFailed<Page<CatalogDatabase>>) {
        return _access.rejected<Page<CatalogDatabase>>(
          'catalog.provider.failed',
        );
      }
      final current = await _access.currentGenerationMatches(
        profileId,
        generation,
        session,
        context,
      );
      final after = await _access.authorizedRevision(
        session,
        generation,
        resource,
        'catalog.read',
        context,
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
                  value.nextCursor == cursor?.providerCursor)) ||
          value.items.any((item) => item.sourceId != generation.sourceId) ||
          value.items.map((item) => item.id).toSet().length !=
              value.items.length) {
        return _access.rejected<Page<CatalogDatabase>>(
          'catalog.response.invalid',
        );
      }
      final nextCursor = value.nextCursor == null
          ? null
          : _cursors.issue(
              providerCursor: value.nextCursor!,
              binding: cursorBinding,
            );
      return EngineResult<Page<CatalogDatabase>>.success(
        Page<CatalogDatabase>(items: value.items, nextCursor: nextCursor),
      );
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
      profileId,
      generation,
      page.limit,
      page.cursor,
      context,
      maximumPageSize: CatalogAccessGuard.maxCatalogPageSize,
    );
    if (invalid != null) return invalid;
    if (databaseId.isEmpty) {
      return _access.rejected<SchemaSnapshot>('catalog.request.invalid');
    }
    if (!await _access.currentGenerationMatches(
      profileId,
      generation,
      session,
      context,
    )) {
      return _access.rejected<SchemaSnapshot>('catalog.source.stale');
    }
    final sourceResource = SecurityResource(
      kind: 'source',
      id: generation.sourceId!,
    );
    final databaseResource = SecurityResource(kind: 'database', id: databaseId);
    final sourceBefore = await _access.authorizedRevision(
      session,
      generation,
      sourceResource,
      'catalog.read',
      context,
    );
    final databaseBefore = await _access.authorizedRevision(
      session,
      generation,
      databaseResource,
      'catalog.read',
      context,
    );
    if (sourceBefore == null || databaseBefore == null) {
      return _access.rejected<SchemaSnapshot>('catalog.authorization.unknown');
    }
    if (!await _access.currentGenerationMatches(
      profileId,
      generation,
      session,
      context,
    )) {
      return _access.rejected<SchemaSnapshot>('catalog.source.stale');
    }
    final cursorBinding = CatalogCursorBinding(
      session: session,
      projectId: generation.projectId,
      principalId: context.principalId ?? '',
      roleId: context.roleId,
      generation: generation,
      resources: <SecurityResource>[sourceResource, databaseResource],
      operation: 'schema',
      purpose: 'catalog.read',
      pageLimit: page.limit,
      grantRevisions: <String>[sourceBefore, databaseBefore],
    );
    final cursor = _cursors.resolve(page.cursor, binding: cursorBinding);
    if (page.cursor != null && cursor == null) {
      return _access.rejected<SchemaSnapshot>('catalog.cursor.stale');
    }
    try {
      final result = await _connector.schema(
        session,
        databaseId,
        PageRequest(limit: page.limit, cursor: cursor?.providerCursor),
        context,
      );
      if (result is EngineFailed<SchemaSnapshot>) {
        return _access.rejected<SchemaSnapshot>('catalog.provider.failed');
      }
      final current = await _access.currentGenerationMatches(
        profileId,
        generation,
        session,
        context,
      );
      final sourceAfter = await _access.authorizedRevision(
        session,
        generation,
        sourceResource,
        'catalog.read',
        context,
      );
      final databaseAfter = await _access.authorizedRevision(
        session,
        generation,
        databaseResource,
        'catalog.read',
        context,
      );
      if (!current ||
          sourceAfter != sourceBefore ||
          databaseAfter != databaseBefore) {
        return _access.rejected<SchemaSnapshot>('catalog.source.stale');
      }
      final value = (result as EngineSuccess<SchemaSnapshot>).value;
      if ((cursor != null &&
              (value.fingerprint != cursor.fingerprint ||
                  value.revision != cursor.schemaRevision ||
                  value.nextCursor == cursor.providerCursor)) ||
          !_access.validSchema(
            value,
            generation.sourceId!,
            databaseId,
            page.limit,
          ) ||
          (value.nextCursor != null &&
              value.nextCursor == cursor?.providerCursor)) {
        return _access.rejected<SchemaSnapshot>('catalog.response.invalid');
      }
      final nextCursor = value.nextCursor == null
          ? null
          : _cursors.issue(
              providerCursor: value.nextCursor!,
              binding: cursorBinding,
              fingerprint: value.fingerprint,
              schemaRevision: value.revision,
            );
      return EngineResult<SchemaSnapshot>.success(
        SchemaSnapshot(
          sourceId: value.sourceId,
          databaseId: value.databaseId,
          tables: value.tables,
          columns: value.columns,
          keys: value.keys,
          revision: value.revision,
          fingerprint: value.fingerprint,
          schemaVersion: value.schemaVersion,
          visibility: value.visibility,
          nextCursor: nextCursor,
        ),
      );
    } on OperationCancelled {
      return _access.rejected<SchemaSnapshot>('operation.cancelled');
    } on OperationDeadlineExceeded {
      return _access.rejected<SchemaSnapshot>('operation.deadline');
    } catch (_) {
      return _access.rejected<SchemaSnapshot>('catalog.provider.failed');
    }
  }

  /// Resolves only requested table identities through the bounded page reader.
  Future<EngineResult<SchemaSnapshot>> resolveCurrentQuerySchema(
    SessionRef session,
    SourceGenerationStamp generation,
    DatabaseId databaseId,
    List<TableId> tableIds,
    OperationContext context,
  ) => CatalogCurrentSchemaResolver(
    access: _access,
    readPage: schema,
  ).resolve(session, generation, databaseId, tableIds, context);
}
