import 'dart:convert';

import 'package:dashboard_contracts/dashboard_contracts.dart';

import 'current_query_authority_resolver.dart';

/// Recursive immutable snapshot and exact structural comparison for plans
/// crossing the trusted issuer boundary.
final class QueryPlanSnapshot {
  const QueryPlanSnapshot();

  QueryPlan freeze(QueryPlan plan) => QueryPlan(
    sourceScopes: plan.sourceScopes,
    ast: RelationalQueryAst(
      schemaVersion: plan.ast.schemaVersion,
      fields: _freezeMap(plan.ast.fields),
    ),
    parameterValues: plan.parameterValues,
    projection: plan.projection,
    filters: [
      for (final filter in plan.filters)
        QueryPredicate(
          schemaVersion: filter.schemaVersion,
          fields: _freezeMap(filter.fields),
        ),
    ],
    aggregates: [
      for (final aggregate in plan.aggregates)
        QueryAggregate(
          schemaVersion: aggregate.schemaVersion,
          fields: _freezeMap(aggregate.fields),
        ),
    ],
    order: plan.order,
    limit: plan.limit,
    securityScope: SecurityScope(
      principalId: plan.securityScope.principalId,
      roleId: plan.securityScope.roleId,
    ),
    revision: plan.revision,
  );

  bool same(QueryPlan left, QueryPlan right) =>
      _fingerprint(left) == _fingerprint(right);

  /// Stable canonical identity for cache keys and other in-process lookups.
  /// Includes the AST, parameter values, security identity, model revision,
  /// projection, filters, aggregates, order, and row limit.
  String canonicalFingerprint(QueryPlan plan) => _fingerprint(plan);

  Map<String, Object?> _freezeMap(Map<String, Object?> fields) =>
      Map<String, Object?>.unmodifiable({
        for (final entry in fields.entries) entry.key: _freeze(entry.value),
      });

  Object? _freeze(Object? value) {
    if (value is Map<String, Object?>) return _freezeMap(value);
    if (value is Map) {
      return Map<Object?, Object?>.unmodifiable({
        for (final entry in value.entries)
          _freeze(entry.key): _freeze(entry.value),
      });
    }
    if (value is List) return List<Object?>.unmodifiable(value.map(_freeze));
    if (value is Set) return Set<Object?>.unmodifiable(value.map(_freeze));
    return value;
  }

  String _fingerprint(QueryPlan plan) => _canonical({
    'sourceScopes': plan.sourceScopes,
    'astVersion': plan.ast.schemaVersion,
    'ast': plan.ast.fields,
    'parameters': [
      for (final parameter in plan.parameterValues)
        {'name': parameter.name, 'value': _typedValue(parameter.value)},
    ],
    'projection': plan.projection,
    'filters': [
      for (final filter in plan.filters)
        {'version': filter.schemaVersion, 'fields': filter.fields},
    ],
    'aggregates': [
      for (final aggregate in plan.aggregates)
        {'version': aggregate.schemaVersion, 'fields': aggregate.fields},
    ],
    'order': [
      for (final sort in plan.order)
        {'columnId': sort.columnId, 'ascending': sort.ascending},
    ],
    'limit': plan.limit,
    'securityPrincipal': plan.securityScope.principalId,
    'securityRole': plan.securityScope.roleId,
    'revision': plan.revision,
  });

  Object? _typedValue(TypedValue value) => switch (value) {
    NullValue() => const {'kind': 'null'},
    BooleanValue(:final value) => {'kind': 'boolean', 'value': value},
    IntegerValue(:final value) => {'kind': 'integer', 'value': value},
    DecimalValue(:final value) => {'kind': 'decimal', 'value': value},
    TextValue(:final value) => {'kind': 'text', 'value': value},
    DateTimeValue(:final value) => {
      'kind': 'datetime',
      'value': value.toUtc().toIso8601String(),
    },
    DateOnlyValue(:final value) => {'kind': 'date', 'value': value},
    TimeOnlyValue(:final value) => {'kind': 'time', 'value': value},
    BinaryValue(:final value) => {
      'kind': 'binary',
      'value': base64Encode(value),
    },
  };

