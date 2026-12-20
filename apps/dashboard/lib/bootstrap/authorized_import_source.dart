import 'dart:math' as math;

import 'package:dashboard_storage_engine/storage_engine.dart';

typedef DescribeImportedDataset = Future<List<QueryColumn>> Function(
  LocalDatasetRef dataset,
  OperationContext context,
);

typedef ExecuteImportedDatasetQuery =
    Future<EngineResult<QueryBatch>> Function({
      required LocalDatasetRef dataset,
      required QueryPlan plan,
      required int offset,
      required int limit,
      required OperationContext context,
    });

/// Keeps imported data as a source-local preview until a trusted result
/// registration service is available. It never manufactures QueryResultRefs.
final class AuthorizedImportSource {
  AuthorizedImportSource({
    required this.sourceId,
    required this.describe,
    required this.execute,
  });

  final String sourceId;
  final DescribeImportedDataset describe;
  final ExecuteImportedDatasetQuery execute;
  final Map<String, LocalDatasetRef> _datasets = {};

  bool register(LocalDatasetRef dataset) {
    if (sourceId.isEmpty ||
        dataset.sourceId != sourceId ||
        dataset.id.isEmpty ||
        dataset.rows < 0 ||
        _datasets.length >= 256) {
      return false;
    }
    _datasets[dataset.id] = dataset;
    return true;
  }

  Future<EngineResult<QueryBatch>> queryFirstPage({
    required String datasetId,
    required OperationContext context,
    int requestedLimit = 100,
  }) async {
    const unavailable = EngineResult<QueryBatch>.failure(
      EngineFailure(
        code: 'query.imported_source_unavailable',
        message: 'The current imported source query is unavailable.',
      ),
    );
    try {
      context.checkActive();
      final dataset = _datasets[datasetId];
      if (dataset == null ||
          context.projectId?.isNotEmpty != true ||
          context.principalId?.isNotEmpty != true ||
          context.roleId?.isNotEmpty != true ||
          context.modelRevision == null ||
          !context.sourceScope.contains(sourceId) ||
          dataset.sourceId != sourceId ||
          requestedLimit < 1 ||
          requestedLimit > 500) {
        return unavailable;
      }
      // The outer context can include the direct provider in a mixed-source
      // workflow. Narrow it only after confirming registered dataset
      // membership and retain the exact owner, request, deadline and budget.
      final localContext = OperationContext(
        correlationId: context.correlationId,
        requestId: context.requestId,
        cancellation: context.cancellation,
        deadline: context.deadline,
        projectId: context.projectId,
        principalId: context.principalId,
        roleId: context.roleId,
        sourceScope: <String>[sourceId],
        budget: context.budget,
        modelRevision: context.modelRevision,
      );
      final schema = await describe(dataset, localContext);
      context.checkActive();
      if (schema.isEmpty ||
          schema.length > 256 ||
          schema.map((column) => column.id).toSet().length != schema.length) {
        return unavailable;
      }
      final limit = math.min(
        requestedLimit,
        math.min(1000, context.budget?.maxRows ?? 1000),
      );
      if (limit < 1) return unavailable;
      final plan = QueryPlan(
        sourceScopes: <String>[sourceId],
        ast: RelationalQueryAst(
          schemaVersion: 2,
          fields: <String, Object?>{'op': 'scan', 'tableId': dataset.id},
        ),
        parameterValues: const <QueryParameter>[],
        projection: schema.map((column) => column.id).toList(growable: false),
        filters: const <QueryPredicate>[],
        aggregates: const <QueryAggregate>[],
        order: const <QuerySort>[],
        limit: limit,
        securityScope: SecurityScope(
          principalId: localContext.principalId!,
          roleId: localContext.roleId,
        ),
        revision: localContext.modelRevision!,
      );
      final result = await execute(
        dataset: dataset,
        plan: plan,
        offset: 0,
        limit: limit,
        context: localContext,
      );
      context.checkActive();
      return result;
    } on Object {
      return unavailable;
    }
  }

  void clear() => _datasets.clear();

  void unregister(String datasetId) => _datasets.remove(datasetId);
}
