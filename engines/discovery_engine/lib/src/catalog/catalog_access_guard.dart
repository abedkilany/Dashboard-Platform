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
    required PermissionPort permissions,
    required SessionGenerationReader readSessionGeneration,
  }) : _profiles = profiles,
       _permissions = permissions,
       _readSessionGeneration = readSessionGeneration;

  static const maxCatalogPageSize = 500;
  static const maxPreviewRows = 100;
  final ConnectionProfilePort _profiles;
  final PermissionPort _permissions;
  final SessionGenerationReader _readSessionGeneration;

  EngineResult<T>? validateRequest<T>(
    String profileId,
    SourceGenerationStamp generation,
    int limit,
    String? cursor,
    OperationContext context,
  ) {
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
        limit > maxCatalogPageSize ||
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

  Future<int?> authorizedRevision(
    SessionRef session,
    SecurityResource resource,
    String operation,
    OperationContext context,
  ) async {
    try {
      context.checkActive();
      final result = await _permissions.evaluate(
        session,
        RequiredScope(
          schemaVersion: 1,
          resource: resource,
          operations: <String>[operation],
        ),
        context,
      );
      context.checkActive();
      if (result is! EngineSuccess<PermissionReport>) return null;
      final report = result.value;
      final allowed = report.revision > 0 &&
          report.scope.resource.kind == resource.kind &&
          report.scope.resource.id == resource.id &&
          report.scope.operations.length == 1 &&
          report.scope.operations.single == operation &&
          report.evidence.isNotEmpty &&
          _isGranted(report.required, operation) &&
          _isGranted(report.observed, operation) &&
          !_contains(report.unknown, operation) &&
          !_contains(report.excess, operation);
      return allowed ? report.revision : null;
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
        schema.revision < 1 ||
        schema.fingerprint.isEmpty ||
        schema.tables.length > limit) {
      return false;
    }
    final tables = <String>{};
    final columns = <String>{};
    for (final table in schema.tables) {
      if (table.id.isEmpty || !tables.add(table.id)) return false;
      for (final column in table.columns) {
        if (column.id.isEmpty ||
            column.physicalName.isEmpty ||
            column.logicalType.isEmpty ||
            !columns.add(column.id)) {
          return false;
        }
        if ((column.precision != null && column.precision! < 0) ||
            (column.scale != null && column.scale! < 0) ||
            (column.precision != null &&
                column.scale != null &&
                column.scale! > column.precision!)) {
          return false;
        }
      }
    }
    return true;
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
        schema.fingerprint != projection.schemaFingerprint ||
        schema.revision < 1) {
      return false;
    }
    final tables = schema.tables.where((table) => table.id == tableId).toList();
    if (tables.length != 1) return false;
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

  bool _isGranted(List<PermissionItem> items, String operation) {
    final matches = items.where((item) => item.operation == operation).toList();
    return matches.length == 1 &&
        matches.single.state == PermissionState.granted;
  }

  bool _contains(List<PermissionItem> items, String operation) =>
      items.any((item) => item.operation == operation);
}
