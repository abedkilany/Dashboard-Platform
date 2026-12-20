import 'dart:convert';

import 'package:dashboard_contracts/dashboard_contracts.dart';

import 'catalog_batch_sizer.dart';

typedef SessionGenerationReader = Future<SourceGenerationStamp?> Function(
  SessionRef session,
  OperationContext context,
);

/// Fail-closed authorization and shape validation for catalog handoffs.
final class CatalogAccessGuard {
  const CatalogAccessGuard({
    required ConnectionProfilePort profiles,
    required PermissionAuthorizationPort authorization,
    required SessionGenerationReader readSessionGeneration,
  }) : _profiles = profiles,
       _authorization = authorization,
       _readSessionGeneration = readSessionGeneration;

  static const maxCatalogPageSize = 500;
  static const defaultPreviewRows = 100;
  static const maxPreviewRows = 1000;
  final ConnectionProfilePort _profiles;
  final PermissionAuthorizationPort _authorization;
  final SessionGenerationReader _readSessionGeneration;

  EngineResult<T>? validateRequest<T>(
    String profileId,
    SourceGenerationStamp generation,
    int limit,
    String? cursor,
    OperationContext context, {
    int maximumPageSize = maxPreviewRows,
  }) {
    try {
      context.checkActive();
    } on OperationCancelled {
      return rejected<T>('operation.cancelled');
    } on OperationDeadlineExceeded {
      return rejected<T>('operation.deadline');
    }
    if (profileId.isEmpty ||
        profileId != generation.profileId ||
        generation.projectId.isEmpty ||
        generation.projectId != context.projectId ||
        generation.sourceId == null ||
        generation.sourceId!.isEmpty ||
        !context.sourceScope.contains(generation.sourceId) ||
        !isValidProfileIncarnationId(generation.incarnationId) ||
        generation.profileRevision < 1 ||
        limit < 1 ||
        limit > maximumPageSize ||
        (context.budget != null && limit > context.budget!.maxRows) ||
        (cursor != null &&
            (cursor.length > 2048 || cursor.contains('\u0000')))) {
      return rejected<T>('catalog.request.invalid');
    }
    return null;
  }

  Future<bool> currentGenerationMatches(
    String profileId,
    SourceGenerationStamp generation,
    SessionRef session,
    OperationContext context,
  ) async {
    try {
      context.checkActive();
      final profile = await _profiles.getById(profileId, context);
      context.checkActive();
      final activeSession = await _readSessionGeneration(session, context);
      context.checkActive();
      return profile != null &&
          profile.id == generation.profileId &&
          profile.projectId == generation.projectId &&
          profile.providerId == 'sql_server' &&
          profile.incarnationId == generation.incarnationId &&
          profile.revision == generation.profileRevision &&
          activeSession != null &&
          activeSession.projectId == generation.projectId &&
          activeSession.profileId == generation.profileId &&
          activeSession.incarnationId == generation.incarnationId &&
          activeSession.profileRevision == generation.profileRevision &&
          activeSession.sourceId == generation.sourceId;
    } catch (_) {
      return false;
    }
  }

  Future<String?> authorizedRevision(
    SessionRef session,
    SourceGenerationStamp generation,
    SecurityResource resource,
    String operation,
    OperationContext context,
  ) async {
    try {
      context.checkActive();
      if (context.principalId == null ||
          context.principalId!.isEmpty ||
          context.projectId != generation.projectId) {
        return null;
      }
      final issued = await _authorization.authorizeRead(
        session,
        RequiredScope(
          schemaVersion: 1,
          resource: resource,
          operations: <String>[operation],
        ),
        context,
      );
      context.checkActive();
      if (issued is! EngineSuccess<PermissionGrantRef>) return null;
      final resolved = await _authorization.resolveCurrentGrant(
        issued.value,
        context,
      );
      context.checkActive();
      if (resolved is! EngineSuccess<PermissionGrantSnapshot>) return null;
      final grant = resolved.value;
      if (grant.ref.value != issued.value.value) return null;
      final sameGeneration =
          grant.generation.projectId == generation.projectId &&
          grant.generation.profileId == generation.profileId &&
          grant.generation.incarnationId == generation.incarnationId &&
          grant.generation.profileRevision == generation.profileRevision &&
          grant.generation.sourceId == generation.sourceId;
      final sameScope =
          grant.scope.schemaVersion == 1 &&
          grant.scope.resource.kind == resource.kind &&
          grant.scope.resource.id == resource.id &&
          grant.scope.operations.length == 1 &&
          grant.scope.operations.single == operation;
      // A missing principal is not an identity wildcard. A null role means
      // exactly the no-role scope and must match the issued grant's null role.
      final sameCaller =
          context.principalId != null &&
          context.principalId!.isNotEmpty &&
          context.projectId == generation.projectId &&
          grant.session.value == session.value &&
          grant.generation.projectId == generation.projectId &&
          grant.generation.profileId == generation.profileId &&
          grant.generation.incarnationId == generation.incarnationId &&
          grant.generation.profileRevision == generation.profileRevision &&
          grant.generation.sourceId == generation.sourceId &&
          grant.principalId == context.principalId &&
          grant.roleId == context.roleId;
      final current =
          grant.expiresAt.isAfter(DateTime.now().toUtc()) &&
          grant.policyRevision > 0 &&
          grant.grantRevision > 0;
      if (!sameGeneration || !sameScope || !sameCaller || !current) return null;
      // Grant references are intentionally ephemeral per authorization call;
      // the authority resolves each fresh reference before and after I/O. Bind
      // the cursor to the stable exact policy/grant revision pair instead.
      return jsonEncode(<Object?>[grant.policyRevision, grant.grantRevision]);
    } catch (_) {
      return null;
    }
  }

