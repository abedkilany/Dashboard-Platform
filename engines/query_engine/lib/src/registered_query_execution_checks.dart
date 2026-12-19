import 'dart:convert';
import 'dart:math';

import 'package:dashboard_contracts/dashboard_contracts.dart';

import 'current_query_authority_resolver.dart';
import 'query_plan_snapshot.dart';
import 'trusted_query_plan_registry.dart';

final class RegisteredQueryExecutionChecks {
  const RegisteredQueryExecutionChecks();

  bool validBinding(RegisteredQueryPlanBinding binding, OperationContext context) {
    final source = binding.generation.sourceId;
    return binding.intent == RegisteredQueryPlanIntent.query &&
        source != null && binding.tableIds.length == 1 &&
        binding.authority.schema.tables.length == 1 &&
        binding.authority.grants.length == 3 &&
        binding.plan.sourceScopes.length == 1 && binding.plan.sourceScopes.single == source &&
        context.sourceScope.length == 1 && context.sourceScope.single == source &&
        binding.authority.session.value == binding.session.value &&
        binding.authority.generation == binding.generation &&
        binding.authority.schema.databaseId == binding.databaseId &&
        binding.tableIds.isNotEmpty && binding.tableIds.toSet().length == binding.tableIds.length &&
        binding.authority.schema.tables.map((table) => table.id).toSet().containsAll(binding.tableIds) &&
        binding.plan.securityScope.principalId == context.principalId &&
        binding.plan.securityScope.roleId == context.roleId &&
        binding.plan.revision == context.modelRevision;
  }

  bool validFrame(
    ContractPayload frame,
    OperationContext context,
    RegisteredQueryPlanBinding binding,
    AuthorizedPlan plan,
    int maxPageBytes, {
    PageRequest? pageRequest,
  }) {
    final requestedPage = pageRequest ?? binding.page;
    final fields = frame.fields;
    if (frame.schemaVersion != 1 || fields.length != 5 ||
        !fields.keys.toSet().containsAll(
            const {'protocolVersion', 'requestId', 'operation', 'generation', 'payload'}) ||
        fields['protocolVersion'] != 1 || fields['requestId'] != context.requestId ||
        fields['operation'] != 'execute' || fields['generation'] is! Map ||
        fields['payload'] is! Map) return false;
    final payload = fields['payload'] as Map;
    const keys = {
      'planVersion', 'planId', 'modelRevision', 'schema', 'ast', 'parameters',
      'projection', 'order', 'limit', 'budget', 'deadlineUtc', 'grantScopes', 'page',
    };
    if (payload.length != keys.length || !payload.keys.toSet().containsAll(keys) ||
        payload.containsKey('sessionId') || payload['planVersion'] != 2 ||
        payload['planId'] != binding.planIdentity ||
        payload['modelRevision'] != binding.plan.revision ||
        payload['limit'] != binding.plan.limit || payload['page'] is! Map ||
        payload['schema'] is! Map || payload['ast'] is! Map ||
        payload['parameters'] is! List || (payload['parameters'] as List).isNotEmpty ||
        payload['order'] is! List || (payload['order'] as List).isNotEmpty ||
        payload['projection'] is! List ||
        !_projectionIds(payload['projection'] as List, binding.plan.projection)) return false;
    final generation = binding.generation;
    final expectedGeneration = {
      'projectId': generation.projectId, 'profileId': generation.profileId,
      'incarnationId': generation.incarnationId,
      'profileRevision': generation.profileRevision, 'sourceId': generation.sourceId,
    };
    final effectiveRows = context.budget == null
        ? binding.plan.limit : min(binding.plan.limit, context.budget!.maxRows);
    final effectiveBytes = context.budget == null
        ? maxPageBytes : min(maxPageBytes, context.budget!.maxBytes);
    final effectiveTimeoutMs = context.budget?.timeout.inMilliseconds ?? 30000;
    final schema = payload['schema'] as Map;
    final page = payload['page'] as Map;
    final grants = payload['grantScopes'];
    final budget = payload['budget'];
    return _mapEquals(fields['generation'] as Map, expectedGeneration) &&
        _mapEquals(schema, {
          'databaseId': binding.databaseId,
          'revision': binding.authority.schema.revision,
          'fingerprint': binding.authority.schema.fingerprint,
        }) && _mapEquals(payload['ast'] as Map, {
          'schemaVersion': 2, 'fields': binding.plan.ast.fields,
        }) && _mapEquals(page, {
          'limit': requestedPage.limit,
          'cursor': requestedPage.cursor,
        }) &&
        budget is Map && budget.length == 3 &&
        budget['maxRows'] is int && (budget['maxRows'] as int) > 0 &&
        (budget['maxRows'] as int) <= effectiveRows &&
        budget['maxBytes'] is int && (budget['maxBytes'] as int) > 0 &&
        (budget['maxBytes'] as int) <= effectiveBytes &&
        budget['timeoutMs'] is int && (budget['timeoutMs'] as int) > 0 &&
        (budget['timeoutMs'] as int) <= 30000 &&
        (budget['timeoutMs'] as int) == effectiveTimeoutMs &&
        payload['deadlineUtc'] == context.deadlineUtc.toIso8601String() &&
        grants is List && grants.length == 1 &&
        _validQueryGrant(grants.single, binding) &&
        utf8.encode(jsonEncode(fields)).length <= 1024 * 1024;
  }