  String _canonical(Object? value) {
    Object? normalize(Object? item) {
      if (item is Map) {
        final keys = item.keys.map((key) => key.toString()).toList()..sort();
        return {for (final key in keys) key: normalize(item[key])};
      }
      if (item is Iterable) return item.map(normalize).toList();
      return item;
    }

    return jsonEncode(normalize(value));
  }
}

final class QueryPlanBindingChecks {
  const QueryPlanBindingChecks();

  bool matchesResultLease(
    ResultPageLease page,
    QueryPlanIdentity identity,
    RegisteredQueryPlanBinding binding,
    OperationContext context,
  ) {
    final schema = binding.authority.schema;
    if (page.queryPlanIdentity?.planId != identity.planId ||
        page.queryPlanIdentity?.revision != identity.revision ||
        page.queryPlanIdentity?.schemaFingerprint !=
            identity.schemaFingerprint ||
        page.intent != ResultReadIntent.query ||
        page.transformPlanIdentity != null ||
        page.parentResults.isNotEmpty ||
        page.projectId != context.projectId ||
        page.principalId != context.principalId ||
        page.roleId != context.roleId ||
        page.modelRevision != context.modelRevision ||
        identity.revision != binding.plan.revision ||
        identity.schemaFingerprint != schema.fingerprint ||
        page.authorizedColumnIds.length != binding.plan.projection.length ||
        !page.authorizedColumnIds.containsAll(binding.plan.projection) ||
        page.schemas.length != 1 ||
        context.sourceScope.length != 1 ||
        context.sourceScope.single != binding.generation.sourceId)
      return false;
    final provenance = page.schemas.single;
    final privacy = binding.authority.privacy;
    return provenance.session.value == binding.session.value &&
        provenance.generation == binding.generation &&
        provenance.databaseId == binding.databaseId &&
        provenance.schemaRevision == schema.revision &&
        provenance.schemaFingerprint == schema.fingerprint &&
        provenance.privacy.generation == privacy.generation &&
        provenance.privacy.label == privacy.label &&
        provenance.privacy.policyRevision == privacy.policyRevision &&
        provenance.privacy.labelRevision == privacy.labelRevision &&
        provenance.privacy.purposeId == privacy.purposeId &&
        provenance.privacy.audienceId == privacy.audienceId &&
        provenance.privacy.evidenceId == privacy.evidenceId &&
        provenance.grants.length == binding.authority.grants.length &&
        List<bool>.generate(
          provenance.grants.length,
          (i) =>
              provenance.grants[i].value ==
              binding.authority.grants[i].ref.value,
        ).every((same) => same);
  }

  bool sameStrings(List<String> left, List<String> right) =>
      left.length == right.length &&
      List<bool>.generate(
        left.length,
        (i) => left[i] == right[i],
      ).every((v) => v);

  bool planInScope(
    QueryPlan plan,
    List<String> scope,
    String principal,
    String? role,
  ) =>
      plan.sourceScopes.isNotEmpty &&
      plan.sourceScopes.toSet().length == plan.sourceScopes.length &&
      sameStrings(plan.sourceScopes, scope) &&
      plan.securityScope.principalId == principal &&
      plan.securityScope.roleId == role;

  bool singleTableScanProject(QueryPlan plan, String tableId) {
    final root = plan.ast.fields;
    if (root.length != 3 ||
        root['op'] != 'project' ||
        root['columns'] is! List) {
      return false;
    }
    final input = root['input'];
    return input is Map<String, Object?> &&
        input.length == 2 &&
        input['op'] == 'scan' &&
        input['tableId'] == tableId &&
        sameStrings(
          (root['columns'] as List).whereType<String>().toList(),
          plan.projection,
        );
  }

