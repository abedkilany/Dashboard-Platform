import 'package:dashboard_contracts/dashboard_contracts.dart';

import 'catalog_access_guard.dart';

typedef CatalogSchemaPageReader = Future<EngineResult<SchemaSnapshot>>
    Function({
      required String profileId,
      required SourceGenerationStamp generation,
      required SessionRef session,
      required DatabaseId databaseId,
      required PageRequest page,
      required OperationContext context,
    });

/// Resolves a bounded selected-table subset from a stable single-database
/// schema snapshot under current catalog grants.
final class CatalogCurrentSchemaResolver {
  const CatalogCurrentSchemaResolver({
    required CatalogAccessGuard access,
    required CatalogSchemaPageReader readPage,
  }) : _access = access,
       _readPage = readPage;

  final CatalogAccessGuard _access;
  final CatalogSchemaPageReader _readPage;

  Future<EngineResult<SchemaSnapshot>> resolve(
    SessionRef session,
    SourceGenerationStamp generation,
    DatabaseId databaseId,
    List<TableId> tableIds,
    OperationContext context,
  ) async {
    try {
      context.checkActive();
      final requested = List<TableId>.unmodifiable(tableIds);
      if (requested.isEmpty ||
          requested.length > 256 ||
          requested.any((id) => id.isEmpty) ||
          requested.toSet().length != requested.length ||
          databaseId.isEmpty ||
          generation.profileId.isEmpty ||
          generation.sourceId == null ||
          generation.sourceId!.isEmpty) {
        return _access.rejected<SchemaSnapshot>('catalog.request.invalid');
      }

      final sourceResource = SecurityResource(
        kind: 'source',
        id: generation.sourceId!,
      );
      final databaseResource = SecurityResource(
        kind: 'database',
        id: databaseId,
      );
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
        return _access.rejected<SchemaSnapshot>(
          'catalog.authorization.unknown',
        );
      }

      final found = <TableId, SchemaTable>{};
      final foundKeys = <SchemaKey>[];
      final seenCursors = <String>{};
      String? cursor;
      String? fingerprint;
      int? revision;
      var exhausted = false;
      const maximumPages = 20;
      for (var index = 0; index < maximumPages; index++) {
        context.checkActive();
        final result = await _readPage(
          profileId: generation.profileId,
          generation: generation,
          session: session,
          databaseId: databaseId,
          page: PageRequest(
            limit: CatalogAccessGuard.maxCatalogPageSize,
            cursor: cursor,
          ),
          context: context,
        );
        if (result is! EngineSuccess<SchemaSnapshot>) {
          return _access.rejected<SchemaSnapshot>('catalog.provider.failed');
        }
        final snapshot = result.value;
        if (fingerprint == null) {
          fingerprint = snapshot.fingerprint;
          revision = snapshot.revision;
        } else if (snapshot.fingerprint != fingerprint ||
            snapshot.revision != revision) {
          return _access.rejected<SchemaSnapshot>('catalog.source.stale');
        }

        for (final table in snapshot.tables) {
          if (!requested.contains(table.id)) continue;
          if (table.objectKind == SchemaObjectKind.unknown ||
              found.containsKey(table.id)) {
            return _access.rejected<SchemaSnapshot>(
              'catalog.response.invalid',
            );
          }
          found[table.id] = table;
        }
        foundKeys.addAll(
          snapshot.keys.where((key) => requested.contains(key.tableId)),
        );
        if (found.length == requested.length) {
          exhausted = true;
          break;
        }

        final next = snapshot.nextCursor;
        if (next == null) {
          exhausted = true;
          break;
        }
        if (!seenCursors.add(next) || next == cursor) {
          return _access.rejected<SchemaSnapshot>('catalog.response.invalid');
        }
        cursor = next;
      }

      if (!exhausted ||
          found.length != requested.length ||
          fingerprint == null ||
          revision == null) {
        return _access.rejected<SchemaSnapshot>('catalog.schema.incomplete');
      }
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
      if (sourceBefore != sourceAfter ||
          databaseBefore != databaseAfter ||
          !await _access.currentGenerationMatches(
            generation.profileId,
            generation,
            session,
            context,
          )) {
        return _access.rejected<SchemaSnapshot>('catalog.source.stale');
      }

      final tables = requested.map((id) => found[id]!).toList(growable: false);
      final columns = tables
          .expand((table) => table.columns)
          .toList(growable: false);
      final keysById = <String, SchemaKey>{};
      for (final key in foundKeys) {
        if (keysById.containsKey(key.id)) {
          return _access.rejected<SchemaSnapshot>('catalog.response.invalid');
        }
        keysById[key.id] = key;
      }
      return EngineResult<SchemaSnapshot>.success(
        SchemaSnapshot(
          sourceId: generation.sourceId!,
          databaseId: databaseId,
          tables: tables,
          columns: columns,
          keys: keysById.values.toList(growable: false),
          revision: revision,
          fingerprint: fingerprint,
          schemaVersion: 2,
          visibility: SchemaVisibility.authorizedSubset,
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
}
