import 'dart:convert';
import 'dart:math';

import 'package:dashboard_contracts/dashboard_contracts.dart';

/// The composition root validates a proposed query against the current model,
/// source generations, schema, privacy policy and grants, then returns the
/// canonical plan that may be executed. Missing authority must fail closed.
typedef AuthorizeTrustedQueryPlan = Future<EngineResult<QueryPlan>> Function(
  QueryPlan proposed,
  OperationContext context,
);

/// B01's in-process frame resolver. Its ContractPayload is private to the
/// trusted provider adapter and must not be sent to a native host unchanged.
typedef ResolveProviderExecuteFrame =
    Future<EngineResult<ContractPayload>> Function(
      SessionRef session,
      AuthorizedPlan plan,
      PageRequest page,
      OperationContext context,
    );

/// Process-local issuer for opaque AuthorizedPlan V2 references. The actual
/// current schema/grant/provider authorities are injected by composition.
final class TrustedQueryPlanRegistry {
  TrustedQueryPlanRegistry({
    this.authorize,
    this.maxEntries = 4096,
  }) {
    if (maxEntries < 1) throw ArgumentError('Plan registry bound must be positive.');
  }

  final AuthorizeTrustedQueryPlan? authorize;
  final int maxEntries;
  final Random _random = Random.secure();
  final Map<String, _RegisteredPlan> _plans = {};

  Future<EngineResult<AuthorizedPlan>> issue(
    QueryPlan proposed,
    OperationContext context,
  ) async {
    try {
      context.checkActive();
      final project = context.projectId;
      final principal = context.principalId;
      final role = context.roleId;
      final modelRevision = context.modelRevision;
      if (project == null || principal == null || modelRevision == null ||
          context.sourceScope.toSet().length != context.sourceScope.length) {
        return _denied('query.plan_context_unavailable');
      }
      final initialScope = List<String>.unmodifiable(context.sourceScope);
      final authority = authorize;
      if (authority == null) return _denied('query.plan_authority_unavailable');
      final result = await authority(proposed, context);
      if (result is! EngineSuccess<QueryPlan>) {
        return _denied('query.plan_authorization_denied');
      }
      context.checkActive();
      if (!_sameStrings(initialScope, context.sourceScope) ||
          context.projectId != project || context.principalId != principal ||
          context.roleId != role ||
          context.modelRevision != modelRevision ||
          !_planInScope(result.value, initialScope, principal)) {
        return _denied('query.plan_context_changed');
      }
      final canonicalPlan = _snapshotPlan(result.value);
      if (!_planInScope(canonicalPlan, initialScope, principal, role) ||
          canonicalPlan.revision != modelRevision) {
        return _denied('query.plan_scope_mismatch');
      }
      _evictExpired(DateTime.now().toUtc());
      if (_plans.length >= maxEntries) return _denied('query.plan_registry_capacity');
      final lifetimeEnd = DateTime.now().toUtc().add(const Duration(minutes: 5));
      final expiresAt = lifetimeEnd.isBefore(context.deadlineUtc)
          ? lifetimeEnd
          : context.deadlineUtc;
      if (!expiresAt.isAfter(DateTime.now().toUtc())) {
        return _denied('query.plan_expired');
      }
      final key = _newKey();
      _plans[key] = _RegisteredPlan(
        plan: canonicalPlan,
        projectId: project,
        principalId: principal,
        roleId: role,
        modelRevision: modelRevision,
        sourceScope: initialScope,
        expiresAt: expiresAt,
      );
      return EngineResult.success(AuthorizedPlan(
        schemaVersion: 2,
        fields: {'authorizationRef': key},
      ));
    } on Object {
      return _denied('query.plan_authorization_denied');
    }
  }

  /// Resolves only a reference issued by this instance, then repeats the
  /// current authority check after lookup and verifies entry identity after
  /// the await so release/reuse cannot inherit a stale authorization answer.
  Future<EngineResult<QueryPlan>> resolveCurrent(
    AuthorizedPlan authorized,
    OperationContext context,
  ) async {
    context.checkActive();
    final key = _authorizationRef(authorized);
    if (key == null) return _denied('query.plan_reference_unavailable');
    final stored = _plans[key];
    if (stored == null || !_matchesContext(stored, context) ||
        !stored.expiresAt.isAfter(DateTime.now().toUtc())) {
      return _denied('query.plan_reference_unavailable');
    }
    final initialScope = List<String>.unmodifiable(context.sourceScope);
    final initialProject = context.projectId;
    final initialPrincipal = context.principalId;
    final initialRole = context.roleId;
    final initialModelRevision = context.modelRevision;
    final authority = authorize;
    if (authority == null) return _denied('query.plan_authority_unavailable');
    final current = await authority(stored.plan, context);
    if (!identical(_plans[key], stored)) {
      return _denied('query.plan_reference_unavailable');
    }
    context.checkActive();
    if (!_sameStrings(initialScope, context.sourceScope) ||
        context.projectId != initialProject ||
        context.principalId != initialPrincipal ||
        context.roleId != initialRole ||
        context.modelRevision != initialModelRevision) {
      return _denied('query.plan_context_changed');
    }
    if (current is! EngineSuccess<QueryPlan> ||
        !_samePlanIdentity(stored.plan, current.value) ||
        !_planInScope(current.value, stored.sourceScope, stored.principalId,
            stored.roleId) ||
        current.value.revision != stored.modelRevision) {
      _plans.remove(key);
      return _denied('query.plan_authorization_denied');
    }
    context.checkActive();
    if (!stored.expiresAt.isAfter(DateTime.now().toUtc()) ||
        !identical(_plans[key], stored)) {
      return _denied('query.plan_reference_unavailable');
    }
    return EngineResult.success(stored.plan);
  }