  bool sameAuthority(CurrentQueryAuthority left, CurrentQueryAuthority right) =>
      left.session.value == right.session.value &&
      left.generation == right.generation &&
      left.schema.sourceId == right.schema.sourceId &&
      left.schema.databaseId == right.schema.databaseId &&
      left.schema.revision == right.schema.revision &&
      left.schema.fingerprint == right.schema.fingerprint &&
      left.privacy.generation == right.privacy.generation &&
      left.privacy.label == right.privacy.label &&
      left.privacy.evidenceId == right.privacy.evidenceId &&
      left.privacy.policyRevision == right.privacy.policyRevision &&
      left.privacy.labelRevision == right.privacy.labelRevision &&
      left.privacy.purposeId == right.privacy.purposeId &&
      left.privacy.audienceId == right.privacy.audienceId &&
      left.grants.length == right.grants.length &&
      List<bool>.generate(
        left.grants.length,
        (i) =>
            left.grants[i].ref.value == right.grants[i].ref.value &&
            left.grants[i].grantRevision == right.grants[i].grantRevision &&
            left.grants[i].policyRevision == right.grants[i].policyRevision &&
            left.grants[i].expiresAt == right.grants[i].expiresAt,
      ).every((v) => v);

  List<RequiredScope> queryReadScopes(
    SourceGenerationStamp generation,
    String databaseId,
    List<TableId> tables,
  ) => [
    RequiredScope(
      schemaVersion: 1,
      resource: SecurityResource(
        kind: ReadPermissionOperations.sourceResource,
        id: generation.sourceId!,
      ),
      operations: const [ReadPermissionOperations.catalogRead],
    ),
    RequiredScope(
      schemaVersion: 1,
      resource: SecurityResource(
        kind: ReadPermissionOperations.databaseResource,
        id: databaseId,
      ),
      operations: const [ReadPermissionOperations.catalogRead],
    ),
    for (final table in tables)
      RequiredScope(
        schemaVersion: 1,
        resource: SecurityResource(
          kind: ReadPermissionOperations.tableResource,
          id: table,
        ),
        operations: const [ReadPermissionOperations.queryRead],
      ),
  ];

  bool matchesPlanContext({
    required String projectId,
    required String principalId,
    required String? roleId,
    required int modelRevision,
    required List<String> sourceScope,
    required OperationContext context,
  }) =>
      context.projectId == projectId &&
      context.principalId == principalId &&
      context.roleId == roleId &&
      context.modelRevision == modelRevision &&
      sameStrings(context.sourceScope, sourceScope);
}

enum RegisteredQueryPlanIntent { query, preview }

/// Private execution guard for grouped folds. The query plan requests one
/// extra group so the executor can detect overflow before publishing a page.
final class FoldedGroupOverflowGuard {
  const FoldedGroupOverflowGuard({required this.maxGroups})
    : assert(maxGroups > 0);
  final int maxGroups;
  int get sentinelLimit => maxGroups + 1;
}

final class RegisteredQueryPlanBinding {
  RegisteredQueryPlanBinding({
    required this.plan,
    required this.session,
    required this.generation,
    required this.databaseId,
    required List<TableId> tableIds,
    required this.page,
    required this.authority,
    required this.planIdentity,
    this.intent = RegisteredQueryPlanIntent.query,
    this.foldedGroupOverflowGuard,
  }) : tableIds = List<TableId>.unmodifiable(tableIds);

  final QueryPlan plan;
  final SessionRef session;
  final SourceGenerationStamp generation;
  final DatabaseId databaseId;
  final List<TableId> tableIds;
  final PageRequest page;
  final CurrentQueryAuthority authority;
  final String planIdentity;
  final RegisteredQueryPlanIntent intent;
  final FoldedGroupOverflowGuard? foldedGroupOverflowGuard;
}

final class RegisteredQueryPlanEntry {
  const RegisteredQueryPlanEntry({
    required this.plan,
    required this.planIdentity,
    required this.projectId,
    required this.principalId,
    required this.roleId,
    required this.modelRevision,
    required this.sourceScope,
    required this.expiresAt,
    this.binding,
  });

  RegisteredQueryPlanEntry copyWith({RegisteredQueryPlanBinding? binding}) =>
      RegisteredQueryPlanEntry(
        plan: plan,
        planIdentity: planIdentity,
        projectId: projectId,
        principalId: principalId,
        roleId: roleId,
        modelRevision: modelRevision,
        sourceScope: sourceScope,
        expiresAt: expiresAt,
        binding: binding ?? this.binding,
      );

  final QueryPlan plan;
  final String planIdentity;
  final String projectId;
  final String principalId;
  final String? roleId;
  final int modelRevision;
  final List<String> sourceScope;
  final DateTime expiresAt;
  final RegisteredQueryPlanBinding? binding;
}
