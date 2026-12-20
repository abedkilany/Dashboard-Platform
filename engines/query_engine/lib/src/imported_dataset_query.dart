import 'dart:math' as math;

import 'package:dashboard_contracts/dashboard_contracts.dart';

import 'relational_plan_validator.dart';

typedef ReadImportedDatasetPage = Future<QueryBatch> Function({
  required List<ColumnId> projection,
  required int offset,
  required int limit,
  required OperationContext context,
});

/// Executes a bounded, source-local plan over a previously published import.
/// The reader must enforce current dataset grants and return the authoritative
/// persisted schema. No query plan grants permission by its shape alone.
final class ImportedDatasetQuery {
  const ImportedDatasetQuery();

  Future<EngineResult<QueryBatch>> execute({
    required QueryPlan plan,
    required String sourceId,
    required String tableId,
    required List<QueryColumn> schema,
    required int offset,
    required int pageLimit,
    required ReadImportedDatasetPage readPage,
    required OperationContext context,
  }) async {
    const denied = EngineResult<QueryBatch>.failure(
      EngineFailure(
        code: 'query.imported_source_unavailable',
        message: 'The current imported source query is unavailable.',
      ),
    );
    try {
      context.checkActive();
      final maxRows = math.min(1000, context.budget?.maxRows ?? 1000);
      if (context.projectId?.isNotEmpty != true ||
          context.principalId?.isNotEmpty != true ||
          context.roleId?.isNotEmpty != true ||
          context.sourceScope.length != 1 ||
          context.sourceScope.single != sourceId ||
          context.modelRevision == null ||
          plan.securityScope.principalId != context.principalId ||
          plan.securityScope.roleId != context.roleId ||
          plan.limit > maxRows ||
          pageLimit < 1 ||
          pageLimit > 500 ||
          offset < 0 ||
          offset >= plan.limit ||
          schema.isEmpty ||
          schema.length > 4096 ||
          schema.map((column) => column.id).toSet().length != schema.length) {
        return denied;
      }
      final checked = const RelationalPlanValidator().validateV2(
        plan,
        QuerySchemaSnapshot(
          sourceId: sourceId,
          modelRevision: context.modelRevision!,
          // Imported schemas are immutable within a dataset identity.
          revision: 1,
          fingerprint: tableId,
          tables: {tableId: tableId},
          columnTypes: {
            for (final column in schema) column.id: column.logicalType,
          },
          columnTables: {for (final column in schema) column.id: tableId},
          physicalTables: {tableId: tableId},
          physicalColumns: {
            for (final column in schema) column.id: column.name,
          },
        ),
      );
      if (checked.parameters.isNotEmpty ||
          checked.order.isNotEmpty ||
          checked.projection.length > 256 ||
          !_readsTable(checked.root, tableId)) {
        return denied;
      }
      final limit = math.min(pageLimit, checked.limit - offset);
      final result = await readPage(
        projection: checked.projection,
        offset: offset,
        limit: limit,
        context: context,
      );
      context.checkActive();
      if (result.columns.length != checked.projection.length ||
          result.rows.length > limit ||
          result.rows.any((row) => row.length != result.columns.length))
        return denied;
      final byId = {for (final column in schema) column.id: column};
      for (var index = 0; index < result.columns.length; index++) {
        final column = result.columns[index];
        final expected = byId[checked.projection[index]]!;
        if (column.id != expected.id ||
            column.name != expected.name ||
            column.logicalType != expected.logicalType ||
            column.nullable != expected.nullable)
          return denied;
      }
      final next = offset + result.rows.length;
      if (result.continuation != null &&
          (!result.partial ||
              result.rows.length != limit ||
              result.continuation != next.toString()))
        return denied;
      return EngineResult.success(
        QueryBatch(
          columns: result.columns,
          rows: result.rows,
          continuation: next < checked.limit ? result.continuation : null,
          partial: result.partial,
          warnings: [
            ...result.warnings,
            if (next >= checked.limit && result.partial) 'query_limit_reached',
          ],
        ),
      );
    } on Object {
      return denied;
    }
  }

  bool _readsTable(Map<String, Object?> ast, String tableId) {
    final type = ast['op'];
    final scan = type == 'project' ? ast['input'] : ast;
    return scan is Map<String, Object?> &&
        scan['op'] == 'scan' &&
        scan['tableId'] == tableId;
  }
}