  bool matchesProjection(QueryBatch batch, List<String> projection) =>
      batch.columns.length == projection.length &&
      List<bool>.generate(projection.length,
        (index) => batch.columns[index].id == projection[index]).every((same) => same);

  bool sameAuthority(CurrentQueryAuthority left, CurrentQueryAuthority right) =>
      left.session.value == right.session.value && left.generation == right.generation &&
      left.schema.databaseId == right.schema.databaseId &&
      left.schema.revision == right.schema.revision &&
      left.schema.fingerprint == right.schema.fingerprint &&
      left.privacy.generation == right.privacy.generation &&
      left.privacy.label == right.privacy.label &&
      left.privacy.policyRevision == right.privacy.policyRevision &&
      left.privacy.labelRevision == right.privacy.labelRevision &&
      left.privacy.purposeId == right.privacy.purposeId &&
      left.privacy.audienceId == right.privacy.audienceId &&
      left.privacy.evidenceId == right.privacy.evidenceId &&
      left.grants.length == right.grants.length &&
      List<bool>.generate(left.grants.length, (i) =>
        left.grants[i].ref.value == right.grants[i].ref.value &&
        left.grants[i].policyRevision == right.grants[i].policyRevision &&
        left.grants[i].grantRevision == right.grants[i].grantRevision &&
        left.grants[i].expiresAt == right.grants[i].expiresAt).every((same) => same);

  bool _validQueryGrant(Object? raw, RegisteredQueryPlanBinding binding) {
    if (raw is! Map || raw.length != 4 || raw['resource'] is! Map ||
        raw['operations'] is! List || raw['operations'].length != 1) return false;
    final resource = raw['resource'] as Map;
    if (resource.length != 2 ||
        !resource.keys.toSet().containsAll(const {'kind', 'id'})) return false;
    final matching = binding.authority.grants.where((grant) =>
      grant.scope.resource.kind == ReadPermissionOperations.tableResource &&
      grant.scope.resource.id == binding.tableIds.single &&
      grant.scope.operations.contains(ReadPermissionOperations.queryRead));
    return matching.length == 1 &&
        resource['kind'] == ReadPermissionOperations.tableResource &&
        resource['id'] == binding.tableIds.single &&
        raw['operations'].single == ReadPermissionOperations.queryRead &&
        raw['policyRevision'] == matching.single.policyRevision &&
        raw['grantRevision'] == matching.single.grantRevision;
  }

  bool _projectionIds(List values, List<String> expected) => values.length == expected.length &&
      List<bool>.generate(values.length, (i) => values[i] == expected[i]).every((same) => same);

  bool _mapEquals(Map left, Map right) => left.length == right.length &&
      right.entries.every((entry) => left.containsKey(entry.key) &&
          _canonical(left[entry.key]) == _canonical(entry.value));

  String _canonical(Object? value) {
    Object? sort(Object? item) {
      if (item is Map) {
        final keys = item.keys.map((key) => key.toString()).toList()..sort();
        return {for (final key in keys) key: sort(item[key])};
      }
      if (item is Iterable) return item.map(sort).toList();
      return item;
    }
    return jsonEncode(sort(value));
  }
}
