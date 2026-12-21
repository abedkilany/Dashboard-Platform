import 'dart:convert';

import 'package:dashboard_cache_engine/cache_engine.dart';
import 'package:dashboard_query_engine/query_engine.dart';

/// Maps registered single-source query bindings to the cache's strict
/// authority scope. Kept in the dashboard composition layer so the query
/// engine does not depend on the cache engine.
final class SqlServerRegisteredQueryExecutionCache
    implements RegisteredQueryExecutionCache {
  const SqlServerRegisteredQueryExecutionCache(this.cache);

  final ScopedQueryCache cache;

  @override
  Future<QueryBatch?> lookup({
    required RegisteredQueryExecutionBinding binding,
    required OperationContext context,
  }) async {
    final scoped = _scope(binding, context);
    return cache.get(scoped.scope, grants: scoped.grants, context: context);
  }

  @override
  Future<void> store({
    required RegisteredQueryExecutionBinding binding,
    required QueryBatch batch,
    required OperationContext context,
  }) async {
    final scoped = _scope(binding, context);
    await cache.put(
      scoped.scope,
      batch,
      grants: scoped.grants,
      context: context,
    );
  }

  ({QueryCacheScope scope, List<PermissionGrantRef> grants}) _scope(
    RegisteredQueryExecutionBinding binding,
    OperationContext context,
  ) {
    final generation = binding.generation;
    final sourceId = generation.sourceId;
    final privacy = binding.authority.privacy;
    if (binding.intent != RegisteredQueryPlanIntent.query ||
        sourceId == null ||
        context.projectId != generation.projectId ||
        context.principalId != binding.plan.securityScope.principalId ||
        context.roleId != binding.plan.securityScope.roleId ||
        context.modelRevision != binding.plan.revision ||
        context.sourceScope.length != 1 ||
        context.sourceScope.single != sourceId ||
        binding.authority.session.value != binding.session.value ||
        binding.authority.generation != generation ||
        binding.authority.schema.sourceId != sourceId ||
        binding.authority.schema.databaseId != binding.databaseId ||
        privacy.generation != generation ||
        binding.tableIds.isEmpty ||
        binding.tableIds.toSet().length != binding.tableIds.length) {
      throw StateError('Current registered query cache scope is unavailable.');
    }
    final tableIds = binding.tableIds.toSet();
    final tableGrants = <String, PermissionGrantSnapshot>{};
    for (final grant in binding.authority.grants) {
      if (grant.scope.resource.kind != ReadPermissionOperations.tableResource)
        continue;
      final tableId = grant.scope.resource.id;
      if (!tableIds.contains(tableId) ||
          grant.scope.operations.length != 1 ||
          grant.scope.operations.single != ReadPermissionOperations.queryRead ||
          tableGrants.containsKey(tableId) ||
          grant.session.value != binding.session.value ||
          grant.generation != generation ||
          grant.principalId != context.principalId ||
          grant.roleId != context.roleId) {
        throw StateError('Current registered query cache grants are invalid.');
      }
      tableGrants[tableId] = grant;
    }
    if (tableGrants.length != tableIds.length) {
      throw StateError('Current registered query cache grants are incomplete.');
    }
    final orderedGrants = binding.authority.grants.toList()
      ..sort((left, right) {
        final leftKey = '${left.scope.resource.kind}:${left.scope.resource.id}';
        final rightKey =
            '${right.scope.resource.kind}:${right.scope.resource.id}';
        return leftKey.compareTo(rightKey);
      });
    final policyRevision = orderedGrants.fold<int>(
      privacy.policyRevision,
      (current, grant) =>
          grant.policyRevision > current ? grant.policyRevision : current,
    );
    final scope = QueryCacheScope(
      projectId: context.projectId!,
      principalId: context.principalId!,
      roleId: context.roleId,
      sourceId: sourceId,
      databaseId: binding.databaseId,
      session: binding.session,
      profileId: generation.profileId,
      incarnationId: generation.incarnationId,
      profileRevision: generation.profileRevision,
      schemaRevision: binding.authority.schema.revision,
      schemaFingerprint: binding.authority.schema.fingerprint,
      privacy: privacy,
      purposeId: privacy.purposeId,
      audienceId: privacy.audienceId,
      modelRevision: context.modelRevision!,
      policyRevision: policyRevision,
      requiredTableIds: tableIds,
      grantRevisions: <String, int>{
        for (final entry in tableGrants.entries)
          entry.key: entry.value.grantRevision,
      },
      tablePolicyRevisions: <String, int>{
        for (final entry in tableGrants.entries)
          entry.key: entry.value.policyRevision,
      },
      canonicalQuery: jsonEncode(<String, Object?>{
        'plan': const QueryPlanSnapshot().canonicalFingerprint(binding.plan),
        'pageLimit': binding.page.limit,
      }),
      canonicalParameters: jsonEncode(<Object?>[
        for (final grant in orderedGrants)
          <String, Object?>{
            'kind': grant.scope.resource.kind,
            'id': grant.scope.resource.id,
            'operations': grant.scope.operations,
            'grantRevision': grant.grantRevision,
            'policyRevision': grant.policyRevision,
          },
      ]),
      effectiveFilters: '',
      mode: 'directQuery',
    );
    return (
      scope: scope,
      grants: <PermissionGrantRef>[
        for (final tableId in binding.tableIds) tableGrants[tableId]!.ref,
      ],
    );
  }
}