  bool validSchema(
    SchemaSnapshot schema,
    String sourceId,
    DatabaseId databaseId,
    int limit,
  ) {
    if (schema.sourceId != sourceId ||
        schema.databaseId != databaseId ||
        schema.schemaVersion != 2 ||
        schema.revision < 1 ||
        schema.fingerprint.isEmpty ||
        schema.tables.length > limit ||
        schema.columns.length > 100_000 ||
        schema.keys.length > 100_000 ||
        (schema.nextCursor != null &&
            (schema.nextCursor!.isEmpty ||
                schema.nextCursor!.length > 2048 ||
                schema.nextCursor!.contains('\u0000')))) {
      return false;
    }
    final tables = <String>{};
    final columns = <String>{};
    final flattenedColumnIds = <String>[];
    for (final table in schema.tables) {
      if (table.id.isEmpty || !tables.add(table.id)) return false;
      for (final column in table.columns) {
        if (column.id.isEmpty ||
            column.physicalName.isEmpty ||
            column.logicalType.isEmpty ||
            !columns.add(column.id)) {
          return false;
        }
        flattenedColumnIds.add(column.id);
        if ((column.precision != null && column.precision! < 0) ||
            (column.scale != null && column.scale! < 0) ||
            (column.precision != null &&
                column.scale != null &&
                column.scale! > column.precision!)) {
          return false;
        }
      }
    }
    return flattenedColumnIds.length == schema.columns.length &&
        flattenedColumnIds.indexed.every(
          (entry) =>
              entry.$1 < schema.columns.length &&
              entry.$2 == schema.columns[entry.$1].id,
        );
  }

  bool validBatch(QueryBatch batch, Projection projection, int limit) {
    if (batch.rows.length > limit ||
        batch.columns.length != projection.columns.length ||
        !_sameOrder(
          batch.columns.map((column) => column.id).toList(growable: false),
          projection.columns,
        )) {
      return false;
    }
    return batch.rows.every((row) => row.length == batch.columns.length);
  }

  int estimatedBytes(QueryBatch batch) {
    return CatalogBatchSizer.estimateBytes(batch);
  }

  bool projectionMatchesSchema(
    SchemaSnapshot schema,
    String sourceId,
    DatabaseId databaseId,
    TableId tableId,
    Projection projection,
  ) {
    if (schema.sourceId != sourceId ||
        schema.databaseId != databaseId ||
        schema.schemaVersion != 2 ||
        schema.fingerprint != projection.schemaFingerprint ||
        schema.revision < 1) {
      return false;
    }
    final tables = schema.tables.where((table) => table.id == tableId).toList();
    if (tables.length != 1 ||
        tables.single.objectKind == SchemaObjectKind.unknown) {
      return false;
    }
    final available = tables.single.columns.map((column) => column.id).toSet();
    return projection.columns.isNotEmpty &&
        projection.columns.toSet().length == projection.columns.length &&
        projection.columns.every(available.contains);
  }

  EngineResult<T> rejected<T>(String code) => EngineResult<T>.failure(
    EngineFailure(code: code, message: 'The catalog request was rejected.'),
  );

  bool _sameOrder(List<String> left, List<String> right) {
    if (left.length != right.length) return false;
    for (var index = 0; index < left.length; index++) {
      if (left[index] != right[index]) return false;
    }
    return true;
  }
}