  Future<EngineResult<void>> revoke(
    AuthorizedPlan authorized,
    OperationContext context,
  ) async {
    final key = _authorizationRef(authorized);
    final stored = key == null ? null : _plans[key];
    if (key == null || stored == null || !_matchesContext(stored, context)) {
      return _denied('query.plan_reference_unavailable');
    }
    _plans.remove(key);
    return const EngineResult.success(null);
  }

  String? _authorizationRef(AuthorizedPlan authorized) {
    if (authorized.schemaVersion != 2 || authorized.fields.length != 1) return null;
    final value = authorized.fields['authorizationRef'];
    if (value is! String || value.length != 43 ||
        !RegExp(r'^[A-Za-z0-9_-]+$').hasMatch(value)) return null;
    return value;
  }

  bool _matchesContext(_RegisteredPlan plan, OperationContext context) =>
      context.projectId == plan.projectId &&
      context.principalId == plan.principalId &&
      context.roleId == plan.roleId &&
      context.modelRevision == plan.modelRevision &&
      _sameStrings(context.sourceScope, plan.sourceScope);

  bool _samePlanIdentity(QueryPlan left, QueryPlan right) =>
      _planFingerprint(left) == _planFingerprint(right);

  QueryPlan _snapshotPlan(QueryPlan plan) => QueryPlan(
    sourceScopes: plan.sourceScopes,
    ast: RelationalQueryAst(
      schemaVersion: plan.ast.schemaVersion,
      fields: _snapshotMap(plan.ast.fields),
    ),
    parameterValues: plan.parameterValues,
    projection: plan.projection,
    filters: [
      for (final filter in plan.filters)
        QueryPredicate(
          schemaVersion: filter.schemaVersion,
          fields: _snapshotMap(filter.fields),
        ),
    ],
    aggregates: [
      for (final aggregate in plan.aggregates)
        QueryAggregate(
          schemaVersion: aggregate.schemaVersion,
          fields: _snapshotMap(aggregate.fields),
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

  Map<String, Object?> _snapshotMap(Map<String, Object?> fields) =>
      Map<String, Object?>.unmodifiable({
        for (final entry in fields.entries) entry.key: _snapshotValue(entry.value),
      });

  Object? _snapshotValue(Object? value) {
    if (value is Map<String, Object?>) return _snapshotMap(value);
    if (value is Map) {
      return Map<Object?, Object?>.unmodifiable({
        for (final entry in value.entries)
          _snapshotValue(entry.key): _snapshotValue(entry.value),
      });
    }
    if (value is List) return List<Object?>.unmodifiable(value.map(_snapshotValue));
    if (value is Set) return Set<Object?>.unmodifiable(value.map(_snapshotValue));
    return value;
  }

  bool _planInScope(
    QueryPlan plan,
    List<String> scope,
    String principal,
    String? role,
  ) =>
      plan.sourceScopes.isNotEmpty &&
      plan.sourceScopes.toSet().length == plan.sourceScopes.length &&
      plan.sourceScopes.every(scope.contains) &&
      plan.securityScope.principalId == principal &&
      plan.securityScope.roleId == role;

  String _planFingerprint(QueryPlan plan) => _canonical({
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
      'kind': 'datetime', 'value': value.toUtc().toIso8601String(),
    },
    BinaryValue(:final value) => {'kind': 'binary', 'value': base64Encode(value)},
  };

  bool _sameStrings(List<String> left, List<String> right) =>
      left.length == right.length &&
      List<bool>.generate(left.length, (i) => left[i] == right[i]).every((v) => v);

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

  void _evictExpired(DateTime now) =>
      _plans.removeWhere((_, entry) => !entry.expiresAt.isAfter(now));

  String _newKey() => base64UrlEncode(
    List<int>.generate(32, (_) => _random.nextInt(256)),
  ).replaceAll('=', '');

  EngineResult<T> _denied<T>(String code) => EngineResult.failure(
    EngineFailure(code: code, message: 'Current query plan authority is unavailable.'),
  );
}

final class _RegisteredPlan {
  const _RegisteredPlan({
    required this.plan,
    required this.projectId,
    required this.principalId,
    required this.roleId,
    required this.modelRevision,
    required this.sourceScope,
    required this.expiresAt,
  });

  final QueryPlan plan;
  final String projectId;
  final String principalId;
  final String? roleId;
  final int modelRevision;
  final List<String> sourceScope;
  final DateTime expiresAt;
}
